"""Local, read-only research prototype. No model calls, prices or trade execution.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import date, datetime, timezone
from http.server import BaseHTTPRequestHandler
import json
import math
import os
from pathlib import Path
import re
import threading
import time
from urllib import error, parse, request

try:
    from backend.http_limits import BoundedHTTPServer, PrivateHTTPSOriginPolicy, RequestLimiter, local_request_allowed
    from backend.sec_receipts import SubmissionsSnapshot
except ModuleNotFoundError:  # also preserve `python3 backend/research_api.py`
    from http_limits import BoundedHTTPServer, PrivateHTTPSOriginPolicy, RequestLimiter, local_request_allowed
    from sec_receipts import SubmissionsSnapshot


COMPANIES = (
    {"symbol": "NVDA", "name": "NVIDIA", "cik": "0001045810"},
    {"symbol": "MSFT", "name": "Microsoft", "cik": "0000789019"},
    {"symbol": "AAPL", "name": "Apple", "cik": "0000320193"},
    {"symbol": "AMZN", "name": "Amazon", "cik": "0001018724"},
    {"symbol": "GOOGL", "name": "Alphabet", "cik": "0001652044"},
    {"symbol": "GOOG", "name": "Alphabet Class C", "cik": "0001652044"},
    {"symbol": "META", "name": "Meta Platforms", "cik": "0001326801"},
    {"symbol": "TSLA", "name": "Tesla", "cik": "0001318605"},
    {"symbol": "COST", "name": "Costco", "cik": "0000909832"},
    {"symbol": "TSM", "name": "Taiwan Semiconductor Manufacturing Company Limited", "cik": "0001046179"},
    {"symbol": "ANT", "name": "Anthropic, PBC", "cik": "0002130357"},
    {"symbol": "AMD", "name": "Advanced Micro Devices", "cik": "0000002488"},
    {"symbol": "AVGO", "name": "Broadcom", "cik": "0001730168"},
)
COMPANY_BY_SYMBOL = {company["symbol"]: company for company in COMPANIES}
# Share classes retain their requested symbol but share issuer-level SEC filings.
# First catalog entry is canonical, preserving the existing GOOGL identity.
COMPANIES_BY_CIK = {
    cik: tuple(company for company in COMPANIES if company["cik"] == cik)
    for cik in dict.fromkeys(company["cik"] for company in COMPANIES)
}
CANONICAL_COMPANY_BY_CIK = {cik: companies[0] for cik, companies in COMPANIES_BY_CIK.items()}
# Explicit metadata-notice forms; inclusion does not establish document parsing,
# financial comparability or a supported generation/publication configuration.
FORMS = {"8-K", "8-K/A", "10-Q", "10-Q/A", "10-K", "10-K/A",
         "20-F", "6-K", "S-1", "S-1/A", "424B4", "FWP", "8-A12B"}
MAX_RESPONSE_BYTES = 3_000_000
MAX_LISTING_SUBMISSIONS_BYTES = 8_000_000
_SEC_ITEM_CODES = re.compile(r"[1-9]\.[0-9]{2}(?:,[1-9]\.[0-9]{2}){0,19}\Z", re.ASCII)
_SEC_NOTICES = (("2.02", "earnings_release"), ("4.02", "financial_statement_notice"),
                ("2.01", "acquisition_or_disposition"), ("1.01", "material_agreement"),
                ("5.02", "director_or_officer_notice"))
# Company Facts contains all tagged concepts for an issuer in one SEC response.
MAX_COMPANY_FACTS_BYTES = 20_000_000
MAX_ITEMS_PER_COMPANY = 3
CACHE_TTL_SECONDS = 300
FETCH_TIMEOUT_SECONDS = 5
MAX_QUERY_LENGTH = 256


class ResearchError(Exception):
    """A user-displayable, bounded error with no credentials or raw response."""


class SECDeadlineError(ResearchError):
    """The explicit source-check acquisition deadline was exhausted."""


class SECNotFound(ResearchError):
    """The fixed SEC endpoint reported that no resource exists."""


def _remaining(deadline, monotonic):
    if type(deadline) not in (int, float) or not math.isfinite(deadline):
        raise ResearchError("A finite absolute source deadline is required.")
    remaining = deadline - monotonic()
    if not math.isfinite(remaining) or remaining <= 0:
        raise SECDeadlineError("The bounded SEC acquisition deadline was reached.")
    return remaining


@contextmanager
def _deadline_lock(lock, deadline, monotonic):
    acquired = lock.acquire() if deadline is None else lock.acquire(timeout=_remaining(deadline, monotonic))
    if not acquired:
        raise SECDeadlineError("The bounded SEC metadata check could not acquire admission.")
    try:
        if deadline is not None:
            _remaining(deadline, monotonic)
        yield
    finally:
        lock.release()


def utc_now() -> str:
    """Current UTC time as an ISO-8601 string to the second, with a Z suffix."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def sec_current_report_notice(codes):
    """Recognize topics explicitly reported as SEC Form 8-K item codes."""
    if not isinstance(codes, str) or not _SEC_ITEM_CODES.fullmatch(codes):
        return None
    items = set(codes.split(","))
    return next((kind for code, kind in _SEC_NOTICES if code in items), None)


def valid_iso_timestamp(value: object) -> bool:
    """True for a timezone-aware ISO-8601 timestamp string of at most 40 characters."""
    if not isinstance(value, str) or len(value) > 40:
        return False
    try:
        stamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return stamp.tzinfo is not None
    except ValueError:
        return False


def valid_filing_date(value: object) -> bool:
    """True for a real calendar date written exactly as YYYY-MM-DD."""
    if not isinstance(value, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value):
        return False
    try:
        date.fromisoformat(value)
        return True
    except ValueError:
        return False


def validate_user_agent(value: str) -> str:
    """Return the stripped SEC User-Agent or raise ResearchError.

    SEC requires an operator name followed by a real contact email; placeholder
    domains (example.com and similar), control characters and lengths outside
    10-300 characters are refused.
    """
    value = value.strip()
    if not 10 <= len(value) <= 300 or any(ord(char) < 32 or ord(char) == 127 for char in value):
        raise ResearchError("Live SEC access requires SEC_USER_AGENT with an operator name and real contact.")
    email = re.search(r"[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})", value)
    if not email or any(word in email.group(0).lower() for word in ("example.com", "example.org", "example.net", "your-email", "your_email", "test@")):
        raise ResearchError("Set SEC_USER_AGENT to a descriptive operator name and your real email contact.")
    if not value[:email.start()].strip():
        raise ResearchError("SEC_USER_AGENT needs an operator name before the contact address.")
    return value


def parse_feed_query(query: str) -> tuple[list[str], str]:
    """Parse a /v1/feed query into (unique symbols, mode).

    Accepts only `symbols` (1-8 supported uppercase symbols, default NVDA,MSFT)
    and `mode` (demo or live, default demo), each at most once; anything else
    raises ResearchError.
    """
    if len(query) > MAX_QUERY_LENGTH:
        raise ResearchError("The feed query is too long.")
    values = parse.parse_qs(query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
    if set(values) - {"symbols", "mode"} or any(len(value) != 1 for value in values.values()):
        raise ResearchError("Use one symbols parameter and one mode parameter.")
    mode = values.get("mode", ["demo"])[0]
    if mode not in ("demo", "live"):
        raise ResearchError("Mode must be demo or live.")
    raw = values.get("symbols", ["NVDA,MSFT"])[0]
    parts = raw.split(",")
    if not 1 <= len(parts) <= 8 or any(part not in COMPANY_BY_SYMBOL for part in parts):
        raise ResearchError("Choose 1–8 supported, uppercase company symbols.")
    return list(dict.fromkeys(parts)), mode


def filing_url(cik: str, accession: str, primary_document: str) -> str:
    """Build the SEC Archives URL for a filing's primary document.

    The CIK, accession number and filename are validated first so SEC metadata
    can never inject an arbitrary path or host.
    """
    if not re.fullmatch(r"\d{10}", cik) or not re.fullmatch(r"\d{10}-\d{2}-\d{6}", accession):
        raise ResearchError("SEC returned an invalid filing identifier.")
    # Primary document is a filename, never an arbitrary remote URL/path.
    if not isinstance(primary_document, str) or not re.fullmatch(r"[A-Za-z0-9_.-]{1,200}", primary_document) or primary_document in {".", ".."}:
        raise ResearchError("SEC returned an invalid primary document name.")
    return f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}/{primary_document}"


class RequestThrottle:
    """At most one request start each second, across all handler threads."""
    def __init__(self):
        self.lock = threading.Lock()
        self.last_start = float("-inf")

    def wait(self, *, deadline=None, monotonic=None):
        """Block until one second has passed since the last request start.

        With a deadline, raises SECDeadlineError instead of sleeping past it.
        """
        clock = time.monotonic if monotonic is None else monotonic
        with _deadline_lock(self.lock, deadline, clock):
            delay = max(0.0, 1.0 - (clock() - self.last_start))
            if deadline is not None and delay >= _remaining(deadline, clock):
                raise SECDeadlineError("The bounded SEC metadata check cannot wait for its next source slot.")
            if delay:
                time.sleep(delay)
            if deadline is not None:
                _remaining(deadline, clock)
            self.last_start = clock()


class NoRedirect(request.HTTPRedirectHandler):
    """urllib redirect handler that refuses every redirect, so SEC responses are read only from the requested URL."""
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class SECClient:
    """Throttled SEC EDGAR JSON client for submissions and Company Facts.

    Requests share one-per-second throttling, never follow redirects and are
    size-bounded. Submissions are cached on disk per CIK for CACHE_TTL_SECONDS
    (5 minutes). The User-Agent is validated only when a live call is made.
    """
    def __init__(self, user_agent: str = "", cache_dir: Path | None = None, *, fetcher=None, monotonic=None):
        # Configuration is checked only on a live call; demo needs no identity.
        self.user_agent = user_agent
        self.cache_dir = cache_dir or Path(__file__).parent / ".cache" / "sec"
        self.throttle = RequestThrottle()
        self.fetcher = fetcher or self._network_fetch
        self.cache_lock = threading.Lock()
        self.monotonic = time.monotonic if monotonic is None else monotonic

    def _network_fetch(self, url: str, *, deadline=None, maximum_bytes=MAX_RESPONSE_BYTES) -> bytes:
        if deadline is None:
            self.throttle.wait()
        else:
            self.throttle.wait(deadline=deadline, monotonic=self.monotonic)
        req = request.Request(url, headers={"User-Agent": self.user_agent, "Accept": "application/json", "Accept-Encoding": "identity"})
        try:
            timeout = FETCH_TIMEOUT_SECONDS if deadline is None else min(FETCH_TIMEOUT_SECONDS, _remaining(deadline, self.monotonic))
            with request.build_opener(NoRedirect()).open(req, timeout=timeout) as response:
                if response.status != 200:
                    raise ResearchError("SEC returned an unexpected HTTP status.")
                body = response.read(maximum_bytes + 1) if deadline is None else self._read_before_deadline(response, url, deadline, maximum_bytes=maximum_bytes)
        except error.HTTPError as exc:
            exc.close()
            if exc.code == 404:
                raise SECNotFound("SEC access failed (HTTP 404); no sample content substituted.") from None
            raise ResearchError(f"SEC access failed (HTTP {exc.code}); no sample content substituted.") from None
        except (error.URLError, TimeoutError, OSError):
            if deadline is not None and self.monotonic() >= deadline:
                raise SECDeadlineError("The bounded SEC acquisition deadline was reached.") from None
            raise ResearchError("SEC is unavailable or the request timed out; no sample content substituted.") from None
        if len(body) > maximum_bytes:
            raise ResearchError("SEC response exceeded the supported size.")
        return body

    def _read_before_deadline(self, response, url, deadline, *, maximum_bytes=MAX_RESPONSE_BYTES):
        if response.geturl() != url or response.headers.get("Content-Encoding", "identity").strip().lower() not in {"", "identity"}:
            raise ResearchError("The bounded SEC response was redirected or compressed.")
        length = response.headers.get("Content-Length")
        declared = None
        if length is not None:
            try:
                declared = int(length)
                if not 0 <= declared <= maximum_bytes:
                    raise ValueError()
            except ValueError:
                raise ResearchError("The SEC response has an invalid or oversized declared length.") from None
        try:
            set_timeout = response.fp.raw._sock.settimeout
            read_chunk = response.read1
            if not callable(set_timeout) or not callable(read_chunk):
                raise AttributeError()
        except AttributeError:
            raise ResearchError("The SEC transport cannot honor the bounded read deadline.") from None
        parts, size = [], 0
        def completed_body():
            if declared is not None and size != declared:
                raise ResearchError("The SEC response ended before its declared body was complete.")
            return b"".join(parts)
        is_closed = getattr(response, "isclosed", lambda: False)
        while True:
            remaining = _remaining(deadline, self.monotonic)
            # HTTPResponse closes its file/socket immediately when read1 uses
            # the final Content-Length bytes. Do not reset a now-closed socket.
            if is_closed():
                return completed_body()
            set_timeout(min(FETCH_TIMEOUT_SECONDS, remaining))
            chunk = read_chunk(min(16_384, maximum_bytes + 1-size))
            _remaining(deadline, self.monotonic)
            if not chunk:
                return completed_body()
            size += len(chunk)
            if size > maximum_bytes or declared is not None and size > declared:
                raise ResearchError("SEC response exceeded the supported size.")
            parts.append(chunk)

    def submissions(self, company: dict) -> tuple[dict, str]:
        """Return (payload, retrieved_at) for a company's SEC submissions JSON."""
        # Preserve the existing reader/operator tuple API exactly.
        snapshot = self.submissions_snapshot(company)
        return snapshot.payload, snapshot.retrieved_at

    def submissions_snapshot(self, company: dict, *, deadline=None, maximum_bytes=MAX_RESPONSE_BYTES,
                             allow_cached=True) -> SubmissionsSnapshot:
        """Read a company's submissions JSON, from the 5-minute disk cache when allowed.

        Optional `deadline` (monotonic seconds) bounds the lock wait, throttle and read;
        `maximum_bytes` caps the response. A failed cache write is ignored; the
        returned snapshot records whether it came from cache or network.
        """
        if type(maximum_bytes) is not int or not 0 < maximum_bytes <= MAX_LISTING_SUBMISSIONS_BYTES:
            raise ResearchError("The SEC submissions read must have a supported byte bound.")
        if deadline is not None:
            _remaining(deadline, self.monotonic)
        self.user_agent = validate_user_agent(self.user_agent)
        path = self.cache_dir / f"{company['cik']}.json"
        # One cache lock also prevents simultaneous duplicate refreshes.
        with _deadline_lock(self.cache_lock, deadline, self.monotonic):
            try:
                if allow_cached and path.stat().st_size <= maximum_bytes + 1_000:
                    cached = json.loads(path.read_text(encoding="utf-8"))
                    age = time.time() - cached["cached_at_epoch"]
                    if math.isfinite(age) and 0 <= age < CACHE_TTL_SECONDS and valid_iso_timestamp(cached.get("retrieved_at")) and isinstance(cached.get("payload"), dict):
                        if deadline is not None:
                            _remaining(deadline, self.monotonic)
                        return SubmissionsSnapshot(cached["payload"], cached["retrieved_at"], "cached_snapshot")
            except (OSError, ValueError, TypeError, KeyError, OverflowError):
                pass
            url = f"https://data.sec.gov/submissions/CIK{company['cik']}.json"
            if deadline is not None:
                _remaining(deadline, self.monotonic)
            options = {} if deadline is None else {"deadline": deadline}
            if maximum_bytes != MAX_RESPONSE_BYTES:
                options["maximum_bytes"] = maximum_bytes
            body = self.fetcher(url, **options)
            if deadline is not None:
                _remaining(deadline, self.monotonic)
            if not isinstance(body, bytes) or len(body) > maximum_bytes:
                raise ResearchError("SEC response exceeded the supported size or format.")
            try:
                payload = json.loads(body)
            except (ValueError, UnicodeDecodeError):
                raise ResearchError("SEC returned unreadable JSON.") from None
            if not isinstance(payload, dict):
                raise ResearchError("SEC returned an unexpected submissions format.")
            retrieved = utc_now()
            envelope = {"cached_at_epoch": time.time(), "retrieved_at": retrieved, "payload": payload}
            try:
                self.cache_dir.mkdir(parents=True, exist_ok=True)
                temporary = path.with_suffix(".tmp")
                temporary.write_text(json.dumps(envelope, separators=(",", ":")), encoding="utf-8")
                temporary.replace(path)
            except OSError:
                # Cache failure does not turn actual retrieved data into fiction.
                pass
            if deadline is not None:
                _remaining(deadline, self.monotonic)
            return SubmissionsSnapshot(payload, retrieved, "network")

    def company_facts(self, cik: str, *, deadline: float) -> bytes:
        """Use the same SEC throttle and hard deadline for whole-entity facts."""
        url = company_facts_url(cik)
        self.user_agent = validate_user_agent(self.user_agent)
        _remaining(deadline, self.monotonic)
        body = self.fetcher(url, deadline=deadline, maximum_bytes=MAX_COMPANY_FACTS_BYTES)
        _remaining(deadline, self.monotonic)
        if not isinstance(body, bytes) or len(body) > MAX_COMPANY_FACTS_BYTES:
            raise ResearchError("SEC Company Facts exceeded the supported size or format.")
        return body


def company_facts_url(cik: str) -> str:
    """SEC Company Facts API URL for a supported issuer CIK; raises ResearchError otherwise."""
    if not isinstance(cik, str) or cik not in COMPANIES_BY_CIK:
        raise ResearchError("Choose a supported SEC issuer.")
    return f"https://data.sec.gov/api/xbrl/companyfacts/CIK{cik}.json"


def normalize_submissions(company: dict, payload: dict, retrieved_at: str) -> tuple[list[dict], list[str]]:
    """Turn SEC submissions JSON into metadata-only filing briefs and warnings.

    Keeps only supported forms, skips malformed or duplicate rows with a
    warning, and stops at MAX_ITEMS_PER_COMPANY (3) briefs. Each brief cites
    the form, filing date and accession fields; filing contents are not read.
    """
    if not valid_iso_timestamp(retrieved_at):
        raise ResearchError("SEC retrieval timestamp is missing or invalid.")
    try:
        recent = payload["filings"]["recent"]
    except (KeyError, TypeError):
        raise ResearchError("SEC submissions did not contain recent filing metadata.") from None
    keys = ("accessionNumber", "form", "filingDate", "primaryDocument")
    if not isinstance(recent, dict) or any(not isinstance(recent.get(key), list) for key in keys):
        raise ResearchError("SEC filing metadata arrays were missing or malformed.")
    length = len(recent["accessionNumber"])
    if length > 5_000 or any(len(recent[key]) != length for key in keys):
        raise ResearchError("SEC filing metadata arrays did not align.")
    acceptance = recent.get("acceptanceDateTime")
    if acceptance is not None and (not isinstance(acceptance, list) or len(acceptance) != length):
        raise ResearchError("SEC acceptance timestamps did not align with filings.")
    items, warnings, seen = [], [], set()
    source_url = f"https://data.sec.gov/submissions/CIK{company['cik']}.json"
    for index in range(length):
        form = recent["form"][index]
        if not isinstance(form, str) or form not in FORMS:
            continue
        accession = recent["accessionNumber"][index]
        filed = recent["filingDate"][index]
        primary = recent["primaryDocument"][index]
        try:
            doc_url = filing_url(company["cik"], accession, primary)
            if not valid_filing_date(filed):
                raise ResearchError("Invalid filing date.")
        except (ResearchError, TypeError):
            warnings.append(f"{company['symbol']}: skipped malformed filing metadata.")
            continue
        if accession in seen:
            continue
        seen.add(accession)
        published = acceptance[index] if acceptance and valid_iso_timestamp(acceptance[index]) else filed
        evidence = [
            {"id": "E1", "title": "SEC submissions: form field", "url": source_url, "published_at": published, "retrieved_at": retrieved_at, "excerpt": form},
            {"id": "E2", "title": "SEC submissions: filingDate field", "url": source_url, "published_at": published, "retrieved_at": retrieved_at, "excerpt": filed},
            {"id": "E3", "title": "SEC submissions: accessionNumber field", "url": source_url, "published_at": published, "retrieved_at": retrieved_at, "excerpt": accession},
        ]
        items.append({
            "id": f"sec:{company['cik']}:{accession}", "symbol": company["symbol"], "company_name": company["name"],
            "title": f"{company['symbol']}: Form {form} filed {filed}", "published_at": published, "retrieved_at": retrieved_at,
            "kind": "filing", "filing_url": doc_url,
            "summary": "A filing is listed in SEC submissions. Only filing metadata was retrieved; the document contents, business performance and investment implications have not been analyzed.",
            "facts": [
                {"text": f"SEC submissions lists form {form}.", "evidence_ids": ["E1"], "type": "fact"},
                {"text": f"The listed filing date is {filed}.", "evidence_ids": ["E2"], "type": "fact"},
                {"text": f"The accession number is {accession}.", "evidence_ids": ["E3"], "type": "fact"},
            ], "bull_case": [], "bear_case": [],
            "watch_next": [f"Original filing link (contents not fetched): {doc_url}",
                           "Read the original filing and any exhibits before drawing a company-performance conclusion.",
                           "This is a manually refreshed filing feed; no continuous monitoring or alerts are running."],
            "sources": evidence, "coverage": "metadata_only", "is_demo": False,
        })
        if len(items) >= MAX_ITEMS_PER_COMPANY:
            break
    return items, list(dict.fromkeys(warnings))


def demo_brief(company: dict) -> dict:
    """Return a clearly labelled fictional demo card for a company; it carries no real data."""
    source = {"id": "E1", "title": "FICTIONAL scenario — no external source", "url": f"https://example.invalid/fictional/{company['symbol'].lower()}",
              "published_at": "2026-01-01", "retrieved_at": utc_now(),
              "excerpt": "FICTIONAL SCENARIO: An imaginary company reports revenue growth of 12%, while its operating margin falls from 20% to 17%. This is invented learning material, not a statement about any listed company."}
    claim = lambda text, kind: {"text": text, "evidence_ids": ["E1"], "type": kind}
    return {
        "id": f"demo:fictional-margin-scenario-v1:{company['symbol']}", "symbol": company["symbol"], "company_name": company["name"],
        "title": f"DEMO · {company['symbol']} reading-list sample: fictional growth and margins",
        "published_at": source["published_at"], "retrieved_at": source["retrieved_at"], "kind": "earnings",
        "summary": f"Illustrative only. This invented example demonstrates a research card; it is not research or financial information about {company['name']}.",
        "facts": [claim("FICTIONAL scenario: an imaginary company has 12% revenue growth and operating margin falls from 20% to 17%.", "fact")],
        "bull_case": [claim("ILLUSTRATIVE interpretation: revenue growth could support a constructive view if its economics prove durable.", "interpretation")],
        "bear_case": [claim("ILLUSTRATIVE interpretation: lower operating margin could undermine the value of the reported growth.", "interpretation")],
        "watch_next": ["Fictional learning prompt: check what caused the margin change.", "Switch to Live SEC to request actual filing metadata; no automatic fallback occurs."],
        "sources": [source], "coverage": "illustrative", "is_demo": True,
    }


class ResearchService:
    """Builds the /v1/feed response in demo or live (SEC metadata only) mode."""
    def __init__(self, sec_client: SECClient):
        self.sec_client = sec_client

    def feed(self, symbols: list[str], mode: str) -> dict:
        """Return the feed payload for up to eight supported symbols.

        Demo mode returns fictional cards. Live mode fetches SEC submissions once per
        issuer CIK (share classes such as GOOG/GOOGL are merged under the first
        requested symbol); per-issuer failures become warnings, not errors.
        """
        if mode not in {"demo", "live"} or not symbols or len(symbols) > 8 or any(symbol not in COMPANY_BY_SYMBOL for symbol in symbols):
            raise ResearchError("Unsupported feed request.")
        items, warnings = [], []
        if mode == "demo":
            items = [demo_brief(COMPANY_BY_SYMBOL[symbol]) for symbol in dict.fromkeys(symbols)]
            warnings.append("DEMO: all cards contain original fictional scenarios. No actual company research or live data is shown.")
        else:
            warnings.append("Live coverage is SEC filing metadata only, limited to the latest three supported filings per selected issuer. Filing contents, exhibits, historical archives and investment implications are not analyzed. No alerts are running.")
            # Check once so eight missing-contact errors do not drown the UI.
            try:
                validate_user_agent(self.sec_client.user_agent)
            except ResearchError as exc:
                warnings.append(str(exc))
                return {"mode": mode, "generated_at": utc_now(), "items": [], "warnings": warnings}
            requested_by_cik = {}
            for symbol in dict.fromkeys(symbols):
                requested_by_cik.setdefault(COMPANY_BY_SYMBOL[symbol]["cik"], []).append(symbol)
            for requested in requested_by_cik.values():
                # One stable SEC filing ID per issuer/accession. Use the first
                # requested class as the presentation symbol, never rewrite a
                # GOOG-only request to the legacy canonical GOOGL catalog entry.
                symbol = requested[0]
                company = COMPANY_BY_SYMBOL[symbol]
                aliases = COMPANIES_BY_CIK[company["cik"]]
                if len(aliases) > 1:
                    names = ", ".join(entry["symbol"] for entry in aliases)
                    warnings.append(f"{names} share issuer-level SEC filings (CIK {company['cik']}); filings are shown once under requested symbol {symbol}. No share-class-specific price or performance is supplied.")
                try:
                    payload, retrieved = self.sec_client.submissions(company)
                    briefs, notes = normalize_submissions(company, payload, retrieved)
                    items.extend(briefs)
                    warnings.extend(notes)
                except ResearchError as exc:
                    warnings.append(f"{symbol}: {exc}")
            items.sort(key=lambda item: (item["published_at"], item["id"]), reverse=True)
        return {"mode": mode, "generated_at": utc_now(), "items": items, "warnings": list(dict.fromkeys(warnings))}


def make_handler(service: ResearchService, *, limiter=None, request_policy=None, maximum_request_body_bytes=0,
                 extra_post_paths=()):
    """Build the BaseHTTPRequestHandler class for the research reader.

    Every request passes the rate limiter and origin policy before routing.
    Bodies are refused unless the request is a POST to an allowed path and
    within `maximum_request_body_bytes` (0-4096). Errors are generic JSON with
    no reflected input. GET routes: /health, /v1/companies, /v1/feed.
    """
    if request_policy is not None and not isinstance(request_policy, PrivateHTTPSOriginPolicy):
        raise ValueError("Select an explicit typed private HTTPS origin policy.")
    if type(maximum_request_body_bytes) is not int or not 0 <= maximum_request_body_bytes <= 4096:
        raise ValueError("Configure a bounded request-body allowance from 0 through 4096 bytes.")
    post_paths = {"/assistant/v1/questions", "/assistant/v1/research", *extra_post_paths}
    allowed_origin = local_request_allowed if request_policy is None else request_policy.allows
    limiter = RequestLimiter() if limiter is None else limiter
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        server_version = "ResearchPrototype/0.1"
        sys_version = ""

        def setup(self):
            super().setup()
            self.connection.settimeout(10)

        def parse_request(self):
            # Called for every received request line, before routing or body
            # parsing. The actual socket peer is the only rate-limit identity.
            decision = limiter.check(self.client_address[0])
            if not decision.allowed:
                self.request_version = "HTTP/1.1"
                self.command, self.requestline = None, ""
                self.send_json(429, {"error": "Request rate limit reached; retry later."}, retry_after=decision.retry_after)
                return False
            if not super().parse_request():
                return False
            if not allowed_origin(self.headers, server_port=getattr(self.server, "server_port", None)):
                self.send_json(403, {"error": "This local reader does not permit that request origin."})
                return False
            lengths = self.headers.get_all("Content-Length", [])
            if self.headers.get_all("Transfer-Encoding", []) or len(lengths) > 1 or (lengths and re.fullmatch(r"[0-9]{1,10}", lengths[0], re.ASCII) is None):
                self.send_json(400, {"error": "Request bodies and ambiguous framing are not supported."})
                return False
            length = int(lengths[0]) if lengths else 0
            # The base parser collapses leading // in self.path. Body admission
            # binds the literal request target, not that normalized alias.
            literal_target = self.requestline.split()[1]
            if length and (length > maximum_request_body_bytes or self.command != "POST" or literal_target not in post_paths):
                self.send_json(400, {"error": "Request bodies and ambiguous framing are not supported."})
                return False
            return True

        def handle_expect_100(self):
            self.send_json(417, {"error": "Request bodies are not supported by this reader."})
            return False

        def send_error(self, code, message=None, explain=None):
            # No reflected path/method, HTML, traceback or provider detail.
            self.send_json(code, {"error": "The HTTP request was rejected."})

        def send_json(self, status: int, payload: dict, *, retry_after=None):
            data = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Connection", "close")
            self.close_connection = True
            if retry_after is not None:
                self.send_header("Retry-After", str(retry_after))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if len(self.path) > 512:
                self.send_json(400, {"error": "Request URL is too long."})
                return
            try:
                target = parse.urlsplit(self.path)
                if target.scheme or target.netloc or target.fragment:
                    raise ResearchError("Only origin-form reader paths are supported.")
                if target.path == "/health" and not target.query:
                    self.send_json(200, {"status": "ok"})
                elif target.path == "/v1/companies" and not target.query:
                    self.send_json(200, {"companies": list(COMPANIES)})
                elif target.path == "/v1/feed":
                    symbols, mode = parse_feed_query(target.query)
                    self.send_json(200, service.feed(symbols, mode))
                else:
                    self.send_json(404, {"error": "Endpoint not found."})
            except (ResearchError, ValueError):
                self.send_json(400, {"error": "Use supported symbols and mode=demo or mode=live; duplicate or unknown parameters are not accepted."})
            except Exception:
                # Never send tracebacks, source bodies, contact details or paths.
                self.send_json(500, {"error": "The research request could not be completed."})

        def log_message(self, format, *args):
            # No raw URL, query, headers or operator contact in local logs.
            pass

    return Handler


def main():
    """CLI entry point: serve the read-only research prototype on loopback (default port 8787)."""
    parser = argparse.ArgumentParser(description="Local read-only research prototype")
    parser.add_argument("--host", choices=["127.0.0.1", "localhost"], default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--cache-dir", type=Path, default=None)
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("Port must be between 1 and 65535.")
    client = SECClient(user_agent=os.environ.get("SEC_USER_AGENT", ""), cache_dir=args.cache_dir)
    server = BoundedHTTPServer((args.host, args.port), make_handler(ResearchService(client)))
    print(f"Research prototype listening at http://{args.host}:{args.port}; demo available, live requires your SEC_USER_AGENT.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
