"""Durable local-pilot cost reservations. No provider calls or environment reads.

Design: docs/design/backend-services.md
"""
from contextlib import closing
from datetime import datetime, timezone
from decimal import Decimal, localcontext
from hashlib import sha256
from pathlib import Path
import re
import sqlite3

SCHEMA_VERSION = 1
OPEN_ENDED_SCHEMA_VERSION = 2


class BudgetError(ValueError):
    """Raised when a budget operation would break the cap, period or ledger rules."""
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


def _period_id(start, end):
    if _stamp(start) >= _stamp(end):
        raise BudgetError('Budget period must have ordered UTC boundaries.')
    return sha256(f'{start}/{end}'.encode()).hexdigest()


def _schema(connection):
    return connection.execute('PRAGMA user_version').fetchone()[0]


def _open_ended_period(connection):
    version = _schema(connection)
    if version == SCHEMA_VERSION:
        return None
    if version != OPEN_ENDED_SCHEMA_VERSION:
        raise BudgetError('The canonical cost ledger must already be initialized.')
    row = connection.execute('SELECT period_id FROM open_ended_grant WHERE singleton=1').fetchone()
    if row is None:
        raise BudgetError('The open-ended grant record is missing.')
    return row[0]


def _overlaps(connection, period, start, end):
    return connection.execute(
        'SELECT 1 FROM periods WHERE id!=? AND end>? AND (? IS NULL OR start<?) LIMIT 1',
        (period, start, end, end),
    ).fetchone() is not None


def verify_budget_period(connection, *, period_start, period_end, cap_usd, open_ended=False):
    """Check the existing canonical grant on a caller-owned connection."""
    if type(open_ended) is not bool:
        raise BudgetError('Choose an explicit budget expiry policy.')
    period = _period_id(period_start, period_end)
    marked = _open_ended_period(connection)
    row = connection.execute('SELECT start,end,cap FROM periods WHERE id=?', (period,)).fetchone()
    if (row is None or tuple(row[:2]) != (period_start, period_end)
            or Decimal(row[2]) != _money(cap_usd, positive=True)
            or open_ended != (marked == period)
            or _overlaps(connection, period, period_start, None if open_ended else period_end)):
        raise BudgetError('The initialized canonical budget period, cap and expiry policy must match exactly.')
    return period


def _snapshot(connection, period, start, end, cap):
    used = _committed(connection, period)
    with localcontext() as context:
        context.prec = 400
        return {'period_start': start, 'period_end': end, 'cap_usd': cap,
                'committed_usd': used, 'remaining_usd': cap - used}


def read_budget_snapshot(path, *, period_start, period_end, cap_usd, open_ended=False):
    """Read the configured grant's exact balance without initializing or reserving."""
    with _closing_connection(path, mode='ro') as connection:
        connection.execute('BEGIN')
        period = verify_budget_period(connection, period_start=period_start, period_end=period_end,
                                      cap_usd=cap_usd, open_ended=open_ended)
        return _snapshot(connection, period, period_start, period_end, cap_usd)


def _committed(connection, period):
    rows = connection.execute('SELECT maximum,actual,state FROM reservations WHERE period_id=?', (period,))
    with localcontext() as context:
        context.prec = 400
        return sum((_money(Decimal(actual if state == 'settled' else maximum))
                    for maximum, actual, state in rows), Decimal(0))


def _closing_connection(path, *, mode):
    uri = Path(path).resolve().as_uri() + '?mode=' + mode
    return closing(sqlite3.connect(uri, uri=True, timeout=5, isolation_level=None))


def enable_open_ended(path, *, period_start, period_end, cap_usd):
    """Extend this already allocated grant without creating a cap or changing its identity."""
    with _closing_connection(path, mode='rw') as connection:
        connection.execute('PRAGMA foreign_keys=ON')
        connection.execute('BEGIN IMMEDIATE')
        try:
            version = _schema(connection)
            period = verify_budget_period(connection, period_start=period_start, period_end=period_end,
                                          cap_usd=cap_usd, open_ended=version == OPEN_ENDED_SCHEMA_VERSION)
            if version == SCHEMA_VERSION:
                if _overlaps(connection, period, period_start, None):
                    raise BudgetError('A later allocation prevents extension of this grant.')
                connection.execute('CREATE TABLE open_ended_grant ('
                                   'singleton INTEGER PRIMARY KEY CHECK(singleton=1), '
                                   'period_id TEXT NOT NULL REFERENCES periods(id))')
                connection.execute('INSERT INTO open_ended_grant VALUES (1,?)', (period,))
                connection.execute('''CREATE TRIGGER refuse_open_ended_allocation
                    BEFORE INSERT ON periods
                    BEGIN SELECT RAISE(ABORT, 'The existing grant has no expiration.'); END''')
                connection.execute(f'PRAGMA user_version = {OPEN_ENDED_SCHEMA_VERSION}')
            connection.execute('COMMIT')
        except Exception:
            connection.execute('ROLLBACK')
            raise


class PilotBudgetLedger:
    """One explicit period/cap on an operator-owned SQLite cost database.

    All connections sharing this file serialize reservations with BEGIN IMMEDIATE.
    Use a separate connection per thread. Keep this database separate from the
    research store. No expiry or timeout automatically releases reserved spend.
    """
    def __init__(self, path, *, period_start: str, period_end: str,
                 cap_usd: Decimal, open_ended=False, now=_now):
        if type(open_ended) is not bool:
            raise BudgetError('Choose an explicit budget expiry policy.')
        self.cap = _money(cap_usd, positive=True)
        self.start, self.end, self.now = period_start, period_end, now
        self.open_ended = open_ended
        self.period = _period_id(period_start, period_end)
        self.connection = sqlite3.connect(path, timeout=5, isolation_level=None)
        self.connection.execute('PRAGMA foreign_keys = ON')
        try:
            def initialize():
                version = _schema(self.connection)
                if version not in (0, SCHEMA_VERSION, OPEN_ENDED_SCHEMA_VERSION):
                    raise BudgetError('Unsupported budget schema; no migration attempted.')
                if version == 0:
                    self.connection.execute('CREATE TABLE periods (id TEXT PRIMARY KEY, start TEXT NOT NULL, end TEXT NOT NULL, cap TEXT NOT NULL)')
                    self.connection.execute('CREATE TABLE reservations (id TEXT PRIMARY KEY, call_id TEXT NOT NULL UNIQUE, period_id TEXT NOT NULL REFERENCES periods(id), maximum TEXT NOT NULL, actual TEXT, state TEXT NOT NULL CHECK(state IN (\'reserved\',\'unknown\',\'settled\')))')
                    self.connection.execute(f'PRAGMA user_version = {SCHEMA_VERSION}')
                row = self.connection.execute('SELECT 1 FROM periods WHERE id=?', (self.period,)).fetchone()
                if row or self.open_ended:
                    verify_budget_period(self.connection, period_start=self.start, period_end=self.end,
                                         cap_usd=self.cap, open_ended=self.open_ended)
                else:
                    if version == OPEN_ENDED_SCHEMA_VERSION:
                        raise BudgetError('The existing grant has no expiration.')
                    if _overlaps(self.connection, self.period, self.start, self.end):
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

    def active_at(self, value):
        instant = _stamp(value)
        return _stamp(self.start) <= instant and (self.open_ended or instant < _stamp(self.end))

    def reserve(self, call_id: str, maximum_usd: Decimal) -> str:
        """Reserve `maximum_usd` for a new call ID and return the reservation ID.

        Refused outside the budget period, for a reused call ID, or when reserved
        maximums plus settled actuals would exceed the cap.
        """
        if not isinstance(call_id, str) or not call_id.strip() or len(call_id) > 200:
            raise BudgetError('A bounded nonempty unique call ID is required.')
        maximum = _money(maximum_usd, positive=True)
        reservation = 'reservation:' + sha256(f'{self.period}/{call_id}'.encode()).hexdigest()
        def operation():
            if not self.active_at(self.now()):
                raise BudgetError('No new calls outside the configured budget period.')
            if self.connection.execute('SELECT 1 FROM reservations WHERE call_id=?', (call_id,)).fetchone():
                raise BudgetError('Duplicate call ID refused; a reservation is not retry permission.')
            with localcontext() as context:
                context.prec = 400
                if _committed(self.connection, self.period) + maximum > self.cap:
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
        """Record the measured cost of a reservation.

        Settling again with the same amount is a no-op; a different amount raises.
        Actuals above the reserved maximum are kept, not clamped.
        """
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
        """Mark an unsettled reservation as 'unknown' so its full maximum stays counted against the cap."""
        def operation():
            _, state = self._reservation(reservation_id)
            if state != 'settled':
                self.connection.execute('UPDATE reservations SET state=\'unknown\' WHERE id=?', (reservation_id,))
        self._atomic(operation)

    def snapshot(self) -> dict:
        """Operator accounting, not an app-facing spend endpoint."""
        return self._atomic(lambda: _snapshot(self.connection, self.period, self.start, self.end, self.cap))

    def close(self):
        self.connection.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
