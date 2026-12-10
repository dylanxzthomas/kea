"""Read-only, single-owner brokerage snapshots from a SnapTrade Personal account.

Design: docs/design/portfolio-and-brokerage.md
"""
from base64 import b64encode
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation, localcontext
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
BROKERAGE_ACTIVITY_ROUTE = "/owner/v1/brokerage-activity"
BROKERAGE_CONNECT_ROUTE = "/owner/v1/brokerage-connect"
BROKERAGE_OPTIONS_ROUTE = "/owner/v1/brokerage-options"
PRIORITY_BROKERS = {
    "robinhood": frozenset({"robinhood", "robinhood securities", "robinhood financial"}),
    "schwab": frozenset({"schwab", "charles schwab", "schwab read only", "charles schwab read only"}),
    "fidelity": frozenset({"fidelity", "fidelity investments"}),
}
_SOURCE = "SnapTrade"
_HOST = "https://api.snaptrade.com"
_PORTAL_PATH = "/snapTrade/redeemToken"
_PORTAL_TOKEN = re.compile(r"[A-Za-z0-9+/=_-]{1,2048}\Z", re.ASCII)
_KINDS = {"stock", "adr", "etf"}
_CREDENTIAL = re.compile(r"[!-~]{1,512}\Z", re.ASCII)
_COMMERCIAL_USER_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}\Z", re.ASCII)
_TICKER = re.compile(r"[A-Z0-9][A-Z0-9.\-]{0,19}\Z", re.ASCII)
_CURRENCY = re.compile(r"[A-Z]{3}\Z", re.ASCII)
_EXCHANGE = re.compile(r"[A-Z0-9]{4}\Z", re.ASCII)
_DECIMAL = re.compile(r"-?\d{1,19}(?:\.\d{1,12})?\Z", re.ASCII)
_OPAQUE_ACCOUNT = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_HISTORY_DAY = re.compile(r"\d{4}-\d{2}-\d{2}(?:T00:00:00(?:\.0{1,9})?(?:Z|\+00:00))?\Z", re.ASCII)
_MAX_PROVIDER_REPLY = 1_000_000
_SNAPSHOT_TTL_SECONDS = 600
_EMPTY_SNAPSHOT_TTL_SECONDS = 15
_FAILURE_TTL_SECONDS = 30
_READ_DEADLINE_SECONDS = 10
_CONNECTION_STATUS_DEADLINE_SECONDS = 1.5
_HISTORY_CONCURRENT_READS = 6
_HISTORY_CACHE_ENTRIES = 24
_ACTIVITY_DAYS = 90
_ACTIVITY_LIMIT = 100
_PORTAL_RETRY_SECONDS = 15
_PORTAL_LIFETIME_SECONDS = 300
_OPTIONS_TTL_SECONDS = 300
_BROKER_SLUG = re.compile(r"[A-Z0-9][A-Z0-9_-]{0,63}\Z", re.ASCII)
_ACTIVITY_DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}\Z", re.ASCII)
_ACTIVITY_TYPES = {
    "BUY": "buy", "BUY_TO_OPEN": "buy", "BUY_TO_CLOSE": "buy",
    "SELL": "sell", "SELL_TO_OPEN": "sell", "SELL_TO_CLOSE": "sell",
    "DIVIDEND": "dividend", "SUBSTITUTE_DIVIDEND": "substitute_dividend",
    "CONTRIBUTION": "deposit", "WITHDRAWAL": "withdrawal", "REI": "reinvestment",
    "STOCK_DIVIDEND": "stock_dividend", "INTEREST": "interest", "FEE": "fee", "TAX": "tax",
    "CAPITAL_GAINS_LONG": "capital_gain_distribution", "CAPITAL_GAINS_SHORT": "capital_gain_distribution",
    "TRANSFER": "transfer", "EXTERNAL_ASSET_TRANSFER_IN": "transfer", "EXTERNAL_ASSET_TRANSFER_OUT": "transfer",
    "SPLIT": "split", "ADJUSTMENT": "adjustment",
    "OPTIONEXPIRATION": "option_expiration", "OPTIONASSIGNMENT": "option_assignment", "OPTIONEXERCISE": "option_exercise",
}
_OPTION_ORDERS = ("BUY_TO_OPEN", "BUY_TO_CLOSE", "SELL_TO_OPEN", "SELL_TO_CLOSE")


def brokerage_response(status, *, captured_at=None, accounts=()):
    """Build the `brokerage-portfolio-v1` receipt; `source` is null when brokerage is not configured."""
    return {"schema_version": "brokerage-portfolio-v1", "status": status,
            "source": None if status == "not_configured" else _SOURCE,
            "retrieved_at": captured_at, "accounts": list(accounts)}


def brokerage_history_response(account, status, *, captured_at=None, currency=None, points=()):
    """Build the `brokerage-value-history-v1` receipt for one opaque account id."""
    return {"schema_version": "brokerage-value-history-v1", "account_id": account, "status": status,
            "source": None if status == "not_configured" else _SOURCE, "retrieved_at": captured_at,
            "currency": currency, "points": list(points)}


def brokerage_activity_response(account, status, *, captured_at=None, start=None, end=None, more=False, rows=(),
                                synchronization=None, pagination=None):
    """Build the `brokerage-activity-v1` receipt for one account's transaction window.

    `synchronization` and `pagination` are only included when supplied.
    """
    receipt = {"schema_version": "brokerage-activity-v1", "account_id": account, "status": status,
            "source": None if status == "not_configured" else _SOURCE, "retrieved_at": captured_at,
            "start_date": start, "end_date": end, "has_more": more, "transactions": list(rows)}
    if synchronization is not None:
        receipt["synchronization"] = synchronization
    if pagination is not None:
        receipt["pagination"] = pagination
    return receipt


def activity_window(through=None, offset=None):
    """Validate the `through` day and page `offset` query values for the activity route.

    Returns `(end_date_or_None, offset_int)`. The offset must be a multiple of the
    100-row page size and fit in a signed 32-bit int; raises ValueError otherwise.
    """
    end = _provider_activity_day(through)
    if through is not None and (end is None or end.toordinal() <= _ACTIVITY_DAYS):
        raise ValueError("Choose a valid transaction period.")
    if offset is None:
        return end, 0
    if end is None or not isinstance(offset, str) or not re.fullmatch(r"(?:0|[1-9][0-9]{0,9})", offset):
        raise ValueError("Choose an exact transaction page.")
    page = int(offset)
    if page % _ACTIVITY_LIMIT or page > (2**31 - 1 - _ACTIVITY_LIMIT):
        raise ValueError("Choose an exact transaction page.")
    return end, page


def brokerage_connect_response(status, *, portal_url=None):
    """Build the `brokerage-connect-v1` receipt carrying an optional SnapTrade portal URL."""
    return {"schema_version": "brokerage-connect-v1", "status": status, "portal_url": portal_url}


def brokerage_options_response(status, allowed=()):
    """Build the `brokerage-options-v1` receipt mapping Kea broker names to provider slugs."""
    return {"schema_version": "brokerage-options-v1", "status": status, "allowed": list(allowed)}


def _priority_broker_slugs(configuration):
    """Map each priority broker (Robinhood, Schwab, Fidelity) to exactly one healthy read-only slug.

    Brokers with zero or several matching slugs are left out rather than guessed.
    """
    if configuration.get("can_access_holdings") is not True:
        return {}
    recognized = {name: set() for name in PRIORITY_BROKERS}
    for row in _rows(configuration.get("allowed_brokerages")):
        if (row.get("enabled") is not True or row.get("has_reporting") is not True
                or row.get("maintenance_mode", False) is not False or row.get("is_degraded", False) is not False):
            continue
        kind = row.get("brokerage_type")
        if kind is not None and (not isinstance(kind, dict) or kind.get("name") != "Traditional Brokerage"):
            continue
        slug = _code(row.get("slug"), _BROKER_SLUG)
        if slug is None or any(word in slug for word in ("AGENTIC", "TRADING", "CRYPTO", "SANDBOX", "DEMO")):
            continue
        names = {" ".join(re.sub(r"[^a-z0-9 ]", " ", name.casefold()).split()) for name in
                 (row.get("name"), row.get("display_name")) if isinstance(name, str) and len(name) <= 160}
        matches = [broker for broker, aliases in PRIORITY_BROKERS.items() if not names.isdisjoint(aliases)]
        if len(matches) == 1:
            recognized[matches[0]].add(slug)
    return {broker: next(iter(slugs)) for broker, slugs in recognized.items() if len(slugs) == 1}


def valid_history_account(value):
    """True when `value` is a 64-hex opaque account id as issued by `account_id`."""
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


def _connection_portal_url(value, broker=None):
    if not isinstance(value, str) or re.fullmatch(r"[!-~]{1,3072}", value) is None or "#" in value:
        raise ValueError("Unexpected brokerage portal URL.")
    url = urlsplit(value)
    fields = parse_qs(url.query.replace("+", "%2B"), strict_parsing=True, keep_blank_values=True, max_num_fields=6)
    token = fields.get("token", [])
    if (url.scheme != "https" or url.netloc != "app.snaptrade.com" or url.path != _PORTAL_PATH
            or not fields.keys() <= {"token", "clientId", "broker", "connectionPortalVersion", "sessionId", "connectionType"}
            or (broker is not None and fields.get("broker") != [broker])
            or fields.get("connectionType", ["read"]) != ["read"]
            or len(token) != 1 or not _PORTAL_TOKEN.fullmatch(token[0])
            or any(len(values) != 1 or _CREDENTIAL.fullmatch(values[0]) is None
                   for key, values in fields.items() if key != "token")):
        raise ValueError("Unexpected brokerage portal URL.")
    return value


class SnapTradePersonalReader:
    """Read-only account data and a portal that requests read-only consent."""

    _user_parameters = ()
    _opaque_scope = ""

    def __init__(self, client_id, consumer_key, *, monotonic=time.monotonic, unix_time=time.time):
        if (not all(isinstance(s, str) and _CREDENTIAL.fullmatch(s) for s in (client_id, consumer_key))
                or hmac.compare_digest(client_id, consumer_key)):
            raise ValueError("Dedicated brokerage credentials are required.")
        self._client_id, self._consumer_key = client_id, consumer_key
        self._monotonic, self._unix_time = monotonic, unix_time
        self._opener = request.build_opener(request.ProxyHandler({}), NoRedirect())

    def account_id(self, raw_id):
        """Return an HMAC-SHA256 hex id for a provider account, so raw SnapTrade ids never leave the server."""
        return hmac.digest(self._consumer_key.encode(), (self._opaque_scope + "account:" + raw_id).encode(), "sha256").hex()

    def _get(self, path, deadline):
        return self._fetch(path, deadline)

    def _fetch(self, path, deadline, *, content=None, params=()):
        """Signed GET (or POST when `content` is given) with a per-request cap of 3 s and a 1 MB reply cap.

        Any HTTP, network or shape failure is collapsed into a generic ValueError.
        """
        remaining = deadline - self._monotonic()
        if remaining <= 0:
            raise ValueError("Brokerage read deadline passed.")
        user = self._user_parameters if path.startswith("/accounts/") or path in {"/authorizations", "/snapTrade/login"} else ()
        query = urlencode((("clientId", self._client_id), ("timestamp", int(self._unix_time())), *user, *params))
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

    def connections(self, *, deadline):
        return _rows(self._get("/authorizations", deadline))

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

    def transactions(self, account, start, end, *, deadline, offset=0):
        """Read one 100-row page of transactions between `start` and `end`.

        Returns `(rows, has_more)`. Raises ValueError if the provider's pagination
        does not match the request or the row count is inconsistent with `total`.
        """
        if _uuid(account) is None:
            raise ValueError("Invalid brokerage account identity.")
        params = (("startDate", start.isoformat()), ("endDate", end.isoformat()), ("offset", offset), ("limit", _ACTIVITY_LIMIT))
        result = _object(self._fetch(f"/accounts/{account}/transactions", deadline, params=params))
        rows, pagination = _rows(result.get("data")), _object(result.get("pagination"))
        total = pagination.get("total")
        if (type(pagination.get("offset")) is not int or pagination["offset"] != offset
                or type(pagination.get("limit")) is not int or pagination["limit"] != _ACTIVITY_LIMIT
                or type(total) is not int or total < 0
                or len(rows) != min(max(total - offset, 0), _ACTIVITY_LIMIT)):
            raise ValueError("Unexpected brokerage transaction page.")
        return rows, total > offset + _ACTIVITY_LIMIT

    def activity_id(self, account, raw_id):
        """Return an HMAC-SHA256 hex id for a transaction, scoped to its account."""
        identity = self._opaque_scope + "activity:" + account + ":" + raw_id
        return hmac.digest(self._consumer_key.encode(), identity.encode(), "sha256").hex()

    def priority_brokers(self, *, deadline):
        return _priority_broker_slugs(_object(self._get("/snapTrade/partners", deadline)))

    def connection_portal(self, *, deadline, broker=None, reconnect=None):
        """Request a read-only SnapTrade connection portal URL.

        `broker` preselects a provider slug; `reconnect` (a connection UUID) repairs a
        disabled connection. The two are mutually exclusive. The returned URL is
        validated to be an app.snaptrade.com read-only redeem link.
        """
        content = {"connectionType": "read"}
        if broker is not None:
            if _code(broker, _BROKER_SLUG) is None:
                raise ValueError("Unknown provider broker identity.")
            content["broker"] = broker
        if reconnect is not None:
            if broker is not None or _uuid(reconnect) != reconnect:
                raise ValueError("Invalid provider reconnect identity.")
            content["reconnect"] = reconnect
        result = _object(self._fetch("/snapTrade/login", deadline, content=content))
        return _connection_portal_url(result.get("redirectURI"), broker)


class SnapTradeCommercialReader(SnapTradePersonalReader):
    """Read-only operations for one previously registered Commercial user."""

    def __init__(self, client_id, consumer_key, user_id, user_secret, **clock):
        super().__init__(client_id, consumer_key, **clock)
        if (_code(user_id, _COMMERCIAL_USER_ID) is None or _code(user_secret, _CREDENTIAL) is None
                or len({client_id, consumer_key, user_id, user_secret}) != 4):
            raise ValueError("Dedicated Commercial user credentials are required.")
        self._user_parameters = (("userId", user_id), ("userSecret", user_secret))
        self._opaque_scope = f"commercial:{user_id}:"


def register_snaptrade_commercial_user(client_id, consumer_key, user_id):
    """Explicit operator provisioning. The owner HTTP service never registers a user."""
    if _code(user_id, _COMMERCIAL_USER_ID) is None:
        raise ValueError("Choose a stable non-email SnapTrade user identity.")
    transport = SnapTradePersonalReader(client_id, consumer_key)
    registered = _object(transport._fetch("/snapTrade/registerUser", time.monotonic() + _READ_DEADLINE_SECONDS,
                                          content={"userId": user_id}))
    secret = _code(registered.get("userSecret"), _CREDENTIAL)
    if registered.get("userId") != user_id or secret is None or secret in {client_id, consumer_key, user_id}:
        raise ValueError("Registration did not return the expected user credential.")
    return secret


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
    broker_value = None
    price = _number(row.get("price"), nonnegative=True) if currency else None
    if price is not None and Decimal(price) > 0:
        with localcontext() as context:
            context.prec = 70
            value = Decimal(quantity) * Decimal(price)
            if value.as_tuple().exponent < -12:
                value = value.quantize(Decimal("0.000000000001"))
            broker_value = _number(value)
    return {"id": instrument_id, "kind": kind, "ticker": ticker, "name": _text(instrument.get("description")) or ticker,
            "exchange": _code(instrument.get("exchange"), _EXCHANGE), "quantity": quantity,
            "average_cost": _number(row.get("cost_basis"), nonnegative=True) if currency else None, "currency": currency,
            "reported_market_value": broker_value}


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


def _provider_activity_day(value):
    if isinstance(value, str) and _ACTIVITY_DAY.fullmatch(value):
        try:
            return date.fromisoformat(value)
        except ValueError:
            pass
    return None


def _activity_sync(transactions, today):
    reported = _provider_activity_day(transactions.get("last_successful_sync"))
    synced_through = reported.isoformat() if reported and reported <= today else None
    initial = transactions.get("initial_sync_completed")
    initial = initial if type(initial) is bool else None
    if synced_through is None and initial is None:
        return None
    return {"synced_through": synced_through, "initial_sync_completed": initial}


def _activity_rows(rows, start, end, identity, offset=0):
    cleaned = []
    seen = set()
    for index, raw in enumerate(rows):
        supplied_id = raw.get("transaction_id")
        raw_id = _code(supplied_id, _CREDENTIAL)
        reported_day = _activity_day(raw.get("date"))
        if ((supplied_id is not None and raw_id is None)
                or (reported_day is not None and not start <= reported_day <= end)):
            raise ValueError("Unexpected brokerage transaction identity or date.")
        if raw_id is not None and raw_id not in seen:
            key = f"provider:{raw_id}"
            seen.add(raw_id)
        else:
            # Related transactions can share a brokerage reference. Keep each row as reported.
            key = f"page:{start}:{end}:{offset + index}"
        raw_kind = raw.get("type")
        kind = _ACTIVITY_TYPES.get(raw_kind, "other") if isinstance(raw_kind, str) else "other"
        security = _object(raw.get("instrument"))
        security_kind = security.get("kind")
        option = raw_kind in _OPTION_ORDERS or security_kind in ("option", "future_option") or kind.startswith("option_")
        ticker = _code(security.get("raw_symbol"), _TICKER) if not option and security_kind in ("stock", "adr", "etf") else None
        denomination = _object(raw.get("priced_in"))
        currency = _code(denomination.get("code"), _CURRENCY) if denomination.get("kind") == "cash" else None
        amount = _number(raw.get("amount")) if currency else None
        cleaned.append({"id": identity(key), "date": reported_day.isoformat() if reported_day else None, "kind": kind,
                        "ticker": ticker, "is_option": option,
                        "currency": currency if amount is not None else None, "amount": amount,
                        "units": _number(raw.get("units"))})
    return sorted(cleaned, key=lambda row: row["date"] or "", reverse=True)


def _activity_day(value):
    if value is None:
        return None
    if not isinstance(value, str) or len(value) > 40:
        raise ValueError("Invalid brokerage activity date.")
    if _ACTIVITY_DAY.fullmatch(value):
        return date.fromisoformat(value)
    stamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if stamp.tzinfo is None:
        raise ValueError("A brokerage activity timestamp requires a timezone.")
    return stamp.astimezone(timezone.utc).date()


class OwnerBrokerage:
    """Keeps a short in-memory read cache independent of SEC, quotes and AI."""

    def __init__(self, reader, *, monotonic=time.monotonic, now=utc_now):
        self._reader = reader
        self._monotonic, self._now = monotonic, now
        self._lock = threading.Lock()
        self._cached = None
        self._history_lock = threading.Lock()
        self._history_cached = OrderedDict()
        self._history_in_progress = {}
        self._portal_lock = threading.Lock()
        self._portal_retry_at = 0
        self._portal_refresh_until = 0
        self._options_lock = threading.Lock()
        self._options_cache = None

    def read(self):
        """Return the portfolio snapshot, cached 10 minutes (15 s when empty, 30 s on any failure).

        Never blocks: if another thread is already reading, returns an `unavailable`
        receipt. For 5 minutes after a connection portal is issued, snapshots older
        than 15 s are refreshed so newly linked accounts appear.
        """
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
            if snapshot["status"] == "available":
                accounts = snapshot["accounts"]
                self._retain_account_reads({account["id"] for account in accounts})
                if not accounts:
                    ttl = _EMPTY_SNAPSHOT_TTL_SECONDS
                elif any(account["positions"] is None or account["cash"] is None for account in accounts):
                    ttl = _FAILURE_TTL_SECONDS
                else:
                    ttl = _SNAPSHOT_TTL_SECONDS
            else:
                ttl = _FAILURE_TTL_SECONDS
            captured = self._monotonic()
            self._cached = (captured + ttl, snapshot, captured)
            return snapshot
        finally:
            self._lock.release()

    def _fresh_snapshot(self, cache):
        now = self._monotonic()
        return (cache is not None and now < cache[0]
                and (now >= self._portal_refresh_until or now - cache[2] < _PORTAL_RETRY_SECONDS))

    def _broker_options(self, deadline):
        cached = self._options_cache
        if cached is not None and self._monotonic() < cached[0]:
            return cached[1]
        if not self._options_lock.acquire(blocking=False):
            return None
        try:
            cached = self._options_cache
            if cached is not None and self._monotonic() < cached[0]:
                return cached[1]
            try:
                slugs = self._reader.priority_brokers(deadline=deadline)
            except (ValueError, UnicodeError, OverflowError):
                slugs = None
            ttl = _OPTIONS_TTL_SECONDS if slugs is not None else _FAILURE_TTL_SECONDS
            self._options_cache = (self._monotonic() + ttl, slugs)
            return slugs
        finally:
            self._options_lock.release()

    def connection_options(self):
        """Return which priority brokers can be preselected in the portal (cached 5 minutes)."""
        options = self._broker_options(self._monotonic() + _READ_DEADLINE_SECONDS)
        return brokerage_options_response("unavailable") if options is None else brokerage_options_response("available", options)

    def connection_portal(self, broker=None, *, account=None):
        """Issue a read-only connection portal URL, optionally for a priority broker or to reconnect `account`.

        Issuing is throttled to once per 15 s (`try_again` otherwise). After a URL is
        issued, snapshot caching is shortened for 5 minutes so new accounts appear.
        """
        if broker is not None and (type(broker) is not str or broker not in PRIORITY_BROKERS):
            raise ValueError("Unknown Kea brokerage option.")
        if account is not None and (broker is not None or not valid_history_account(account)):
            raise ValueError("Invalid linked account selection.")
        if not self._portal_lock.acquire(blocking=False):
            return brokerage_connect_response("try_again")
        try:
            started = self._monotonic()
            if started < self._portal_retry_at:
                return brokerage_connect_response("try_again")
            deadline = started + _READ_DEADLINE_SECONDS
            selection = {}
            if broker is not None:
                options = self._broker_options(deadline)
                if options is None or broker not in options:
                    return brokerage_connect_response("unavailable")
                selection["broker"] = options[broker]
            elif account is not None:
                try:
                    reconnect = self._reconnect_identity(account, deadline)
                except (ValueError, UnicodeError, OverflowError):
                    reconnect = None
                if reconnect is None:
                    return brokerage_connect_response("unavailable")
                selection["reconnect"] = reconnect
            self._portal_retry_at = self._monotonic() + _PORTAL_RETRY_SECONDS
            try:
                url = self._reader.connection_portal(deadline=deadline, **selection)
            except (ValueError, UnicodeError, OverflowError):
                return brokerage_connect_response("unavailable")
            self._portal_refresh_until = self._monotonic() + _PORTAL_LIFETIME_SECONDS
            return brokerage_connect_response("available", portal_url=url)
        finally:
            self._portal_lock.release()

    def _snapshot(self, deadline):
        now = datetime.fromisoformat(self._now().replace("Z", "+00:00"))
        accounts = self._investment_accounts(now, deadline)
        connection_ids = [_uuid(item.get("connection_id")) for _, _, item in accounts.values()]
        # Read one account at a time. Connection status is independent of the account-field reads.
        connection_read = None
        with ThreadPoolExecutor(max_workers=3, thread_name_prefix="brokerage-snapshot") as reads:
            if any(connection_ids) and self._monotonic() < deadline:
                status_deadline = min(deadline, self._monotonic() + _CONNECTION_STATUS_DEADLINE_SECONDS)
                connection_read = reads.submit(self._connections_by_id, status_deadline)
            snapshots = [self._account(*entry, now, deadline, reads) for entry in accounts.values()]
        if connection_read is not None:
            connections = connection_read.result()
            for account, identifier in zip(snapshots, connection_ids):
                if (connection := connections.get(identifier)) is not None:
                    if not connection["disabled"]:
                        account["connection_status"] = "active"
                    else:
                        account["connection_status"] = "needs_reconnect" if connection.get("type") == "read" else "disconnected"
        snapshots.sort(key=lambda entry: (entry["name"].casefold(), entry["id"]))
        return brokerage_response("available", captured_at=self._now(), accounts=snapshots)

    def _connections_by_id(self, deadline):
        try:
            rows = self._reader.connections(deadline=deadline)
        except (ValueError, UnicodeError, OverflowError):
            return {}
        connections, seen = {}, set()
        for row in rows:
            identifier = _uuid(row.get("id"))
            if identifier is None:
                continue
            if identifier in seen:
                connections.pop(identifier, None)
            elif type(row.get("disabled")) is bool:
                connections[identifier] = row
            seen.add(identifier)
        return connections

    def _reconnect_identity(self, account, deadline):
        now = datetime.fromisoformat(self._now().replace("Z", "+00:00"))
        match = self._account_for_key(account, now, deadline)
        if match is not None and (identifier := _uuid(match[2].get("connection_id"))) is not None:
            connection = self._connections_by_id(deadline).get(identifier)
            if connection is not None and connection["disabled"] and connection.get("type") == "read":
                return identifier
        return None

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
        """Return up to one year of daily account value for an opaque account id (cached via `_account_read`)."""
        return self._account_read(account, "history", self._read_history, brokerage_history_response)

    def activity(self, account, *, end=None, offset=0):
        """Return one page of the 90-day transaction window ending `end` (default today) for an opaque account id."""
        def read(exact):
            return self._read_activity(exact, end, offset)

        return self._account_read(account, ("activity", end, offset), read, brokerage_activity_response)

    def _retain_account_reads(self, eligible_ids):
        # A confirmed removal revokes cached pages and discards responses already in flight.
        with self._history_lock:
            for key in list(self._history_cached):
                if key[1] not in eligible_ids:
                    del self._history_cached[key]
            for key in self._history_in_progress:
                if key[1] not in eligible_ids:
                    self._history_in_progress[key] = False

    def _account_read(self, account, feed, read, response):
        """Shared LRU cache (24 entries) and concurrency guard for per-account history/activity reads.

        At most 6 reads run at once and duplicates are refused as `unavailable`.
        Results for an account removed mid-read are discarded as `account_unavailable`.
        """
        if not valid_history_account(account):
            raise ValueError("Select an exact connected account.")
        key = (feed, account)
        with self._history_lock:
            cache = self._history_cached.get(key)
            if cache is not None and self._monotonic() < cache[0]:
                self._history_cached.move_to_end(key)
                return cache[1]
            if key in self._history_in_progress or len(self._history_in_progress) >= _HISTORY_CONCURRENT_READS:
                return response(account, "unavailable")
            self._history_in_progress[key] = True
        try:
            result = read(account)
            ttl = _SNAPSHOT_TTL_SECONDS if result["status"] in {"available", "empty"} else _FAILURE_TTL_SECONDS
            with self._history_lock:
                if not self._history_in_progress[key]:
                    return response(account, "account_unavailable")
                self._history_cached[key] = (self._monotonic() + ttl, result)
                self._history_cached.move_to_end(key)
                if len(self._history_cached) > _HISTORY_CACHE_ENTRIES:
                    self._history_cached.popitem(last=False)
            return result
        finally:
            with self._history_lock:
                del self._history_in_progress[key]

    def _account_for_key(self, account, now, deadline):
        eligible = self._investment_accounts(now, deadline)
        return next((row for row in eligible.values() if hmac.compare_digest(self._reader.account_id(row[0]), account)), None)

    def _read_history(self, account):
        deadline = self._monotonic() + _READ_DEADLINE_SECONDS
        now = datetime.fromisoformat(self._now().replace("Z", "+00:00"))
        try:
            match = self._account_for_key(account, now, deadline)
            if match is None:
                return brokerage_history_response(account, "account_unavailable")
            currency, values = self._reader.value_history(match[0], deadline=deadline)
            if currency is None:
                return brokerage_history_response(account, "unavailable")
            points = _history_points(values, now.date())
        except (ValueError, InvalidOperation, OverflowError):
            return brokerage_history_response(account, "unavailable")
        return brokerage_history_response(account, "available" if points else "empty", captured_at=self._now(),
                                          currency=currency, points=points)

    def _read_activity(self, account, end, offset):
        deadline = self._monotonic() + _READ_DEADLINE_SECONDS
        checked = self._now()
        now = datetime.fromisoformat(checked.replace("Z", "+00:00"))
        today = now.date()
        end = end or today
        if end > today or end.toordinal() <= _ACTIVITY_DAYS:
            raise ValueError("Choose a valid transaction period.")
        start = end - timedelta(days=_ACTIVITY_DAYS - 1)
        try:
            match = self._account_for_key(account, now, deadline)
            if match is None:
                return brokerage_activity_response(account, "account_unavailable")
            raw_id, _, item = match
            rows, more = self._reader.transactions(raw_id, start, end, deadline=deadline, offset=offset)
            rows = _activity_rows(rows, start, end, lambda key: self._reader.activity_id(raw_id, key), offset=offset)
        except (ValueError, TypeError, UnicodeError, OverflowError, InvalidOperation):
            return brokerage_activity_response(account, "unavailable")
        sync = _object(_object(item.get("sync_status")).get("transactions"))
        first_known = _provider_activity_day(sync.get("first_transaction_date"))
        previous_end = start - timedelta(days=1)
        has_earlier = previous_end.toordinal() > _ACTIVITY_DAYS and (
            sync.get("initial_sync_completed") is not True or first_known is None or first_known > today or first_known < start
        )
        return brokerage_activity_response(account, "available" if rows else "empty", captured_at=checked,
                                           start=start.isoformat(), end=end.isoformat(), more=more, rows=rows,
                                           synchronization=_activity_sync(sync, today),
                                           pagination={"offset": offset,
                                                       "previous_window_end": previous_end.isoformat() if has_earlier else None})

    def _account(self, raw_id, sync_stamp, item, now, deadline, reads):
        positions, cash = None, None
        position_clock, cash_clock = None, None
        balance_clock = _provider_time(_object(item.get("sync_status")).get("balances"), now)
        provider_value = _object(item.get("net_value"))
        amount = _number(provider_value.get("amount"))
        currency = _code(provider_value.get("currency"), _CURRENCY)
        reported_value = {"amount": amount, "currency": currency, "as_of": balance_clock} if amount is not None and currency else None
        unsupported = 0
        position_read = reads.submit(self._reader.positions, raw_id, deadline=deadline)
        cash_read = reads.submit(self._reader.cash, raw_id, deadline=deadline)
        try:
            rows, actual = position_read.result()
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
            cash = _cash(cash_read.result())
            cash_clock = balance_clock
        except (ValueError, InvalidOperation, OverflowError):
            pass
        return {"id": self._reader.account_id(raw_id), "name": _text(item.get("display_name")) or "Investment account",
                "positions_as_of": position_clock, "cash_as_of": cash_clock, "positions": positions,
                "cash": cash, "unsupported_positions": unsupported, "reported_net_value": reported_value}
