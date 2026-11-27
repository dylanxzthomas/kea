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
sys.path.insert(0, str(LAB.parent))

from backend.analyst import conviction, ratings, value_model  # noqa: E402

import convictioncheck  # noqa: E402

SOURCE = LAB / "memos-v4"
# The wider-evidence run, adopted November 26, 2026. memos-v1 and memos-v3 hold the earlier four-document memos.
MEMO_FILES = [SOURCE / "NVDA.json", SOURCE / "RIVN.json", SOURCE / "WING.json"]
KIND = {"annual-report": "Annual report", "quarterly-report": "Quarterly report",
        "results-release": "Results release", "earnings-call": "Earnings call",
        "prior-annual-report": "Last year's annual report", "proxy-statement": "Proxy statement",
        "current-reports": "8-K reports since the last periodic report", "earlier-earnings-call": "Earlier earnings call",
        "competitor-results": "Competitor results release"}


def kind_of(doc: dict) -> str:
    """The document's name for a reader; a competitor's release names the competitor."""
    return f'{doc["about"].title()} results release (competitor)' if doc.get("about") else KIND[doc["kind"]]


def _ids(node) -> list[str]:
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            out += [str(v) for v in value] if key == "citations" and isinstance(value, list) else _ids(value)
    elif isinstance(node, list):
        for value in node:
            out += _ids(value)
    return out


def ranking(current: dict | None = None) -> dict:
    """Rank label and position for every company in the sensitivity check, by implied return minus required return.
    `current` replaces a company's stored gap with the one from its latest memo."""
    rows = {r["name"]: r["implied_gap"] for r in json.loads((LAB / "sensitivity-result.json").read_text())["rows"]}
    rows.update({name: gap for name, gap in (current or {}).items() if name in rows})
    labels = conviction.relative_labels(rows)
    order = sorted(rows, key=lambda name: -rows[name])
    return {name: {"label": labels[name], "rank": order.index(name) + 1, "ranked_among": len(order)} for name in rows}


def contract(record: dict, ranks: dict) -> dict:
    final, calc, memo = record["final"], record["calculated"], record["final"]["memo"]
    stated_cases = [{k: c[k] for k in ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years")} for c in calc["cases"]]
    fresh = ratings.evaluate({"earnings_basis": "reported", "cases": stated_cases}, share_price=record["share_price"]["usd"],
                             required_return=calc["required_return"], reported_earnings_per_share=calc["earnings_per_share_used"], revenue_per_share=None)
    offers, place = fresh["price_that_offers"], ranks[record["company"]]
    firmness = convictioncheck.level(calc, record["lead"].get("calculated_by_code"), len(record["checks"]["2_figures"]["problems"]))
    multiple = record["share_price"]["usd"] / calc["earnings_per_share_used"]
    docs = {d["doc_id"]: d for d in record["documents"]}
    stated = {c["name"]: c for c in final["scenarios"]["cases"]}
    cited = list(dict.fromkeys(_ids(memo) + _ids(final["scenarios"])))
    sources = []
    for cid in cited:
        if cid in record["sources"]["notes"]:
            note = record["sources"]["notes"][cid]
            doc = docs[note["doc"]]
            sources.append({"id": cid, "kind": "document", "document": kind_of(doc), "period": doc.get("period"),
                            "filed": doc.get("filed"), "quote": note["quote"]})
        elif cid in record["sources"]["news"]:
            item = record["sources"]["news"][cid]
            sources.append({"id": cid, "kind": "news", "claim": item["claim"], "corroboration": item["corroboration"], "urls": item["urls"]})
    return {
        "ticker": record["ticker"], "company": record["company"], "written_on": record["written_on"],
        "share_price": record["share_price"]["usd"], "price_date": record["share_price"]["close_date"],
        "label": place["label"], "rank": place["rank"], "ranked_among": place["ranked_among"],
        "conviction": firmness["level"], "conviction_failed_checks": firmness["failed"],
        "implied_annual_return": fresh["implied_annual_return"], "required_return": calc["required_return"],
        "buy_below": offers["required_return_plus_two_points"], "priced_about_right_at": offers["required_return"],
        "avoid_above": offers["required_return_minus_two_points"],
        "target_prices": [{"target": target, "price": price} for target, price in sorted(offers["investor_targets"].items())],
        "holding_periods": [{"years": int(key.split("_")[0]), "expected_annual_return": value["expected_annual_return"]}
                            for key, value in calc["by_holding_period"].items()],
        "earnings_basis": calc["earnings_basis"], "earnings_per_share_used": calc["earnings_per_share_used"],
        "what_the_price_assumes": memo["what_the_price_assumes"],
        "reasons": [{"text": r["reason"], "citations": r.get("citations") or []} for r in memo["reasons"]],
        "risks": [{"text": r["risk"], "citations": r.get("citations") or []} for r in memo["risks"]],
        "change_conditions": [{"condition": c["condition"], "measure": c["measure"], "threshold": c["threshold"], "check_by": c["check_by"],
                               "reported_in": c.get("where_it_will_be_reported")} for c in memo["change_conditions"]],
        "cases": [{"name": c["name"], "weight": c["weight"], "earnings_growth": c["earnings_growth"],
                   "return_on_new_investment": c["return_on_new_investment"], "advantage_years": c["advantage_years"],
                   "implied_return": value_model.implied_return(multiple, [(1, c["earnings_growth"], c["return_on_new_investment"], c["advantage_years"])]),
                   "revenue": stated[c["name"]]["build"].get("revenue"), "margin": stated[c["name"]]["build"].get("margin"),
                   "share_count": stated[c["name"]]["build"].get("share_count"),
                   "arithmetic": stated[c["name"]]["build"].get("how_this_gives_the_earnings_growth"),
                   "citations": stated[c["name"]].get("citations") or []} for c in calc["cases"]],
        "competitors": {"text": memo["competitors"]["summary"], "citations": memo["competitors"].get("citations") or []},
        "consensus": {"view": memo["versus_consensus"].get("consensus_view"), "differs": memo["versus_consensus"]["differs"],
                      "how": memo["versus_consensus"]["how"], "citations": memo["versus_consensus"].get("citations") or []},
        "single_source_claims": memo.get("single_source_claims") or [],
        "sources": sources,
        "documents_read": [{"kind": kind_of(d), "period": d.get("period"), "filed": d.get("filed"), "notes": d["notes_kept"]} for d in record["documents"]],
        "checks": {"quotes_checked": record["checks"]["1_quotes"]["checked"], "figures_checked": record["checks"]["2_figures"]["total"],
                   "citations": record["checks"]["3_sources"]["citations"]},
    }


def main() -> None:
    out = SOURCE / "contract"
    out.mkdir(exist_ok=True)
    records = [json.loads(path.read_text()) for path in MEMO_FILES]
    gaps = {}
    for record in records:
        calc = convictioncheck.fresh(record["calculated"])
        gaps[record["company"]] = round(calc["implied_annual_return"] - record["calculated"]["required_return"], 4)
    memos, ranks = [], ranking(gaps)
    for path, record in zip(MEMO_FILES, records):
        shaped = contract(record, ranks)
        (out / path.name).write_text(json.dumps(shaped, indent=1))
        memos.append(shaped)
        print(path.stem, shaped["label"], f'{shaped["rank"]} of {shaped["ranked_among"]}', "implied", shaped["implied_annual_return"],
              "buy below", shaped["buy_below"], "fair", shaped["priced_about_right_at"], "avoid above", shaped["avoid_above"],
              [(c["name"], c["implied_return"]) for c in shaped["cases"]])
    if len(sys.argv) > 1:
        body = ",\n".join(f'        #"""\n{json.dumps(m, indent=1)}\n"""#' for m in memos)
        Path(sys.argv[1]).write_text(
            "#if DEBUG\nimport Foundation\n\n"
            "/// Three memos written by the analyst test harness on November 26, 2026, from the wider document set, in the proposed contract shape.\n"
            "/// Test output on a privately sourced closing price: shown only in Debug previews, always labeled, never as published research.\n"
            "/// Generated by analyst-lab/memo_export.py on the analyst branch; do not edit by hand.\n"
            "enum AnalystMemoFixtures {\n    static let json: [String] = [\n" + body + "\n    ]\n\n"
            "    static var memos: [AnalystMemo] {\n        json.compactMap { try? ResearchJSON.decoder.decode(AnalystMemo.self, from: Data($0.utf8)) }\n    }\n}\n#endif\n")
        print("wrote", sys.argv[1])


if __name__ == "__main__":
    main()
