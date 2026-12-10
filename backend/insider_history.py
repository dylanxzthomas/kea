"""As-filed SEC Form 4 non-derivative purchases and sales from quarterly data sets.

Design: docs/design/data-sources.md
"""

import argparse
from collections import defaultdict
from contextlib import closing
import csv
from datetime import date, datetime, timedelta
from decimal import Decimal
from hashlib import file_digest
import io
import json
from pathlib import Path
import re
import sqlite3
from zipfile import BadZipFile, ZipFile
import zlib

from .research_api import filing_url, utc_now


INSIDER_ROUTE = "/owner/v1/listing-insider"
_SOURCE_BASE = "https://www.sec.gov/files/"
_QUARTER = re.compile(r"20[0-9]{2}q[1-4]\Z", re.ASCII)
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z", re.ASCII)
_CIK = re.compile(r"[0-9]{1,10}\Z", re.ASCII)
_ROW_ID = re.compile(r"[0-9]{1,38}\Z", re.ASCII)
_NUMBER = re.compile(r"[0-9]{1,18}(?:\.[0-9]{1,12})?\Z", re.ASCII)
_DATE = re.compile(r"([0-9]{2})-([A-Z]{3})-([0-9]{4})\Z", re.ASCII)
_MONTHS = {month: index for index, month in enumerate("JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC".split(), 1)}
_BOOL = {"0": False, "false": False, "1": True, "true": True}
_DIRECTION = {"P": "A", "S": "D"}
_RELATIONSHIPS = {"Director", "Officer", "TenPercentOwner", "Other"}
_FORM_FIELDS = {"ACCESSION_NUMBER", "FILING_DATE", "DATE_OF_ORIG_SUB", "DOCUMENT_TYPE", "ISSUERCIK", "NOT_SUBJECT_SEC16"}
_OWNER_FIELDS = {"ACCESSION_NUMBER", "RPTOWNERCIK", "RPTOWNERNAME", "RPTOWNER_RELATIONSHIP", "RPTOWNER_TITLE"}
_TRADE_FIELDS = {"ACCESSION_NUMBER", "NONDERIV_TRANS_SK", "TRANS_FORM_TYPE", "SECURITY_TITLE", "TRANS_DATE", "TRANS_CODE",
                 "EQUITY_SWAP_INVOLVED", "TRANS_SHARES", "TRANS_PRICEPERSHARE", "TRANS_ACQUIRED_DISP_CD",
                 "SHRS_OWND_FOLWNG_TRANS", "DIRECT_INDIRECT_OWNERSHIP"}
_SCHEMA = """
CREATE TABLE IF NOT EXISTS insider_archives (
    quarter TEXT PRIMARY KEY, source_url TEXT NOT NULL,
    raw_sha256 TEXT NOT NULL, retrieved_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS insider_trades (
    quarter TEXT NOT NULL REFERENCES insider_archives(quarter) ON DELETE CASCADE,
    cik TEXT NOT NULL, accession TEXT NOT NULL, row_id TEXT NOT NULL,
    filed_at TEXT NOT NULL, trade_day TEXT NOT NULL, payload TEXT NOT NULL,
    PRIMARY KEY (quarter, accession, row_id)
);
CREATE INDEX IF NOT EXISTS insider_issuer_recent ON insider_trades(cik, filed_at DESC, trade_day DESC);
CREATE TABLE IF NOT EXISTS insider_direct_filings (
    cik TEXT NOT NULL, accession TEXT NOT NULL, filed_at TEXT NOT NULL,
    raw_sha256 TEXT NOT NULL, raw_url TEXT NOT NULL, retrieved_at TEXT NOT NULL, raw_xml BLOB NOT NULL,
    payload TEXT NOT NULL,
    PRIMARY KEY (cik, accession)
);
CREATE INDEX IF NOT EXISTS insider_direct_recent ON insider_direct_filings(cik, filed_at DESC);
CREATE TABLE IF NOT EXISTS insider_direct_checks (
    cik TEXT PRIMARY KEY, checked_at TEXT NOT NULL, since TEXT NOT NULL,
    examined_filings INTEGER NOT NULL, has_unread_reports INTEGER NOT NULL
);
"""


def _cik(value):
    return value.zfill(10) if _CIK.fullmatch(value) and int(value) else None


def _day(value):
    match = _DATE.fullmatch(value)
    if match is not None and match[2] in _MONTHS:
        try:
            return date(int(match[3]), _MONTHS[match[2]], int(match[1]))
        except ValueError:
            pass
    return None


def _instant(value):
    result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.tzinfo is None:
        raise ValueError("An ownership archive receipt requires a time zone.")
    return result


def _text(value, limit):
    return " ".join(value.split()) if value.isprintable() and 0 < len(value.strip()) <= limit else None


def _decimal(value, *, positive=False):
    if _NUMBER.fullmatch(value) is None or (positive and Decimal(value) <= 0):
        return None
    return value


def _quarter_end(quarter):
    year, number = int(quarter[:4]), int(quarter[-1])
    return date(year + 1, 1, 1) if number == 4 else date(year, 3 * number + 1, 1)


def archive_source(quarter, source):
    """Return `source` if it is the official SEC Form 3/4/5 data-set ZIP URL for `quarter`; else raise ValueError."""
    if not _QUARTER.fullmatch(quarter) or source not in {
        f"{_SOURCE_BASE}{section}/data/insider-transactions-data-sets/{quarter}_form345.zip"
        for section in ("datastandardsinnovation", "structureddata")
    }:
        raise ValueError("Choose the official SEC ownership ZIP for this exact quarter.")
    return source


def _rows(bundle, table, required):
    filename = table + ".tsv"
    matches = [entry for entry in bundle.infolist() if entry.filename == filename]
    if len(matches) != 1 or not 0 < matches[0].file_size <= 100_000_000:
        raise ValueError(f"The SEC archive has an invalid {table} table.")
    with bundle.open(matches[0]) as binary:
        with io.TextIOWrapper(binary, encoding="utf-8-sig", newline="") as stream:
            rows = csv.DictReader(stream, delimiter="\t", quoting=csv.QUOTE_NONE)
            if rows.fieldnames is None or len(set(rows.fieldnames)) != len(rows.fieldnames) or not required <= set(rows.fieldnames):
                raise ValueError(f"The SEC archive has an unsupported {table} schema.")
            for index, row in enumerate(rows):
                if index >= 350_000 or None in row or any(row[field] is None for field in required):
                    raise ValueError(f"The SEC archive has malformed or excessive {table} rows.")
                yield row


def _filings(bundle, quarter, retrieved_at):
    end = _quarter_end(quarter)
    earliest = date(int(quarter[:4]), 3 * (int(quarter[-1]) - 1) + 1, 1) - timedelta(days=7)
    latest = min(end, retrieved_at.date())
    filings = {}
    for row in _rows(bundle, "SUBMISSION", _FORM_FIELDS):
        accession, form = row["ACCESSION_NUMBER"], row["DOCUMENT_TYPE"]
        if form not in {"4", "4/A"} or _BOOL.get(row["NOT_SUBJECT_SEC16"].casefold()) is True:
            continue
        cik, filed_at = _cik(row["ISSUERCIK"]), _day(row["FILING_DATE"])
        if cik is None or filed_at is None or not earliest <= filed_at <= latest or not _ACCESSION.fullmatch(accession):
            continue
        previous = _day(row["DATE_OF_ORIG_SUB"]) if form == "4/A" else None
        filing = {"accession": accession, "filed_at": filed_at.isoformat(), "form": form,
                  "original_filing_date": previous.isoformat() if previous and previous <= filed_at else None,
                  "scheduled_plan": _BOOL.get(row.get("AFF10B5ONE", "").casefold())}
        if filings.setdefault(accession, (cik, filing)) != (cik, filing):
            raise ValueError("The SEC archive contains conflicting submissions for one accession.")
    return filings


def _owners(bundle, filings):
    owners = defaultdict(dict)
    for row in _rows(bundle, "REPORTINGOWNER", _OWNER_FIELDS):
        accession = row["ACCESSION_NUMBER"]
        if accession not in filings:
            continue
        cik, name = _cik(row["RPTOWNERCIK"]), _text(row["RPTOWNERNAME"], 160)
        if cik is None or name is None:
            continue
        roles = sorted(_RELATIONSHIPS.intersection(row["RPTOWNER_RELATIONSHIP"].split(",")))
        owner = {"name": name, "roles": roles, "title": _text(row["RPTOWNER_TITLE"], 160)}
        if owners[accession].setdefault(cik, owner) != owner:
            raise ValueError("The SEC archive contains conflicting owner records.")
    return owners


def _trades(bundle, quarter, retrieved_at):
    filings = _filings(bundle, quarter, retrieved_at)
    owners = _owners(bundle, filings)
    for row in _rows(bundle, "NONDERIV_TRANS", _TRADE_FIELDS):
        accession, row_id, code = row["ACCESSION_NUMBER"], row["NONDERIV_TRANS_SK"], row["TRANS_CODE"]
        if (accession not in owners or len(owners[accession]) > 20 or not _ROW_ID.fullmatch(row_id)
                or row["TRANS_FORM_TYPE"] not in {"", "4"} or code not in _DIRECTION
                or row["TRANS_ACQUIRED_DISP_CD"] != _DIRECTION[code]
                or _BOOL.get(row["EQUITY_SWAP_INVOLVED"].casefold()) is not False):
            continue
        cik, filing = filings[accession]
        parsed = _day(row["TRANS_DATE"])
        security = _text(row["SECURITY_TITLE"], 120)
        shares = _decimal(row["TRANS_SHARES"], positive=True)
        if parsed is None or parsed.isoformat() > filing["filed_at"] or security is None or shares is None:
            continue
        day = parsed.isoformat()
        trade = {"id": accession + ":" + row_id, "transaction_date": day, "code": code,
                 "security_title": security, "shares": shares, "price_per_share": _decimal(row["TRANS_PRICEPERSHARE"]),
                 "shares_after": _decimal(row["SHRS_OWND_FOLWNG_TRANS"]),
                 "ownership": row["DIRECT_INDIRECT_OWNERSHIP"] if row["DIRECT_INDIRECT_OWNERSHIP"] in {"D", "I"} else None,
                 "has_footnotes": any(value for key, value in row.items() if key.endswith("_FN")),
                 "reporting_owners": list(owners[accession].values()), "filing": filing}
        yield quarter, cik, accession, row_id, filing["filed_at"], day, json.dumps(trade, ensure_ascii=False, separators=(",", ":"))


class InsiderHistory:
    """SQLite store of Form 4 trades from SEC quarterly data sets plus direct recent-filing checks."""
    def __init__(self, database):
        self.database = Path(database).resolve()

    def ingest(self, archive, *, quarter, source, retrieved_at):
        """Index one quarterly SEC ownership ZIP; return True if stored, False if unchanged.

        The archive must be at most 24 MB and retrieved after the quarter ended.
        A quarter already stored with the same hash or a newer retrieval time is
        left alone; otherwise its rows are replaced in one transaction.
        """
        source = archive_source(quarter, source)
        captured = _instant(retrieved_at)
        if captured < _instant(_quarter_end(quarter).isoformat() + "T00:00:00Z") or captured > _instant(utc_now()) + timedelta(seconds=60):
            raise ValueError("An SEC ownership archive receipt must be after the quarter and before the current time.")
        archive = Path(archive)
        if not 0 < archive.stat().st_size <= 24_000_000:
            raise ValueError("SEC ownership archive size is outside the ingestion limits.")
        self.database.parent.mkdir(parents=True, exist_ok=True)
        with archive.open("rb") as stream, closing(sqlite3.connect(self.database, timeout=5)) as db:
            digest = file_digest(stream, "sha256").hexdigest()
            db.execute("PRAGMA foreign_keys=ON")
            db.executescript(_SCHEMA)
            with db:
                db.execute("BEGIN IMMEDIATE")
                stored = db.execute("SELECT raw_sha256, retrieved_at FROM insider_archives WHERE quarter = ?", (quarter,)).fetchone()
                if stored and (stored[0] == digest or _instant(stored[1]) >= captured):
                    return False
                db.execute("DELETE FROM insider_archives WHERE quarter = ?", (quarter,))
                db.execute("INSERT INTO insider_archives VALUES (?, ?, ?, ?)", (quarter, source, digest, retrieved_at))
                with ZipFile(stream) as bundle:
                    db.executemany("INSERT INTO insider_trades VALUES (?, ?, ?, ?, ?, ?, ?)", _trades(bundle, quarter, captured))
                return True

    def archived_through(self):
        """Date the newest indexed quarter ends (exclusive), or None if nothing is indexed."""
        if not self.database.is_file():
            return None
        with closing(sqlite3.connect(self.database.as_uri() + "?mode=ro", uri=True, timeout=2)) as db:
            row = db.execute("SELECT quarter FROM insider_archives ORDER BY quarter DESC LIMIT 1").fetchone()
        return _quarter_end(row[0]) if row else None

    def known_direct_filings(self, cik, since):
        with closing(sqlite3.connect(self.database, timeout=5)) as db:
            db.executescript(_SCHEMA)
            return {row[0] for row in db.execute("SELECT accession FROM insider_direct_filings WHERE cik = ? AND filed_at >= ?", (cik, since))}

    def record_direct_check(self, cik, *, received, since, checked_at, examined_filings, has_unread_reports):
        """Store Form 4 filings read directly since the newest archive, and the check's receipt.

        Existing filings are kept. The check row is only replaced by a newer or
        more complete check for the same `since` date, or by a later `since`.
        """
        with closing(sqlite3.connect(self.database, timeout=5)) as db, db:
            db.executemany("""
                INSERT INTO insider_direct_filings VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(cik, accession) DO NOTHING
            """, [(cik, accession, filed_at, digest, source_url, obtained, zlib.compress(raw),
                    json.dumps(trades, separators=(",", ":"), ensure_ascii=False))
                   for accession, filed_at, digest, source_url, obtained, raw, trades in received])
            db.execute("""
                INSERT INTO insider_direct_checks VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(cik) DO UPDATE SET checked_at=excluded.checked_at, since=excluded.since,
                    examined_filings=excluded.examined_filings, has_unread_reports=excluded.has_unread_reports
                WHERE excluded.since > insider_direct_checks.since
                    OR (excluded.since = insider_direct_checks.since AND (
                        excluded.checked_at > insider_direct_checks.checked_at
                        OR (excluded.checked_at = insider_direct_checks.checked_at
                            AND excluded.examined_filings > insider_direct_checks.examined_filings)))
            """, (cik, checked_at, since, examined_filings, int(has_unread_reports)))

    def read(self, listing):
        """Return the sec-insider-history-v1 response for one listing.

        Combines up to 12 archived quarters with directly read recent filings
        (which replace archive rows for the same accession), newest first, at most
        40 transactions with `has_more`. A missing or unreadable database yields
        status 'unavailable'.
        """
        response = {"schema_version": "sec-insider-history-v1", "listing": listing,
                    "status": "unavailable", "archives": [], "transactions": [], "has_more": False}
        if not self.database.is_file():
            return response
        live = None
        recent = []
        try:
            with closing(sqlite3.connect(self.database.as_uri() + "?mode=ro", uri=True, timeout=2)) as db:
                db.execute("BEGIN")
                archives = db.execute("SELECT quarter, source_url, raw_sha256, retrieved_at FROM insider_archives ORDER BY quarter DESC LIMIT 12").fetchall()
                if not archives:
                    return response
                records = db.execute("""
                    WITH distinct_trades AS (
                        SELECT payload, filed_at, trade_day, accession, row_id,
                               row_number() OVER (PARTITION BY accession, row_id ORDER BY quarter DESC) AS rank
                        FROM insider_trades WHERE cik = ? AND quarter >= ?
                    )
                    SELECT payload FROM distinct_trades WHERE rank = 1
                    ORDER BY filed_at DESC, trade_day DESC, accession DESC, row_id DESC LIMIT 41
                """, (listing["cik"], archives[-1][0])).fetchall()
                try:
                    since = _quarter_end(archives[0][0]).isoformat()
                    cik = listing["cik"]
                    live = db.execute("""
                        SELECT checked_at, since, examined_filings, has_unread_reports FROM insider_direct_checks
                        WHERE cik = ? AND since = ?
                    """, (cik, since)).fetchone()
                    recent = db.execute("""
                        SELECT accession, raw_sha256, raw_url, retrieved_at, payload FROM insider_direct_filings
                        WHERE cik = ? AND filed_at >= ? ORDER BY filed_at DESC, accession DESC LIMIT 50
                    """, (cik, since)).fetchall()
                except sqlite3.OperationalError:
                    pass  # Older archives remain readable before the first document refresh.
        except sqlite3.Error:
            return response
        transactions = [json.loads(record[0]) for record in records]
        replaced = {record[0] for record in recent}
        transactions = [row for row in transactions if row["filing"]["accession"] not in replaced]
        for _, digest, raw_url, retrieved_at, payload in recent:
            transactions.extend({**row, "document": {"source_url": raw_url, "sha256": digest, "retrieved_at": retrieved_at}}
                                for row in json.loads(payload))
        transactions.sort(key=lambda row: (row["filing"]["filed_at"], row["transaction_date"], row["id"]), reverse=True)
        has_more = len(transactions) > 40 or len(records) == 41
        transactions = transactions[:40]
        for transaction in transactions:
            filing = transaction["filing"]
            accession = filing["accession"]
            filing["source_url"] = filing_url(listing["cik"], accession, accession + "-index.htm")
        result = {**response, "status": "available", "has_more": has_more,
                "archives": [dict(zip(("quarter", "source_url", "sha256", "retrieved_at"), row, strict=True)) for row in archives],
                "transactions": transactions}
        if live is not None:
            result["recent_check"] = {"checked_at": live[0], "since": live[1], "examined_filings": live[2],
                                      "has_unread_reports": bool(live[3])}
        return result


def main(argv=None):
    """CLI: index one downloaded SEC ownership ZIP into the insider database."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--quarter", required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--retrieved-at", required=True)
    args = parser.parse_args(argv)
    try:
        changed = InsiderHistory(args.database).ingest(args.archive, quarter=args.quarter,
                                                       source=args.source, retrieved_at=args.retrieved_at)
    except (BadZipFile, csv.Error, OSError, ValueError, sqlite3.Error) as error:
        parser.error(str(error))
    print(f"{args.quarter} {'indexed' if changed else 'unchanged'}")


if __name__ == "__main__":
    main()
