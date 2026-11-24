from unittest import TestCase
from unittest.mock import Mock

from backend.issuer_dividends import DIVIDEND_ROUTE, IssuerDividends, TSM_DIVIDEND_URL, parse_tsm_dividends
from backend.owner_api import OwnerResearchService
from tests.test_owner_api import request


NOW = "2026-11-23T18:40:00Z"


def authored_table():
    def day(value):
        return f'<time datetime="{value}T12:00:00Z">{value.replace("-", "/")}</time>'

    ex = day("2026-12-10")
    paid = day("2027-01-07")
    return f"""
    <html><body><table class="cols-1">
      <tr><th></th><th>2Q26</th></tr>
      <tr><th id="view-field-ex-dividend-date-table-column">Ex-Dividend Date</th><td>{ex}</td></tr>
      <tr><th>Record Date</th><td>{day("2026-12-16")} (Common Shares)<br>{ex} (ADR)</td></tr>
      <tr><th>Cash Dividend</th><td>NT$8.25 per common share<br>~US$1.10 per ADR</td></tr>
      <tr><th>Distribution Date</th><td>{paid} (Common Shares)<br>{paid} (ADR)</td></tr>
      <tr><th>Detailed Announcement</th><td><a href="https://pr.tsmc.com/english/news/1234">2Q26 Announcement</a></td></tr>
    </table></body></html>
    """.encode()


class DividendScheduleTests(TestCase):
    def test_original_schedule_preserves_two_securities_and_estimated_amount(self):
        payment, = parse_tsm_dividends(authored_table(), NOW)
        self.assertEqual((payment["fiscal_year"], payment["fiscal_quarter"], payment["ex_dividend_date"]),
                         (2026, 2, "2026-12-10"))
        self.assertEqual(payment["ads"], {"currency": "USD", "amount": "1.10", "estimated": True,
                         "record_date": "2026-12-10", "payment_date": "2027-01-07"})
        self.assertEqual(payment["common"], {"currency": "TWD", "amount": "8.25", "estimated": False,
                         "record_date": "2026-12-16", "payment_date": "2027-01-07"})
        self.assertEqual(payment["announcement_url"], "https://pr.tsmc.com/english/news/1234")

    def test_wrong_original_dates_paths_units_and_quarters_are_not_projected(self):
        for old, new in [(b"2026/12/16", b"2026/12/17"), (b"2027-01-07", b"2026-12-08"),
                         (b"US$1.10", b"NT$1.10"), (b"(Common Shares)", b"(ADR)"),
                         (b"2Q26 Announcement", b"3Q26 Announcement"),
                         (b"https://pr.tsmc.com/english/news/1234", b"https://different.example/news/1234")]:
            with self.subTest(new=new), self.assertRaises(ValueError):
                parse_tsm_dividends(authored_table().replace(old, new), NOW)

    def test_error_retains_earlier_issuer_check_for_a_bounded_period(self):
        clock = [100]
        fetch = Mock(side_effect=[authored_table(), OSError(), OSError()])
        reader = IssuerDividends(fetcher=fetch, now=lambda: NOW, clock=lambda: clock[0])
        first = reader.schedule()
        self.assertEqual(first["status"], "checked")
        self.assertEqual(reader.schedule(), first)
        fetch.assert_called_once_with(TSM_DIVIDEND_URL)
        clock[0] += 1800
        after = reader.schedule()
        self.assertEqual(after, {**first, "status": "stale"})
        clock[0] += 24 * 3600
        late = reader.schedule()
        self.assertEqual((late["status"], late["checked_at"], late["payments"]), ("unavailable", None, []))

    def test_exact_tsm_route_is_authenticated_and_fetches_only_the_official_page(self):
        fetch = Mock(return_value=authored_table())
        service = OwnerResearchService(Mock(), owner_inspection=True, issuer_dividends=IssuerDividends(fetcher=fetch, now=lambda: NOW))
        url = DIVIDEND_ROUTE + "?symbol=TSM&cik=0001046179"
        self.assertEqual(request(service, url, headers=[])[0], 401)
        self.assertEqual(request(service, url.replace("TSM", "AAPL"))[0], 404)
        self.assertEqual(request(service, url + "&source=https://example.com")[0], 400)
        fetch.assert_not_called()
        self.assertEqual(request(service, url)[1]["symbol"], "TSM")
        fetch.assert_called_once_with(TSM_DIVIDEND_URL)
