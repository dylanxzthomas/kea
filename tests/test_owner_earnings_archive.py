from dataclasses import replace
from datetime import date, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

from backend.earnings_headline import extract_earnings_headline
from backend.financial_history import OwnerFinancialHistory
from backend.owner_api import OwnerResearchService
from backend.owner_earnings_archive import OwnerEarningsArchive
from backend.research_api import SECClient
from tests.test_earnings_headline import (
    _ACQUIRED, _ALPHABET, _AMD, _BROADCOM, _DISTRIBUTION, _NVIDIA, _OUTLOOK,
    _alphabet_statement, _nvidia_statement, _peer_statement, _response, _source,
)
from tests.test_financial_history import REVENUE, fact, payload
from tests.test_filing_watch import fixture
from tests.test_owner_api import TOKEN, request


NOW = "2026-11-23T14:00:00Z"


def report(cik=_NVIDIA, *, number=None, end=None):
    source = _source(cik)
    html = _alphabet_statement() if cik == _ALPHABET else _nvidia_statement()
    parsed = extract_earnings_headline(source, _response(source, html), retrieved_at=_ACQUIRED)
    if number is None:
        return parsed
    filing = replace(source.filing, accession=f"{cik}-26-{number:06}", published_at=(end + timedelta(days=20)).isoformat())
    captured = replace(source, filing=filing, source_url=filing.document_url(source.selection.filename), index_url=filing.index_url)
    return replace(parsed, source=captured, current=replace(parsed.current, period_end=end),
                   prior=replace(parsed.prior, period_end=end-timedelta(days=364)))


class OwnerEarningsArchiveTests(unittest.TestCase):
    def directory(self):
        return Path(self.enterContext(TemporaryDirectory())).resolve()

    def test_peer_releases_require_the_supported_client_header_and_preserve_other_financials(self):
        sec = Mock(spec=SECClient)
        sec.monotonic = lambda: 10
        sec.company_facts.side_effect = lambda cik, **_: payload(cik)
        history = OwnerFinancialHistory(sec, receipt_dir=self.directory(), now=lambda: NOW)
        history.earnings_archive.retain_verified(report())
        service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=history)
        auth, accept = "Authorization: Bearer " + TOKEN, "Kea-Earnings-Archive: 2"
        for cik, symbol in ((_AMD, "AMD"), (_BROADCOM, "AVGO")):
            source = _source(cik)
            parsed = extract_earnings_headline(source, _response(source, _peer_statement(amd=cik == _AMD)), retrieved_at=_ACQUIRED)
            archive = history.earnings_archive.retain_verified(parsed)
            target = f"/owner/v1/financials?symbol={symbol}&history=extended"
            legacy_status, legacy, _ = request(service, target)
            peer_status, peer, _ = request(service, target, headers=[auth, accept])
            self.assertEqual((legacy_status, peer_status), (200, 200))
            self.assertNotIn("earnings_releases", legacy)
            self.assertEqual(peer.pop("earnings_releases"), archive)
            self.assertEqual(peer, legacy)
            for headers in ([auth, accept, accept], [auth, "Kea-Earnings-Archive: 3"]):
                self.assertEqual(request(service, target, headers=headers)[:2], (200, legacy))
            self.assertEqual(request(service, target, headers=[accept])[0], 401)
        nvidia = "/owner/v1/financials?symbol=NVDA"
        self.assertIn("earnings_releases", request(service, nvidia)[1])
        self.assertEqual(request(service, nvidia, headers=[auth, accept])[:2], request(service, nvidia)[:2])

    def test_microsoft_earnings_require_an_independent_reader_capability(self):
        sec = Mock(spec=SECClient)
        sec.monotonic = lambda: 10
        sec.company_facts.side_effect = lambda cik, **_: payload(cik)
        history = OwnerFinancialHistory(sec, receipt_dir=self.directory(), now=lambda: NOW)
        history.earnings_archive.releases = Mock(return_value=[{"symbol": "MSFT"}])
        service = OwnerResearchService(Mock(), owner_inspection=True, financial_history=history)
        auth = "Authorization: Bearer " + TOKEN
        target = "/owner/v1/financials?symbol=MSFT&history=extended"
        old_status, old, _ = request(service, target, headers=[auth, "Kea-Earnings-Archive: 2"])
        new_status, new, _ = request(service, target, headers=[auth, "Kea-Earnings-Archive: 2", "Kea-Microsoft-Earnings: 1"])
        self.assertEqual((old_status, new_status), (200, 200))
        self.assertEqual(new.pop("earnings_releases"), [{"symbol": "MSFT"}])
        self.assertEqual(old, new)
        self.assertEqual(request(service, target, headers=[auth, "Kea-Microsoft-Earnings: 1", "Kea-Microsoft-Earnings: 1"])[:2], (200, old))

    def test_store_survives_restart_retains_distinct_last_four_and_preserves_clock(self):
        root = self.directory()
        archive = OwnerEarningsArchive(root, now=lambda: NOW)
        original = report()
        archive.retain_verified(original)
        later = replace(original, retrieved_at=NOW)
        self.assertEqual(archive.retain_verified(later)[0]["reported_revenue"]["retrieved_at"], _ACQUIRED)
        for number in range(2, 6):
            archive.retain_verified(report(number=number, end=date(2026, 10, 25)-timedelta(days=(number-1)*91)))
        restored = OwnerEarningsArchive(root, now=lambda: NOW)
        rows = restored.releases(_NVIDIA)
        self.assertEqual(len(rows), 4)
        self.assertEqual(rows[0]["event_id"], original.source.filing.filing_id)
        self.assertEqual(rows[-1]["event_id"].rsplit('-', 1)[-1], "000004")
        moved = replace(original, current=replace(original.current, period_end=original.current.period_end-timedelta(days=1)),
                        prior=replace(original.prior, period_end=original.prior.period_end-timedelta(days=1)))
        self.assertEqual(restored.retain_verified(moved), rows)
        self.assertEqual(restored.releases(_ALPHABET), [])
        damaged = root / f"earnings-{_NVIDIA}.receipt"
        damaged.chmod(0o600)
        damaged.write_bytes(damaged.read_bytes().replace(b'"reported_revenue"', b'"bad"'))
        damaged.chmod(0o400)
        self.assertEqual(restored.releases(_NVIDIA), [])

    def test_outlook_can_enrich_the_same_capture_without_replacing_earnings_figures(self):
        archive = OwnerEarningsArchive(self.directory(), now=lambda: NOW)
        source = _source(_NVIDIA)
        body = _response(source, _nvidia_statement() + _OUTLOOK)
        original = extract_earnings_headline(source, body, retrieved_at=_ACQUIRED)
        old, = archive.retain_verified(replace(original, outlook=None))
        different = extract_earnings_headline(source, _response(source, _nvidia_statement() + _OUTLOOK.replace("120.0", "121.0")),
                                             retrieved_at=NOW)
        changed_result = replace(different, current=replace(different.current, amount=different.current.amount + 1,
                                                            cost_of_revenue=different.current.cost_of_revenue + 1))
        self.assertEqual(archive.retain_verified(changed_result), [old])
        row, = archive.retain_verified(different)
        self.assertEqual(row["reported_revenue"], old["reported_revenue"])
        self.assertEqual(row["reported_outlook"]["retrieved_at"], NOW)
        self.assertEqual(row["reported_outlook"]["source_sha256"], different.raw_sha256)
        self.assertNotEqual(different.raw_sha256, old["reported_revenue"]["source_sha256"])
        self.assertEqual(archive.releases(_NVIDIA), [row])

    def test_verified_distribution_enriches_the_same_earnings_notice(self):
        archive = OwnerEarningsArchive(self.directory(), now=lambda: NOW)
        source = _source(_NVIDIA)
        first, = archive.retain_verified(report())
        later = extract_earnings_headline(source, _response(source, _nvidia_statement() + _DISTRIBUTION), retrieved_at=NOW)
        mismatch = replace(later, prior=replace(later.prior, amount=later.prior.amount + 1,
                                               cost_of_revenue=later.prior.cost_of_revenue + 1))
        self.assertEqual(archive.retain_verified(mismatch), [first])
        updated, = archive.retain_verified(later)
        self.assertEqual(updated["reported_revenue"], first["reported_revenue"])
        self.assertEqual(updated["reported_cash_distribution"]["record_date"], "2026-12-03")
        self.assertEqual(updated["reported_cash_distribution"]["source_sha256"], later.raw_sha256)
        self.assertEqual(archive.releases(_NVIDIA), [updated])

    def test_gross_profit_enriches_only_the_same_original_bytes(self):
        archive = OwnerEarningsArchive(self.directory(), now=lambda: NOW)
        original = report()
        legacy = replace(original,
                         current=replace(original.current, gross_profit=None, cost_of_revenue=None),
                         prior=replace(original.prior, gross_profit=None, cost_of_revenue=None))
        first, = archive.retain_verified(legacy)
        different = replace(original, raw_sha256="f"*64)
        self.assertEqual(archive.retain_verified(different), [first])
        row, = archive.retain_verified(replace(original, retrieved_at=NOW))
        self.assertEqual(row["reported_revenue"]["retrieved_at"], first["reported_revenue"]["retrieved_at"])
        self.assertEqual(row["reported_revenue"]["current"]["gross_profit_millions"], "9000")
        self.assertEqual(row["reported_revenue"]["prior"]["cost_of_revenue_millions"], "2000")
        invalid = replace(original, current=replace(original.current, gross_profit=original.current.gross_profit + 1))
        with self.assertRaises(ValueError):
            archive.retain_verified(invalid)
        self.assertEqual(archive.releases(_NVIDIA), [row])

    def test_financial_history_scope_includes_the_same_issuer_only_and_does_not_change_facts(self):
        root = self.directory()
        sec = Mock(spec=SECClient)
        sec.monotonic = lambda: 10
        sec.company_facts.side_effect = lambda cik, **_: payload(cik, us_gaap={REVENUE: {"units": {"USD": [fact(42)]}}})
        history = OwnerFinancialHistory(sec, receipt_dir=root, now=lambda: NOW)
        original = history.history("GOOG")
        release = report(_ALPHABET)
        history.earnings_archive.retain_verified(release)
        apple = history.history("AAPL")
        alphabet = history.history("GOOG")
        shared = history.history("GOOGL", extended=True)
        self.assertNotIn("earnings_releases", apple)
        self.assertEqual(alphabet["metrics"], original["metrics"])
        self.assertEqual(shared["symbol"], "GOOGL")
        self.assertEqual(shared["earnings_releases"], alphabet["earnings_releases"])
        row, = shared["earnings_releases"]
        self.assertEqual(row["reported_revenue"]["exhibit_url"], release.source.source_url)
        self.assertIsNone(row["version_id"])

    def test_refresh_only_acquires_unique_newest_explicit_earnings_metadata(self):
        archive = OwnerEarningsArchive(self.directory(), now=lambda: NOW)
        sec, documents = Mock(), Mock()
        sec.monotonic.return_value = 3
        documents.throttle = sec.throttle
        original = report()
        sec.submissions_snapshot.return_value = fixture("NVDA", [
            (2, "8-K", "2026-11-16T16:00:00Z", "newer-non-earnings.htm"),
            (1, "8-K", original.source.filing.published_at, original.source.filing.primary_filename),
        ], retrieved=NOW)
        sec.submissions_snapshot.return_value.payload["filings"]["recent"]["items"] = ["5.02", "2.02,9.01"]
        with patch("backend.owner_earnings_archive._acquire", return_value=original) as acquire:
            archive.prewarm("NVDA", sec, documents)
            archive.prewarm("NVDA", sec, documents)
            acquire.assert_called_once_with(original.source.filing, documents)
        self.assertEqual(archive.releases(_NVIDIA)[0]["event_id"], original.source.filing.filing_id)
