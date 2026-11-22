"""Pure filing-watch tests using authored disclosure receipts and real policy types."""
import unittest
from copy import deepcopy
from dataclasses import replace

from backend.disclosure_check import check_disclosures
from backend.filing_watch import FilingWatchError, WatchState, plan_filing_watch
from backend.generate_research import parse_config
from backend.owner_auto_generation import AutoIssuerPolicy
from backend.research_api import COMPANY_BY_SYMBOL, SubmissionsSnapshot
from backend.source_planner import PassageRule, SelectionRule
from tests.test_disclosure_check import SEC, baseline, config
from tests.test_generate_research import config_value


NVDA = "0001045810"
GOOG = "0001652044"
AAPL = "0000320193"
NOW = "2026-11-18T22:01:00Z"
STARTED = "2026-11-18T22:00:00Z"
RETRIEVED = "2026-11-18T22:00:30Z"
WINDOW_START = "2026-11-18T00:00:00Z"


def filing_id(cik, number):
    return f"sec:{cik}:{cik}-26-{number:06}"


def fixture(symbol, rows, *, acquisition="network", retrieved=RETRIEVED):
    cik = COMPANY_BY_SYMBOL[symbol]["cik"]
    recent = {"accessionNumber": [], "form": [], "filingDate": [], "primaryDocument": [], "acceptanceDateTime": []}
    for number, form, publication, name in rows:
        recent["accessionNumber"].append(filing_id(cik, number).split(":")[-1])
        recent["form"].append(form)
        recent["filingDate"].append(publication[:10])
        recent["primaryDocument"].append(name)
        recent["acceptanceDateTime"].append(publication)
    return SubmissionsSnapshot({"cik": cik, "filings": {"recent": recent}}, retrieved, acquisition)


def watched(symbol, *, form="10-Q", end="2026-11-19T00:00:00Z"):
    cik = COMPANY_BY_SYMBOL[symbol]["cik"]
    raw = config_value()
    raw.update(company_symbol=symbol, filing_id=filing_id(cik, 99))
    raw["budget"]["period_end"] = end
    raw["execution"]["maximum_cost_usd"] = "0.05"
    scope = "index_bound_ex99_1" if form in ("8-K", "6-K") else "primary"
    rule = SelectionRule("authored-rule", scope, (form,), (
        PassageRule("current", "Statement heading", "Second section", ("Current quarter",), ("USD",), ("Revenue",)),
    ))
    return AutoIssuerPolicy("authored-template", parse_config(raw), (rule,))


def receipt(snapshots, *, symbols=("NVDA",), previous=None):
    # The dry planner receives the exact production receipt shape without a network client.
    times = iter((STARTED, NOW) * len(symbols))
    return check_disclosures(config(symbols, previous), sec_client=SEC(snapshots), now=lambda: next(times))


def plan(result, *, policies=None, retained=(), attempted=(), published_from=WINDOW_START, as_of=NOW):
    return plan_filing_watch(
        result, policies={NVDA: watched("NVDA")} if policies is None else policies,
        retained_events=frozenset(retained), attempted_events=frozenset(attempted),
        published_from=published_from, as_of=as_of,
    )


class FilingWatchTests(unittest.TestCase):
    def test_first_baseline_failed_and_quiet_stay_distinct(self):
        first = receipt(
            {NVDA: fixture("NVDA", [(1, "10-Q", "2026-11-18T20:00:00Z", "notes.htm")]),
             AAPL: RuntimeError("authored unavailable")},
            symbols=("NVDA", "AAPL"),
        )
        result = plan(first).issuers
        self.assertEqual([issuer.state for issuer in result], [WatchState.BASELINE, WatchState.CHECK_FAILED])
        self.assertTrue(all(issuer.candidate is None for issuer in result))
        quiet = receipt(
            {NVDA: fixture("NVDA", [(1, "10-Q", "2026-11-18T20:00:00Z", "notes.htm")])},
            previous=first["next_baseline"],
        )
        self.assertEqual(plan(quiet).issuers[0].state, WatchState.QUIET)

    def test_selects_latest_new_official_rule_per_issuer_and_collapses_aliases(self):
        snapshots = {
            NVDA: fixture("NVDA", [
                (5, "10-Q", "2026-11-18T17:00:00Z", "earnings.htm"),
                (6, "10-Q", "2026-11-18T19:00:00Z", "latest.htm"),
                (7, "8-K", "2026-11-18T20:00:00Z", "unsupported.htm"),
            ]),
            GOOG: fixture("GOOG", [(4, "8-K", "2026-11-18T18:00:00Z", "cover.htm")]),
        }
        prior = baseline({NVDA: [], GOOG: []})
        original = receipt(snapshots, symbols=("NVDA", "GOOG", "GOOGL"), previous=prior)
        keyed = {NVDA: watched("NVDA"), GOOG: watched("GOOGL", form="8-K")}
        result = plan(original, policies=keyed)
        self.assertEqual(result, plan(deepcopy(original), policies=dict(reversed(list(keyed.items())))))
        nvda, goog = result.issuers
        self.assertEqual(goog.symbols, ("GOOG", "GOOGL"))
        self.assertEqual(nvda.state, WatchState.REQUIRES_SOURCE_VERIFICATION)
        self.assertEqual(nvda.candidate.event_id, filing_id(NVDA, 6))
        self.assertEqual(nvda.candidate.filing.primary_filename, "latest.htm")
        self.assertEqual(nvda.candidate.metadata_retrieved_at, RETRIEVED)
        self.assertEqual(goog.candidate.event_id, filing_id(GOOG, 4))
        self.assertEqual(goog.candidate.document_scope, "index_bound_ex99_1")
        changed_policy = replace(keyed[GOOG], template_id="replacement-policy")
        alias_only = receipt(snapshots, symbols=("GOOGL",), previous=baseline({GOOG: []}))
        self.assertEqual(plan(alias_only, policies={GOOG: changed_policy}).issuers[0].candidate.event_id,
                         goog.candidate.event_id)

    def test_excludes_retained_and_attempted_events_even_after_policy_change(self):
        items = [(i, "10-Q", f"2026-11-18T{12 + i:02}:00:00Z", f"release{i}.htm") for i in range(1, 7)]
        source = receipt({NVDA: fixture("NVDA", items)}, previous=baseline({NVDA: []}))
        result = plan(source, retained=[filing_id(NVDA, i) for i in (3, 5, 6)],
                      attempted=[filing_id(NVDA, 4)]).issuers[0]
        self.assertEqual(result.candidate.event_id, filing_id(NVDA, 2))
        all_retained = [filing_id(NVDA, i) for i in (1, 2, 3, 5, 6)]
        new_policy = replace(watched("NVDA"), template_id="new-period-policy")
        deduped = plan(source, policies={NVDA: new_policy},
                       retained=all_retained, attempted=[filing_id(NVDA, 4)]).issuers[0]
        self.assertEqual(deduped.state, WatchState.NO_ELIGIBLE_FILING)
        self.assertIsNone(deduped.candidate)

    def test_caches_and_stale_receipts_do_not_claim_fresh_selection_or_quiet(self):
        for acquisition, retrieved in (("cached_snapshot", RETRIEVED), ("unknown", RETRIEVED),
                                       ("network", "2026-11-18T21:58:00Z")):
            for prior_ids in ([], [filing_id(NVDA, 1)]):
                with self.subTest(acquisition=acquisition, prior=prior_ids):
                    result = plan(receipt({NVDA: fixture(
                        "NVDA", [(1, "10-Q", "2026-11-18T20:00:00Z", "notes.htm")],
                        acquisition=acquisition, retrieved=retrieved,
                    )}, previous=baseline({NVDA: prior_ids}))).issuers[0]
                    self.assertEqual(result.state, WatchState.UNVERIFIED_OBSERVATION)
                    self.assertIsNone(result.candidate)

    def test_unseen_baseline_requires_same_verified_receipt_clocks(self):
        for acquisition, retrieved in (("cached_snapshot", RETRIEVED), ("unknown", RETRIEVED),
                                       ("network", "2026-11-18T21:58:00Z")):
            with self.subTest(acquisition=acquisition):
                source = receipt({NVDA: fixture("NVDA", [], acquisition=acquisition, retrieved=retrieved)})
                self.assertEqual(plan(source).issuers[0].state, WatchState.UNVERIFIED_OBSERVATION)
        source = receipt({NVDA: fixture("NVDA", [])})
        source["results"][0]["source_checked_at"] = "2026-11-18T22:00:15Z"
        self.assertEqual(plan(source).issuers[0].state, WatchState.UNVERIFIED_OBSERVATION)

    def test_publication_precision_and_scope_guard(self):
        result = receipt({NVDA: fixture("NVDA", [
            (1, "10-Q", "2026-11-17T20:00:00Z", "backdated.htm"),
            (2, "10-Q", "2026-11-18", "day-only.htm"),
            (3, "10-Q", "2026-11-18T20:00:00Z", "unsupported.txt"),
        ])}, previous=baseline({NVDA: []}))
        year = plan(result).issuers[0]
        self.assertEqual(year.candidate.event_id, filing_id(NVDA, 2))
        self.assertEqual(year.candidate.filing.published_at, "2026-11-18")
        limited = plan(result, published_from="2026-11-18T18:00:00Z").issuers[0]
        self.assertEqual(limited.state, WatchState.NO_ELIGIBLE_FILING)

    def test_policy_window_and_source_permission_both_must_match(self):
        result = receipt({NVDA: fixture("NVDA", [(1, "10-Q", "2026-11-18T20:00:00Z", "notes.htm")])},
                         previous=baseline({NVDA: []}))
        policy = watched("NVDA")
        denied = replace(policy, template=replace(
            policy.template, source_permissions=replace(policy.template.source_permissions, model_use=False),
        ))
        for policies in ({}, {NVDA: watched("NVDA", end=NOW)}, {NVDA: denied}):
            self.assertEqual(plan(result, policies=policies).issuers[0].state, WatchState.POLICY_UNAVAILABLE)
        after_cutoff = plan_filing_watch(result, policies={NVDA: watched("NVDA", end=NOW)},
                                        retained_events=frozenset(), attempted_events=frozenset(),
                                        published_from=WINDOW_START, as_of=NOW, open_ended=True)
        self.assertEqual(after_cutoff.issuers[0].candidate.event_id, filing_id(NVDA, 1))

    def test_issuer_accession_clock_and_baseline_tampering_fail_closed(self):
        result = receipt({NVDA: fixture("NVDA", [(1, "10-Q", "2026-11-18T20:00:00Z", "notes.htm")])},
                         previous=baseline({NVDA: []}))
        for field, value in (
            ("primary_url", "https://www.sec.gov/Archives/edgar/data/320193/000032019326000001/notes.htm"),
            ("primary_url", result["results"][0]["items"][0]["primary_url"] + "?token=unknown"),
            ("filing_id", filing_id(NVDA, 7)),
            ("form", "unknown"),
            ("published_at", "2026-11-19T01:00:00Z"),
        ):
            changed = deepcopy(result)
            changed["results"][0]["items"][0][field] = value
            with self.subTest(field=field), self.assertRaises(FilingWatchError):
                plan(changed)
        invalid = deepcopy(result)
        invalid["results"][0]["symbols"] = ["GOOG"]
        with self.assertRaises(FilingWatchError):
            plan(invalid)
        with self.assertRaises(FilingWatchError):
            plan(result, attempted=["budget-reservation-without-event-id"])
        with self.assertRaises(FilingWatchError):
            plan(result, as_of=STARTED)
