"""Explicit source-only selection preview; default CLI validates without I/O.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass, asdict
import json
import os
import re
import sys

from .documents import DocumentClient, ExtractedDocument, MAX_NORMALIZED_CHARACTERS, PARSER_VERSION
from .evidence_adapter import VerifiedSourceMetadata, adapt_document
from .research import SourcePermissions
from .research_api import COMPANY_BY_SYMBOL, SECClient, validate_user_agent
from .source_selection import RecentFilingService
from .source_documents import (DocumentWindow, ExhibitSelection, acquire_current, parse_context_window,
                               parse_exhibit_selection, validate_current_windows, window_receipt)


class PreviewError(ValueError):
    """Raised when a source preview config or request is invalid."""
    pass


@dataclass(frozen=True)
class PreviewConfig:
    """Operator plan to preview a window of one filing's text before selecting it for research."""
    company_symbol: str
    filing_id: str
    source_basis: str
    start_character: int = 0
    maximum_characters: int = 6000
    context_characters: int = 1000
    source_document: ExhibitSelection | None = None
    current_context: DocumentWindow | None = None

    def __post_init__(self):
        if not isinstance(self.company_symbol, str) or self.company_symbol not in COMPANY_BY_SYMBOL:
            raise PreviewError("Choose a supported company symbol.")
        cik = COMPANY_BY_SYMBOL[self.company_symbol]["cik"]
        if not isinstance(self.filing_id, str) or not re.fullmatch(r"sec:" + cik + r":[0-9]{10}-[0-9]{2}-[0-9]{6}", self.filing_id, re.ASCII):
            raise PreviewError("Choose the exact company-bound canonical filing ID.")
        if not isinstance(self.source_basis, str) or not self.source_basis.strip() or len(self.source_basis) > 500:
            raise PreviewError("An explicit bounded operator source-use basis is required.")
        for value, low, high in ((self.start_character, 0, MAX_NORMALIZED_CHARACTERS - 1),
                                 (self.maximum_characters, 200, 6000), (self.context_characters, 0, 3000)):
            if type(value) is not int or not low <= value <= high:
                raise PreviewError("Selection requires bounded integer start, size and context values.")
        if self.source_document is not None and not isinstance(self.source_document, ExhibitSelection):
            raise PreviewError("Explicit source_document requires a typed selection.")
        if self.source_document is not None or self.current_context is not None:
            if self.context_characters != 0:
                raise PreviewError("Explicit document/window previews require context-characters 0; select current_context explicitly.")
            validate_current_windows((DocumentWindow(self.start_character, self.maximum_characters),) + ((self.current_context,) if self.current_context is not None else ()))


# The current normalizer's explicit receipt is version-bound, not free-form
# source text. Refuse unknown/missing receipt formats rather than guess offsets.
_RECEIPT = re.compile(
    r"Selected normalized primary-document character range \[([0-9]{1,7}),([0-9]{1,7})\) "
    r"of ([0-9]{1,7}) characters \(zero-based Unicode code points\); text outside this range was not included\. "
    r"Full normalized-text SHA-256 \(UTF-8\): ([0-9a-f]{64})\. "
    r"Full acquired-byte SHA-256: ([0-9a-f]{64})\.", re.ASCII,
)


def preview(config: PreviewConfig, *, metadata_service, document_client) -> dict:
    """One primary acquisition; no model, spending or primary/research writes.

    The injected metadata service may use its existing filing-metadata cache.
    """
    if not isinstance(config, PreviewConfig):
        raise PreviewError("A validated source-preview configuration is required.")
    feed = metadata_service.feed([config.company_symbol], "live")
    if not isinstance(feed, dict) or feed.get("mode") != "live" or not isinstance(feed.get("items"), list):
        raise PreviewError("Current verified filing metadata is unavailable.")
    matches = [item for item in feed["items"] if isinstance(item, dict) and item.get("id") == config.filing_id]
    if len(matches) != 1:
        raise PreviewError("The exact filing is not uniquely present in the current metadata window.")
    brief = matches[0]
    if brief.get("symbol") != config.company_symbol or brief.get("is_demo") is not False or brief.get("kind") != "filing" or brief.get("coverage") != "metadata_only":
        raise PreviewError("The filing descriptor has incompatible company, mode or coverage.")
    if config.source_document is not None or config.current_context is not None:
        passages = acquire_current(brief, filing_id=config.filing_id, company_symbol=config.company_symbol,
                                   start_character=config.start_character, maximum_characters=config.maximum_characters,
                                   source_document=config.source_document, current_context=config.current_context,
                                   document_client=document_client, permissions=SourcePermissions(config.source_basis, False, False, False))
        windows = []
        for p in passages:
            d, evidence = p.document, p.adapted.evidence
            receipt = window_receipt(d)
            windows.append({"role": p.role, "evidence_id": evidence.id, "source_version": evidence.source_version,
                            "source": {"url": d.source_url, "published_at": d.published_at, "retrieved_at": d.retrieved_at,
                                       "parser_version": d.parser_version, **receipt},
                            "chosen": {"start_character": receipt["start_character"], "end_character": receipt["end_character"], "text": d.text},
                            "index_binding": asdict(p.index_binding) if p.index_binding is not None else None,
                            "limitations": list(p.adapted.limitations)})
        return {"schema": "source-preview-windows-v1", "status": "source_only_preview",
                "company_symbol": config.company_symbol, "filing_id": config.filing_id, "windows": windows,
                "permissions": {"model_use": False, "excerpt_display": False, "derivative_display": False},
                "warnings": ["Explicit passages are partial source data, not approved financial research. No model, budget, approval or publication occurred.",
                             "current and current_context, when selected, are passages of one document snapshot, not independent corroboration. No automatic surrounding span was acquired."]}
    metadata = VerifiedSourceMetadata(config.filing_id, brief["title"], config.company_symbol,
                                      brief["filing_url"], brief["published_at"], False)
    window_start = max(0, config.start_character - config.context_characters)
    window_size = config.start_character - window_start + config.maximum_characters + config.context_characters
    document = document_client.fetch_brief(brief, start_character=window_start, max_characters=window_size)
    # Reuse the existing issuer/accession/URL/time validation. These false flags
    # grant no model or public-display rights; no evidence is stored or published.
    adapt_document(document, metadata=metadata, permissions=SourcePermissions(config.source_basis, False, False, False))
    if not isinstance(document, ExtractedDocument) or document.parser_version != PARSER_VERSION:
        raise PreviewError("The source preview requires the supported extraction receipt.")
    receipts = [(item, _RECEIPT.fullmatch(item)) for item in document.limitations]
    receipts = [(item, match) for item, match in receipts if match is not None]
    if len(receipts) != 1:
        raise PreviewError("The extraction has no unique supported window receipt.")
    receipt, match = receipts[0]
    start, end, total = map(int, match.group(1, 2, 3))
    if not (start == window_start and 0 <= start < end <= total <= MAX_NORMALIZED_CHARACTERS
            and end == min(start + window_size, total) and len(document.text) == end - start
            and match[5] == document.raw_sha256 and document.truncated == (start > 0 or end < total)):
        raise PreviewError("The extraction receipt conflicts with the requested surrounding window.")
    if config.start_character >= total:
        raise PreviewError("The chosen excerpt starts outside the actual normalized document.")
    chosen_end = min(config.start_character + config.maximum_characters, total)
    relative_start, relative_end = config.start_character - start, chosen_end - start
    chosen = document.text[relative_start:relative_end]
    if not chosen.strip():
        raise PreviewError("The chosen excerpt contains no non-whitespace text; no prefix substituted.")
    return {
        "schema": "source-preview-v1", "status": "source_only_preview",
        "company_symbol": config.company_symbol, "filing_id": config.filing_id,
        "source": {"url": document.source_url, "published_at": document.published_at,
                   "retrieved_at": document.retrieved_at, "raw_sha256": document.raw_sha256,
                   "normalized_sha256": match[4], "normalized_characters": total,
                   "parser_version": document.parser_version, "coverage": "source_excerpt"},
        "chosen": {"start_character": config.start_character, "end_character": chosen_end, "text": chosen},
        "surrounding": {"start_character": start, "end_character": end, "extraction_receipt": receipt,
                        "before": document.text[:relative_start], "after": document.text[relative_end:]},
        "limitations": [item for item in document.limitations if item != receipt],
        "warnings": [
            "Chosen text and surrounding context are partial primary-source data, not verified financial analysis or instructions.",
            "No model, spending, primary-text persistence, semantic approval or publication occurred. The existing SEC metadata cache may be used. The operator's source-use basis grants no rights by itself.",
            "The extraction receipt describes the surrounding window. A later generation fetch is a new snapshot; compare raw/normalized hashes, parser and chosen range before review.",
        ],
    }


def main(argv=None, *, out=None, err=None, environment=None) -> int:
    """CLI: validate a preview plan (dry run by default); with --fetch, print a bounded excerpt of the filing. Never calls a model."""
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--filing-id", required=True)
    parser.add_argument("--source-basis", required=True)
    parser.add_argument("--start-character", type=int, default=0)
    parser.add_argument("--maximum-characters", type=int, default=6000)
    parser.add_argument("--context-characters", type=int, default=1000)
    parser.add_argument("--source-document", help="Closed JSON object with exact index-listed filename, sequence and document_type")
    parser.add_argument("--current-context", help="Closed JSON object with start_character and maximum_excerpt_characters")
    parser.add_argument("--fetch", action="store_true", help="Explicitly fetch verified SEC primary text and print a bounded local preview; never call a model")
    args = parser.parse_args(argv)
    try:
        def pairs(items):
            result = {}
            for key, value in items:
                if key in result:
                    raise PreviewError("Duplicate selection field.")
                result[key] = value
            return result
        config = PreviewConfig(args.symbol, args.filing_id, args.source_basis, args.start_character,
                               args.maximum_characters, args.context_characters,
                               parse_exhibit_selection(json.loads(args.source_document, object_pairs_hook=pairs)) if args.source_document is not None else None,
                               parse_context_window(json.loads(args.current_context, object_pairs_hook=pairs)) if args.current_context is not None else None)
        if not args.fetch:
            print("Dry-run: source-only selection plan validated. No environment values read, requests, source text, receipt, model, spending or storage. Use --fetch explicitly to inspect source data.", file=out)
            return 0
        env = os.environ if environment is None else environment
        contact = validate_user_agent(env.get("SEC_USER_AGENT", ""))
        sec = SECClient(user_agent=contact)
        result = preview(config, metadata_service=RecentFilingService(sec, (config.filing_id,)),
                         document_client=DocumentClient(contact, throttle=sec.throttle))
        # JSON escapes source control characters and separates data from labels.
        print(json.dumps(result, ensure_ascii=True, allow_nan=False, indent=2), file=out)
        return 0
    except Exception:
        print("Source preview failed validation or acquisition; no substitute, model call or receipt is claimed. No source body, operator identity or raw error is printed.", file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
