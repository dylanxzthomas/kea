"""Offline current-boundary checks for the TSM source-discovery QA, not live coverage.

Run from any directory: python3 research/drafts/TSM-2026-11-19-compatibility-check.py
No source fetch, credential/environment read, model request or app data write.
The typed facts below exercise representation/arithmetic only; no accepted TSM
SourceEvidence, research packet or publication is constructed.
"""
import json
import sys
import unittest
from dataclasses import replace
from decimal import Decimal, ROUND_HALF_EVEN
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from backend.documents import DocumentError, MAX_DOCUMENT_BYTES, validate_filing_url
from backend.evidence_adapter import EvidenceAdapterError, VerifiedSourceMetadata, adapt_document
from backend.documents import ExtractedDocument
from backend.research import Citation, NormalizedFact, ResearchValidationError, SourcePermissions, comparable_change
from backend.research_api import COMPANY_BY_SYMBOL, FORMS
from backend.source_preview import PreviewConfig, PreviewError
from backend.source_selection import select_recent, SelectionError

RECEIPT = json.loads(Path(__file__).with_name('TSM-2026-11-19-source-receipts.json').read_text())
EXHIBIT = RECEIPT['acquisitions'][1]
PERMISSIONS = SourcePermissions(**RECEIPT['permissions'])


def operating_fact(current):
    return NormalizedFact(
        id='source-qa-shape-current' if current else 'source-qa-shape-prior', entity='0001046179',
        metric='Operating income', definition='Consolidated income from operations; Taiwan-IFRS/ROC IAS34 context remains separately acquired.',
        value=Decimal('876445164' if current else '500684818'), unit='currency', currency='TWD', scale=Decimal(1000),
        period_start='2026-07-01' if current else '2025-07-01', period_end='2026-09-30' if current else '2025-09-30',
        period_type='quarter', fiscal_period='Q3', accounting_basis='IFRS', scope='consolidated', fact_kind='actual',
        citations=(Citation('internal-shape-check-not-adapted-evidence', EXHIBIT['raw_sha256'], 'INCOME FROM OPERATIONS'),))


class TSMCompatibilityCheck(unittest.TestCase):
    def test_tsm_catalog_and_foreign_forms_are_not_enabled(self):
        self.assertNotIn('TSM', COMPANY_BY_SYMBOL)
        self.assertTrue({'6-K', '20-F'}.isdisjoint(FORMS))

    def test_actual_cli_configuration_refuses_tsm(self):
        with self.assertRaises(PreviewError):
            PreviewConfig('TSM', 'sec:0001046179:0001046179-26-000801', RECEIPT['permissions']['basis'])

    def test_actual_recent_selector_refuses_tsm_without_mutation(self):
        with self.assertRaises(SelectionError):
            select_recent('TSM', {}, RECEIPT['metadata_retrieved_at'])

    def test_low_level_archive_validation_is_not_exhibit_role_binding(self):
        self.assertEqual(validate_filing_url(EXHIBIT['source_url']), EXHIBIT['source_url'])
        # Fixture body: only demonstrates that the existing evidence adapter's
        # company boundary rejects TSM, not that this is an acquired excerpt.
        document = ExtractedDocument(EXHIBIT['source_url'], EXHIBIT['published_at'], EXHIBIT['retrieved_at'],
                                     EXHIBIT['raw_sha256'], 'Synthetic adapter-boundary witness.', EXHIBIT['parser_version'], True)
        metadata = VerifiedSourceMetadata('sec:0001046179:0001046179-26-000801', 'Synthetic boundary witness',
                                          'TSM', EXHIBIT['source_url'], EXHIBIT['published_at'], False)
        with self.assertRaises(EvidenceAdapterError):
            adapt_document(document, metadata=metadata, permissions=PERMISSIONS)

    def test_issuer_ir_route_is_not_accepted_as_sec_html(self):
        with self.assertRaises(DocumentError):
            validate_filing_url('https://investor.tsmc.com/english/quarterly-results/2026/q3')

    def test_current_exhibit_is_below_unchanged_cap_annual_is_above(self):
        self.assertEqual(MAX_DOCUMENT_BYTES, 8_000_000)
        self.assertLess(EXHIBIT['accepted_raw_bytes'], MAX_DOCUMENT_BYTES)
        self.assertGreater(RECEIPT['annual_20f']['index_listed_primary_bytes'], MAX_DOCUMENT_BYTES)
        self.assertFalse(RECEIPT['annual_20f']['raw_document_acquired_by_this_worker'])

    def test_acquisition_snapshots_and_window_geometry_agree(self):
        prefix, income = RECEIPT['acquisitions']
        self.assertEqual(prefix['raw_sha256'], income['raw_sha256'])
        self.assertEqual(prefix['normalized_sha256'], income['normalized_sha256'])
        self.assertEqual(income['selected_range'], [10200, 16200])
        self.assertEqual(income['selected_range'][1] - income['selected_range'][0], 6000)
        self.assertFalse(RECEIPT['comparison_scope']['basis_in_selected_income_window'])

    def test_no_downstream_rights_or_model_permission(self):
        self.assertFalse(PERMISSIONS.permits_model(EXHIBIT['retrieved_at']))
        self.assertFalse(PERMISSIONS.permits(EXHIBIT['retrieved_at']))
        self.assertFalse(PERMISSIONS.excerpt_display)
        self.assertFalse(PERMISSIONS.derivative_display)

    def test_twd_ifrs_quarter_shape_and_exact_arithmetic_are_supported(self):
        prior, current = operating_fact(False), operating_fact(True)
        result = comparable_change(prior, current, comparison_basis='year_over_year')
        self.assertEqual(result.result.quantize(Decimal('.01'), rounding=ROUND_HALF_EVEN), Decimal('75.05'))
        self.assertEqual(current.currency, 'TWD')
        self.assertEqual(current.scale, 1000)

    def test_month_and_ytd_cannot_be_mislabeled_quarters(self):
        current = operating_fact(True)
        with self.assertRaises(ResearchValidationError):
            replace(current, period_type='month', period_start='2026-10-01', period_end='2026-10-31')
        with self.assertRaises(ResearchValidationError):
            replace(current, period_start='2026-01-01', period_end='2026-09-30')

    def test_currency_scale_and_accounting_mismatches_are_rejected(self):
        prior, current = operating_fact(False), operating_fact(True)
        for changed in [replace(prior, currency='USD'), replace(prior, scale=Decimal(1_000_000)), replace(prior, accounting_basis='GAAP')]:
            with self.assertRaises(ResearchValidationError):
                comparable_change(changed, current, comparison_basis='year_over_year')


if __name__ == '__main__':
    unittest.main(verbosity=2)
