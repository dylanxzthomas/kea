"""Read-only owner projection of one verified TSM interim financial report."""
from calendar import monthrange
from copy import deepcopy
from dataclasses import asdict, dataclass
from datetime import date
import fcntl
from hashlib import sha256
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import stat
import threading

from .disclosure_check import DisclosureCheckError, _instant, _strict_window
from .documents import MAX_DOCUMENT_BYTES, DocumentClient
from .owner_annual_report import _json, _pairs, _private_directory, _valid_hash
from .research_api import CACHE_TTL_SECONDS, COMPANY_BY_SYMBOL, ResearchError, SECClient, utc_now, valid_filing_date
from .source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, _stamp
from .tsm_quarter import _EDGAR_ZONE, acquire_tsm_quarter


_COMPANY = COMPANY_BY_SYMBOL["TSM"]
_STATEMENT_FILENAME = re.compile(r"tsm-fsx([0-9]{4})([0-9]{2})([0-9]{2})x6k\.htm\Z")
_METADATA_SECONDS = 6.0
_PREWARM_METADATA_SECONDS = 12.0
_RECEIPT_TYPE = "tsm-quarter-source-receipt-v1"
RECEIPT_NAME = "tsm-quarter-report-v1.receipt"
_MAX_RECEIPT_BYTES = 8192
_VALUE = re.compile(r"[1-9][0-9]{0,17}000\Z", re.ASCII)
_REPORT_FIELDS = {"accession", "filing_url", "exhibit_url", "filed_at", "retrieved_at", "currency",
                  "accounting_basis", "current", "prior"}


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
    return _record(report)


def _record(report):
    return {
        "schema_version": "tsm-quarter-report-v1", "symbol": _COMPANY["symbol"], "cik": _COMPANY["cik"],
        "status": "available" if report is not None else "unavailable", "report": report,
    }


@dataclass(frozen=True)
class _VerifiedReceipt:
    filing: FilingIdentity
    record: dict


def _encode(result):
    body = {"schema": _RECEIPT_TYPE, "index": asdict(result.source), "report_sha256": result.report_sha256,
            "report": _projection(result)["report"]}
    return _json({"receipt": body, "sha256": sha256(_json(body)).hexdigest()})


def _decode(data, *, now):
    wrapper = json.loads(data, object_pairs_hook=_pairs)
    if not isinstance(wrapper, dict) or set(wrapper) != {"receipt", "sha256"} or not _valid_hash(wrapper["sha256"]):
        raise QuarterReportUnavailable()
    body = wrapper["receipt"]
    if (not isinstance(body, dict) or set(body) != {"schema", "index", "report_sha256", "report"}
            or body["schema"] != _RECEIPT_TYPE or not isinstance(body["index"], dict)
            or not _valid_hash(body["report_sha256"])
            or not hmac.compare_digest(wrapper["sha256"], sha256(_json(body)).hexdigest())):
        raise QuarterReportUnavailable()
    index = dict(body["index"])
    filing = FilingIdentity(**index.pop("filing"))
    index["selection"] = ExhibitSelection(**index["selection"])
    source = IndexedDocument(filing=filing, **index)
    report = body["report"]
    if (not isinstance(report, dict) or set(report) != _REPORT_FIELDS or filing.cik != _COMPANY["cik"]
            or filing.form != "6-K" or source.index_listed_bytes > MAX_DOCUMENT_BYTES
            or report["accession"] != filing.accession or report["filing_url"] != source.index_url
            or report["exhibit_url"] != source.source_url or report["currency"] != "TWD"
            or report["accounting_basis"] != "Taiwan-endorsed IAS 34"):
        raise QuarterReportUnavailable()
    family = _STATEMENT_FILENAME.fullmatch(filing.primary_filename)
    if family is None or report["filed_at"] != "-".join(family.groups()) or not valid_filing_date(report["filed_at"]):
        raise QuarterReportUnavailable()
    filed = date.fromisoformat(report["filed_at"])
    indexed = _stamp(source.index_retrieved_at)
    retrieved = _stamp(report["retrieved_at"])
    published = _stamp(filing.published_at, allow_date=True)
    publication_day = (date.fromisoformat(filing.published_at) if valid_filing_date(filing.published_at)
                       else published.astimezone(_EDGAR_ZONE).date())
    if not (publication_day <= filed <= indexed.astimezone(_EDGAR_ZONE).date()
            and published <= indexed <= retrieved <= _stamp(now)):
        raise QuarterReportUnavailable()
    current_end = date.fromisoformat(report["current"]["period_end"])
    if (current_end.year < 2 or current_end.month not in (3, 6, 9)
            or current_end.day != monthrange(current_end.year, current_end.month)[1] or current_end > publication_day):
        raise QuarterReportUnavailable()
    for name, end in (("current", current_end), ("prior", current_end.replace(year=current_end.year - 1))):
        point = report[name]
        if (type(point) is not dict or set(point) != {"period_start", "period_end", "value"}
                or point["period_end"] != end.isoformat()
                or point["period_start"] != end.replace(month=end.month - 2, day=1).isoformat()
                or not isinstance(point["value"], str) or not _VALUE.fullmatch(point["value"])):
            raise QuarterReportUnavailable()
    return _VerifiedReceipt(filing, _record(report))


def _read(descriptor, *, now):
    try:
        file = os.open(RECEIPT_NAME, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=descriptor)
        with os.fdopen(file, "rb") as stream:
            info = os.fstat(stream.fileno())
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1
                    or stat.S_IMODE(info.st_mode) != 0o400 or not 0 < info.st_size <= _MAX_RECEIPT_BYTES):
                return None
            data = stream.read(_MAX_RECEIPT_BYTES + 1)
        return _decode(data, now=now) if 0 < len(data) <= _MAX_RECEIPT_BYTES else None
    except (OSError, KeyError, TypeError, ValueError, RecursionError):
        return None


def _order(record, *, filing=None):
    report = record["report"]
    if report is None:
        return ()
    acceptance = (_stamp(filing.published_at, allow_date=True),) if filing is not None else ()
    return (report["current"]["period_end"], report["filed_at"], *acceptance, _stamp(report["retrieved_at"]))


def _retain(directory, result, *, now):
    data = _encode(result)
    if len(data) > _MAX_RECEIPT_BYTES:
        raise QuarterReportUnavailable()
    receipt = _decode(data, now=now)
    with _private_directory(directory) as descriptor:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        previous = _read(descriptor, now=now)
        if (previous is not None and _order(previous.record, filing=previous.filing)
                >= _order(receipt.record, filing=receipt.filing)):
            return previous
        stage = "." + RECEIPT_NAME + "." + secrets.token_hex(12)
        file = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=descriptor)
        try:
            with os.fdopen(file, "wb") as stream:
                stream.write(data)
                stream.flush()
                os.fchmod(stream.fileno(), 0o400)
                os.fsync(stream.fileno())
            os.replace(stage, RECEIPT_NAME, src_dir_fd=descriptor, dst_dir_fd=descriptor)
            os.fsync(descriptor)
        finally:
            try:
                os.unlink(stage, dir_fd=descriptor)
            except FileNotFoundError:
                pass
    return receipt


class OwnerQuarterReport:
    def __init__(self, sec_client: SECClient, document_client: DocumentClient, *, receipt_dir=None, now=None):
        if (not isinstance(sec_client, SECClient) or not isinstance(document_client, DocumentClient)
                or sec_client.throttle is not document_client.throttle):
            raise ValueError("The quarter report requires the configured shared SEC transport.")
        self.sec_client = sec_client
        self.document_client = document_client
        self.receipt_dir = Path(receipt_dir) if receipt_dir is not None else None
        self.now = now if now is not None else utc_now
        self._lock = threading.Lock()
        self._cache_lock = threading.Lock()
        self._cache = None

    def _retained(self):
        if self.receipt_dir is None:
            return None
        try:
            with _private_directory(self.receipt_dir) as descriptor:
                return _read(descriptor, now=self.now())
        except (OSError, ValueError, RuntimeError):
            return None

    def _read_cache(self, *, stale=False):
        with self._cache_lock:
            if self._cache is None:
                return None
            expires, record = self._cache
            return record if stale or self.sec_client.monotonic() < expires else None

    def _remember(self, record):
        with self._cache_lock:
            if self.receipt_dir is not None and self._cache is not None and _order(self._cache[1]) > _order(record):
                record = self._cache[1]
            self._cache = (self.sec_client.monotonic() + CACHE_TTL_SECONDS, record)
        return deepcopy(record)

    def _latest(self, *, seconds):
        deadline = self.sec_client.monotonic() + seconds
        snapshot = self.sec_client.submissions_snapshot(_COMPANY, deadline=deadline)
        filing = _filing(snapshot)
        if self.sec_client.monotonic() >= deadline:
            raise QuarterReportUnavailable()
        return filing

    def report(self):
        if self.receipt_dir is not None:
            cached = self._read_cache()
            if cached is not None:
                return deepcopy(cached)
            retained = self._retained()
            if retained is not None:
                return self._remember(retained.record)
            cached = self._read_cache(stale=True)
            if cached is not None and cached["report"] is not None:
                return self._remember(cached)
        if not self._lock.acquire(blocking=False):
            raise QuarterReportBusy()
        try:
            cached = self._read_cache()
            if cached is not None:
                return deepcopy(cached)
            filing = self._latest(seconds=_METADATA_SECONDS)
            result = acquire_tsm_quarter(filing, document_client=self.document_client) if filing is not None else None
            record = _projection(result)
            if result is not None and self.receipt_dir is not None:
                try:
                    record = _retain(self.receipt_dir, result, now=self.now()).record
                except (OSError, ValueError, RuntimeError):
                    pass  # Live verified figures remain available if local retention fails.
            return self._remember(record)
        finally:
            self._lock.release()

    def prewarm(self, *, document_client):
        """Refresh from an explicit background transport sharing the same SEC throttle."""
        if (self.receipt_dir is None or not isinstance(document_client, DocumentClient)
                or document_client.throttle is not self.sec_client.throttle):
            raise QuarterReportUnavailable()
        if not self._lock.acquire(blocking=False):
            raise QuarterReportBusy()
        try:
            try:
                filing = self._latest(seconds=_PREWARM_METADATA_SECONDS)
            except (ResearchError, DisclosureCheckError) as exc:
                raise QuarterReportUnavailable() from exc
            if filing is None:
                raise QuarterReportUnavailable()
            retained = self._retained()
            if retained is not None and retained.filing == filing:
                return self._remember(retained.record)
            try:
                result = acquire_tsm_quarter(filing, document_client=document_client)
                return self._remember(_retain(self.receipt_dir, result, now=self.now()).record)
            except (OSError, ValueError, RuntimeError) as exc:
                raise QuarterReportUnavailable() from exc
        finally:
            self._lock.release()
