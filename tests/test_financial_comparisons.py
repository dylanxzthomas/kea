"""Fictional source figures only; no acquisition, model or real review occurs."""
import copy
from dataclasses import replace
from decimal import Decimal, getcontext
import unittest
from unittest.mock import patch

from backend import financial_comparisons as f
from backend import reader_export
from backend.research import (
    CallbackProvider, Citation, ExecutionLimits, NormalizedFact, ProviderIdentity,
    ResearchPacket, ReviewReceipt, SourceEvidence, SourcePermissions,
    comparable_change, publish_research, run_research,
)
from tests.test_reader_export import COMPANY, START, COMPLETE, REVIEW, PUBLISHED, EXPORTED, FixtureBudget, record


URL = "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999999/fictional-comparison.htm"


def packet(previous="100", current="120", *, comparison_basis="year_over_year", kind="relative_percent", unit="currency", scale="1000000"):
    quote = f"FICTIONAL consolidated actual GAAP revenue in USD millions: current {current}; prior {previous}."
    permission = SourcePermissions("Synthetic offline source only, not actual rights.", True, True, True)
    evidence = SourceEvidence("evidence:fictional", "synthetic:version", URL, "Fictional comparative filing",
                              quote, "2026-10-28", "2026-11-18T19:00:00Z", permission)
    citation = (Citation(evidence.id, evidence.source_version, quote),)
    common = {"entity": COMPANY["cik"], "metric": "revenue", "definition": "Fictional consolidated revenue",
              "unit": unit, "currency": "USD" if unit == "currency" else None, "scale": Decimal(scale),
              "period_type": "quarter", "fiscal_period": "Q3", "accounting_basis": "GAAP",
              "scope": "consolidated", "fact_kind": "actual", "citations": citation}
    prior = NormalizedFact(id="fact:previous", value=Decimal(previous), period_start="2025-07-01", period_end="2025-09-30", **common)
    actual = NormalizedFact(id="fact:current", value=Decimal(current), period_start="2026-07-01", period_end="2026-09-30", **common)
    calculation = comparable_change(prior, actual, kind=kind, comparison_basis=comparison_basis)
    return ResearchPacket(COMPANY["cik"], "event:fictional-comparison", (evidence,), (prior, actual), (calculation,))


def sources(p):
    return [{"id": e.id, "title": e.title, "url": e.url, "published_at": e.published_at,
             "retrieved_at": e.retrieved_at, "excerpt": e.excerpt} for e in p.evidence]


def publication(p):
    evidence = p.evidence[0]
    quote = evidence.excerpt
    draft = {"schema": "extractive-draft-v1", "packet_hash": p.fingerprint, "title": "Fictional comparative source",
             "summary": quote, "facts": [{"text": quote, "citations": [{"evidence_id": evidence.id,
                 "source_version": evidence.source_version, "quote": quote}]}], "interpretations": [], "questions": []}
    response = {"draft": draft, "usage": {"provider": "fictional-provider", "model": "fictional-model",
                                           "input_tokens": 10, "output_tokens": 20, "cost_usd": "0.001"}}
    clock = iter((START, COMPLETE))
    outcome = run_research(p, provider=CallbackProvider(ProviderIdentity("fictional-provider", "fictional-model", False), lambda p, limits: response),
                           limits=ExecutionLimits(Decimal("0.01")), budget=FixtureBudget(),
                           call_id="fictional-comparison-export", now=lambda: next(clock))
    if outcome.version is None:
        raise AssertionError(outcome)
    review = ReviewReceipt("synthetic-unverified-reviewer", outcome.version.id, p.fingerprint, REVIEW, True, True, True,
                           "Offline test flags only; no actual source or person reviewed.")
    return publish_research(outcome.version, review, published_at=PUBLISHED)


class FinancialComparisonTests(unittest.TestCase):
    def setUp(self):
        self.packet = packet()
        self.sources = sources(self.packet)
        self.items = f.project_comparisons(self.packet)

    def reject(self, items=None, sources_=None, **kwargs):
        with self.assertRaises(f.ComparisonError):
            f.validate_comparisons(self.items if items is None else items, self.sources if sources_ is None else sources_, **kwargs)

    def test_same_acquired_source_supplies_both_figures_and_inputs_unchanged(self):
        original = copy.deepcopy(self.items)
        self.assertIsNone(f.validate_comparisons(self.items, self.sources, company_id=COMPANY["cik"]))
        self.assertEqual(self.items, original)
        item = self.items[0]
        self.assertEqual(item["result"], "20.00")
        self.assertEqual(item["result_unit"], "percent_change")
        self.assertEqual(item["formula"], "(current - previous) / previous * 100")
        self.assertEqual(item["previous"]["value"], "100")
        self.assertEqual(item["current"]["value"], "120")
        self.assertEqual(item["previous"]["scale"], "1000000")
        self.assertEqual(item["previous"]["citations"], item["current"]["citations"])

    def test_half_even_rounding_positive_negative_and_zero_independent_of_ambient_context(self):
        precision = getcontext().prec
        try:
            getcontext().prec = 3
            for prior, current, expected in (("20000", "20001", "0.00"), ("20000", "20003", "0.02"),
                                              ("20000", "19999", "0.00"), ("20000", "19997", "-0.02"),
                                              ("20000", "44689", "123.44"), ("20000", "44691", "123.46")):
                with self.subTest(current=current):
                    p = packet(prior, current)
                    value = f.project_comparisons(p)
                    self.assertEqual(value[0]["result"], expected)
                    f.validate_comparisons(value, sources(p))
        finally:
            getcontext().prec = precision

    def test_decimal_value_formats_and_result_rounding_are_strict(self):
        for bad in ("+100", "0100", "1e2", "100.00000", "NaN", "Infinity", "-0", "-0.0000", 100, True, None, "100000000000000"):
            item = copy.deepcopy(self.items)
            item[0]["previous"]["value"] = bad
            with self.subTest(value=bad):
                self.reject(item)
        for bad in ("20", "20.0", "020.00", "+20.00", "2e1", "-0.00", "20.01", 20, "100000000000000.00"):
            item = copy.deepcopy(self.items)
            item[0]["result"] = bad
            with self.subTest(result=bad):
                self.reject(item)

    def test_empty_legacy_and_shape_caps_null_unknown_and_missing_fields(self):
        self.assertIsNone(f.validate_comparisons([], []))
        self.assertEqual(f.project_comparisons(replace(self.packet, facts=(), calculations=())), [])
        for bad in (None, {}, "", self.items * 4):
            with self.subTest(bad=bad), self.assertRaises(f.ComparisonError):
                f.validate_comparisons(bad, self.sources)
        for field in self.items[0]:
            item = copy.deepcopy(self.items)
            del item[0][field]
            self.reject(item)
        for target in ("comparison", "figure", "citation"):
            item = copy.deepcopy(self.items)
            value = item[0] if target == "comparison" else item[0]["current"] if target == "figure" else item[0]["current"]["citations"][0]
            value["unexpected"] = True
            self.reject(item)

    def test_all_identity_unit_and_period_mismatches_fail(self):
        changes = {"entity": "0000789019", "metric": "other", "definition": "Other measure", "unit": "count",
                   "currency": "EUR", "scale": "1000", "period_type": "year", "fiscal_period": "Q4",
                   "accounting_basis": "non-GAAP", "scope": "segment", "fact_kind": "guidance",
                   "period_start": "2025-07-01", "period_end": "2025-09-30"}
        for field, value in changes.items():
            item = copy.deepcopy(self.items)
            item[0]["current"][field] = value
            with self.subTest(field=field):
                self.reject(item)
        for field in ("entity", "metric", "definition", "fiscal_period", "accounting_basis", "scope"):
            item = copy.deepcopy(self.items)
            item[0]["current"][field] = "x" * 301
            self.reject(item)

    def test_dates_duration_yoy_order_and_future_source_period_are_checked(self):
        for fields in ({"period_start": "2026-02-30"}, {"period_start": "2026-09-30", "period_end": "2026-07-01"},
                       {"period_start": "2026-01-01"}, {"period_start": "2024-07-01", "period_end": "2024-09-30"},
                       {"period_start": "2025-07-01", "period_end": "2025-09-30"}):
            item = copy.deepcopy(self.items)
            item[0]["current"].update(fields)
            self.reject(item)
        for stamp in ("2026-09-29", "2026-02-30", "2026-10-01T00:00:00+00:60", "2026-10-01T25:00:00Z", "0001-01-01T00:00:00+01:00", None):
            data = copy.deepcopy(self.sources)
            data[0]["published_at"] = stamp
            self.reject(sources_=data)

    def test_archive_issuer_authority_and_literal_url_shape_required(self):
        for url in (URL.replace("/1045810/", "/789019/"), URL.replace("www.sec.gov", "sec.gov.evil.invalid"),
                    URL.replace("https:", "http:"), URL + "?x=1", URL + "#x", URL.replace("fictional-", "../fictional-"),
                    "https://data.sec.gov/submissions/CIK0001045810.json", None):
            data = copy.deepcopy(self.sources)
            data[0]["url"] = url
            with self.subTest(url=url):
                self.reject(sources_=data)
        self.reject(company_id="0000789019")
        self.reject(company_id="1045810")
        self.reject(company_id="0000000000")

    def test_exact_quote_containment_numeric_presence_and_citation_caps(self):
        for citations in ([], None, [{"evidence_id": "missing", "quote": "100"}],
                          [{"evidence_id": "evidence:fictional", "quote": "Altered 100"}],
                          self.items[0]["previous"]["citations"] * 2,
                          [{"evidence_id": "evidence:fictional", "quote": "FICTIONAL"}],
                          [{"evidence_id": "evidence:fictional", "quote": " "}],
                          [{"evidence_id": "evidence:fictional", "quote": "x" * 12001}]):
            item = copy.deepcopy(self.items)
            item[0]["previous"]["citations"] = citations
            self.reject(item)
        self.reject(sources_=self.sources * 2)
        self.reject(sources_={})

    def test_conflicting_fact_and_duplicate_calculation_ids_fail(self):
        self.reject(self.items * 2)
        item = copy.deepcopy(self.items)
        item[0]["current"]["id"] = item[0]["previous"]["id"]
        self.reject(item)
        second = copy.deepcopy(self.items[0])
        second["id"] = "calc:second"
        second["current"]["id"] = "fact:other-current"
        second["previous"]["citations"][0]["quote"] = "100"
        self.reject(self.items + [second])

    def test_kind_basis_unit_formula_rounding_and_positive_baseline(self):
        for field, value in (("kind", "difference"), ("comparison_basis", "period_over_period"), ("result_unit", "percentage_points"),
                             ("formula", "current / previous"), ("rounding", "half_up_2dp")):
            item = copy.deepcopy(self.items)
            item[0][field] = value
            self.reject(item)
        for baseline in ("0", "-100"):
            item = copy.deepcopy(self.items)
            item[0]["previous"]["value"] = baseline
            data = copy.deepcopy(self.sources)
            data[0]["excerpt"] += " " + baseline
            item[0]["previous"]["citations"][0]["quote"] = baseline
            self.reject(item, data)
        for scale in ("1e6", "10", 1000000, [], None):
            item = copy.deepcopy(self.items)
            item[0]["previous"]["scale"] = scale
            self.reject(item)

    def test_count_values_and_negative_current_are_supported(self):
        p = packet("100", "-20", unit="count", scale="1")
        value = f.project_comparisons(p)
        self.assertEqual(value[0]["result"], "-120.00")
        self.assertIsNone(value[0]["current"]["currency"])
        f.validate_comparisons(value, sources(p))

    def test_projection_skips_unsupported_legacy_kind_basis_precision_and_scale(self):
        for p in (packet(kind="difference"), packet(comparison_basis="period_over_period"),
                  packet(current="120.12345"), packet(scale="10"), packet(previous="0.0001", current="99999999999999")):
            self.assertEqual(f.project_comparisons(p), [])
        with self.assertRaises(f.ComparisonError):
            f.project_comparisons(None)

    def test_projection_rechecks_tampered_calculation_and_bad_source_context(self):
        with self.assertRaises(f.ComparisonError):
            f.project_comparisons(self._tampered_packet())
        p = replace(self.packet, evidence=(replace(self.packet.evidence[0], url=URL.replace("/1045810/", "/789019/")),))
        with self.assertRaises(f.ComparisonError):
            f.project_comparisons(p)
        p = replace(self.packet, evidence=(replace(self.packet.evidence[0], acquisition="metadata_only"),))
        with self.assertRaises(f.ComparisonError):
            f.project_comparisons(p)

    def test_year_periods_supported_and_projection_limited_to_three(self):
        p = self.packet
        yearly = tuple(replace(fact, period_type="year", fiscal_period="FY", period_start=fact.period_start[:4]+"-01-01",
                               period_end=fact.period_start[:4]+"-12-31") for fact in p.facts)
        evidence = replace(p.evidence[0], published_at="2027-01-15", retrieved_at="2027-01-16T00:00:00Z")
        yearly_packet = replace(p, evidence=(evidence,), facts=yearly,
                                calculations=(comparable_change(*yearly, comparison_basis="year_over_year"),))
        self.assertEqual(f.project_comparisons(yearly_packet)[0]["result"], "20.00")
        figures, calculations = [], []
        for index in range(4):
            pair = tuple(replace(fact, id=fact.id+str(index), metric="metric"+str(index)) for fact in p.facts)
            figures.extend(pair)
            calculations.append(comparable_change(*pair, comparison_basis="year_over_year"))
        bounded = replace(p, facts=tuple(figures), calculations=tuple(calculations))
        self.assertEqual(len(f.project_comparisons(bounded)), 3)

    def test_unicode_decimal_digit_quotes_keep_exact_text_with_ascii_figure_values(self):
        for digits in ("０１２３４５６７８９", "٠١٢٣٤٥٦٧٨٩"):
            with self.subTest(digits=digits):
                translation = str.maketrans("0123456789", digits)
                evidence = replace(self.packet.evidence[0], excerpt=self.packet.evidence[0].excerpt.translate(translation))
                figures = tuple(replace(fact, citations=tuple(replace(citation, quote=citation.quote.translate(translation))
                                                               for citation in fact.citations)) for fact in self.packet.facts)
                p = replace(self.packet, evidence=(evidence,), facts=figures,
                            calculations=(comparable_change(*figures, comparison_basis="year_over_year"),))
                items = f.project_comparisons(p)
                f.validate_comparisons(items, sources(p), company_id=COMPANY["cik"])
                self.assertEqual(items[0]["result"], "20.00")
                self.assertEqual(items[0]["previous"]["value"], "100")
                self.assertEqual(items[0]["current"]["value"], "120")
                brief = reader_export.export_brief(publication(p), company=COMPANY, now=EXPORTED)
                self.assertEqual(brief["sources"][0]["excerpt"].encode(), evidence.excerpt.encode())
                for role in ("previous", "current"):
                    self.assertEqual(brief["comparisons"][0][role]["citations"][0]["quote"].encode(), evidence.excerpt.encode())

    def _tampered_packet(self):
        p = packet()
        object.__setattr__(p, "calculations", (replace(p.calculations[0], result=Decimal("99")),))
        return p

    def test_export_hooks_only_after_publication_checks_and_preserves_legacy(self):
        actual = publication(self.packet)
        result = reader_export.export_brief(actual, company=COMPANY, now=EXPORTED)
        self.assertEqual(result["comparisons"], self.items)
        self.assertNotIn("comparisons", reader_export.export_brief(record(), company=COMPANY, now=EXPORTED))
        invalid = replace(actual, review=replace(actual.review, approved=False))
        with patch.object(reader_export, "project_comparisons", side_effect=AssertionError("projected before review")):
            with self.assertRaises(reader_export.ReaderExportError):
                reader_export.export_brief(invalid, company=COMPANY, now=EXPORTED)

    def test_export_unsupported_legacy_precision_does_not_fabricate_empty_section(self):
        result = reader_export.export_brief(publication(packet(current="120.12345")), company=COMPANY, now=EXPORTED)
        self.assertNotIn("comparisons", result)
        self.assertTrue(any("Other calculation kinds or precision" in text for text in reader_export.READER_EXPORT_LIMITATIONS))


if __name__ == "__main__":
    unittest.main()
