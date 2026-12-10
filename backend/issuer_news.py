"""On-demand publisher headlines for the private stock reader.

Design: docs/design/monitoring-and-alerts.md
"""
from concurrent.futures import ThreadPoolExecutor, wait
from dataclasses import dataclass
from datetime import timedelta, timezone
from email.utils import parsedate_to_datetime
from http.client import HTTPException
import re
import threading
import time
from urllib import request
from xml.etree import ElementTree as ET

from .research import _instant
from .research_api import NoRedirect, utc_now


@dataclass(frozen=True)
class Source:
    """One publisher RSS/Atom feed for an issuer, with the regex its article URLs must match."""
    publisher: str
    url: str
    article: re.Pattern


SOURCES = {
    "AAPL": Source("Apple Newsroom Australia", "https://www.apple.com/au/newsroom/rss-feed.rss",
                   re.compile(r"https://www\.apple\.com/au/newsroom/[0-9]{4}/(?:0[1-9]|1[0-2])/[a-z0-9-]{1,300}/")),
    "NVDA": Source("NVIDIA Newsroom", "https://nvidianews.nvidia.com/cats/press_release.xml",
                   re.compile(r"https://nvidianews\.nvidia\.com/news/[a-zA-Z0-9-]{1,300}/?")),
    "AMD": Source("AMD Investor Relations", "https://ir.amd.com/news-events/press-releases/rss",
                  re.compile(r"https://ir\.amd\.com/news-events/press-releases/detail/[1-9][0-9]{0,8}/[a-z0-9-]{1,300}/?")),
    "AVGO": Source("Broadcom Investor Relations", "https://investors.broadcom.com/rss/news-releases.xml",
                   re.compile(r"https://investors\.broadcom\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?")),
    "GOOG": Source("News from Google", "https://blog.google/rss/",
                   re.compile(r"https://blog\.google/(?:company-news|innovation-and-ai|products-and-platforms|products)(?:/[a-z0-9-]{1,160}){2,5}/")),
    "MSFT": Source("Microsoft Source", "https://news.microsoft.com/source/feed/",
                   re.compile(r"https://(?:news\.microsoft\.com/source/(?:features/[a-z0-9-]{1,100}/)?|"
                              r"blogs\.microsoft\.com/(?:blog|on-the-issues)/|"
                              r"blogs\.windows\.com/(?:windowsexperience|windowsdeveloper)/|"
                              r"www\.microsoft\.com/en-us/security/blog/)"
                              r"[0-9]{4}/(?:0[1-9]|1[0-2])/(?:0[1-9]|[12][0-9]|3[01])/[a-z0-9-]{1,300}/")),
    "META": Source("Meta Newsroom", "https://about.fb.com/news/feed/",
                   re.compile(r"https://about\.fb\.com/news/[0-9]{4}/(?:0[1-9]|1[0-2])/[a-z0-9-]{1,300}/")),
    "CRWD": Source("CrowdStrike Investor Relations", "https://ir.crowdstrike.com/rss/news-releases.xml",
                   re.compile(r"https://ir\.crowdstrike\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?")),
    "CRDO": Source("Credo Investor Relations", "https://investors.credosemi.com/rss/pressrelease.aspx",
                   re.compile(r"https://investors\.credosemi\.com/news-events/news/news-details/[0-9]{4}/[A-Za-z0-9-]{1,300}/default\.aspx")),
    "DELL": Source("Dell Technologies Investor Relations", "https://investors.delltechnologies.com/news-events/press-releases/rss",
                   re.compile(r"https://investors\.delltechnologies\.com/news-events/press-releases/detail/[1-9][0-9]{0,8}/[a-z0-9-]{1,300}/?")),
    "IREN": Source("IREN Investor Relations", "https://iren.gcs-web.com/rss/news-releases.xml",
                   re.compile(r"https://iren\.gcs-web\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?")),
    "ZS": Source("Zscaler Investor Relations", "https://ir.zscaler.com/rss/news-releases.xml",
                 re.compile(r"https://ir\.zscaler\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?")),
    "ADSK": Source("Autodesk Investor Relations", "https://investors.autodesk.com/rss/news-releases.xml",
                   re.compile(r"https://investors\.autodesk\.com/news-releases/news-release-details/[a-z0-9-]{1,300}/?")),
    "WDAY": Source("Workday Newsroom", "https://newsroom.workday.com/press-releases?pagetemplate=rss",
                   re.compile(r"https://newsroom\.workday\.com/[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])-[A-Za-z0-9,-]{1,300}")),
}
_ATOM = "{http://www.w3.org/2005/Atom}"
_MAX_BYTES = 1_000_000
_MAX_ENTRIES = 200
_VISIBLE = 12
_TTL = 15 * 60
_RETRY = 60
_MAX_STALE = 24 * 60 * 60
_TIMEOUT = 8


def _text(node, tag):
    found = node.findall(tag)
    if len(found) != 1 or len(found[0]):
        return None
    return " ".join((found[0].text or "").split())


def _article(symbol, entry, now):
    source = SOURCES[symbol]
    if symbol == "AAPL":
        title = _text(entry, _ATOM + "title")
        links = [node.get("href", "") for node in entry.findall(_ATOM + "link")
                 if node.get("rel", "alternate") == "alternate"]
        url = links[0] if len(links) == 1 else ""
        kind = "published" if entry.find(_ATOM + "published") is not None else "updated"
        stamp = _text(entry, _ATOM + kind)
    else:
        title, url = _text(entry, "title"), _text(entry, "link")
        stamp, kind = _text(entry, "pubDate"), "published"
    if not title or len(title) > 500 or not source.article.fullmatch(url or "") or not stamp:
        return None
    try:
        moment = _instant(stamp) if symbol == "AAPL" else parsedate_to_datetime(stamp)
        if moment.tzinfo is None or moment > now + timedelta(minutes=5):
            return None
        timestamp = moment.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    except (ValueError, TypeError, OverflowError):
        return None
    return dict(symbol=symbol, publisher=source.publisher, title=title, url=url, timestamp=timestamp, timestamp_kind=kind)


def parse_headlines(symbol, raw, retrieved_at):
    """Parse a publisher feed into deduplicated headlines, newest first, at most 12.

    Rejects feeds over 1 MB or 200 entries and any DOCTYPE/ENTITY declaration
    (XML entity attacks). AAPL uses Atom; the other supported issuers use RSS.
    """
    now = _instant(retrieved_at)
    if not isinstance(raw, bytes) or not 0 < len(raw) <= _MAX_BYTES:
        raise ValueError("Publisher feed exceeded its size limit.")
    xml = raw.decode("utf-8-sig")
    if "\0" in xml or re.search(r"<!\s*(?:DOCTYPE|ENTITY)\b", xml, re.I):
        raise ValueError("Unsupported XML declaration.")
    root = ET.fromstring(xml)
    if symbol == "AAPL" and root.tag == _ATOM + "feed":
        entries = root.findall(_ATOM + "entry")
    elif symbol in SOURCES and symbol != "AAPL" and root.tag == "rss" and len(root.findall("channel")) == 1:
        entries = root.findall("channel/item")
    else:
        raise ValueError("Unexpected publisher feed.")
    if len(entries) > _MAX_ENTRIES:
        raise ValueError("Publisher feed exceeded its item limit.")
    records = [_article(symbol, entry, now) for entry in entries]
    records = sorted((row for row in records if row is not None), key=lambda row: (row["timestamp"], row["url"]), reverse=True)
    if entries and not records:
        raise ValueError("Publisher entries lacked supported headline metadata.")
    seen = set()
    result = []
    for row in records:
        if row["url"] not in seen:
            seen.add(row["url"])
            result.append(row)
        if len(result) == _VISIBLE:
            break
    return result


def _fetch(source):
    deadline = time.monotonic() + _TIMEOUT
    req = request.Request(source.url, headers={"Accept": "application/atom+xml, application/rss+xml, text/xml, application/xml",
                                               "Accept-Encoding": "identity", "User-Agent": "Kea private RSS reader/1.0"})
    with request.build_opener(NoRedirect).open(req, timeout=_TIMEOUT) as response:
        if (response.status != 200 or response.geturl() != source.url
                or response.headers.get("Content-Encoding", "identity").lower() != "identity"
                or response.headers.get_content_type() not in {"application/atom+xml", "application/rss+xml", "application/xml", "text/xml"}):
            raise ValueError("Unexpected publisher response.")
        data = bytearray()
        while len(data) <= _MAX_BYTES and time.monotonic() < deadline:
            chunk = response.read1(min(64 * 1024, _MAX_BYTES + 1 - len(data)))
            if not chunk:
                return bytes(data)
            data.extend(chunk)
        raise ValueError("Publisher feed exceeded its read limit.")


@dataclass
class _Cache:
    rows: tuple = ()
    retrieved_at: str | None = None
    obtained: float | None = None
    retry_at: float = 0
    failed: bool = False
    pending: object = None


class IssuerNewsProvider:
    """Only subscribed publisher feeds can be requested. At most one network read per feed runs at once."""
    def __init__(self, *, fetcher=_fetch, now=utc_now, monotonic=time.monotonic):
        self._fetcher, self._now, self._clock = fetcher, now, monotonic
        self._cache = {symbol: _Cache() for symbol in SOURCES}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=len(SOURCES), thread_name_prefix="kea-issuer-news")

    def _refresh(self, symbol):
        try:
            raw = self._fetcher(SOURCES[symbol])
            retrieved = self._now()
            rows = tuple(parse_headlines(symbol, raw, retrieved))
        except (ValueError, ET.ParseError, OSError, HTTPException):
            with self._lock:
                cache = self._cache[symbol]
                cache.failed = True
                cache.retry_at = self._clock() + _RETRY
            return
        with self._lock:
            cache = self._cache[symbol]
            cache.rows, cache.retrieved_at, cache.obtained = rows, retrieved, self._clock()
            cache.failed, cache.retry_at = False, cache.obtained + _TTL

    def headlines(self, symbols):
        """Return issuer-news-v1 headlines for the requested symbols.

        Refreshes due feeds in the background and waits up to 8 seconds for them.
        Per source: 'available' under 15 minutes old, 'stale' up to 24 hours (or
        after a failed refresh), then 'unavailable' with no items.
        """
        if not isinstance(symbols, (tuple, list)) or not 1 <= len(symbols) <= len(SOURCES):
            raise ValueError("Choose at least one supported issuer news feed.")
        if any(not isinstance(s, str) or s not in SOURCES for s in symbols) or len(set(symbols)) != len(symbols):
            raise ValueError("Unsupported or repeated issuer news feed.")
        pending = []
        with self._lock:
            for symbol in symbols:
                cache = self._cache[symbol]
                if self._clock() >= cache.retry_at and (cache.pending is None or cache.pending.done()):
                    cache.pending = self._pool.submit(self._refresh, symbol)
                if cache.pending is not None and not cache.pending.done():
                    pending.append(cache.pending)
        if pending:
            wait(pending, timeout=_TIMEOUT)
        sources, items = [], []
        with self._lock:
            for symbol in symbols:
                source, cache = SOURCES[symbol], self._cache[symbol]
                age = self._clock() - cache.obtained if cache.obtained is not None else float("inf")
                if age > _MAX_STALE:
                    state = "unavailable"
                else:
                    state = "available" if age < _TTL and not cache.failed else "stale"
                    items.extend(row.copy() for row in cache.rows)
                sources.append(dict(symbol=symbol, publisher=source.publisher, feed_url=source.url,
                                    status=state, retrieved_at=cache.retrieved_at))
        items.sort(key=lambda row: (row["timestamp"], row["url"]), reverse=True)
        return {"schema_version": "issuer-news-v1", "sources": sources, "items": items}

    def close(self):
        self._pool.shutdown(wait=False, cancel_futures=True)
