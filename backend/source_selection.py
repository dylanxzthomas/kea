"""Bounded operator-only selection from one issuer's recent SEC submissions.

No archive requests, arbitrary URLs, document acquisition, model or publication.
The public reader's latest-three feed is unchanged.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import os
import re
import sys

from .research_api import COMPANY_BY_SYMBOL, FORMS, SECClient, normalize_submissions, valid_iso_timestamp, validate_user_agent


class SelectionError(ValueError):
    """Raised when a filing selection request or SEC metadata fails validation."""
    pass


def _selection(symbol, filing_ids, maximum_items):
    if not isinstance(symbol, str) or symbol not in COMPANY_BY_SYMBOL:
        raise SelectionError("Choose one supported company.")
    if type(maximum_items) is not int or not 1 <= maximum_items <= 100:
        raise SelectionError("Choose an operator metadata list limit from 1 through 100.")
    if type(filing_ids) is not tuple or len(filing_ids) > 2:
        raise SelectionError("Choose at most two explicit filing IDs as an immutable tuple.")
    cik = COMPANY_BY_SYMBOL[symbol]["cik"]
    if any(not isinstance(item, str) or not re.fullmatch(r"sec:" + cik + r":[0-9]{10}-[0-9]{2}-[0-9]{6}", item, re.ASCII)
           for item in filing_ids) or len(set(filing_ids)) != len(filing_ids):
        raise SelectionError("Explicit filing IDs must be distinct canonical identities for this company.")


def select_recent(symbol: str, payload: dict, retrieved_at: str, *, filing_ids: tuple[str, ...] = (),
                  maximum_items: int = 50) -> dict:
    """Inspect <=5000 recent rows and normalize <=101 selected descriptors.

    Explicit requests return all requested IDs or raise, including duplicates.
    Listing follows SEC's received row order and discloses its bounded scope.
    """
    _selection(symbol, filing_ids, maximum_items)
    if not valid_iso_timestamp(retrieved_at):
        raise SelectionError("A valid original SEC retrieval timestamp is required.")
    company = COMPANY_BY_SYMBOL[symbol]
    try:
        recent = payload["filings"]["recent"]
        keys = ("accessionNumber", "form", "filingDate", "primaryDocument")
        if not isinstance(recent, dict) or any(not isinstance(recent.get(key), list) for key in keys):
            raise ValueError()
        length = len(recent["accessionNumber"])
        if length > 5000 or any(len(recent[key]) != length for key in keys):
            raise ValueError()
        if "acceptanceDateTime" in recent:
            if not isinstance(recent["acceptanceDateTime"], list) or len(recent["acceptanceDateTime"]) != length:
                raise ValueError()
            keys += ("acceptanceDateTime",)
    except (KeyError, TypeError, ValueError):
        raise SelectionError("Recent SEC metadata arrays are absent, oversized or misaligned.") from None
    if filing_ids:
        indices = {filing_id: [] for filing_id in filing_ids}
        for index, accession in enumerate(recent["accessionNumber"]):
            if isinstance(accession, str):
                filing_id = f"sec:{company['cik']}:{accession}"
                if filing_id in indices:
                    indices[filing_id].append(index)
        if any(len(found) != 1 for found in indices.values()):
            raise SelectionError("An exact requested filing is absent or duplicated in recent SEC metadata.")
        candidates = [indices[filing_id][0] for filing_id in filing_ids]
    else:
        candidates = range(length)
    items, warnings, seen = [], [], set()
    for index in candidates:
        form = recent["form"][index]
        if not isinstance(form, str) or form not in FORMS:
            if filing_ids:
                raise SelectionError("An exact requested filing has an unsupported form.")
            continue
        # Reuse the unchanged reader normalizer on one bounded row, preserving
        # its URL, date, accession and publication/retrieval behavior.
        row = {key: [recent[key][index]] for key in keys}
        normalized, notes = normalize_submissions(company, {"filings": {"recent": row}}, retrieved_at)
        warnings.extend(notes)
        if not normalized:
            if filing_ids:
                raise SelectionError("An exact requested filing has malformed metadata.")
            continue
        item = normalized[0]
        if item["id"] in seen:
            warnings.append("Duplicate filing rows were collapsed in this metadata list; exact selection refuses duplicates.")
            continue
        seen.add(item["id"])
        items.append(item)
        if not filing_ids and len(items) > maximum_items:
            items.pop()
            warnings.append("The requested list limit was reached; additional recent filings are not displayed.")
            break
    return {"mode": "live", "items": items, "warnings": list(dict.fromkeys((
        "Operator metadata only, from one issuer's recent submissions array. No historical archive, filing contents, exhibits, financial comparability, model, approval or publication is established.",
        *warnings,
    )))}


class RecentFilingService:
    """Injected metadata seam for operator preview/generation, never HTTP routes."""
    def __init__(self, sec_client, filing_ids: tuple[str, ...]):
        self.sec_client, self.filing_ids = sec_client, filing_ids

    def feed(self, symbols, mode):
        """Return live metadata for only the configured filing IDs of one company."""
        if type(symbols) is not list or len(symbols) != 1 or mode != "live":
            raise SelectionError("Operator selection resolves one explicit live company.")
        symbol = symbols[0]
        _selection(symbol, self.filing_ids, 50)
        if not self.filing_ids:
            raise SelectionError("Operator research acquisition requires exact filing IDs.")
        payload, retrieved_at = self.sec_client.submissions(COMPANY_BY_SYMBOL[symbol])
        return select_recent(symbol, payload, retrieved_at, filing_ids=self.filing_ids)


@dataclass(frozen=True)
class ListingConfig:
    """Operator plan to list one company's recent filings (default up to 50) under a stated source-use basis."""
    company_symbol: str
    source_basis: str
    maximum_items: int = 50

    def __post_init__(self):
        _selection(self.company_symbol, (), self.maximum_items)
        if not isinstance(self.source_basis, str) or not self.source_basis.strip() or len(self.source_basis) > 500:
            raise SelectionError("An explicit bounded operator source-use basis is required.")


def list_filings(config: ListingConfig, *, sec_client) -> dict:
    """Fetch SEC submissions and return a recent-filing-list-v1 summary (metadata only)."""
    if not isinstance(config, ListingConfig):
        raise SelectionError("Supply a validated filing-list plan.")
    payload, retrieved_at = sec_client.submissions(COMPANY_BY_SYMBOL[config.company_symbol])
    result = select_recent(config.company_symbol, payload, retrieved_at, maximum_items=config.maximum_items)
    return {"schema": "recent-filing-list-v1", "status": "metadata_only", "company_symbol": config.company_symbol,
            "retrieved_at": retrieved_at, "items": [{"filing_id": item["id"], "title": item["title"],
                "form": item["sources"][0]["excerpt"], "published_at": item["published_at"],
                "filing_url": item["filing_url"]} for item in result["items"]], "warnings": result["warnings"]}


def main(argv=None, *, out=None, err=None, environment=None):
    """CLI: validate a listing plan (dry run by default); with --fetch, read SEC metadata and print JSON."""
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--source-basis", required=True)
    parser.add_argument("--maximum-items", type=int, default=50)
    parser.add_argument("--fetch", action="store_true", help="Explicitly acquire one recent-submissions metadata snapshot; never documents or AI")
    args = parser.parse_args(argv)
    try:
        config = ListingConfig(args.symbol, args.source_basis, args.maximum_items)
        if not args.fetch:
            print("Dry-run: recent-filing list plan validated. No environment, requests, cache writes, source contents, model, spending, review or publication. Add --fetch to acquire metadata.", file=out)
            return 0
        env = os.environ if environment is None else environment
        contact = validate_user_agent(env.get("SEC_USER_AGENT", ""))
        result = list_filings(config, sec_client=SECClient(user_agent=contact))
        print(json.dumps(result, ensure_ascii=True, allow_nan=False, indent=2), file=out)
        return 0
    except Exception:
        print("Recent-filing selection failed validation or acquisition; no substitute, source contents, model or review is supplied. No operator identity or raw error is printed.", file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
