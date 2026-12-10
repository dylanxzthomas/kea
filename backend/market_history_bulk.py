"""Import selected issuers from a consistent version of SEC's Company Facts ZIP.

Design: docs/design/data-sources.md
"""

import argparse
from contextlib import closing
from dataclasses import dataclass
from io import SEEK_CUR, SEEK_END, SEEK_SET
import json
import os
from pathlib import Path
import re
import sqlite3
from urllib import error, request
import zipfile
import zlib

from .market_history import (MarketHistory, SEC_FACTS_BULK, _BULK_MEMBER, _CIK, _SCHEMA,
                             _company_facts, _validate_snapshot_clock)
from .research_api import MAX_COMPANY_FACTS_BYTES, NoRedirect, ResearchError, SECClient, utc_now, validate_user_agent


_SUFFIX = 65_557  # ZIP end record, plus its maximum optional comment.
_MAX_ARCHIVE = 4_000_000_000
_MAX_READ = 16 * 1024**2
_DEFAULT_BUDGET = 96 * 1024**2
_MAX_BUDGET = 250 * 1024**2
_MAX_ISSUERS = 200
_RANGE = re.compile(r"bytes ([0-9]+)-([0-9]+)/([0-9]+)\Z", re.ASCII)
_STRONG_ETAG = re.compile(r'"[!#-~]{1,180}"\Z', re.ASCII)


class SECArchiveUnavailable(ResearchError):
    """The original archive could not be read as one bounded version."""


@dataclass(frozen=True)
class Page:
    """One fetched byte range of the remote ZIP: start offset, total archive length, strong ETag and bytes."""
    start: int
    length: int
    tag: str
    body: bytes


class SECCompanyFactsArchive:
    """Seekable, read-only view of one verified SEC archive, one cached range at a time."""

    def __init__(self, sec, *, maximum_bytes=_DEFAULT_BUDGET, now=utc_now, opener=None):
        if type(maximum_bytes) is not int or not _SUFFIX <= maximum_bytes <= _MAX_BUDGET:
            raise ValueError("Set a bounded SEC archive download size.")
        self.sec = sec
        self.sec.user_agent = validate_user_agent(sec.user_agent)
        self.opener = opener or request.build_opener(NoRedirect())
        self.maximum_bytes = maximum_bytes
        self.transferred_bytes = 0
        self.position = 0
        self.page = self._fetch(f"bytes=-{_SUFFIX}", expected=None)
        self.archive_etag = self.page.tag
        self.archive_bytes = self.page.length
        self.retrieved_at = now()

    def _fetch(self, range_value, *, expected):
        size = _SUFFIX if expected is None else expected[1] - expected[0] + 1
        if not 0 < size <= _MAX_READ or self.transferred_bytes + size > self.maximum_bytes:
            raise SECArchiveUnavailable("The SEC archive download limit was reached.")
        headers = {"User-Agent": self.sec.user_agent, "Accept": "application/zip", "Accept-Encoding": "identity",
                   "Range": range_value}
        if expected is not None:
            headers["If-Match"] = self.archive_etag
        deadline = self.sec.monotonic() + 24
        try:
            self.sec.throttle.wait(deadline=deadline, monotonic=self.sec.monotonic)
            req = request.Request(SEC_FACTS_BULK, headers=headers)
            with self.opener.open(req, timeout=12) as reply:
                tag = reply.headers.get("ETag", "")
                matched = _RANGE.fullmatch(reply.headers.get("Content-Range", ""))
                if reply.status != 206 or matched is None or _STRONG_ETAG.fullmatch(tag) is None:
                    raise SECArchiveUnavailable("SEC did not return a versioned partial archive.")
                offset, end, length = map(int, matched.groups())
                if not 0 <= offset <= end < length <= _MAX_ARCHIVE or end - offset + 1 != size:
                    raise SECArchiveUnavailable("The SEC archive range did not match its declared bounds.")
                if expected is None:
                    if end != length - 1 or offset != length - size:
                        raise SECArchiveUnavailable("The SEC archive footer did not match its byte range.")
                elif (offset, end, length, tag) != (*expected, self.archive_bytes, self.archive_etag):
                    raise SECArchiveUnavailable("The original SEC archive changed during the read.")
                body = self.sec._read_before_deadline(reply, SEC_FACTS_BULK, deadline, maximum_bytes=size)
        except error.HTTPError as error_response:
            error_response.close()
            raise SECArchiveUnavailable("The SEC archive range could not be downloaded.") from None
        except (OSError, OverflowError, ValueError, ResearchError) as failure:
            if isinstance(failure, SECArchiveUnavailable):
                raise
            raise SECArchiveUnavailable("The SEC archive range could not be downloaded or verified.") from None
        if len(body) != size:
            raise SECArchiveUnavailable("The SEC returned an incomplete archive range.")
        self.transferred_bytes += size
        return Page(offset, length, tag, body)

    def seek(self, offset, whence=SEEK_SET):
        """File-like seek within the remote archive; no network access."""
        base = {SEEK_SET: 0, SEEK_CUR: self.position, SEEK_END: self.archive_bytes}[whence]
        if base + offset < 0:
            raise OSError("Cannot seek before the archive start.")
        self.position = base + offset
        return self.position

    def seekable(self):
        return True

    def tell(self):
        return self.position

    def prepare(self, start, length):
        """Make sure bytes [start, start+length) are in the current page, fetching that range if not."""
        end = min(start + length, self.archive_bytes)
        if start < self.page.start or end > self.page.start + len(self.page.body):
            self.page = self._fetch(f"bytes={start}-{end - 1}", expected=(start, end - 1))

    def read(self, size=-1):
        """File-like read from the current position, fetching byte ranges as needed."""
        end = self.archive_bytes if size < 0 else min(self.position + size, self.archive_bytes)
        if end <= self.position:
            return b""
        self.prepare(self.position, end - self.position)
        relative = self.position - self.page.start
        data = self.page.body[relative:relative + end - self.position]
        self.position = end
        return data


def index_selected_archive(history, package_source, ciks, *, now=utc_now):
    """Verify ZIP, issuer and snapshot independently. Finish each valid issuer atomically."""
    selected = frozenset(ciks)
    if not 1 <= len(selected) <= _MAX_ISSUERS or any(not isinstance(cik, str) or not _CIK.fullmatch(cik) or int(cik) == 0 for cik in selected):
        raise ValueError("Choose 1–200 exact ten-digit SEC issuer CIKs.")
    retrieved = package_source.retrieved_at
    _validate_snapshot_clock(retrieved, now())
    indexed, present, invalid = [], [], set()
    with zipfile.ZipFile(package_source) as package, closing(sqlite3.connect(history.database, timeout=5)) as database:
        members = {}
        for member in package.infolist():
            match = _BULK_MEMBER.fullmatch(member.filename)
            if match is None or match[1] not in selected:
                continue
            cik = match[1]
            if (cik in members or not 0 < member.file_size <= MAX_COMPANY_FACTS_BYTES
                    or not 0 < member.compress_size <= _MAX_READ - 4096 or member.flag_bits & 1):
                invalid.add(cik)
            members.setdefault(cik, member)
        database.execute("PRAGMA foreign_keys=ON")
        database.executescript(_SCHEMA)
        ordered = sorted(members.keys() - invalid, key=lambda cik: members[cik].header_offset)
        for cik in ordered:
            version = (package_source.archive_etag, package_source.archive_bytes, cik)
            if database.execute("SELECT 1 FROM sec_partial_bulk_fact_receipt WHERE archive_etag=? AND archive_bytes=? AND cik=?", version).fetchone():
                present.append(cik)
                continue
            member = members[cik]
            try:
                # ZIP reads a small header, then the compressed member. One byte range serves both.
                package_source.prepare(member.header_offset, member.compress_size + 4096)
                with package.open(member) as stream:
                    raw = stream.read(MAX_COMPANY_FACTS_BYTES + 1)
                header, facts = _company_facts(cik, raw, retrieved)
            except SECArchiveUnavailable:
                raise
            except (OSError, ValueError, EOFError, RecursionError, RuntimeError, zipfile.BadZipFile, zlib.error):
                invalid.add(cik)
                continue
            with database:
                added = history._index(database, header, raw, facts=facts)
                database.execute("INSERT OR IGNORE INTO sec_partial_bulk_fact_receipt VALUES (?, ?, ?, ?, ?)",
                                 (*version, header["raw_sha256"], retrieved))
            (indexed if added else present).append(cik)
    return {"source_url": SEC_FACTS_BULK, "archive_etag": package_source.archive_etag,
            "archive_bytes": package_source.archive_bytes, "transferred_bytes": package_source.transferred_bytes,
            "indexed": sorted(indexed), "already_indexed": sorted(present),
            "invalid": sorted(invalid), "missing": sorted(selected - members.keys())}


def main(argv=None):
    """CLI: index the given CIKs from SEC's Company Facts ZIP into the market-history database and print a JSON report."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, type=Path)
    parser.add_argument("--cik", action="append", required=True)
    parser.add_argument("--byte-budget", type=int, default=_DEFAULT_BUDGET)
    args = parser.parse_args(argv)
    try:
        sec = SECClient(os.environ.get("SEC_USER_AGENT", ""))
        package = SECCompanyFactsArchive(sec, maximum_bytes=args.byte_budget)
        report = index_selected_archive(MarketHistory(args.database), package, args.cik)
    except (ResearchError, OSError, ValueError, sqlite3.Error, zipfile.BadZipFile) as failure:
        parser.error(str(failure))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
