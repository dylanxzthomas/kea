"""Score the wider-evidence run against the conditions fixed in docs/ANALYST-BUILD-PLAN.md.

  python widescore.py            # reads memos-v4, compares with memos-v1 (and memos-v3 for Nvidia)
"""
from __future__ import annotations

import json
from pathlib import Path

import convictioncheck
import news as news_step

LAB = Path(__file__).resolve().parent
NEW = ("PA", "PX", "CU", "E2", "E3", "C1", "C2")
TICKERS = ("NVDA", "WING", "RIVN")


def prefix(cid: str) -> str:
    return str(cid).split("-")[0]


def load(folder: str, ticker: str) -> dict | None:
    path = LAB / folder / f"{ticker}.json"
    return json.loads(path.read_text()) if path.exists() else None


def score() -> dict:
    out = {}
    for ticker in TICKERS:
        new = load("memos-v4", ticker)
        if not new:
            continue
        before = load("memos-v3", ticker) or load("memos-v1", ticker)
        memo = new["final"]["memo"]
        topics = new["news_summary"]["by_topic"]
        missing = [t for t in news_step.TOPICS if not topics.get(t)]
        competitor_docs = [d["short"] for d in new["documents"] if d["kind"] == "competitor-results"]
        competitor_cited = sorted({prefix(c) for c in memo["competitors"].get("citations") or []} & set(competitor_docs))
        argued = [c for key in ("reasons", "risks", "change_conditions") for item in memo.get(key) or [] for c in (item.get("citations") or [])]
        new_in_argument = sorted({c for c in argued if prefix(c) in NEW})
        everywhere = json.dumps(new["final"])
        used_anywhere = {p: everywhere.count(f'"{p}-') for p in NEW}
        single = lambda r: len((r["final"]["memo"].get("single_source_claims")) or [])
        calc = lambda r: {**r["calculated"], "implied_annual_return": convictioncheck.fresh(r["calculated"])["implied_annual_return"]}
        out[ticker] = {
            "1_checks_pass": {k: v["pass"] for k, v in new["checks"].items()},
            "2_topics_missing": missing,
            "3_competitor_documents": competitor_docs, "3_cited_in_competitor_section": competitor_cited,
            "4_new_documents_cited_in_reasons_or_risks": new_in_argument,
            "citations_to_new_documents_anywhere": used_anywhere,
            "insider_trades_mentioned": "insider" in everywhere.lower(),
            "news_items": {"before": before["news_summary"]["items"], "after": new["news_summary"]["items"]},
            "news_corroborated": {"before": before["news_summary"]["corroborated"], "after": new["news_summary"]["corroborated"]},
            "single_source_claims_relied_on": {"before": single(before), "after": single(new)},
            "implied_return": {"before": calc(before).get("implied_annual_return"), "after": calc(new).get("implied_annual_return")},
            "required_return": calc(new).get("required_return"),
            "conviction": {"before": (before["conviction"] or {}).get("level"), "after": (new["conviction"] or {}).get("level")},
            "documents": len(new["documents"]), "notes": sum(d["notes_kept"] for d in new["documents"]),
            "cost_usd": {"before": before["cost_usd"]["total"], "after": new["cost_usd"]},
            "compared_with": before["setup"],
        }
    passed = {
        "1": all(all(v["1_checks_pass"].values()) for v in out.values()),
        "2": all(not v["2_topics_missing"] for v in out.values()),
        "3": all(bool(v["3_cited_in_competitor_section"]) for v in out.values() if v["3_competitor_documents"]),
        "4": sum(bool(v["4_new_documents_cited_in_reasons_or_risks"]) for v in out.values()) >= 2,
    }
    return {"companies": out, "conditions_passed": passed, "complete": len(out) == len(TICKERS)}


if __name__ == "__main__":
    result = score()
    (LAB / "wide-result.json").write_text(json.dumps(result, indent=1))
    print(json.dumps(result, indent=1))
