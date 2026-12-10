#!/usr/bin/env python3
"""Check explicit SEC layout cases through the same source-only gate as Kea.

Design: docs/design/testing-and-ci.md
"""
from dataclasses import asdict
import argparse
import json
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from backend.documents import DocumentClient
from backend.owner_generation import PreparedMetadataService
from backend.planned_source_acquisition import acquire_planned_source
from backend.research_api import COMPANY_BY_SYMBOL, ResearchError, SECClient
from backend.source_planner import PassageRule, SelectionRule


REFERENCE = ROOT / "docs" / "examples" / "sec-filing-layout-checks.json"
MAX_INPUT_BYTES = 64_000
MAX_CASES = 32


def read_json(path):
    """Read a JSON file of at most 64 KB."""
    with path.open("rb") as stream:
        contents = stream.read(MAX_INPUT_BYTES + 1)
    if len(contents) > MAX_INPUT_BYTES:
        raise ValueError("Input is larger than the supported layout reference.")
    return json.loads(contents)


def selection_rule(specification):
    """Build a SelectionRule (and its PassageRules) from a JSON rule specification."""
    passages = []
    for fields in specification["passages"]:
        fields = dict(fields)
        if type(fields["end_heading"]) is list:
            fields["end_heading"] = tuple(fields["end_heading"])
        for name in ("period_literals", "unit_literals", "required_literals", "forbidden_literals"):
            if name in fields:
                fields[name] = tuple(fields[name])
        passages.append(PassageRule(**fields))
    return SelectionRule(specification["rule_id"], specification["document_scope"],
                         tuple(specification["forms"]), tuple(passages))


def check_case(case, rule, sec, documents, source_basis):
    """Run one layout case through the live source gate and return a JSON-ready receipt.

    `observed` is 'ready', the gate's reason code, or 'source_error'; a ready
    selection is also replayed to confirm the passages are exact.
    """
    symbol = case["symbol"]
    filing_id = f"sec:{COMPANY_BY_SYMBOL[symbol]['cik']}:{case['accession']}"
    receipt = {"symbol": symbol, "filing_id": filing_id, "rule": rule.rule_id,
               "expected": case["expected"]}
    try:
        metadata = PreparedMetadataService(sec, symbol=symbol, filing_id=filing_id)
        descriptor, = metadata.feed([symbol], "live")["items"]
        with acquire_planned_source(descriptor, symbol=symbol, filing_id=filing_id,
                                    rule=rule, document_client=documents, source_basis=source_basis) as acquired:
            receipt["observed"] = acquired.reason_code if acquired.status != "ready" else "ready"
            selection = acquired.selection
            if acquired.status == "ready":
                verify_replay(acquired)
                receipt["exact_replay"] = True
            if selection is not None:
                receipt["source"] = asdict(selection.source)
                receipt["selection_id"] = selection.selection_id
                receipt["passages"] = [
                    {"role": passage.role, "start_character": passage.start_character,
                     "end_character": passage.end_character}
                    for passage in selection.passages
                ]
    except (OSError, ResearchError, ValueError) as exc:
        receipt["observed"] = "source_error"
        receipt["error_type"] = type(exc).__name__
    return receipt


def verify_replay(acquired):
    """Re-fetch the exhibit index and passage windows and raise ValueError unless they match exactly."""
    source = acquired.selection.source
    documents = acquired.document_client
    if source.indexed_document is not None:
        expected = source.indexed_document
        if documents.fetch_index(expected.filing, expected.selection) != expected:
            raise ValueError("The captured exhibit index did not replay exactly.")
    passages = acquired.selection.passages
    replay = documents.fetch_windows(source.source_url, published_at=source.filing.published_at,
                                     windows=tuple(passage.window for passage in passages))
    expected = [(passage.text, source.raw_sha256, source.retrieved_at) for passage in passages]
    if [(document.text, document.raw_sha256, document.retrieved_at) for document in replay] != expected:
        raise ValueError("The captured source passages did not replay exactly.")


def main(argv=None):
    """CLI: check the selected reference cases (at most 32) against live SEC data.

    Prints one JSON line per case. Exit 0 when every case matches its expected
    result, 1 on any mismatch, 2 on invalid input.
    """
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sec-config", type=Path, required=True,
                        help="Existing private runtime manifest supplying the established SEC contact and source basis")
    parser.add_argument("--reference", type=Path, default=REFERENCE)
    parser.add_argument("--symbol", choices=sorted(COMPANY_BY_SYMBOL), action="append")
    parser.add_argument("--accession", action="append")
    args = parser.parse_args(argv)
    try:
        sec_settings = read_json(args.sec_config)["sec"]
        contact, basis = sec_settings["user_agent"], sec_settings["source_basis"]
        reference = read_json(args.reference)
        if reference["schema"] != "sec-filing-layout-checks-v1":
            raise ValueError()
        rules = {name: selection_rule(rule) for name, rule in reference["rules"].items()}
        cases = [case for case in reference["cases"]
                 if (not args.symbol or case["symbol"] in args.symbol)
                 and (not args.accession or case["accession"] in args.accession)]
        if (not 1 <= len(cases) <= MAX_CASES
                or any(case["rule"] not in rules or case["symbol"] not in COMPANY_BY_SYMBOL for case in cases)
                or args.accession and set(args.accession) != {case["accession"] for case in cases}):
            raise ValueError()
    except (OSError, AttributeError, KeyError, TypeError, ValueError):
        print("Supply a valid SEC configuration and explicit bounded layout reference.", file=sys.stderr)
        return 2

    with tempfile.TemporaryDirectory(prefix="kea-sec-layouts-") as cache:
        sec = SECClient(contact, cache_dir=Path(cache))
        documents = DocumentClient(sec.user_agent, throttle=sec.throttle)
        mismatch = False
        for case in cases:
            result = check_case(case, rules[case["rule"]], sec, documents, basis)
            print(json.dumps(result, sort_keys=True), flush=True)
            mismatch |= result["observed"] != result["expected"]
    return int(mismatch)


if __name__ == "__main__":
    raise SystemExit(main())
