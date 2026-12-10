"""Ported from analyst-lab/wide.py (November 2026) for the backend analyst job.

The wider document set: what a careful analyst reads beyond the latest four.

  python wide.py 0001045810 NVDA

Adds, under docs/<cik>/: last year's annual report, the proxy statement, the
other 8-Ks since the last periodic report, the two earlier earnings calls,
insider buying and selling totalled by code from Form 4, and (given tickers)
the latest results release of competitors. Everything is fetched once.

Each document carries a "short" prefix for its note ids, a note "cap" and a
"focus" telling the reader what it is being read for.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
import re
import sys
from datetime import date, timedelta
from xml.etree import ElementTree

from . import documents
from .documents import DOCS, _sec_get, _store, _stored, html_to_text

MAX_DOC_CHARS = 700_000   # a proxy or annual report beyond this is cut; the reader sees the first part
CORE = {"annual-report": ("AR", 60, None), "quarterly-report": ("QR", 60, None),
        "results-release": ("RR", 60, None), "earnings-call": ("EC", 60, None)}
FOCUS = {
    "prior-annual-report": "This is LAST YEAR'S annual report, read so it can be compared with this year's. Note what management said then about outlook, targets, strategy, risks and competition, with the exact numbers, so a reader can see what changed and whether targets were met.",
    "proxy-statement": "This is the proxy statement. Note how executives are paid and what their pay depends on, how much stock directors and executives own, related-party dealings, board independence and anything unusual in governance.",
    "current-reports": "These are the company's 8-K reports since its last periodic report, each under its own heading. Note each event: debt raised or repaid, acquisitions and disposals, executive and director changes, agreements, impairments and anything else material, with dates and amounts.",
    "earlier-earnings-call": "This is an EARLIER earnings call. Note the guidance, targets and promises management gave, with exact numbers and dates, so they can be checked against what happened later; and the concerns analysts raised.",
    "competitor-results": "This is a COMPETITOR's results release, not the company under analysis. Note the competitor's growth, margins, guidance, and anything it says about demand, pricing, market share or the market both companies sell into.",
}


def _rows(recent: dict) -> list[dict]:
    keys = ("form", "accessionNumber", "filingDate", "reportDate", "primaryDocument", "items")
    return [{k: recent[k][i] for k in keys} for i in range(len(recent["form"]))]


def _submissions(cik: str) -> list[dict]:
    return _rows(json.loads(_sec_get(f"https://data.sec.gov/submissions/CIK{cik}.json"))["filings"]["recent"])


def _base(cik: str, accession: str) -> str:
    return f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}"


def _page(url: str) -> str:
    return html_to_text(_sec_get(url).decode("utf-8", "replace"))


def _exhibits(cik: str, row: dict) -> list[str]:
    index = json.loads(_sec_get(_base(cik, row["accessionNumber"]) + "/index.json"))["directory"]["item"]
    names = [item["name"] for item in index if item["name"].lower().endswith((".htm", ".html"))]
    return [n for n in names if n != row["primaryDocument"] and "index" not in n.lower()]


def _with(meta: dict, short: str, kind: str, cap: int) -> dict:
    return {**meta, "short": short, "cap": cap, "focus": FOCUS.get(kind)}


def _simple(cik: str, kind: str, row: dict, short: str, cap: int, extra: dict | None = None) -> dict:
    doc_id = f'{kind}-{row["accessionNumber"]}'
    meta = _stored(cik, doc_id)
    if not meta:
        source = f'{_base(cik, row["accessionNumber"])}/{row["primaryDocument"]}'
        meta = _store(cik, doc_id, {"kind": kind, "form": row["form"], "filed": row["filingDate"], "period": row["reportDate"],
                                    "source": source, "publisher": "SEC", **(extra or {})}, _page(source)[:MAX_DOC_CHARS])
    return _with(meta, short, kind, cap)


def prior_annual_report(cik: str, rows: list[dict]) -> dict | None:
    """The second most recent 10-K (id prefix PA, 30-note cap), fetched once; None if there is only one."""
    annual = [r for r in rows if r["form"] == "10-K"]
    return _simple(cik, "prior-annual-report", annual[1], "PA", 30) if len(annual) > 1 else None


def proxy_statement(cik: str, rows: list[dict]) -> dict | None:
    """The most recent DEF 14A in `rows` (id prefix PX, 25-note cap), fetched once; None if there is none."""
    row = next((r for r in rows if r["form"] == "DEF 14A"), None)
    return _simple(cik, "proxy-statement", row, "PX", 25) if row else None


def current_reports(cik: str, rows: list[dict]) -> dict | None:
    """Every 8-K other than a results release filed since the last 10-K or 10-Q, as one document."""
    periodic = next((r for r in rows if r["form"] in ("10-K", "10-Q")), None)
    if not periodic:
        return None
    since = periodic["filingDate"]
    picked = [r for r in rows if r["form"] == "8-K" and r["filingDate"] >= since and "2.02" not in (r["items"] or "")][:8]
    if not picked:
        return None
    doc_id = f'current-reports-{picked[0]["accessionNumber"]}'
    meta = _stored(cik, doc_id)
    if not meta:
        parts = []
        for row in reversed(picked):
            base = _base(cik, row["accessionNumber"])
            text = _page(f'{base}/{row["primaryDocument"]}')
            for name in [n for n in _exhibits(cik, row) if "99" in n or "ex" in n.lower()][:2]:
                text += "\n" + _page(f"{base}/{name}")[:60_000]
            parts.append(f'8-K FILED {row["filingDate"]}, ITEMS {row["items"]}\n{text[:120_000]}')
        meta = _store(cik, doc_id, {"kind": "current-reports", "form": "8-K", "filed": picked[0]["filingDate"], "period": f"since {since}",
                                    "source": f"{len(picked)} reports on sec.gov", "publisher": "SEC", "reports": len(picked)}, "\n\n".join(parts))
    return _with(meta, "CU", "current-reports", 25)


def earlier_calls(cik: str, ticker: str, latest_label: str) -> list[dict]:
    """The two calls before the latest one, by stepping the quarter label back."""
    import os
    from urllib import error, parse, request
    key = os.environ.get("ALPHAVANTAGE_API_KEY", "").strip()
    year, quarter = int(latest_label[:4]), int(latest_label[-1])
    out = []
    for step in (1, 2):
        q, y = quarter - step, year
        if q < 1:
            q, y = q + 4, y - 1
        label = f"{y}Q{q}"
        doc_id = f"earnings-call-{ticker}-{label}"
        meta = _stored(cik, doc_id)
        if not meta and key:
            query = parse.urlencode({"function": "EARNINGS_CALL_TRANSCRIPT", "symbol": ticker, "quarter": label, "apikey": key})
            try:
                with request.urlopen("https://www.alphavantage.co/query?" + query, timeout=60) as resp:
                    turns = json.loads(resp.read()).get("transcript") or []
            except (error.URLError, ValueError):
                turns = []
            documents.time.sleep(1.2)
            if turns:
                text = "\n".join(f'{t.get("speaker", "?")} ({t.get("title", "")}): {t.get("content", "")}' for t in turns)
                meta = _store(cik, doc_id, {"kind": "earlier-earnings-call", "form": "transcript", "filed": None, "period": label,
                                            "source": "Alpha Vantage EARNINGS_CALL_TRANSCRIPT", "publisher": "Alpha Vantage"}, text)
        if meta:
            out.append(_with({**meta, "kind": "earlier-earnings-call"}, f"E{step + 1}", "earlier-earnings-call", 25))
    return out


def _number(node, path: str) -> float | None:
    found = node.find(path)
    try:
        return float(found.text) if found is not None and found.text else None
    except ValueError:
        return None


def insider_trades(cik: str, rows: list[dict], today: str, days: int = 180, limit: int = 80) -> dict:
    """Open-market purchases and sales by officers and directors, totalled by code from Form 4.

    Only transaction codes P (open-market purchase) and S (open-market sale) are
    counted. Grants, option exercises, gifts and shares withheld for tax are not
    a view on the stock and are left out.
    """
    path = DOCS / cik / f"insider-trades-{today}.json"
    if path.exists():
        return json.loads(path.read_text())
    since = (date.fromisoformat(today) - timedelta(days=days)).isoformat()
    forms = [r for r in rows if r["form"] == "4" and r["filingDate"] >= since][:limit]
    people, bought, sold, buys, sells, unread = {}, 0.0, 0.0, 0, 0, 0
    for row in forms:
        name = re.sub(r"^xsl[^/]+/", "", row["primaryDocument"])
        try:
            root = ElementTree.fromstring(_sec_get(f'{_base(cik, row["accessionNumber"])}/{name}'))
        except Exception:   # a malformed or missing filing is counted, never guessed at
            unread += 1
            continue
        owner = (root.findtext(".//reportingOwner/reportingOwnerId/rptOwnerName") or "unknown").strip()
        title = (root.findtext(".//reportingOwner/reportingOwnerRelationship/officerTitle") or
                 ("Director" if root.findtext(".//reportingOwner/reportingOwnerRelationship/isDirector") in ("1", "true") else "")).strip()
        for trade in root.findall(".//nonDerivativeTable/nonDerivativeTransaction"):
            code = trade.findtext("transactionCoding/transactionCode")
            shares = _number(trade, "transactionAmounts/transactionShares/value")
            price = _number(trade, "transactionAmounts/transactionPricePerShare/value")
            if code not in ("P", "S") or not shares or not price:
                continue
            person = people.setdefault(owner, {"name": owner, "role": title, "bought_usd": 0.0, "sold_usd": 0.0})
            if code == "P":
                bought += shares * price
                buys += 1
                person["bought_usd"] += shares * price
            else:
                sold += shares * price
                sells += 1
                person["sold_usd"] += shares * price
    ranked = sorted(people.values(), key=lambda p: -(p["bought_usd"] + p["sold_usd"]))[:8]
    out = {
        "what_this_is": "Open-market purchases and sales of the company's stock by its officers and directors, totalled by code from SEC Form 4 filings. Grants, option exercises, gifts and shares withheld for tax are left out. Many sales are made under plans set up in advance, so sales say less than purchases do.",
        "from": since, "to": today, "form_4_filings_read": len(forms) - unread, "form_4_filings_unreadable": unread,
        "open_market_purchases": buys, "purchases_usd": round(bought), "open_market_sales": sells, "sales_usd": round(sold),
        "people_buying": sum(p["bought_usd"] > 0 for p in people.values()), "people_selling": sum(p["sold_usd"] > 0 for p in people.values()),
        "largest": [{**p, "bought_usd": round(p["bought_usd"]), "sold_usd": round(p["sold_usd"])} for p in ranked],
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(out, indent=1))
    return out


_TICKERS = None


def cik_of(ticker: str) -> tuple[str, str] | None:
    """The SEC's own ticker list; None for a company that does not file with the SEC under this ticker."""
    global _TICKERS
    if _TICKERS is None:
        cache = DOCS / "company_tickers.json"
        if not cache.exists():
            DOCS.mkdir(exist_ok=True)
            cache.write_bytes(_sec_get("https://www.sec.gov/files/company_tickers.json"))
        _TICKERS = {row["ticker"].upper(): (f'{row["cik_str"]:010d}', row["title"]) for row in json.loads(cache.read_text()).values()}
    return _TICKERS.get(str(ticker or "").upper().strip())


def competitor_results(cik: str, competitors: list[dict], limit: int = 2) -> list[dict]:
    """The latest results release of up to `limit` competitors that file 8-Ks with the SEC.

    Stored under the analysed company's folder so its notes and quotes are checked like any other.
    """
    out, seen = [], {cik}
    for comp in competitors:
        found = cik_of(comp.get("ticker"))
        if not found or found[0] in seen or len(out) >= limit:
            continue
        other, title = found
        seen.add(other)
        row = next((r for r in _submissions(other) if r["form"] == "8-K" and "2.02" in (r["items"] or "")), None)
        if not row:
            continue
        doc_id = f'competitor-results-{row["accessionNumber"]}'
        meta = _stored(cik, doc_id)
        if not meta:
            base = _base(other, row["accessionNumber"])
            names = _exhibits(other, row) or [row["primaryDocument"]]
            text = "\n\n".join(_page(f"{base}/{n}") for n in names[:2])[:300_000]
            meta = _store(cik, doc_id, {"kind": "competitor-results", "form": "8-K", "filed": row["filingDate"], "period": row["reportDate"],
                                        "source": f"{base}/{names[0]}", "publisher": "SEC", "about": title, "about_ticker": comp["ticker"].upper()}, text)
        out.append(_with(meta, f"C{len(out) + 1}", "competitor-results", 20))
    return out


def fetch(cik: str, ticker: str, core: list[dict], today: str, competitors: list[dict]) -> tuple[list[dict], dict]:
    """The core four tagged for the reader, plus the wider set, plus the insider totals."""
    rows = _submissions(cik)
    docs = [_with(d, CORE[d["kind"]][0], d["kind"], CORE[d["kind"]][1]) for d in core]
    call = next((d for d in core if d["kind"] == "earnings-call"), None)
    extra = [prior_annual_report(cik, rows), proxy_statement(cik, rows), current_reports(cik, rows)]
    extra += earlier_calls(cik, ticker, call["period"]) if call else []
    extra += competitor_results(cik, competitors)
    return docs + [d for d in extra if d], insider_trades(cik, rows, today)


if __name__ == "__main__":
    cik, ticker = sys.argv[1], sys.argv[2]
    comps = [{"ticker": t} for t in sys.argv[3:]]
    docs, insiders = fetch(cik, ticker, documents.fetch_all(cik, ticker), date.today().isoformat(), comps)
    for d in docs:
        print(f'{d["short"]:3} {d["kind"]:22} {str(d.get("period")):22} {d["approx_tokens"]:>8,} tokens  {d.get("about", "")}')
    print({k: insiders[k] for k in ("form_4_filings_read", "form_4_filings_unreadable", "open_market_purchases", "purchases_usd", "open_market_sales", "sales_usd")})
