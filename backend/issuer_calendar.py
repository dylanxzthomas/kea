"""Read confirmed reporting dates from first-party investor calendars.

Design: docs/design/monitoring-and-alerts.md
"""
from calendar import monthrange
from concurrent.futures import ThreadPoolExecutor, wait
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from html import unescape
from http.client import HTTPException
import json
import re
import threading
import time
from urllib import request
from xml.etree import ElementTree
from zoneinfo import ZoneInfo

from .research import _instant
from .research_api import NoRedirect, utc_now


CALENDAR_SOURCES = {
    "TSM": "https://investor.tsmc.com/english/financial-calendar",
    "AVGO": "https://investors.broadcom.com/company-information/events-presentations",
    "AMD": "https://ir.amd.com/news-events/ir-calendar",
    "NVDA": "https://investor.nvidia.com/events-and-presentations/events-and-presentations/default.aspx",
    "MDB": "https://investors.mongodb.com/news-events/events",
    "ADI": "https://investor.analog.com/events",
    "ADSK": "https://investors.autodesk.com/news-events/events",
    "MSFT": "https://www.microsoft.com/en-us/investor/annual-meeting",
}
_NVDA_RSS = "https://investor.nvidia.com/rss/Event.aspx?LanguageId=1"
_NVDA_EVENT_URL = re.compile(
    r"https://investor\.nvidia\.com/events-and-presentations/events-and-presentations/event-details/"
    r"([0-9]{4})/[A-Za-z0-9-]{1,135}/default\.aspx", re.ASCII
)
_NVDA_EVENT_TITLE = re.compile(r"([0-9]{1,2}/[0-9]{1,2}/[0-9]{4})\s*:\s*(.{1,120})", re.ASCII)
_NVDA_EVENT_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", re.ASCII)
_NVDA_INVESTOR_EVENT = re.compile(r"\b(?:conference|investor day|annual meeting)\b", re.IGNORECASE)
_MAX_BYTES = 1_000_000
_MAX_EVENTS = 20
_TIMEOUT = 6
_TTL = 30 * 60
_MAX_STALE = 24 * 60 * 60
_RETRY = 60
_TSM_TITLE = re.compile(r"TSMC Monthly Sales - ([A-Za-z]+) ([0-9]{4})", re.ASCII)
_AVGO_TITLE = re.compile(r"Q([1-4]) ([0-9]{4}) Broadcom Earnings Conference Call", re.ASCII)
_AMD_TITLE = re.compile(
    r"AMD Fiscal (First|Second|Third|Fourth) Quarter(?: and (?:Full Year|Fiscal Year))? ([0-9]{4}) Financial Results", re.ASCII
)
_QUARTERS = ("First", "Second", "Third", "Fourth")
_AVGO_EVENT = re.compile(r'<a href="(/events/event-details/[a-z0-9-]{1,180})"[^>]*>([^<>]+)</a>')
_AMD_EVENT = re.compile(r'<a href="(/news-events/ir-calendar/detail/[a-z0-9-]{1,180})"[^>]*>([^<>]+)</a>')
_MDB_TITLE = re.compile(r"MongoDB[’']s Q([1-4]) FY(20)?([0-9]{2}) Earnings Call", re.ASCII)
_NIR_ARTICLE = r'<article class="clearfix node node--nir-event--nir-widget-list node--type-nir-event node--view-mode-nir-widget-list"[^>]*>'
_ADSK_TITLE = re.compile(r"Q([1-4]) FY(20)?([0-9]{2}) Autodesk Earnings Conference Call", re.ASCII)
_ADI_TITLE = re.compile(r"Q([1-4]) ([0-9]{4}) Analog Devices, Inc\. Earnings Conference Call", re.ASCII)
_ADI_INVESTOR_EVENT = re.compile(r"\b(?:conference|investor day|annual meeting)\b", re.IGNORECASE)
_AMD_TIME = r'<time datetime="([0-9T:-]{19})"[^>]*>([^<>]+)</time>'
_US_TIMEZONES = {"EST": -5, "EDT": -4, "CST": -6, "CDT": -5, "MST": -7, "MDT": -6, "PST": -8, "PDT": -7}


def _one(pattern, html):
    values = re.findall(pattern, html, re.S)
    if len(values) != 1:
        raise ValueError("Expected one verified calendar field.")
    return values[0]


def _normalize(text):
    return " ".join(unescape(text).split())


def _utc(moment):
    return moment.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _entries(html, marker):
    entries = html.split(marker)[1:]
    if len(entries) > _MAX_EVENTS:
        raise ValueError("Calendar exceeds its expected event count.")
    return entries


def _us_time(text, format):
    local, zone = _normalize(text).rsplit(" ", 1)
    if zone not in _US_TIMEZONES:
        raise ValueError("The issuer did not specify a supported event timezone.")
    return datetime.strptime(local, format).replace(tzinfo=timezone(timedelta(hours=_US_TIMEZONES[zone])))


def _call(symbol, quarter, year, moment, url):
    if abs(moment.year - int(year)) > 1:
        raise ValueError("The event date conflicts with the named fiscal year.")
    return dict(id=f"{symbol.lower()}-fy{year}-q{quarter}-call", symbol=symbol, kind="earnings_call",
                starts_at=_utc(moment), period_end=None, fiscal_period=f"Fiscal {year} · Q{quarter}", source_url=url)


def _tsm(html):
    section = _one(r'<h3 class="view-title">Upcoming Events</h3>(.*?)<h3 class="view-footer-title">Past Events</h3>', html)
    for event in _entries(section, '<var class="atc_event">'):
        label = _normalize(_one(r'<var class="atc_title">([^<>]+)</var>', event))
        match = _TSM_TITLE.fullmatch(label)
        if not match:
            continue
        start = _one(r'<var class="atc_date_start">([^<>]+)</var>', event)
        zone = _one(r'<var class="atc_timezone">([^<>]+)</var>', event)
        visibility = _one(r'<var class="atc_privacy">([^<>]+)</var>', event)
        if zone != "Asia/Taipei" or visibility != "public":
            raise ValueError("The TSMC calendar event must specify the published Taipei time.")
        moment = datetime.strptime(start, "%Y-%m-%d %H:%M:%S").replace(tzinfo=ZoneInfo(zone))
        month = datetime.strptime(match[1], "%B").month
        year = int(match[2])
        period = date(year, month, monthrange(year, month)[1])
        if not 1 <= (moment.date() - period).days <= 45:
            raise ValueError("The TSMC event time does not follow the reported sales month.")
        yield dict(id=f"tsm-sales-{period.isoformat()}", symbol="TSM", kind="monthly_sales", starts_at=_utc(moment),
                   period_end=period.isoformat(), fiscal_period=None, source_url=CALENDAR_SOURCES["TSM"])


def _avgo(html):
    section = _one(r'<table\b[^>]*id="wsh_eventsList"[^>]*>(.*?)<div class="nir-widget--pager">', html)
    day_field = '<div class="nir-widget--field nir-widget--event--date">'
    entries = _entries(section, day_field)
    if not entries and 'event-details/' in section:
        raise ValueError("Broadcom event rows lack their published times.")
    for event in entries:
        found = _AVGO_EVENT.findall(event)
        if len(found) != 1:
            raise ValueError("A Broadcom event must have one issuer detail link.")
        path, title = found[0]
        match = _AVGO_TITLE.fullmatch(_normalize(title))
        if not match:
            continue
        moment = _us_time(event.split("</div>", 1)[0], "%m/%d/%Y %I:%M %p")
        exported = _one(r'&amp;dates=([0-9]{8}T[0-9]{6}Z)/[0-9]{8}T[0-9]{6}Z', event)
        if datetime.strptime(exported, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc) != moment:
            raise ValueError("The Broadcom display and calendar export times disagree.")
        yield _call("AVGO", match[1], match[2], moment, "https://investors.broadcom.com" + path)


def _amd(html):
    section = _one(r'<h2>Upcoming Events</h2>(.*?)<h2>Past Events</h2>', html)
    for event in _entries(section, '<article class="media">'):
        links = _AMD_EVENT.findall(event)
        if len(links) != 1:
            raise ValueError("An AMD calendar row must have one issuer detail link.")
        path, title = links[0]
        match = _AMD_TITLE.fullmatch(_normalize(title))
        if not match:
            continue
        standard, displayed = _one(_AMD_TIME, event)
        moment = _us_time(displayed, "%b %d, %Y • %I:%M %p")
        east = moment.astimezone(ZoneInfo("America/New_York")).replace(tzinfo=None)
        if east.isoformat(timespec="seconds") != standard or not path.rsplit("/", 1)[-1].startswith(moment.strftime("%Y%m%d-")):
            raise ValueError("The AMD calendar timestamps or date link disagree.")
        yield _call("AMD", _QUARTERS.index(match[1]) + 1, match[2], moment, "https://ir.amd.com" + path)


def _nir_upcoming(html):
    section = _one(r'<div class="nir-widget--label">\s*Upcoming Events\s*</div>(.*?)'
                   r'<div class="nir-widget--label">\s*Past Events\s*</div>', html)
    entries = re.split(_NIR_ARTICLE, section)[1:]
    if not 0 < len(entries) <= _MAX_EVENTS:
        raise ValueError("The issuer's upcoming event list could not be verified.")
    return [article.split("</article>", 1)[0] for article in entries]


def _nir_time(article, pattern):
    displayed = _one(r'<div class="nir-widget--field nir-widget--event--date">([^<>]+)</div>', article)
    moment = _us_time(displayed, pattern)
    exported = _one(r'&amp;dates=([0-9]{8}T[0-9]{6}Z)/[0-9]{8}T[0-9]{6}Z', article)
    if datetime.strptime(exported, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc) != moment:
        raise ValueError("The issuer's display and calendar export times disagree.")
    return moment


def _mdb(html):
    for article in _nir_upcoming(html):
        path, title = _one(
            r'<a href="(/events/event-details/[a-z0-9-]{1,180})"[^>]*>([^<>]+)</a>', article
        )
        match = _MDB_TITLE.fullmatch(_normalize(title))
        if not match:
            continue
        moment = _nir_time(article, "%m/%d/%Y at %I:%M %p")
        yield _call("MDB", match[1], "20" + match[3], moment, "https://investors.mongodb.com" + path)


def _adi(html):
    for article in _nir_upcoming(html):
        title = _normalize(_one(r'<div class="field-nir-event-title">\s*<div class="field__item">([^<>]+)</div>', article))
        fiscal = _ADI_TITLE.fullmatch(title)
        if not fiscal and (not _ADI_INVESTOR_EVENT.search(title) or re.search(r"earnings|financial results", title, re.I)):
            continue
        moment = _nir_time(article, "%b %d, %Y at %I:%M %p")
        url = _one(r'&amp;details=Event Details: (https://investor\.analog\.com/events/event-details/[a-z0-9-]{1,180})%0A', article)
        if fiscal:
            yield _call("ADI", fiscal[1], fiscal[2], moment, url)
            continue
        node = _one(r'href="/node/([1-9][0-9]{0,8})/ics"', article)
        if not 1 <= len(title) <= 120 or any(ord(character) < 32 for character in title):
            raise ValueError("The event name could not be read.")
        yield dict(id=f"adi-event-{node}", symbol="ADI", kind="investor_event", name=title,
                   starts_at=_utc(moment), period_end=None, fiscal_period=None, source_url=url)


def _adsk_time(html):
    day, clock = _one(r'<div class="ndq-date">\s*([A-Za-z]{3} [0-9]{1,2}, [0-9]{4})\s*'
                      r"<span class='ndq-hide'>\| ([^<>]+)</span>", html)
    return _us_time(f"{day} {clock}", "%b %d, %Y %I:%M %p")


def _adsk(html, now, fetch_detail):
    count = 0
    for article in _nir_upcoming(html):
        path, title = _one(r'<a href="(/events/event-details/[a-z0-9-]{1,180})"[^>]*>([^<>]+)</a>', article)
        title = _normalize(title)
        fiscal = _ADSK_TITLE.fullmatch(title)
        if not fiscal and (not _ADI_INVESTOR_EVENT.search(title) or re.search(r"earnings|financial results", title, re.I)):
            continue
        moment = _adsk_time(article)
        if not now <= moment <= now + timedelta(days=400):
            continue
        count += 1
        if count > 4 or fetch_detail is None or not 1 <= len(title) <= 120:
            raise ValueError("Autodesk event details exceed the read limit or lack a title.")
        url = "https://investors.autodesk.com" + path
        raw = fetch_detail(url)
        if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
            raise ValueError("Autodesk event details are too large or empty.")
        detail = raw.decode("utf-8-sig")
        canonical = _one(r'<link rel="canonical" href="([^"<>]+)"', detail)
        node = _one(r'<link rel="shortlink" href="https://investors\.autodesk\.com/node/([1-9][0-9]{0,8})"', detail)
        try:
            metadata = json.loads(_one(r'<script type="application/ld\+json">(.*?)</script>', detail))
        except RecursionError as error:
            raise ValueError("Autodesk event metadata exceeds the expected depth.") from error
        graph = metadata.get("@graph") if isinstance(metadata, dict) else None
        if not isinstance(graph, list):
            raise ValueError("Autodesk event metadata could not be read.")
        events = [item for item in graph if isinstance(item, dict) and item.get("@type") == "Event"]
        if (canonical != url or len(events) != 1 or events[0].get("url") != url or events[0].get("name") != title
                or _adsk_time(detail) != moment or events[0].get("startDate") != _utc(moment).removesuffix("Z")):
            raise ValueError("Autodesk's calendar and event page disagree.")
        if fiscal:
            yield _call("ADSK", fiscal[1], "20" + fiscal[3], moment, url)
        else:
            yield dict(id=f"adsk-event-{node}", symbol="ADSK", kind="investor_event", name=title,
                       starts_at=_utc(moment), period_end=None, fiscal_period=None, source_url=url)


def _msft(html):
    source = CALENDAR_SOURCES["MSFT"]
    if set(re.findall(r'<link rel="canonical" href="([^"<>]+)"', html)) != {source}:
        raise ValueError("Microsoft's shareholder meeting page could not be verified.")
    year, day, clock = _one(r'<p>\s*The (20[0-9]{2}) Annual Shareholders Meeting will be held virtually on '
                            r'([A-Za-z]+ [0-9]{1,2}, 20[0-9]{2}), at ([0-9]{1,2}:[0-9]{2} [ap]m) PT\.[\s\u00a0]*</p>', html)
    moment = datetime.strptime(f"{day} {clock}", "%B %d, %Y %I:%M %p").replace(tzinfo=ZoneInfo("America/Los_Angeles"))
    venue = f'https://www.virtualshareholdermeeting.com/MSFT{year[2:]}'
    if moment.year != int(year) or f'href="{venue}"' not in html:
        raise ValueError("Microsoft's meeting year and venue do not agree.")
    yield dict(id=f"msft-annual-meeting-{year}", symbol="MSFT", kind="investor_event",
               name="Annual shareholders meeting", starts_at=_utc(moment), period_end=None,
               fiscal_period=None, source_url=source)


def _nvda(feed, now, fetch_detail):
    if not fetch_detail or re.search(r"<!\s*(?:DOCTYPE|ENTITY)\b", feed, re.I):
        raise ValueError("Expected NVIDIA's public event feed.")
    try:
        root = ElementTree.fromstring(feed)
    except ElementTree.ParseError as error:
        raise ValueError("NVIDIA's event feed could not be read.") from error
    channel = root.find("channel")
    if root.tag != "rss" or channel is None:
        raise ValueError("Expected an NVIDIA RSS channel.")
    items = channel.findall("item")
    if len(items) > _MAX_EVENTS:
        raise ValueError("NVIDIA event feed exceeds its expected size.")
    detail_count = 0
    for item in items:
        label = _NVDA_EVENT_TITLE.fullmatch(_normalize(item.findtext("title", "")))
        if not label:
            raise ValueError("NVIDIA did not publish an event day.")
        day = datetime.strptime(label[1], "%m/%d/%Y").date()
        title = label[2]
        # Earnings and general appearances have separate workflows. This source covers investor events.
        if not _NVDA_INVESTOR_EVENT.search(title) or re.search(r"financial results|earnings", title, re.I):
            continue
        if not now.date() - timedelta(days=1) <= day <= now.date() + timedelta(days=400):
            continue
        url = item.findtext("link", "").strip()
        path = _NVDA_EVENT_URL.fullmatch(url)
        guid = item.findtext("guid", "").strip().lower()
        if not path or not _NVDA_EVENT_ID.fullmatch(guid) or int(path[1]) != day.year:
            raise ValueError("NVIDIA event identity could not be verified.")
        detail_count += 1
        if detail_count > 4:
            raise ValueError("NVIDIA event details exceed the read limit.")
        details = fetch_detail(url)
        if type(details) is not bytes or not 0 < len(details) <= _MAX_BYTES:
            raise ValueError("NVIDIA event details are too large or empty.")
        html = details.decode("utf-8-sig")
        name = _normalize(_one(r'<h3\b[^>]*class="module_details-title"[^>]*>([^<>]+)</h3>', html))
        event_day = _normalize(_one(r'<span\b[^>]*class="module_date-text"[^>]*>([^<>]+)</span>', html))
        clock = _one(r'<span\b[^>]*class="module_time-text"[^>]*>([^<>]+)</span>', html)
        moment = _us_time(f"{event_day} {clock}", "%B %d, %Y %I:%M %p")
        if name != title or moment.date() != day:
            raise ValueError("NVIDIA's feed and event page disagree.")
        yield dict(id=f"nvda-event-{guid}", symbol="NVDA", kind="investor_event", name=name,
                   starts_at=_utc(moment), period_end=None, fiscal_period=None, source_url=url)


def parse_schedule(symbol, raw, retrieved_at, *, fetch_detail=None):
    """Parse one issuer's calendar page (or NVIDIA's RSS feed) into upcoming events.

    Keeps events from `retrieved_at` to 400 days ahead, sorted by start time. Raises
    ValueError for oversized pages, unsupported symbols or conflicting dates for one
    event id. `fetch_detail` reads linked event pages (NVDA and ADSK only).
    """
    if type(raw) is not bytes or not 0 < len(raw) <= _MAX_BYTES:
        raise ValueError("Investor calendar is too large or empty.")
    if symbol not in CALENDAR_SOURCES:
        raise ValueError("An official investor calendar is required.")
    now = _instant(retrieved_at)
    html = raw.decode("utf-8-sig")
    events = {}
    if symbol == "NVDA":
        published = _nvda(html, now, fetch_detail)
    elif symbol == "ADSK":
        published = _adsk(html, now, fetch_detail)
    else:
        published = {"TSM": _tsm, "AVGO": _avgo, "AMD": _amd, "MDB": _mdb, "ADI": _adi, "MSFT": _msft}[symbol](html)
    for event in published:
        when = _instant(event["starts_at"])
        if now <= when <= now + timedelta(days=400):
            event_id = event["id"]
            if event_id in events and events[event_id] != event:
                raise ValueError("The issuer lists conflicting dates for one reporting event.")
            events[event_id] = event
    return sorted(events.values(), key=lambda row: (row["starts_at"], row["id"]))


def _fetch(url):
    """GET an investor page without redirects, 6 s overall deadline and 1 MB cap."""
    deadline = time.monotonic() + _TIMEOUT
    accepted = {"text/xml", "application/xml", "application/rss+xml"} if url == _NVDA_RSS else {"text/html"}
    req = request.Request(url, headers={"Accept": ", ".join(sorted(accepted)), "Accept-Encoding": "identity",
                                       "User-Agent": "Kea private calendar reader/1.0"})
    with request.build_opener(NoRedirect).open(req, timeout=_TIMEOUT) as response:
        if (response.status != 200 or response.geturl() != url or response.headers.get_content_type() not in accepted
                or response.headers.get("Content-Encoding", "identity").lower() != "identity"):
            raise ValueError("Unexpected investor calendar response.")
        data = bytearray()
        while len(data) <= _MAX_BYTES and time.monotonic() < deadline:
            chunk = response.read1(min(64 * 1024, _MAX_BYTES + 1 - len(data)))
            if not chunk:
                return bytes(data)
            data.extend(chunk)
        raise ValueError("Investor calendar exceeded its read limit.")


@dataclass
class _ScheduleCache:
    events: list = field(default_factory=list)
    checked: str | None = None
    obtained: float | None = None
    retry_at: float = 0
    failed: bool = False
    pending: object = None


class IssuerCalendar:
    """Independent source results with a bounded stale window on refresh failure.

    Each issuer refreshes every 30 minutes (60 s retry after a failure); cached events
    are served as `stale` for up to 24 hours, after which the source is `unavailable`.
    """
    def __init__(self, *, fetcher=_fetch, now=utc_now, clock=time.monotonic):
        self._fetcher, self._now, self._clock = fetcher, now, clock
        self._cache = {symbol: _ScheduleCache() for symbol in CALENDAR_SOURCES}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=len(CALENDAR_SOURCES), thread_name_prefix="kea-issuer-calendar")

    def _refresh(self, symbol):
        cache = self._cache[symbol]
        try:
            raw = self._fetcher(_NVDA_RSS if symbol == "NVDA" else CALENDAR_SOURCES[symbol])
            checked = self._now()
            events = parse_schedule(symbol, raw, checked, fetch_detail=self._fetcher)
        except (OSError, HTTPException, ValueError):
            with self._lock:
                cache.failed, cache.retry_at = True, self._clock() + _RETRY
            return
        with self._lock:
            cache.events, cache.checked, cache.obtained = events, checked, self._clock()
            cache.failed, cache.retry_at = False, cache.obtained + _TTL

    def schedule(self, symbols):
        """Return the `issuer-calendar-v1` receipt for distinct supported symbols.

        Starts due refreshes in parallel and waits up to 6 s for them; slower sources
        answer from cache. Only events that have not started yet are returned.
        """
        if not symbols or len(symbols) > len(CALENDAR_SOURCES) or len(set(symbols)) != len(symbols) or any(s not in CALENDAR_SOURCES for s in symbols):
            raise ValueError("Choose supported investor calendar symbols.")
        pending = []
        with self._lock:
            for symbol in symbols:
                cache = self._cache[symbol]
                if self._clock() >= cache.retry_at and (cache.pending is None or cache.pending.done()):
                    cache.pending = self._pool.submit(self._refresh, symbol)
                if cache.pending and not cache.pending.done():
                    pending.append(cache.pending)
        if pending:
            wait(pending, timeout=_TIMEOUT)
        now = _utc(_instant(self._now()))
        sources, events = [], []
        with self._lock:
            for symbol in symbols:
                cache = self._cache[symbol]
                age = self._clock() - cache.obtained if cache.obtained is not None else float("inf")
                if age <= _MAX_STALE:
                    events.extend(row.copy() for row in cache.events if row["starts_at"] >= now)
                    status = "stale" if cache.failed or age >= _TTL else "checked"
                else:
                    status = "unavailable"
                sources.append(dict(symbol=symbol, source_url=CALENDAR_SOURCES[symbol], status=status,
                                    checked_at=cache.checked))
        events.sort(key=lambda row: (row["starts_at"], row["id"]))
        return dict(schema_version="issuer-calendar-v1", sources=sources, events=events)

    def close(self):
        self._pool.shutdown(wait=False, cancel_futures=True)
