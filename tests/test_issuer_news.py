from concurrent.futures import ThreadPoolExecutor
import threading
import unittest
from unittest.mock import Mock

from backend.issuer_news import IssuerNewsProvider, SOURCES, parse_headlines


NOW = "2026-11-23T12:00:00Z"
APPLE = "https://www.apple.com/au/newsroom/2026/11/sample-release/"
NVIDIA = "https://nvidianews.nvidia.com/news/sample-release"
AMD = "https://ir.amd.com/news-events/press-releases/detail/1307/sample-release"
AVGO = "https://investors.broadcom.com/news-releases/news-release-details/sample-release"
GOOGLE = "https://blog.google/innovation-and-ai/products/gemini-app/sample-release/"
ATOM = f"""<feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Sample release</title>
<updated>2026-11-20T02:00:00+02:00</updated><link href="{APPLE}"/>
<link rel="enclosure" href="https://www.apple.com/image.jpg"/><content>Not retained</content></entry></feed>""".encode()
RSS = f"""<rss><channel><item><title>Another release</title><link>{NVIDIA}</link>
<pubDate>Fri, 20 Nov 2026 11:00:00 GMT</pubDate><description>Not retained</description></item></channel></rss>""".encode()
AMD_RSS = RSS.replace(NVIDIA.encode(), AMD.encode()).replace(
    b"Fri, 20 Nov 2026 11:00:00 GMT", b"Mon, 16 Nov 26 14:00:00 -0500")


class IssuerNewsTests(unittest.TestCase):
    def test_projects_metadata_only_and_differentiates_update_from_publication(self):
        apple, = parse_headlines("AAPL", ATOM, NOW)
        self.assertEqual(apple, dict(symbol="AAPL", publisher=SOURCES["AAPL"].publisher, title="Sample release",
                                     url=APPLE, timestamp="2026-11-20T00:00:00Z", timestamp_kind="updated"))
        published = ATOM.replace(b"</updated>", b"</updated><published>2026-11-15T00:00:00Z</published>")
        self.assertEqual(parse_headlines("AAPL", published, NOW)[0]["timestamp"], "2026-11-15T00:00:00Z")
        nvidia, = parse_headlines("NVDA", RSS, NOW)
        self.assertEqual(nvidia["timestamp_kind"], "published")
        self.assertEqual(set(nvidia), set(apple))
        self.assertNotIn("Not retained", str(apple) + str(nvidia))

    def test_amd_publisher_rss_dates_and_original_article_paths(self):
        amd, = parse_headlines("AMD", AMD_RSS, NOW)
        self.assertEqual(amd, dict(symbol="AMD", publisher="AMD Investor Relations", title="Another release",
                                   url=AMD, timestamp="2026-11-16T19:00:00Z", timestamp_kind="published"))
        with self.assertRaises(ValueError):
            parse_headlines("AMD", RSS, NOW)

    def test_broadcom_publisher_rss_uses_original_release_and_publication_time(self):
        raw = RSS.replace(NVIDIA.encode(), AVGO.encode()).replace(
            b"Fri, 20 Nov 2026 11:00:00 GMT", b"Mon, 09 Nov 2026 09:00:08 -0500")
        headline, = parse_headlines("AVGO", raw, NOW)
        self.assertEqual(headline, dict(symbol="AVGO", publisher="Broadcom Investor Relations", title="Another release",
                                         url=AVGO, timestamp="2026-11-09T14:00:08Z", timestamp_kind="published"))
        for replacement in (NVIDIA, AVGO + "?outside=1", AVGO.replace("investors.", "evil.")):
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                parse_headlines("AVGO", raw.replace(AVGO.encode(), replacement.encode()), NOW)

    def test_google_rss_retains_only_official_company_headline_metadata(self):
        raw = RSS.replace(NVIDIA.encode(), GOOGLE.encode())
        headline, = parse_headlines("GOOG", raw, NOW)
        self.assertEqual(headline, dict(symbol="GOOG", publisher="News from Google", title="Another release",
                                         url=GOOGLE, timestamp="2026-11-20T11:00:00Z", timestamp_kind="published"))
        for replacement in (GOOGLE + "?tracking=1", GOOGLE.replace("blog.google/", "blog.google.example/"),
                            "https://blog.google/feed/topic/example/"):
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                parse_headlines("GOOG", raw.replace(GOOGLE.encode(), replacement.encode()), NOW)

    def test_microsoft_and_meta_keep_publication_time_and_exact_publisher_urls(self):
        for symbol, article, publisher in (
            ("MSFT", "https://news.microsoft.com/source/2026/11/19/sample-release/", "Microsoft Source"),
            ("MSFT", "https://blogs.windows.com/windowsexperience/2026/11/19/sample-release/", "Microsoft Source"),
            ("MSFT", "https://www.microsoft.com/en-us/security/blog/2026/11/19/sample-release/", "Microsoft Source"),
            ("META", "https://about.fb.com/news/2026/11/sample-release/", "Meta Newsroom"),
        ):
            with self.subTest(symbol=symbol, article=article):
                raw = RSS.replace(NVIDIA.encode(), article.encode())
                headline, = parse_headlines(symbol, raw, NOW)
                self.assertEqual((headline["publisher"], headline["url"], headline["timestamp"]),
                                 (publisher, article, "2026-11-20T11:00:00Z"))
                self.assertNotIn("body", headline)
                for altered in (article + "?redirect=1", "https://www.linkedin.com/feed/update/1234/"):
                    with self.assertRaises(ValueError):
                        parse_headlines(symbol, raw.replace(article.encode(), altered.encode()), NOW)

    def test_rejects_unbound_links_and_malformed_metadata(self):
        for raw in (ATOM.replace(APPLE.encode(), b"https://www.apple.com.evil.example/newsroom/2026/11/x/"),
                    ATOM.replace(APPLE.encode(), APPLE.encode() + b"?redirect=outside"),
                    ATOM.replace(b"<feed", b"<!DOCTYPE feed><feed"),
                    ATOM.replace(b"2026-11-20", b"2028-11-20"), b"x" * 1_000_001,
                    RSS, ATOM.replace(b"<link href", b'<link href="https://example.com/"/><link href')):
            with self.subTest(raw=raw[:50]), self.assertRaises(ValueError):
                parse_headlines("AAPL", raw, NOW)

    def test_registered_listing_issuers_accept_only_their_own_release_paths(self):
        articles = {
            "ADSK": "https://investors.autodesk.com/news-releases/news-release-details/sample-release",
            "WDAY": "https://newsroom.workday.com/2026-11-20-Sample-Release,-For-Readers",
            "CRDO": "https://investors.credosemi.com/news-events/news/news-details/2026/Example-Release/default.aspx",
            "CRWD": "https://ir.crowdstrike.com/news-releases/news-release-details/sample-release",
            "DELL": "https://investors.delltechnologies.com/news-events/press-releases/detail/1664/sample-release",
            "IREN": "https://iren.gcs-web.com/news-releases/news-release-details/sample-release",
            "ZS": "https://ir.zscaler.com/news-releases/news-release-details/sample-release",
        }
        for symbol, article in articles.items():
            with self.subTest(symbol=symbol):
                row, = parse_headlines(symbol, RSS.replace(NVIDIA.encode(), article.encode()), NOW)
                self.assertEqual(row["publisher"], SOURCES[symbol].publisher)
                self.assertEqual(row["url"], article)
                with self.assertRaises(ValueError):
                    parse_headlines(symbol, RSS.replace(NVIDIA.encode(), (article + "?external=1").encode()), NOW)
                for other in set(articles.values()) - {article}:
                    with self.assertRaises(ValueError):
                        parse_headlines(symbol, RSS.replace(NVIDIA.encode(), other.encode()), NOW)

    def test_duplicate_urls_and_empty_feed(self):
        item = RSS.split(b"<channel>")[1].split(b"</channel>")[0]
        result = parse_headlines("NVDA", b"<rss><channel>" + 2 * item + b"</channel></rss>", NOW)
        self.assertEqual(len(result), 1)
        self.assertEqual(parse_headlines("NVDA", b"<rss><channel/></rss>", NOW), [])

    def test_independent_coverage_cache_stale_expiry_and_retry(self):
        clock = [1.0]
        fetch = Mock(side_effect=lambda s: ATOM if s == SOURCES["AAPL"] else RSS)
        provider = IssuerNewsProvider(fetcher=fetch, now=lambda: NOW, monotonic=lambda: clock[0])
        self.addCleanup(provider.close)
        first = provider.headlines(["AAPL", "NVDA"])
        self.assertEqual([i["symbol"] for i in first["items"]], ["NVDA", "AAPL"])
        first["items"][0]["title"] = "Caller changed only their copy"
        self.assertEqual(provider.headlines(["NVDA"])["items"][0]["title"], "Another release")
        self.assertEqual(fetch.call_count, 2)
        clock[0] += 901

        def partly_offline(source):
            if source == SOURCES["NVDA"]:
                raise OSError("offline")
            return ATOM
        fetch.side_effect = partly_offline
        retained = provider.headlines(["AAPL", "NVDA"])
        self.assertEqual([x["status"] for x in retained["sources"]], ["available", "stale"])
        self.assertEqual(len(retained["items"]), 2)
        provider.headlines(["NVDA"])
        self.assertEqual(fetch.call_count, 4)
        clock[0] += 86_400
        expired = provider.headlines(["NVDA"])
        self.assertEqual(expired["sources"][0]["status"], "unavailable")
        self.assertEqual(expired["items"], [])

    def test_concurrent_reads_share_acquisition(self):
        entered, release = threading.Event(), threading.Event()
        def waiting(source):
            entered.set()
            release.wait(2)
            return RSS
        fetch = Mock(side_effect=waiting)
        provider = IssuerNewsProvider(fetcher=fetch, now=lambda: NOW)
        self.addCleanup(provider.close)
        with ThreadPoolExecutor(max_workers=3) as callers:
            tasks = [callers.submit(provider.headlines, ["NVDA"]) for _ in range(3)]
            self.assertTrue(entered.wait(1))
            release.set()
            self.assertTrue(all(t.result()["sources"][0]["status"] == "available" for t in tasks))
        self.assertEqual(fetch.call_count, 1)

    def test_unsupported_symbols_make_no_provider_requests(self):
        fetch = Mock()
        p = IssuerNewsProvider(fetcher=fetch, now=lambda: NOW)
        self.addCleanup(p.close)
        for symbols in ([], ["OTHER"], ["NVDA", "NVDA"], ["GOOGL", "AAPL", "NVDA"], "AAPL"):
            with self.assertRaises(ValueError):
                p.headlines(symbols)
        fetch.assert_not_called()
