"""Signed-in Kea users (Supabase accounts) on the private server.

The owner keeps the existing bearer session token and every route. A Kea user signs in with
Supabase (Apple or email code) and sends their Supabase access token as the bearer instead;
it is checked with Supabase's own `GET /auth/v1/user`, cached briefly, and admits only the
routes in USER_GET_ROUTES / USER_POST_ROUTES: the analyst routes, market prices and the
read-only public-data routes (SEC listings, filings and figures, issuer news and calendars,
screens, reference data). Brokerage, owner drafts, assistant jobs, the owner's watches and
every other owner route stay owner-only.

Configuration (server environment, never the app):
- SUPABASE_URL                  project URL, e.g. https://abcd.supabase.co
- SUPABASE_ANON_KEY             public anon key (sent as `apikey` when checking a token)
- SUPABASE_SERVICE_ROLE_KEY     optional; lets the server read a user's investor profile and
                                watchlists to tailor Kea. Never shipped to the app.
- KEA_USER_LIMITS_PATH          optional; where daily usage counts are kept
- KEA_USER_CHAT_PER_DAY         default 40
- KEA_USER_ANALYSES_PER_DAY     default 1
- KEA_USER_NEWS_SCANS_PER_DAY   default 3

Design: docs/design/supabase-and-launch-serving.md
"""
from __future__ import annotations

import hashlib
import json
import re
import threading
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from urllib import error, request
from urllib.parse import quote, urlsplit

from .analyst import routes as analyst_routes
from .owner_market import LISTING_MARKET_ROUTE, LISTING_QUOTES_ROUTE, MARKET_BENCHMARK_ROUTE, MARKET_PREFIX

_JWT = re.compile(r"[A-Za-z0-9_\-]{8,2048}\.[A-Za-z0-9_\-]{8,2048}\.[A-Za-z0-9_\-]{8,2048}", re.ASCII)
_UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", re.ASCII)
_MAX_RESPONSE = 256 * 1024

# What a signed-in user may reach: read-only routes over public-source data (SEC filings and
# figures, issuer news and calendars, Treasury yields, market prices) and Kea's own analysis.
# Anything not listed is the owner's: brokerage, owner drafts and assistant jobs, the owner's
# followed-listing and filing watches, and licensed third-party estimates. New routes are
# owner-only until added here (tests/test_kea_accounts.py lists every route).
USER_GET_ROUTES = frozenset({
    *analyst_routes.GET_ROUTES,
    # prices
    MARKET_BENCHMARK_ROUTE, "/owner/v1/quotes", LISTING_MARKET_ROUTE, LISTING_QUOTES_ROUTE,
    # company directory and SEC listings
    "/owner/v1/companies", "/owner/v1/listings", "/owner/v1/listing",
    # filed figures, filings and reports
    "/owner/v1/financials", "/owner/v1/filings", "/owner/v1/quarter-report", "/owner/v1/annual-report",
    "/owner/v1/prospectus-financials", "/owner/v1/listing-report", "/owner/v1/listed-earnings",
    "/owner/v1/trailing-financials", "/owner/v1/holdings-filings", "/owner/v1/listing-analyst-evidence",
    # calendars and issuer news
    "/owner/v1/reporting-calendar", "/owner/v1/issuer-news",
    # screens, industries and peers
    "/owner/v1/stock-screen", "/owner/v1/screen-industries", "/owner/v1/industry-peers",
    # reference data
    "/owner/v1/valuation-reference", "/owner/v1/treasury-reference", "/owner/v1/dividend-schedule",
    "/owner/v1/listing-insider",
})
USER_POST_ROUTES = frozenset(analyst_routes.POST_ROUTES)

# Which posts count against which daily allowance.
USAGE_KIND = {analyst_routes.CHAT_ROUTE: "chat", analyst_routes.RUNS_ROUTE: "analysis", analyst_routes.NEWS_ROUTE: "news"}
USAGE_MESSAGE = {
    "chat": "You've reached today's limit for talking with Kea. It resets at midnight UTC.",
    "analysis": "You've used today's new analysis. Published calls stay open, and you can request another tomorrow.",
    "news": "You've reached today's news scans. Earlier scans stay readable.",
}


def user_route_allowed(command: str, path: str) -> bool:
    """Return True if a signed-in Kea user may call `command` on `path`.

    GET is allowed for USER_GET_ROUTES and any per-symbol market route; POST only for
    the analyst POST routes. Query strings are ignored; every other method is refused.
    """
    target = urlsplit(path).path
    if command == "GET":
        return target in USER_GET_ROUTES or target.startswith(MARKET_PREFIX)
    if command == "POST":
        return target in USER_POST_ROUTES
    return False


def looks_like_jwt(token: str) -> bool:
    """Cheap shape check (three base64url segments, at most 4,096 chars) before any Supabase call."""
    return isinstance(token, str) and len(token) <= 4096 and _JWT.fullmatch(token) is not None


@dataclass(frozen=True)
class KeaUser:
    """A verified Supabase user: auth UUID and, if Supabase returned one, email."""
    id: str
    email: str | None = None


class SupabaseUsers:
    """Checks Supabase access tokens and reads the profile Kea tailors to.

    `fetch(url, headers) -> (status, bytes)` is injectable for tests; the default uses urllib with a
    short timeout and no redirects."""

    def __init__(self, url: str, anon_key: str, service_key: str | None = None, *, fetch=None,
                 clock=time.monotonic, cache_seconds: float = 300, profile_seconds: float = 300, max_cached: int = 2000):
        parsed = urlsplit(url or "")
        if parsed.scheme != "https" or not parsed.netloc or parsed.path not in ("", "/"):
            raise ValueError("SUPABASE_URL must be the https project URL.")
        if not anon_key:
            raise ValueError("SUPABASE_ANON_KEY is required.")
        self.base = f"https://{parsed.netloc}"
        self.anon_key = anon_key
        self.service_key = service_key or None
        self.fetch = fetch or _fetch
        self.clock = clock
        self.cache_seconds = cache_seconds
        self.profile_seconds = profile_seconds
        self.max_cached = max_cached
        self._tokens: dict[str, tuple[float, KeaUser | None]] = {}
        self._profiles: dict[str, tuple[float, dict | None]] = {}
        self._lock = threading.Lock()

    # Tokens

    def verify(self, token: str) -> KeaUser | None:
        """Return the KeaUser for a Supabase access token, or None.

        Calls `GET /auth/v1/user`. Valid tokens are cached by SHA-256 for `cache_seconds`
        (default 300 s), definite rejections (401/403) for 30 s; network errors and other
        statuses are not cached and return None. The cache is pruned at `max_cached`.
        """
        if not looks_like_jwt(token):
            return None
        key = hashlib.sha256(token.encode("ascii")).hexdigest()
        now = self.clock()
        with self._lock:
            cached = self._tokens.get(key)
            if cached and cached[0] > now:
                return cached[1]
        try:
            status, body = self.fetch(f"{self.base}/auth/v1/user", {"apikey": self.anon_key, "Authorization": f"Bearer {token}"})
        except Exception:
            return None  # an outage is not a sign-in; nothing is cached
        user = None
        if status == 200:
            try:
                data = json.loads(body.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                data = None
            if isinstance(data, dict) and isinstance(data.get("id"), str) and _UUID.fullmatch(data["id"]):
                email = data.get("email") if isinstance(data.get("email"), str) else None
                user = KeaUser(id=data["id"], email=email)
        if status in (200, 401, 403):  # only definite answers are cached; rejections briefly
            with self._lock:
                if len(self._tokens) >= self.max_cached:
                    self._tokens = {k: v for k, v in self._tokens.items() if v[0] > now}
                    if len(self._tokens) >= self.max_cached:
                        self._tokens.clear()
                self._tokens[key] = (now + (self.cache_seconds if user else 30), user)
        return user

    # Profile for tailoring (service key only)

    def profile(self, user: KeaUser) -> dict | None:
        """Return the cleaned chat profile (first name, investor answers, up to 25 watchlist tickers).

        Needs the service-role key (else None). Reads `profiles`, `investor_profiles` and
        `watchlist_items`; any read failure returns None uncached. Results, including an
        invalid profile (None), are cached per user for `profile_seconds`.
        """
        if self.service_key is None:
            return None
        now = self.clock()
        with self._lock:
            cached = self._profiles.get(user.id)
            if cached and cached[0] > now:
                return cached[1]
        headers = {"apikey": self.service_key, "Authorization": f"Bearer {self.service_key}", "Accept": "application/json"}
        uid = quote(user.id)
        try:
            people = self._rows(f"{self.base}/rest/v1/profiles?id=eq.{uid}&select=first_name", headers)
            investor = self._rows(f"{self.base}/rest/v1/investor_profiles?user_id=eq.{uid}"
                                  "&select=experience,goals,horizon,risk_comfort,holdings", headers)
            items = self._rows(f"{self.base}/rest/v1/watchlist_items?user_id=eq.{uid}&select=ticker&order=added_at.desc&limit=25", headers)
        except Exception:
            return None
        raw = {}
        if people:
            raw["first_name"] = people[0].get("first_name")
        if investor:
            row = investor[0]
            raw.update({k: row.get(k) for k in ("experience", "goals", "horizon", "risk_comfort", "holdings")})
        raw["watchlist"] = [row.get("ticker") for row in items or [] if isinstance(row, dict)]
        try:
            from .analyst.chat import clean_profile
            profile = clean_profile(raw, strict=False)
        except ValueError:
            profile = None
        with self._lock:
            self._profiles[user.id] = (now + self.profile_seconds, profile)
        return profile

    def _rows(self, url: str, headers: dict) -> list:
        status, body = self.fetch(url, headers)
        if status != 200:
            raise RuntimeError("Supabase read failed.")
        data = json.loads(body.decode("utf-8"))
        if not isinstance(data, list):
            raise RuntimeError("Unexpected Supabase response.")
        return [row for row in data if isinstance(row, dict)]


class UsageLimits:
    """Per-user daily counts for chat, new analyses and news scans, reset at midnight UTC.
    Kept on disk so a restart doesn't hand out a fresh allowance."""

    def __init__(self, path: str | Path | None, *, per_day: dict | None = None, now=None):
        self.path = Path(path) if path else None
        self.per_day = {"chat": 40, "analysis": 1, "news": 3, **(per_day or {})}
        self.now = now or (lambda: datetime.now(timezone.utc))
        self._lock = threading.Lock()
        self._day, self._counts = self._load()

    def _today(self) -> str:
        return self.now().strftime("%Y-%m-%d")

    def _load(self):
        if self.path and self.path.exists():
            try:
                data = json.loads(self.path.read_text())
                if isinstance(data, dict) and isinstance(data.get("day"), str) and isinstance(data.get("counts"), dict):
                    return data["day"], {k: dict(v) for k, v in data["counts"].items() if isinstance(v, dict)}
            except (OSError, json.JSONDecodeError):
                pass
        return self._today(), {}

    def _save(self):
        if self.path is None:
            return
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.path.with_suffix(".tmp")
        temporary.write_text(json.dumps({"day": self._day, "counts": self._counts}))
        temporary.replace(self.path)

    def take(self, user_id: str, kind: str) -> bool:
        """Counts one use and returns True, or returns False when today's allowance is spent."""
        limit = self.per_day.get(kind)
        if limit is None:
            return True
        with self._lock:
            today = self._today()
            if today != self._day:
                self._day, self._counts = today, {}
            used = self._counts.setdefault(user_id, {}).get(kind, 0)
            if used >= limit:
                return False
            self._counts[user_id][kind] = used + 1
            self._save()
            return True

    def remaining(self, user_id: str) -> dict:
        """Return today's remaining allowance per kind for `user_id` (never below zero)."""
        with self._lock:
            used = self._counts.get(user_id, {}) if self._day == self._today() else {}
            return {kind: max(0, limit - used.get(kind, 0)) for kind, limit in self.per_day.items()}


def from_environ(environ, *, state_dir: Path | None = None, fetch=None):
    """(users, usage) when SUPABASE_URL and SUPABASE_ANON_KEY are set, else (None, None)."""
    url, anon = environ.get("SUPABASE_URL"), environ.get("SUPABASE_ANON_KEY")
    if not url or not anon:
        return None, None
    users = SupabaseUsers(url, anon, environ.get("SUPABASE_SERVICE_ROLE_KEY"), fetch=fetch)

    def number(name, default):
        try:
            return max(0, int(environ.get(name, default)))
        except (TypeError, ValueError):
            return default

    path = environ.get("KEA_USER_LIMITS_PATH") or (str(state_dir / "user-usage.json") if state_dir else None)
    usage = UsageLimits(path, per_day={"chat": number("KEA_USER_CHAT_PER_DAY", 40),
                                       "analysis": number("KEA_USER_ANALYSES_PER_DAY", 1),
                                       "news": number("KEA_USER_NEWS_SCANS_PER_DAY", 3)})
    return users, usage


class _NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def _fetch(url: str, headers: dict) -> tuple[int, bytes]:
    opener = request.build_opener(_NoRedirect, request.ProxyHandler({}))
    req = request.Request(url, headers=headers, method="GET")
    try:
        with opener.open(req, timeout=6) as response:
            return response.status, response.read(_MAX_RESPONSE + 1)[:_MAX_RESPONSE]
    except error.HTTPError as exc:
        return exc.code, b""
