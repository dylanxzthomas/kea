"""Authenticated manual filing checks with authored callbacks, no network."""
import threading
import unittest
from unittest.mock import patch

from backend import owner_api as api, owner_filings as filings
from tests.test_owner_api import request


BASIS = "Authored fixture metadata only; no actual acquisition or content grant."
TARGET = "/owner/v1/filings?symbols=NVDA,ANT,AAPL,TSM,GOOG"


class NoResearchReader:
    def __getattr__(self, key):
        raise AssertionError("Filing checks must not read or write research.")


class OwnerFilingTests(unittest.TestCase):
    def service(self, checker=None):
        return api.OwnerResearchService(NoResearchReader(), owner_inspection=True, filing_checker=checker)

    def test_old_default_has_no_source_capability(self):
        with patch.object(filings, "check_disclosures", side_effect=AssertionError("No implicit source call")):
            status, body, _ = request(self.service(), TARGET)
        self.assertEqual(status, 503)
        self.assertIn("not configured", body["error"])

    def test_exact_query_and_auth_before_expensive_source_work(self):
        checker = filings.OwnerFilingChecker(object(), source_basis=BASIS)
        with patch.object(filings, "check_disclosures", side_effect=AssertionError("Invalid request reached source")):
            for target in ("/owner/v1/filings", "/owner/v1/filings?symbols=", "/owner/v1/filings?symbol=NVDA",
                    "/owner/v1/filings?symbols=NVDA,NVDA", "/owner/v1/filings?symbols=nvda",
                    "/owner/v1/filings?symbols=NVDA,ANT,AAPL,TSM,GOOG,MSFT",
                    "/owner/v1/filings?symbols=NVDA&symbols=AAPL",
                    "/owner/v1/filings?symbols=NVDA&baseline=%7B%7D",
                    "/owner/v1/filings?symbols=NVDA&contact=synthetic",
                    "/owner/v1/filings?symbols=https://untrusted.invalid"):
                with self.subTest(target=target):
                    self.assertEqual(request(self.service(checker), target)[0], 400)
            self.assertEqual(request(self.service(checker), TARGET, headers=[])[0], 401)
            self.assertEqual(request(self.service(checker), TARGET, method="POST")[0], 405)

    def test_manual_check_uses_only_named_symbols_no_network_baseline(self):
        client = object()
        checker = filings.OwnerFilingChecker(client, source_basis=BASIS)
        response = {"schema": "authored-test-receipt", "note": "Not actual SEC data"}
        with patch.object(filings, "check_disclosures", return_value=response) as run:
            self.assertFalse(run.called)
            status, body, _ = request(self.service(checker), TARGET)
        self.assertEqual((status, body), (200, response))
        config = run.call_args.args[0]
        self.assertEqual(config.symbols, ("NVDA", "ANT", "AAPL", "TSM", "GOOG"))
        self.assertEqual(config.baseline, ())
        self.assertEqual(config.source_basis, BASIS)
        self.assertIs(run.call_args.kwargs["sec_client"], client)

    def test_busy_request_refused_immediately_and_failure_releases_capacity(self):
        checker = filings.OwnerFilingChecker(object(), source_basis=BASIS)
        entered, release = threading.Event(), threading.Event()
        results = []
        def blocked(*args, **kwargs):
            entered.set()
            self.assertTrue(release.wait(3))
            return {"schema": "authored-test-receipt"}
        with patch.object(filings, "check_disclosures", side_effect=blocked) as run:
            worker = threading.Thread(target=lambda: results.append(checker.check(["NVDA"])))
            worker.start()
            try:
                self.assertTrue(entered.wait(3))
                status, body, headers = request(self.service(checker), TARGET)
                self.assertEqual(status, 503)
                self.assertIn("already running", body["error"])
                self.assertIn(b"Retry-After: 1", headers)
                self.assertEqual(run.call_count, 1)
            finally:
                release.set(); worker.join(3)
            self.assertFalse(worker.is_alive())
        self.assertEqual(len(results), 1)
        with patch.object(filings, "check_disclosures", side_effect=RuntimeError("synthetic private detail")):
            status, body, _ = request(self.service(checker), TARGET)
            self.assertEqual(status, 503)
            self.assertNotIn("synthetic private detail", str(body))
        with patch.object(filings, "check_disclosures", return_value={"fixture": True}):
            self.assertEqual(request(self.service(checker), TARGET)[0], 200)


if __name__ == "__main__":
    unittest.main()
