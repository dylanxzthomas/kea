"""Read factual amounts from supported, accession-bound SEC primary reports."""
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
_EASTERN = ZoneInfo("America/New_York")
_AMOUNT = r"(?:0|[1-9][0-9]{0,13})(?:\.[0-9]{1,8})?"
_DATE = r"[A-Z][a-z]+ [0-9]{1,2}, [0-9]{4}"
_ISSUER = "Taiwan Semiconductor Manufacturing Company Limited"
_QUARTERS = {"first": 1, "second": 2, "third": 3, "fourth": 4}


def filing_candidate(item):
    if not isinstance(item, dict) or not isinstance(item.get("symbol"), str):
        return None
    expected = {"TSM": (_TSM, "6-K"), "GOOG": (_ALPHABET, "8-K")}.get(item.get("symbol"))
    if expected is None or item.get("form") != expected[1]:
        return None
    cik, form = expected
    event, url = item.get("event_id"), item.get("source_url")
    if not isinstance(event, str) or not isinstance(url, str) or item.get("notice_kind") is not None:
        return None
    filename = url.rsplit("/", 1)[-1]
    if cik == _TSM and not re.fullmatch(r"tsm-(?:dividendadjustment|monthend6k)[a-z0-9-]{1,48}\.htm", filename):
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
    source = filing_candidate(item)
    if (source is None or not isinstance(report, dict) or report.get("schema_version") != SCHEMA
            or report.get("source_url") != item["source_url"]
            or not isinstance(report.get("source_sha256"), str) or not re.fullmatch(r"[0-9a-f]{64}", report["source_sha256"])):
        return None
    common = {"schema_version", "source_url", "source_sha256", "retrieved_at", "kind", "currency", "amount"}
    try:
        if not _stamp(source.published_at, allow_date=True) <= _stamp(report["retrieved_at"]) <= read_at + timedelta(minutes=5):
            return None
        filed = _filed_day(source)
        amount = report["amount"]
        if not re.fullmatch(_AMOUNT, amount) or Decimal(amount) <= 0:
            return None
        kind = report["kind"]
        if source.cik == _ALPHABET:
            if (set(report) != common | {"activity_date"} or kind != "debt_offering_closed" or report["currency"] != "CAD"
                    or report["activity_date"] != filed.isoformat() or Decimal(amount) < 1_000_000):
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
