from datetime import date
from unittest import TestCase
from unittest.mock import Mock

from backend.owner_api import OwnerResearchService
from backend.owner_treasury import OwnerTreasury, TREASURY_ROUTE, TREASURY_SOURCE, treasury_observations
from tests.test_owner_api import request


NOW = "2026-11-23T22:00:00Z"
ROWS = b"observation_date,DGS10\r\n2026-11-11,\r\n2026-11-12,4.61\r\n2026-11-13,4.55\r\n2026-11-16,.\r\n2026-11-17,4.30\r\n"


class TreasuryReferenceTests(TestCase):
    def test_uses_only_dated_nominal_ten_year_observations(self):
        start, end = date(2026, 11, 1), date(2026, 11, 30)
        points = treasury_observations(ROWS, start, end)
        self.assertEqual([row["date"] for row in points], ["2026-11-12", "2026-11-13", "2026-11-17"])
        self.assertEqual(points[-1]["percent"], "4.30")
        variants = [(b"DGS10", b"DGS2"), (b"2026-11-17", b"2026-11-13"), (b"2026-11-17", b"2026-11-15"),
                    (b"2026-11-17", b"2026-12-01"), (b"4.30", b"4.30%"), (b"4.30", b"54.30"), (b"4.30", b"1e1")]
        for before, after in variants:
            with self.subTest(after=after), self.assertRaises(ValueError):
                treasury_observations(ROWS.replace(before, after), start, end)

    def test_cache_labels_old_observation_and_never_replaces_it_with_a_zero(self):
        monotonic = [100]
        current = [NOW]
        fetch = Mock(side_effect=[ROWS, OSError(), OSError()])
        rate = OwnerTreasury(now=lambda: current[0], clock=lambda: monotonic[0], fetch=fetch)
        first = rate.reference()
        self.assertEqual(first["status"], "stale")
        self.assertEqual(first["observations"][-1], {"date": "2026-11-17", "percent": "4.30"})
        self.assertEqual(rate.reference(), first)
        fetch.assert_called_once_with("https://fred.stlouisfed.org/graph/fredgraph.csv?id=DGS10&cosd=2026-10-02&coed=2026-11-23")
        current[0] = "2026-11-24T02:00:00Z"
        monotonic[0] += 4 * 3600
        self.assertEqual(rate.reference(), first)
        current[0] = "2026-11-30T16:00:00Z"
        monotonic[0] += 7 * 86400
        late = rate.reference()
        self.assertEqual((late["status"], late["retrieved_at"], late["observations"]), ("unavailable", None, []))

    def test_only_authenticated_reference_with_no_caller_selected_source(self):
        recent = ROWS.replace(b"2026-11-17", b"2026-11-20")
        fetch = Mock(return_value=recent)
        rate = OwnerTreasury(now=lambda: NOW, fetch=fetch)
        service = OwnerResearchService(Mock(), owner_inspection=True, treasury=rate)
        self.assertEqual(request(service, TREASURY_ROUTE, headers=[])[0], 401)
        self.assertEqual(request(service, TREASURY_ROUTE + "?series=DGS2")[0], 400)
        fetch.assert_not_called()
        status, reply, _ = request(service, TREASURY_ROUTE)
        self.assertEqual(status, 200)
        self.assertEqual((reply["status"], reply["currency"], reply["source_url"]), ("available", "USD", TREASURY_SOURCE))
        self.assertEqual(reply["observations"][-1], {"date": "2026-11-20", "percent": "4.30"})
