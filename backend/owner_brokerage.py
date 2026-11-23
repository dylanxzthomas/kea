"""Read-only, single-owner brokerage snapshots from a SnapTrade Personal account."""
from base64 import b64encode
from collections import OrderedDict
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
import hashlib
import hmac
from http.client import HTTPException
import json
import re
import threading
import time
from urllib import error, request
from urllib.parse import parse_qs, urlencode, urlsplit
from uuid import UUID

from .research_api import NoRedirect, utc_now


BROKERAGE_ROUTE = "/owner/v1/brokerage"
BROKERAGE_HISTORY_ROUTE = "/owner/v1/brokerage-history"
BROKERAGE_CONNECT_ROUTE = "/owner/v1/brokerage-connect"
_SOURCE = "SnapTrade"
_HOST = "https://api.snaptrade.com"
_PORTAL_PATH = "/snapTrade/redeemToken"
_PORTAL_TOKEN = re.compile(r"[A-Za-z0-9+/=_-]{1,2048}\Z", re.ASCII)
_KINDS = {"stock", "adr", "etf"}
_CREDENTIAL = re.compile(r"[!-~]{1,512}\Z", re.ASCII)
_TICKER = re.compile(r"[A-Z0-9][A-Z0-9.\-]{0,19}\Z", re.ASCII)
_CURRENCY = re.compile(r"[A-Z]{3}\Z", re.ASCII)
_EXCHANGE = re.compile(r"[A-Z0-9]{4}\Z", re.ASCII)
_DECIMAL = re.compile(r"-?\d{1,19}(?:\.\d{1,12})?\Z", re.ASCII)
_OPAQUE_ACCOUNT = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_HISTORY_DAY = re.compile(r"\d{4}-\d{2}-\d{2}(?:T00:00:00(?:\.0{1,9})?(?:Z|\+00:00))?\Z", re.ASCII)
_MAX_PROVIDER_REPLY = 1_000_000
_SNAPSHOT_TTL_SECONDS = 600
_FAILURE_TTL_SECONDS = 30
_READ_DEADLINE_SECONDS = 10
_HISTORY_CONCURRENT_READS = 6
_HISTORY_CACHE_ENTRIES = 24
_PORTAL_RETRY_SECONDS = 15
_PORTAL_LIFETIME_SECONDS = 300


def brokerage_response(status, *, captured_at=None, accounts=()):
    return {"schema_version": "brokerage-portfolio-v1", "status": status,
            "source": None if status == "not_configured" else _SOURCE,
            "retrieved_at": captured_at, "accounts": list(accounts)}


def brokerage_history_response(account, status, *, captured_at=None, currency=None, points=()):
    return {"schema_version": "brokerage-value-history-v1", "account_id": account, "status": status,
            "source": None if status == "not_configured" else _SOURCE, "retrieved_at": captured_at,
            "currency": currency, "points": list(points)}


def brokerage_connect_response(status, *, portal_url=None):
    return {"schema_version": "brokerage-connect-v1", "status": status, "portal_url": portal_url}


def valid_history_account(value):
    return isinstance(value, str) and _OPAQUE_ACCOUNT.fullmatch(value) is not None


def _uuid(value):
    if not isinstance(value, str) or len(value) != 36:
        return None
    try:
        parsed = str(UUID(value))
        return parsed if parsed == value.lower() else None
    except ValueError:
        return None


def _text(value):
    if not isinstance(value, str) or len(value) > 160:
        return None
    return " ".join(value.split()) if value.isprintable() and value.strip() else None


def _code(value, pattern):
    return value if isinstance(value, str) and pattern.fullmatch(value) else None


def _number(value, *, nonnegative=False):
    if type(value) is str:
        if not _DECIMAL.fullmatch(value):
            return None
        value = Decimal(value)
    if type(value) is int:
        value = Decimal(value)
    if (type(value) is not Decimal or not value.is_finite() or value.adjusted() > 18
            or value.as_tuple().exponent < -12 or (nonnegative and value < 0)):
        return None
    return format(value, "f")


def _object(payload):
    return payload if isinstance(payload, dict) else {}


def _rows(value):
    if type(value) is not list or not all(isinstance(row, dict) for row in value):
        raise ValueError("Unexpected brokerage data shape.")
    return value


def _fields(pairs):
    fields = {}
    for key, value in pairs:
        if key in fields:
            raise ValueError("Duplicate brokerage response field.")
        fields[key] = value
    return fields


def _provider_time(value, now):
    if not isinstance(value, str) or len(value) > 40:
        return None
    try:
        stamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if stamp.tzinfo is None or stamp > now + timedelta(minutes=1):
            return None
        return stamp.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    except (ValueError, OverflowError):
        return None


def _signature(path, query, key, *, content=None):
    payload = json.dumps({"content": content, "path": path, "query": query}, separators=(",", ":"), sort_keys=True)
    return b64encode(hmac.digest(key.encode(), payload.encode(), "sha256")).decode("ascii")


def _connection_portal_url(value):
    if not isinstance(value, str) or re.fullmatch(r"[!-~]{1,3072}", value) is None or "#" in value:
        raise ValueError("Unexpected brokerage portal URL.")
    url = urlsplit(value)
    fields = parse_qs(url.query.replace("+", "%2B"), strict_parsing=True, keep_blank_values=True, max_num_fields=5)
    token = fields.get("token", [])
    if (url.scheme != "https" or url.netloc != "app.snaptrade.com" or url.path != _PORTAL_PATH
            or not fields.keys() <= {"token", "clientId", "broker", "connectionPortalVersion", "sessionId"}
            or len(token) != 1 or not _PORTAL_TOKEN.fullmatch(token[0])
            or any(len(values) != 1 or _CREDENTIAL.fullmatch(values[0]) is None
                   for key, values in fields.items() if key != "token")):
        raise ValueError("Unexpected brokerage portal URL.")
    return value


class SnapTradePersonalReader:
    """Read-only account data and a portal that requests read-only consent."""

    def __init__(self, client_id, consumer_key, *, monotonic=time.monotonic, unix_time=time.time):
        if (not all(isinstance(s, str) and _CREDENTIAL.fullmatch(s) for s in (client_id, consumer_key))
                or hmac.compare_digest(client_id, consumer_key)):
            raise ValueError("Dedicated brokerage credentials are required.")
        self._client_id, self._consumer_key = client_id, consumer_key
        self._monotonic, self._unix_time = monotonic, unix_time
        self._opener = request.build_opener(request.ProxyHandler({}), NoRedirect())

    def account_id(self, raw_id):
        return hmac.digest(self._consumer_key.encode(), ("account:" + raw_id).encode(), "sha256").hex()

    def _get(self, path, deadline):
        return self._fetch(path, deadline)

    def _fetch(self, path, deadline, *, content=None):
        remaining = deadline - self._monotonic()
        if remaining <= 0:
            raise ValueError("Brokerage read deadline passed.")
        query = urlencode({"clientId": self._client_id, "timestamp": int(self._unix_time())})
        data = None if content is None else json.dumps(content, separators=(",", ":"), sort_keys=True).encode()
        req = request.Request(_HOST + path + "?" + query, headers={
            "Accept": "application/json", "Accept-Encoding": "identity",
            "Signature": _signature(path, query, self._consumer_key, content=content),
        }, data=data, method="GET" if data is None else "POST")
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with self._opener.open(req, timeout=min(3, remaining)) as response:
                if (response.status != 200 or response.headers.get_content_type() != "application/json"
                        or response.headers.get("Content-Encoding", "identity").lower() != "identity"):
                    raise ValueError("Unexpected brokerage response.")
                raw = response.read(_MAX_PROVIDER_REPLY + 1)
            if len(raw) > _MAX_PROVIDER_REPLY or self._monotonic() > deadline:
                raise ValueError("Brokerage response exceeded its read bounds.")
            return json.loads(raw, parse_float=Decimal, object_pairs_hook=_fields)
        except error.HTTPError as exc:
            exc.close()
            raise ValueError("Brokerage read unavailable.") from None
        except (OSError, HTTPException, RecursionError) as exc:
            raise ValueError("Brokerage read unavailable.") from None

    def accounts(self, *, deadline):
        return _rows(_object(self._get("/accounts/all", deadline)).get("results"))

    def positions(self, account, *, deadline):
        if _uuid(account) is None:
            raise ValueError("Invalid brokerage account identity.")
        result = _object(self._get(f"/accounts/{account}/positions/all", deadline))
        return _rows(result.get("results")), _object(result.get("data_freshness")).get("as_of")

    def cash(self, account, *, deadline):
        if _uuid(account) is None:
            raise ValueError("Invalid brokerage account identity.")
        return _rows(self._get(f"/accounts/{account}/balances", deadline))

    def value_history(self, account, *, deadline):
        if _uuid(account) is None:
            raise ValueError("Invalid brokerage account identity.")
        value = _object(self._get(f"/accounts/{account}/balanceHistory", deadline))
        return _code(value.get("currency"), _CURRENCY), _rows(value.get("history"))

    def connection_portal(self, *, deadline):
        result = _object(self._fetch("/snapTrade/login", deadline, content={"connectionType": "read"}))
        return _connection_portal_url(result.get("redirectURI"))


def _position(row):
    instrument = _object(row.get("instrument"))
    instrument_id = _uuid(instrument.get("id"))
    kind = instrument.get("kind")
    ticker = _code(instrument.get("symbol"), _TICKER)
    quantity = _number(row.get("units"))
    if (instrument_id is None or not isinstance(kind, str) or kind not in _KINDS
            or ticker is None or quantity is None or row.get("cash_equivalent") is True):
        return None
    currency = _code(row.get("currency"), _CURRENCY)
    return {"id": instrument_id, "kind": kind, "ticker": ticker, "name": _text(instrument.get("description")) or ticker,
            "exchange": _code(instrument.get("exchange"), _EXCHANGE), "quantity": quantity,
            "average_cost": _number(row.get("cost_basis"), nonnegative=True) if currency else None, "currency": currency}


def _cash(rows):
    values = {}
    for row in rows:
        code = _code(_object(row.get("currency")).get("code"), _CURRENCY)
        if code is None or code in values:
            raise ValueError("A brokerage currency balance is ambiguous.")
        values[code] = _number(row.get("cash"))
    return [{"currency": code, "amount": amount} for code, amount in sorted(values.items())]


def _history_points(rows, today):
    if len(rows) > 500:
        raise ValueError("The provider supplied too much history.")
    points = {}
    lower = today - timedelta(days=365)
    for row in rows:
        timestamp = row.get("date")
        if not isinstance(timestamp, str) or _HISTORY_DAY.fullmatch(timestamp) is None:
            raise ValueError("The provider date has an ambiguous accounting day.")
        day = date.fromisoformat(timestamp[:10])
        if day < lower:
            continue
        value = _number(row.get("total_value"))
        if day > today or value is None or (day in points and Decimal(points[day]) != Decimal(value)):
            raise ValueError("The provider history contains an ambiguous value.")
        points[day] = value
    return [{"date": day.isoformat(), "value": points[day]} for day in sorted(points)]


class OwnerBrokerage:
    """Keeps a short in-memory read cache independent of SEC, quotes and AI."""

    def __init__(self, reader, *, monotonic=time.monotonic, now=utc_now):
        self._reader = reader
        self._monotonic, self._now = monotonic, now
        self._lock = threading.Lock()
        self._cached = None
        self._history_lock = threading.Lock()
        self._history_cached = OrderedDict()
        self._history_in_progress = set()
        self._portal_lock = threading.Lock()
        self._portal_retry_at = 0
        self._portal_refresh_until = 0

    def read(self):
        cache = self._cached
        if self._fresh_snapshot(cache):
            return cache[1]
        if not self._lock.acquire(blocking=False):
            return brokerage_response("unavailable")
        try:
            cache = self._cached
            if self._fresh_snapshot(cache):
                return cache[1]
            deadline = self._monotonic() + _READ_DEADLINE_SECONDS
            try:
                snapshot = self._snapshot(deadline)
            except (ValueError, InvalidOperation, OverflowError):
                snapshot = brokerage_response("unavailable")
            ttl = _SNAPSHOT_TTL_SECONDS if snapshot["status"] == "available" else _FAILURE_TTL_SECONDS
            captured = self._monotonic()
            self._cached = (captured + ttl, snapshot, captured)
            return snapshot
        finally:
            self._lock.release()

    def _fresh_snapshot(self, cache):
        now = self._monotonic()
        return (cache is not None and now < cache[0]
                and (now >= self._portal_refresh_until or now - cache[2] < _PORTAL_RETRY_SECONDS))

    def connection_portal(self):
        if not self._portal_lock.acquire(blocking=False):
            return brokerage_connect_response("try_again")
        try:
            started = self._monotonic()
            if started < self._portal_retry_at:
                return brokerage_connect_response("try_again")
            self._portal_retry_at = started + _PORTAL_RETRY_SECONDS
            try:
                url = self._reader.connection_portal(deadline=started + _READ_DEADLINE_SECONDS)
            except (ValueError, UnicodeError, OverflowError):
                return brokerage_connect_response("unavailable")
            self._portal_refresh_until = self._monotonic() + _PORTAL_LIFETIME_SECONDS
            return brokerage_connect_response("available", portal_url=url)
        finally:
            self._portal_lock.release()

    def _snapshot(self, deadline):
        now = datetime.fromisoformat(self._now().replace("Z", "+00:00"))
        accounts = self._investment_accounts(now, deadline)
        snapshots = [self._account(*entry, now, deadline) for entry in accounts.values()]
        snapshots.sort(key=lambda entry: (entry["name"].casefold(), entry["id"]))
        return brokerage_response("available", captured_at=self._now(), accounts=snapshots)

    def _investment_accounts(self, now, deadline):
        accounts = {}
        for item in self._reader.accounts(deadline=deadline):
            if item.get("kind") != "investment" or item.get("status") != "open" or item.get("is_paper") is not False:
                continue
            raw_id = _uuid(item.get("id"))
            if raw_id is None:
                raise ValueError("The provider supplied an invalid investment account identity.")
            institution = _uuid(item.get("institution_id"))
            institution_account = _text(item.get("institution_account_id"))
            identity = (institution, institution_account) if institution and institution_account else (None, raw_id)
            sync = _object(item.get("sync_status"))
            stamp = _provider_time(sync.get("positions"), now)
            existing = accounts.get(identity)
            if existing is None or (stamp or "") > (existing[1] or ""):
                accounts[identity] = (raw_id, stamp, item)
        return accounts

    def history(self, account):
        if not valid_history_account(account):
            raise ValueError("Select an exact connected account.")
        with self._history_lock:
            cache = self._history_cached.get(account)
            if cache is not None and self._monotonic() < cache[0]:
                self._history_cached.move_to_end(account)
                return cache[1]
            if account in self._history_in_progress or len(self._history_in_progress) >= _HISTORY_CONCURRENT_READS:
                return brokerage_history_response(account, "unavailable")
            self._history_in_progress.add(account)
        try:
            result = self._read_history(account)
            ttl = _SNAPSHOT_TTL_SECONDS if result["status"] in {"available", "empty"} else _FAILURE_TTL_SECONDS
            with self._history_lock:
                self._history_cached[account] = (self._monotonic() + ttl, result)
                self._history_cached.move_to_end(account)
                if len(self._history_cached) > _HISTORY_CACHE_ENTRIES:
                    self._history_cached.popitem(last=False)
            return result
        finally:
            with self._history_lock:
                self._history_in_progress.remove(account)

    def _read_history(self, account):
        deadline = self._monotonic() + _READ_DEADLINE_SECONDS
        now = datetime.fromisoformat(self._now().replace("Z", "+00:00"))
        try:
            eligible = self._investment_accounts(now, deadline)
            raw_id = next((row[0] for row in eligible.values() if hmac.compare_digest(self._reader.account_id(row[0]), account)), None)
            if raw_id is None:
                return brokerage_history_response(account, "account_unavailable")
            currency, values = self._reader.value_history(raw_id, deadline=deadline)
            if currency is None:
                return brokerage_history_response(account, "unavailable")
            points = _history_points(values, now.date())
        except (ValueError, InvalidOperation, OverflowError):
            return brokerage_history_response(account, "unavailable")
        return brokerage_history_response(account, "available" if points else "empty", captured_at=self._now(),
                                          currency=currency, points=points)

    def _account(self, raw_id, sync_stamp, item, now, deadline):
        positions, cash = None, None
        position_clock, cash_clock = None, None
        unsupported = 0
        try:
            rows, actual = self._reader.positions(raw_id, deadline=deadline)
            parsed = [_position(row) for row in rows]
            positions = [row for row in parsed if row is not None]
            unsupported = len(rows) - len(positions)
            if len({row["id"] for row in positions}) != len(positions):
                positions, unsupported = None, 0
            else:
                position_clock = _provider_time(actual, now) or sync_stamp
        except (ValueError, InvalidOperation, OverflowError):
            pass
        try:
            cash = _cash(self._reader.cash(raw_id, deadline=deadline))
            cash_clock = _provider_time(_object(item.get("sync_status")).get("balances"), now)
        except (ValueError, InvalidOperation, OverflowError):
            pass
        return {"id": self._reader.account_id(raw_id), "name": _text(item.get("display_name")) or "Investment account",
                "positions_as_of": position_clock, "cash_as_of": cash_clock, "positions": positions,
                "cash": cash, "unsupported_positions": unsupported}
