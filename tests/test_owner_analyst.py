"""Authored analyst data, private API and explicit provider setup tests."""
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock
from urllib.parse import parse_qs, urlsplit

from backend.owner_analyst import ANALYST_ROUTE, LISTING_ANALYST_ROUTE, OwnerAnalystCoverage
from backend.owner_api import OwnerResearchService
from backend.owner_listings import OwnerSECListings
from backend.research_api import SECClient
from tests.test_owner_api import request


NOW = "2026-11-23T19:20:00Z"
KEY = "authored-example-fmp-key"
ROUTE = ANALYST_ROUTE + "?symbol=AAPL"
ESTIMATE = {"symbol": "AAPL", "date": "2027-09-30", "epsLow": -1.2, "epsAvg": -1.0, "epsHigh": -0.8,
            "numAnalystsEps": 7, "revenueLow": 95, "revenueAvg": 100, "revenueHigh": 120, "numAnalystsRevenue": 9}
GRADE = {"symbol": "AAPL", "date": "2026-11-20", "gradingCompany": "Fixture Research", "previousGrade": "Neutral",
         "newGrade": "Overweight", "action": "upgrade"}


class Response(BytesIO):
    status = 200

    def __init__(self, url, value):
        super().__init__(json.dumps(value).encode())
        self.url = url

    def geturl(self):
        return self.url


class AnalystTests(unittest.TestCase):
    def setUp(self):
        self.symbol = "AAPL"
        self.responses = {"/stable/analyst-estimates": [ESTIMATE], "/stable/grades": [GRADE]}
        self.fetch = Mock(side_effect=self.fixture)
        self.client = OwnerAnalystCoverage(KEY, open_request=self.fetch, now=lambda: NOW)
        self.owner = OwnerResearchService(Mock(), owner_inspection=True, analyst=self.client)

    def fixture(self, req, *, timeout):
        parsed = urlsplit(req.full_url)
        self.assertEqual((req.get_method(), parsed.scheme, parsed.netloc, timeout), ("GET", "https", "financialmodelingprep.com", 4))
        self.assertEqual(req.get_header("Apikey"), KEY)
        params = parse_qs(parsed.query)
        self.assertEqual(params.pop("symbol"), [self.symbol])
        self.assertEqual(params, {"period": ["annual"], "page": ["0"], "limit": ["10"]} if parsed.path.endswith("analyst-estimates") else {})
        return Response(req.full_url, self.responses[parsed.path])

    def test_authenticated_exact_attribution_and_number_ranges(self):
        self.assertEqual(request(self.owner, ROUTE, headers=[])[0], 401)
        self.assertEqual(request(self.owner, ROUTE, method="POST")[0], 405)
        self.assertEqual(request(self.owner, ROUTE + "&symbol=GOOG")[0], 400)
        self.assertEqual(request(self.owner, ANALYST_ROUTE + "?symbol=NONE")[0], 400)
        self.fetch.assert_not_called()
        status, value, _ = request(self.owner, ROUTE)
        self.assertEqual((status, value["status"], value["symbol"], value["cik"]), (200, "available", "AAPL", "0000320193"))
        self.assertEqual(value["provider"]["name"], "Financial Modeling Prep")
        self.assertEqual(value["estimates_retrieved_at"], NOW)
        self.assertEqual(value["annual_estimates"][0], {"period_end": "2027-09-30",
                         "eps": {"low": "-1.2", "average": "-1.0", "high": "-0.8", "contributors": 7},
                         "revenue": {"low": "95", "average": "100", "high": "120", "contributors": 9}})
        self.assertEqual(value["rating_actions"], [{"date": "2026-11-20", "firm": "Fixture Research", "new_grade": "Overweight",
                                                    "action": "upgrade", "previous_grade": "Neutral"}])
        self.assertNotIn(KEY, json.dumps(value))

    def test_partial_reader_rejects_wrong_security_and_future_actions(self):
        self.responses["/stable/analyst-estimates"] = [{**ESTIMATE, "symbol": "GOOG"}]
        self.responses["/stable/grades"] = [GRADE, GRADE, {**GRADE, "date": "2027-01-01"}]
        value = request(self.owner, ROUTE)[1]
        self.assertEqual((value["status"], value["annual_estimates"], value["estimates_retrieved_at"]), ("available", [], None))
        self.assertEqual(len(value["rating_actions"]), 1)
        self.responses["/stable/analyst-estimates"] = [ESTIMATE, {**ESTIMATE, "numAnalystsRevenue": 8}]
        self.assertEqual(request(self.owner, ROUTE)[1]["annual_estimates"], [])

    def test_unconfigured_or_unsupported_does_not_fetch_or_fabricate(self):
        owner = OwnerResearchService(Mock(), owner_inspection=True)
        unconfigured = request(owner, ROUTE)[1]
        self.assertEqual((unconfigured["status"], unconfigured["annual_estimates"], unconfigured["rating_actions"]),
                         ("not_configured", [], []))
        self.assertEqual(self.client.read("ANT", "0000000001")["status"], "unsupported")
        self.fetch.assert_not_called()

    def test_wider_listing_estimates_require_the_exact_sec_identity(self):
        self.symbol = "PLTR"
        self.responses = {"/stable/analyst-estimates": [{**ESTIMATE, "symbol": self.symbol}],
                          "/stable/grades": [{**GRADE, "symbol": self.symbol}]}
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        catalog = {"fields": ["cik", "name", "ticker", "exchange"],
                   "data": [[1321655, "Palantir Technologies Inc.", "PLTR", "Nasdaq"]]}
        client = SECClient("Authored checks data@invalid.invalid", cache_dir=Path(temp.name),
                           fetcher=lambda *args, **kwargs: json.dumps(catalog).encode())
        listings = OwnerSECListings(client, now=lambda: NOW)
        owner = OwnerResearchService(Mock(), owner_inspection=True, listings=listings, analyst=self.client)
        route = LISTING_ANALYST_ROUTE + "?symbol=PLTR&cik=0001321655&exchange=Nasdaq"
        self.assertEqual(request(owner, route, headers=[])[0], 401)
        self.assertEqual(request(owner, route.replace("Nasdaq", "NYSE"))[0], 404)
        self.fetch.assert_not_called()
        status, receipt, _ = request(owner, route)
        self.assertEqual((status, receipt["schema_version"], receipt["listing"]["cik"]), (200, "sec-listing-analyst-v1", "0001321655"))
        self.assertEqual((receipt["analyst"]["status"], receipt["analyst"]["symbol"]), ("available", "PLTR"))
        self.assertEqual(len(receipt["analyst"]["annual_estimates"]), 1)
        self.assertEqual(self.fetch.call_count, 2)
        offline = OwnerResearchService(Mock(), owner_inspection=True, listings=listings)
        self.assertEqual(request(offline, route)[1]["analyst"]["status"], "not_configured")
