"""Synthetic end-to-end seam test. No actual SEC/model/user review occurs.

Live-shaped flags are used only in a temporary DB to exercise the public export
boundary. No resulting record is shipped, committed, or presented as real research.
"""
from decimal import Decimal
from pathlib import Path
import tempfile
import unittest

from backend.documents import extract_document
from backend.evidence_adapter import VerifiedSourceMetadata, adapt_document
from backend import research as r
from backend.pilot_api import DatabaseReader, PublishedResearchService
from backend.reader_export import export_brief, READER_EXPORT_LIMITATIONS
from backend.storage import PilotStore
from backend.budget import PilotBudgetLedger
from scripts.check_contracts import validate_response


class PilotRoundtripTests(unittest.TestCase):
    def test_source_review_persistence_and_reader_contract(self):
        quote = 'Fictional test issuer revenue was $12 million.'
        url = 'https://www.sec.gov/Archives/edgar/data/1045810/000104581026999999/fixture.htm'
        document = extract_document(('<html><p>'+quote+'</p></html>').encode(), source_url=url,
                                    published_at='2026-11-17', retrieved_at='2026-11-18T19:00:00Z')
        binding = adapt_document(document, metadata=VerifiedSourceMetadata(
            'sec:0001045810:0001045810-26-999999', 'Fictional test disclosure', 'NVDA', url, '2026-11-17', False),
            permissions=r.SourcePermissions('Authored synthetic test material only; not real external permissions.', True, True, True))
        packet = r.ResearchPacket(binding.company_cik, binding.filing_id, (binding.evidence,), unknowns=binding.limitations)
        budget = PilotBudgetLedger(':memory:', period_start='2026-11-18T00:00:00Z',
            period_end='2026-11-19T00:00:00Z', cap_usd=Decimal('0.01'), now=lambda: '2026-11-18T20:00:00Z')
        self.addCleanup(budget.close)
        def synthesize(packet, limits):
            return {'draft': {'schema': r.SCHEMA_VERSION, 'packet_hash': packet.fingerprint,
                'title': 'Fictional test disclosure', 'summary': quote,
                'facts': [{'text': quote, 'citations': [{'evidence_id': binding.evidence.id,
                    'source_version': binding.evidence.source_version, 'quote': quote}]}],
                'interpretations': [{'text': 'Revenue could affect future spending capacity.',
                    'citations': [{'evidence_id': binding.evidence.id,
                        'source_version': binding.evidence.source_version, 'quote': quote}],
                    'qualifier': 'Possible interpretation, not a forecast.'}],
                'questions': ['What explains this fictional disclosure?']},
                'usage': {'provider': 'offline-roundtrip-double', 'model': 'fixture',
                    'input_tokens': 100, 'output_tokens': 100, 'cost_usd': '0'}}
        generated = r.run_research(packet, provider=r.CallbackProvider(
            r.ProviderIdentity('offline-roundtrip-double', 'fixture', is_test=False), synthesize),
            limits=r.ExecutionLimits(Decimal('0.01')), budget=budget, call_id='offline-roundtrip',
            now=lambda: '2026-11-18T20:00:00Z')
        self.assertEqual(generated.state, 'review_required')
        self.assertEqual(budget.snapshot()['committed_usd'], Decimal('0'))
        version = generated.version
        at = '2026-11-18T20:03:00Z'
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/'test-only.sqlite'
            with PilotStore(path) as store:
                store.save_version(version, storage_basis='Authored synthetic test; temporary only.')
            service = PublishedResearchService(DatabaseReader(path), exporter=export_brief,
                export_limitations=READER_EXPORT_LIMITATIONS, now=lambda: at)
            self.assertEqual(service.feed(['NVDA'], 'live')['items'], [])
            review = r.ReviewReceipt('synthetic-reviewer', version.id, packet.fingerprint,
                '2026-11-18T20:01:00Z', True, True, True, 'Synthetic receipt for automated integration test, not actual human approval.')
            with PilotStore(path) as store:
                store.publish(version.id, review, published_at='2026-11-18T20:02:00Z')
            feed = service.feed(['NVDA'], 'live')
            validate_response(feed)
            self.assertEqual(len(feed['items']), 1)
            item = feed['items'][0]
            self.assertEqual(item['facts'][0]['text'], quote)
            self.assertEqual(item['sources'][0]['excerpt'], quote)
            self.assertEqual(item['sources'][0]['retrieved_at'], document.retrieved_at)
            self.assertEqual(item['coverage'], 'source_excerpt')
            self.assertEqual(item['bull_case'], [])
            self.assertEqual(item['bear_case'], [])
            self.assertEqual(item['analysis'], [{'text': 'Revenue could affect future spending capacity. Possible interpretation, not a forecast.',
                'evidence_ids': [binding.evidence.id], 'type': 'interpretation'}])
