"""Bounded durable private assistant jobs; no sources, providers or budget access.

Payloads are server-internal. Only JobRecord.receipt() belongs on the wire.
Call recover_interrupted once at service startup, before admitting any workers.

Design: docs/design/backend-services.md
"""
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import sqlite3
import uuid


SCHEMA_VERSION = 1
MAX_QUEUED = 8
MAX_JOBS = 2_000
MAX_PAYLOAD_BYTES = 65_536
MAX_RESULT_BYTES = 131_072
TERMINAL = frozenset({'succeeded', 'failed', 'blocked'})
WATCH_RETRY_DELAY = timedelta(minutes=15)
WATCH_TRANSIENT_ERROR = 'sec_document_temporarily_unavailable'
ERROR_MESSAGES = {
    'evidence_unavailable': 'The required evidence is unavailable. Nothing was substituted.',
    'provider_unavailable': 'The configured research provider is unavailable.',
    'budget_exhausted': 'The authorized research allowance is unavailable or exhausted.',
    'provider_failed': 'The provider attempt failed. Its spending status has not been reset.',
    'answer_rejected': 'The answer did not pass the required evidence checks.',
    'needs_source_selection': 'This exact filing needs a prepared source selection before research can run.',
    'source_changed': 'The acquired source differs from the prepared selection. Research was not generated.',
    WATCH_TRANSIENT_ERROR: 'The SEC document could not be downloaded. No model request was sent.',
    'superseded_by_owner_request': 'A separate owner request took priority. No model request was sent for this retry.',
    'generation_failed': 'Research could not be completed. No automatic retry was made.',
    'interrupted': 'The previous worker was interrupted. No automatic retry or spending refund was made.',
    'storage_failed': 'The result could not be durably retained. No automatic retry was made.',
    'unsupported_company': 'This company is outside the supported research universe.',
}
_UUID = re.compile(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z', re.ASCII)
_VERSION = re.compile(r'research:[0-9a-f]{64}\Z', re.ASCII)
_HASH = re.compile(r'[0-9a-f]{64}\Z', re.ASCII)


class JobError(ValueError):
    """Invalid job input, clock or store state."""


class JobConflict(JobError):
    """A request id or retry collides with different or higher-priority existing work."""


class JobCapacity(JobError):
    """The store already holds 2,000 jobs or 8 queued jobs; nothing was admitted."""


def utc_now():
    return datetime.now(timezone.utc).isoformat(timespec='microseconds').replace('+00:00', 'Z')


def filing_watch_request_id(event_id):
    """Deterministic UUIDv5 request id for a filing-watch admission, so a crash cannot double-submit."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "kea:filing-watch:" + event_id))


def filing_watch_retry_request_id(event_id):
    """Deterministic UUIDv5 request id for the single automatic SEC-download retry of a filing."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "kea:filing-watch:sec-download-retry:" + event_id))


def filing_watch_retry_parent(job, *, event_id, symbol, policy_fingerprint, admission_fingerprint, now):
    """True if `job` is the watch's own research job that failed only on a transient SEC download.

    The job must match the same filing, symbol, policy and admission fingerprint, carry
    no result, and have failed at least 15 minutes before `now`.
    """
    return (isinstance(job, JobRecord) and job.kind == 'research' and job.symbol == symbol
            and job.request_id == filing_watch_request_id(event_id) and job.state == 'failed'
            and job.error_code == WATCH_TRANSIENT_ERROR and job.result is None
            and set(job.payload) == {'filing_id', 'auto_policy_id', 'watch_filing'}
            and job.payload['filing_id'] == event_id and job.payload['auto_policy_id'] == policy_fingerprint
            and job.fingerprint == admission_fingerprint and _clock(now) >= _clock(job.updated_at) + WATCH_RETRY_DELAY)


def _identifier(value):
    if not isinstance(value, str) or not _UUID.fullmatch(value):
        raise JobError('A canonical lowercase UUID is required.')
    return value


def _clock(value):
    if not isinstance(value, str) or not re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,6})?Z', value, re.ASCII):
        raise JobError('A valid UTC job clock is required.')
    try:
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        raise JobError('A valid UTC job clock is required.') from None


def _json(value, maximum):
    def bounded(item, depth=0):
        if depth > 12:
            raise JobError('Assistant job JSON nesting exceeds its bound.')
        if isinstance(item, dict):
            if any(not isinstance(k, str) for k in item):
                raise JobError('Assistant job object keys must be text.')
            for entry in item.values():
                bounded(entry, depth + 1)
        elif isinstance(item, list):
            for entry in item:
                bounded(entry, depth + 1)
        elif item is not None and type(item) not in (str, int, float, bool):
            raise JobError('Assistant jobs require plain JSON values.')
    if not isinstance(value, dict):
        raise JobError('Assistant jobs require JSON objects.')
    try:
        bounded(value)
        encoded = json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':'), allow_nan=False)
        if len(encoded.encode('utf-8')) > maximum:
            raise JobError('Assistant job data exceeds its bound.')
        return encoded
    except (TypeError, ValueError, RecursionError, UnicodeError) as exc:
        if isinstance(exc, JobError):
            raise
        raise JobError('Assistant job data is invalid or exceeds its bound.') from None


@dataclass(frozen=True)
class JobRecord:
    """One immutable row of the jobs table; payload and result are stored as canonical JSON text."""

    job_id: str
    request_id: str
    kind: str
    state: str
    symbol: str
    version_id: str | None
    created_at: str
    updated_at: str
    _payload: str
    fingerprint: str
    _result: str | None
    error_code: str | None

    @property
    def payload(self):
        return json.loads(self._payload)

    @property
    def result(self):
        return None if self._result is None else json.loads(self._result)

    def receipt(self):
        """Return the public `assistant-job-v1` receipt; the payload and fingerprint are never included."""
        return {'schema_version': 'assistant-job-v1', 'job_id': self.job_id,
                'request_id': self.request_id, 'kind': self.kind, 'state': self.state,
                'symbol': self.symbol, 'version_id': self.version_id,
                'created_at': self.created_at, 'updated_at': self.updated_at,
                'result': self.result,
                'error': None if self.error_code is None else {
                    'code': self.error_code, 'message': ERROR_MESSAGES[self.error_code]}}


_COLUMNS = 'job_id,request_id,kind,state,symbol,version_id,created_at,updated_at,payload,fingerprint,result,error_code'


class JobStore:
    """Per-operation connections allow worker/HTTP threads to share this object.

    Capacity fails closed; completed jobs are not silently discarded. This is a
    separate job database and does not replace or reset the canonical cost ledger.
    """
    def __init__(self, path, *, now=utc_now):
        self.path, self.now = Path(path).resolve(), now
        with self._connection(create=True) as connection:
            connection.execute('BEGIN IMMEDIATE')
            version = connection.execute('PRAGMA user_version').fetchone()[0]
            if version == 0:
                if connection.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").fetchone():
                    raise JobError('A separate empty assistant-job database is required.')
                connection.execute('CREATE TABLE jobs (job_id TEXT PRIMARY KEY, request_id TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, state TEXT NOT NULL, symbol TEXT NOT NULL, version_id TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, payload TEXT NOT NULL, fingerprint TEXT NOT NULL, result TEXT, error_code TEXT)')
                connection.execute('CREATE INDEX job_identity ON jobs(kind,symbol,fingerprint)')
                connection.execute('CREATE INDEX job_state ON jobs(state)')
                connection.execute(f'PRAGMA user_version={SCHEMA_VERSION}')
            elif version != SCHEMA_VERSION:
                raise JobError('Unsupported assistant-job database; no migration was attempted.')
            # Verify this is our store, rather than another version1 database.
            names = [row[1] for row in connection.execute('PRAGMA table_info(jobs)')]
            if names != _COLUMNS.split(','):
                raise JobError('Incompatible assistant-job database.')
            connection.commit()
        # Apply owner-only privacy only after the schema is proved to be ours;
        # an accidentally supplied other database is never chmodded. No payload
        # can be admitted until construction completes.
        os.chmod(self.path, 0o600)

    @contextmanager
    def _connection(self, *, create=False):
        address = self.path if create else self.path.as_uri() + '?mode=rw'
        connection = sqlite3.connect(address, timeout=2, isolation_level=None, uri=not create)
        try:
            yield connection
        finally:
            if connection.in_transaction:
                connection.rollback()
            connection.close()

    @staticmethod
    def _record(row):
        return None if row is None else JobRecord(*row)

    def _updated(self, previous):
        stamp = self.now()
        if _clock(stamp) < _clock(previous):
            raise JobError('The job clock cannot precede its previous update.')
        return stamp

    def submit(self, *, request_id, kind, symbol, version_id, payload, fingerprint, sole_retry_parent=None):
        """Queue a question or research job idempotently by `request_id`.

        Re-submitting identical work returns the existing record; different work under the
        same id raises JobConflict. With `sole_retry_parent`, admission fails unless that
        job is the only attempt for the filing. Raises JobCapacity when the store is full.
        """
        _identifier(request_id)
        if not isinstance(kind, str) or kind not in {'question', 'research'} or not isinstance(symbol, str) or not re.fullmatch(r'[A-Z][A-Z0-9.\-]{0,9}', symbol, re.ASCII):
            raise JobError('A supported job kind and bounded company symbol are required.')
        if version_id is not None and (not isinstance(version_id, str) or not _VERSION.fullmatch(version_id)):
            raise JobError('A canonical research version is required.')
        if not isinstance(fingerprint, str) or not _HASH.fullmatch(fingerprint):
            raise JobError('A canonical immutable request fingerprint is required.')
        encoded = _json(payload, MAX_PAYLOAD_BYTES)
        stamp = self.now(); _clock(stamp)
        with self._connection() as connection:
            connection.execute('BEGIN IMMEDIATE')
            old = self._record(connection.execute(f'SELECT {_COLUMNS} FROM jobs WHERE request_id=?', (request_id,)).fetchone())
            if old is not None:
                if (old.kind, old.symbol, old.version_id, old._payload, old.fingerprint) != (kind, symbol, version_id, encoded, fingerprint):
                    raise JobConflict('This request identity already belongs to different work.')
                return old
            if sole_retry_parent is not None:
                existing = self._research_rows(connection, payload['filing_id'])
                if existing != (sole_retry_parent,):
                    raise JobConflict('Another attempt has priority over the automatic SEC retry.')
            total, queued = connection.execute("SELECT COUNT(*),COALESCE(SUM(state='queued'),0) FROM jobs").fetchone()
            if total >= MAX_JOBS or queued >= MAX_QUEUED:
                raise JobCapacity('The bounded assistant-job store is full; no work was admitted.')
            identifier = str(uuid.uuid4())
            connection.execute('INSERT INTO jobs VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
                (identifier, request_id, kind, 'queued', symbol, version_id, stamp, stamp, encoded, fingerprint, None, None))
            connection.commit()
        return self.get(identifier)

    def get(self, job_id):
        _identifier(job_id)
        with self._connection() as connection:
            return self._record(connection.execute(f'SELECT {_COLUMNS} FROM jobs WHERE job_id=?', (job_id,)).fetchone())

    def get_request(self, request_id):
        _identifier(request_id)
        with self._connection() as connection:
            return self._record(connection.execute(f'SELECT {_COLUMNS} FROM jobs WHERE request_id=?', (request_id,)).fetchone())

    def research_for_filing(self, event_id):
        """Find an existing filing attempt independently of policy or ticker aliases."""
        with self._connection() as connection:
            return self._research_rows(connection, event_id)

    def _research_rows(self, connection, event_id):
        rows = connection.execute(f"SELECT {_COLUMNS} FROM jobs WHERE kind='research' "
                                  "AND json_extract(payload, '$.filing_id')=? ORDER BY rowid DESC",
                                  (event_id,)).fetchall()
        return tuple(self._record(row) for row in rows)

    def find(self, kind, symbol, fingerprint, *, states=None, exclude_job_id=None):
        """Return the newest job matching kind, fingerprint and optional symbol/states, or None."""
        if not isinstance(kind, str) or kind not in {'question', 'research'} or (symbol is not None and not isinstance(symbol, str)) or not isinstance(fingerprint, str) or not _HASH.fullmatch(fingerprint):
            raise JobError('A bounded server-owned job identity is required.')
        conditions, parameters = ['kind=?', 'fingerprint=?'], [kind, fingerprint]
        if symbol is not None:
            conditions.append('symbol=?'); parameters.append(symbol)
        if states is not None:
            if not isinstance(states, (tuple, list, frozenset, set)) or not 1 <= len(states) <= 5 or any(not isinstance(state, str) or state not in TERMINAL | {'queued', 'running'} for state in states):
                raise JobError('A bounded internal state selection is required.')
            conditions.append('state IN (' + ','.join('?' for _ in states) + ')'); parameters.extend(sorted(states))
        if exclude_job_id is not None:
            conditions.append('job_id<>?'); parameters.append(_identifier(exclude_job_id))
        with self._connection() as connection:
            return self._record(connection.execute(f"SELECT {_COLUMNS} FROM jobs WHERE {' AND '.join(conditions)} ORDER BY rowid DESC LIMIT 1", parameters).fetchone())

    def claim(self, job_id=None):
        """Move the oldest queued job (or `job_id`) to `running` and return it.

        Returns None while any job is already running, so at most one job runs at a time.
        """
        if job_id is not None:
            _identifier(job_id)
        with self._connection() as connection:
            connection.execute('BEGIN IMMEDIATE')
            if connection.execute("SELECT 1 FROM jobs WHERE state='running' LIMIT 1").fetchone():
                return None
            selection = "state='queued'" + (' AND job_id=?' if job_id else '')
            row = connection.execute(f'SELECT {_COLUMNS} FROM jobs WHERE {selection} ORDER BY rowid LIMIT 1', (job_id,) if job_id else ()).fetchone()
            job = self._record(row)
            if job is None:
                return None
            stamp = self._updated(job.updated_at)
            connection.execute("UPDATE jobs SET state='running',updated_at=? WHERE job_id=?", (stamp, job.job_id))
            connection.commit()
        return self.get(job.job_id)

    def finish(self, job_id, *, state, result=None, error_code=None):
        """Record a terminal outcome: `succeeded` with a result, or `failed`/`blocked` with a registered error code.

        Finishing again with the identical outcome is a no-op; any different outcome for a
        terminal job raises JobConflict.
        """
        _identifier(job_id)
        if not isinstance(state, str) or state not in TERMINAL or (state == 'succeeded') != (result is not None) or (state == 'succeeded') != (error_code is None):
            raise JobError('A closed terminal outcome is required.')
        if error_code is not None and (not isinstance(error_code, str) or error_code not in ERROR_MESSAGES):
            raise JobError('Only a registered static assistant error is permitted.')
        encoded = None if result is None else _json(result, MAX_RESULT_BYTES)
        with self._connection() as connection:
            connection.execute('BEGIN IMMEDIATE')
            job = self._record(connection.execute(f'SELECT {_COLUMNS} FROM jobs WHERE job_id=?', (job_id,)).fetchone())
            if job is None:
                raise JobError('Unknown assistant job.')
            if result is not None and result.get('schema_version') != ('owner-answer-v1' if job.kind == 'question' else 'assistant-research-result-v1'):
                raise JobError('The result schema conflicts with its job kind.')
            if job.state in TERMINAL:
                if (job.state, job._result, job.error_code) != (state, encoded, error_code):
                    raise JobConflict('A completed assistant job cannot be rewritten or retried.')
                return job
            stamp = self._updated(job.updated_at)
            connection.execute('UPDATE jobs SET state=?,updated_at=?,result=?,error_code=? WHERE job_id=?', (state, stamp, encoded, error_code, job_id))
            connection.commit()
        return self.get(job_id)

    def recover_interrupted(self):
        """Startup-only recovery. Never call while this process has a live worker."""
        with self._connection() as connection:
            connection.execute('BEGIN IMMEDIATE')
            rows = connection.execute("SELECT job_id,updated_at FROM jobs WHERE state='running'").fetchall()
            for identifier, updated in rows:
                connection.execute("UPDATE jobs SET state='failed',updated_at=?,error_code='interrupted' WHERE job_id=?", (self._updated(updated), identifier))
            connection.commit()
            return len(rows)
