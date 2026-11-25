"""Confirmed schedule parsing, private routing and independent source failure."""
import json
import unittest
from unittest.mock import Mock

from backend.issuer_calendar import CALENDAR_SOURCES, IssuerCalendar, _NVDA_RSS, parse_schedule
from backend.owner_api import OwnerResearchService
from tests.test_owner_api import request


NOW = "2026-11-23T17:35:00Z"


def tsm_event(start, label="TSMC Monthly Sales - November 2026", zone="Asia/Taipei"):
    return (f'<var class="atc_event"><var class="atc_date_start">{start}</var>'
            f'<var class="atc_title">{label}</var><var class="atc_timezone">{zone}</var>'
            '<var class="atc_privacy">public</var></var>')


def tsm_page(*events):
    return ('<h3 class="view-title">Upcoming Events</h3>' + ''.join(events)
            + '<h3 class="view-footer-title">Past Events</h3>').encode()


AVGO = b'''<table id="wsh_eventsList">
<div class="nir-widget--field nir-widget--event--date">12/09/2026 5:00 PM EST</div>
<a href="/events/event-details/q4-2026-broadcom-earnings-conference-call" hreflang="en">Q4 2026 Broadcom Earnings Conference Call</a>
<a href="https://www.google.com/calendar/render?action=TEMPLATE&amp;dates=20261209T220000Z/20261209T220000Z">Add</a>
</table><div class="nir-widget--pager">'''
AMD_CONFERENCE = '''<article class="media"><time datetime="2026-12-01T12:55:00">Dec 1, 2026 • 10:55 am MST</time>
<a href="/news-events/ir-calendar/detail/20261201-ubs-global-technology-and-ai-conference">UBS Global Technology and AI Conference</a></article>'''
AMD_CALL = '''<article class="media"><time datetime="2027-02-02T17:00:00">Feb 2, 2027 • 2:00 pm PST</time>
<a href="/news-events/ir-calendar/detail/20270202-amd-fiscal-fourth-quarter-2026-financial-results">AMD Fiscal Fourth Quarter 2026 Financial Results</a></article>'''
NVDA_URL = ("https://investor.nvidia.com/events-and-presentations/events-and-presentations/event-details/"
            "2026/UBS-Global-Technology-and-AI-Conference-2026-v2uBKdJHGN/default.aspx")
NVDA_ID = "239f3fd1-824f-464c-98ce-28abb4fe09ae"
NVDA_FEED = f"""<rss version="2.0"><channel><title>NVIDIA Events</title><item>
<title>12/1/2026 : UBS Global Technology and AI Conference</title><guid>{NVDA_ID}</guid>
<description><![CDATA[Investor presentation]]></description><link>{NVDA_URL}</link>
<pubDate>Fri, 20 Nov 2026 17:20:09 -0500</pubDate></item></channel></rss>""".encode()
NVDA_EVENT = b"""<h3 id="headline" class="module_details-title">UBS Global Technology and AI Conference</h3>
<span id="event-date" class="module_date-text">December 1, 2026</span>
<span id="event-time" class="module_time-text">07:35 AM MST</span>"""


def amd_page(*upcoming):
    return ('<h2>Upcoming Events</h2>' + ''.join(upcoming) + '<h2>Past Events</h2>' + AMD_CALL).encode()


class IssuerCalendarTests(unittest.TestCase):
    def test_tsm_uses_local_calendar_time_and_stable_reporting_month(self):
        rows = parse_schedule("TSM", tsm_page(tsm_event("2026-12-10 13:30:00"),
                                               tsm_event("2027-01-08 13:30:00", "TSMC Monthly Sales - December 2026")), NOW)
        self.assertEqual([(row["id"], row["starts_at"], row["period_end"]) for row in rows],
                         [("tsm-sales-2026-11-30", "2026-12-10T05:30:00Z", "2026-11-30"),
                          ("tsm-sales-2026-12-31", "2027-01-08T05:30:00Z", "2026-12-31")])
        moved, = parse_schedule("TSM", tsm_page(tsm_event("2026-12-11 14:00:00")), NOW)
        self.assertEqual((moved["id"], moved["starts_at"]), (rows[0]["id"], "2026-12-11T06:00:00Z"))
        for inputs in ((tsm_event("2026-12-10 13:30:00", zone="GMT"),),
                       (tsm_event("2026-12-10 13:30:00"), tsm_event("2026-12-11 13:30:00"))):
            with self.assertRaises(ValueError):
                parse_schedule("TSM", tsm_page(*inputs), NOW)

    def test_avgo_preserves_exact_event_link_and_requires_two_matching_times(self):
        call, = parse_schedule("AVGO", AVGO, NOW)
        self.assertEqual((call["id"], call["starts_at"], call["kind"], call["period_end"]),
                         ("avgo-fy2026-q4-call", "2026-12-09T22:00:00Z", "earnings_call", None))
        self.assertTrue(call["source_url"].endswith("/q4-2026-broadcom-earnings-conference-call"))
        with self.assertRaises(ValueError):
            parse_schedule("AVGO", AVGO.replace(b"5:00 PM EST", b"8:00 PM EST"), NOW)

    def test_amd_accepts_the_report_and_ignores_other_upcoming_and_past_events(self):
        self.assertEqual(parse_schedule("AMD", amd_page(AMD_CONFERENCE), NOW), [])
        call, = parse_schedule("AMD", amd_page(AMD_CONFERENCE, AMD_CALL), NOW)
        self.assertEqual((call["id"], call["starts_at"]), ("amd-fy2026-q4-call", "2027-02-02T22:00:00Z"))
        with self.assertRaises(ValueError):
            parse_schedule("AMD", amd_page(AMD_CALL.replace("20270202-", "20270203-")), NOW)
        with self.assertRaises(ValueError):
            parse_schedule("AMD", amd_page(AMD_CALL.replace("17:00:00", "14:00:00")), NOW)

    def test_mdb_uses_the_upcoming_issuer_widget_and_cross_checks_the_time(self):
        def page(widget, past):
            return (f'<div class="nir-widget--label"> Upcoming Events </div>{widget}'
                    f'<div class="nir-widget--label"> Past Events </div>{past}').encode()

        event = ('<article class="clearfix node node--nir-event--nir-widget-list node--type-nir-event node--view-mode-nir-widget-list">'
                 '<a href="/events/event-details/mongodbs-q3-fy27-earnings-call" hreflang="en">MongoDB’s Q3 FY27 Earnings Call</a>'
                 '<div class="nir-widget--field nir-widget--event--date"> 12/01/2026 at 5:00 PM EST </div>'
                 '<a href="https://www.google.com/calendar/render?action=TEMPLATE&amp;dates=20261201T220000Z/20261201T220000Z">Add</a>'
                 '</article>')
        reader = Mock(return_value=page(event, event.replace("5:00 PM EST", "8:00 PM EST")))
        calendar = IssuerCalendar(fetcher=reader, now=lambda: NOW)
        self.addCleanup(calendar.close)
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_calendar=calendar)
        status, receipt, _ = request(service, "/owner/v1/reporting-calendar?symbols=MDB")
        self.assertEqual(status, 200)
        self.assertEqual(receipt["sources"], [
            dict(symbol="MDB", status="checked", checked_at=NOW, source_url=CALENDAR_SOURCES["MDB"])
        ])
        call, = receipt["events"]
        self.assertEqual((call["id"], call["starts_at"], call["source_url"]),
                         ("mdb-fy2027-q3-call", "2026-12-01T22:00:00Z",
                          "https://investors.mongodb.com/events/event-details/mongodbs-q3-fy27-earnings-call"))
        reader.assert_called_once_with(CALENDAR_SOURCES["MDB"])
        self.assertEqual(parse_schedule("MDB", page(event.replace("Q3 FY27 Earnings Call", "Investor Day"), event), NOW), [])
        for broken in ("", event.replace("5:00 PM EST", "8:00 PM EST"),
                       event.replace("/events/event-details", "https://example.org/events/event-details")):
            with self.assertRaises(ValueError):
                parse_schedule("MDB", page(broken, event), NOW)

    def test_autodesk_confirms_event_pages_times_and_keeps_calendar_ids_when_revised(self):
        path = "/events/event-details/ubs-global-technology-and-ai-conference-2026"
        url = "https://investors.autodesk.com" + path
        title = "UBS Global Technology and AI Conference 2026"
        time = '<div class="ndq-date">Dec 01, 2026 <span class=\'ndq-hide\'>| 12:15 PM EST</span></div>'
        article = ('<article class="clearfix node node--nir-event--nir-widget-list node--type-nir-event node--view-mode-nir-widget-list">'
                   f'<a href="{path}">{title}</a>{time}</article>')
        page = (f'<div class="nir-widget--label">Upcoming Events</div>{article}'
                '<div class="nir-widget--label">Past Events</div>').encode()
        metadata = json.dumps({"@graph": [{"@type": "Event", "url": url, "name": title, "startDate": "2026-12-01T17:15:00"}]})
        detail = (f'<link rel="canonical" href="{url}" /><link rel="shortlink" href="https://investors.autodesk.com/node/36291" />'
                  f'<script type="application/ld+json">{metadata}</script>{time}').encode()
        transport = Mock(side_effect={CALENDAR_SOURCES["ADSK"]: page, url: detail}.__getitem__)
        calendar = IssuerCalendar(fetcher=transport, now=lambda: NOW)
        self.addCleanup(calendar.close)
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_calendar=calendar)
        status, receipt, _ = request(service, "/owner/v1/reporting-calendar?symbols=ADSK")
        self.assertEqual(status, 200)
        self.assertEqual(receipt["sources"][0]["status"], "checked")
        original, = receipt["events"]
        self.assertEqual((original["id"], original["starts_at"], original["kind"], original["source_url"]),
                         ("adsk-event-36291", "2026-12-01T17:15:00Z", "investor_event", url))
        self.assertEqual(transport.call_count, 2)
        revised, = parse_schedule("ADSK", page.replace(b"12:15 PM", b"12:30 PM"), NOW,
            fetch_detail=lambda _: detail.replace(b"12:15 PM", b"12:30 PM").replace(b"17:15:00", b"17:30:00"))
        self.assertEqual((revised["id"], revised["starts_at"]), (original["id"], "2026-12-01T17:30:00Z"))
        for broken in (detail.replace(b"17:15:00", b"12:15:00"), detail.replace(b"12:15 PM", b"12:30 PM"),
                       detail.replace(b"/node/36291", b"/unbound/36291"), detail.replace(b'"@graph"', b'"events"')):
            with self.assertRaises(ValueError):
                parse_schedule("ADSK", page, NOW, fetch_detail=lambda _: broken)
        with self.assertRaises(ValueError):
            parse_schedule("ADSK", page.replace(b'href="/', b'href="https://example.org/'), NOW, fetch_detail=transport)
        self.assertEqual(parse_schedule("ADSK", page, "2026-12-02T00:00:00Z"), [])

    def test_adi_keeps_a_conference_distinct_from_an_earnings_call(self):
        widgets = b"""<div class="nir-widget--label"> Upcoming Events </div>
        <article class="clearfix node node--nir-event--nir-widget-list node--type-nir-event node--view-mode-nir-widget-list" data-event-year="2026">
        <div class="field-nir-event-title"><div class="field__item">UBS Global Technology and AI Conference</div></div>
        <div class="nir-widget--field nir-widget--event--date">Dec 1, 2026 at 3:35 PM EST</div>
        <a href="/node/30961/ics">Add to Outlook</a>
        <a href="https://www.google.com/calendar/render?dates=ignore&amp;dates=20261201T203500Z/20261201T203500Z&amp;details=Event Details: https://investor.analog.com/events/event-details/ubs-global-technology-and-ai-conference%0A">Add</a>
        </article><div class="nir-widget--label"> Past Events </div>"""
        conference, = parse_schedule("ADI", widgets, NOW)
        self.assertEqual((conference["id"], conference["kind"], conference["starts_at"], conference["name"]),
                         ("adi-event-30961", "investor_event", "2026-12-01T20:35:00Z", "UBS Global Technology and AI Conference"))
        call, = parse_schedule("ADI", widgets.replace(b"UBS Global Technology and AI Conference",
                                                       b"Q1 2027 Analog Devices, Inc. Earnings Conference Call"), NOW)
        self.assertEqual((call["id"], call["kind"]), ("adi-fy2027-q1-call", "earnings_call"))
        for broken in (widgets.replace(b"203500Z", b"223500Z"), widgets.replace(b"/node/30961/ics", b"/node/0/ics"),
                       widgets.replace(b"investor.analog.com", b"investor.analog.com.example.org")):
            with self.assertRaises(ValueError):
                parse_schedule("ADI", broken, NOW)

    def test_microsoft_annual_meeting_checks_pacific_time_and_stable_year(self):
        source = CALENDAR_SOURCES["MSFT"]
        page = (f'<link rel="canonical" href="{source}"/>'
                '<p>The 2026 Annual Shareholders Meeting will be held virtually on December 8, 2026, at 8:30 am PT.</p>'
                '<a href="https://www.virtualshareholdermeeting.com/MSFT26">Virtual Shareholders Meeting</a>').encode()
        calendar = IssuerCalendar(fetcher=Mock(return_value=page), now=lambda: NOW)
        self.addCleanup(calendar.close)
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_calendar=calendar)
        path = "/owner/v1/reporting-calendar?symbols=MSFT"
        self.assertEqual(request(service, path, headers=[])[0], 401)
        status, receipt, _ = request(service, path)
        self.assertEqual(status, 200)
        self.assertEqual(receipt["sources"][0]["status"], "checked")
        event, = receipt["events"]
        self.assertEqual(event, dict(id="msft-annual-meeting-2026", symbol="MSFT", kind="investor_event",
                                     name="Annual shareholders meeting", starts_at="2026-12-08T16:30:00Z",
                                     period_end=None, fiscal_period=None, source_url=source))
        revised, = parse_schedule("MSFT", page.replace(b"8:30 am", b"9:30 am"), NOW)
        self.assertEqual((revised["id"], revised["starts_at"]), (event["id"], "2026-12-08T17:30:00Z"))
        self.assertEqual(parse_schedule("MSFT", page, "2026-12-09T00:00:00Z"), [])
        for broken in (page.replace(b"MSFT26", b"MSFT25"), page.replace(b"December 8, 2026", b"December 8, 2027"),
                       page.replace(b"am PT", b"am ET"), page.replace(b"www.microsoft.com", b"example.com")):
            with self.assertRaises(ValueError):
                parse_schedule("MSFT", broken, NOW)

    def test_nvda_investor_event_uses_the_detail_time_and_original_link(self):
        read = Mock(side_effect={_NVDA_RSS: NVDA_FEED, NVDA_URL: NVDA_EVENT}.__getitem__)
        calendar = IssuerCalendar(fetcher=read, now=lambda: NOW)
        self.addCleanup(calendar.close)
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_calendar=calendar)
        status, receipt, _ = request(service, "/owner/v1/reporting-calendar?symbols=NVDA")
        self.assertEqual(status, 200)
        self.assertEqual(receipt["sources"], [
            dict(symbol="NVDA", status="checked", checked_at=NOW, source_url=CALENDAR_SOURCES["NVDA"])
        ])
        event, = receipt["events"]
        self.assertEqual(event, dict(id=f"nvda-event-{NVDA_ID}", symbol="NVDA", kind="investor_event",
                                     name="UBS Global Technology and AI Conference", starts_at="2026-12-01T14:35:00Z",
                                     period_end=None, fiscal_period=None, source_url=NVDA_URL))
        self.assertEqual([call.args[0] for call in read.call_args_list], [_NVDA_RSS, NVDA_URL])
        with self.assertRaises(ValueError):
            parse_schedule("NVDA", NVDA_FEED, NOW, fetch_detail=lambda _: NVDA_EVENT.replace(b"December 1,", b"December 2,"))

    def test_nvda_has_no_event_when_feed_is_empty_and_rejects_lookalike_links(self):
        read = Mock(return_value=NVDA_EVENT)
        self.assertEqual(parse_schedule("NVDA", b"<rss><channel/></rss>", NOW, fetch_detail=read), [])
        self.assertEqual(parse_schedule("NVDA", NVDA_FEED, "2026-12-03T00:00:00Z", fetch_detail=read), [])
        with self.assertRaises(ValueError):
            feed = NVDA_FEED.replace(b"https://investor.nvidia.com", b"https://investor.nvidia.com.example.org")
            parse_schedule("NVDA", feed, NOW, fetch_detail=read)
        read.assert_not_called()

    def test_route_keeps_empty_success_distinct_from_failed_or_stale_and_ignores_old_events(self):
        ticks = [10]
        now = [NOW]
        content = {CALENDAR_SOURCES["TSM"]: tsm_page(tsm_event("2026-12-10 13:30:00")),
                   CALENDAR_SOURCES["AVGO"]: AVGO,
                   CALENDAR_SOURCES["AMD"]: amd_page(AMD_CONFERENCE)}
        fetch = Mock(side_effect=content.__getitem__)
        provider = IssuerCalendar(fetcher=fetch, now=lambda: now[0], clock=lambda: ticks[0])
        self.addCleanup(provider.close)
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_calendar=provider)
        route = "/owner/v1/reporting-calendar?symbols=AMD,TSM,AVGO"
        self.assertEqual(request(service, route, headers=[])[0], 401)
        self.assertEqual(request(service, route+",AAPL")[0], 400)
        self.assertEqual(request(service, route.replace(",TSM", ",AMD"))[0], 400)
        fetch.assert_not_called()
        status, first, _ = request(service, route)
        self.assertEqual(status, 200)
        self.assertEqual([row["status"] for row in first["sources"]], ["checked"] * 3)
        self.assertEqual([row["symbol"] for row in first["events"]], ["AVGO", "TSM"])
        self.assertEqual(request(service, route)[1], first)
        self.assertEqual(fetch.call_count, 3)
        ticks[0] += 1801
        content[CALENDAR_SOURCES["AVGO"]] = b"<html>Upstream error</html>"
        now[0] = "2026-12-09T21:59:00Z"
        _, stale, _ = request(service, route)
        self.assertEqual([row["status"] for row in stale["sources"]], ["checked", "checked", "stale"])
        self.assertEqual(stale["sources"][-1]["checked_at"], NOW)
        self.assertEqual([row["symbol"] for row in stale["events"]], ["AVGO", "TSM"])
        now[0] = "2026-12-09T22:01:00Z"
        self.assertEqual([row["symbol"] for row in request(service, route)[1]["events"]], ["TSM"])
        ticks[0] += 86401
        _, unavailable, _ = request(service, route)
        self.assertEqual([row["status"] for row in unavailable["sources"]], ["checked", "checked", "unavailable"])


if __name__ == "__main__":
    unittest.main()
