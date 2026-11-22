"""Read-only owner projection of one verified TSM interim financial report."""
from copy import deepcopy
import re
import threading

from .disclosure_check import _instant, _strict_window
from .documents import DocumentClient
from .research_api import CACHE_TTL_SECONDS, COMPANY_BY_SYMBOL, SECClient, valid_filing_date
from .source_documents import FilingIdentity
from .tsm_quarter import acquire_tsm_quarter


_COMPANY = COMPANY_BY_SYMBOL["TSM"]
_STATEMENT_FILENAME = re.compile(r"tsm-fsx([0-9]{4})([0-9]{2})([0-9]{2})x6k\.htm\Z")
_METADATA_SECONDS = 6.0


class QuarterReportBusy(ValueError):
    """One TSM source read is already running."""


class QuarterReportUnavailable(ValueError):
    """The private quarter report capability is not configured."""


def _filing(snapshot):
    if snapshot.acquisition not in {"network", "cached_snapshot"}:
        raise QuarterReportUnavailable()
    recent, _ = _strict_window("TSM", snapshot)
    candidates = []
    for item in recent["items"]:
        filename = item["filing_url"].rsplit("/", 1)[-1]
        family = _STATEMENT_FILENAME.fullmatch(filename)
        if family is None or item["sources"][0]["excerpt"] != "6-K":
            continue
        filed_at = item["sources"][1]["excerpt"]
        if not valid_filing_date(filed_at) or filed_at != "-".join(family.groups()):
            raise QuarterReportUnavailable()
        candidates.append((filed_at, _instant(item["published_at"]), item, filename))
    if not candidates:
        return None
    # Preserve SEC filing date and acceptance time. A tied newest filing has
    # no verified precedence, even though accession IDs differ.
    candidates.sort(key=lambda candidate: candidate[:2], reverse=True)
    if len(candidates) > 1 and candidates[0][:2] == candidates[1][:2]:
        raise QuarterReportUnavailable()
    _, _, item, filename = candidates[0]
    return FilingIdentity(_COMPANY["cik"], item["id"].rsplit(":", 1)[-1], "6-K", filename, item["published_at"])


def _point(value):
    return {
        "period_start": value.period_start.isoformat(), "period_end": value.period_end.isoformat(),
        "value": format(value.value_twd, "f"),
    }


def _projection(result):
    report = None
    if result is not None:
        report = {
            "accession": result.source.filing.accession,
            "filing_url": result.source.index_url, "exhibit_url": result.source.source_url,
            "filed_at": result.filed_at.isoformat(), "retrieved_at": result.retrieved_at,
            "currency": result.unit, "accounting_basis": result.accounting_basis,
            "current": _point(result.current), "prior": _point(result.prior),
        }
    return {
        "schema_version": "tsm-quarter-report-v1", "symbol": _COMPANY["symbol"], "cik": _COMPANY["cik"],
        "status": "available" if report is not None else "unavailable", "report": report,
    }


class OwnerQuarterReport:
    def __init__(self, sec_client: SECClient, document_client: DocumentClient):
        if (not isinstance(sec_client, SECClient) or not isinstance(document_client, DocumentClient)
                or sec_client.throttle is not document_client.throttle):
            raise ValueError("The quarter report requires the configured shared SEC transport.")
        self.sec_client = sec_client
        self.document_client = document_client
        self._lock = threading.Lock()
        self._cache = None

    def report(self):
        if not self._lock.acquire(blocking=False):
            raise QuarterReportBusy()
        try:
            now = self.sec_client.monotonic()
            if self._cache is not None and now < self._cache[0]:
                return deepcopy(self._cache[1])
            deadline = now + _METADATA_SECONDS
            snapshot = self.sec_client.submissions_snapshot(_COMPANY, deadline=deadline)
            filing = _filing(snapshot)
            if self.sec_client.monotonic() >= deadline:
                raise QuarterReportUnavailable()
            result = acquire_tsm_quarter(filing, document_client=self.document_client) if filing is not None else None
            record = _projection(result)
            self._cache = (self.sec_client.monotonic() + CACHE_TTL_SECONDS, record)
            return deepcopy(record)
        finally:
            self._lock.release()
