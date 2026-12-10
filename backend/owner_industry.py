"""Index original SEC issuer classifications alongside retained financial history.

Design: docs/design/company-research.md
"""
from contextlib import closing
from datetime import timedelta
from pathlib import Path
import re
import sqlite3

from .research_api import ResearchError, valid_iso_timestamp
from .source_documents import _stamp


INDUSTRY_PEERS_ROUTE = "/owner/v1/industry-peers"
SCREEN_INDUSTRIES_ROUTE = "/owner/v1/screen-industries"
INDUSTRY_CLASSIFICATION_SOURCE = "https://www.sec.gov/search-filings/standard-industrial-classification-sic-code-list"
_SUBMISSIONS = "https://data.sec.gov/submissions/CIK"
_CODE = re.compile(r"[0-9]{4}\Z", re.ASCII)
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
_MAX_AGE = timedelta(days=180)
_SCHEMA = """
CREATE TABLE IF NOT EXISTS sec_current_industry (
    cik TEXT PRIMARY KEY,
    code TEXT,
    name TEXT,
    checked_at TEXT NOT NULL
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS sec_current_industry_by_code ON sec_current_industry (code, cik);
"""


def valid_industry_code(code):
    return isinstance(code, str) and code != "0000" and _CODE.fullmatch(code) is not None


def industry_window(now):
    """Return (oldest, latest) timestamps for an acceptable industry check: the 180 days up to `now`."""
    current = _stamp(now)
    return tuple(clock.isoformat(timespec="microseconds").replace("+00:00", "Z") for clock in (current - _MAX_AGE, current))


def industry_metadata(payload):
    """Return {'code', 'name'} from an SEC submissions payload's SIC fields, or None if missing or invalid."""
    code = payload.get("sic")
    title = payload.get("sicDescription")
    if (not valid_industry_code(code)
            or not isinstance(title, str) or not 0 < len(title) <= 160 or not title.isprintable() or not title.strip()):
        return None
    return {"code": code, "name": " ".join(title.split())}


def _evidence(cik, name, checked):
    return {"name": name, "checked_at": checked, "source_url": f"{_SUBMISSIONS}{cik}.json"}


class SECIndustryIndex:
    """Code assignments are dated issuer metadata, not a recommendation or a fundamental comparison."""

    def __init__(self, database):
        self._path = Path(database)

    def retain(self, cik, snapshot, *, now):
        """Record an issuer's current SEC industry (SIC) from a submissions snapshot and return it.

        The snapshot must be for `cik` and not dated after `now`. An older check
        never overwrites a newer one. Returns {} when the issuer is unclassified.
        """
        raw_identity = snapshot.payload.get("cik")
        if (not _CIK.fullmatch(cik) or cik == "0000000000" or type(raw_identity) not in (int, str)
                or not re.fullmatch(r"[0-9]{1,10}", str(raw_identity), re.ASCII) or str(raw_identity).zfill(10) != cik
                or snapshot.acquisition not in {"network", "cached_snapshot"} or not valid_iso_timestamp(snapshot.retrieved_at)
                or _stamp(snapshot.retrieved_at) > _stamp(now)):
            raise ValueError("The source did not establish the expected SEC issuer and check time.")
        captured = _stamp(snapshot.retrieved_at).isoformat(timespec="microseconds").replace("+00:00", "Z")
        industry = industry_metadata(snapshot.payload) or {}
        with closing(sqlite3.connect(self._path, timeout=0.25)) as connection:
            connection.executescript(_SCHEMA)
            with connection:
                connection.execute("""
                    INSERT INTO sec_current_industry (cik, code, name, checked_at) VALUES (?, ?, ?, ?)
                    ON CONFLICT(cik) DO UPDATE SET code = excluded.code, name = excluded.name, checked_at = excluded.checked_at
                    WHERE excluded.checked_at > sec_current_industry.checked_at
                """, (cik, industry.get("code"), industry.get("name"), captured))
        return industry

    def peers(self, listing, catalog, *, now):
        """Return sec-industry-peers-v1: up to 6 listed issuers sharing this listing's SIC code.

        Only classifications checked in the last 180 days and issuers with retained
        financial facts count. Status is 'available', 'unclassified' or
        'unavailable' (not checked recently, or the database is unreadable).
        """
        reply = {"schema_version": "sec-industry-peers-v1", "listing": listing, "classification": None,
                 "classification_source_url": INDUSTRY_CLASSIFICATION_SOURCE, "candidates": [], "status": "unavailable"}
        oldest, latest = industry_window(now)
        cik = listing["cik"]
        try:
            with closing(sqlite3.connect(self._path.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
                connection.execute("BEGIN")
                issuer = connection.execute("""
                    SELECT code, name, checked_at FROM sec_current_industry
                    WHERE cik = ? AND checked_at BETWEEN ? AND ?
                """, (cik, oldest, latest)).fetchone()
                if issuer is None:
                    return reply
                code, name, checked = issuer
                if code is None:
                    return {**reply, "status": "unclassified"}
                matching = connection.execute("""
                    SELECT i.cik, i.name, i.checked_at FROM sec_current_industry i
                    WHERE i.code = ? AND i.cik != ? AND i.checked_at BETWEEN ? AND ?
                    AND EXISTS (SELECT 1 FROM sec_company_snapshot f WHERE f.cik = i.cik AND f.retrieved_at <= ?)
                    ORDER BY i.cik
                """, (code, cik, oldest, latest, now)).fetchall()
        except sqlite3.Error:
            return reply
        names = {member: (label, at) for member, label, at in matching}
        representatives = {}
        for key in sorted(catalog):
            member = key[1]
            if member not in names or member in representatives:
                continue
            representatives[member] = catalog[key]
        available = sorted(representatives.values(), key=lambda item: (item["name"].casefold(), item["symbol"], item["exchange"]))
        candidates = [{"listing": other, "assignment": {"code": code, **_evidence(other["cik"], *names[other["cik"]])}}
                      for other in available[:6]]
        return {**reply, "status": "available", "classification": {"code": code, **_evidence(cik, name, checked)},
                "candidates": candidates}

    def screen_options(self, catalog, *, now):
        """Only offer classifications with original SEC metadata, archived facts and a current listing."""
        available_issuers = {item["cik"] for item in catalog.values()}
        oldest, latest = industry_window(now)
        options = {}
        try:
            with closing(sqlite3.connect(self._path.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
                rows = connection.execute("""
                    SELECT i.cik, i.code, i.name FROM sec_current_industry i
                    WHERE i.code IS NOT NULL AND i.checked_at BETWEEN ? AND ?
                      AND EXISTS (SELECT 1 FROM sec_company_snapshot f WHERE f.cik = i.cik AND f.retrieved_at <= ?)
                    ORDER BY i.checked_at DESC, i.cik
                """, (oldest, latest, now))
                for cik, code, name in rows:
                    if cik in available_issuers:
                        option = options.setdefault(code, {"code": code, "name": name, "archived_listings": 0})
                        option["archived_listings"] += 1
        except sqlite3.Error as error:
            raise ResearchError("SEC industry coverage could not be read.") from error
        return {"schema_version": "sec-reported-screen-industries-v1", "as_of": now,
                "source_url": INDUSTRY_CLASSIFICATION_SOURCE,
                "industries": sorted(options.values(), key=lambda item: (item["name"].casefold(), item["code"]))}

    def included_screen_assignments(self, issuers, *, now):
        """Return original, dated assignments for issuers represented in the export."""
        oldest, latest = industry_window(now)
        with closing(sqlite3.connect(self._path.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.25)) as connection:
            rows = connection.execute("""
                SELECT cik, code, name, checked_at FROM sec_current_industry
                WHERE code IS NOT NULL AND checked_at BETWEEN ? AND ? ORDER BY cik
            """, (oldest, latest))
            return {cik: {"code": code, **_evidence(cik, name, checked)}
                    for cik, code, name, checked in rows if cik in issuers}
