"""Reader-service tests: refresh never has source/model/reviewer capabilities."""
import io
import json
import unittest

from backend.pilot_api import PublishedResearchService
from backend.research_api import make_handler, ResearchError

NOW = '2026-11-18T22:00:00Z'


class Reader:
    def __init__(self, rows):
        self.rows, self.calls = rows, []

    def list_published(self, company_id, *, at):
        self.calls.append(company_id)
        return self.rows


def export(record, *, company, now):
    if record == 'invalid':
        raise ValueError('private operator path: /secret')
    return {'id': record, 'symbol': company['symbol'], 'published_at': NOW,
            'is_demo': False, 'coverage': 'source_excerpt'}


class PilotAPITests(unittest.TestCase):
    def service(self, reader, exporter=export):
        return PublishedResearchService(reader, exporter=exporter, now=lambda: NOW)

    def test_live_reads_only_requested_companies_and_deduplicates(self):
        reader = Reader(['one', 'one'])
        feed = self.service(reader).feed(['NVDA', 'NVDA'], 'live')
        self.assertEqual(reader.calls, ['0001045810'])
        self.assertEqual(len(feed['items']), 1)
        self.assertEqual(feed['mode'], 'live')
        self.assertEqual(feed['generated_at'], NOW)

    def test_rejected_publication_cannot_leak_or_hide_valid_neighbor(self):
        feed = self.service(Reader(['invalid', 'valid'])).feed(['NVDA'], 'live')
        self.assertEqual([r['id'] for r in feed['items']], ['valid'])
        self.assertIn('withheld', ' '.join(feed['warnings']))
        self.assertNotIn('/secret', json.dumps(feed))

    def test_empty_live_never_becomes_demo(self):
        feed = self.service(Reader([])).feed(['NVDA'], 'live')
        self.assertEqual(feed['items'], [])
        self.assertEqual(feed['mode'], 'live')

    def test_demo_never_touches_repository(self):
        reader = Reader([])
        feed = self.service(reader).feed(['NVDA'], 'demo')
        self.assertTrue(feed['items'][0]['is_demo'])
        self.assertEqual(reader.calls, [])

    def test_forged_mode_company_and_coverage_withheld(self):
        for mutation in ({'is_demo': True}, {'symbol': 'MSFT'}, {'coverage': 'metadata_only'}):
            def forged(record, *, company, now):
                return export(record, company=company, now=now) | mutation
            self.assertEqual(self.service(Reader(['a']), forged).feed(['NVDA'], 'live')['items'], [])

    def test_store_failure_is_bounded_and_never_triggers_source_fallback(self):
        class Failed:
            def list_published(self, company_id, *, at):
                raise RuntimeError('private connection details')
        feed = self.service(Failed()).feed(['NVDA'], 'live')
        self.assertEqual(feed['items'], [])
        self.assertNotIn('private connection', json.dumps(feed))
        self.assertIn('could not be loaded', ' '.join(feed['warnings']))

    def test_invalid_requests_rejected_before_store(self):
        reader = Reader([])
        for symbols, mode in (([], 'live'), (['INVALID'], 'live'), (['NVDA'], 'other')):
            with self.assertRaises(ResearchError):
                self.service(reader).feed(symbols, mode)
        self.assertEqual(reader.calls, [])

    def test_actual_http_handler_exposes_no_write_or_generation_route(self):
        class Socket:
            def __init__(self, path):
                self.input = io.BytesIO(f'GET {path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n'.encode())
                self.output = bytearray()
            def makefile(self, *args): return self.input
            def sendall(self, data): self.output.extend(data)
            def settimeout(self, seconds): pass
        service = self.service(Reader([]))
        for path, expected in (('/v1/feed?symbols=NVDA&mode=live', 200), ('/review', 404), ('/generate', 404)):
            sock = Socket(path)
            make_handler(service)(sock, ('127.0.0.1', 1), object())
            head, body = bytes(sock.output).split(b'\r\n\r\n', 1)
            self.assertEqual(int(head.split(b' ')[1]), expected)
            if expected == 200:
                self.assertEqual(json.loads(body)['items'], [])
