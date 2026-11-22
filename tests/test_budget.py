"""Synthetic cost receipts only; no provider or network is contacted."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from decimal import Decimal, localcontext
from pathlib import Path
import sqlite3
import tempfile
import threading
import unittest

from backend.budget import BudgetError, PilotBudgetLedger, enable_open_ended, read_budget_snapshot

START, END = '2026-11-18T00:00:00Z', '2026-11-19T00:00:00Z'
NOW = '2026-11-18T12:00:00Z'


class BudgetTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / 'costs.sqlite3'
        self.ledger = self.open()

    def open(self, **kwargs):
        options = dict(period_start=START, period_end=END, cap_usd=Decimal('1'), now=lambda:NOW)
        return PilotBudgetLedger(self.path, **(options | kwargs))

    def tearDown(self):
        self.ledger.close()
        self.temp.cleanup()

    def test_reserve_settle_and_restart_preserve_exact_costs(self):
        reservation = self.ledger.reserve('fake-call-1', Decimal('.50'))
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('.50'))
        self.ledger.settle(reservation, Decimal('.123456789012'))
        self.ledger.close()
        self.ledger = self.open()
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('.123456789012'))
        self.assertEqual(self.ledger.snapshot()['remaining_usd'], Decimal('.876543210988'))

    def test_unknown_timeout_never_releases_reservation(self):
        reservation = self.ledger.reserve('fake-timeout', Decimal('1'))
        self.ledger.retain_unknown(reservation)
        self.ledger.retain_unknown(reservation)
        self.ledger.close()
        self.ledger = self.open()
        with self.assertRaises(BudgetError):
            self.ledger.reserve('fake-next', Decimal('.001'))
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('1'))

    def test_duplicate_call_id_never_means_a_free_retry(self):
        reservation = self.ledger.reserve('fake-repeat', Decimal('.5'))
        self.ledger.settle(reservation, Decimal('0'))
        with self.assertRaises(BudgetError):
            self.ledger.reserve('fake-repeat', Decimal('.5'))

    def test_overcap_actual_is_recorded_and_blocks_future_calls(self):
        reservation = self.ledger.reserve('fake-overrun', Decimal('.1'))
        self.ledger.settle(reservation, Decimal('1.25'))
        self.assertEqual(self.ledger.snapshot()['remaining_usd'], Decimal('-.25'))
        with self.assertRaises(BudgetError):
            self.ledger.reserve('fake-after', Decimal('.1'))
        self.ledger.retain_unknown(reservation)
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('1.25'))

    def test_settlement_idempotent_but_changed_receipt_refused(self):
        reservation = self.ledger.reserve('fake-settle', Decimal('.5'))
        self.ledger.settle(reservation, Decimal('.2'))
        self.ledger.settle(reservation, Decimal('.20'))
        with self.assertRaises(BudgetError):
            self.ledger.settle(reservation, Decimal('.1'))
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('.2'))

    def test_unknown_can_be_reconciled_explicitly_after_period_end(self):
        reservation = self.ledger.reserve('fake-reconcile', Decimal('.5'))
        self.ledger.retain_unknown(reservation)
        self.ledger.now = lambda:END
        with self.assertRaises(BudgetError):
            self.ledger.reserve('fake-late', Decimal('.1'))
        self.ledger.settle(reservation, Decimal('.3'))
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('.3'))

    def test_two_connections_reserve_without_overspending(self):
        barrier = threading.Barrier(2)
        def attempt(call_id):
            with self.open() as ledger:
                barrier.wait()
                try:
                    ledger.reserve(call_id, Decimal('.6'))
                    return 'reserved'
                except BudgetError:
                    return 'blocked'
        with ThreadPoolExecutor(max_workers=2) as workers:
            results = list(workers.map(attempt, ('fake-concurrent-1', 'fake-concurrent-2')))
        self.assertCountEqual(results, ('reserved', 'blocked'))
        self.assertEqual(self.ledger.snapshot()['committed_usd'], Decimal('.6'))

    def test_cap_change_and_overlapping_period_are_refused(self):
        with self.assertRaises(BudgetError):
            self.open(cap_usd=Decimal('2'))
        with self.assertRaises(BudgetError):
            self.open(period_start='2026-11-18T01:00:00Z')
        self.assertEqual(self.ledger.snapshot()['cap_usd'], Decimal('1'))

    def test_disjoint_period_cannot_reuse_old_call_ids_or_reservations(self):
        reservation = self.ledger.reserve('fake-old', Decimal('.2'))
        with self.open(period_start=END, period_end='2026-11-20T00:00:00Z', now=lambda:END) as next_period:
            with self.assertRaises(BudgetError):
                next_period.reserve('fake-old', Decimal('.1'))
            with self.assertRaises(BudgetError):
                next_period.settle(reservation, Decimal('.1'))
            self.assertEqual(next_period.snapshot()['committed_usd'], 0)

    def test_decimal_and_timestamp_validation(self):
        for value in (0.1, Decimal('NaN'), Decimal('Infinity'), Decimal('-1'), Decimal('0'), Decimal('1e-101')):
            with self.subTest(value=value), self.assertRaises(BudgetError):
                self.ledger.reserve('fake-invalid', value)
        with self.assertRaises(BudgetError):
            self.open(period_start='2026-11-18T00:00:00+00:00')
        with self.assertRaises(BudgetError):
            self.open(period_start=END)

    def test_unknown_reservation_cannot_mutate_accounting(self):
        for action in (lambda:self.ledger.settle('missing', Decimal('0')), lambda:self.ledger.retain_unknown('missing')):
            with self.assertRaises(BudgetError): action()
        self.assertEqual(self.ledger.snapshot()['committed_usd'], 0)

    def test_unknown_schema_is_not_downgraded(self):
        other = Path(self.temp.name) / 'future.sqlite3'
        with closing(sqlite3.connect(other)) as connection:
            connection.execute('PRAGMA user_version=99')
        with self.assertRaises(BudgetError):
            PilotBudgetLedger(other, period_start=START, period_end=END, cap_usd=Decimal('1'))
        with closing(sqlite3.connect(other)) as connection:
            self.assertEqual(connection.execute('PRAGMA user_version').fetchone()[0], 99)

    def test_accounting_does_not_depend_on_ambient_decimal_precision(self):
        with localcontext() as context:
            context.prec = 2
            self.ledger.reserve('fake-precision-1', Decimal('.994'))
            with self.assertRaises(BudgetError):
                self.ledger.reserve('fake-precision-2', Decimal('.009'))
            self.assertEqual(self.ledger.snapshot()['remaining_usd'], Decimal('.006'))

    def test_open_ended_grant_keeps_holds_and_spend_after_old_cutoff(self):
        settled = self.ledger.reserve('fake-open-settled', Decimal('.40'))
        self.ledger.settle(settled, Decimal('.15'))
        held = self.ledger.reserve('fake-open-held', Decimal('.35'))
        self.ledger.retain_unknown(held)
        options = dict(period_start=START, period_end=END, cap_usd=Decimal('1'))
        before = self.ledger.snapshot()
        with self.assertRaises(BudgetError):
            self.open(open_ended=True)
        enable_open_ended(self.path, **options)
        enable_open_ended(self.path, **options)
        self.assertEqual(read_budget_snapshot(self.path, open_ended=True, **options), before)
        with self.assertRaises(BudgetError):
            self.open()

        with self.open(open_ended=True, now=lambda: END) as reopened:
            self.assertEqual(reopened.period, self.ledger.period)
            self.assertFalse(reopened.active_at('2026-11-17T23:59:59Z'))
            self.assertTrue(reopened.active_at('2050-11-19T00:00:00Z'))
            with self.assertRaises(BudgetError):
                reopened.reserve('fake-open-held', Decimal('.01'))
            with self.assertRaises(BudgetError):
                reopened.reserve('fake-open-over', Decimal('.5001'))
            reopened.reserve('fake-open-full', Decimal('.50'))
            self.assertEqual(reopened.snapshot()['remaining_usd'], 0)
            reopened.settle(held, Decimal('.10'))
            self.assertEqual(reopened.snapshot()['remaining_usd'], Decimal('.25'))
            with self.assertRaises(BudgetError):
                self.open(period_start=END, period_end='2026-11-20T00:00:00Z')

    def test_open_ended_grant_refuses_preexisting_successor(self):
        with self.open(period_start=END, period_end='2026-11-20T00:00:00Z'):
            pass
        with self.assertRaises(BudgetError):
            enable_open_ended(self.path, period_start=START, period_end=END, cap_usd=Decimal('1'))
        self.assertEqual(self.ledger.connection.execute('PRAGMA user_version').fetchone()[0], 1)
        self.assertEqual(self.ledger.snapshot()['remaining_usd'], Decimal('1'))

    def test_open_ended_grant_prevents_legacy_period_insert(self):
        enable_open_ended(self.path, period_start=START, period_end=END, cap_usd=Decimal('1'))
        with self.assertRaises(sqlite3.IntegrityError):
            self.ledger.connection.execute('INSERT INTO periods VALUES (?,?,?,?)',
                                           ('future', END, '2026-11-20T00:00:00Z', '1'))
