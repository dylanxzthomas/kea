"""Manual figure normalization uses authored synthetic sources, never network."""
from copy import deepcopy
from dataclasses import replace
from decimal import Decimal, getcontext
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend import financial_context as f
from backend import generate_research as g
from backend.budget import PilotBudgetLedger
from backend.documents import DocumentClient, FetchResponse
from backend.research import ResearchValidationError, SourceEvidence, SourcePermissions
from backend.storage import PilotStore
from tests import test_generate_research as fixtures


CIK = "0001045810"
CURRENT = fixtures.QUOTE
PREVIOUS = fixtures.BASELINE_QUOTE


def fact(identifier, *, previous=False, role="current"):
    year = "2025" if previous else "2026"
    return {"id": identifier, "entity": CIK, "metric": "revenue", "definition": "Consolidated quarterly revenue",
            "value": "10" if previous else "12", "unit": "currency", "currency": "USD", "scale": "1000000",
            "period_start": year+"-07-01", "period_end": year+"-09-30", "period_type": "quarter",
            "fiscal_period": "Q3", "accounting_basis": "GAAP", "scope": "consolidated", "fact_kind": "actual",
            "citations": [{"source_role": role, "quote": PREVIOUS if previous else CURRENT}]}


def value():
    return {"facts": [fact("previous-revenue", previous=True), fact("current-revenue")],
            "comparisons": [{"previous_fact_id": "previous-revenue", "current_fact_id": "current-revenue"}]}


def source(*, text=None, published="2026-11-17T18:00:00Z", url=None):
    return SourceEvidence("fictional-current", "fictional-current-v1",
        url or "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/synthetic.htm",
        "Authored synthetic comparative disclosure", text or CURRENT + " " + PREVIOUS,
        published, "2026-11-18T19:00:00Z", SourcePermissions("Synthetic test permission only", True, True, True), is_demo=True)


class FinancialContextTests(unittest.TestCase):
    def parse(self, data=None):
        return f.parse_financial_context(value() if data is None else data, company_id=CIK)

    def bind(self, data=None, evidence=None):
        return f.bind_financial_context(self.parse(data), company_id=CIK,
                                        evidence_by_role={"current": source()} if evidence is None else evidence)

    def test_same_current_comparative_source_binds_both_figures_and_computes_yoy(self):
        facts, calculations = self.bind()
        self.assertEqual([fact.value for fact in facts], [Decimal("10"), Decimal("12")])
        self.assertEqual([fact.scale for fact in facts], [Decimal("1000000")]*2)
        self.assertEqual([fact.citations[0].evidence_id for fact in facts], ["fictional-current"]*2)
        self.assertEqual([fact.citations[0].source_version for fact in facts], ["fictional-current-v1"]*2)
        self.assertEqual(calculations[0].result, Decimal("20"))
        self.assertEqual(calculations[0].comparison_basis, "year_over_year")
        self.assertEqual(calculations[0].formula, "(current - previous) / previous * 100")

    def test_unicode_decimal_digit_tokens_preserve_original_quote_bytes(self):
        # Python Decimal/core accept Unicode Nd tokens. Native parsing must
        # normalize only the matched numeric token, never the source quote.
        for previous_digits, current_digits in (("１０", "１２"), ("١٠", "١٢")):
            data = value()
            for item, digits in zip(data["facts"], (previous_digits, current_digits)):
                item["citations"][0]["quote"] = f"Fictional revenue was ${digits} million."
            original = " ".join(item["citations"][0]["quote"] for item in data["facts"])
            facts, calculations = self.bind(data, {"current": source(text=original)})
            self.assertEqual([fact.value for fact in facts], [Decimal("10"), Decimal("12")])
            self.assertEqual(calculations[0].result, Decimal("20"))
            for fact, item in zip(facts, data["facts"]):
                self.assertEqual(fact.citations[0].quote.encode(), item["citations"][0]["quote"].encode())

    def test_separate_acquired_baseline_role_retains_its_real_identity(self):
        data = value()
        data["facts"][0]["citations"][0]["source_role"] = "baseline"
        earlier = replace(source(text=PREVIOUS), id="fictional-baseline", source_version="fictional-baseline-v1",
                          published_at="2025-11-17T18:00:00Z")
        facts, _ = self.bind(data, {"current": source(text=CURRENT), "baseline": earlier})
        self.assertEqual(facts[0].citations[0].source_version, "fictional-baseline-v1")
        with self.assertRaises(f.FinancialContextError):
            self.bind(data, {"current": source()})

    def test_closed_shape_refuses_null_empty_extra_result_url_and_unknown_ids(self):
        for data in (None, {}, {"facts": [], "comparisons": []}, value() | {"result": "20.00"},
                     value() | {"url": "https://example.invalid"},
                     value() | {"comparisons": [{"previous_fact_id": "missing", "current_fact_id": "current-revenue"}]}):
            with self.subTest(data=data), self.assertRaises(f.FinancialContextError):
                f.parse_financial_context(data, company_id=CIK)
        data = value()
        data["facts"][0]["citations"][0]["source_version"] = "invented"
        with self.assertRaises(f.FinancialContextError):
            self.parse(data)

    def test_duplicate_or_unreferenced_figures_and_comparisons_refused(self):
        for change in ("duplicate_fact", "unreferenced", "duplicate_request", "same_id"):
            data = value()
            if change == "duplicate_fact":
                data["facts"].append(deepcopy(data["facts"][0]))
            elif change == "unreferenced":
                data["facts"].append(fact("unused"))
            elif change == "duplicate_request":
                data["comparisons"].append(deepcopy(data["comparisons"][0]))
            else:
                data["comparisons"][0]["previous_fact_id"] = "current-revenue"
            with self.subTest(change=change), self.assertRaises(f.FinancialContextError):
                self.parse(data)

    def test_six_figures_three_requests_are_supported_and_collection_bounds_are_strict(self):
        data = {"facts": [], "comparisons": []}
        for index in range(3):
            previous, current = f"previous-{index}", f"current-{index}"
            data["facts"].extend((fact(previous, previous=True), fact(current)))
            data["comparisons"].append({"previous_fact_id": previous, "current_fact_id": current})
        facts, calculations = self.bind(data)
        self.assertEqual(len(facts), 6)
        self.assertEqual(len(calculations), 3)
        self.assertEqual(len({item.id for item in calculations}), 3)
        with self.assertRaises(f.FinancialContextError):
            self.parse(data | {"facts": data["facts"]+[fact("extra")]})
        with self.assertRaises(f.FinancialContextError):
            self.parse(data | {"comparisons": data["comparisons"]+[data["comparisons"][0]]})

    def test_canonical_decimal_and_scale_bounds(self):
        for number in (12, True, None, "+12", "012", "1e1", "NaN", "-0", "-0.0000", "1.00001", "100000000000000"):
            data = value()
            data["facts"][1]["value"] = number
            with self.subTest(number=number), self.assertRaises(f.FinancialContextError):
                self.parse(data)
        for scale in (1000000, "1e6", "100.0", "10", "0", None):
            data = value()
            data["facts"][0]["scale"] = scale
            with self.subTest(scale=scale), self.assertRaises(f.FinancialContextError):
                self.parse(data)
        data = value()
        data["facts"][1]["value"] = "0.0000"
        self.assertEqual(self.parse(data).facts[1].value, 0)

    def test_negative_current_allowed_but_nonpositive_previous_refused(self):
        data = value()
        data["facts"][1]["value"] = "-12"
        data["facts"][1]["citations"][0]["quote"] = "Fictional revenue was -12 million."
        _, calculations = self.bind(data, {"current": source(text=data["facts"][1]["citations"][0]["quote"] + " " + PREVIOUS)})
        self.assertEqual(calculations[0].result, -220)
        for number in ("0", "-10"):
            data = value()
            data["facts"][0]["value"] = number
            with self.assertRaises(f.FinancialContextError):
                self.parse(data)

    def test_issuer_actual_unit_and_identity_mismatches_refused(self):
        cases = {"entity": "0000789019", "metric": "profit", "definition": "Different meaning", "unit": "ratio",
                 "currency": "EUR", "scale": "1000", "fiscal_period": "Q4", "accounting_basis": "non-GAAP",
                 "scope": "segment", "fact_kind": "guidance"}
        for key, replacement in cases.items():
            data = value()
            data["facts"][1][key] = replacement
            with self.subTest(key=key), self.assertRaises(f.FinancialContextError):
                self.parse(data)

    def test_period_shape_duration_overlap_and_yoy_relationship_refused(self):
        for changes in ({"period_start": "20260701"}, {"period_end": "2026-02-30"},
                        {"period_start": "2026-09-01"}, {"period_type": "year"},
                        {"period_start": "2026-01-01", "period_end": "2026-03-31"},
                        {"period_start": "2025-07-01", "period_end": "2025-09-30"}):
            data = value()
            data["facts"][1].update(changes)
            with self.subTest(changes=changes), self.assertRaises(f.FinancialContextError):
                self.parse(data)

    def test_quote_exactness_numeric_presence_and_distinct_citations(self):
        with self.assertRaises(f.FinancialContextError):
            self.bind(evidence={"current": source(text=CURRENT)})
        data = value()
        data["facts"][1]["value"] = "99"
        with self.assertRaises(ResearchValidationError):
            self.bind(data)
        for citation in ({"source_role": "other", "quote": CURRENT}, {"source_role": "current", "quote": ""}):
            data = value()
            data["facts"][1]["citations"] = [citation]
            with self.assertRaises(f.FinancialContextError):
                self.parse(data)
        data = value()
        data["facts"][1]["citations"] *= 2
        with self.assertRaises(f.FinancialContextError):
            self.parse(data)

    def test_source_entity_and_publication_day_are_enforced_for_each_fact(self):
        for evidence in (source(url="https://www.sec.gov/Archives/edgar/data/789019/000104581026999991/synthetic.htm"),
                         source(url="https://example.invalid/Archives/edgar/data/1045810/000104581026999991/synthetic.htm"),
                         source(published="2026-09-29T23:59:59Z"),
                         replace(source(), acquisition="metadata_only")):
            with self.subTest(evidence=evidence.url), self.assertRaises(f.FinancialContextError):
                self.bind(evidence={"current": evidence})
        self.bind(evidence={"current": source(published="2026-09-30")})
        # Timestamp day is UTC; this is September 30 UTC and remains eligible.
        self.bind(evidence={"current": source(published="2026-09-29T23:30:00-01:00")})

    def test_result_outside_reader_range_refused_before_model(self):
        data = value()
        data["facts"][0]["value"] = "0.0001"
        data["facts"][0]["citations"][0]["quote"] = "Fictional earlier revenue was 0.0001 million."
        data["facts"][1]["value"] = "99999999999999"
        data["facts"][1]["citations"][0]["quote"] = "Fictional revenue was 99999999999999 million."
        with self.assertRaises(f.FinancialContextError):
            self.bind(data, {"current": source(text=" ".join(item["citations"][0]["quote"] for item in data["facts"]))})

    def test_result_range_check_is_independent_of_ambient_decimal_precision(self):
        data = value()
        data["facts"][0]["value"] = "1"
        data["facts"][1]["value"] = "999999999999.9999"
        for item in data["facts"]:
            item["citations"][0]["quote"] = f"Fictional revenue figure was {item['value']} million."
        evidence = {"current": source(text=" ".join(item["citations"][0]["quote"] for item in data["facts"]))}
        precision = getcontext().prec
        try:
            getcontext().prec = 3
            _, calculations = self.bind(data, evidence)
            self.assertEqual(calculations[0].result, Decimal("99999999999899.99"))
        finally:
            getcontext().prec = precision

    def test_financial_source_uses_same_canonical_archive_shape_as_acquisition_and_reader(self):
        original = source().url
        for url in (original.replace("www.sec.gov", "sec.gov"),
                    original.replace("www.sec.gov", "www.sec.gov:443"),
                    original.replace("000104581026999991", "104581026999"),
                    original + "?download=true"):
            with self.subTest(url=url), self.assertRaises(f.FinancialContextError):
                self.bind(evidence={"current": source(url=url)})

    def test_count_figures_can_have_fractional_values_with_null_currency(self):
        data = value()
        for item in data["facts"]:
            item.update(unit="count", currency=None, scale="1", metric="units", definition="Synthetic measured units")
        data["facts"][0]["value"] = "1.5"
        data["facts"][1]["value"] = "3"
        data["facts"][0]["citations"][0]["quote"] = "Fictional measured units were 1.5."
        data["facts"][1]["citations"][0]["quote"] = "Fictional measured units were 3."
        _, calculations = self.bind(data, {"current": source(text=" ".join(item["citations"][0]["quote"] for item in data["facts"]))})
        self.assertEqual(calculations[0].result, 100)
        data["facts"][0]["currency"] = "USD"
        with self.assertRaises(f.FinancialContextError):
            self.parse(data)


class FinancialGenerationTests(unittest.TestCase):
    def test_one_comparative_current_filing_persists_typed_figures_and_calculation(self):
        with tempfile.TemporaryDirectory() as directory:
            config = g.parse_config(fixtures.config_value() | {"financial_context": value()})
            self.assertIsNone(config.baseline_source)
            provider = fixtures.Provider()
            def fetch(req, **bounds):
                return FetchResponse(200, ("<p>" + CURRENT + " " + PREVIOUS + "</p>").encode(), req.full_url)
            documents = DocumentClient("Offline fixture fixture@unit.invalid",
                fetcher=fetch, throttle=fixtures.Throttle(), now=lambda: "2026-11-18T19:00:00Z")
            with PilotStore(Path(directory)/"research.sqlite3") as store, PilotBudgetLedger(Path(directory)/"cost.sqlite3",
                    period_start=config.period_start, period_end=config.period_end, cap_usd=config.cap_usd,
                    now=lambda: fixtures.NOW) as budget:
                result = g.generate(config, metadata_service=fixtures.Metadata(), document_client=documents,
                                    provider=provider, budget=budget, store=store, now=lambda: fixtures.NOW)
                self.assertEqual(result.state, "review_required", result)
                version = store.get_version(result.version_id)
                self.assertEqual(len(version.packet.evidence), 1)
                self.assertEqual(len(version.packet.facts), 2)
                self.assertEqual(version.packet.calculations[0].result, Decimal("20"))
                self.assertEqual(version.packet.calculations[0].comparison_basis, "year_over_year")
                self.assertEqual(provider.packet, version.packet)
                self.assertEqual(provider.calls, 1)
                self.assertEqual(budget.snapshot()["committed_usd"], Decimal("0.005"))
                self.assertIsNone(store.get_published(version.id, at=fixtures.NOW))
                self.assertFalse(any("No prior-period source" in note for note in version.packet.unknowns))
                self.assertTrue(any("explicitly normalized by the operator" in note for note in version.packet.unknowns))
            with PilotStore(Path(directory)/"research.sqlite3", read_only=True) as reopened:
                restored = reopened.get_version(version.id)
                self.assertEqual(restored, version)
                self.assertEqual(restored.packet.facts, provider.packet.facts)
                self.assertEqual(restored.packet.calculations, provider.packet.calculations)
                self.assertIsNone(reopened.get_published(version.id, at=fixtures.NOW))

    def test_invalid_source_binding_or_whole_input_cap_has_no_untyped_fallback_or_model_spend(self):
        for bad_quote, bad_value, input_cap in ((True, False, 12000), (False, True, 12000), (False, False, 1000)):
            with tempfile.TemporaryDirectory() as directory:
                data = value()
                if bad_value:
                    data["facts"][1]["value"] = "99"
                config = g.parse_config(fixtures.config_value() | {"financial_context": data})
                config = replace(config, execution=replace(config.execution, maximum_input_characters=input_cap))
                provider = fixtures.Provider()
                text = CURRENT if bad_quote else CURRENT + " " + PREVIOUS
                documents = DocumentClient("Offline fixture fixture@unit.invalid",
                    fetcher=lambda req, **kw: FetchResponse(200, ("<p>" + text + "</p>").encode(), req.full_url),
                    throttle=fixtures.Throttle(), now=lambda: "2026-11-18T19:00:00Z")
                with PilotStore(Path(directory)/"research.sqlite3") as store, PilotBudgetLedger(Path(directory)/"cost.sqlite3",
                        period_start=config.period_start, period_end=config.period_end, cap_usd=config.cap_usd,
                        now=lambda: fixtures.NOW) as budget:
                    result = g.generate(config, metadata_service=fixtures.Metadata(), document_client=documents,
                                        provider=provider, budget=budget, store=store, now=lambda: fixtures.NOW)
                    self.assertEqual(result.state, "blocked" if input_cap == 1000 else "failed")
                    self.assertEqual(provider.calls, 0)
                    self.assertEqual(budget.snapshot()["committed_usd"], 0)
                    self.assertEqual(store.connection.execute("SELECT COUNT(*) FROM research").fetchone()[0], 0)

    def test_financial_config_dry_run_does_not_read_environment_or_construct_clients(self):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            config_path = directory/"config.json"
            config_path.write_text(json.dumps(fixtures.config_value() | {"financial_context": value()}))
            research_db, cost_db = directory/"research.sqlite3", directory/"cost.sqlite3"
            with PilotStore(research_db):
                pass
            class NoEnvironment:
                def get(self, *args):
                    raise AssertionError("Environment read during dry-run")
            out, err = io.StringIO(), io.StringIO()
            with patch.object(g, "OpenAIResearchProvider", side_effect=AssertionError("Provider constructed")), patch.object(g, "SECClient", side_effect=AssertionError("Source client constructed")):
                result = g.main(["--config", str(config_path), "--research-db", str(research_db), "--cost-db", str(cost_db)],
                                environment=NoEnvironment(), out=out, err=err)
            self.assertEqual(result, 0)
            self.assertIn("Dry-run", out.getvalue())
            self.assertEqual(err.getvalue(), "")
            self.assertFalse(cost_db.exists())

    def test_financial_context_null_and_missing_baseline_role_refused(self):
        with self.assertRaises(ValueError):
            g.parse_config(fixtures.config_value() | {"financial_context": None})
        data = value()
        data["facts"][0]["citations"][0]["source_role"] = "baseline"
        with self.assertRaises(ValueError):
            g.parse_config(fixtures.config_value() | {"financial_context": data})
        self.assertIsNone(g.parse_config(fixtures.config_value()).financial_context)


if __name__ == "__main__":
    unittest.main()
