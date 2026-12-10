"""Read-only local pilot reader. Refresh reads published research, never generates it.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

import argparse
from pathlib import Path
from typing import Callable, Protocol

from .http_limits import BoundedHTTPServer

from .research_api import (
    COMPANY_BY_SYMBOL, ResearchError, ResearchService, SECClient, make_handler, utc_now,
)


class PublishedReader(Protocol):
    """Anything that can list currently publishable research for a company."""
    def list_published(self, company_id: str, *, at: str): ...


class PublishedResearchService:
    """Inject a repository/exporter; no source, provider or reviewer capabilities.

    The exporter revalidates review, source permissions and company binding at read
    time. Its return interface is supplied explicitly by the integration owner.
    """
    def __init__(self, reader: PublishedReader, *, exporter: Callable, export_limitations=(), now=utc_now):
        self.reader = reader
        self.exporter = exporter
        self.export_limitations = tuple(export_limitations)
        self.now = now
        self.samples = ResearchService(SECClient())

    def feed(self, symbols: list[str], mode: str) -> dict:
        """Return the /v1/feed payload from stored reviewed publications.

        Demo mode delegates to the sample service. In live mode each publication
        is re-exported; one that fails current checks is withheld with a warning,
        and a load failure for a symbol becomes a generic warning.
        """
        if mode not in {'demo', 'live'} or not symbols or len(symbols) > 8 or any(s not in COMPANY_BY_SYMBOL for s in symbols):
            raise ResearchError('Unsupported feed request.')
        if mode == 'demo':
            return self.samples.feed(symbols, mode)
        at = self.now()
        items, warnings = [], [
            'Pilot coverage: manually reviewed research from supported source excerpts only. '
            'Refresh reads stored publications; it does not scan all filings or run AI. No alerts are running.'
        ]
        warnings.extend(self.export_limitations)
        seen = set()
        for symbol in dict.fromkeys(symbols):
            company = COMPANY_BY_SYMBOL[symbol]
            try:
                publications = self.reader.list_published(company['cik'], at=at)
                for publication in publications:
                    try:
                        brief = self.exporter(publication, company=company, now=at)
                        if brief['is_demo'] or brief['symbol'] != symbol or brief['coverage'] != 'source_excerpt':
                            raise ValueError('Invalid publication mode or company.')
                        if brief['id'] not in seen:
                            items.append(brief)
                            seen.add(brief['id'])
                    except (ValueError, TypeError, KeyError):
                        warnings.append(f'{symbol}: a stored publication failed current review or source checks and was withheld.')
            except Exception:
                # No paths, raw records, provider details or operator identity leak.
                warnings.append(f'{symbol}: stored research could not be loaded. No sample content was substituted.')
        items.sort(key=lambda item: (item['published_at'], item['id']), reverse=True)
        if not items:
            warnings.append('No currently publishable reviewed research for these companies yet.')
        return {'mode': mode, 'generated_at': at, 'items': items, 'warnings': list(dict.fromkeys(warnings))}


class DatabaseReader:
    """Open a separate read-only connection per request/thread; never initialize."""
    def __init__(self, path: Path):
        self.path = path

    def list_published(self, company_id: str, *, at: str):
        """Open the pilot database read-only and return up to 3 publications for a company."""
        from .storage import PilotStore
        with PilotStore(self.path, read_only=True) as store:
            return store.list_published(company_id, at=at, limit=3)


def main():
    """CLI: serve reviewed publications from an existing pilot database on loopback (default port 8787)."""
    parser = argparse.ArgumentParser(description='Read-only local reviewed-research pilot')
    parser.add_argument('--database', type=Path, required=True)
    parser.add_argument('--host', choices=['127.0.0.1', 'localhost'], default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8787)
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error('Port must be between 1 and 65535.')
    from .storage import PilotStore
    from .reader_export import export_brief, READER_EXPORT_LIMITATIONS
    # Opening is a preflight, not a migration or implicit empty database create.
    try:
        with PilotStore(args.database, read_only=True):
            pass
    except Exception:
        parser.error('Open a previously initialized, compatible pilot database; no database was created.')
    service = PublishedResearchService(DatabaseReader(args.database), exporter=export_brief,
                                       export_limitations=READER_EXPORT_LIMITATIONS)
    server = BoundedHTTPServer((args.host, args.port), make_handler(service))
    print(f'Reviewed research reader at http://{args.host}:{args.port}; loopback only, no generation routes.', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
