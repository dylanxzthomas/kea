"""Durable local-pilot cost reservations. No provider calls or environment reads."""
from datetime import datetime, timezone
from decimal import Decimal, localcontext
from hashlib import sha256
import re
import sqlite3

SCHEMA_VERSION = 1


class BudgetError(ValueError):
    pass


def _money(value, *, positive=False):
    if not isinstance(value, Decimal) or not value.is_finite() or len(str(value)) > 80 or abs(value.adjusted()) > 100 or value < 0 or (positive and value == 0):
        raise BudgetError('A bounded, finite, nonnegative Decimal cost is required.')
    return value


def _stamp(value):
    if not isinstance(value, str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z', value):
        raise BudgetError('Explicit UTC timestamps with second precision are required.')
    try:
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        raise BudgetError('Invalid UTC timestamp.') from None


def _now():
    return datetime.now(timezone.utc).isoformat(timespec='seconds').replace('+00:00', 'Z')


class PilotBudgetLedger:
    """One explicit period/cap on an operator-owned SQLite cost database.

    All connections sharing this file serialize reservations with BEGIN IMMEDIATE.
    Use a separate connection per thread. Keep this database separate from the
    research store. No expiry or timeout automatically releases reserved spend.
    """
    def __init__(self, path, *, period_start: str, period_end: str,
                 cap_usd: Decimal, now=_now):
        if _stamp(period_start) >= _stamp(period_end):
            raise BudgetError('Budget period must have ordered UTC boundaries.')
        self.cap = _money(cap_usd, positive=True)
        self.start, self.end, self.now = period_start, period_end, now
        self.period = sha256(f'{period_start}/{period_end}'.encode()).hexdigest()
        self.connection = sqlite3.connect(path, timeout=5, isolation_level=None)
        self.connection.execute('PRAGMA foreign_keys = ON')
        try:
            def initialize():
                version = self.connection.execute('PRAGMA user_version').fetchone()[0]
                if version not in (0, SCHEMA_VERSION):
                    raise BudgetError('Unsupported budget schema; no migration attempted.')
                if version == 0:
                    self.connection.execute('CREATE TABLE periods (id TEXT PRIMARY KEY, start TEXT NOT NULL, end TEXT NOT NULL, cap TEXT NOT NULL)')
                    self.connection.execute('CREATE TABLE reservations (id TEXT PRIMARY KEY, call_id TEXT NOT NULL UNIQUE, period_id TEXT NOT NULL REFERENCES periods(id), maximum TEXT NOT NULL, actual TEXT, state TEXT NOT NULL CHECK(state IN (\'reserved\',\'unknown\',\'settled\')))')
                    self.connection.execute(f'PRAGMA user_version = {SCHEMA_VERSION}')
                row = self.connection.execute('SELECT cap FROM periods WHERE id=?', (self.period,)).fetchone()
                if row:
                    if Decimal(row[0]) != self.cap:
                        raise BudgetError('Existing period cap cannot be silently changed.')
                else:
                    if self.connection.execute('SELECT 1 FROM periods WHERE start < ? AND end > ?', (self.end, self.start)).fetchone():
                        raise BudgetError('Overlapping budget periods would create competing caps.')
                    self.connection.execute('INSERT INTO periods VALUES (?,?,?,?)', (self.period, self.start, self.end, str(self.cap)))
            self._atomic(initialize)
        except Exception:
            self.connection.close()
            raise

    def _atomic(self, operation):
        self.connection.execute('BEGIN IMMEDIATE')
        try:
            value = operation()
            self.connection.execute('COMMIT')
            return value
        except Exception:
            self.connection.execute('ROLLBACK')
            raise

    def _used(self):
        rows = self.connection.execute('SELECT maximum,actual,state FROM reservations WHERE period_id=?', (self.period,)).fetchall()
        with localcontext() as context:
            context.prec = 400
            return sum((_money(Decimal(actual if state == 'settled' else maximum)) for maximum, actual, state in rows), Decimal(0))

    def reserve(self, call_id: str, maximum_usd: Decimal) -> str:
        if not isinstance(call_id, str) or not call_id.strip() or len(call_id) > 200:
            raise BudgetError('A bounded nonempty unique call ID is required.')
        maximum = _money(maximum_usd, positive=True)
        reservation = 'reservation:' + sha256(f'{self.period}/{call_id}'.encode()).hexdigest()
        def operation():
            if not _stamp(self.start) <= _stamp(self.now()) < _stamp(self.end):
                raise BudgetError('No new calls outside the configured budget period.')
            if self.connection.execute('SELECT 1 FROM reservations WHERE call_id=?', (call_id,)).fetchone():
                raise BudgetError('Duplicate call ID refused; a reservation is not retry permission.')
            with localcontext() as context:
                context.prec = 400
                if self._used() + maximum > self.cap:
                    raise BudgetError('Budget ceiling would be exceeded; nothing was reserved.')
            self.connection.execute('INSERT INTO reservations VALUES (?,?,?,?,?,?)', (reservation, call_id, self.period, str(maximum), None, 'reserved'))
            return reservation
        return self._atomic(operation)

    def _reservation(self, reservation_id):
        row = self.connection.execute('SELECT actual,state FROM reservations WHERE id=? AND period_id=?', (reservation_id, self.period)).fetchone()
        if row is None:
            raise BudgetError('Unknown reservation for this budget period.')
        return row

    def settle(self, reservation_id: str, measured_usd: Decimal) -> None:
        measured = _money(measured_usd)
        def operation():
            actual, state = self._reservation(reservation_id)
            if state == 'settled':
                if Decimal(actual) != measured:
                    raise BudgetError('Settled actual cost is immutable.')
                return
            # Preserve over-cap actuals rather than clamping/refunding them.
            self.connection.execute('UPDATE reservations SET actual=?,state=\'settled\' WHERE id=?', (str(measured), reservation_id))
        self._atomic(operation)

    def retain_unknown(self, reservation_id: str) -> None:
        def operation():
            _, state = self._reservation(reservation_id)
            if state != 'settled':
                self.connection.execute('UPDATE reservations SET state=\'unknown\' WHERE id=?', (reservation_id,))
        self._atomic(operation)

    def snapshot(self) -> dict:
        """Operator accounting, not an app-facing spend endpoint."""
        def operation():
            used = self._used()
            with localcontext() as context:
                context.prec = 400
                return {'period_start': self.start, 'period_end': self.end, 'cap_usd': self.cap,
                        'committed_usd': used, 'remaining_usd': self.cap-used}
        return self._atomic(operation)

    def close(self):
        self.connection.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
