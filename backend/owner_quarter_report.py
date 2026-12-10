"""Owner projection of the latest verified TSM interim report and recent history.

Design: docs/design/company-research.md
"""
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
from .research_api import (
    CACHE_TTL_SECONDS, COMPANY_BY_SYMBOL, ResearchError, SECClient, SubmissionsSnapshot, utc_now,
    valid_filing_date, valid_iso_timestamp,
)
from .source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, _stamp
from .source_selection import select_recent
from .tsm_quarter import _EDGAR_ZONE, acquire_tsm_quarter


_COMPANY = COMPANY_BY_SYMBOL["TSM"]
_STATEMENT_FILENAME = re.compile(r"tsm-fsx([0-9]{4})([0-9]{2})([0-9]{2})x6k\.htm\Z")
_METADATA_SECONDS = 6.0
_PREWARM_METADATA_SECONDS = 12.0
_RECEIPT_TYPE = "tsm-quarter-source-receipt-v1"
RECEIPT_NAME = "tsm-quarter-report-v2.receipt"
HISTORY_RECEIPT_NAME = "tsm-quarter-history-v2.receipt"
_LEGACY_RECEIPT_NAME = "tsm-quarter-report-v1.receipt"
_LEGACY_HISTORY_NAME = "tsm-quarter-history-v1.receipt"
_MAX_RECEIPT_BYTES = 8192
_MAX_HISTORY = 2
# Keep the outgoing latest report alongside two earlier reports while rotating it.
_MAX_HISTORY_RECEIPTS = _MAX_HISTORY + 1
_MAX_HISTORY_BYTES = _MAX_HISTORY_RECEIPTS * (_MAX_RECEIPT_BYTES * 2 + 8) + 2
_VALUE = re.compile(r"[1-9][0-9]{0,17}000\Z", re.ASCII)
_PER_SHARE = re.compile(r"(?:0|[1-9][0-9]{0,4})\.[0-9]{2}\Z", re.ASCII)
_REPORT_FIELDS = {"accession", "filing_url", "exhibit_url", "filed_at", "retrieved_at", "currency",
                  "accounting_basis", "current", "prior"}


class QuarterReportBusy(ValueError):
    """One TSM source read is already running."""


class QuarterReportUnavailable(ValueError):
    """The private quarter report capability is not configured."""


def _history_candidates(snapshot, latest_end):
    if (not isinstance(snapshot, SubmissionsSnapshot) or snapshot.acquisition not in {"network", "cached_snapshot"}
            or not isinstance(snapshot.payload, dict) or "cik" not in snapshot.payload):
        raise QuarterReportUnavailable()
    _strict_window("TSM", snapshot)
    recent = snapshot.payload["filings"]["recent"]
    report_dates = recent.get("reportDate")
    if not isinstance(report_dates, list) or len(report_dates) != len(recent["accessionNumber"]):
        return ()
    candidates = {}
    acceptances = recent.get("acceptanceDateTime", (None,) * len(report_dates))
    for accession, form, filed, filename, end, accepted in zip(recent["accessionNumber"], recent["form"],
            recent["filingDate"], recent["primaryDocument"], report_dates, acceptances):
        if form != "6-K" or not isinstance(filename, str) or not valid_filing_date(end):
            continue
        family = _STATEMENT_FILENAME.fullmatch(filename)
        if family is None or filed != "-".join(family.groups()) or not end < latest_end or not end <= filed:
            continue
        period = date.fromisoformat(end)
        if period.month not in (3, 6, 9) or period.day != monthrange(period.year, period.month)[1]:
            continue
        publication = _instant(accepted if valid_iso_timestamp(accepted) else filed)
        candidates.setdefault(end, []).append(((filed, publication), accession))
    return tuple((end, tuple(candidates[end])) for end in sorted(candidates, reverse=True))


def _history_filing(snapshot, candidates):
    newest = max(clock for clock, _ in candidates)
    accessions = [accession for clock, accession in candidates if clock == newest]
    # An ambiguous candidate cannot consume a document acquisition or establish precedence.
    if len(accessions) != 1:
        return None
    ids = (f"sec:{_COMPANY['cik']}:{accessions[0]}",)
    selected = select_recent("TSM", snapshot.payload, snapshot.retrieved_at, filing_ids=ids)
    item = selected["items"][0]
    filename = item["filing_url"].rsplit("/", 1)[-1]
    filing = FilingIdentity(_COMPANY["cik"], accessions[0], "6-K", filename, item["published_at"])
    if item["filing_url"] != filing.document_url(filename) or item["sources"][0]["excerpt"] != filing.form:
        raise QuarterReportUnavailable()
    return filing


def _history_by_period(receipts):
    return {item.record["report"]["current"]["period_end"]: item for item in receipts}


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
        if result.diluted_eps is not None:
            report["diluted_eps"] = {
                "unit": "TWD per diluted ordinary share", "source_sha256": result.report_sha256,
                **{key: format(amount, "f") for key, amount in zip(("current", "prior"), result.diluted_eps)},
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
    data: bytes
    report_sha256: str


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
    if (not isinstance(report, dict) or set(report) not in (_REPORT_FIELDS, _REPORT_FIELDS | {"diluted_eps"})
            or filing.cik != _COMPANY["cik"]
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
    if "diluted_eps" in report:
        eps = report["diluted_eps"]
        if (type(eps) is not dict or set(eps) != {"unit", "current", "prior", "source_sha256"}
                or eps["unit"] != "TWD per diluted ordinary share" or eps["source_sha256"] != body["report_sha256"]
                or any(not isinstance(eps[key], str) or not _PER_SHARE.fullmatch(eps[key]) for key in ("current", "prior"))):
            raise QuarterReportUnavailable()
    return _VerifiedReceipt(filing, _record(report), data, body["report_sha256"])


def _read_data(descriptor, name, maximum):
    file = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=descriptor)
    with os.fdopen(file, "rb") as stream:
        before = os.fstat(stream.fileno())
        if (not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid() or before.st_nlink != 1
                or stat.S_IMODE(before.st_mode) != 0o400 or not 0 < before.st_size <= maximum):
            raise QuarterReportUnavailable()
        data = stream.read(maximum + 1)
        after = os.fstat(stream.fileno())
        if (len(data) != before.st_size or before.st_mtime_ns != after.st_mtime_ns
                or before.st_ctime_ns != after.st_ctime_ns):
            raise QuarterReportUnavailable()
    return data


def _read(descriptor, *, now):
    readings = []
    for name in (RECEIPT_NAME, _LEGACY_RECEIPT_NAME):
        try:
            readings.append(_decode(_read_data(descriptor, name, _MAX_RECEIPT_BYTES), now=now))
        except (OSError, KeyError, TypeError, ValueError, RecursionError):
            continue
    if len(readings) == 2 and _same_report(*readings):
        return _earliest_receipt(*readings, now=now)
    return max(readings, key=lambda item: _order(item.record, filing=item.filing), default=None)


def _read_history(descriptor, *, now):
    for name in (HISTORY_RECEIPT_NAME, _LEGACY_HISTORY_NAME):
        try:
            items = json.loads(_read_data(descriptor, name, _MAX_HISTORY_BYTES))
            break
        except (OSError, ValueError, RecursionError):
            continue
    else:
        return ()
    if type(items) is not list or len(items) > _MAX_HISTORY_RECEIPTS:
        return ()
    result = []
    for item in items:
        if not isinstance(item, str) or not 0 < len(item) <= _MAX_RECEIPT_BYTES:
            continue
        try:
            result.append(_decode(item.encode("ascii"), now=now))
        except (KeyError, TypeError, ValueError, RecursionError):
            continue
    return tuple(result)


def _same_report(first, second):
    return (first.filing == second.filing and first.report_sha256 == second.report_sha256
            and all(first.record["report"][key] == second.record["report"][key]
                    for key in _REPORT_FIELDS - {"retrieved_at"}))


def _earliest_receipt(first, second, *, now):
    """Add facts proved by identical original bytes without moving the first capture clock."""
    earliest, later = sorted((first, second), key=lambda item: _stamp(item.record["report"]["retrieved_at"]))
    eps = later.record["report"].get("diluted_eps")
    if eps is None or "diluted_eps" in earliest.record["report"]:
        return earliest
    body = json.loads(earliest.data)["receipt"]
    body["report"]["diluted_eps"] = eps
    data = _json({"receipt": body, "sha256": sha256(_json(body)).hexdigest()})
    return _decode(data, now=now)


def _order(record, *, filing=None):
    report = record["report"]
    if report is None:
        return ()
    acceptance = (_stamp(filing.published_at, allow_date=True),) if filing is not None else ()
    return (report["current"]["period_end"], report["filed_at"], *acceptance, _stamp(report["retrieved_at"]))


def _earlier(receipts, latest_report, *, limit):
    earlier = {}
    latest_end = latest_report["current"]["period_end"]
    accessions = {latest_report["accession"]}
    for receipt in sorted(receipts, key=lambda item: _order(item.record, filing=item.filing), reverse=True):
        end = receipt.record["report"]["current"]["period_end"]
        if end < latest_end and end not in earlier and receipt.filing.accession not in accessions:
            earlier[end] = receipt
            accessions.add(receipt.filing.accession)
            if len(earlier) == limit:
                break
    return tuple(earlier.values())


def _replace_receipt(descriptor, name, data):
    stage = "." + name + "." + secrets.token_hex(12)
    file = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=descriptor)
    try:
        with os.fdopen(file, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fchmod(stream.fileno(), 0o400)
            os.fsync(stream.fileno())
        os.replace(stage, name, src_dir_fd=descriptor, dst_dir_fd=descriptor)
        os.fsync(descriptor)
    finally:
        try:
            os.unlink(stage, dir_fd=descriptor)
        except FileNotFoundError:
            pass


def _write_history(descriptor, receipts):
    data = _json([receipt.data.decode("ascii") for receipt in receipts])
    if len(data) > _MAX_HISTORY_BYTES:
        raise QuarterReportUnavailable()
    _replace_receipt(descriptor, HISTORY_RECEIPT_NAME, data)


def _retain(directory, result, *, now):
    data = _encode(result)
    if len(data) > _MAX_RECEIPT_BYTES:
        raise QuarterReportUnavailable()
    receipt = _decode(data, now=now)
    with _private_directory(directory) as descriptor:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        previous = _read(descriptor, now=now)
        if previous is not None and _same_report(previous, receipt):
            enriched = _earliest_receipt(previous, receipt, now=now)
            _replace_receipt(descriptor, RECEIPT_NAME, enriched.data)
            return enriched
        if (previous is not None and _order(previous.record, filing=previous.filing)
                >= _order(receipt.record, filing=receipt.filing)):
            return previous
        latest_end = receipt.record["report"]["current"]["period_end"]
        if previous is not None and previous.record["report"]["current"]["period_end"] < latest_end:
            try:
                history = _read_history(descriptor, now=now)
                _write_history(descriptor, _earlier((*history, previous), receipt.record["report"], limit=_MAX_HISTORY_RECEIPTS))
            except (OSError, ValueError):
                pass
        _replace_receipt(descriptor, RECEIPT_NAME, data)
    return receipt


def _retain_history(directory, result, *, latest, now):
    data = _encode(result)
    if len(data) > _MAX_RECEIPT_BYTES:
        raise QuarterReportUnavailable()
    receipt = _decode(data, now=now)
    with _private_directory(directory) as descriptor:
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        retained = _read(descriptor, now=now)
        if (retained is None or retained.record["report"]["current"]["period_end"]
                != latest.record["report"]["current"]["period_end"]):
            raise QuarterReportUnavailable()
        previous = _read_history(descriptor, now=now)
        updated = []
        for item in previous:
            if _same_report(item, receipt):
                receipt = _earliest_receipt(item, receipt, now=now)
            else:
                updated.append(item)
        combined = _earlier((*updated, receipt), retained.record["report"], limit=_MAX_HISTORY)
        if combined != previous:
            _write_history(descriptor, combined)
    return retained, combined


class OwnerQuarterReport:
    """Latest TSMC interim revenue report for the owner app, plus retained history.

    Results are kept in memory for CACHE_TTL_SECONDS and, with `receipt_dir`,
    retained on disk. Only one SEC refresh runs at a time; a concurrent
    request raises QuarterReportBusy.
    """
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

    def _history(self, record):
        if self.receipt_dir is None or record["report"] is None:
            return ()
        try:
            with _private_directory(self.receipt_dir) as descriptor:
                entries = _read_history(descriptor, now=self.now())
        except (OSError, ValueError, RuntimeError):
            return ()
        return _earlier(entries, record["report"], limit=_MAX_HISTORY)

    def _with_history(self, record):
        previous = self._history(record)
        projection = deepcopy(record)
        if previous:
            projection["quarter_history"] = [item.record["report"] for item in previous]
        return projection

    def retained_reports(self):
        """Return every retained quarter report on disk, newest first, with its source hash."""
        latest = self._retained()
        if latest is None:
            return []
        receipts = (latest, *self._history(latest.record))
        return [{**item.record["report"], "source_sha256": item.report_sha256} for item in receipts]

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
        return self._with_history(record)

    def _latest(self, *, seconds):
        deadline = self.sec_client.monotonic() + seconds
        snapshot = self.sec_client.submissions_snapshot(_COMPANY, deadline=deadline)
        filing = _filing(snapshot)
        if self.sec_client.monotonic() >= deadline:
            raise QuarterReportUnavailable()
        return filing

    def report(self):
        """Return the latest quarter report, from memory or disk when possible, else from SEC.

        With a receipt directory, a stale cached report is preferred over a live
        fetch. Raises QuarterReportBusy if another refresh holds the lock.
        """
        if self.receipt_dir is not None:
            cached = self._read_cache()
            if cached is not None:
                return self._with_history(cached)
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
                return self._with_history(cached)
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

    def prewarm_history(self, *, document_client):
        """Hydrate up to two earlier real reports using the shared background SEC transport."""
        if (self.receipt_dir is None or not isinstance(document_client, DocumentClient)
                or document_client.throttle is not self.sec_client.throttle):
            raise QuarterReportUnavailable()
        if not self._lock.acquire(blocking=False):
            raise QuarterReportBusy()
        try:
            latest = self._retained()
            if latest is None:
                raise QuarterReportUnavailable()
            latest_end = latest.record["report"]["current"]["period_end"]
            deadline = self.sec_client.monotonic() + _PREWARM_METADATA_SECONDS
            try:
                snapshot = self.sec_client.submissions_snapshot(_COMPANY, deadline=deadline)
                candidates = _history_candidates(snapshot, latest_end)
            except (ResearchError, ValueError):
                return self._remember(latest.record)
            if self.sec_client.monotonic() >= deadline:
                return self._remember(latest.record)

            known = _history_by_period(self._history(latest.record))
            attempts = 0
            for end, descriptors in candidates:
                if attempts == _MAX_HISTORY or (len(known) == _MAX_HISTORY and end < min(known)):
                    break
                try:
                    filing = _history_filing(snapshot, descriptors)
                except (ResearchError, ValueError):
                    continue
                if filing is None or filing.accession == latest.filing.accession:
                    continue
                old = known.get(end)
                if old is not None and _stamp(filing.published_at, allow_date=True) <= _stamp(old.filing.published_at, allow_date=True):
                    continue
                attempts += 1
                try:
                    report = acquire_tsm_quarter(filing, document_client=document_client)
                    if report.source.filing != filing or report.current.period_end.isoformat() != end:
                        continue
                    latest, history = _retain_history(self.receipt_dir, report, latest=latest, now=self.now())
                    known = _history_by_period(history)
                except (OSError, ResearchError, ValueError, RuntimeError):
                    continue
            current = self._retained() or latest
            return self._remember(current.record)
        finally:
            self._lock.release()
