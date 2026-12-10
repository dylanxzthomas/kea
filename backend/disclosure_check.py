"""Manual bounded SEC metadata checks; dry-run by default, never research AI.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import json
import os
import re
import sys
import time

from .research_api import (COMPANY_BY_SYMBOL, FORMS, SECClient, SECDeadlineError, SubmissionsSnapshot,
                           normalize_submissions, utc_now, valid_iso_timestamp, validate_user_agent)
from .source_selection import select_recent


BASELINE_SCHEMA = "sec-disclosure-baseline-v1"
MAX_BASELINE_BYTES = 65_536
CHECK_SECONDS = 12.0


class DisclosureCheckError(ValueError):
    """Raised when a disclosure-check plan, baseline or clock is invalid."""
    pass


def _instant(value):
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return parsed.replace(tzinfo=timezone.utc) if parsed.tzinfo is None else parsed.astimezone(timezone.utc)


def parse_baseline(value, selected_ciks):
    """Validate a sec-disclosure-baseline-v1 object into {cik: filing IDs}; None means no baseline.

    At most 5 issuers (all selected) and 100 distinct canonical IDs each.
    """
    if value is None:
        return {}
    if not isinstance(value, dict) or set(value) != {"schema", "issuers"} or value["schema"] != BASELINE_SCHEMA:
        raise DisclosureCheckError("A closed metadata baseline is required.")
    issuers = value["issuers"]
    if not isinstance(issuers, dict) or not set(issuers) <= selected_ciks or len(issuers) > 5:
        raise DisclosureCheckError("Baseline issuers must match the selected companies.")
    result = {}
    for cik, identifiers in issuers.items():
        if (type(identifiers) is not list or len(identifiers) > 100
                or any(not isinstance(identifier, str) or not re.fullmatch(r"sec:"+cik+r":[0-9]{10}-[0-9]{2}-[0-9]{6}", identifier, re.ASCII) for identifier in identifiers)
                or len(set(identifiers)) != len(identifiers)):
            raise DisclosureCheckError("Baseline IDs must be distinct bounded canonical issuer identities.")
        result[cik] = tuple(identifiers)
    if len(json.dumps(value, ensure_ascii=True).encode()) > MAX_BASELINE_BYTES:
        raise DisclosureCheckError("The metadata baseline exceeds its byte bound.")
    return result


@dataclass(frozen=True)
class DisclosureCheckConfig:
    """Plan for a manual check of one to five supported symbols, with an optional prior ID baseline."""
    symbols: tuple[str, ...]
    source_basis: str
    baseline: object = None

    def __post_init__(self):
        if (type(self.symbols) is not tuple or not 1 <= len(self.symbols) <= 5
                or any(not isinstance(s, str) or s not in COMPANY_BY_SYMBOL for s in self.symbols)
                or len(set(self.symbols)) != len(self.symbols)):
            raise DisclosureCheckError("Choose one through five distinct supported symbols.")
        if not isinstance(self.source_basis, str) or not self.source_basis.strip() or len(self.source_basis) > 500:
            raise DisclosureCheckError("An explicit bounded source-inspection basis is required.")
        # Normalize mutable input into immutable issuer/ID tuples once.
        baseline = parse_baseline(self.baseline, {COMPANY_BY_SYMBOL[s]["cik"] for s in self.symbols})
        object.__setattr__(self, "baseline", tuple(baseline.items()))


def _strict_window(symbol, snapshot, *, overflow=None):
    """Reuse the bounded recent parser, refusing ambiguous supported rows."""
    if (not isinstance(snapshot, SubmissionsSnapshot) or not valid_iso_timestamp(snapshot.retrieved_at)
            or snapshot.acquisition not in {"network", "cached_snapshot", "unknown"}):
        raise DisclosureCheckError("A proved or explicitly unknown metadata receipt is required.")
    if not isinstance(snapshot.payload, dict):
        raise DisclosureCheckError("A metadata object is required.")
    if "cik" in snapshot.payload:
        claimed = snapshot.payload["cik"]
        if type(claimed) is int:
            number = claimed if 0 < claimed <= 9_999_999_999 else None
        elif isinstance(claimed, str) and re.fullmatch(r"[0-9]{1,10}", claimed, re.ASCII):
            number = int(claimed) if int(claimed) > 0 else None
        else:
            number = None
        if number is None or str(number).zfill(10) != COMPANY_BY_SYMBOL[symbol]["cik"]:
            raise DisclosureCheckError("The metadata issuer conflicts with the selected company.")
    selected = select_recent(symbol, snapshot.payload, snapshot.retrieved_at, maximum_items=100)
    recent = snapshot.payload["filings"]["recent"]
    keys = ("accessionNumber", "form", "filingDate", "primaryDocument") + (("acceptanceDateTime",) if "acceptanceDateTime" in recent else ())
    seen, supported = set(), 0
    for index, accession in enumerate(recent["accessionNumber"]):
        if not isinstance(accession, str) or not re.fullmatch(r"[0-9]{10}-[0-9]{2}-[0-9]{6}", accession, re.ASCII) or accession in seen:
            raise DisclosureCheckError("Recent filing identities are malformed or duplicated.")
        seen.add(accession)
        if recent["form"][index] in FORMS:
            supported += 1
            row = {key: [recent[key][index]] for key in keys}
            normalized, _ = normalize_submissions(COMPANY_BY_SYMBOL[symbol], {"filings": {"recent": row}}, snapshot.retrieved_at)
            if len(normalized) != 1 or _instant(normalized[0]["published_at"]) > _instant(snapshot.retrieved_at):
                raise DisclosureCheckError("A supported recent metadata row is invalid.")
            if overflow is not None and supported > 100:
                overflow.append(_filing_descriptor(normalized[0]))
    return selected, supported > 100


def _filing_descriptor(item):
    return {"filing_id": item["id"], "form": item["sources"][0]["excerpt"],
            "published_at": item["published_at"], "primary_url": item["filing_url"]}


def check_disclosures(config, *, sec_client, now=utc_now, monotonic=time.monotonic,
                      observe_network_window=None, observe_network_overflow=None):
    """Check recent SEC filing metadata for each issuer against the baseline.

    All issuers share one 12-second deadline. Per issuer the status is
    'unseen' (no baseline), 'new_to_baseline', 'no_new_within_window' or
    'failed'. Returns results plus a proposed next baseline; nothing is saved.
    """
    if not isinstance(config, DisclosureCheckConfig):
        raise DisclosureCheckError("A validated disclosure-check plan is required.")
    deadline = monotonic() + CHECK_SECONDS
    baseline = dict(config.baseline)
    next_baseline = dict(baseline)
    grouped = {}
    for symbol in config.symbols:
        grouped.setdefault(COMPANY_BY_SYMBOL[symbol]["cik"], []).append(symbol)
    results = []
    for cik, aliases in grouped.items():
        symbol, started = aliases[0], now()
        if not valid_iso_timestamp(started):
            raise DisclosureCheckError("A valid check clock is required.")
        try:
            if monotonic() >= deadline:
                raise SECDeadlineError("The overall filing-check deadline was reached.")
            snapshot = sec_client.submissions_snapshot(COMPANY_BY_SYMBOL[symbol], deadline=deadline)
            if monotonic() >= deadline:
                raise SECDeadlineError("The overall filing-check deadline was reached.")
            overflow = [] if observe_network_overflow is not None and snapshot.acquisition == "network" else None
            overflow_options = {"overflow": overflow} if overflow is not None else {}
            selected, has_more = _strict_window(symbol, snapshot, **overflow_options)
            if monotonic() >= deadline:
                raise SECDeadlineError("The overall filing-check deadline was reached.")
            completed = now()
            if not valid_iso_timestamp(completed) or not _instant(started) <= _instant(completed) or _instant(snapshot.retrieved_at) > _instant(completed):
                raise DisclosureCheckError("Metadata/check clocks conflict.")
            items = [_filing_descriptor(item) for item in selected["items"]]
            if observe_network_window is not None and snapshot.acquisition == "network":
                observe_network_window(cik, items, snapshot.payload["filings"]["recent"])
            if overflow:
                observe_network_overflow(cik, tuple(overflow), snapshot.payload["filings"]["recent"])
            current = [item["filing_id"] for item in items]
            previous = set(baseline.get(cik, ()))
            unseen = [item for item in items if item["filing_id"] not in previous]
            status = "unseen" if cik not in baseline else ("new_to_baseline" if unseen else "no_new_within_window")
            next_baseline[cik] = current
            results.append({"company_cik": cik, "symbols": aliases, "status": status,
                "attempt_started_at": started, "attempt_completed_at": completed,
                "metadata_retrieved_at": snapshot.retrieved_at, "acquisition": snapshot.acquisition,
                "source_checked_at": snapshot.retrieved_at if snapshot.acquisition == "network" else None,
                "cached_retrieved_at": snapshot.retrieved_at if snapshot.acquisition == "cached_snapshot" else None,
                "items": unseen, "current_filing_ids": current,
                "has_more": has_more,
                "error_code": None})
        except Exception as failure:
            completed = now()
            results.append({"company_cik": cik, "symbols": aliases, "status": "failed",
                "attempt_started_at": started, "attempt_completed_at": completed if valid_iso_timestamp(completed) else None,
                "metadata_retrieved_at": None, "acquisition": "unavailable", "source_checked_at": None,
                "cached_retrieved_at": None, "items": [], "current_filing_ids": [], "has_more": None,
                "error_code": "check_deadline_exceeded" if isinstance(failure, SECDeadlineError) else "metadata_unavailable_or_invalid"})
    return {"schema": "sec-disclosure-check-v1", "scope": "at_most_100_supported_recent_filings_per_issuer",
            "results": results, "next_baseline": {"schema": BASELINE_SCHEMA, "issuers": {cik: list(ids) for cik, ids in next_baseline.items()}},
            "permissions": {"basis": config.source_basis, "model_use": False, "excerpt_display": False, "derivative_display": False},
            "warnings": ["This manual check evaluates bounded filing metadata, not company news, prices, source bodies or AI research. It is not monitoring.",
                         "unseen is an initial snapshot, not a list of today's events. new_to_baseline means absent from this bounded prior ID baseline, not newly published today.",
                         "no_new_within_window concerns only the returned supported recent window. Older archives, unsupported forms, metadata revisions of existing IDs and wider company developments are not checked.",
                         "Source contact and cached retrieval clocks remain separate. Reloading cached metadata does not establish a new upstream check.",
                         "next_baseline is a bounded metadata proposal, not a write. Failed issuers keep their exact previous IDs; new failed issuers are absent. No baseline is automatically persisted."]}


def main(argv=None, *, out=None, err=None, environment=None):
    """CLI: validate a check plan (dry run by default); with --fetch, run the check and print JSON."""
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--symbols", required=True, help="One through five distinct curated symbols, comma separated")
    parser.add_argument("--source-basis", required=True)
    parser.add_argument("--baseline-json", help="Closed sec-disclosure-baseline-v1 JSON, never a file path")
    parser.add_argument("--fetch", action="store_true")
    args = parser.parse_args(argv)
    try:
        def pairs(items):
            result = {}
            for key, value in items:
                if key in result: raise DisclosureCheckError("Duplicate baseline field.")
                result[key] = value
            return result
        raw = args.baseline_json
        if raw is not None and len(raw.encode("utf-8")) > MAX_BASELINE_BYTES:
            raise DisclosureCheckError("Baseline JSON exceeds its bound.")
        baseline = json.loads(raw, object_pairs_hook=pairs) if raw is not None else None
        if raw is not None and baseline is None:
            raise DisclosureCheckError("An explicit baseline must be a closed object, not null.")
        config = DisclosureCheckConfig(tuple(args.symbols.split(",")), args.source_basis, baseline)
        if not args.fetch:
            print("Dry-run: bounded filing-check plan validated. No environment, clients, requests, cache/file writes, source contents, model or claimed check receipt. Add --fetch explicitly.", file=out)
            return 0
        env = os.environ if environment is None else environment
        contact = validate_user_agent(env.get("SEC_USER_AGENT", ""))
        result = check_disclosures(config, sec_client=SECClient(user_agent=contact))
        print(json.dumps(result, ensure_ascii=True, allow_nan=False, indent=2), file=out)
        return 0 if any(item["status"] != "failed" for item in result["results"]) else 1
    except Exception:
        print("Disclosure check failed validation or metadata acquisition; no substitute or fresh source check is claimed. No contact, source body or raw error is printed.", file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
