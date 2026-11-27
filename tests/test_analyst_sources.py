"""Offline tests for the memo's quote, source and structure checks."""
import copy
import unittest

from backend.analyst import sources

DOCUMENT = ("Outlook\nRevenue is expected to be $130.0 billion, plus or minus 3%.\n"
            "Sales to one direct customer represented 22% of total revenue.\n"
            "The company’s “data center” revenue grew — again — from a year ago.")
TABLES = (("quarters", "quarter_end"),)
EVIDENCE = {"quarters": [{"quarter_end": "2026-07-26", "revenue": 96200.0}]}
NOTES = {"RR-1": {"doc": "release", "quote": "Revenue is expected to be $130.0 billion, plus or minus 3%"}}
NEWS = {"N-1": {"corroboration": sources.CORROBORATED}, "N-2": {"corroboration": sources.SINGLE}}


def memo():
    build = {"revenue": "grows", "margin": "holds", "how_this_gives_the_earnings_growth": "revenue times margin"}
    return {
        "figures_cited": [{"field": "revenue", "period": "2026-07-26", "value": 96200.0}],
        "scenarios": {"cases": [{"name": n, "build": dict(build), "citations": ["RR-1"]} for n in ("bear", "base", "bull")]},
        "memo": {
            "what_the_price_assumes": "No growth.",
            "reasons": [{"reason": "Guidance is higher.", "citations": ["RR-1"]}],
            "risks": [{"risk": "Customers pause.", "citations": ["N-1"]}],
            "change_conditions": [{"condition": "c", "measure": "revenue", "threshold": "below 126", "check_by": "2027-02-28"}] * 3,
            "competitors": {"summary": "Several.", "citations": ["N-1"]},
            "versus_consensus": {"consensus_view": "Buy.", "differs": False, "how": "It does not.", "citations": ["N-1"]},
            "quotes_used": [{"note_id": "RR-1", "quote": NOTES["RR-1"]["quote"]}],
            "single_source_claims": [],
        },
    }


def check(final):
    return sources.check_memo(final, notes=NOTES, news=NEWS, documents={"release": DOCUMENT}, evidence=EVIDENCE, tables=TABLES)


class QuoteTests(unittest.TestCase):
    def test_a_real_quote_is_found_despite_layout_and_curly_quotes(self):
        folded = sources.fold(DOCUMENT)
        self.assertTrue(sources.quote_found("revenue is expected to be   $130.0 billion", folded))
        self.assertTrue(sources.quote_found('The company\'s "data center" revenue grew - again - from a year ago', folded))

    def test_a_changed_number_is_not_found(self):
        self.assertFalse(sources.quote_found("Revenue is expected to be $131.0 billion", sources.fold(DOCUMENT)))

    def test_a_very_short_quote_is_refused(self):
        self.assertFalse(sources.quote_found("22% of", sources.fold(DOCUMENT)))

    def test_notes_with_missing_quotes_are_dropped(self):
        notes = [{"quote": "Sales to one direct customer represented 22% of total revenue"},
                 {"quote": "Sales to one direct customer represented 40% of total revenue"}, "not a note"]
        result = sources.verify_notes(notes, DOCUMENT)
        self.assertEqual((len(result["kept"]), result["dropped"]), (1, 2))


class SourceRuleTests(unittest.TestCase):
    RETURNED = ["https://www.cnbc.com/a", "https://markets.cnbc.com/b", "https://reuters.com/c/"]

    def test_two_sites_corroborate(self):
        result = sources.label_sources([{"url": "https://www.cnbc.com/a/"}, {"url": "https://reuters.com/c"}], self.RETURNED)
        self.assertEqual(result["corroboration"], sources.CORROBORATED)

    def test_two_pages_on_one_site_are_one_source(self):
        result = sources.label_sources([{"url": "https://www.cnbc.com/a"}, {"url": "https://markets.cnbc.com/b"}], self.RETURNED)
        self.assertEqual(result["corroboration"], sources.SINGLE)

    def test_a_page_the_search_never_returned_is_dropped(self):
        result = sources.label_sources([{"url": "https://invented.example/x"}], self.RETURNED)
        self.assertEqual((result["corroboration"], result["dropped"]), (sources.UNSOURCED, 1))


class MemoTests(unittest.TestCase):
    def test_a_sound_memo_passes(self):
        result = check(memo())
        self.assertTrue(result["pass"], result)

    def test_an_invented_quotation_in_the_text_fails(self):
        final = memo()
        final["memo"]["risks"][0]["risk"] = 'Management said “demand will certainly double every single year from here”.'
        self.assertFalse(check(final)["quotes"]["pass"])

    def test_a_wrong_figure_fails(self):
        final = memo()
        final["figures_cited"][0]["value"] = 12345.0
        self.assertFalse(check(final)["figures"]["pass"])

    def test_an_unknown_citation_fails(self):
        final = memo()
        final["memo"]["reasons"][0]["citations"] = ["ZZ-9"]
        self.assertEqual(check(final)["sources"]["unknown_ids"], ["ZZ-9"])

    def test_a_reason_without_a_citation_fails(self):
        final = memo()
        final["memo"]["reasons"][0]["citations"] = []
        self.assertFalse(check(final)["sources"]["pass"])

    def test_single_source_news_must_be_declared(self):
        final = memo()
        final["memo"]["risks"][0]["citations"] = ["N-2"]
        self.assertFalse(check(final)["sources"]["pass"])
        declared = copy.deepcopy(final)
        declared["memo"]["single_source_claims"] = ["N-2"]
        self.assertTrue(check(declared)["sources"]["pass"])

    def test_single_source_news_beside_a_document_needs_no_declaration(self):
        final = memo()
        final["memo"]["risks"][0]["citations"] = ["N-2", "RR-1"]
        self.assertTrue(check(final)["sources"]["pass"])

    def test_four_reasons_fail_structure(self):
        final = memo()
        final["memo"]["reasons"] = final["memo"]["reasons"] * 4
        self.assertFalse(check(final)["structure"]["one to three reasons"])

    def test_change_conditions_need_a_date(self):
        final = memo()
        final["memo"]["change_conditions"] = [{"condition": "c", "measure": "m", "threshold": "t", "check_by": "next quarter"}] * 3
        self.assertFalse(check(final)["structure"]["three dated change conditions"])

    def test_a_case_without_a_build_fails(self):
        final = memo()
        del final["scenarios"]["cases"][1]["build"]
        self.assertFalse(check(final)["structure"]["three cases, each with a build"])

    def test_an_empty_memo_fails_without_raising(self):
        self.assertFalse(check({})["pass"])


if __name__ == "__main__":
    unittest.main()
