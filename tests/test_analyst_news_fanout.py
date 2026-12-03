"""Code fan-out news (backend/analyst/pipeline/fanout.py), offline: fake search providers and a fake
model transport. No network, no spend."""
import json
import tempfile
import threading
import time
import unittest
from pathlib import Path

from backend.analyst.claude import BudgetExceeded
from backend.analyst.pipeline import fanout
from backend.analyst.pipeline.fanout import SearchHit

PAGE_A = ("Contoso reported third-quarter revenue of $42.1 billion, up 18% from a year earlier, the company said on Tuesday. "
          "Cloud sales rose 31% as demand for AI services kept climbing. " * 6)
PAGE_B = ("Contoso's third-quarter revenue reached $42.1 billion, an 18% increase, beating forecasts as cloud demand stayed strong. "
          "Analysts said the cloud unit carried the quarter. " * 6)
PAGE_C = ("Contoso named a new chief financial officer on Monday, replacing the executive who left in August after nine years. "
          "The appointment takes effect immediately. " * 6)


def sse(text: str):
    return [
        "event: message_start", 'data: {"type":"message_start","message":{"usage":{"input_tokens":50}}}',
        'data: ' + json.dumps({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}),
        'data: ' + json.dumps({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}}),
        'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":20}}',
    ]


class FakeBudget:
    def __init__(self, cover=True):
        self.cover, self.rows = cover, []
        self.cap = 100.0
    def can_cover(self, amount): return self.cover
    def check(self):
        if not self.cover:
            raise BudgetExceeded("used up")
    def api_key(self): return "unused"
    def record(self, row): self.rows.append(row)
    def spent(self): return sum(r.get("cost_usd") or 0 for r in self.rows)


class FakeProvider(fanout.SearchProvider):
    name = "fake"

    def __init__(self, pages: dict, delay=0.05):
        self.pages, self.delay = pages, delay
        self.calls, self.active, self.peak = 0, 0, 0
        self.lock = threading.Lock()

    def search(self, query, *, since, limit):
        with self.lock:
            self.calls += 1
            self.active += 1
            self.peak = max(self.peak, self.active)
        time.sleep(self.delay)
        with self.lock:
            self.active -= 1
        # Every query returns the same pages, so dedupe is exercised.
        return [SearchHit(url=url + "#frag", title="t", text=text) for url, text in self.pages.items()]


def transport_for(facts_by_url: dict, synth: dict | None = None):
    def transport(body, key, timeout, beta):
        system = body["system"] if isinstance(body["system"], str) else body["system"][0]["text"]
        task = body["messages"][0]["content"]
        if system.startswith("You read one web page"):
            url = task.split("\n", 1)[0].removeprefix("URL: ").strip()
            facts = facts_by_url.get(url.split("#")[0], [])
            return sse(json.dumps({"publisher": url.split("/")[2], "facts": facts}))
        return sse(json.dumps(synth or {"consensus": {}, "competitors": []}))
    return transport


FACTS = {
    "https://www.reuters.com/a": [
        {"claim": "Contoso's Q3 revenue was $42.1 billion, up 18%.", "date": "2026-11-17",
         "quote": "Contoso reported third-quarter revenue of $42.1 billion, up 18% from a year earlier", "topic": "results and reaction"},
        {"claim": "A made-up fact.", "date": "2026-11-17", "quote": "This sentence does not appear anywhere on the page at all.", "topic": "other"},
    ],
    "https://www.cnbc.com/b": [
        {"claim": "Contoso beat forecasts with $42.1 billion in Q3 revenue, an 18% increase.", "date": "2026-11-18",
         "quote": "Contoso's third-quarter revenue reached $42.1 billion, an 18% increase", "topic": "results and reaction"},
    ],
    "https://www.wsj.com/c": [
        {"claim": "Contoso named a new chief financial officer.", "date": "2026-11-23",
         "quote": "Contoso named a new chief financial officer on Monday", "topic": "management"},
    ],
}
PAGES = {"https://www.reuters.com/a": PAGE_A, "https://www.cnbc.com/b": PAGE_B, "https://www.wsj.com/c": PAGE_C}


class FanoutTests(unittest.TestCase):
    def run_gather(self, provider=None, budget=None, synth=None):
        provider = provider or FakeProvider(PAGES)
        budget = budget or FakeBudget()
        out = fanout.gather(name="Contoso", ticker="CTSO", today="2026-12-03", budget=budget, provider=provider,
                            transport=transport_for(FACTS, synth))
        return out, provider, budget

    def test_queries_run_concurrently_and_cover_every_topic(self):
        out, provider, _ = self.run_gather()
        self.assertEqual(provider.calls, len(fanout.QUERY_TEMPLATES))
        self.assertGreaterEqual(len(fanout.QUERY_TEMPLATES), 15)
        self.assertGreater(provider.peak, 1)
        self.assertEqual(out["queries"], len(fanout.QUERY_TEMPLATES))

    def test_pages_are_deduplicated_before_reading(self):
        out, _, _ = self.run_gather()
        self.assertEqual(out["search_results_returned"], 3)
        self.assertEqual(out["pages_read"], 3)

    def test_only_verbatim_quotes_survive(self):
        out, _, _ = self.run_gather()
        self.assertEqual(out["claims_dropped_unverified_quote"], 1)
        self.assertFalse(any("made-up" in e["claim"] for e in out["events"]))

    def test_one_event_reported_by_two_publishers_is_corroborated(self):
        out, _, _ = self.run_gather()
        results = [e for e in out["events"] if "42.1" in e["claim"]]
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0]["publishers"], 2)
        self.assertEqual(results[0]["corroboration"], "corroborated")
        cfo = [e for e in out["events"] if "financial officer" in e["claim"]]
        self.assertEqual(cfo[0]["corroboration"], "single source")
        self.assertEqual(out["items"][0]["corroboration"], "corroborated")  # corroborated events rank first
        self.assertEqual(out["share_corroborated"], 0.5)

    def test_syndicated_copies_count_once(self):
        claims = [
            {"claim": "Contoso raised its dividend to $0.83.", "date": "2026-11-20", "quote": "The board raised the quarterly dividend to $0.83 per share",
             "url": f"https://{site}/x", "site": site, "publisher": site, "tier": "other", "topic": "financing"}
            for site in ("one.com", "two.com", "three.com")]
        events = fanout.cluster(claims)
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["publishers"], 1)
        self.assertEqual(events[0]["corroboration"], "single source")
        self.assertEqual(len(events[0]["sources"]), 3)

    def test_unrelated_events_stay_apart(self):
        claims = [
            {"claim": "Contoso revenue rose 18% to $42.1 billion.", "date": "2026-11-17", "quote": "q1 " * 10, "url": "https://a.com/1",
             "site": "a.com", "publisher": "a", "tier": "other", "topic": "results"},
            {"claim": "Contoso faces an antitrust probe in Europe over bundling.", "date": "2026-10-01", "quote": "q2 " * 10,
             "url": "https://b.com/2", "site": "b.com", "publisher": "b", "tier": "other", "topic": "legal"}]
        self.assertEqual(len(fanout.cluster(claims)), 2)

    def test_budget_refusal_stops_before_any_search(self):
        provider = FakeProvider(PAGES)
        with self.assertRaises(BudgetExceeded):
            self.run_gather(provider=provider, budget=FakeBudget(cover=False))
        self.assertEqual(provider.calls, 0)

    def test_consensus_and_competitors_cite_only_known_events(self):
        synth = {"consensus": {"summary": "Analysts expect growth.", "event_ids": ["E-1", "E-99"]},
                 "competitors": [{"name": "Fabrikam", "ticker": "FBRK", "what_matters": "rival cloud", "event_ids": ["E-1"]},
                                 {"name": "Ghost", "ticker": None, "what_matters": "x", "event_ids": ["E-404"]}]}
        out, _, _ = self.run_gather(synth=synth)
        self.assertEqual(out["consensus"]["summary"], "Analysts expect growth.")
        self.assertEqual(out["consensus"]["corroboration"], "corroborated")
        self.assertEqual([c["name"] for c in out["competitors"]], ["Fabrikam"])
        self.assertEqual(out["competitors"][0]["ticker"], "FBRK")

    def test_output_keeps_the_shape_the_roles_read(self):
        out, _, _ = self.run_gather()
        for key in ("items", "consensus", "competitors", "events", "search_results_returned"):
            self.assertIn(key, out)
        item = out["items"][0]
        self.assertTrue(item["id"].startswith("N-"))
        self.assertTrue(all({"url", "site"} <= set(s) for s in item["sources"]))

    def test_provider_selection_follows_keys_without_exposing_them(self):
        with tempfile.TemporaryDirectory() as d:
            env = Path(d) / ".env"
            env.write_text("EXA_API_KEY=secret-exa\n")
            chosen = fanout.select_provider(FakeBudget(), env_file=str(env), environ={})
            self.assertEqual(chosen.name, "exa")
            self.assertNotIn("secret-exa", repr(vars(chosen).get("tag")))
            env.write_text("")
            self.assertEqual(fanout.select_provider(FakeBudget(), env_file=str(env), environ={}).name, "anthropic")

    def test_page_dates_are_read_from_metadata(self):
        html = '<html><head><meta property="article:published_time" content="2026-11-30T08:00:00Z"></head><body><p>x</p></body></html>'
        self.assertEqual(fanout.html_page(html)[1], "2026-11-30")
        ld = '<script type="application/ld+json">{"datePublished": "2026-10-02T10:00:00-04:00"}</script><p>y</p>'
        self.assertEqual(fanout.html_page(ld)[1], "2026-10-02")
        self.assertEqual(fanout.html_page('<time datetime="2026-09-09">Sept 9</time>')[1], "2026-09-09")

    def test_claims_older_than_a_year_are_dropped(self):
        facts = {url: list(f) for url, f in FACTS.items()}
        facts["https://www.wsj.com/c"] = [{"claim": "Contoso named a CFO in 2024.", "date": "2024-06-01",
                                           "quote": "Contoso named a new chief financial officer on Monday", "topic": "management"}]
        out = fanout.gather(name="Contoso", ticker="CTSO", today="2026-12-03", budget=FakeBudget(), provider=FakeProvider(PAGES),
                            transport=transport_for(facts))
        self.assertEqual(out["claims_dropped_stale"], 1)
        self.assertFalse(any("2024" in e["claim"] for e in out["events"]))

    def test_html_is_reduced_to_text(self):
        html = "<html><head><script>var x=1</script><style>p{}</style></head><body><nav>menu</nav><p>Hello there.</p><p>Second</p></body></html>"
        text = fanout.html_text(html)
        self.assertIn("Hello there.", text)
        self.assertNotIn("var x", text)
        self.assertNotIn("menu", text)


if __name__ == "__main__":
    unittest.main()
