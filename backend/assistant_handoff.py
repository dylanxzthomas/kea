"""Offline, explicit same-grant handoff preparation; never starts a service.

Design: docs/design/backend-services.md
"""
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import timedelta
from decimal import Decimal, localcontext
import argparse
import copy
import fcntl
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import sqlite3
import sys
import tempfile

from . import assistant_runtime as runtime
from .budget import OPEN_ENDED_SCHEMA_VERSION, _money, _stamp
from .generate_research import parse_config
from .owner_jobs import _COLUMNS, MAX_JOBS
from .research_api import utc_now

MAX_LEGACY = 16
MAX_DB_BYTES = 32_000_000
MAX_RESERVATIONS = 20_000
MAX_PERIODS = 256


class HandoffError(ValueError):
    """Static operator failure: never includes private input values."""


def _json(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True, indent=2).encode('utf-8') + b'\n'


def _digest(value):
    return sha256(_json(value)).hexdigest()


def _read_json(path):
    with path.open('rb') as stream:
        raw = stream.read(runtime.MAX_CONFIG_BYTES + 1)
    if len(raw) > runtime.MAX_CONFIG_BYTES:
        raise HandoffError('Explicit configuration exceeds its existing bound.')
    value = json.loads(raw, object_pairs_hook=runtime._pairs,
                       parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
    return raw, value


def _identity(path):
    info = path.stat()
    return info.st_dev, info.st_ino


def _private_file(path):
    runtime._private(path)
    if path.stat().st_size > MAX_DB_BYTES:
        raise HandoffError('An explicit input database exceeds the bounded handoff size.')


def _read_connection(path):
    _private_file(path)
    connection = sqlite3.connect(path.as_uri() + '?mode=ro', uri=True, timeout=2, isolation_level=None)
    try: connection.execute('PRAGMA query_only=ON')
    except Exception:
        connection.close()
        raise
    return connection


def _ledger(path, connection=None):
    own = connection is None
    connection = _read_connection(path) if own else connection
    try:
        if own: connection.execute('BEGIN')
        version = connection.execute('PRAGMA user_version').fetchone()[0]
        if version == OPEN_ENDED_SCHEMA_VERSION:
            raise HandoffError('An existing open-ended grant cannot be rolled over.')
        if version != 1:
            raise HandoffError('Every explicit cost database must use the existing ledger schema.')
        for table, fields in (('periods', ['id','start','end','cap']),
                              ('reservations', ['id','call_id','period_id','maximum','actual','state'])):
            info = connection.execute('PRAGMA table_info('+table+')').fetchall()
            expected = [(name,'TEXT',0 if name in {'id','actual'} else 1,1 if name=='id' else 0) for name in fields]
            if (connection.execute("SELECT type FROM sqlite_master WHERE name=?",(table,)).fetchone() != ('table',)
                    or [(r[1],r[2],r[3],r[5]) for r in info] != expected):
                raise HandoffError('An explicit cost database is not the supported ledger.')
        if (connection.execute('SELECT COUNT(*) FROM periods').fetchone()[0] > MAX_PERIODS
                or connection.execute('SELECT COUNT(*) FROM reservations').fetchone()[0] > MAX_RESERVATIONS):
            raise HandoffError('The complete ledger history exceeds handoff bounds; no rows were omitted.')
        periods = connection.execute('SELECT id,start,end,cap FROM periods ORDER BY id').fetchall()
        reservations = connection.execute('SELECT id,call_id,period_id,maximum,actual,state FROM reservations ORDER BY id').fetchall()
        ids = set()
        for identifier, start, end, cap in periods:
            if (_stamp(start) >= _stamp(end) or identifier != sha256(f'{start}/{end}'.encode()).hexdigest()
                    or identifier in ids):
                raise HandoffError('Ledger period identities are invalid.')
            _money(Decimal(cap), positive=True); ids.add(identifier)
        ordered = sorted(periods, key=lambda p:p[1])
        if any(a[2] > b[1] for a,b in zip(ordered, ordered[1:])):
            raise HandoffError('Existing ledger periods overlap.')
        used = Decimal(0); reservation_ids, call_ids = set(), set()
        with localcontext() as context:
            context.prec = 400
            for identifier, call, period, maximum, actual, state in reservations:
                if (period not in ids or state not in {'reserved','unknown','settled'}
                        or not isinstance(call,str) or not call.strip() or len(call)>200
                        or identifier != 'reservation:'+sha256(f'{period}/{call}'.encode()).hexdigest()
                        or identifier in reservation_ids or call in call_ids
                        or (state == 'settled') != (actual is not None)):
                    raise HandoffError('An existing reservation is invalid.')
                reservation_ids.add(identifier); call_ids.add(call)
                _money(Decimal(maximum), positive=True)
                used += _money(Decimal(actual if state == 'settled' else maximum))
        return {'periods':periods, 'reservations':reservations, 'used':used,
                'digest':_digest([periods,reservations]), 'identity':_identity(path)}
    finally:
        if own: connection.close()


def _jobs(path):
    connection = _read_connection(path)
    try:
        connection.execute('BEGIN')
        if (connection.execute('PRAGMA user_version').fetchone()[0] != 1
                or [row[1] for row in connection.execute('PRAGMA table_info(jobs)')] != _COLUMNS.split(',')):
            raise HandoffError('The existing assistant-job store is invalid.')
        rows = connection.execute('SELECT state,COUNT(*) FROM jobs GROUP BY state').fetchall()
        if sum(n for _,n in rows) > MAX_JOBS or any(state not in {'queued','running','succeeded','failed','blocked'} for state,_ in rows):
            raise HandoffError('The existing job history exceeds its closed bounds.')
        return dict(rows).get('queued',0), dict(rows).get('running',0)
    finally: connection.close()


@dataclass
class Inputs:
    """Validated handoff inputs: runtime config, templates, file hashes, legacy ledgers, ceiling and end date."""
    path: Path
    raw: dict
    config: runtime.RuntimeConfig
    templates: dict
    file_hashes: dict
    ledgers: tuple
    ceiling: Decimal
    end: str


def _inputs(config_path, legacy_cost_dbs, overall_ceiling, successor_end):
    ceiling = _money(overall_ceiling, positive=True)
    if ceiling > 20 or type(legacy_cost_dbs) is not tuple or len(legacy_cost_dbs) > MAX_LEGACY:
        raise HandoffError('Use an explicit ceiling at most 20 and at most 16 legacy ledger paths.')
    path = Path(config_path).resolve()
    manifest_bytes, raw = _read_json(path)
    if type(raw) is not dict: raise HandoffError('An explicit closed runtime manifest is required.')
    credentials = raw.get('credentials')
    if type(credentials) is not dict or set(credentials) not in ({'api_key_file'},{'api_key_env'}):
        raise HandoffError('Retain one explicit credential source; never supply its value.')
    key = runtime._path(credentials['api_key_file'],path.parent) if 'api_key_file' in credentials else None
    plans = raw.get('plans')
    issuers = raw.get('auto_policies',{}).get('issuers',[]) if type(raw.get('auto_policies',{})) is dict else None
    if type(plans) is not list or len(plans)>32 or type(issuers) is not list or len(issuers)>16:
        raise HandoffError('An explicit bounded plan/template registry is required.')
    template_paths = [runtime._path(entry['config_path'],path.parent) for entry in (*plans,*issuers)]
    db_paths = tuple(runtime._path(raw[name],path.parent) for name in ('cost_db','job_db','research_db'))
    legacy = tuple(Path(p).resolve() for p in legacy_cost_dbs)
    lock = db_paths[1].with_name(db_paths[1].name+'.worker.lock')
    for candidate in (path,*template_paths,*db_paths,*legacy,lock):
        if key is not None and (candidate == key or (candidate.exists() and key.exists() and _identity(candidate)==_identity(key))):
            raise HandoffError('A provider credential file cannot be an input configuration, ledger, job store or lock.')
    config = runtime.load_runtime_config(path)
    ledgers = (config.cost_db,*legacy)
    identities = set()
    for ledger in ledgers:
        _private_file(ledger)
        identity = _identity(ledger)
        if identity in identities or ledger in (config.job_db,config.research_db):
            raise HandoffError('Explicit ledgers must be distinct files, not aliases or other application stores.')
        identities.add(identity)
    start = config.period_end
    if not _stamp(start) < _stamp(successor_end) <= _stamp(start)+timedelta(days=1):
        raise HandoffError('The adjacent successor must end within one day of the current period end.')
    templates = {}
    hashes = {path:sha256(manifest_bytes).hexdigest()}
    expected = [p.config for p in config.plans] + [p.template for p in config.auto_policies]
    for template_path,frozen in zip(template_paths,expected):
        data_bytes,data = _read_json(template_path)
        if parse_config(data) != frozen: raise HandoffError('A referenced template changed while configuration was frozen.')
        templates[template_path] = data; hashes[template_path] = sha256(data_bytes).hexdigest()
    result = Inputs(path,raw,config,templates,hashes,ledgers,ceiling,successor_end)
    _check_files(result)
    return result


def _check_files(inputs):
    for path,expected in inputs.file_hashes.items():
        if sha256(_read_json(path)[0]).hexdigest() != expected:
            raise HandoffError('An explicit configuration changed during handoff; nothing may be recomputed silently.')


def _time_reason(inputs, now, snapshots):
    at = _stamp(now())
    if at < _stamp(inputs.config.period_end): return 'await_current_period_end'
    if at >= _stamp(inputs.end): return 'successor_period_has_ended'
    if any(_stamp(period[2]) > at for snapshot in snapshots for period in snapshot['periods']):
        return 'unexpired_associated_period'
    return None


def _require_time(inputs, now, snapshots):
    if _time_reason(inputs,now,snapshots) is not None:
        raise HandoffError('Preparation requires all pre-existing associated periods ended and a still-future successor end.')


def _evaluate(inputs, snapshots=None, *, now=utc_now):
    c = inputs.config
    snapshots = tuple(_ledger(p) for p in inputs.ledgers) if snapshots is None else snapshots
    current = snapshots[0]
    period = sha256(f'{c.period_start}/{c.period_end}'.encode()).hexdigest()
    row = next((r for r in current['periods'] if r[0]==period),None)
    if row is None or tuple(row[1:3])!=(c.period_start,c.period_end) or Decimal(row[3])!=c.cap_usd:
        raise HandoffError('The current canonical period/cap must already match exactly.')
    with localcontext() as context:
        context.prec = 400
        used = sum((s['used'] for s in snapshots),Decimal(0))
        current_used = sum((_money(Decimal(r[4] if r[5]=='settled' else r[3]))
                            for r in current['reservations'] if r[2]==period),Decimal(0))
        remaining = c.cap_usd-current_used
        cap = min(remaining,inputs.ceiling-used)
    queued,running = _jobs(c.job_db)
    attempts = ([c.questions.execution.maximum_cost_usd] if c.questions else []) + [p.config.execution.maximum_cost_usd for p in c.plans] + [p.template.execution.maximum_cost_usd for p in c.auto_policies]
    reason = None
    if any(r[1] < inputs.end and r[2] > c.period_end for r in current['periods']): reason='successor_period_exists_or_overlaps'
    elif cap <= 0: reason='no_remaining_allowance'
    elif any(limit>cap for limit in attempts): reason='remaining_below_existing_attempt_limit'
    elif queued or running: reason='pending_jobs_require_operator_review'
    else: reason=_time_reason(inputs,now,snapshots)
    return {'schema_version':'assistant-handoff-preview-v1','current_period_start':c.period_start,'current_period_end':c.period_end,
            'successor_start':c.period_end,'successor_end':inputs.end,'overall_ceiling_usd':str(inputs.ceiling),
            'known_committed_usd':str(used),'current_remaining_usd':str(remaining),'successor_cap_usd':str(cap),
            'legacy_ledger_count':len(inputs.ledgers)-1,'queued':queued,'running':running,'ready':reason is None,'reason':reason}, snapshots


def preview(config_path, *, legacy_cost_dbs, overall_ceiling, successor_end, now=utc_now):
    """Read only explicitly named JSON/schema/history, never keys or environment."""
    return _evaluate(_inputs(config_path,legacy_cost_dbs,overall_ceiling,successor_end),now=now)[0]


@contextmanager
def _worker_lock(config):
    path = config.job_db.with_name(config.job_db.name+'.worker.lock')
    runtime._private(path)
    with path.open('r+b') as stream:
        try: fcntl.flock(stream.fileno(),fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError: raise HandoffError('The existing assistant worker lock is busy; no handoff was prepared.') from None
        try: yield
        finally: fcntl.flock(stream.fileno(),fcntl.LOCK_UN)


def _write(path,value):
    data = _json(value)
    if len(data)>runtime.MAX_CONFIG_BYTES: raise HandoffError('Frozen output configuration exceeds its existing 16 KB bound.')
    descriptor = os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(descriptor,'wb') as stream:
        stream.write(data); stream.flush(); os.fsync(stream.fileno())


def _stage(inputs, destination, summary, snapshots):
    stage = Path(tempfile.mkdtemp(prefix='.'+destination.name+'-stage-',dir=destination.parent))
    try:
        raw = copy.deepcopy(inputs.raw)
        budget = dict(period_start=inputs.config.period_end,period_end=inputs.end,cap_usd=summary['successor_cap_usd'])
        names = {}
        for index,(path,value) in enumerate(inputs.templates.items()):
            name = f'template-{index+1:02}.json'; names[path]=name
            value = copy.deepcopy(value); value['budget']=dict(budget); _write(stage/name,value)
        for name in ('research_db','cost_db','job_db','sec_cache_dir'): raw[name]=str(getattr(inputs.config,name))
        if 'api_key_file' in raw['credentials']:
            raw['credentials']['api_key_file']=str(runtime._path(raw['credentials']['api_key_file'],inputs.path.parent))
        raw['budget']={**budget,'authorized_remaining_usd':summary['successor_cap_usd']}
        entries = [*raw['plans'],*raw.get('auto_policies',{}).get('issuers',[])]
        for entry in entries:
            path = runtime._path(entry['config_path'],inputs.path.parent)
            entry['config_path']=str(stage/names[path])
        _write(stage/'validation.json',raw)
        runtime.load_runtime_config(stage/'validation.json')  # configuration/path only; future period is allowed
        (stage/'validation.json').unlink()
        for entry in entries: entry['config_path']=str(destination/Path(entry['config_path']).name)
        _write(stage/'runtime.json',raw)
        _write(stage/'handoff.json',{**summary,'schema_version':'assistant-handoff-prepared-v1',
            'initial_remaining_usd':summary['successor_cap_usd'],'input_manifest_sha256':inputs.file_hashes[inputs.path],
            'ledger_snapshot_sha256':[s['digest'] for s in snapshots],
            'notice':'Same cumulative grant; no service or job started. Reopen this exact frozen cap, never recompute after spending.'})
        return stage
    except Exception:
        shutil.rmtree(stage)
        raise


def _publish(stage, destination):
    # Atomic mkdir refuses an existing destination; exclusive hardlinks never
    # overwrite files. Publish the usable manifest last, only after its inputs.
    destination.mkdir(mode=0o700)
    for path in sorted(stage.iterdir(),key=lambda p:(p.name=='runtime.json',p.name)):
        os.link(path,destination/path.name)
    shutil.rmtree(stage)


def prepare(config_path, *, legacy_cost_dbs, overall_ceiling, successor_end, destination,
            writers_stopped=False, old_process_exited=False, now=utc_now):
    """Explicit offline allocation only. Acknowledgments do not detect stray writers."""
    if writers_stopped is not True or old_process_exited is not True:
        raise HandoffError('Explicit all-writers-stopped and full-old-process-exit acknowledgments are required.')
    destination = Path(destination).absolute()
    if destination.exists() or destination.is_symlink():
        raise HandoffError('Destination already exists; reuse its original frozen manifest, never recompute a grant.')
    destination = destination.resolve(); runtime._private(destination.parent,directory=True)
    inputs = _inputs(config_path,legacy_cost_dbs,overall_ceiling,successor_end)
    stage = None; committed = False
    with _worker_lock(inputs.config):
        summary,snapshots = _evaluate(inputs,now=now)
        if not summary['ready']:
            raise HandoffError('Handoff is unavailable: inspect the preview. Keep read-only access; never create a dummy grant.')
        try:
            stage = _stage(inputs,destination,summary,snapshots)
            connection = sqlite3.connect(inputs.config.cost_db.as_uri()+'?mode=rw',uri=True,timeout=2,isolation_level=None)
            try:
                connection.execute('BEGIN IMMEDIATE')
                def unchanged():
                    _check_files(inputs)
                    for index,path in enumerate(inputs.ledgers):
                        actual = _ledger(path,connection if index==0 else None)
                        if (actual['digest'],actual['identity']) != (snapshots[index]['digest'],snapshots[index]['identity']):
                            raise HandoffError('An old ledger changed after preview; no remaining grant may be silently recalculated.')
                    if _jobs(inputs.config.job_db)!=(0,0): raise HandoffError('Pending jobs appeared during preparation.')
                unchanged()
                _require_time(inputs,now,snapshots)
                start,end,cap = inputs.config.period_end,inputs.end,summary['successor_cap_usd']
                if connection.execute('SELECT 1 FROM periods WHERE start<? AND end>?',(end,start)).fetchone():
                    raise HandoffError('A successor period already exists or overlaps; no allocation was changed.')
                identifier = sha256(f'{start}/{end}'.encode()).hexdigest()
                connection.execute('INSERT INTO periods VALUES (?,?,?,?)',(identifier,start,end,cap))
                after = _ledger(inputs.config.cost_db,connection)
                prior_periods = [r for r in after['periods'] if r[0]!=identifier]
                if _digest([prior_periods,after['reservations']]) != snapshots[0]['digest']:
                    raise HandoffError('Old canonical rows changed; successor initialization was refused.')
                for path,expected in zip(inputs.ledgers[1:],snapshots[1:]):
                    actual = _ledger(path)
                    if (actual['digest'],actual['identity']) != (expected['digest'],expected['identity']):
                        raise HandoffError('An old legacy ledger changed during preparation.')
                _check_files(inputs)
                if _jobs(inputs.config.job_db)!=(0,0): raise HandoffError('Pending jobs appeared during preparation.')
                _require_time(inputs,now,snapshots)
                try: connection.execute('COMMIT'); committed=True
                except Exception:
                    committed = not connection.in_transaction
                    raise
            finally:
                if connection.in_transaction: connection.execute('ROLLBACK')
                connection.close()
            # The DB commit and directory publication cannot be one atomic action.
            # On any post-commit failure keep the private stage and immutable cap.
            # Post-commit checks can detect an acknowledged-but-stray standalone
            # writer; do not publish an executable manifest on changed history.
            for index,path in enumerate(inputs.ledgers):
                after = _ledger(path)
                if index==0 and [r for r in after['periods'] if r[0]==identifier] != [(identifier,start,end,cap)]:
                    raise HandoffError('The successor allocation changed after commit; do not publish this stage.')
                periods = [r for r in after['periods'] if index!=0 or r[0]!=identifier]
                if (_digest([periods,after['reservations']]),after['identity']) != (snapshots[index]['digest'],snapshots[index]['identity']):
                    raise HandoffError('Old cost history changed after allocation; the retained stage requires review.')
            _check_files(inputs)
            if _jobs(inputs.config.job_db)!=(0,0): raise HandoffError('Pending jobs appeared after allocation.')
            _require_time(inputs,now,snapshots)
            _publish(stage,destination)
            return {**summary,'schema_version':'assistant-handoff-prepared-v1'}
        except Exception:
            if stage is not None and not committed: shutil.rmtree(stage)
            if committed:
                raise HandoffError('Allocation may exist: inspect the retained private stage and ledger. Do not rerun or recompute the cap.') from None
            raise


def main(argv=None, *, out=None, err=None):
    """CLI: preview a handoff (default) or --prepare it; exit 0 when ready, 2 when not ready, 1 on error."""
    out,err = out or sys.stdout,err or sys.stderr
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config',type=Path,required=True)
    legacy=parser.add_mutually_exclusive_group(required=True)
    legacy.add_argument('--legacy-cost-db',type=Path,action='append',default=[])
    legacy.add_argument('--no-legacy-cost-dbs',action='store_true')
    parser.add_argument('--overall-ceiling',required=True)
    parser.add_argument('--successor-end',required=True)
    parser.add_argument('--prepare',action='store_true')
    parser.add_argument('--destination',type=Path)
    parser.add_argument('--writers-stopped',action='store_true')
    parser.add_argument('--old-process-exited',action='store_true')
    args=parser.parse_args(argv)
    try:
        options=dict(legacy_cost_dbs=tuple(args.legacy_cost_db),overall_ceiling=Decimal(args.overall_ceiling),successor_end=args.successor_end)
        if args.prepare:
            if args.destination is None: raise HandoffError('An explicit new private destination is required.')
            result=prepare(args.config,**options,destination=args.destination,writers_stopped=args.writers_stopped,old_process_exited=args.old_process_exited)
        else: result=preview(args.config,**options)
        print(_json(result).decode().rstrip(),file=out)
        return 0 if result['ready'] else 2
    except Exception as failure:
        print(str(failure) if type(failure) is HandoffError else 'Handoff validation failed; private values and credentials are not displayed.',file=err)
        return 1


if __name__=='__main__':
    raise SystemExit(main())
