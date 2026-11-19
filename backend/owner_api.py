"""Opt-in authenticated loopback inspection of unpublished private owner drafts.

Reads existing SQLite snapshots only. No source/model/budget/writer capabilities.
"""
from __future__ import annotations

import argparse
import hmac
import json
import os
from pathlib import Path
import re
from urllib.parse import parse_qs, urlsplit

from .http_limits import BoundedHTTPServer, RateLimits, RequestLimiter
from .owner_projection import (
    MAX_OWNER_RESPONSE_BYTES, OWNER_WARNINGS, OwnerUnavailable,
    project_owner_draft, project_summary,
)
from .research_api import COMPANIES, COMPANY_BY_SYMBOL, make_handler as reader_handler, utc_now
from .storage import PilotStore, StorageError


_VERSION = re.compile(r"research:[0-9a-f]{64}\Z", re.ASCII)
_TOKEN = re.compile(r"[0-9a-fA-F]{64}\Z", re.ASCII)
TOKEN_ENV = "OWNER_RESEARCH_TOKEN"
# Cold catalog/lists/desk reads plus one bounded refresh and navigation can
# exceed the reader's twelve-token burst. Sustained/global limits stay shared.
OWNER_RATE_LIMITS = RateLimits(peer_burst=32)


def _version_id(value):
    if not isinstance(value, str) or not _VERSION.fullmatch(value):
        raise ValueError("Invalid version identity.")
    return value


class DatabaseOwnerReader:
    """Bounded reads in one read transaction, including publication absence.

    The service receives this capability rather than a writable PilotStore.
    Insertion order is deliberate: generation clocks are not a SQL sort key.
    """
    def __init__(self, path):
        self.path = Path(path)

    def list_versions(self, company_id, *, limit=3):
        if type(limit) is not int or not 1 <= limit <= 3 or company_id not in {company["cik"] for company in COMPANY_BY_SYMBOL.values()}:
            raise ValueError("Invalid bounded owner lookup.")
        with PilotStore(self.path, read_only=True) as store:
            store.connection.execute("BEGIN")
            rows = store.connection.execute(
                "SELECT CASE WHEN typeof(r.id)='text' AND length(r.id)=73 THEN r.id END "
                "FROM research r WHERE r.company_id=? AND NOT EXISTS "
                "(SELECT 1 FROM publications p WHERE p.version_id=r.id) ORDER BY r.rowid DESC LIMIT ?",
                (company_id, limit + 1),
            ).fetchall()
            versions = []
            for (identifier,) in rows[:limit]:
                _version_id(identifier)
                version = store.get_version(identifier)
                if version is None or version.packet.company_id != company_id:
                    raise StorageError("Stored owner lookup identity is inconsistent.")
                versions.append(version)
            return tuple(versions), len(rows) > limit

    def get_version(self, company_id, version_id):
        _version_id(version_id)
        if company_id not in {company["cik"] for company in COMPANY_BY_SYMBOL.values()}:
            raise ValueError("Invalid company lookup.")
        with PilotStore(self.path, read_only=True) as store:
            store.connection.execute("BEGIN")
            exists = store.connection.execute(
                "SELECT 1 FROM research r WHERE r.id=? AND r.company_id=? AND NOT EXISTS "
                "(SELECT 1 FROM publications p WHERE p.version_id=r.id)", (version_id, company_id),
            ).fetchone()
            if exists is None:
                raise OwnerUnavailable()
            version = store.get_version(version_id)
            if version is None or version.packet.company_id != company_id:
                raise StorageError("Stored owner lookup identity is inconsistent.")
            return version


class OwnerResearchService:
    def __init__(self, reader, *, owner_inspection=False, now=utc_now):
        if owner_inspection is not True:
            raise ValueError("Explicit private owner inspection is required.")
        self.reader, self.now = reader, now

    def companies(self):
        return {"schema_version": "owner-companies-v1", "companies": [dict(company) for company in COMPANIES]}

    def drafts(self, symbol):
        company = COMPANY_BY_SYMBOL[symbol]
        at = self.now()
        versions, has_more = self.reader.list_versions(company["cik"], limit=3)
        return {"schema_version": "owner-drafts-v1", "inspected_at": at, "symbol": symbol,
                "items": [project_summary(version, company=company, now=at) for version in versions],
                "has_more": has_more, "warnings": list(OWNER_WARNINGS)}

    def draft(self, symbol, version_id):
        company = COMPANY_BY_SYMBOL[symbol]
        version = self.reader.get_version(company["cik"], version_id)
        return project_owner_draft(version, company=company, now=self.now())


def make_handler(service, *, token, limiter=None):
    if not isinstance(token, str) or not _TOKEN.fullmatch(token):
        raise ValueError("Configure a dedicated bounded owner session token.")
    Base = reader_handler(service, limiter=RequestLimiter(OWNER_RATE_LIMITS) if limiter is None else limiter)
    class Handler(Base):
        def parse_request(self):
            if not super().parse_request():
                return False
            values = self.headers.get_all("Authorization", [])
            candidate = values[0][7:] if len(values) == 1 and values[0].startswith("Bearer ") else ""
            if self.headers.get_all("Cookie", []) or not _TOKEN.fullmatch(candidate) or not hmac.compare_digest(candidate, token):
                self.send_json(401, {"error": "Private owner authentication is required."})
                return False
            return True

        def send_json(self, status, payload, *, retry_after=None):
            data = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
            if len(data) > MAX_OWNER_RESPONSE_BYTES:
                status, payload = 503, {"error": "Private research exceeds the bounded inspection response."}
            super().send_json(status, payload, retry_after=retry_after)

        def do_GET(self):
            if len(self.path) > 512:
                self.send_json(400, {"error": "The private inspection request is invalid."})
                return
            try:
                target = urlsplit(self.path)
                if target.scheme or target.netloc or target.fragment:
                    raise ValueError()
                if target.path not in {"/owner/v1/companies", "/owner/v1/drafts", "/owner/v1/draft"}:
                    self.send_json(404, {"error": "Endpoint not found."})
                    return
                if target.path == "/owner/v1/companies":
                    if target.query:
                        raise ValueError()
                    self.send_json(200, service.companies())
                    return
                values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
                required = {"symbol"} if target.path.endswith("/drafts") else {"symbol", "version_id"}
                if set(values) != required or any(len(value) != 1 for value in values.values()) or values["symbol"][0] not in COMPANY_BY_SYMBOL:
                    raise ValueError()
                symbol = values["symbol"][0]
                identifier = None if target.path.endswith("/drafts") else _version_id(values["version_id"][0])
            except ValueError:
                self.send_json(400, {"error": "The private inspection request is invalid."})
                return
            try:
                payload = service.drafts(symbol) if identifier is None else service.draft(symbol, identifier)
                self.send_json(200, payload)
            except OwnerUnavailable:
                self.send_json(404, {"error": "This private draft is unavailable.", "action": "open_company_sources"})
            except Exception:
                self.send_json(503, {"error": "Private research could not be verified; retry or inspect company sources."})

        def do_POST(self):
            self.send_json(405, {"error": "Private inspection is read-only."})

    return Handler


def make_server(server_address, service, *, token, limiter=None):
    """Shared loopback owner-server construction; no generation/write capability.

    A custom limiter remains injectable for deterministic tests/operator bounds.
    Handler authentication, framing and bounded worker defaults are unchanged.
    """
    return BoundedHTTPServer(server_address, make_handler(service, token=token, limiter=limiter))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    parser.add_argument("--owner-inspection", action="store_true", help="Explicitly enable privileged private owner inspection; grants no public display permission")
    parser.add_argument("--host", choices=["127.0.0.1", "localhost"], default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8788)
    args = parser.parse_args(argv)
    if not args.owner_inspection or not 1 <= args.port <= 65535:
        parser.error("Explicit --owner-inspection and a valid loopback port are required.")
    token = os.environ.get(TOKEN_ENV, "")
    if not _TOKEN.fullmatch(token):
        parser.error("Set the dedicated OWNER_RESEARCH_TOKEN to 64 hexadecimal characters; never reuse a provider credential.")
    try:
        with PilotStore(args.database, read_only=True):
            pass
    except Exception:
        parser.error("Open an existing compatible local database; no database was created or migrated.")
    service = OwnerResearchService(DatabaseOwnerReader(args.database), owner_inspection=True)
    server = make_server((args.host, args.port), service, token=token)
    print(f"Private owner inspection listening on http://{args.host}:{args.port}; authenticated read-only drafts, no generation or publication.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
