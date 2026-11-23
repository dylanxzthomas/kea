"""Index source-linked SEC history from the private service's verified Company Facts receipts."""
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
import zlib

from .financial_history import (
    METRICS, SUPPLEMENTAL_METRICS, _ACCESSION, _ANNUAL_FORMS, _BALANCE_TAGS, _CASH_FLOW_TAGS,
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
        with connection:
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
                if self._index(connection, header, raw):
                    imported.append(cik)
        return {"indexed": imported, "without_verified_receipts": unavailable}

    def index_company_facts(self, cik, raw, *, retrieved_at, now=None):
        """Retain original verified SEC bytes acquired for a wider-market listing."""
        if (not isinstance(cik, str) or _CIK.fullmatch(cik) is None or int(cik) == 0
                or type(raw) is not bytes or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES
                or _receipt_clock(retrieved_at) > _receipt_clock(now or utc_now())):
            raise ValueError("A bounded SEC snapshot and valid acquisition time are required.")
        payload = json.loads(raw, parse_float=Decimal)
        if (type(payload) is not dict or type(payload.get("cik")) is not int
                or payload["cik"] != int(cik) or type(payload.get("facts")) is not dict):
            raise ValueError("SEC Company Facts must belong to the requested issuer.")
        header = {"cik": cik, "raw_sha256": sha256(raw).hexdigest(), "retrieved_at": retrieved_at,
                  "source_url": f"{SEC_FACTS_BASE}{cik}.json"}
        with closing(sqlite3.connect(self.database, timeout=0.25)) as connection:
            connection.execute("PRAGMA foreign_keys = ON")
            connection.executescript(_SCHEMA)
            return self._index(connection, header, raw, facts=payload["facts"])

    def coverage(self):
        """Coverage describes indexed observations, including repeated fiscal periods across filings."""
        with closing(sqlite3.connect(self.database.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
            return connection.execute("""
                SELECT cik, COUNT(*), MIN(period_end), MAX(period_end), COUNT(DISTINCT accession)
                FROM sec_reported_fact GROUP BY cik ORDER BY cik
            """).fetchall()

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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    parser.add_argument("--receipt-directory", type=Path, required=True)
    args = parser.parse_args(argv)
    archive = MarketHistory(args.database)
    report = archive.index_receipts(args.receipt_directory.resolve())
    report["coverage"] = [
        {"cik": cik, "observations": count, "first_period": first, "latest_period": latest, "filings": filings}
        for cik, count, first, latest, filings in archive.coverage()
    ]
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
