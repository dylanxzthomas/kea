"""Offline operator composition; every disclosure/provider/contact is a fixture."""
from dataclasses import asdict, replace
from decimal import Decimal
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend import generate_research as g
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.research import ProviderIdentity
from backend.research_api import COMPANY_BY_SYMBOL, normalize_submissions
from backend.storage import PilotStore


NOW = "2026-11-18T20:00:00Z"
FILING = "sec:0001045810:0001045810-26-999991"
QUOTE = "Fictional revenue was $12 million."
BASELINE_FILING = "sec:0001045810:0001045810-26-999990"
BASELINE_QUOTE = "Fictional earlier revenue was $10 million."


def config_value():
    return {"schema": "operator-generation-v1", "company_symbol": "NVDA", "filing_id": FILING,
            "call_id": "offline-fixture-call", "source_permissions": {"basis": "Synthetic test permissions, no real commercial source rights asserted.",
                "model_use": True, "excerpt_display": True, "derivative_display": True, "expires_at": None},
            "storage_basis": "Synthetic offline fixture storage only.", "model": "fixture-generation-model",
            "rates": {"input_per_million": "2", "cached_input_per_million": "1", "output_per_million": "8",
                "maximum_input_tokens": 100000, "cache_write_30m_per_million": None, "cache_write_12h_per_million": None},
            "execution": {"maximum_cost_usd": "1", "deadline_seconds": 2, "maximum_input_characters": 12000,
                "maximum_output_characters": 8000, "maximum_output_tokens": 2000, "maximum_calls": 1},
            "budget": {"period_start": "2026-11-18T00:00:00Z", "period_end": "2026-11-19T00:00:00Z", "cap_usd": "2"},
            "maximum_excerpt_characters": 6000}


def brief():
    payload = {"filings": {"recent": {"accessionNumber": ["0001045810-26-999991"], "form": ["10-Q"],
               "filingDate": ["2026-11-17"], "primaryDocument": ["synthetic-quarter.htm"],
               "acceptanceDateTime": ["2026-11-17T18:00:00Z"]}}}
    return normalize_submissions(COMPANY_BY_SYMBOL["NVDA"], payload, "2026-11-18T18:00:00Z")[0][0]


class Metadata:
    def __init__(self, item=None):
        self.item = brief() if item is None else item
        self.calls = []
    def feed(self, symbols, mode):
        self.calls.append((symbols, mode))
        return {"mode": "live", "items": [self.item], "warnings": []}


class Throttle:
    def __init__(self):
        self.count = 0
    def wait(self):
        self.count += 1


class Provider:
    identity = ProviderIdentity("offline-fixture", "fixture-generation-model", True)
    def __init__(self, fail=False):
        self.calls, self.packet, self.fail = 0, None, fail
    def synthesize(self, packet, limits):
        self.calls += 1
        self.packet = packet
        if self.fail:
            raise RuntimeError("SENTINEL SECRET OR SOURCE BODY")
        evidence = packet.evidence[0]
        return {"draft": {"schema": "extractive-draft-v1", "packet_hash": packet.fingerprint,
                 "title": "Fictional fixture disclosure", "summary": QUOTE,
                 "facts": [{"text": QUOTE, "citations": [{"evidence_id": evidence.id, "source_version": evidence.source_version, "quote": QUOTE}]}],
                 "interpretations": [], "questions": ["What remains unknown?"]},
                "usage": {"provider": self.identity.provider, "model": self.identity.model,
                          "input_tokens": 100, "output_tokens": 100, "cost_usd": "0.005"}}


class GenerationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name)
        self.config = g.parse_config(config_value())
        self.research_db, self.cost_db = self.directory / "research.sqlite3", self.directory / "cost.sqlite3"
        self.store = PilotStore(self.research_db)
        self.budget = PilotBudgetLedger(self.cost_db, period_start=self.config.period_start, period_end=self.config.period_end,
                                       cap_usd=self.config.cap_usd, now=lambda: NOW)
        self.metadata, self.provider, self.throttle = Metadata(), Provider(), Throttle()
        self.doc_calls = []
        def fetch(req, **bounds):
            self.doc_calls.append((req.full_url, bounds))
            return FetchResponse(200, ("<html><p>"+QUOTE+"</p></html>").encode(), req.full_url)
        self.documents = DocumentClient("Offline fixture fixture@unit.invalid", throttle=self.throttle, fetcher=fetch,
                                        now=lambda: "2026-11-18T19:00:00Z")

    def tearDown(self):
        self.store.close()
        self.budget.close()
        self.temp.cleanup()

    def generate(self, **changes):
        args = {"metadata_service": self.metadata, "document_client": self.documents, "provider": self.provider,
                "budget": self.budget, "store": self.store, "now": lambda: NOW}
        config = changes.pop("config", self.config)
        return g.generate(config, **(args | changes))

    def baseline_setup(self, *, earlier_changes=None, source_text=None):
        """Two synthetic filings, not real NVIDIA documents or financials."""
        earlier = brief() | {"id": BASELINE_FILING, "title": "Fictional earlier filing",
                    "published_at": "2026-08-17T18:00:00Z",
                    "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999990/synthetic-earlier.htm"}
        earlier.update(earlier_changes or {})
        items = [brief(), earlier]
        class PairMetadata:
            def feed(self, symbols, mode):
                return {"mode": "live", "items": items, "warnings": []}
        self.metadata = PairMetadata()
        def fetch(req, **bounds):
            self.doc_calls.append((req.full_url, bounds))
            text = source_text if source_text is not None else (BASELINE_QUOTE if "999990/" in req.full_url else QUOTE)
            return FetchResponse(200, ("<p>" + text + "</p>").encode(), req.full_url)
        self.documents = DocumentClient("Offline fixture fixture@unit.invalid", throttle=self.throttle,
                                       fetcher=fetch, now=lambda: "2026-11-18T19:00:00Z")
        return replace(self.config, maximum_excerpt_characters=2000,
                       baseline_source=g.BaselineSource(BASELINE_FILING, 0, 2000)), items

    def test_two_explicit_sources_retain_roles_receipts_and_one_unpublished_call(self):
        config, items = self.baseline_setup()
        outcome = self.generate(config=config)
        self.assertEqual(outcome.state, "review_required", outcome)
        packet = self.store.get_version(outcome.version_id).packet
        self.assertEqual([e.excerpt for e in packet.evidence], [QUOTE, BASELINE_QUOTE])
        self.assertEqual([e.url for e in packet.evidence], [item["filing_url"] for item in items])
        self.assertEqual([e.published_at for e in packet.evidence], [item["published_at"] for item in items])
        self.assertEqual(len({e.id for e in packet.evidence}), 2)
        self.assertEqual(packet.event_id, FILING)
        self.assertEqual(packet.facts, ())
        self.assertEqual(packet.calculations, ())
        self.assertTrue(any(item.startswith("Current source: Selected normalized") for item in packet.unknowns))
        self.assertTrue(any(item.startswith("Baseline source: Selected normalized") for item in packet.unknowns))
        self.assertTrue(any("not independent corroboration" in item for item in packet.unknowns))
        self.assertTrue(any("not a verified comparable financial period" in item for item in packet.unknowns))
        self.assertEqual(self.provider.calls, 1)
        self.assertEqual(len(self.doc_calls), 2)
        self.assertEqual(self.throttle.count, 2)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("0.005"))
        self.assertIsNone(self.store.get_published(outcome.version_id, at=NOW))
        self.assertIn("two-source", outcome.reasons[0])

    def test_baseline_missing_or_duplicate_never_falls_back_or_fetches(self):
        config, items = self.baseline_setup()
        items.pop()
        self.assertEqual(self.generate(config=config).state, "blocked")
        config, items = self.baseline_setup()
        items.append(items[-1])
        self.assertEqual(self.generate(config=config).state, "blocked")
        self.assertEqual(self.doc_calls, [])
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_baseline_mismatch_or_nonprior_date_refused_before_any_document_fetch(self):
        for changes in ({"symbol": "MSFT"}, {"is_demo": True}, {"coverage": "illustrative"},
                        {"kind": "earnings"}, {"published_at": "2026-11-17T18:00:00Z"},
                        {"published_at": "2026-11-18T18:00:00Z"}):
            with self.subTest(changes=changes):
                config, _ = self.baseline_setup(earlier_changes=changes)
                self.assertEqual(self.generate(config=config).state, "failed")
        self.assertEqual(self.doc_calls, [])
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_baseline_archive_issuer_or_accession_conflict_never_reaches_model(self):
        for url in ("https://www.sec.gov/Archives/edgar/data/789019/000104581026999990/earlier.htm",
                    "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999989/earlier.htm"):
            with self.subTest(url=url):
                config, _ = self.baseline_setup(earlier_changes={"filing_url": url})
                self.assertEqual(self.generate(config=config).state, "failed")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_baseline_identical_selected_text_refused_without_model_spend(self):
        config, _ = self.baseline_setup(source_text=QUOTE)
        self.assertEqual(self.generate(config=config).state, "failed")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)
        self.assertEqual(self.store.connection.execute("SELECT COUNT(*) FROM research").fetchone()[0], 0)

    def test_baseline_invalid_window_has_no_single_source_fallback(self):
        config, _ = self.baseline_setup()
        config = replace(config, baseline_source=replace(config.baseline_source, start_character=10000))
        self.assertEqual(self.generate(config=config).state, "failed")
        self.assertEqual(len(self.doc_calls), 2)
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_two_source_total_input_bound_blocks_before_budget_reservation(self):
        config, _ = self.baseline_setup()
        config = replace(config, execution=replace(config.execution, maximum_input_characters=1000))
        result = self.generate(config=config)
        self.assertEqual(result.state, "blocked")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)
        self.assertIsNone(result.reservation_id)

    def test_two_source_duplicate_call_and_unknown_cost_use_one_attempt_allowance(self):
        config, _ = self.baseline_setup()
        result = self.generate(config=config, provider=Provider(fail=True))
        self.assertEqual(result.state, "failed")
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("1"))
        result = self.generate(config=config)
        self.assertEqual(result.state, "blocked")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("1"))

    def test_optional_baseline_strict_config_and_same_issuer_distinct_identity(self):
        baseline = {"filing_id": BASELINE_FILING, "start_character": 12000, "maximum_excerpt_characters": 2000}
        config = g.parse_config(config_value() | {"baseline_source": baseline})
        self.assertEqual(config.baseline_source, g.BaselineSource(BASELINE_FILING, 12000, 2000))
        self.assertIsNone(g.parse_config(config_value()).baseline_source)
        for value in (None, {}, baseline | {"extra": 1}, baseline | {"filing_id": FILING},
                      baseline | {"filing_id": "sec:0000789019:0000789019-26-999990"},
                      baseline | {"start_character": True}, baseline | {"start_character": -1},
                      baseline | {"start_character": 3000000}, baseline | {"maximum_excerpt_characters": "2000"},
                      baseline | {"maximum_excerpt_characters": 199}, baseline | {"maximum_excerpt_characters": 6001}):
            with self.subTest(value=value), self.assertRaises((g.GenerationError, TypeError, ValueError)):
                g.parse_config(config_value() | {"baseline_source": value})

    def test_full_injected_path_saves_only_unpublished_review_required_version(self):
        outcome = self.generate()
        self.assertEqual(outcome.state, "review_required")
        version = self.store.get_version(outcome.version_id)
        self.assertEqual(version.packet.company_id, "0001045810")
        self.assertEqual(version.packet.event_id, FILING)
        self.assertEqual(version.packet.scope, "event_brief")
        self.assertTrue(version.is_demo)  # injected provider cannot claim live
        self.assertIsNone(self.store.get_published(version.id, at=NOW))
        self.assertEqual(self.store.connection.execute("SELECT COUNT(*) FROM reviews").fetchone()[0], 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("0.005"))
        self.assertEqual(self.provider.calls, 1)
        self.assertEqual(self.throttle.count, 1)
        self.assertEqual(self.metadata.calls, [(["NVDA"], "live")])
        self.assertIn("exhibits", " ".join(version.packet.unknowns))
        self.assertIn("No prior-period source", version.packet.unknowns[-1])

    def test_duplicate_call_never_retries_paid_provider(self):
        first, second = self.generate(), self.generate()
        self.assertEqual(first.state, "review_required")
        self.assertEqual(second.state, "blocked")
        self.assertEqual(self.provider.calls, 1)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("0.005"))

    def test_exact_id_missing_or_duplicate_never_guesses_latest(self):
        outcome = self.generate(config=replace(self.config, filing_id=FILING[:-1]+"2"))
        self.assertEqual(outcome.state, "blocked")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.doc_calls, [])
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_wrong_company_demo_or_untrusted_coverage_cannot_fetch_or_generate(self):
        for change in ({"symbol": "MSFT"}, {"is_demo": True}, {"coverage": "illustrative"}, {"kind": "earnings"}):
            outcome = self.generate(metadata_service=Metadata(brief() | change))
            self.assertEqual(outcome.state, "failed")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.doc_calls, [])

    def test_permissions_missing_provider_and_identity_block_before_source_calls(self):
        denied = replace(self.config, source_permissions=replace(self.config.source_permissions, model_use=False))
        self.assertEqual(self.generate(config=denied).state, "blocked")
        self.assertEqual(self.generate(provider=None).state, "blocked")
        other = Provider()
        other.identity = ProviderIdentity("offline-fixture", "other-model", True)
        self.assertEqual(self.generate(provider=other).state, "blocked")
        self.assertEqual(self.metadata.calls, [])

    def test_document_failure_never_fabricates_draft_or_spends_model_budget(self):
        def fail(*args, **kwargs):
            raise RuntimeError("SOURCE BODY SENTINEL")
        bad = DocumentClient("Offline fixture fixture@unit.invalid", fetcher=fail, throttle=self.throttle)
        outcome = self.generate(document_client=bad)
        self.assertEqual(outcome.state, "failed")
        self.assertNotIn("SOURCE BODY SENTINEL", repr(outcome))
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_truncated_primary_excerpt_preserves_selection_and_original_scope(self):
        def fetch(req, **bounds):
            return FetchResponse(200, ("<html><p>"+QUOTE+" More context."*100+"</p></html>").encode(), req.full_url)
        documents = DocumentClient("Offline fixture fixture@unit.invalid", fetcher=fetch, throttle=self.throttle,
                                   now=lambda: "2026-11-18T19:00:00Z")
        outcome = self.generate(config=replace(self.config, maximum_excerpt_characters=200), document_client=documents)
        self.assertEqual(outcome.state, "review_required")
        packet = self.store.get_version(outcome.version_id).packet
        self.assertEqual(len(packet.evidence[0].excerpt), 200)
        self.assertTrue(any("range [0,200)" in item for item in packet.unknowns))
        self.assertTrue(any("Primary filing excerpt only" in item for item in packet.unknowns))

    def test_selected_later_primary_window_reaches_model_and_persisted_evidence(self):
        prefix = "Cover-page context. " * 800
        source = "<p>" + prefix + "</p><p>" + QUOTE + " More detail.</p>"
        start = len(prefix.rstrip()) + 1
        def fetch(req, **bounds):
            return FetchResponse(200, source.encode(), req.full_url)
        documents = DocumentClient("Offline fixture fixture@unit.invalid", fetcher=fetch, throttle=self.throttle,
                                   now=lambda: "2026-11-18T19:00:00Z")
        outcome = self.generate(config=replace(self.config, start_character=start), document_client=documents)
        self.assertEqual(outcome.state, "review_required")
        self.assertGreater(start, 12000)
        packet = self.store.get_version(outcome.version_id).packet
        self.assertEqual(packet.evidence[0].excerpt, QUOTE + " More detail.")
        self.assertEqual(self.provider.packet.evidence, packet.evidence)
        self.assertTrue(any(f"range [{start},{start + len(QUOTE + ' More detail.')})" in item for item in packet.unknowns))
        self.assertTrue(any("SHA-256" in item for item in packet.unknowns))
        self.assertTrue(any("Full acquired-byte SHA-256: " + sha256(source.encode()).hexdigest() in item for item in packet.unknowns))
        self.assertEqual(self.provider.calls, 1)
        self.assertIsNone(self.store.get_published(outcome.version_id, at=NOW))

    def test_same_text_at_different_offsets_has_different_source_version(self):
        def fetch(req, **bounds):
            return FetchResponse(200, ("<p>"+QUOTE+"</p><p>"+QUOTE+"</p>").encode(), req.full_url)
        documents = DocumentClient("Offline fixture fixture@unit.invalid", fetcher=fetch, throttle=self.throttle,
                                   now=lambda: "2026-11-18T19:00:00Z")
        from backend.evidence_adapter import VerifiedSourceMetadata, adapt_document
        item = brief()
        metadata = VerifiedSourceMetadata(FILING, item["title"], "NVDA", item["filing_url"], item["published_at"], False)
        first = documents.fetch_brief(item, start_character=0, max_characters=len(QUOTE))
        second = documents.fetch_brief(item, start_character=len(QUOTE)+1, max_characters=len(QUOTE))
        self.assertEqual(first.text, second.text)
        self.assertEqual(first.raw_sha256, second.raw_sha256)
        self.assertNotEqual(adapt_document(first, metadata=metadata, permissions=self.config.source_permissions).evidence.source_version,
                            adapt_document(second, metadata=metadata, permissions=self.config.source_permissions).evidence.source_version)

    def test_outside_selection_never_calls_model_reserves_budget_or_saves(self):
        result = self.generate(config=replace(self.config, start_character=5000))
        self.assertEqual(result.state, "failed")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)
        self.assertEqual(self.store.connection.execute("SELECT COUNT(*) FROM research").fetchone()[0], 0)

    def test_optional_start_legacy_default_and_strict_config_bounds(self):
        self.assertEqual(g.parse_config(config_value()).start_character, 0)
        self.assertEqual(g.parse_config(config_value() | {"start_character": 12500}).start_character, 12500)
        for start in (None, True, False, 1.0, "1", -1, 3_000_000, 10**100):
            with self.subTest(start=start), self.assertRaises(g.GenerationError):
                g.parse_config(config_value() | {"start_character": start})

    def test_injected_client_cannot_exceed_configured_window_size(self):
        from backend.documents import extract_document
        item = brief()
        class OversizedClient:
            def fetch_brief(self, descriptor, **selection):
                return extract_document(("<p>"+QUOTE+" More context."*100+"</p>").encode(),
                    source_url=item["filing_url"], published_at=item["published_at"], retrieved_at="2026-11-18T19:00:00Z")
        result = self.generate(config=replace(self.config, maximum_excerpt_characters=200), document_client=OversizedClient())
        self.assertEqual(result.state, "failed")
        self.assertEqual(self.provider.calls, 0)
        self.assertEqual(self.budget.snapshot()["committed_usd"], 0)

    def test_unknown_provider_cost_remains_reserved_and_no_version_is_saved(self):
        outcome = self.generate(provider=Provider(fail=True))
        self.assertEqual(outcome.state, "failed")
        self.assertIsNone(outcome.version_id)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal(1))
        self.assertEqual(self.store.connection.execute("SELECT COUNT(*) FROM research").fetchone()[0], 0)
        self.assertNotIn("SENTINEL", repr(outcome))

    def test_storage_failure_does_not_refund_settled_call_or_publish(self):
        class FailedStore:
            def save_version(self, *args, **kwargs):
                raise RuntimeError("PRIVATE DATABASE PATH")
        outcome = self.generate(store=FailedStore())
        self.assertEqual(outcome.state, "failed")
        self.assertIsNone(outcome.version_id)
        self.assertEqual(self.budget.snapshot()["committed_usd"], Decimal("0.005"))
        self.assertNotIn("PRIVATE DATABASE PATH", repr(outcome))

    def test_config_shape_money_bounds_duplicates_and_secret_fields_rejected(self):
        for change in ({"OPENAI_API_KEY": "DO NOT ACCEPT IN CONFIG"}, {"company_symbol": "UNKNOWN"},
                       {"maximum_excerpt_characters": 12000}, {"call_id": ""}):
            with self.assertRaises((g.GenerationError, ValueError, TypeError)):
                g.parse_config(config_value() | change)
        path = self.directory / "config.json"
        path.write_text('{"schema":"operator-generation-v1","schema":"operator-generation-v1"}')
        with self.assertRaises(g.GenerationError):
            g.load_config(path)
        path.write_text("x"*(g.MAX_CONFIG_BYTES+1))
        with self.assertRaises(g.GenerationError):
            g.load_config(path)
        value = config_value()
        value["execution"]["maximum_cost_usd"] = 0.1
        with self.assertRaises(g.GenerationError):
            g.parse_config(value)

    def test_cli_default_dry_run_reads_no_secrets_calls_no_clients_writes_no_cost_db(self):
        path = self.directory / "config.json"
        path.write_text(json.dumps(config_value()))
        unused = self.directory / "unused-cost.sqlite3"
        class NoSecrets:
            def get(self, *args):
                raise AssertionError("Dry-run read environment")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(g, "OpenAIResearchProvider", side_effect=AssertionError("constructed provider")), patch.object(g, "SECClient", side_effect=AssertionError("constructed SEC")):
            result = g.main(["--config", str(path), "--research-db", str(self.research_db), "--cost-db", str(unused)],
                            environment=NoSecrets(), out=out, err=err)
        self.assertEqual(result, 0)
        self.assertIn("Dry-run", out.getvalue())
        self.assertEqual(err.getvalue(), "")
        self.assertFalse(unused.exists())

    def test_cli_rejects_missing_research_db_same_file_and_hard_link(self):
        path = self.directory / "config.json"
        path.write_text(json.dumps(config_value()))
        hardlink = self.directory / "hardlink.sqlite3"
        os.link(self.research_db, hardlink)
        for research, costs in ((self.directory / "absent.sqlite3", self.cost_db),
                                 (self.research_db, self.research_db), (self.research_db, hardlink)):
            result = g.main(["--config", str(path), "--research-db", str(research), "--cost-db", str(costs)], out=io.StringIO(), err=io.StringIO())
            self.assertEqual(result, 1)

    def test_cli_execute_reads_only_named_env_and_shares_sec_throttle_without_calling_network(self):
        path = self.directory / "config.json"
        path.write_text(json.dumps(config_value()))
        class ExplicitEnvironment:
            names = []
            def get(self, name, default):
                self.names.append(name)
                return {"OPENAI_API_KEY": "offline-fake-key", "SEC_USER_AGENT": "Offline fixture fixture@unit.invalid"}[name]
        environment, out, err = ExplicitEnvironment(), io.StringIO(), io.StringIO()
        def fake_generate(config, **dependencies):
            sec = dependencies["metadata_service"].sec_client
            self.assertIs(dependencies["document_client"].throttle, sec.throttle)
            return g.GenerationOutcome("blocked", reasons=("Offline test; no actual request made.",))
        with patch.object(g, "generate", side_effect=fake_generate):
            result = g.main(["--config", str(path), "--research-db", str(self.research_db), "--cost-db", str(self.cost_db), "--execute"],
                            environment=environment, out=out, err=err)
        self.assertEqual(environment.names, ["OPENAI_API_KEY", "SEC_USER_AGENT"])
        self.assertEqual(result, 1)
        self.assertIn("blocked", out.getvalue())
        self.assertNotIn("offline-fake-key", out.getvalue()+err.getvalue())


if __name__ == "__main__":
    unittest.main()
