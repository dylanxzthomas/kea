"""Prepare and serve one private final-prospectus revenue receipt without model I/O.

Design: docs/design/company-research.md
"""
import argparse
from contextlib import contextmanager
from datetime import date
from hashlib import sha256
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import stat
import tempfile

from .ant_prospectus import _QUARTERLY_DATES, acquire_ant_annual_revenue, extract_ant_quarterly_financials, validate_quarter_amounts
from .documents import DocumentClient, validate_filing_url
from .research_api import COMPANY_BY_SYMBOL, SECClient, utc_now, validate_user_agent
from .source_documents import FilingIdentity, _stamp


SCHEMA = "ant-prospectus-annual-v1"
RECEIPT_NAME = SCHEMA + ".json"
QUARTERLY_SCHEMA = "sec-prospectus-financials-v1"
_QUARTERLY_NAME = QUARTERLY_SCHEMA + ".json"
_RECEIPT_TYPE = "ant-prospectus-source-receipt-v1"
_ANT = COMPANY_BY_SYMBOL["ANT"]
_MAX_RECEIPT_BYTES = 4096
_SHA = re.compile(r"[0-9a-f]{64}\Z")
_VALUE = re.compile(r"[1-9][0-9]{0,17}000000\Z")
_SIGNED_DOLLARS = re.compile(r"(?:0|-?[1-9][0-9]{0,8}000000)\Z")
_FIELDS = {"accession", "original_url", "filed_at", "retrieved_at", "currency", "accounting_basis", "current", "prior"}


class AnnualReportError(ValueError):
    """The private annual report receipt cannot establish verified figures."""


def _json(data):
    return json.dumps(data, ensure_ascii=True, allow_nan=False, sort_keys=True, separators=(",", ":")).encode("ascii")


def _pairs(entries):
    result = {}
    for key, value in entries:
        if key in result:
            raise AnnualReportError("The source receipt has duplicate fields.")
        result[key] = value
    return result


def _valid_hash(value):
    return isinstance(value, str) and _SHA.fullmatch(value) is not None


def _verified_report(data, *, now):
    receipt = json.loads(data, object_pairs_hook=_pairs)
    if (type(receipt) is not dict or set(receipt) != {"receipt", "sha256"} or not _valid_hash(receipt["sha256"])
            or not hmac.compare_digest(receipt["sha256"], sha256(_json(receipt["receipt"])).hexdigest())):
        raise AnnualReportError("The normalized source receipt failed its checksum.")
    stored = receipt["receipt"]
    if (type(stored) is not dict or set(stored) != {"schema", "filing_id", "published_at", "raw_sha256", "report"}
            or stored["schema"] != _RECEIPT_TYPE or not _valid_hash(stored["raw_sha256"])):
        raise AnnualReportError("The source receipt has an unsupported shape.")
    report = stored["report"]
    if (type(report) is not dict or set(report) != _FIELDS
            or report["currency"] != "USD" or report["accounting_basis"] != "US GAAP"):
        raise AnnualReportError("The source report does not establish the expected presentation.")
    url = validate_filing_url(report["original_url"])
    filing = FilingIdentity(_ANT["cik"], report["accession"], "424B4", url.rsplit("/", 1)[-1], stored["published_at"])
    filed = date.fromisoformat(report["filed_at"])
    retrieved = _stamp(report["retrieved_at"])
    published = _stamp(filing.published_at, allow_date=True)
    if (stored["filing_id"] != filing.filing_id or url != filing.document_url(filing.primary_filename)
            or report["filed_at"] != filed.isoformat()
            or not date(2025, 12, 31) < filed <= retrieved.date()
            or not date(2025, 12, 31) < published.date()
            or not published <= retrieved <= _stamp(now)):
        raise AnnualReportError("The source identity or original clocks are inconsistent.")
    for name, year in (("current", 2025), ("prior", 2024)):
        point = report[name]
        if (type(point) is not dict or set(point) != {"period_start", "period_end", "value"}
                or point["period_start"] != f"{year}-01-01" or point["period_end"] != f"{year}-12-31"
                or not isinstance(point["value"], str) or not _VALUE.fullmatch(point["value"])):
            raise AnnualReportError("The two audited fiscal-year values could not be verified.")
    return report


def _verified_quarterly_report(data, *, now):
    stored = json.loads(data, object_pairs_hook=_pairs)
    if (type(stored) is not dict or set(stored) != {"report", "sha256"} or not _valid_hash(stored["sha256"])
            or not hmac.compare_digest(stored["sha256"], sha256(_json(stored["report"])).hexdigest())):
        raise AnnualReportError("The prospectus quarterly receipt failed its checksum.")
    report = stored["report"]
    if (type(report) is not dict or set(report) != {"accession", "original_url", "filed_at", "retrieved_at", "source_sha256",
                                                    "currency", "accounting_basis", "scope", "audit_status", "quarterly"}
            or (report["currency"], report["accounting_basis"], report["scope"], report["audit_status"])
            != ("USD", "US GAAP", "consolidated", "unaudited") or not _valid_hash(report["source_sha256"]) or type(report["quarterly"]) is not list
            or len(report["quarterly"]) != len(_QUARTERLY_DATES)):
        raise AnnualReportError("The prospectus quarterly receipt has an unsupported presentation.")
    url = validate_filing_url(report["original_url"])
    issued = date.fromisoformat(report["filed_at"])
    filing = FilingIdentity(_ANT["cik"], report["accession"], "424B4", url.rsplit("/", 1)[-1], report["filed_at"])
    if (report["filed_at"] != issued.isoformat() or not _QUARTERLY_DATES[-1][2] < issued
            or url != filing.document_url(filing.primary_filename)
            or not _stamp(report["filed_at"], allow_date=True) <= _stamp(report["retrieved_at"]) <= _stamp(now)):
        raise AnnualReportError("The original quarterly prospectus identity or clocks are inconsistent.")
    for point, (_, start, end) in zip(report["quarterly"], _QUARTERLY_DATES):
        if (type(point) is not dict or point.get("period_start") != start.isoformat() or point.get("period_end") != end.isoformat()):
            raise AnnualReportError("The retained standalone quarter dates could not be verified.")
        numbers = {key: amount for key, amount in point.items() if key not in {"period_start", "period_end"}}
        if (any(not isinstance(amount, str) or not _SIGNED_DOLLARS.fullmatch(amount) for amount in numbers.values())
                or not validate_quarter_amounts({key: int(amount) for key, amount in numbers.items()})):
            raise AnnualReportError("The retained standalone quarter amounts do not reconcile.")
    return report


def _point(period):
    return {"period_start": period.period_start.isoformat(), "period_end": period.period_end.isoformat(),
            "value": format(period.value_usd, "f")}


def _encode(result):
    receipt = {
        "schema": _RECEIPT_TYPE, "filing_id": result.filing.filing_id, "published_at": result.filing.published_at,
        "raw_sha256": result.raw_sha256,
        "report": {
            "accession": result.filing.accession, "original_url": result.source_url,
            "filed_at": result.filed_at.isoformat(), "retrieved_at": result.retrieved_at,
            "currency": result.currency, "accounting_basis": result.accounting_basis,
            "current": _point(result.current), "prior": _point(result.prior),
        },
    }
    return _json({"receipt": receipt, "sha256": sha256(_json(receipt)).hexdigest()})


@contextmanager
def _private_directory(path):
    if not path.is_absolute() or path.resolve() != path:
        raise AnnualReportError("Use a canonical private receipt directory.")
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(descriptor)
        if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise AnnualReportError("The receipt directory must be owner-controlled with mode 0700.")
        yield descriptor
    finally:
        os.close(descriptor)


def _read_receipt(directory, name=RECEIPT_NAME):
    with _private_directory(directory) as descriptor:
        source = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=descriptor)
        with os.fdopen(source, "rb") as stream:
            before = os.fstat(stream.fileno())
            if (not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid() or before.st_nlink != 1
                    or stat.S_IMODE(before.st_mode) != 0o400 or not 0 < before.st_size <= _MAX_RECEIPT_BYTES):
                raise AnnualReportError("The receipt must be a bounded private read-only regular file.")
            data = stream.read(_MAX_RECEIPT_BYTES + 1)
            after = os.fstat(stream.fileno())
            if len(data) != before.st_size or before.st_mtime_ns != after.st_mtime_ns or before.st_ctime_ns != after.st_ctime_ns:
                raise AnnualReportError("The source receipt changed while being read.")
    return data


def _unused_slot(descriptor, name=RECEIPT_NAME):
    try:
        os.stat(name, dir_fd=descriptor, follow_symlinks=False)
    except FileNotFoundError:
        return
    raise AnnualReportError("An existing immutable annual source receipt must not be overwritten.")


def _publish(directory, data, *, now, name=RECEIPT_NAME, validate=_verified_report):
    if not 0 < len(data) <= _MAX_RECEIPT_BYTES:
        raise AnnualReportError("The source receipt exceeds its supported size.")
    validate(data, now=now)
    with _private_directory(directory) as descriptor:
        _unused_slot(descriptor, name)
        stage = ".ant-annual-" + secrets.token_hex(12)
        file = os.open(stage, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600, dir_fd=descriptor)
        try:
            with os.fdopen(file, "wb") as stream:
                stream.write(data)
                stream.flush()
                os.fchmod(stream.fileno(), 0o400)
                os.fsync(stream.fileno())
            os.link(stage, name, src_dir_fd=descriptor, dst_dir_fd=descriptor, follow_symlinks=False)
        finally:
            os.unlink(stage, dir_fd=descriptor)
        os.fsync(descriptor)


class OwnerAnnualReport:
    """Bounded local read. This capability has no SEC, model or ledger dependency."""
    def __init__(self, directory: Path, *, now=utc_now):
        self.directory = Path(directory)
        self.now = now

    def report(self):
        """Return the ANT annual revenue receipt, status 'unavailable' if missing or no longer verified."""
        try:
            data = _read_receipt(self.directory)
        except FileNotFoundError:
            report = None
        else:
            report = _verified_report(data, now=self.now())
        return {"schema_version": SCHEMA, "symbol": _ANT["symbol"], "cik": _ANT["cik"],
                "status": "available" if report is not None else "unavailable", "report": report}

    def quarterly_prospectus(self):
        """Return the ANT quarterly prospectus receipt, status 'unavailable' if missing or no longer verified."""
        try:
            data = _read_receipt(self.directory, _QUARTERLY_NAME)
        except FileNotFoundError:
            report = None
        else:
            report = _verified_quarterly_report(data, now=self.now())
        return {"schema_version": QUARTERLY_SCHEMA, "symbol": _ANT["symbol"], "cik": _ANT["cik"],
                "status": "available" if report is not None else "unavailable", "report": report}


def retain_quarterly_prospectus(directory, *, snapshot, filing_id, response, retrieved_at, now=utc_now):
    """Replay explicitly captured, issuer-bound SEC bytes before preserving a read-only receipt."""
    report = extract_ant_quarterly_financials(snapshot, filing_id=filing_id, response=response, retrieved_at=retrieved_at)
    data = _json({"report": report, "sha256": sha256(_json(report)).hexdigest()})
    _publish(directory, data, now=now(), name=_QUARTERLY_NAME, validate=_verified_quarterly_report)
    return report


def prepare_annual_report(directory: Path, *, filing_id: str, sec_client: SECClient, document_client: DocumentClient):
    """Explicit operator action. Source acquisition has no writer or receipt dependency."""
    if (not isinstance(sec_client, SECClient) or not isinstance(document_client, DocumentClient)
            or sec_client.throttle is not document_client.throttle):
        raise AnnualReportError("Preparation requires the shared configured SEC transport.")
    if not isinstance(filing_id, str) or not re.fullmatch(r"sec:0002130357:[0-9]{10}-[0-9]{2}-[0-9]{6}", filing_id):
        raise AnnualReportError("Select an exact ANT final filing identity.")
    with _private_directory(directory) as descriptor:
        _unused_slot(descriptor)
    snapshot = sec_client.submissions_snapshot(_ANT, deadline=sec_client.monotonic() + 12)
    result = acquire_ant_annual_revenue(snapshot, filing_id=filing_id, document_client=document_client)
    _publish(directory, _encode(result), now=utc_now())


def main(argv=None):
    """CLI: verify the installed receipt, or --prepare it from SEC, or --install-from a staging directory."""
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--directory", type=Path, required=True)
    parser.add_argument("--filing-id", help="Canonical exact final ANT SEC filing identity")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--prepare", action="store_true", help="Explicitly acquire official SEC evidence and publish once")
    action.add_argument("--install-from", type=Path, help="Install the verified receipt from an explicit private staging directory")
    args = parser.parse_args(argv)
    if args.prepare != (args.filing_id is not None):
        parser.error("Use --prepare together with --filing-id, or omit both to verify the existing receipt.")
    try:
        if args.prepare:
            contact = validate_user_agent(os.environ.get("SEC_USER_AGENT", ""))
            with tempfile.TemporaryDirectory(prefix="kea-ant-preparation-") as scratch:
                sec = SECClient(contact, cache_dir=Path(scratch))
                documents = DocumentClient(contact, throttle=sec.throttle)
                prepare_annual_report(args.directory, filing_id=args.filing_id, sec_client=sec, document_client=documents)
        elif args.install_from is not None:
            _publish(args.directory, _read_receipt(args.install_from), now=utc_now())
        state = OwnerAnnualReport(args.directory).report()["status"]
        print("ANT final prospectus receipt " + state + ".")
        return 0
    except Exception:
        print("ANT prospectus receipt could not be prepared or verified. No replacement figures were used.")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
