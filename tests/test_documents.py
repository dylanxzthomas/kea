"""Offline synthetic ingestion tests; fixture identities never contact SEC."""
from dataclasses import asdict
import errno
from hashlib import sha256
import io
import unittest
from unittest.mock import Mock, patch
from urllib import error

from backend import documents as doc


URL = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026000123/issuer-20261101.htm"
PUBLISHED = "2026-11-01T20:30:00Z"
RETRIEVED = "2026-11-18T20:00:00Z"
# An explicitly fictional fixture identity. Every acquisition test injects a
# fake transport or patches the opener; this is never sent to a live provider.
FIXTURE_AGENT = "Offline Fixture Operator documents@unit.invalid"


def extract(html, **kwargs):
    body = html.encode("utf-8") if isinstance(html, str) else html
    return doc.extract_document(body, source_url=URL, published_at=PUBLISHED, retrieved_at=RETRIEVED, **kwargs)


class NoWait:
    def __init__(self):
        self.calls = 0

    def wait(self):
        self.calls += 1


class HTTPFixture(io.BytesIO):
    def __init__(self, body=b"<p>Actual fixture document.</p>", *, status=200, headers=None, url=URL):
        super().__init__(body)
        self.status = status
        self.headers = {"Content-Type": "text/html", **(headers or {})}
        self.url = url
        self.read_sizes = []

    def geturl(self):
        return self.url

    def read1(self, size=-1):
        self.read_sizes.append(size)
        return super().read(size)


class URLTests(unittest.TestCase):
    def test_only_literal_archive_urls_are_allowed(self):
        self.assertEqual(doc.validate_filing_url(URL), URL)
        for invalid in (
            URL.replace("https:", "http:"), URL.replace("www.sec.gov", "sec.gov"),
            URL.replace("www.sec.gov", "www.sec.gov.evil.invalid"),
            URL.replace("www.sec.gov", "evil.invalid@www.sec.gov"),
            URL.replace("www.sec.gov", "www.sec.gov@evil.invalid"),
            URL.replace("www.sec.gov", "www.sec.gov:443"),
            URL.replace("www.sec.gov", "WWW.SEC.GOV"),
            URL.replace("/1045810/", "/0/"), URL.replace("/1045810/", "/12345678901/"),
            URL.replace("000104581026000123", "0001045810-26-000123"),
            URL.replace("issuer-20261101.htm", "../issuer.htm"),
            URL.replace("issuer-20261101.htm", "%2e%2e%2fissuer.htm"),
            URL.replace("issuer-20261101.htm", "folder/issuer.htm"),
            URL.replace("issuer-20261101.htm", "issuer..htm"),
            URL.replace("issuer-20261101.htm", "issue\\r.htm"),
            URL.replace("issuer-20261101.htm", "issüer.htm"),
            URL + "?download=1", URL + "#section", URL + "/", URL + "\n", " " + URL,
            URL.replace("https://", "file:///"), URL.replace("https://", "data:"), None, 12,
        ):
            with self.subTest(url=invalid), self.assertRaises(doc.DocumentError):
                doc.validate_filing_url(invalid)


class ExtractionTests(unittest.TestCase):
    def test_provenance_dates_hash_and_coverage_are_exact(self):
        raw = b"<html><body><p>Revenue context.</p></body></html>"
        result = extract(raw)
        self.assertEqual(result.source_url, URL)
        self.assertEqual(result.published_at, PUBLISHED)
        self.assertEqual(result.retrieved_at, RETRIEVED)
        self.assertEqual(result.raw_sha256, sha256(raw).hexdigest())
        self.assertEqual(result.parser_version, doc.PARSER_VERSION)
        self.assertEqual(result.coverage, "source_excerpt")
        self.assertFalse(result.truncated)
        self.assertTrue(any("cover page" in item for item in result.limitations))
        self.assertEqual(asdict(result), asdict(extract(raw)))

    def test_drops_scripts_styles_head_comments_and_inline_xbrl_hidden(self):
        html = """<html><head><title>Do not treat title as filing text</title>
        <style>.x { color: red; }</style></head><body>
        <p>Visible <b>operating</b> context.</p><!-- secret comment -->
        <script>secretScript(100);</script><style>secretStyle</style>
        <ix:hidden><ix:nonNumeric>secretHiddenXBRL</ix:nonNumeric></ix:hidden>
        <template>secretTemplate</template><noscript>secretNoScript</noscript>
        <p>Second paragraph.</p></body></html>"""
        text = extract(html).text
        self.assertEqual(text, "Visible operating context.\nSecond paragraph.")
        self.assertNotIn("secret", text)

    def test_hidden_attributes_inherit_through_children(self):
        html = """<p>First.</p><div hidden='false'><b>Never visible</b></div>
        <div aria-hidden='TRUE'><span>Not accessible</span></div>
        <div style='color:red; DISPLAY: none !important;'><p>Hidden display</p></div>
        <span style='visibility : hidden'>Hidden visibility</span>
        <div style='content-visibility:hidden'>Hidden content</div><p>Last.</p>"""
        self.assertEqual(extract(html).text, "First.\nLast.")

    def test_preserves_pretty_printed_table_rows_cells_and_empty_columns(self):
        html = """<p>Summary</p><table>
        <tr><th>Period</th>\n<th>Revenue</th><th>Margin</th></tr>
        <tr>\n<td>Q1</td><td>10 &amp; 12</td>\n<td>17%</td></tr>
        <tr><td></td><td>Missing first</td><td></td></tr></table>"""
        self.assertEqual(extract(html).text, "Summary\nPeriod\tRevenue\tMargin\nQ1\t10 & 12\t17%\n\tMissing first\t")

    def test_inline_whitespace_unicode_entities_and_linebreaks(self):
        html = "<p>Café&nbsp; &amp; 東京 <span>10</span> <span>million</span>\n dollars.</p><p>e\u0301<br>Next&#8212;line.</p>"
        self.assertEqual(extract(html).text, "Café & 東京 10 million dollars.\ne\u0301\nNext—line.")
        self.assertIn("e\u0301", extract(html).text)  # no NFC recomposition

    def test_malformed_markup_is_conservative_and_bounded(self):
        self.assertEqual(extract("<p>Visible <b>text</p><p>after").text, "Visible text\nafter")
        self.assertEqual(extract("<p>Before</p><div hidden><span>secret</wrong><p>also secret").text, "Before")
        with self.assertRaises(doc.DocumentError):
            extract("<script/>not visible script text")
        with self.assertRaises(doc.DocumentError):
            extract("<div>" * (doc.MAX_HTML_DEPTH + 1) + "deep")

    def test_text_is_capped_and_truncation_refers_to_normalized_visible_text(self):
        result = extract("<p>" + "x" * 12_001 + "</p>")
        self.assertEqual(len(result.text), 12_000)
        self.assertTrue(result.truncated)
        self.assertFalse(extract("<p>" + "x" * 12_000 + "</p>").truncated)
        self.assertEqual(extract("<p>東京word</p>", max_characters=2).text, "東京")
        for bound in (0, -1, 12_001, 1.5, True):
            with self.subTest(bound=bound), self.assertRaises(doc.DocumentError):
                extract("<p>Content</p>", max_characters=bound)

    def test_markup_heavy_document_above_old_raw_cap_keeps_bounded_text_and_full_hash(self):
        raw = b"<p>Fictional financial context.</p><!--" + b"x" * 3_000_000 + b"-->"
        self.assertGreater(len(raw), 3_000_000)
        self.assertLess(len(raw), doc.MAX_DOCUMENT_BYTES)
        result = extract(raw, max_characters=200)
        self.assertEqual(result.text, "Fictional financial context.")
        self.assertEqual(result.raw_sha256, sha256(raw).hexdigest())
        self.assertFalse(result.truncated)
        self.assertIn("of 28 characters", result.limitations[-1])

    def test_raw_cap_accepts_sixteen_million_markup_bytes_but_not_one_more(self):
        self.assertEqual(doc.MAX_DOCUMENT_BYTES, 16_000_000)
        prefix, suffix = b"<p>Synthetic context.</p><!--", b"-->"
        raw = prefix + b"x" * (16_000_000 - len(prefix) - len(suffix)) + suffix
        self.assertGreater(len(raw), 8_000_000)
        result = extract(raw, max_characters=200)
        self.assertEqual(result.text, "Synthetic context.")
        self.assertEqual(result.raw_sha256, sha256(raw).hexdigest())
        self.assertFalse(result.truncated)
        self.assertEqual(doc.MAX_NORMALIZED_CHARACTERS, 3_000_000)
        self.assertEqual(doc.MAX_EXCERPT_CHARACTERS, 12_000)
        with self.assertRaisesRegex(doc.DocumentError, "16 MB limit"):
            extract(raw + b" ", max_characters=200)

    def test_normalized_cap_stays_three_million_even_when_raw_body_cap_is_sixteen(self):
        normalized = "x" * doc.MAX_NORMALIZED_CHARACTERS
        raw = ("<p>" + normalized + "</p>").encode()
        self.assertLess(len(raw), doc.MAX_DOCUMENT_BYTES)
        result = extract(raw, start_character=doc.MAX_NORMALIZED_CHARACTERS-200, max_characters=200)
        self.assertEqual(result.text, "x" * 200)
        self.assertIn("[2999800,3000000) of 3000000 characters", result.limitations[-1])
        with self.assertRaisesRegex(doc.DocumentError, "normalized-character limit"):
            extract(("<p>" + normalized + "x</p>").encode(), max_characters=200)
        with self.assertRaisesRegex(doc.DocumentError, "start must be an integer"):
            extract(raw, start_character=3_000_000, max_characters=200)

    def test_window_beyond_old_prefix_preserves_full_hash_and_exact_range(self):
        prefix = "Cover page. " * 1100
        normalized = prefix.rstrip() + "\nRevenue\t$12 million\nTrailing context."
        body = ("<p>" + prefix + "</p><table><tr><td>Revenue</td><td>$12 million</td></tr></table><p>Trailing context.</p>").encode()
        start = normalized.index("Revenue")
        result = extract(body, start_character=start, max_characters=len("Revenue\t$12 million"))
        self.assertGreater(start, 12000)
        self.assertEqual(result.text, "Revenue\t$12 million")
        self.assertEqual(result.raw_sha256, sha256(body).hexdigest())
        self.assertTrue(result.truncated)
        receipt = result.limitations[-1]
        self.assertIn(f"[{start},{start + len(result.text)}) of {len(normalized)}", receipt)
        self.assertIn(sha256(normalized.encode()).hexdigest(), receipt)
        self.assertIn("Full acquired-byte SHA-256: " + result.raw_sha256, receipt)

    def test_window_uses_codepoints_not_bytes_or_graphemes_and_tail_is_bounded(self):
        result = extract("<p>é東京e\u0301 tail</p>", start_character=3, max_characters=2)
        self.assertEqual(result.text, "e\u0301")
        self.assertIn("[3,5)", result.limitations[-1])
        tail = extract("<p>Alpha\nBeta</p>", start_character=6, max_characters=12)
        self.assertEqual(tail.text, "Beta")
        self.assertTrue(tail.truncated)  # omitted prefix even when the tail fits
        self.assertEqual(extract("<p>Alpha</p>").text, extract("<p>Alpha</p>", start_character=0).text)
        self.assertFalse(extract("<p>Alpha</p>", start_character=0).truncated)

    def test_bad_outside_or_whitespace_only_windows_fail_without_prefix_fallback(self):
        for start in (-1, True, False, 1.0, "1", None, doc.MAX_NORMALIZED_CHARACTERS, doc.MAX_DOCUMENT_BYTES, 10**100):
            with self.subTest(start=start), self.assertRaises(doc.DocumentError):
                extract("<p>Alpha</p>", start_character=start)
        for start in (5, 6):
            with self.subTest(start=start), self.assertRaisesRegex(doc.DocumentError, "outside"):
                extract("<p>Alpha</p>", start_character=start)
        with self.assertRaisesRegex(doc.DocumentError, "non-whitespace"):
            extract("<p>Alpha</p><p>Beta</p>", start_character=5, max_characters=1)

    def test_bot_block_pages_are_not_source_evidence(self):
        for html in (
            "<html><title>SEC.gov | Your Request Originates from an Undeclared Automated Tool</title><p>More information</p></html>",
            "<title>Access Denied</title><p>Security reference</p>",
            "<h1>Request Rate Threshold Exceeded</h1>",
            "<p>Please declare your traffic by updating your user agent.</p>",
            "Access Denied: reference 123",
        ):
            with self.subTest(html=html), self.assertRaises(doc.DocumentError):
                extract(html)
        # Ordinary business disclosure containing those words is not a bot page.
        self.assertIn("access denied", extract("<p>Our customers received access denied errors during an outage.</p>").text)

    def test_empty_nonhtml_oversized_and_hidden_only_fail(self):
        for body in (b"", b" ", b"<script>hidden</script>", b"<div hidden>all hidden</div>", b"x" * (doc.MAX_DOCUMENT_BYTES + 1), "wrong-type"):
            with self.subTest(kind=type(body)), self.assertRaises(doc.DocumentError):
                # Call directly so a string remains an intentionally wrong type.
                doc.extract_document(body, source_url=URL, published_at=PUBLISHED, retrieved_at=RETRIEVED)
        for content_type in ("application/pdf", "text/plain", "application/json", "", None):
            with self.subTest(content_type=content_type), self.assertRaises(doc.DocumentError):
                extract(b"<p>Content</p>", content_type=content_type)

    def test_declared_legacy_encodings_and_invalid_bytes(self):
        self.assertEqual(extract("<p>Company’s context</p>".encode("cp1252"), content_type="text/html; charset=windows-1252").text, "Company’s context")
        self.assertEqual(extract(b"<meta charset='windows-1252'><p>Company\x92s context</p>").text, "Company’s context")
        with self.assertRaises(doc.DocumentError):
            extract(b"<p>Company\xff</p>")
        with self.assertRaises(doc.DocumentError):
            extract(b"<p>Content</p>", content_type="text/html; charset=utf-16")
        self.assertEqual(extract(b"\xef\xbb\xbf<p>Content</p>", content_type="text/html; charset=utf-8").text, "Content")
        with self.assertRaises(doc.DocumentError):
            extract(b"\xef\xbb\xbf", content_type="text/html; charset=utf-8")

    def test_invalid_publication_and_retrieval_dates_fail(self):
        for published, retrieved in (("2026-02-30", RETRIEVED), (None, RETRIEVED), (PUBLISHED, "2026-11-18T20:00:00"), (PUBLISHED, "bad")):
            with self.subTest(published=published, retrieved=retrieved), self.assertRaises(doc.DocumentError):
                doc.extract_document(b"<p>Content</p>", source_url=URL, published_at=published, retrieved_at=retrieved)
        result = doc.extract_document(b"<p>Content</p>", source_url=URL, published_at="2026-11-01", retrieved_at=RETRIEVED)
        self.assertEqual(result.published_at, "2026-11-01")


class ClientTests(unittest.TestCase):
    def client(self, fetcher, **kwargs):
        return doc.DocumentClient(FIXTURE_AGENT, fetcher=fetcher, throttle=NoWait(), now=lambda: RETRIEVED, **kwargs)

    def test_injected_acquisition_passes_bounds_headers_and_original_time(self):
        fetcher = Mock(return_value=doc.FetchResponse(200, b"<p>Document text.</p>", URL))
        client = self.client(fetcher)
        result = client.fetch_brief({"is_demo": False, "filing_url": URL, "published_at": PUBLISHED})
        self.assertEqual(result.text, "Document text.")
        self.assertEqual(result.retrieved_at, RETRIEVED)
        self.assertEqual(client.throttle.calls, 1)
        req = fetcher.call_args.args[0]
        self.assertEqual(req.full_url, URL)
        self.assertEqual(req.get_header("User-agent"), FIXTURE_AGENT)
        self.assertEqual(req.get_header("Accept-encoding"), "identity")
        self.assertEqual(fetcher.call_args.kwargs, {"timeout": 5.0, "max_bytes": 16_000_000})

    def test_identity_and_brief_validation_precede_transport(self):
        fetcher = Mock()
        for identity in ("", "Name fake@example.com", "Name bad\ncontact@unit.invalid", None):
            with self.subTest(identity=identity), self.assertRaises(doc.DocumentError):
                doc.DocumentClient(identity, fetcher=fetcher, throttle=NoWait()).fetch(URL, published_at=PUBLISHED)
        for brief in ({}, {"is_demo": True}, {"is_demo": 0, "filing_url": URL}, None):
            with self.subTest(brief=brief), self.assertRaises(doc.DocumentError):
                self.client(fetcher).fetch_brief(brief)
        fetcher.assert_not_called()

    def test_client_selection_passes_through_and_bad_bounds_precede_transport(self):
        fetcher = Mock(return_value=doc.FetchResponse(200, b"<p>Cover</p><p>Actual excerpt.</p>", URL))
        client = self.client(fetcher)
        result = client.fetch_brief({"is_demo": False, "filing_url": URL, "published_at": PUBLISHED},
                                   start_character=6, max_characters=6)
        self.assertEqual(result.text, "Actual")
        self.assertEqual(client.throttle.calls, 1)
        fetcher.reset_mock()
        for values in ({"start_character": True}, {"start_character": -1}, {"max_characters": 12001}):
            with self.subTest(values=values), self.assertRaises(doc.DocumentError):
                client.fetch(URL, published_at=PUBLISHED, **values)
        fetcher.assert_not_called()
        self.assertEqual(client.throttle.calls, 1)

    def test_invalid_url_or_date_never_reaches_transport(self):
        fetcher = Mock()
        with self.assertRaises(doc.DocumentError):
            self.client(fetcher).fetch("https://evil.invalid/a.htm", published_at=PUBLISHED)
        with self.assertRaises(doc.DocumentError):
            self.client(fetcher).fetch(URL, published_at="invalid")
        fetcher.assert_not_called()

    def test_http_errors_redirects_timeouts_and_wrong_responses_are_explicit(self):
        failures = [
            error.HTTPError(URL, 403, "Forbidden", {}, None),
            error.HTTPError(URL, 301, "Moved", {"Location": "https://evil.invalid"}, None),
            error.URLError("offline"), TimeoutError(),
        ]
        for failure in failures:
            with self.subTest(failure=type(failure)), self.assertRaises(doc.DocumentError):
                self.client(Mock(side_effect=failure)).fetch(URL, published_at=PUBLISHED)
        responses = [
            doc.FetchResponse(403, b"blocked", URL),
            doc.FetchResponse(200, b"<p>Content</p>", "https://evil.invalid/a.htm"),
            doc.FetchResponse(200, b"<p>Content</p>", URL, content_encoding="gzip"),
            doc.FetchResponse(200, b"<p>Content</p>", URL, content_encoding=None),
            doc.FetchResponse(200, b"x" * (doc.MAX_DOCUMENT_BYTES + 1), URL),
            {"body": b"content"},
        ]
        for response in responses:
            with self.subTest(response=type(response)), self.assertRaises(doc.DocumentError):
                self.client(Mock(return_value=response)).fetch(URL, published_at=PUBLISHED)

    def test_elapsed_budget_catches_slow_injected_transport(self):
        clock = Mock(side_effect=[0.0, doc.STREAM_BUDGET_SECONDS + 0.1])
        client = self.client(Mock(return_value=doc.FetchResponse(200, b"<p>Content</p>", URL)), monotonic=clock)
        with self.assertRaisesRegex(doc.DocumentError, "time budget"):
            client.fetch(URL, published_at=PUBLISHED)
        client.fetcher.assert_called_once()

    def test_temporary_transport_type_requires_direct_sec_identity_and_valid_response_shape(self):
        for response in (error.HTTPError(URL, 429, "Rate limited", {}, None), error.URLError(TimeoutError()),
                         ConnectionResetError(errno.ECONNRESET, "Connection reset"), doc.FetchResponse(503, b"", URL)):
            transport = Mock(side_effect=response) if isinstance(response, Exception) else Mock(return_value=response)
            with self.subTest(response=repr(response)), self.assertRaises(doc.TransientSECDocumentError) as failure:
                self.client(transport).fetch(URL, published_at=PUBLISHED)
            self.assertEqual(failure.exception.source_url, URL)
        for response in (error.HTTPError("https://wrong.invalid/report.htm", 503, "Busy", {}, None),
                         error.URLError("unclear"), error.HTTPError(URL, 404, "Missing", {}, None),
                         doc.FetchResponse(503, b"", URL + "?redirect"), doc.FetchResponse(503, {}, URL)):
            transport = Mock(side_effect=response) if isinstance(response, Exception) else Mock(return_value=response)
            with self.subTest(response=repr(response)), self.assertRaises(doc.DocumentError) as failure:
                self.client(transport).fetch(URL, published_at=PUBLISHED)
            self.assertNotIsInstance(failure.exception, doc.TransientSECDocumentError)

    def test_default_transport_accepts_eleven_seconds_without_retry(self):
        fixture = HTTPFixture()
        opener = Mock()
        opener.open.return_value = fixture
        # Acquisition start, transport start, first read, EOF read, post-fetch.
        clock = Mock(side_effect=[0.0, 0.0, 0.0, 11.0, 11.0])
        with patch.object(doc.request, "build_opener", return_value=opener):
            result = doc.DocumentClient(FIXTURE_AGENT, throttle=NoWait(), now=lambda: RETRIEVED,
                                        monotonic=clock).fetch(URL, published_at=PUBLISHED)
        self.assertEqual(result.text, "Actual fixture document.")
        opener.open.assert_called_once()
        self.assertEqual(opener.open.call_args.kwargs, {"timeout": 5.0})
        self.assertTrue(fixture.closed)

    def test_only_the_extended_client_can_finish_a_slow_document(self):
        for budget, allowed in ((doc.STREAM_BUDGET_SECONDS, False),
                                (doc.AUTOMATIC_STREAM_BUDGET_SECONDS, True)):
            with self.subTest(budget=budget):
                fixture = HTTPFixture()
                opener = Mock()
                opener.open.return_value = fixture
                clock = Mock(side_effect=[0.0, 0.0, 0.0, 52.0, 52.0])
                throttle = NoWait()
                client = doc.DocumentClient(FIXTURE_AGENT, throttle=throttle, now=lambda: RETRIEVED,
                                            monotonic=clock, stream_budget_seconds=budget)

                with patch.object(doc.request, "build_opener", return_value=opener) as build:
                    if allowed:
                        result = client.fetch(URL, published_at=PUBLISHED)
                        self.assertEqual(result.text, "Actual fixture document.")
                    else:
                        with self.assertRaisesRegex(doc.DocumentError, "time budget"):
                            client.fetch(URL, published_at=PUBLISHED)

                self.assertEqual(throttle.calls, 1)
                self.assertIsInstance(build.call_args.args[0], doc.NoRedirect)
                self.assertEqual(opener.open.call_args.kwargs, {"timeout": doc.SOCKET_TIMEOUT_SECONDS})
                self.assertTrue(fixture.closed)

    def test_extended_budget_refuses_a_late_completed_response(self):
        fetcher = Mock(return_value=doc.FetchResponse(200, b"<p>Content</p>", URL))
        client = self.client(fetcher, monotonic=Mock(side_effect=[0.0, 75.1]),
                             stream_budget_seconds=doc.AUTOMATIC_STREAM_BUDGET_SECONDS)
        with self.assertRaisesRegex(doc.DocumentError, "time budget"):
            client.fetch(URL, published_at=PUBLISHED)
        self.assertEqual(fetcher.call_args.kwargs,
                         {"timeout": doc.SOCKET_TIMEOUT_SECONDS, "max_bytes": doc.MAX_DOCUMENT_BYTES})

    def test_stream_budget_requires_an_explicit_bounded_number(self):
        for budget in (True, None, "75", 29, 76, float("nan"), float("inf")):
            with self.subTest(budget=budget), self.assertRaises(doc.DocumentError):
                self.client(Mock(), stream_budget_seconds=budget)

    def test_default_transport_is_patched_no_redirect_bounded_and_closed(self):
        fixture = HTTPFixture()
        opener = Mock()
        opener.open.return_value = fixture
        with patch.object(doc.request, "build_opener", return_value=opener) as build:
            client = doc.DocumentClient(FIXTURE_AGENT, throttle=NoWait(), now=lambda: RETRIEVED)
            result = client.fetch(URL, published_at=PUBLISHED)
        self.assertEqual(result.text, "Actual fixture document.")
        self.assertIsInstance(build.call_args.args[0], doc.NoRedirect)
        self.assertEqual(opener.open.call_args.kwargs, {"timeout": doc.SOCKET_TIMEOUT_SECONDS})
        self.assertTrue(fixture.closed)
        self.assertTrue(all(0 < size <= doc.READ_CHUNK_BYTES for size in fixture.read_sizes))

    def test_transport_checks_announced_and_actual_size_and_encoding(self):
        fixtures = [
            HTTPFixture(headers={"Content-Length": str(doc.MAX_DOCUMENT_BYTES + 1)}),
            HTTPFixture(headers={"Content-Length": "-1"}),
            HTTPFixture(headers={"Content-Length": "oops"}),
            HTTPFixture(headers={"Content-Encoding": "gzip"}),
            HTTPFixture(body=b"x" * (doc.MAX_DOCUMENT_BYTES + 1)),
            HTTPFixture(status=403),
        ]
        for fixture in fixtures:
            opener = Mock()
            opener.open.return_value = fixture
            with self.subTest(headers=fixture.headers), patch.object(doc.request, "build_opener", return_value=opener), self.assertRaises(doc.DocumentError):
                doc.DocumentClient(FIXTURE_AGENT, throttle=NoWait()).fetch(URL, published_at=PUBLISHED)
            self.assertTrue(fixture.closed)

    def test_transport_checks_deadline_between_reads(self):
        # A valid prefix must never escape as a successful partial document.
        for budget in (doc.STREAM_BUDGET_SECONDS, doc.AUTOMATIC_STREAM_BUDGET_SECONDS):
            with self.subTest(budget=budget):
                fixture = HTTPFixture(body=b"<p>Partial prefix.</p>" + b"x" * doc.READ_CHUNK_BYTES)
                opener = Mock()
                opener.open.return_value = fixture
                clock = Mock(side_effect=[0.0, 0.0, 0.0, budget + 1.0])
                with patch.object(doc.request, "build_opener", return_value=opener), patch.object(doc, "extract_document") as extract:
                    with self.assertRaisesRegex(doc.DocumentError, "time budget"):
                        doc.DocumentClient(FIXTURE_AGENT, throttle=NoWait(), monotonic=clock,
                                           stream_budget_seconds=budget).fetch(URL, published_at=PUBLISHED)
                    extract.assert_not_called()
                self.assertEqual(len(fixture.read_sizes), 1)
                opener.open.assert_called_once()
                self.assertTrue(fixture.closed)

    def test_no_exhibit_or_followup_fetch_is_implied_by_cover_page(self):
        fetcher = Mock(return_value=doc.FetchResponse(200, b"<h1>FORM 8-K</h1><p>See Exhibit 99.1 for earnings.</p><a href='ex99.htm'>Earnings release</a>", URL))
        result = self.client(fetcher).fetch(URL, published_at=PUBLISHED)
        fetcher.assert_called_once()
        self.assertIn("Exhibit 99.1", result.text)
        self.assertTrue(any("not fetched" in item for item in result.limitations))
        self.assertNotIn("revenue", result.text.lower())


if __name__ == "__main__":
    unittest.main()
