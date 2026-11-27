"""Turn a stored test memo into the shape proposed for the app contract.

  python memo_export.py                 # writes memos-v1/contract/<ticker>.json
  python memo_export.py <swift-file>    # also writes a debug-only Swift fixture

The contract shape carries only what a reader sees: the call, the memo, the
cases with their builds, and the sources actually cited.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

LAB = Path(__file__).resolve().parent
SOURCE = LAB / "memos-v1"
KIND = {"annual-report": "Annual report", "quarterly-report": "Quarterly report",
        "results-release": "Results release", "earnings-call": "Earnings call"}


def _ids(node) -> list[str]:
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            out += [str(v) for v in value] if key == "citations" and isinstance(value, list) else _ids(value)
    elif isinstance(node, list):
        for value in node:
            out += _ids(value)
    return out


def contract(record: dict) -> dict:
    final, calc, memo = record["final"], record["calculated"], record["final"]["memo"]
    docs = {d["doc_id"]: d for d in record["documents"]}
    stated = {c["name"]: c for c in final["scenarios"]["cases"]}
    cited = list(dict.fromkeys(_ids(memo) + _ids(final["scenarios"])))
    sources = []
    for cid in cited:
        if cid in record["sources"]["notes"]:
            note = record["sources"]["notes"][cid]
            doc = docs[note["doc"]]
            sources.append({"id": cid, "kind": "document", "document": KIND[doc["kind"]], "period": doc.get("period"),
                            "filed": doc.get("filed"), "quote": note["quote"]})
        elif cid in record["sources"]["news"]:
            item = record["sources"]["news"][cid]
            sources.append({"id": cid, "kind": "news", "claim": item["claim"], "corroboration": item["corroboration"], "urls": item["urls"]})
    levels = calc["price_levels_for_a_three_year_hold"]
    return {
        "ticker": record["ticker"], "company": record["company"], "written_on": record["written_on"],
        "share_price": record["share_price"]["usd"], "price_date": record["share_price"]["close_date"],
        "rating": calc["rating"], "conviction": record["conviction"]["level"], "conviction_failed_checks": record["conviction"]["failed"],
        "required_return": calc["required_return"], "headline_holding_years": calc["rating_horizon_years"],
        "holding_periods": [{"years": int(key.split("_")[0]), "expected_annual_return": value["expected_annual_return"], "rating": value["rating"],
                             "targets": [{"target": int(k[:-3]) / 100, "clears": v} for k, v in value["clears_investor_hurdle"].items()]}
                            for key, value in calc["by_holding_period"].items()],
        "buy_below": levels["buy_below"], "priced_about_right_at": levels["priced_about_right_at"], "avoid_above": levels["avoid_above"],
        "earnings_basis": calc["earnings_basis"], "earnings_per_share_used": calc["earnings_per_share_used"],
        "what_the_price_assumes": memo["what_the_price_assumes"],
        "reasons": [{"text": r["reason"], "citations": r.get("citations") or []} for r in memo["reasons"]],
        "risks": [{"text": r["risk"], "citations": r.get("citations") or []} for r in memo["risks"]],
        "change_conditions": [{"condition": c["condition"], "measure": c["measure"], "threshold": c["threshold"], "check_by": c["check_by"],
                               "reported_in": c.get("where_it_will_be_reported")} for c in memo["change_conditions"]],
        "cases": [{"name": c["name"], "weight": c["weight"], "earnings_growth": c["earnings_growth"],
                   "return_on_new_investment": c["return_on_new_investment"], "advantage_years": c["advantage_years"],
                   "annual_return": c["annual_return"],
                   "revenue": stated[c["name"]]["build"].get("revenue"), "margin": stated[c["name"]]["build"].get("margin"),
                   "share_count": stated[c["name"]]["build"].get("share_count"),
                   "arithmetic": stated[c["name"]]["build"].get("how_this_gives_the_earnings_growth"),
                   "citations": stated[c["name"]].get("citations") or []} for c in calc["cases"]],
        "competitors": {"text": memo["competitors"]["summary"], "citations": memo["competitors"].get("citations") or []},
        "consensus": {"view": memo["versus_consensus"].get("consensus_view"), "differs": memo["versus_consensus"]["differs"],
                      "how": memo["versus_consensus"]["how"], "citations": memo["versus_consensus"].get("citations") or []},
        "single_source_claims": memo.get("single_source_claims") or [],
        "sources": sources,
        "documents_read": [{"kind": KIND[d["kind"]], "period": d.get("period"), "filed": d.get("filed"), "notes": d["notes_kept"]} for d in record["documents"]],
        "checks": {"quotes_checked": record["checks"]["1_quotes"]["checked"], "figures_checked": record["checks"]["2_figures"]["total"],
                   "citations": record["checks"]["3_sources"]["citations"]},
    }


def main() -> None:
    out = SOURCE / "contract"
    out.mkdir(exist_ok=True)
    memos = []
    for path in sorted(SOURCE.glob("*.json")):
        shaped = contract(json.loads(path.read_text()))
        (out / path.name).write_text(json.dumps(shaped, indent=1))
        memos.append(shaped)
        print(path.stem, len(json.dumps(shaped)), "characters,", len(shaped["sources"]), "sources")
    if len(sys.argv) > 1:
        body = ",\n".join(f'        #"""\n{json.dumps(m, indent=1)}\n"""#' for m in memos)
        Path(sys.argv[1]).write_text(
            "#if DEBUG\nimport Foundation\n\n"
            "/// Three memos written by the analyst test harness on November 26, 2026, in the proposed contract shape.\n"
            "/// Test output on a privately sourced closing price: shown only in Debug previews, always labeled, never as published research.\n"
            "/// Generated by analyst-lab/memo_export.py on the analyst branch; do not edit by hand.\n"
            "enum AnalystMemoFixtures {\n    static let json: [String] = [\n" + body + "\n    ]\n\n"
            "    static var memos: [AnalystMemo] {\n        json.compactMap { try? ResearchJSON.decoder.decode(AnalystMemo.self, from: Data($0.utf8)) }\n    }\n}\n#endif\n")
        print("wrote", sys.argv[1])


if __name__ == "__main__":
    main()
