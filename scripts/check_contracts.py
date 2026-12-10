#!/usr/bin/env python3
"""Check reader API v1 responses and committed synthetic contract fixtures.

Standard library semantic checker, NOT a general JSON Schema implementation.
The sibling Draft 2020-12 schema is for interoperable tooling; this checker
enforces the documented v1 shape plus evidence references and temporal rules.
No network/provider/model calls are made.

Design: docs/design/testing-and-ci.md
"""
from __future__ import annotations

import argparse
from datetime import date, datetime, timezone
import json
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
OFFICIAL_SOURCE_HOSTS = {"sec.gov", "www.sec.gov", "data.sec.gov"}
STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\Z")
DAY = re.compile(r"\d{4}-\d{2}-\d{2}\Z")


class ContractError(ValueError):
    """A bounded, source-independent validation failure."""


def fail(path: str, message: str) -> None:
    """Raise ContractError for the given JSON path."""
    raise ContractError(f"{path}: {message}")


def object_fields(value, required: set[str], optional: set[str], path: str) -> dict:
    """Require a dict with all `required` keys and no keys outside required plus optional."""
    if not isinstance(value, dict):
        fail(path, "expected an object")
    missing, unknown = required - value.keys(), value.keys() - required - optional
    if missing:
        fail(path, "missing fields: " + ", ".join(sorted(missing)))
    if unknown:
        fail(path, "unknown fields: " + ", ".join(sorted(unknown)))
    return value


def text(value, path: str, *, allow_empty: bool = False) -> str:
    """Require a string, nonblank unless `allow_empty`."""
    if not isinstance(value, str) or (not allow_empty and not value.strip()):
        fail(path, "expected a nonempty string" if not allow_empty else "expected a string")
    return value


def string_list(value, path: str, *, nonempty: bool = False) -> list[str]:
    """Require a list of nonblank strings (nonempty when `nonempty`)."""
    if not isinstance(value, list) or (nonempty and not value):
        fail(path, "expected a nonempty string array" if nonempty else "expected a string array")
    for index, item in enumerate(value):
        text(item, f"{path}[{index}]")
    return value


def timestamp(value, path: str) -> datetime:
    """Parse a strict RFC 3339 timestamp (seconds and timezone required) and return it in UTC."""
    if not isinstance(value, str) or not STAMP.fullmatch(value):
        fail(path, "expected an ISO 8601 timestamp with seconds and a timezone")
    hour, minute, second = int(value[11:13]), int(value[14:16]), int(value[17:19])
    if hour > 23 or minute > 59 or second > 59:
        fail(path, "invalid clock time for the RFC 3339 wire timestamp")
    # fromisoformat alone accepts several forms outside this wire format and
    # can normalize an invalid timezone minute such as +00:60. Bound it first.
    if value[-1:] != "Z":
        hours, minutes = map(int, value[-5:].split(":"))
        if hours > 23 or minutes > 59:
            fail(path, "invalid timezone offset")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        fail(path, "invalid calendar date or clock time")
    return parsed.astimezone(timezone.utc)


def publication(value, path: str) -> date | datetime:
    """Parse a publication value that is either a YYYY-MM-DD date or a full timestamp."""
    if isinstance(value, str) and DAY.fullmatch(value):
        try:
            return date.fromisoformat(value)
        except ValueError:
            fail(path, "invalid publication calendar date")
    return timestamp(value, path)


def source_url(value, path: str, *, demo: bool) -> str:
    """Require an HTTPS URL without credentials; live (non-demo) URLs must be on an official SEC host."""
    value = text(value, path)
    if not value.startswith("https://") or any(ord(char) < 33 for char in value):
        fail(path, "source URL must use HTTPS without whitespace or control characters")
    try:
        url = urlsplit(value)
        port = url.port
    except ValueError:
        fail(path, "invalid source URL")
    if url.scheme != "https" or not url.hostname or url.username is not None or url.password is not None:
        fail(path, "source URL must use HTTPS without credentials")
    if not demo and (url.hostname.lower() not in OFFICIAL_SOURCE_HOSTS or port not in (None, 443)):
        fail(path, "live v1 evidence must link to a supported official SEC host")
    return value


def published_by(pub: date | datetime, retrieved: datetime, path: str) -> None:
    """Fail if publication is after retrieval (compared by day when publication is date-only)."""
    # Date-only publication has no timezone precision. Do not invent an
    # intraday ordering; compare days only in that case.
    if isinstance(pub, datetime):
        if pub > retrieved:
            fail(path, "publication is later than retrieval")
    elif pub > retrieved.date():
        fail(path, "publication day is later than retrieval day")


def validate_brief(value, *, mode: str, generated: datetime, path: str = "$.brief") -> None:
    """Validate one feed brief against reader API v1.

    Checks fields, demo/live consistency, source URLs, timestamp ordering,
    claim types and evidence references, and any financial comparisons.
    """
    required = {"id", "symbol", "company_name", "title", "published_at", "retrieved_at", "kind", "summary", "facts", "bull_case", "bear_case", "watch_next", "sources", "coverage", "is_demo"}
    brief = object_fields(value, required, {"filing_url", "analysis", "comparisons"}, path)
    for name in ("id", "symbol", "company_name", "title", "summary"):
        text(brief[name], f"{path}.{name}")
    if not re.fullmatch(r"[A-Z][A-Z0-9.\-]{0,14}", brief["symbol"]):
        fail(f"{path}.symbol", "expected an uppercase ticker symbol")
    if type(brief["is_demo"]) is not bool:
        fail(f"{path}.is_demo", "expected a boolean, not a number or string")
    demo = mode == "demo"
    if brief["is_demo"] != demo:
        fail(f"{path}.is_demo", "does not match feed mode; sample/live mixing is forbidden")
    if not isinstance(brief["kind"], str) or brief["kind"] not in {"filing", "earnings", "company_update"}:
        fail(f"{path}.kind", "unsupported brief kind")
    if not isinstance(brief["coverage"], str) or brief["coverage"] not in {"metadata_only", "source_excerpt", "illustrative"}:
        fail(f"{path}.coverage", "unsupported coverage")
    if (brief["coverage"] == "illustrative") != demo:
        fail(f"{path}.coverage", "illustrative coverage is required only for demo content")
    if demo and not any(word in (brief["title"] + " " + brief["summary"]).lower() for word in ("fictional", "illustrative", "demo", "sample")):
        fail(path, "demo title or summary must visibly identify sample content")
    retrieved = timestamp(brief["retrieved_at"], f"{path}.retrieved_at")
    if retrieved > generated:
        fail(f"{path}.retrieved_at", "retrieval is later than feed generation")
    published_by(publication(brief["published_at"], f"{path}.published_at"), retrieved, f"{path}.published_at")
    if "filing_url" in brief:
        source_url(brief["filing_url"], f"{path}.filing_url", demo=demo)
    if not isinstance(brief["sources"], list) or not brief["sources"]:
        fail(f"{path}.sources", "expected at least one evidence record")
    evidence_ids = set()
    for index, item in enumerate(brief["sources"]):
        at = f"{path}.sources[{index}]"
        source = object_fields(item, {"id", "title", "url", "published_at", "retrieved_at", "excerpt"}, set(), at)
        for name in ("id", "title", "excerpt"):
            text(source[name], f"{at}.{name}")
        if source["id"] in evidence_ids:
            fail(f"{at}.id", "duplicate evidence ID in this brief")
        evidence_ids.add(source["id"])
        source_url(source["url"], f"{at}.url", demo=demo)
        source_retrieved = timestamp(source["retrieved_at"], f"{at}.retrieved_at")
        if source_retrieved > generated:
            fail(f"{at}.retrieved_at", "retrieval is later than feed generation")
        published_by(publication(source["published_at"], f"{at}.published_at"), source_retrieved, f"{at}.published_at")
    for field, kind in (("facts", "fact"), ("bull_case", "interpretation"), ("bear_case", "interpretation"), ("analysis", "interpretation")):
        claims = brief.get(field, [])
        if not isinstance(claims, list):
            fail(f"{path}.{field}", "expected an array")
        if field == "analysis" and len(claims) > 8:
            fail(f"{path}.{field}", "expected at most 8 analysis claims")
        if brief["coverage"] == "metadata_only" and field != "facts" and claims:
            fail(f"{path}.{field}", "metadata-only coverage cannot contain company-performance interpretations")
        for index, item in enumerate(claims):
            at = f"{path}.{field}[{index}]"
            claim = object_fields(item, {"text", "evidence_ids", "type"}, set(), at)
            text(claim["text"], f"{at}.text")
            if field == "analysis" and len(claim["text"]) > 2000:
                fail(f"{at}.text", "analysis text exceeds 2000 characters")
            if claim["type"] != kind:
                fail(f"{at}.type", f"{field} requires type={kind}")
            citations = string_list(claim["evidence_ids"], f"{at}.evidence_ids", nonempty=True)
            if len(set(citations)) != len(citations):
                fail(f"{at}.evidence_ids", "duplicate citation IDs")
            if not set(citations) <= evidence_ids:
                fail(f"{at}.evidence_ids", "references unknown evidence in this brief")
    string_list(brief["watch_next"], f"{path}.watch_next")
    comparisons = brief.get("comparisons", [])
    if not isinstance(comparisons, list) or (brief["coverage"] == "metadata_only" and comparisons):
        fail(f"{path}.comparisons", "expected an array; metadata-only coverage cannot contain financial comparisons")
    if comparisons:
        # Shared pure Decimal/source validator. No model, source request or
        # database is created by these imports or by contract checking.
        if str(ROOT) not in sys.path:
            sys.path.insert(0, str(ROOT))
        from backend.financial_comparisons import ComparisonError, validate_comparisons
        from backend.research_api import COMPANY_BY_SYMBOL
        issuer = COMPANY_BY_SYMBOL.get(brief["symbol"])
        if issuer is None:
            fail(f"{path}.comparisons", "comparisons require a supported company identity")
        try:
            validate_comparisons(comparisons, brief["sources"], company_id=issuer["cik"])
        except ComparisonError:
            fail(f"{path}.comparisons", "financial identities, source passages or Decimal calculation are invalid")


def validate_response(payload) -> None:
    """Validate a reader API v1 response: a feed, a company list or a health status."""
    if not isinstance(payload, dict):
        fail("$", "expected a reader API object")
    if "mode" in payload:
        feed = object_fields(payload, {"mode", "generated_at", "items", "warnings"}, set(), "$")
        if not isinstance(feed["mode"], str) or feed["mode"] not in {"demo", "live"}:
            fail("$.mode", "expected demo or live")
        generated = timestamp(feed["generated_at"], "$.generated_at")
        string_list(feed["warnings"], "$.warnings")
        if not isinstance(feed["items"], list):
            fail("$.items", "expected an array")
        ids = set()
        for index, brief in enumerate(feed["items"]):
            validate_brief(brief, mode=feed["mode"], generated=generated, path=f"$.items[{index}]")
            if brief["id"] in ids:
                fail(f"$.items[{index}].id", "duplicate brief ID")
            ids.add(brief["id"])
    elif "companies" in payload:
        data = object_fields(payload, {"companies"}, set(), "$")
        if not isinstance(data["companies"], list):
            fail("$.companies", "expected an array")
        symbols = set()
        for index, company in enumerate(data["companies"]):
            at = f"$.companies[{index}]"
            object_fields(company, {"symbol", "name", "cik"}, set(), at)
            for field in ("symbol", "name", "cik"):
                text(company[field], f"{at}.{field}")
            if not re.fullmatch(r"[A-Z][A-Z0-9.\-]{0,14}", company["symbol"]):
                fail(f"{at}.symbol", "expected an uppercase ticker symbol")
            if not re.fullmatch(r"\d{10}", company["cik"]):
                fail(f"{at}.cik", "expected a zero-padded 10-digit CIK")
            if company["symbol"] in symbols:
                fail(f"{at}.symbol", "duplicate company symbol")
            symbols.add(company["symbol"])
    elif "status" in payload:
        object_fields(payload, {"status"}, set(), "$")
        if payload["status"] != "ok":
            fail("$.status", "expected ok")
    else:
        fail("$", "unrecognized reader API v1 response")


def load_fixture(path: Path) -> dict:
    """Unwrap fixture metadata for tests only; it is not part of any API."""
    try:
        content = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise ContractError(f"{path.name}: could not read JSON ({type(exc).__name__})") from None
    if isinstance(content, dict) and "fixture_description" in content:
        object_fields(content, {"fixture_description", "payload"}, set(), "fixture")
        text(content["fixture_description"], "fixture.fixture_description")
        if "synthetic" not in content["fixture_description"].lower():
            fail("fixture.fixture_description", "must identify synthetic test material")
        return content["payload"]
    return content


def main(argv=None) -> int:
    """CLI: check the given JSON files (default: contracts/fixtures/*.json); return 1 if any fails."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="*", type=Path, help="JSON responses or synthetic wrapped fixtures; defaults to committed fixtures")
    args = parser.parse_args(argv)
    paths = args.files or sorted((ROOT / "contracts" / "fixtures").glob("*.json"))
    if not paths:
        print("No contract fixtures found.", file=sys.stderr)
        return 1
    failed = False
    for path in paths:
        try:
            validate_response(load_fixture(path))
            print(f"PASS {path.name}")
        except ContractError as exc:
            failed = True
            print(f"FAIL {path.name}: {exc}", file=sys.stderr)
    print(f"Checked {len(paths)} reader API v1 response(s); no network calls made.")
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
