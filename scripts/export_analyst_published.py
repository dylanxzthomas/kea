"""Build the published analyst set from the lab's driver-first runs (no model call).

  python3 scripts/export_analyst_published.py [--ledger analyst-lab/ledger.jsonl]

Reads analyst-lab/memos-v5/<TICKER>-a.json and -b.json (the pair the adopted
two-run rule publishes) and analyst-lab/sensitivity-result.json (the ranking
baseline), and writes backend/analyst/published/, plus a run trace per company in
published/traces/ (backend/analyst/trace.py). The cost ledger, when given, adds each
step's model, time and cost to the traces; it is read only. Build-time only: the server
reads the written JSON and never imports the lab.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from backend.analyst import publish, trace  # noqa: E402

LAB = ROOT / "analyst-lab"
OUT = ROOT / "backend" / "analyst" / "published"
TICKERS = ("AAPL", "GOOGL", "LRCX", "NVDA", "RIVN", "WING")


def main() -> None:
    """Write the published memo, ranking baseline and trace for each ticker from the lab's two runs per company.

    Optional `--ledger PATH` points the trace at a cost ledger (default
    analyst-lab/ledger.jsonl, used only if present).
    """
    args = sys.argv[1:]
    ledger = Path(args[args.index("--ledger") + 1]) if "--ledger" in args else LAB / "ledger.jsonl"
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
        found = trace.from_records(records, pool=pools[t], memo=memo, ledger=ledger if ledger.exists() else None, setup=records[0]["setup"])
        (OUT / "traces").mkdir(exist_ok=True)
        (OUT / "traces" / f"{t}.json").write_text(json.dumps(found, indent=1, ensure_ascii=False))
        print(t, memo["label"], memo["conviction"], memo["implied_annual_return"], memo["required_return"], "agree" if memo["runs_agree"] else "DISAGREE")


if __name__ == "__main__":
    main()
