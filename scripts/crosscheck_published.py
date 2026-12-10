"""Run the valuation cross-checks on published memos and print the result table.

  python3 scripts/crosscheck_published.py [extra memo.json ...]

No model calls. Reads backend/analyst/published/*.json and the pipeline's evidence files.

Design: docs/design/analyst.md
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from backend.analyst import crosscheck  # noqa: E402

paths = sorted((ROOT / "backend/analyst/published").glob("[A-Z]*.json")) + [Path(p) for p in sys.argv[1:]]
print("| Company | Call | Implied − required | Growth the price needs | Base-case growth | Owner-earnings yield | Multiple says | Cash flow says | Agree |")
print("|---|---|---|---|---|---|---|---|---|")
for path in paths:
    memo = json.loads(path.read_text())
    if "cases" not in memo:
        continue
    c = crosscheck.cross_checks(memo, crosscheck.evidence_for(memo.get("cik"))) or {}
    fmt = lambda v: "n/a" if v is None else f"{v * 100:.1f}%"
    gap = None if memo.get("implied_annual_return") is None else memo["implied_annual_return"] - memo["required_return"]
    agree = {True: "yes", False: "no", None: "n/a"}[c.get("agrees")]
    print(f"| {memo['ticker']} | {memo['label']} | {fmt(gap)} | {fmt(c.get('reverse_dcf_growth'))} | {fmt(c.get('base_case_growth'))} | "
          f"{fmt(c.get('owner_earnings_yield'))} | {c.get('multiple_view') or 'n/a'} | {c.get('cash_flow_view') or 'n/a'} | {agree} |")
