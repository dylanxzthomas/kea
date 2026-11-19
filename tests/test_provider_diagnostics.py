"""Sanitized provider diagnostics; all credentials, HTTP and sources are fixtures."""
from dataclasses import asdict, replace
from decimal import Decimal
import io
import json
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib import error

from backend import generate_research as g
from backend import model_provider as m
from backend import research as r
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.storage import PilotStore
from tests import test_generate_research as generation
from tests import test_model_provider as model
from tests import test_research as core


SENTINEL = "UNTRUSTED_PROVIDER_SECRET_SOURCE_HEADER_BODY"


class ErrorBody(io.BytesIO):
    def __init__(self):
        super().__init__(SENTINEL.encode())
        self.read_calls = 0
    def read(self, *args):
        self.read_calls += 1
        raise AssertionError("HTTP error body must not be read")


def http_error(status):
    body = ErrorBody()
    return error.HTTPError(m.ENDPOINT + "?" + SENTINEL, status, SENTINEL,
                           {"Authorization": model.KEY, "Untrusted-Header": SENTINEL}, body), body


class ProviderDiagnosticTests(unittest.TestCase):
    def test_real_post_http_errors_preserve_only_whitelisted_status_category(self):
        cases = ((400, "request_rejected"), (401, "authentication_rejected"), (403, "access_rejected"),
                 (404, "not_found"), (429, "rate_or_quota_rejected"), (503, "service_error"),
                 (504, "timeout"), (418, "http_error"))
        for status, category in cases:
            rejected, body = http_error(status)
            with self.subTest(status=status), patch.object(m.request, "build_opener") as opener:
                opener.return_value.open.side_effect = rejected
                with self.assertRaises(m.ModelProviderError) as caught:
                    m._post(b"{}", model.KEY, 1, m.MAX_RESPONSE_BYTES)
                failure = caught.exception.failure
                self.assertEqual(failure.category, category)
                self.assertEqual(failure.http_status, None if status == 418 else status)
                self.assertEqual(opener.return_value.open.call_count, 1)
                self.assertEqual(body.read_calls, 0)
                self.assertTrue(body.closed)
                for text in (str(caught.exception), repr(caught.exception), repr(failure), failure.message):
                    self.assertNotIn(SENTINEL, text)
                    self.assertNotIn(model.KEY, text)
                if status != 418:
                    self.assertIn(f"HTTP {status}", failure.message)

    def test_actual_adapter_thread_and_core_keep_unknown_cost_for_auth_rejection(self):
        packet = model.packet()
        rates = m.RateCard(model.MODEL, Decimal("0.75"), Decimal("0.075"), Decimal("4.50"), 100000)
        provider = m.OpenAIResearchProvider(model.KEY, model.MODEL, rates)
        budget = model.Budget()
        rejected, body = http_error(401)
        with patch.object(m.request, "build_opener") as opener:
            opener.return_value.open.side_effect = rejected
            result = r.run_research(packet, provider=provider, limits=r.ExecutionLimits(Decimal("0.05")),
                budget=budget, call_id="synthetic-http-auth-failure", now=lambda: core.START)
        self.assertEqual(result.state, "failed")
        self.assertIsNone(result.version)
        self.assertEqual(result.provider_failure, r.ProviderFailure("authentication_rejected", 401))
        self.assertEqual([call[0] for call in budget.calls], ["reserve", "unknown"])
        self.assertEqual(budget.calls[0][1], Decimal("0.05"))
        self.assertEqual(opener.return_value.open.call_count, 1)
        self.assertEqual(body.read_calls, 0)
        self.assertIn("HTTP 401", " ".join(result.reasons))
        self.assertIn("Cost remains reserved", " ".join(result.reasons))
        self.assertNotIn(SENTINEL, repr(result))
        self.assertNotIn(model.KEY, repr(result))

    def test_untrusted_provider_errors_and_forged_diagnostics_never_cross_queue_as_text(self):
        for forged in (False, True):
            def fail(packet, limits):
                exc = RuntimeError(SENTINEL + model.KEY)
                if forged:
                    descriptor = r.ProviderFailure("provider_error")
                    object.__setattr__(descriptor, "category", SENTINEL)
                    exc.failure = descriptor
                raise exc
            budget = core.Budget()
            result = r.run_research(core.packet(), provider=r.CallbackProvider(r.ProviderIdentity("fixture", "fixture", True), fail),
                limits=r.ExecutionLimits(Decimal("0.05")), budget=budget, call_id="synthetic-untrusted-diagnostic", now=lambda: core.START)
            self.assertEqual(result.provider_failure, r.ProviderFailure("provider_error"))
            self.assertEqual(budget.calls[-1][0], "unknown")
            serialized = json.dumps(asdict(result), default=str)
            self.assertNotIn(SENTINEL, serialized)
            self.assertNotIn(model.KEY, serialized)

    def test_timeout_and_response_bounds_still_keep_unknown_reservations(self):
        with patch.object(m.request, "build_opener") as opener:
            opener.return_value.open.side_effect = error.URLError(TimeoutError(SENTINEL))
            with self.assertRaises(m.ModelProviderError) as caught:
                m._post(b"{}", model.KEY, 1, m.MAX_RESPONSE_BYTES)
            self.assertEqual(caught.exception.failure, r.ProviderFailure("timeout"))
            self.assertNotIn(SENTINEL, str(caught.exception))
        release = threading.Event()
        def slow(packet, limits):
            release.wait(timeout=1)
            return {}
        budget = core.Budget()
        try:
            result = r.run_research(core.packet(), provider=r.CallbackProvider(r.ProviderIdentity("fixture", "fixture", True), slow),
                limits=r.ExecutionLimits(Decimal("0.05"), deadline_seconds=0.01), budget=budget,
                call_id="synthetic-timeout-diagnostic", now=lambda: core.START)
            self.assertEqual(result.state, "failed")
            self.assertEqual(result.provider_failure, r.ProviderFailure("timeout"))
            self.assertEqual(budget.calls[-1][0], "unknown")
        finally:
            release.set()
        budget = core.Budget()
        result = r.run_research(core.packet(), provider=r.CallbackProvider(r.ProviderIdentity("fixture", "fixture", True), lambda p, l: {"oversized": "x"*11000}),
            limits=r.ExecutionLimits(Decimal("0.05")), budget=budget, call_id="synthetic-bound-diagnostic", now=lambda: core.START)
        self.assertEqual(result.provider_failure, r.ProviderFailure("response_limit"))
        self.assertEqual(budget.calls[-1][0], "unknown")

    def test_descriptor_rejects_unapproved_status_or_category(self):
        for category, status in ((SENTINEL, 401), ("authentication_rejected", 500), ("provider_error", 418),
                                 ("provider_error", True), ("provider_error", "401")):
            with self.subTest(category=category, status=status), self.assertRaises(r.ResearchValidationError):
                r.ProviderFailure(category, status)

    def test_adapter_replaces_an_injected_exception_message_with_safe_diagnostic(self):
        packet = model.packet()
        def transport(*args):
            raise m.ModelProviderError(SENTINEL + model.KEY, failure=r.ProviderFailure("authentication_rejected", 401))
        provider = m.OpenAIResearchProvider(model.KEY, model.MODEL,
            m.RateCard(model.MODEL, Decimal("0.75"), Decimal("0.075"), Decimal("4.50"), 100000), transport)
        with self.assertRaises(m.ModelProviderError) as caught:
            provider.synthesize(packet, r.ExecutionLimits(Decimal("0.05")))
        self.assertEqual(caught.exception.failure.http_status, 401)
        self.assertNotIn(SENTINEL, str(caught.exception))
        self.assertNotIn(model.KEY, str(caught.exception))

    def test_generator_and_cli_show_actionable_reason_without_source_or_key_and_no_refund(self):
        value = generation.config_value()
        value["execution"]["maximum_cost_usd"] = "0.05"
        value["budget"]["cap_usd"] = "0.05"
        value["rates"].update(input_per_million="0.75", cached_input_per_million="0.075", output_per_million="4.50")
        config = g.parse_config(value)
        provider = m.OpenAIResearchProvider(model.KEY, config.model, config.rates)
        documents = DocumentClient("Offline fixture fixture@unit.invalid", throttle=generation.Throttle(),
            fetcher=lambda req, **kw: FetchResponse(200, ("<p>"+generation.QUOTE+"</p>").encode(), req.full_url),
            now=lambda: "2026-11-18T19:00:00Z")
        rejected, body = http_error(401)
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            research_path, cost_path = directory/"research.sqlite3", directory/"cost.sqlite3"
            with PilotStore(research_path) as store, PilotBudgetLedger(cost_path, period_start=config.period_start,
                    period_end=config.period_end, cap_usd=config.cap_usd, now=lambda: generation.NOW) as budget:
                with patch.object(m.request, "build_opener") as opener:
                    opener.return_value.open.side_effect = rejected
                    outcome = g.generate(config, metadata_service=generation.Metadata(), document_client=documents,
                        provider=provider, budget=budget, store=store, now=lambda: generation.NOW)
                self.assertEqual(outcome.state, "failed")
                self.assertIsNone(outcome.version_id)
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.05"))
                self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM research").fetchone()[0], 0)
                self.assertEqual(opener.return_value.open.call_count, 1)
            config_path = directory/"configuration.json"
            config_path.write_text(json.dumps(value))
            out, err = io.StringIO(), io.StringIO()
            # Exercise the actual existing CLI formatter with the already
            # produced failure; no second source/provider attempt is launched.
            with patch.object(g, "generate", return_value=outcome):
                result = g.main(["--config", str(config_path), "--research-db", str(research_path),
                    "--cost-db", str(cost_path), "--execute"], out=out, err=err,
                    environment={"OPENAI_API_KEY": model.KEY, "SEC_USER_AGENT": "Offline fixture fixture@unit.invalid"})
            self.assertEqual(result, 1)
            shown = out.getvalue()+err.getvalue()
            self.assertIn("HTTP 401", shown)
            self.assertIn("Cost remains reserved", shown)
            for secret in (SENTINEL, model.KEY, generation.QUOTE):
                self.assertNotIn(secret, shown)
            with PilotBudgetLedger(cost_path, period_start=config.period_start, period_end=config.period_end,
                    cap_usd=config.cap_usd, now=lambda: generation.NOW) as budget:
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.05"))
            self.assertEqual(body.read_calls, 0)


if __name__ == "__main__":
    unittest.main()
