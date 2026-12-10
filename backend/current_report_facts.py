"""Read verified facts from supported, accession-bound SEC primary reports.

Design: docs/design/data-sources.md
"""
from calendar import monthrange
from datetime import date, datetime, timedelta
from decimal import Decimal
import re
from zoneinfo import ZoneInfo

from .documents import DocumentError, FetchResponse, _normalize_snapshot
from .source_documents import FilingIdentity, _stamp


SCHEMA = "sec-current-report-facts-v1"
MAX_CURRENT_REPORT_BYTES = 512_000
_TSM = "0001046179"
_ALPHABET = "0001652044"
_ANTHROPIC = "0002130357"
_NVIDIA = "0001045810"
_EASTERN = ZoneInfo("America/New_York")
_AMOUNT = r"(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,8})?"
_DATE = r"[A-Z][a-z]+ [0-9]{1,2}, [0-9]{4}"
_SHARES = r"[1-9][0-9]{0,2}(?:,[0-9]{3}){1,3}"
_PLACEMENT_BUYERS = ("Advanced Micro Devices, Inc., Broadcom Inc., Google LLC, Micron Technology, Inc., "
                     "Microsoft Corporation, NVIDIA Corporation, and TSMC Partners, Ltd.")
_ISSUER = "Taiwan Semiconductor Manufacturing Company Limited"
_QUARTERS = {"first": 1, "second": 2, "third": 3, "fourth": 4}


def filing_candidate(item):
    """Return the FilingIdentity for a feed item if it is a supported current report, else None.

    Supported: TSM 6-K dividend/month-end reports, Alphabet and Anthropic 8-Ks,
    and NVIDIA director/officer 8-Ks, each with its expected filename pattern.
    """
    if not isinstance(item, dict) or not isinstance(item.get("symbol"), str):
        return None
    expected = {"TSM": (_TSM, "6-K"), "GOOG": (_ALPHABET, "8-K"),
                "ANT": (_ANTHROPIC, "8-K"), "NVDA": (_NVIDIA, "8-K")}.get(item.get("symbol"))
    if expected is None or item.get("form") != expected[1]:
        return None
    cik, form = expected
    event, url = item.get("event_id"), item.get("source_url")
    notices = {_ANTHROPIC: (None, "material_agreement"), _NVIDIA: ("director_or_officer_notice",)}.get(cik, (None,))
    if not isinstance(event, str) or not isinstance(url, str) or item.get("notice_kind") not in notices:
        return None
    filename = url.rsplit("/", 1)[-1]
    if cik == _TSM and not re.fullmatch(r"tsm-(?:dividendadjustment|monthend6k)[a-z0-9-]{1,48}\.htm", filename):
        return None
    if cik == _ANTHROPIC and not re.fullmatch(r"ant-[0-9]{8}\.htm", filename):
        return None
    if cik == _NVIDIA and not re.fullmatch(r"nvda-[0-9]{8}\.htm", filename):
        return None
    try:
        source = FilingIdentity(cik, event.removeprefix(f"sec:{cik}:"), form, filename, item["published_at"])
        if source.filing_id == event and source.document_url(filename) == url:
            return source
    except (KeyError, TypeError, ValueError):
        pass
    return None


def _day(value):
    return datetime.strptime(value, "%B %d, %Y").date()


def _filed_day(source):
    value = _stamp(source.published_at, allow_date=True)
    return value.date() if len(source.published_at) == 10 else value.astimezone(_EASTERN).date()


def _only(pattern, text):
    matches = list(re.finditer(pattern, text))
    return matches[0] if len(matches) == 1 else None


def _alphabet_debt(text, filed_day):
    if not _only(r"\bItem\s*8\.01\.\s+Other Events\.\s+Alphabet Inc\. Canadian Dollar Senior Notes Offering\b", text):
        return None
    match = _only(rf"\bOn ({_DATE}), Alphabet Inc\. \([^)]{{1,40}}\) closed its underwritten public offering of "
                  rf"C\$({_AMOUNT}) billion aggregate principal amount of Canadian dollar-denominated senior notes\b", text)
    if match is None:
        return None
    closed, amount = match.groups()
    if _day(closed) != filed_day:
        return None
    return {"kind": "debt_offering_closed", "currency": "CAD", "amount": format(Decimal(amount) * 1_000_000_000, "f"),
            "activity_date": filed_day.isoformat()}


def _tsm_dividend(text):
    if not _only(r"\bAdjustment to Cash Dividend Per Share\b", text):
        return None
    quarter = "first|second|third|fourth"
    previous = _only(rf"\bas cash dividend \(NT\$({_AMOUNT}) per common share\) for the ({quarter}) quarter of "
                     rf"([0-9]{{4}}), and the dividend will be paid on ({_DATE})\.", text)
    revised = _only(rf"\bThe cash dividend for the ({quarter}) quarter of ([0-9]{{4}}) is hereby adjusted to "
                    rf"NT\$({_AMOUNT}) per common share\.", text)
    if previous is None or revised is None or previous.groups()[1:3] != revised.groups()[:2]:
        return None
    old, fiscal_quarter, year, pay = previous.groups()
    return {"kind": "dividend_adjustment", "currency": "TWD", "amount": revised[3], "previous_amount": old,
            "activity_date": _day(pay).isoformat(), "period": f"{year}-Q{_QUARTERS[fiscal_quarter]}"}


def _tsm_assets(text):
    month = _only(r"\bthe cancellation of TSMC common shares for the month of ([A-Z][a-z]+ [0-9]{4})\.", text)
    amount = _only(rf"\b3\.\s*The acquisition and disposition of assets by TSMC and its subsidiaries:\s*"
                   rf"Buildings and facilities:\s*NT\$({_AMOUNT}) billion of acquisition\.", text)
    if month is None or amount is None:
        return None
    period = datetime.strptime(month[1], "%B %Y").date()
    return {"kind": "monthly_building_acquisitions", "currency": "TWD", "period": period.strftime("%Y-%m"),
            "amount": format(Decimal(amount[1]) * 1_000_000_000, "f")}


def _anthropic_placement(text):
    if "ANTHROPIC, PBC" not in text:
        return None
    placement = _only(rf"\bItem 3\.02 Unregistered Sales of Equity Securities\. On ({_DATE}), immediately subsequent to the closing of the IPO, "
                      rf"the Company completed the private placement of an aggregate of ({_SHARES}) shares of its Class N common stock, "
                      rf"par value \$({_AMOUNT}) per share \([^)]{{1,80}}\), to {re.escape(_PLACEMENT_BUYERS)}", text)
    proceeds = _only(rf"The aggregate proceeds from the Concurrent Private Placement were approximately \$({_AMOUNT}) billion\.", text)
    offering = _only(rf"\bItem 8\.01 Other Events\. On ({_DATE}), the Company completed its IPO of ({_SHARES}) shares of Class A Common Stock, "
                     rf"consisting of ({_SHARES}) shares sold by the Company and ({_SHARES}) shares sold by certain selling stockholders, "
                     rf"at an offering price of \$({_AMOUNT}) per share", text)
    gross = _only(rf"The aggregate gross proceeds from the IPO, including proceeds from the shares sold by the selling stockholders, "
                  rf"and the Concurrent Private Placement were approximately \$({_AMOUNT}) billion, before deducting", text)
    if not all((placement, proceeds, offering, gross)) or placement[1] != offering[1]:
        return None
    if not _only(r"at a price per share equal to the IPO Price \(as defined below\) \([^)]{1,80}\)\. The aggregate proceeds from the Concurrent Private Placement", text):
        return None
    return {"kind": "ipo_private_placement_closed", "currency": "USD", "activity_date": _day(placement[1]).isoformat(),
            "amount": format(Decimal(proceeds[1]) * 1_000_000_000, "f"),
            "equity_placement": {"private_shares": placement[2].replace(",", ""), "price_per_share": offering[5],
                                 "public_shares": offering[2].replace(",", ""), "issuer_public_shares": offering[3].replace(",", ""),
                                 "seller_public_shares": offering[4].replace(",", ""),
                                 "combined_gross": format(Decimal(gross[1]) * 1_000_000_000, "f")}}


def _valid_equity_placement(report, filed):
    placement = report["equity_placement"]
    shares = ("private_shares", "public_shares", "issuer_public_shares", "seller_public_shares")
    if (not isinstance(placement, dict) or set(placement) != {*shares, "price_per_share", "combined_gross"}
            or not all(re.fullmatch(r"[1-9][0-9]{0,10}", placement[label]) for label in shares)
            or not all(re.fullmatch(_AMOUNT, placement[label]) for label in ("price_per_share", "combined_gross"))
            or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", report["activity_date"])
            or not 0 <= (filed - date.fromisoformat(report["activity_date"])).days <= 14):
        return False
    private, public, issuer, seller = (int(placement[label]) for label in shares)
    price = Decimal(placement["price_per_share"])
    amount, gross = Decimal(report["amount"]), Decimal(placement["combined_gross"])
    # The filing reports approximate totals to the nearest tenth of a billion.
    return (issuer + seller == public and price > 0 and 1_000_000 <= amount < gross
            and abs(private * price - amount) <= 50_000_000 and abs((public + private) * price - gross) <= 50_000_000)


def _nvidia_reinstatement(text):
    if "NVIDIA CORPORATION" not in text:
        return None
    # Scope the two claims to the body of Item 5.02. Establish the CFO's formal name from the signature.
    section = _only(r"\bItem\s+5\.02\.?\s+(?P<body>.*?)(?=\bItem\s+[0-9]\.\d{2}\b|\bSIGNATURES?\b)", text)
    if section is None:
        return None
    body = section['body']
    action = _only(rf"\bOn ({_DATE}), the Board of Directors of NVIDIA Corporation reinstated (Jen-Hsun Huang) as "
                   r"NVIDIA[’']s President, Chief Executive Officer and member of the Board of Directors, effective immediately\s*\.", body)
    continued = _only(r"\bFollowing the reinstatement of Mr\. Huang, Ms\. Kress will continue to serve as "
                      r"NVIDIA[’']s Executive Vice President and Chief Financial Officer\s*\.", body)
    signature = _only(r"\bBy:\s*/s/\s+(Colette M\. Kress)\s+Colette M\. Kress\s+Executive Vice President and Chief Financial Officer\b", text)
    if not all((action, continued, signature)):
        return None
    return {"kind": "ceo_reinstatement", "activity_date": _day(action[1]).isoformat(),
            "leadership": {"chief_executive": action[2], "chief_financial_officer": signature[1]}}


def _valid_reinstatement(report, source, filed):
    activity = report["activity_date"]
    return (isinstance(activity, str) and re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", activity)
            and source.primary_filename == f"nvda-{activity.replace('-', '')}.htm"
            and 0 <= (filed - date.fromisoformat(activity)).days <= 7
            and report["leadership"] == {"chief_executive": "Jen-Hsun Huang", "chief_financial_officer": "Colette M. Kress"})


def extract_current_report(item, response, *, retrieved_at):
    """Accept one known issuer layout from the exact primary URL; otherwise show the filing alone."""
    source = filing_candidate(item)
    if (source is None or not isinstance(response, FetchResponse) or type(response.status) is not int or response.status != 200
            or response.final_url != item["source_url"] or not isinstance(response.body, bytes)
            or not 0 < len(response.body) <= MAX_CURRENT_REPORT_BYTES
            or not isinstance(response.content_encoding, str)
            or response.content_encoding.strip().lower() not in {"", "identity"}):
        return None
    try:
        visible, digest = _normalize_snapshot(response.body, response.content_type)
        text = " ".join(visible.split())
        if source.cik == _ALPHABET:
            facts = _alphabet_debt(text, _filed_day(source))
        elif source.cik == _ANTHROPIC:
            facts = _anthropic_placement(text)
        elif source.cik == _NVIDIA:
            facts = _nvidia_reinstatement(text)
        elif _ISSUER not in text:
            return None
        elif source.primary_filename.startswith("tsm-dividendadjustment"):
            facts = _tsm_dividend(text)
        else:
            facts = _tsm_assets(text)
        if facts is not None:
            report = {"schema_version": SCHEMA, "source_url": item["source_url"], "source_sha256": digest,
                      "retrieved_at": retrieved_at, **facts}
            return verified_current_report(item, report, read_at=_stamp(retrieved_at))
    except (DocumentError, TypeError, ValueError):
        pass
    return None


def verified_current_report(item, report, *, read_at):
    """Return a cached extracted report only if it still matches its filing; else None.

    Checks the schema, source URL and hash, that retrieval falls between filing
    and `read_at` (plus 5 minutes), and the issuer-specific fields and kind.
    """
    source = filing_candidate(item)
    if (source is None or not isinstance(report, dict) or report.get("schema_version") != SCHEMA
            or report.get("source_url") != item["source_url"]
            or not isinstance(report.get("source_sha256"), str) or not re.fullmatch(r"[0-9a-f]{64}", report["source_sha256"])):
        return None
    common = {"schema_version", "source_url", "source_sha256", "retrieved_at", "kind"}
    try:
        if not _stamp(source.published_at, allow_date=True) <= _stamp(report["retrieved_at"]) <= read_at + timedelta(minutes=5):
            return None
        filed = _filed_day(source)
        kind = report["kind"]
        if source.cik == _NVIDIA:
            return report if (set(report) == common | {"activity_date", "leadership"} and kind == "ceo_reinstatement"
                              and _valid_reinstatement(report, source, filed)) else None
        common |= {"currency", "amount"}
        amount = report["amount"]
        if not re.fullmatch(_AMOUNT, amount) or Decimal(amount) <= 0:
            return None
        if source.cik == _ALPHABET:
            if (set(report) != common | {"activity_date"} or kind != "debt_offering_closed" or report["currency"] != "CAD"
                    or report["activity_date"] != filed.isoformat() or Decimal(amount) < 1_000_000):
                return None
        elif source.cik == _ANTHROPIC:
            if (set(report) != common | {"activity_date", "equity_placement"} or kind != "ipo_private_placement_closed"
                    or report["currency"] != "USD" or not _valid_equity_placement(report, filed)):
                return None
        elif source.primary_filename.startswith("tsm-dividendadjustment"):
            if (set(report) != common | {"activity_date", "period", "previous_amount"} or kind != "dividend_adjustment"
                    or report["currency"] != "TWD" or not re.fullmatch(r"[0-9]{4}-Q[1-4]", report["period"])
                    or not filed.year - 1 <= int(report["period"][:4]) <= filed.year
                    or not re.fullmatch(_AMOUNT, report["previous_amount"]) or Decimal(report["previous_amount"]) <= 0
                    or Decimal(report["previous_amount"]) == Decimal(amount)
                    or not filed <= date.fromisoformat(report["activity_date"]) <= filed + timedelta(days=365)):
                return None
        elif (set(report) != common | {"period"} or kind != "monthly_building_acquisitions" or report["currency"] != "TWD"
              or not re.fullmatch(r"[0-9]{4}-(?:0[1-9]|1[0-2])", report["period"]) or Decimal(amount) < 1_000_000):
            return None
        else:
            year, month = map(int, report["period"].split("-"))
            if not 0 <= (filed - date(year, month, monthrange(year, month)[1])).days <= 62:
                return None
    except (KeyError, TypeError, ValueError):
        return None
    return report
