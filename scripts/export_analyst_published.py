"""Build the published analyst set from the lab's driver-first runs (no model call).

  python3 scripts/export_analyst_published.py

Reads analyst-lab/memos-v5/<TICKER>-a.json and -b.json (the pair the adopted
two-run rule publishes) and analyst-lab/sensitivity-result.json (the ranking
baseline), and writes backend/analyst/published/. Build-time only: the server
reads the written JSON and never imports the lab.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from backend.analyst import publish  # noqa: E402

LAB = ROOT / "analyst-lab"
OUT = ROOT / "backend" / "analyst" / "published"
TICKERS = ("AAPL", "GOOGL", "LRCX", "NVDA", "RIVN", "WING")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    baseline = {r["name"]: r["implied_gap"] for r in json.loads((LAB / "sensitivity-result.json").read_text())["rows"]}
    (OUT / "ranking-baseline.json").write_text(json.dumps({
        "what_this_is": "Implied return minus required return for the analyst lab's sixty-company figures-only set "
                        "(analyst-lab/sensitivity-result.json, November 26, 2026). Labels come from rank within this set plus every published memo.",
        "gaps": baseline}, indent=1, ensure_ascii=False))
    pairs = {t: [json.loads((LAB / "memos-v5" / f"{t}-{v}.json").read_text()) for v in "ab"] for t in TICKERS}
    pools = {t: publish.pool_runs(records) for t, records in pairs.items()}
    current = {pairs[t][0]["company"]: publish.gap(pools[t]) for t in TICKERS}
    places = publish.ranking(baseline, current)
    for t, records in pairs.items():
        memo = publish.contract(publish.representative(records, pools[t]), pools[t], places[records[0]["company"]], runs=len(records))
        memo["implied_gap"] = publish.gap(pools[t])
        (OUT / f"{t}.json").write_text(json.dumps(memo, indent=1, ensure_ascii=False))
        print(t, memo["label"], memo["conviction"], memo["implied_annual_return"], memo["required_return"], "agree" if memo["runs_agree"] else "DISAGREE")


if __name__ == "__main__":
    main()
