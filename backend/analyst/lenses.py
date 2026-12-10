"""Strategy lenses: fixed, published rule sets that re-read Kea's universe through one investing style.

A lens never changes a memo. It reads evidence Kea already holds (the prepared evidence files and
any evidence built on demand, no new SEC calls) and the desk's published calls at today's re-priced
values, and says which companies pass and which miss by exactly one rule, with the figures.

Lenses (docs/ANALYST-EXTENSIONS.md, item 2):
- quality_compounder: return on invested capital above 15% in at least 5 of the last 7 fiscal years,
  net debt under 2x EBITDA, revenue growth positive in at least 4 of the last 5 years.
- deep_value: published calls priced to return at least 3 points above the required return, or
  trading below the buy-below price.
- dividend_growth: dividends per share up in every year of the available history (up to ten), and
  dividends under 70% of free cash flow.

ROIC is computed, not read: operating income after tax (effective rate from income tax over pre-tax
income, net income plus tax, clamped to 0-35%, 21% when undefined) over invested capital (equity plus
debt minus cash and short-term investments). A year whose invested capital is zero or negative while
operating income is positive is counted as above the bar and labelled; buybacks make capital negative.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
import threading
from datetime import datetime, timezone
from pathlib import Path

ROIC_BAR = 0.15
ROIC_YEARS, ROIC_NEEDED = 7, 5
LEVERAGE_CAP = 2.0
GROWTH_YEARS, GROWTH_NEEDED = 5, 4
VALUE_GAP = 0.03
VALUE_NEAR_GAP = 0.015
VALUE_NEAR_PRICE = 1.05
DIVIDEND_YEARS = 10
DIVIDEND_MIN_YEARS = 5
PAYOUT_CAP = 0.70

TITLES = {
    "quality_compounder": ("Quality compounders",
                           "Return on invested capital above 15% in at least 5 of the last 7 years (after-tax operating income "
                           "over equity plus debt minus cash), net debt under 2 times EBITDA, and revenue growing in at least 4 "
                           "of the last 5 years."),
    "deep_value": ("Deep value",
                   "Companies I've analyzed that are priced to return at least 3 points a year more than I require, "
                   "or that trade below my buy-below price."),
    "dividend_growth": ("Dividend growers",
                        "Dividends per share raised every year of the available history (up to ten years), and paid "
                        "with less than 70% of free cash flow."),
}


def _num(value):
    return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else None


def _numbers(figures: dict) -> dict:
    """The app decodes figures as name -> number: drop anything missing or non-numeric."""
    return {k: float(v) for k, v in figures.items() if isinstance(v, (int, float)) and not isinstance(v, bool)
            and v == v and v not in (float("inf"), float("-inf"))}


def _pct(value: float) -> str:
    return f"{value * 100:.1f}%"


# ---- quality compounder ----------------------------------------------------

def roic_by_year(annual: list[dict]) -> list[dict]:
    """[{year, roic (fraction or None), note}] oldest first, one per fiscal year with operating income."""
    out = []
    for row in annual:
        oi, tax, ni = _num(row.get("operating_income")), _num(row.get("income_tax")), _num(row.get("net_income"))
        if oi is None:
            continue
        pretax = (ni + tax) if (ni is not None and tax is not None) else None
        rate = tax / pretax if (tax is not None and pretax and pretax > 0) else 0.21
        rate = min(max(rate, 0.0), 0.35)
        equity = _num(row.get("equity"))
        if _num(row.get("long_term_debt")) is None and _num(row.get("current_debt")) is None:
            # Neither standard debt tag filed: capital can't be measured (finance arms, utilities, some lenders).
            out.append({"year": str(row.get("fiscal_year_end") or "")[:4], "roic": None, "note": "debt not filed in standard tags"})
            continue
        debt = (_num(row.get("long_term_debt")) or 0.0) + (_num(row.get("current_debt")) or 0.0)
        cash = (_num(row.get("cash")) or 0.0) + (_num(row.get("short_term_investments")) or 0.0)
        year = str(row.get("fiscal_year_end") or "")[:4]
        if equity is None:
            out.append({"year": year, "roic": None, "note": "equity not filed"})
            continue
        capital = equity + debt - cash
        if capital <= 0:
            out.append({"year": year, "roic": None if oi <= 0 else float("inf"),
                        "note": "invested capital zero or negative" + (" with positive operating income" if oi > 0 else "")})
            continue
        out.append({"year": year, "roic": oi * (1 - rate) / capital, "note": None})
    return out


def net_debt_to_ebitda(latest: dict):
    """(ratio or None, net_debt, ebitda). Net cash gives a ratio of 0 or below."""
    oi, da = _num(latest.get("operating_income")), _num(latest.get("depreciation_and_amortization"))
    if oi is None or (_num(latest.get("long_term_debt")) is None and _num(latest.get("current_debt")) is None):
        return None, None, None
    debt = (_num(latest.get("long_term_debt")) or 0.0) + (_num(latest.get("current_debt")) or 0.0)
    cash = (_num(latest.get("cash")) or 0.0) + (_num(latest.get("short_term_investments")) or 0.0)
    net_debt, ebitda = debt - cash, oi + (da or 0.0)
    if net_debt <= 0:
        return net_debt / ebitda if ebitda > 0 else 0.0, net_debt, ebitda
    if ebitda <= 0:
        return None, net_debt, ebitda
    return net_debt / ebitda, net_debt, ebitda


def quality(evidence: dict) -> dict | None:
    """Score the quality_compounder rules (roic, leverage, growth) for one evidence file.

    Returns the failed rule names, display figures and the counts the reason text needs, or None when
    the file has no annual figures.
    """
    annual = sorted(evidence.get("annual_figures") or [], key=lambda r: str(r.get("fiscal_year_end")))
    ratios = sorted(evidence.get("annual_ratios_calculated_by_code") or [], key=lambda r: str(r.get("fiscal_year_end")))
    if not annual:
        return None
    roic = roic_by_year(annual)[-ROIC_YEARS:]
    measured = [r for r in roic if r["roic"] is not None]
    above = [r for r in measured if r["roic"] > ROIC_BAR]
    rule_roic = len(measured) >= ROIC_NEEDED and len(above) >= ROIC_NEEDED
    leverage, net_debt, ebitda = net_debt_to_ebitda(annual[-1])
    rule_leverage = leverage is not None and leverage < LEVERAGE_CAP
    growth = [_num(r.get("revenue_growth")) for r in ratios][-GROWTH_YEARS:]
    growth = [g for g in growth if g is not None]
    up = sum(1 for g in growth if g > 0)
    rule_growth = len(growth) >= GROWTH_NEEDED and up >= GROWTH_NEEDED
    finite = [r["roic"] for r in measured if r["roic"] != float("inf")]
    figures = _numbers({
        "years_roic_above_15pct": len(above),
        "years_roic_counted": len(roic),
        "median_roic": round(sorted(finite)[len(finite) // 2], 4) if finite else None,
        "negative_capital_years": sum(1 for r in roic if r["roic"] == float("inf")),
        "net_debt_to_ebitda": None if leverage is None else round(leverage, 2),
        "net_debt": net_debt,
        "ebitda": ebitda,
        "revenue_growth_years_up": up,
        "revenue_growth_years_counted": len(growth),
    })
    failed = [name for name, ok in (("roic", rule_roic), ("leverage", rule_leverage), ("growth", rule_growth)) if not ok]
    debt_missing = _num(annual[-1].get("long_term_debt")) is None and _num(annual[-1].get("current_debt")) is None
    return {"failed": failed, "figures": figures, "roic_above": len(above), "roic_years": len(roic), "debt_missing": debt_missing,
            "leverage": leverage, "up": up, "growth_years": len(growth)}


def quality_reason(name: str, q: dict) -> str:
    """One first-person sentence on why a company passes, or on the first rule it misses."""
    if not q["failed"]:
        lev = "net cash" if q["leverage"] is not None and q["leverage"] <= 0 else f"{q['leverage']:.1f}x EBITDA in net debt"
        return (f"{name} earned more than 15% on its capital in {q['roic_above']} of the last {q['roic_years']} years, "
                f"carries {lev}, and grew revenue in {q['up']} of {q['growth_years']} years.")
    miss = q["failed"][0]
    if miss == "roic":
        if q["debt_missing"]:
            return f"{name} looks strong, but its debt isn't in the standard filing tags, so I can't measure its return on capital."
        return f"{name} clears the debt and growth bars, but earned over 15% on its capital in only {q['roic_above']} of {q['roic_years']} years."
    if miss == "leverage":
        if q["leverage"] is None:
            why = "isn't in the standard filing tags" if q["debt_missing"] else "can't be compared because EBITDA is negative"
            return f"{name} has the returns and the growth, but its debt {why}, so I can't clear the leverage bar."
        return f"{name} has the returns and the growth, but its net debt is {q['leverage']:.1f}x EBITDA."
    return f"{name} has the returns and a clean balance sheet, but grew revenue in only {q['up']} of {q['growth_years']} years."


# ---- dividend growth -------------------------------------------------------

def split_adjusted_dividends(annual: list[dict]) -> list[tuple[str, float | None]]:
    """(year, dividends per share) with earlier years restated for stock splits, so a 4-for-1 split
    doesn't read as a cut. A split is a year-over-year share-count jump of at least 1.8x, rounded to
    the nearest whole ratio; per-share dividends before it are divided by that ratio."""
    rows = [(str(r.get("fiscal_year_end"))[:4], _num(r.get("dividends_per_share")),
             _num(r.get("diluted_shares")) or _num(r.get("shares_outstanding"))) for r in annual]
    factors = [1.0] * len(rows)
    for i in range(len(rows) - 1, 0, -1):
        before, after = rows[i - 1][2], rows[i][2]
        ratio = round(after / before) if before and after and after / before >= 1.8 else 1
        factors[i - 1] = factors[i] * max(ratio, 1)
    return [(year, None if dps is None else dps / factors[i]) for i, (year, dps, _) in enumerate(rows)]


def dividends(evidence: dict) -> dict | None:
    """Score the dividend_growth rules (streak, payout) on split-adjusted dividends per share.

    Only the unbroken run of consecutive fiscal years back from the latest counts (at most
    DIVIDEND_YEARS). Returns None for non-payers. Dividends paid fall back to per-share times diluted
    shares when untagged, flagged as estimated.
    """
    annual = sorted(evidence.get("annual_figures") or [], key=lambda r: str(r.get("fiscal_year_end")))
    ratios = {str(r.get("fiscal_year_end")): r for r in evidence.get("annual_ratios_calculated_by_code") or []}
    every = split_adjusted_dividends(annual)
    # Only the unbroken run of filed years back from the latest counts: a missing year is not a raise.
    series = []
    for year, dps in reversed(every):
        if dps is None or (series and (not year.isdigit() or not series[-1][0].isdigit() or int(series[-1][0]) - int(year) != 1)):
            break
        series.append((year, dps))
    series = list(reversed(series))[-DIVIDEND_YEARS:]
    if not series or all(d <= 0 for _, d in series):
        return None  # not a dividend payer: not listed under this lens
    raises = sum(1 for (_, a), (_, b) in zip(series, series[1:]) if b > a)
    steps = len(series) - 1
    rule_streak = len(series) >= DIVIDEND_MIN_YEARS and raises == steps
    latest = annual[-1]
    paid = _num(latest.get("dividends_paid"))
    estimated = False
    if paid is None:
        # Not tagged that year: dividends per share as filed times diluted shares.
        dps_filed, shares = _num(latest.get("dividends_per_share")), _num(latest.get("diluted_shares"))
        if dps_filed is not None and shares:
            paid, estimated = dps_filed * shares, True
    fcf = _num((ratios.get(str(latest.get("fiscal_year_end"))) or {}).get("free_cash_flow"))
    payout = abs(paid) / fcf if (paid is not None and fcf and fcf > 0) else None
    rule_payout = payout is not None and payout < PAYOUT_CAP
    failed = [name for name, ok in (("streak", rule_streak), ("payout", rule_payout)) if not ok]
    figures = _numbers({"years_of_history": len(series), "dividend_raises": raises, "dividend_raise_opportunities": steps,
                        "dividend_per_share_first": series[0][1], "dividend_per_share_latest": series[-1][1],
                        "first_fiscal_year": int(series[0][0]) if series[0][0].isdigit() else None,
                        "latest_fiscal_year": int(series[-1][0]) if series[-1][0].isdigit() else None,
                        "payout_of_free_cash_flow": None if payout is None else round(payout, 4),
                        "payout_estimated": 1 if estimated else 0})
    return {"failed": failed, "figures": figures, "raises": raises, "steps": steps, "years": len(series), "payout": payout,
            "paid_known": paid is not None, "fcf": fcf, "estimated": estimated,
            "first": series[0], "last": series[-1]}


def dividend_reason(name: str, d: dict) -> str:
    """One first-person sentence on why a company passes, or on the first dividend rule it misses."""
    span = f"{d['first'][0]}-{d['last'][0]}"
    short = "" if d["years"] >= DIVIDEND_YEARS else f" (only {d['years']} years of filed history)"
    if not d["failed"]:
        est = " (estimated from dividends per share)" if d["estimated"] else ""
        return (f"{name} raised its dividend every year {span}{short}, from ${d['first'][1]:.2f} to ${d['last'][1]:.2f} a share, "
                f"paying out {_pct(d['payout'])} of free cash flow{est}.")
    miss = d["failed"][0]
    if miss == "streak":
        if d["years"] < DIVIDEND_MIN_YEARS:
            return f"{name} pays a growing dividend, but I only have {d['years']} years of it on file, short of the five I need."
        return f"{name} pays well within its cash flow, but held or cut the dividend in {d['steps'] - d['raises']} of {d['steps']} years{short}."
    if d["payout"] is None:
        if not d["paid_known"]:
            return f"{name} raised its dividend every year {span}, but last year's dividends paid aren't in the filing tags, so I can't check the payout."
        if d["fcf"] is None:
            return f"{name} raised its dividend every year {span}, but free cash flow isn't measurable from its filings (common for banks), so I can't check the payout."
        return f"{name} raised its dividend every year {span}, but free cash flow wasn't positive last year, so the payout isn't covered."
    return f"{name} raised its dividend every year {span}, but paid out {_pct(d['payout'])} of free cash flow, above my 70% limit."


# ---- deep value ------------------------------------------------------------

def value(row: dict) -> dict | None:
    """Score the deep_value rule on one desk row (today's re-priced values).

    Passes on a gap of at least VALUE_GAP or a price under buy-below; returns None unless it passes or
    is near (gap of at least VALUE_NEAR_GAP, or price within 5% of buy-below).
    """
    implied, required = _num(row.get("implied_annual_return")), _num(row.get("required_return"))
    price = _num(row.get("current_price")) or _num(row.get("share_price"))
    buy = _num(row.get("buy_below"))
    if implied is None or required is None:
        return None
    gap = implied - required
    below = price is not None and buy is not None and price < buy
    passes = gap >= VALUE_GAP or below
    near = not passes and (gap >= VALUE_NEAR_GAP or (price is not None and buy is not None and price <= buy * VALUE_NEAR_PRICE))
    if not passes and not near:
        return None
    figures = _numbers({"implied_annual_return": implied, "required_return": required, "gap": round(gap, 4),
                        "price": price, "buy_below": buy})
    return {"passes": passes, "gap": gap, "below": below, "price": price, "buy": buy, "figures": figures}


def value_reason(name: str, v: dict) -> str:
    """One first-person sentence on why a company passes the deep_value lens or falls just short."""
    gap = f"{v['gap'] * 100:+.1f} points"
    if v["passes"]:
        if v["below"]:
            return f"At ${v['price']:,.2f}, {name} trades below my buy-below of ${v['buy']:,.2f}; it's priced {gap} a year against what I require."
        return f"{name} is priced to return {gap} a year more than I require for its risk."
    if v["buy"] is not None and v["price"] is not None and v["price"] <= v["buy"] * VALUE_NEAR_PRICE:
        return f"{name} is within 5% of my buy-below of ${v['buy']:,.2f} (now ${v['price']:,.2f}), but not under it yet."
    return f"{name} is priced {gap} a year above my required return, short of the 3 points this lens asks for."


# ---- assembly ---------------------------------------------------------------

def load_evidence(dirs: list[Path]) -> dict:
    """cik -> evidence. Later folders win (built-on-demand evidence is fresher than the frozen set)."""
    found = {}
    for folder in dirs:
        folder = Path(folder)
        if not folder.is_dir():
            continue
        for path in sorted(folder.glob("*.json")):
            try:
                evidence = json.loads(path.read_text())
            except (OSError, ValueError):
                continue
            cik = str((evidence.get("company") or {}).get("cik") or path.stem)
            if evidence.get("annual_figures"):
                found[cik] = evidence
    return found


def compute(desk_rows: list[dict], evidence: dict, *, generated_at: str) -> dict:
    """Build the analyst-lenses-v1 payload from desk rows and evidence by CIK.

    Quality and dividend lenses list companies that pass or miss exactly one rule; deep value reads desk
    rows only. Each entry carries the desk call when one exists; passes sort first, then by ticker.
    """
    calls = {str(r.get("cik")): r for r in desk_rows if r.get("cik")}
    calls_by_ticker = {r.get("ticker"): r for r in desk_rows}

    def call_of(row):
        if row is None:
            return None
        return {"label": row.get("label"), "implied_annual_return": row.get("implied_annual_return"),
                "required_return": row.get("required_return")}

    def entry(ticker, name, cik, passes, reason, figures, call_row):
        return {"ticker": ticker, "company": name, "cik": cik, "passes": passes, "reason": reason,
                "figures": figures, "call": call_of(call_row)}

    quality_rows, dividend_rows = [], []
    for cik, ev in evidence.items():
        company = ev.get("company") or {}
        ticker, name = company.get("ticker"), company.get("short_name") or company.get("name") or company.get("ticker")
        call_row = calls.get(cik) or calls_by_ticker.get(ticker)
        q = quality(ev)
        if q is not None and len(q["failed"]) <= 1:
            quality_rows.append(entry(ticker, name, cik, not q["failed"], quality_reason(name, q), q["figures"], call_row))
        d = dividends(ev)
        if d is not None and len(d["failed"]) <= 1:
            dividend_rows.append(entry(ticker, name, cik, not d["failed"], dividend_reason(name, d), d["figures"], call_row))

    value_rows = []
    for row in desk_rows:
        v = value(row)
        if v is not None:
            name = row.get("company") or row.get("ticker")
            value_rows.append(entry(row.get("ticker"), name, row.get("cik"), v["passes"], value_reason(name, v), v["figures"], row))

    def ordered(rows):
        return sorted(rows, key=lambda r: (not r["passes"], r["ticker"] or ""))

    lenses = []
    for key, rows in (("quality_compounder", quality_rows), ("deep_value", value_rows), ("dividend_growth", dividend_rows)):
        title, rule = TITLES[key]
        lenses.append({"key": key, "title": title, "rule": rule, "companies": ordered(rows)})
    return {"schema_version": "analyst-lenses-v1", "generated_at": generated_at, "universe": len(evidence), "lenses": lenses}


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


class Lenses:
    """Computes lenses from the desk and cached evidence, and keeps the result for a day on disk."""

    def __init__(self, state_dir: Path, *, desk, evidence_dirs: list[Path], now=_utc_now):
        self.path = Path(state_dir) / "lenses.json"
        self.desk = desk
        self.evidence_dirs = [Path(d) for d in evidence_dirs]
        self.now = now
        self._lock = threading.Lock()

    def read(self) -> dict:
        """The cached lenses.json if it was generated today (UTC date), else recompute and rewrite it.
        A failed write still returns the fresh result."""
        today = self.now()[:10]
        with self._lock:
            try:
                cached = json.loads(self.path.read_text())
                if str(cached.get("generated_at", ""))[:10] == today:
                    return cached
            except (OSError, ValueError):
                pass
            result = compute(self.desk.desk().get("companies") or [], load_evidence(self.evidence_dirs), generated_at=self.now())
            try:
                self.path.parent.mkdir(parents=True, exist_ok=True)
                temp = self.path.with_suffix(".tmp")
                temp.write_text(json.dumps(result, indent=1))
                temp.replace(self.path)
            except OSError:
                pass
            return result
