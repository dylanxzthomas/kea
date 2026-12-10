"""Index source-linked SEC history from the private service's verified Company Facts receipts.

Design: docs/design/data-sources.md
"""
from contextlib import closing
from decimal import Decimal
import argparse
import gzip
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import sqlite3
import zipfile
import zlib

from .financial_history import (
    METRICS, SUPPLEMENTAL_METRICS, US_GAAP_ISSUER_REVENUE, _ACCESSION, _ANNUAL_FORMS, _BALANCE_TAGS, _CASH_FLOW_TAGS,
    _QUARTERLY_FORMS, _FinancialReceipts, _exact_number, _filing_key, _receipt_clock,
)
from .research_api import COMPANIES_BY_CIK, MAX_COMPANY_FACTS_BYTES, filing_url, utc_now, valid_filing_date


_TAGS = {
    taxonomy: {
        *(tag for metric in (*METRICS, *SUPPLEMENTAL_METRICS) for tag in getattr(metric, field)),
        *(tag for _, tag in _BALANCE_TAGS[taxonomy]),
        *(tag for _, tag in _CASH_FLOW_TAGS[taxonomy]),
    }
    for taxonomy, field in (("us-gaap", "us_gaap"), ("ifrs-full", "ifrs"))
}
_FORMS = _ANNUAL_FORMS | _QUARTERLY_FORMS
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
SEC_FACTS_BASE = "https://data.sec.gov/api/xbrl/companyfacts/CIK"
SEC_FACTS_BULK = "https://www.sec.gov/Archives/edgar/daily-index/xbrl/companyfacts.zip"
_BULK_MEMBER = re.compile(r"CIK([0-9]{10})\.json\Z", re.ASCII)
_SCHEMA = """
CREATE TABLE IF NOT EXISTS sec_company_snapshot (
    cik TEXT NOT NULL,
    sha256 TEXT NOT NULL,
    retrieved_at TEXT NOT NULL,
    source_url TEXT NOT NULL,
    compressed_json BLOB NOT NULL,
    PRIMARY KEY (cik, sha256)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS sec_company_snapshot_by_date ON sec_company_snapshot (cik, retrieved_at DESC);
CREATE TABLE IF NOT EXISTS sec_reported_fact (
    cik TEXT NOT NULL,
    taxonomy TEXT NOT NULL,
    concept TEXT NOT NULL,
    unit TEXT NOT NULL,
    period_start TEXT NOT NULL,
    period_end TEXT NOT NULL,
    accession TEXT NOT NULL,
    form TEXT NOT NULL,
    filed_at TEXT NOT NULL,
    value TEXT NOT NULL,
    observed_at TEXT NOT NULL,
    snapshot_sha256 TEXT NOT NULL,
    PRIMARY KEY (cik, taxonomy, concept, unit, period_end, period_start, filed_at, accession, form, value),
    FOREIGN KEY (cik, snapshot_sha256) REFERENCES sec_company_snapshot (cik, sha256)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS sec_bulk_fact_receipt (
    archive_sha256 TEXT NOT NULL,
    cik TEXT NOT NULL,
    snapshot_sha256 TEXT NOT NULL,
    retrieved_at TEXT NOT NULL,
    PRIMARY KEY (archive_sha256, cik),
    FOREIGN KEY (cik, snapshot_sha256) REFERENCES sec_company_snapshot (cik, sha256)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS sec_partial_bulk_fact_receipt (
    archive_etag TEXT NOT NULL,
    archive_bytes INTEGER NOT NULL,
    cik TEXT NOT NULL,
    snapshot_sha256 TEXT NOT NULL,
    retrieved_at TEXT NOT NULL,
    PRIMARY KEY (archive_etag, archive_bytes, cik),
    FOREIGN KEY (cik, snapshot_sha256) REFERENCES sec_company_snapshot (cik, sha256)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS sec_company_refresh (
    cik TEXT PRIMARY KEY,
    checked_at TEXT NOT NULL
) WITHOUT ROWID;
"""
_SNAPSHOT_UPSERT = """
INSERT INTO sec_company_snapshot VALUES (?, ?, ?, ?, ?)
ON CONFLICT (cik, sha256) DO UPDATE SET retrieved_at = excluded.retrieved_at
WHERE excluded.retrieved_at < sec_company_snapshot.retrieved_at
"""
_FACT_UPSERT = """
INSERT INTO sec_reported_fact (
    cik, taxonomy, concept, unit, period_start, period_end, accession, form, filed_at, value,
    observed_at, snapshot_sha256
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT DO UPDATE SET observed_at = excluded.observed_at, snapshot_sha256 = excluded.snapshot_sha256
WHERE excluded.observed_at < sec_reported_fact.observed_at
"""


def _canonical_decimal(value):
    number = _exact_number(value)
    if number is None:
        return None
    if not value:
        return "0"
    return number.rstrip("0").rstrip(".") if "." in number else number


def _observations(facts, header):
    received = header["retrieved_at"]
    for taxonomy, permitted in _TAGS.items():
        tagged = facts.get(taxonomy)
        if not isinstance(tagged, dict):
            continue
        if taxonomy == "us-gaap" and (revenue := US_GAAP_ISSUER_REVENUE.get(header["cik"])):
            permitted = permitted | {revenue}
        for concept in permitted & tagged.keys():
            units = tagged[concept].get("units") if isinstance(tagged[concept], dict) else None
            if not isinstance(units, dict):
                continue
            for unit, rows in units.items():
                if not unit or len(unit) > 32 or not isinstance(rows, list):
                    continue
                for observation in rows:
                    key = _filing_key(observation)
                    if key is None:
                        continue
                    accession, form, filed = key
                    start, end = observation.get("start", ""), observation.get("end")
                    if (form not in _FORMS or not _ACCESSION.fullmatch(accession)
                            or not valid_filing_date(filed) or not valid_filing_date(end)
                            or not end <= filed <= received[:10]
                            or ("start" in observation and (not valid_filing_date(start) or start >= end))):
                        continue
                    value = _canonical_decimal(observation.get("val"))
                    if value is not None:
                        yield (
                            header["cik"], taxonomy, concept, unit, start, end, accession, form, filed, value,
                            received, header["raw_sha256"],
                        )


def _validate_snapshot_clock(retrieved_at, now):
    if _receipt_clock(retrieved_at) > _receipt_clock(now or utc_now()):
        raise ValueError("Use the original SEC acquisition timestamp.")


def _company_facts(cik, raw, retrieved_at):
    if (not isinstance(cik, str) or _CIK.fullmatch(cik) is None or int(cik) == 0
            or type(raw) is not bytes or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES):
        raise ValueError("A bounded SEC Company Facts snapshot is required.")
    payload = json.loads(raw, parse_float=Decimal)
    reported = payload.get("cik") if type(payload) is dict else None
    if isinstance(reported, str) and re.fullmatch(r"[0-9]{1,10}", reported, re.ASCII):
        reported = int(reported)
    if type(reported) is not int or reported != int(cik) or type(payload.get("facts")) is not dict:
        raise ValueError("SEC Company Facts must belong to the requested issuer.")
    header = {"cik": cik, "raw_sha256": sha256(raw).hexdigest(), "retrieved_at": retrieved_at,
              "source_url": f"{SEC_FACTS_BASE}{cik}.json"}
    return header, payload["facts"]


class MarketHistory:
    """Retain distinct source versions and index their original financial observations."""

    def __init__(self, database):
        self.database = Path(database)

    @staticmethod
    def _index(connection, header, raw, *, facts=None):
        cik, digest, retrieved = (header[key] for key in ("cik", "raw_sha256", "retrieved_at"))
        existing = connection.execute(
            "SELECT retrieved_at FROM sec_company_snapshot WHERE cik = ? AND sha256 = ?", (cik, digest),
        ).fetchone()
        if existing is not None and existing[0] <= retrieved:
            return False
        if facts is None:
            facts = json.loads(raw, parse_float=Decimal)["facts"]
        connection.execute(_SNAPSHOT_UPSERT, (
            cik, digest, retrieved, header["source_url"], gzip.compress(raw, compresslevel=5, mtime=0),
        ))
        connection.executemany(_FACT_UPSERT, _observations(facts, header))
        return True

    def index_receipts(self, directory, *, now=None):
        """Retryable per-issuer ingestion. Already indexed or missing receipts are inexpensive."""
        receipts = _FinancialReceipts(directory)
        now = now or utc_now()
        imported, unavailable = [], []
        with closing(sqlite3.connect(self.database)) as connection:
            connection.execute("PRAGMA foreign_keys = ON")
            connection.executescript(_SCHEMA)
            for cik in COMPANIES_BY_CIK:
                snapshot = receipts.company_facts_snapshot(cik, now)
                if snapshot is None:
                    unavailable.append(cik)
                    continue
                header, raw = snapshot
                with connection:
                    if self._index(connection, header, raw):
                        imported.append(cik)
        return {"indexed": imported, "without_verified_receipts": unavailable}

    def index_company_facts(self, cik, raw, *, retrieved_at, now=None):
        """Retain original verified SEC bytes acquired for a wider-market listing."""
        _validate_snapshot_clock(retrieved_at, now)
        header, facts = _company_facts(cik, raw, retrieved_at)
        with closing(sqlite3.connect(self.database, timeout=0.25)) as connection:
            connection.execute("PRAGMA foreign_keys = ON")
            connection.executescript(_SCHEMA)
            with connection:
                added = self._index(connection, header, raw, facts=facts)
                connection.execute("""
                    INSERT INTO sec_company_refresh (cik,checked_at) VALUES (?,?)
                    ON CONFLICT (cik) DO UPDATE SET checked_at = excluded.checked_at
                    WHERE excluded.checked_at > sec_company_refresh.checked_at
                """, (cik, retrieved_at))
                return added

    def last_verified_at(self, cik):
        """A repeat source check advances freshness without relabeling the original bytes."""
        if not self.database.is_file():
            return None
        with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
            retained, = connection.execute("SELECT max(retrieved_at) FROM sec_company_snapshot WHERE cik=?", (cik,)).fetchone()
            if connection.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='sec_company_refresh'").fetchone() is None:
                return retained
            check = connection.execute("SELECT checked_at FROM sec_company_refresh WHERE cik=?", (cik,)).fetchone()
        return max(retained or "", check[0]) if check else retained

    def reindex_issuer(self, cik, *, now=None):
        """Fill observations from retained originals without changing acquisition or refresh times."""
        if not isinstance(cik, str) or _CIK.fullmatch(cik) is None or int(cik) == 0:
            raise ValueError("Provide a ten-digit SEC issuer CIK.")
        now = now or utc_now()
        _receipt_clock(now)
        with closing(sqlite3.connect(self.database, timeout=0.25)) as connection:
            connection.execute("PRAGMA foreign_keys = ON")
            snapshots = connection.execute("""
                SELECT sha256, retrieved_at, source_url, compressed_json
                FROM sec_company_snapshot WHERE cik = ? AND retrieved_at <= ?
                ORDER BY retrieved_at, sha256
            """, (cik, now))
            count = 0
            for digest, retrieved, source_url, compressed in snapshots:
                if len(compressed) > MAX_COMPANY_FACTS_BYTES:
                    raise ValueError("The retained SEC snapshot exceeds its byte limit.")
                with gzip.GzipFile(fileobj=BytesIO(compressed)) as payload:
                    raw = payload.read(MAX_COMPANY_FACTS_BYTES + 1)
                header, facts = _company_facts(cik, raw, retrieved)
                if header["raw_sha256"] != digest or header["source_url"] != source_url:
                    raise ValueError("The retained SEC snapshot has an invalid source or checksum.")
                with connection:
                    connection.executemany(_FACT_UPSERT, _observations(facts, header))
                count += 1
            return count

    def index_bulk_zip(self, source, *, retrieved_at, ciks=None, now=None):
        """Stream an operator-acquired SEC Company Facts ZIP, one issuer per transaction."""
        _validate_snapshot_clock(retrieved_at, now)
        selected = None if ciks is None else frozenset(ciks)
        if selected is not None and any(not isinstance(cik, str) or _CIK.fullmatch(cik) is None or int(cik) == 0 for cik in selected):
            raise ValueError("Use ten-digit SEC CIKs to select issuer snapshots.")
        indexed, present, invalid = [], [], set()
        with Path(source).open("rb") as stream:
            digest = sha256()
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
            archive_sha = digest.hexdigest()
            with zipfile.ZipFile(stream) as package, closing(sqlite3.connect(self.database)) as connection:
                entries = {}
                for member in package.infolist():
                    match = _BULK_MEMBER.fullmatch(member.filename)
                    if match is None or selected is not None and match[1] not in selected:
                        continue
                    cik = match[1]
                    if cik in entries or not 0 < member.file_size <= MAX_COMPANY_FACTS_BYTES:
                        invalid.add(cik)
                    entries.setdefault(cik, member)

                connection.execute("PRAGMA foreign_keys = ON")
                connection.executescript(_SCHEMA)
                for cik in sorted(entries.keys() - invalid):
                    try:
                        with package.open(entries[cik]) as entry:
                            raw = entry.read(MAX_COMPANY_FACTS_BYTES + 1)
                        header, facts = _company_facts(cik, raw, retrieved_at)
                    except (OSError, ValueError, EOFError, RecursionError, RuntimeError, zipfile.BadZipFile, zlib.error):
                        invalid.add(cik)
                        continue
                    with connection:
                        added = self._index(connection, header, raw, facts=facts)
                        connection.execute("""
                            INSERT INTO sec_bulk_fact_receipt VALUES (?, ?, ?, ?)
                            ON CONFLICT(archive_sha256, cik) DO UPDATE SET retrieved_at = excluded.retrieved_at
                            WHERE excluded.retrieved_at < sec_bulk_fact_receipt.retrieved_at
                        """, (archive_sha, cik, header["raw_sha256"], retrieved_at))
                    (indexed if added else present).append(cik)
        return {"archive_sha256": archive_sha, "source_url": SEC_FACTS_BULK, "indexed": indexed, "already_indexed": present,
                "invalid": sorted(invalid), "missing": sorted(selected - entries.keys()) if selected is not None else []}

    def coverage(self):
        """Coverage describes indexed observations, including repeated fiscal periods across filings."""
        with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
            return connection.execute("""
                SELECT cik, COUNT(*), MIN(period_end), MAX(period_end), COUNT(DISTINCT accession)
                FROM sec_reported_fact GROUP BY cik ORDER BY cik
            """).fetchall()

    def screen_inputs(self, *, observed_through, since, concepts, limit, industry=None, include_instants=False):
        """Read recent normalized facts in one snapshot, without individual SEC requests."""
        placeholders = ','.join('?' for _ in concepts)
        sources = "sec_company_snapshot a"
        eligible = "a.retrieved_at <= ?"
        selection = (observed_through,)
        industry_fields = ""
        if industry is not None:
            sources += " JOIN sec_current_industry i ON i.cik = a.cik"
            eligible += " AND i.code = ? AND i.checked_at BETWEEN ? AND ?"
            selection += industry
            industry_fields = ",s.industry_name,s.industry_checked_at"
        scope_fields = "a.cik, i.name AS industry_name, i.checked_at AS industry_checked_at" if industry else "a.cik"
        duration_filter = "" if include_instants else "AND f.period_start != ''"
        with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
            connection.row_factory = sqlite3.Row
            connection.execute("BEGIN")
            universe = connection.execute(f"SELECT count(DISTINCT a.cik) FROM {sources} WHERE {eligible}", selection).fetchone()[0]
            inputs = connection.execute(f"""
                WITH selected AS (
                    SELECT {scope_fields} FROM {sources} WHERE {eligible}
                    GROUP BY a.cik ORDER BY max(a.retrieved_at) DESC,a.cik LIMIT ?
                )
                SELECT f.cik,f.taxonomy,f.concept,f.unit,f.period_start,f.period_end,
                       f.accession,f.form,f.filed_at,f.value,f.observed_at{industry_fields}
                FROM selected s JOIN sec_reported_fact f ON f.cik = s.cik
                WHERE f.concept IN ({placeholders}) AND f.period_end >= ? {duration_filter}
                    AND f.observed_at <= ?
                ORDER BY f.cik,f.taxonomy,f.concept,f.unit,f.period_end DESC,f.filed_at DESC
            """, (*selection, limit, *concepts, since, observed_through)).fetchall()
        return universe, inputs

    def latest_snapshot(self, cik, now):
        """Supply a bounded copy for the reader to revalidate when its primary receipt is unavailable."""
        try:
            with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
                snapshot = connection.execute("""
                    SELECT sha256, retrieved_at, source_url, compressed_json FROM sec_company_snapshot
                    WHERE cik = ? AND retrieved_at <= ? AND length(compressed_json) <= ?
                    ORDER BY retrieved_at DESC, sha256 LIMIT 1
                """, (cik, now, MAX_COMPANY_FACTS_BYTES)).fetchone()
            if snapshot is None:
                return None
            digest, retrieved_at, source_url, compressed = snapshot
            with gzip.GzipFile(fileobj=BytesIO(compressed)) as content:
                raw = content.read(MAX_COMPANY_FACTS_BYTES + 1)
            return {"source_url": source_url, "retrieved_at": retrieved_at, "raw_sha256": digest}, raw
        except (sqlite3.Error, OSError, EOFError, TypeError, zlib.error):
            return None

    def series(self, cik, taxonomy, concept, unit, *, through_filing_date, known_by=None):
        """Return reported versions visible by filing date, optionally bounded by verified acquisition."""
        if not valid_filing_date(through_filing_date):
            raise ValueError("Provide a filing date in YYYY-MM-DD format.")
        if known_by is not None:
            _receipt_clock(known_by)
        with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
            connection.row_factory = sqlite3.Row
            rows = connection.execute("""
                SELECT period_start, period_end, accession, form, filed_at, value, observed_at, snapshot_sha256
                FROM sec_reported_fact
                WHERE cik = ? AND taxonomy = ? AND concept = ? AND unit = ?
                    AND filed_at <= ? AND (? IS NULL OR observed_at <= ?)
                ORDER BY period_end DESC, period_start DESC, filed_at DESC, accession DESC, value
            """, (cik, taxonomy, concept, unit, through_filing_date, known_by, known_by))
            return [
                {**row, "filing_url": filing_url(cik, row["accession"], row["accession"] + "-index.html")}
                for row in rows
            ]


def main(argv=None):
    """CLI: index receipts, a companyfacts bulk zip, or replay retained originals; print a JSON coverage report."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--receipt-directory", type=Path)
    source.add_argument("--companyfacts-zip", type=Path)
    source.add_argument("--reindex-issuer", action="append", metavar="CIK")
    parser.add_argument("--retrieved-at", help="Original UTC acquisition time for the SEC bulk download")
    parser.add_argument("--cik", action="append", help="Limit a bulk import to these SEC issuers")
    args = parser.parse_args(argv)
    archive = MarketHistory(args.database)
    if args.reindex_issuer is not None:
        if args.retrieved_at is not None or args.cik is not None or not args.database.is_file():
            parser.error("Choose an existing archive and supply issuer CIKs with --reindex-issuer.")
        report = {"replayed_originals": {cik: archive.reindex_issuer(cik) for cik in dict.fromkeys(args.reindex_issuer)}}
    elif args.companyfacts_zip is not None:
        if args.retrieved_at is None:
            parser.error("Supply the original bulk archive retrieval time with --retrieved-at.")
        report = archive.index_bulk_zip(args.companyfacts_zip, retrieved_at=args.retrieved_at, ciks=args.cik)
    else:
        if args.retrieved_at is not None or args.cik is not None:
            parser.error("Select --companyfacts-zip to supply a bulk timestamp or issuer filter.")
        report = archive.index_receipts(args.receipt_directory.resolve())
    report["coverage"] = [
        {"cik": cik, "observations": count, "first_period": first, "latest_period": latest, "filings": filings}
        for cik, count, first, latest, filings in archive.coverage()
    ]
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
