#!/usr/bin/env python3
"""Push Kea's finished research from the private Mac to Supabase, and drain the analysis queue.

December 9, 2026 launch decision: nobody connects to the Mac. The Mac researches, and this script
(run by launchd every two minutes) pushes the results out with the service role key:

  a. GET /owner/v1/analyst-desk          -> upsert kea_calls, delete calls no longer on the desk
  b. GET /owner/v1/analyst-memo?ticker=  -> upsert kea_memos when the call changed or the row is missing
  c. GET /owner/v1/analyst-news?ticker=  -> upsert kea_news (finished scans only, when changed)
     GET /owner/v1/analyst-lenses        -> kea_desk 'lenses'; kea_desk 'meta' every run
  d. analysis_requests (queued/running)  -> poll or start one run on the server at a time

Configuration comes from the environment and/or `--env PATH` (KEY=VALUE lines; the file wins):
SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, KEA_SERVER_URL, KEA_OWNER_TOKEN_FILE (JSON with
`session_token`). The token and the service key are never printed or logged.

Python standard library only. Exit status 0 on success; 1 with a one-line reason on failure;
2 for a configuration error. `--dry-run` reads both sides and prints what it would write (counts
and tickers only) without writing anything or starting a run.
"""
from __future__ import annotations

import argparse
from datetime import date, datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time
from urllib import error as urlerror
from urllib import parse, request

TICKER = re.compile(r"[A-Z][A-Z0-9.\-]{0,9}")
CIK = re.compile(r"[0-9]{10}")
ISO_DATE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
LABELS = frozenset({"Strong Buy", "Buy", "Hold", "Avoid", "Strong Avoid"})
SERVER_ACTIVE = frozenset({"queued", "reading", "researching", "writing", "checking"})
FRESH_DAYS = 7
TIMEOUT_SECONDS = 20
MAX_RESPONSE_BYTES = 8 * 1024 * 1024
MAX_CALL_BYTES = 16_000          # kea_calls.call is checked at 16,384 bytes in the database
MAX_MEMO_BYTES = 250_000         # kea_memos.memo at 262,144
MAX_SCAN_BYTES = 125_000         # kea_news.scan and kea_desk.value at 131,072
DESK_ROUTE = "/owner/v1/analyst-desk"
MEMO_ROUTE = "/owner/v1/analyst-memo"
NEWS_ROUTE = "/owner/v1/analyst-news"
LENSES_ROUTE = "/owner/v1/analyst-lenses"
RUNS_ROUTE = "/owner/v1/analyst-runs"


class SyncError(RuntimeError):
    """A failure whose message is safe to print: never a key, token or response body."""


class ConfigError(SyncError):
    pass


# ---------------------------------------------------------------------------
# Validation: every value that reaches a URL passes one of these first
# ---------------------------------------------------------------------------

def valid_ticker(value) -> bool:
    return isinstance(value, str) and TICKER.fullmatch(value) is not None


def valid_cik(value) -> bool:
    return isinstance(value, str) and CIK.fullmatch(value) is not None


def require_ticker(value) -> str:
    if not valid_ticker(value):
        raise SyncError("Refused an invalid ticker.")
    return value


def require_id(value) -> int:
    if type(value) is not int or not 0 < value < 2 ** 63:
        raise SyncError("Refused an invalid request id.")
    return value


def iso_date(value) -> str | None:
    if isinstance(value, str) and ISO_DATE.fullmatch(value[:10]):
        try:
            date.fromisoformat(value[:10])
            return value[:10]
        except ValueError:
            return None
    return None


def iso_timestamp(value) -> str | None:
    if not isinstance(value, str) or len(value) > 40:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def stamp(moment: datetime) -> str:
    return moment.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


# Legal suffixes that SEC names carry and people don't say ("Amazon Com", "Alphabet Inc.", "Eli Lilly & Co").
_NAME_SUFFIXES = frozenset({"inc", "incorporated", "com", "corp", "corporation", "co", "ltd", "limited", "plc"})


def display_name(name: str) -> str:
    """The company as people say it: trailing legal suffixes (and a dangling "&") dropped, never to nothing."""
    # SEC tags the registrant's state or a re-registration after the name: "/NEW/", "/DE/", "/MD".
    words = [w for w in name.split() if not re.fullmatch(r"/[A-Za-z]{1,4}/?", w)] or name.split()
    while len(words) > 1 and (words[-1].lower().strip(".,") in _NAME_SUFFIXES or words[-1] in ("&", "and")):
        words.pop()
    return " ".join(words).rstrip(",") or name


def fingerprint(value) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()


def compact(value) -> bytes:
    return json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode()


def clip(text, limit: int) -> str | None:
    if not isinstance(text, str):
        return None
    text = " ".join(text.split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

def read_env_file(path: Path) -> dict:
    values = {}
    try:
        lines = Path(path).read_text().splitlines()
    except OSError:
        raise ConfigError("The env file could not be read.") from None
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key.startswith("export "):
            key = key[len("export "):].strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        values[key] = value
    return values


def _base_url(raw, name: str, *, allow_path: bool) -> str:
    if not isinstance(raw, str) or not raw.strip():
        raise ConfigError(f"{name} is not set.")
    parts = parse.urlsplit(raw.strip())
    loopback = parts.hostname in {"localhost", "127.0.0.1", "::1"}
    if parts.scheme != "https" and not (parts.scheme == "http" and loopback):
        raise ConfigError(f"{name} must be an https URL (http only for this machine).")
    if not parts.hostname or parts.username or parts.password or parts.query or parts.fragment:
        raise ConfigError(f"{name} must be a plain base URL.")
    path = parts.path.rstrip("/")
    if path and not allow_path:
        raise ConfigError(f"{name} must not have a path.")
    if path and not re.fullmatch(r"(/[A-Za-z0-9._~\-]+)+", path):
        raise ConfigError(f"{name} has an unsupported path.")
    return f"{parts.scheme}://{parts.netloc}{path}"


def _secret(value, name: str) -> str:
    if not isinstance(value, str) or not 1 <= len(value) <= 4096 or any(not 33 <= ord(c) <= 126 for c in value):
        raise ConfigError(f"{name} is missing or malformed.")
    return value


class Config:
    def __init__(self, values: dict):
        self.supabase_url = _base_url(values.get("SUPABASE_URL"), "SUPABASE_URL", allow_path=False)
        self.service_key = _secret(values.get("SUPABASE_SERVICE_ROLE_KEY"), "SUPABASE_SERVICE_ROLE_KEY")
        self.server_url = _base_url(values.get("KEA_SERVER_URL"), "KEA_SERVER_URL", allow_path=True)
        token_file = values.get("KEA_OWNER_TOKEN_FILE")
        if not token_file:
            raise ConfigError("KEA_OWNER_TOKEN_FILE is not set.")
        try:
            session = json.loads(Path(token_file).expanduser().read_text())
        except (OSError, ValueError):
            raise ConfigError("The owner token file could not be read.") from None
        self.owner_token = _secret(session.get("session_token") if isinstance(session, dict) else None, "The owner session token")

    def secrets(self) -> tuple:
        return (self.service_key, self.owner_token)

    def __repr__(self):  # never the secrets
        return f"Config(supabase_url={self.supabase_url!r}, server_url={self.server_url!r})"


def load_config(env_path: str | None, environ=None) -> Config:
    values = dict(os.environ if environ is None else environ)
    if env_path:
        values.update(read_env_file(Path(env_path).expanduser()))
    return Config(values)


# ---------------------------------------------------------------------------
# HTTP: one injectable transport, (method, url, headers, body, timeout) -> (status, body)
# ---------------------------------------------------------------------------

class _NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def urllib_transport(method: str, url: str, headers: dict, body: bytes | None, timeout: float) -> tuple[int, bytes]:
    req = request.Request(url, data=body, method=method, headers=headers)
    opener = request.build_opener(request.ProxyHandler({}), _NoRedirect())
    try:
        with opener.open(req, timeout=timeout) as response:
            data = response.read(MAX_RESPONSE_BYTES + 1)
            if len(data) > MAX_RESPONSE_BYTES:
                raise SyncError("A response was larger than expected.")
            return response.status, data
    except urlerror.HTTPError as exc:
        try:
            data = exc.read(64 * 1024)
        except Exception:
            data = b""
        finally:
            exc.close()
        return exc.code, data
    except SyncError:
        raise
    except (urlerror.URLError, TimeoutError, OSError):
        raise SyncError(f"Could not reach {parse.urlsplit(url).hostname}.") from None


class Clients:
    """The two sides: the private Kea server (owner token) and Supabase PostgREST (service key)."""

    def __init__(self, config: Config, transport=urllib_transport, sleep=time.sleep):
        self.config = config
        self.transport = transport
        self.sleep = sleep

    # -- private Kea server ---------------------------------------------------
    def server(self, method: str, route: str, *, ticker: str | None = None, payload=None) -> tuple[int, object]:
        url = self.config.server_url + route
        if ticker is not None:
            url += "?ticker=" + parse.quote(require_ticker(ticker), safe="")
        headers = {"Authorization": "Bearer " + self.config.owner_token, "Accept": "application/json"}
        body = None
        if payload is not None:
            body = compact(payload)
            headers["Content-Type"] = "application/json"
        for attempt in range(2):
            status, data = self.transport(method, url, headers, body, TIMEOUT_SECONDS)
            if status == 429 and attempt == 0:
                self.sleep(5)  # the owner handler's token bucket refills at one request a second
                continue
            break
        return status, _json_or_none(data)

    def server_json(self, route: str, *, ticker: str | None = None, missing_ok: bool = True):
        status, data = self.server("GET", route, ticker=ticker)
        if status == 200 and isinstance(data, dict):
            return data
        if status == 404 and missing_ok:
            return None
        raise SyncError(f"The Kea server answered {status} for {route}.")

    # -- Supabase PostgREST ---------------------------------------------------
    def rest(self, method: str, table: str, query: list[tuple[str, str]] | None = None, payload=None,
             prefer: str | None = None) -> tuple[int, object]:
        if not re.fullmatch(r"[a-z_]{1,40}", table):
            raise SyncError("Refused an invalid table name.")
        url = f"{self.config.supabase_url}/rest/v1/{table}"
        if query:
            url += "?" + "&".join(f"{parse.quote(k, safe='')}={parse.quote(v, safe='')}" for k, v in query)
        headers = {"apikey": self.config.service_key, "Authorization": "Bearer " + self.config.service_key,
                   "Accept": "application/json"}
        body = None
        if payload is not None:
            body = compact(payload)
            headers["Content-Type"] = "application/json"
        if prefer:
            headers["Prefer"] = prefer
        status, data = self.transport(method, url, headers, body, TIMEOUT_SECONDS)
        if status >= 300:
            raise SyncError(f"Supabase answered {status} for {method} {table}.")
        return status, _json_or_none(data)

    def select(self, table: str, query: list[tuple[str, str]]) -> list:
        _, rows = self.rest("GET", table, query)
        if not isinstance(rows, list):
            raise SyncError(f"Supabase returned an unexpected {table} listing.")
        return [row for row in rows if isinstance(row, dict)]

    def upsert(self, table: str, rows: list, conflict: str) -> None:
        if rows:
            self.rest("POST", table, [("on_conflict", conflict)], rows, prefer="resolution=merge-duplicates,return=minimal")

    def update_request(self, request_id: int, expected_status: str, fields: dict) -> None:
        if expected_status not in ("queued", "running"):
            raise SyncError("Refused an unexpected request status.")
        self.rest("PATCH", "analysis_requests",
                  [("id", f"eq.{require_id(request_id)}"), ("status", f"eq.{expected_status}")],
                  fields, prefer="return=minimal")

    def delete_calls(self, tickers: list[str]) -> None:
        if not tickers:
            return
        listed = ",".join(f'"{require_ticker(t)}"' for t in tickers)
        self.rest("DELETE", "kea_calls", [("ticker", f"in.({listed})")], prefer="return=minimal")


def _json_or_none(data: bytes):
    try:
        return json.loads(data.decode("utf-8")) if data else None
    except (ValueError, UnicodeError):
        return None


# ---------------------------------------------------------------------------
# State: what was last uploaded, so unchanged memos, scans and lenses aren't sent again
# ---------------------------------------------------------------------------

def default_state_path(env_path: str | None) -> Path:
    if env_path:
        return Path(env_path).expanduser().resolve().parent / "kea-supabase-sync-state.json"
    return Path.home() / ".kea-supabase-sync-state.json"


def load_state(path: Path) -> dict:
    try:
        state = json.loads(path.read_text())
    except (OSError, ValueError):
        return {"memos": {}, "news": {}, "lenses": None}
    if not isinstance(state, dict):
        return {"memos": {}, "news": {}, "lenses": None}
    state.setdefault("memos", {})
    state.setdefault("news", {})
    state.setdefault("lenses", None)
    return state


def save_state(path: Path, state: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=path.name, suffix=".tmp")
    try:
        os.fchmod(handle, 0o600)
        with os.fdopen(handle, "w") as stream:
            json.dump(state, stream, indent=1, sort_keys=True)
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


# ---------------------------------------------------------------------------
# The sync
# ---------------------------------------------------------------------------

class Sync:
    def __init__(self, clients: Clients, state: dict, *, dry_run=False, now=utc_now, log=None):
        self.c = clients
        self.state = state
        self.dry_run = dry_run
        self.now = now
        secrets = tuple(s for s in clients.config.secrets() if s)
        sink = log or (lambda line: print(line, file=sys.stderr))

        def safe_log(line: str) -> None:
            for secret in secrets:  # defence in depth: nothing here should ever carry one
                line = line.replace(secret, "[redacted]")
            sink(line)
        self.log = safe_log
        self.problems: list[str] = []
        self.summary: dict[str, list] = {}

    def note(self, key: str, ticker_or_text) -> None:
        self.summary.setdefault(key, []).append(ticker_or_text)

    def run(self) -> dict:
        desk = self.c.server_json(DESK_ROUTE, missing_ok=False)
        if desk.get("schema_version") != "analyst-desk-v1" or not isinstance(desk.get("companies"), list):
            raise SyncError("The Kea server returned an unexpected desk.")
        calls = self.sync_calls(desk)
        self.sync_memos(calls)
        self.sync_news(calls)
        self.sync_lenses()
        self.sync_meta(desk)
        self.drain_queue(desk, calls)
        if self.dry_run:
            for key in sorted(self.summary):
                items = self.summary[key]
                self.log(f"would {key}: {len(items)}" + (f" ({', '.join(map(str, items))})" if items else ""))
        return self.summary

    # a. calls ----------------------------------------------------------------
    def sync_calls(self, desk: dict) -> dict:
        now = stamp(self.now())
        rows, calls = [], {}
        for position, company in enumerate(desk["companies"]):
            if not isinstance(company, dict):
                continue
            ticker = company.get("ticker")
            if not valid_ticker(ticker):
                self.problems.append("a desk row had an invalid ticker")
                continue
            cik = company.get("cik")
            name = company.get("company")
            label = company.get("label")
            if (cik is not None and not valid_cik(cik)) or not isinstance(name, str) or not 1 <= len(name) <= 200 \
                    or label not in LABELS or len(compact(company)) > MAX_CALL_BYTES:
                self.problems.append(f"{ticker}'s desk row was not valid for kea_calls")
                continue
            name = display_name(name)
            company = {**company, "company": name}
            calls[ticker] = company
            rows.append({"ticker": ticker, "cik": cik, "company": name, "call": company, "label": label,
                         "written_on": iso_date(company.get("written_on")), "price_date": iso_date(company.get("price_date")),
                         "position": position, "updated_at": now})
        existing = {row.get("ticker") for row in self.c.select("kea_calls", [("select", "ticker")])}
        # A desk that comes back empty is never taken as "remove everything".
        removed = sorted(t for t in existing if valid_ticker(t) and t not in calls) if calls else []
        for row in rows:
            self.note("upsert kea_calls", row["ticker"])
        for ticker in removed:
            self.note("delete kea_calls", ticker)
            self.state["memos"].pop(ticker, None)
        if not self.dry_run:
            self.c.upsert("kea_calls", rows, "ticker")
            self.c.delete_calls(removed)
        return calls

    # b. memos ----------------------------------------------------------------
    def sync_memos(self, calls: dict) -> None:
        stored = {row.get("ticker"): row.get("written_on") for row in self.c.select("kea_memos", [("select", "ticker,written_on")])}
        for ticker, company in calls.items():
            written_on = iso_date(company.get("written_on"))
            seen = self.state["memos"].get(ticker) or {}
            changed = ticker not in stored or stored[ticker] != written_on or seen.get("call") != fingerprint(company)
            if not changed:
                continue
            memo = self.c.server_json(MEMO_ROUTE, ticker=ticker)
            if memo is None:
                continue
            if memo.get("ticker") != ticker or len(compact(memo)) > MAX_MEMO_BYTES:
                self.problems.append(f"{ticker}'s memo was not valid for kea_memos")
                continue
            if isinstance(memo.get("company"), str):
                memo = {**memo, "company": display_name(memo["company"])}
            digest = fingerprint(memo)
            if ticker in stored and stored[ticker] == written_on and seen.get("memo") == digest:
                self.state["memos"][ticker] = {**seen, "call": fingerprint(company)}
                continue
            self.note("upsert kea_memos", ticker)
            if not self.dry_run:
                self.c.upsert("kea_memos", [{"ticker": ticker, "memo": memo, "written_on": iso_date(memo.get("written_on")) or written_on,
                                             "updated_at": stamp(self.now())}], "ticker")
                self.state["memos"][ticker] = {"call": fingerprint(company), "memo": digest, "written_on": written_on}

    # c. news, lenses, meta -----------------------------------------------------
    def sync_news(self, calls: dict) -> None:
        stored = {row.get("ticker") for row in self.c.select("kea_news", [("select", "ticker")])}
        for ticker in calls:
            scan = self.c.server_json(NEWS_ROUTE, ticker=ticker)
            # Only finished scans: a running or failed record would replace good news with nothing.
            if scan is None or scan.get("status") != "done" or scan.get("ticker") != ticker:
                continue
            scan = {**scan, "cost_usd": None}  # what a scan cost stays on the Mac
            if len(compact(scan)) > MAX_SCAN_BYTES:
                self.problems.append(f"{ticker}'s news scan was too large for kea_news")
                continue
            digest = fingerprint(scan)
            if ticker in stored and self.state["news"].get(ticker) == digest:
                continue
            self.note("upsert kea_news", ticker)
            if not self.dry_run:
                self.c.upsert("kea_news", [{"ticker": ticker, "scan": scan,
                                            "scanned_at": iso_timestamp(scan.get("scanned_at")) or stamp(self.now())}], "ticker")
                self.state["news"][ticker] = digest

    def sync_lenses(self) -> None:
        try:
            lenses = self.c.server_json(LENSES_ROUTE)
        except SyncError:
            lenses = None  # the server answers 503 when the lenses can't be computed; try next time
        if lenses is None or len(compact(lenses)) > MAX_SCAN_BYTES:
            return
        digest = fingerprint(lenses)
        if self.state.get("lenses") == digest:
            return
        self.note("upsert kea_desk", "lenses")
        if not self.dry_run:
            self.c.upsert("kea_desk", [{"key": "lenses", "value": lenses, "updated_at": stamp(self.now())}], "key")
            self.state["lenses"] = digest

    def sync_meta(self, desk: dict) -> None:
        budget = desk.get("budget") if isinstance(desk.get("budget"), dict) else {}
        # Whether a run can start, never how many dollars are left.
        meta = {"generated_at": iso_timestamp(desk.get("generated_at")), "synced_at": stamp(self.now()),
                "budget_can_run": budget.get("can_run") is True}
        self.note("upsert kea_desk", "meta")
        if not self.dry_run:
            self.c.upsert("kea_desk", [{"key": "meta", "value": meta, "updated_at": stamp(self.now())}], "key")

    # d. queue ----------------------------------------------------------------
    def drain_queue(self, desk: dict, calls: dict) -> None:
        rows = self.c.select("analysis_requests", [("select", "id,ticker,cik,status,created_at,started_at"),
                                                   ("status", "in.(queued,running)"), ("order", "created_at.asc"),
                                                   ("limit", "100")])
        server_busy = any(isinstance(r, dict) and r.get("status") in SERVER_ACTIVE for r in desk.get("runs") or [])
        running_here = False
        for row in [r for r in rows if r.get("status") == "running"]:
            if not self._valid_row(row):
                continue
            if self.poll(row):
                running_here = True
        can_run = isinstance(desk.get("budget"), dict) and desk["budget"].get("can_run") is True
        coverage = {item.get("ticker"): item.get("cik") for item in desk.get("can_analyze") or [] if isinstance(item, dict)}
        started = False
        today = self.now().date()
        for row in [r for r in rows if r.get("status") == "queued"]:
            if not self._valid_row(row):
                continue
            ticker = row["ticker"]
            company = calls.get(ticker)
            written = iso_date(company.get("written_on")) if company else None
            if written and today - date.fromisoformat(written) <= timedelta(days=FRESH_DAYS):
                self.finish(row, "queued", "published", step="Kea's call is already current.")
                continue
            if started or running_here or server_busy:
                continue  # one at a time; it stays in line
            if not can_run:
                reason = "Kea's analysis budget can't cover another full analysis right now. Try again later."
                self.finish(row, "queued", "declined", step=reason, error=reason)
                continue
            cik = row.get("cik") if valid_cik(row.get("cik")) else None
            cik = cik or (company or {}).get("cik") or coverage.get(ticker)
            cik = cik if valid_cik(cik) else None
            started = self.start(row, cik)

    def _valid_row(self, row: dict) -> bool:
        if type(row.get("id")) is not int or row["id"] <= 0 or not valid_ticker(row.get("ticker")):
            self.problems.append("a queued request had an invalid id or ticker")
            return False
        return True

    def poll(self, row: dict) -> bool:
        """Updates a running request from the server's run. True while it's still running."""
        status, data = self.c.server("GET", RUNS_ROUTE, ticker=row["ticker"])
        if status != 200 or not isinstance(data, dict):
            raise SyncError(f"The Kea server answered {status} for {RUNS_ROUTE}.")
        run = data.get("run")
        if not isinstance(run, dict):
            self.finish(row, "running", "failed", step="The analysis didn't start on Kea's server.",
                        error="The analysis didn't start. Try again later.")
            return False
        if run.get("status") in SERVER_ACTIVE:
            step = clip(run.get("step"), 200)
            self.note("update running request", row["ticker"])
            if not self.dry_run and step:
                self.c.update_request(row["id"], "running", {"step": step})
            return True
        if run.get("status") == "published":
            self.finish(row, "running", "published", step="Published.")
        else:
            reason = clip(run.get("step"), 300) or "The analysis failed before it could be checked."
            self.finish(row, "running", "failed", step=clip(reason, 200), error=reason)
        return False

    def start(self, row: dict, cik: str | None) -> bool:
        ticker = row["ticker"]
        self.note("start analysis", ticker)
        if self.dry_run:
            return True
        status, data = self.c.server("POST", RUNS_ROUTE, payload={"ticker": ticker, "cik": cik})
        run = data.get("run") if isinstance(data, dict) else None
        message = data.get("error") if isinstance(data, dict) and isinstance(data.get("error"), str) else ""
        if status == 202 and isinstance(run, dict):
            self.c.update_request(row["id"], "queued", {"status": "running", "started_at": stamp(self.now()),
                                                        "step": clip(run.get("step"), 200) or "Waiting to start."})
            return True
        if status == 409 and f"analysis of {ticker} is already running" in message:
            self.c.update_request(row["id"], "queued", {"status": "running", "started_at": stamp(self.now()),
                                                        "step": "Reading the company's filings."})
            return True
        if status == 409 and "already analyzing" in message:
            return True  # the server is busy with another company; this one stays in line
        if status in (400, 409):
            # The server's refusal reasons (coverage, CIK, budget) are written to be shown; a 400 is not.
            reason = (clip(message, 200) if status == 409 else None) or "Kea can't analyze this company right now."
            self.finish(row, "queued", "declined", step=reason, error=reason)
            return False
        raise SyncError(f"The Kea server answered {status} when starting an analysis.")

    def finish(self, row: dict, expected: str, status: str, *, step: str | None = None, error: str | None = None) -> None:
        self.note(f"mark {status}", row["ticker"])
        if self.dry_run:
            return
        fields = {"status": status, "finished_at": stamp(self.now()), "step": clip(step, 200), "error": clip(error, 300)}
        if expected == "queued" and status == "published":
            fields["started_at"] = stamp(self.now())
        self.c.update_request(row["id"], expected, fields)


# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

def main(argv=None, *, transport=urllib_transport, environ=None, now=utc_now, out=None, sleep=time.sleep) -> int:
    out = out or (lambda line: print(line, file=sys.stderr))
    parser = argparse.ArgumentParser(description="Push Kea's published research to Supabase and drain the analysis queue.")
    parser.add_argument("--env", help="KEY=VALUE file with SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, KEA_SERVER_URL, KEA_OWNER_TOKEN_FILE")
    parser.add_argument("--state", help="where to remember what was uploaded (default: beside the env file)")
    parser.add_argument("--dry-run", action="store_true", help="print what would be written; write nothing, start nothing")
    parser.add_argument("--force", action="store_true", help="forget what was uploaded and send every memo, scan and lens again")
    args = parser.parse_args(argv)
    secrets: tuple = ()
    try:
        config = load_config(args.env, environ)
        secrets = config.secrets()
        state_path = Path(args.state).expanduser() if args.state else default_state_path(args.env)
        state = {"memos": {}, "news": {}, "lenses": None} if args.force else load_state(state_path)
        printer = (lambda line: print(line)) if args.dry_run else out
        sync = Sync(Clients(config, transport, sleep), state, dry_run=args.dry_run, now=now, log=printer)
        sync.run()
        if not args.dry_run:
            save_state(state_path, state)
        if sync.problems:
            out("kea-supabase-sync: " + "; ".join(dict.fromkeys(sync.problems)))
            return 1
        return 0
    except ConfigError as exc:
        out(_scrub(f"kea-supabase-sync: {exc}", secrets))
        return 2
    except SyncError as exc:
        out(_scrub(f"kea-supabase-sync: {exc}", secrets))
        return 1
    except Exception as exc:  # never a traceback: it could carry a header
        out(_scrub(f"kea-supabase-sync: unexpected {type(exc).__name__}", secrets))
        return 1


def _scrub(line: str, secrets) -> str:
    for secret in secrets:
        if secret:
            line = line.replace(secret, "[redacted]")
    return line


if __name__ == "__main__":
    sys.exit(main())
