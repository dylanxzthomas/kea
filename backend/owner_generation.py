"""Server-prepared private research jobs over the existing bounded generator.

No environment/credential discovery, HTTP routes, publication or provider retry.
Dependencies are opened by the explicitly configured server in its worker thread.

Design: docs/design/backend-services.md
"""
from dataclasses import dataclass, fields, is_dataclass, replace
from datetime import datetime
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
import threading
import time

from .budget import PilotBudgetLedger
from .generate_research import GenerationConfig, generate
from .owner_jobs import JobConflict, JobError, JobRecord, utc_now
from .owner_projection import project_owner_draft
from .research import POLICY_VERSION, SOURCE_INSTRUCTIONS
from .research_api import COMPANY_BY_SYMBOL, SECDeadlineError
from .disclosure_check import _strict_window
from .source_selection import select_recent
from .source_documents import window_receipt
from .storage import PilotStore


_HASH = re.compile(r'[0-9a-f]{64}\Z', re.ASCII)
_SNAPSHOT = re.compile(r'Full normalized-text SHA-256 \(UTF-8\): ([0-9a-f]{64})\. Full acquired-byte SHA-256: ([0-9a-f]{64})\.', re.ASCII)


def _plain(value):
    if isinstance(value, Decimal): return str(value)
    if is_dataclass(value): return {field.name:_plain(getattr(value,field.name)) for field in fields(value)}
    if isinstance(value,(tuple,list)): return [_plain(item) for item in value]
    if isinstance(value,dict): return {key:_plain(item) for key,item in value.items()}
    return value


def _digest(value):
    return sha256(json.dumps(_plain(value),ensure_ascii=False,sort_keys=True,separators=(',',':'),allow_nan=False).encode('utf-8')).hexdigest()


def _snapshots(version):
    # Unlike evidence identity, these full-body hashes do not include retrieval
    # clocks or selected ranges. Multiple windows of one snapshot count once.
    return frozenset(match.groups() for line in version.packet.unknowns for match in _SNAPSHOT.finditer(line))


@dataclass(frozen=True)
class PreparedResearchPlan:
    """A frozen, server-authored generation config for one exact filing snapshot.

    The plan pins the raw and normalized SHA-256 of the prepared source; a job
    whose acquired document differs is refused. Total cap is at most $20 and
    no baseline source is allowed.
    """
    plan_id: str
    config: GenerationConfig
    raw_sha256: str
    normalized_sha256: str

    def __post_init__(self):
        if not isinstance(self.plan_id,str) or not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,99}',self.plan_id,re.ASCII):
            raise JobError('A bounded immutable server plan identity is required.')
        if not isinstance(self.config,GenerationConfig) or self.config.baseline_source is not None:
            raise JobError('This prepared service supports one current filing, with its optional same-snapshot passages.')
        if self.config.cap_usd > Decimal('20'):
            raise JobError('A prepared plan cannot exceed the authorized total research ceiling.')
        if any(not isinstance(value,str) or not _HASH.fullmatch(value) for value in (self.raw_sha256,self.normalized_sha256)):
            raise JobError('Prepared selections require exact raw and normalized snapshot hashes.')

    @property
    def fingerprint(self):
        """Stable digest of the plan, policy version and source instructions (call_id excluded).

        Used as the job fingerprint, so identical work deduplicates across requests.
        """
        config=_plain(self.config)
        config.pop('call_id')  # actual attempt identity is server-owned and stable below
        return _digest({'plan_id':self.plan_id,'config':config,'raw_sha256':self.raw_sha256,
                        'normalized_sha256':self.normalized_sha256,'policy':POLICY_VERSION,
                        'instructions_sha256':sha256(SOURCE_INSTRUCTIONS.encode('utf-8')).hexdigest()})


@dataclass(frozen=True)
class GenerationDependencies:
    """Runtime objects a prepared research job needs, opened inside the worker thread."""
    metadata_service: object
    document_client: object
    provider: object
    budget: PilotBudgetLedger
    store: PilotStore


class PreparedMetadataService:
    """One exact prepared filing through the existing aggregate SEC deadline.

    Construction has no source/environment I/O. Root creates it inside the
    claimed worker runtime with the explicitly configured existing SEC client.
    """
    def __init__(self,sec_client,*,symbol,filing_id,monotonic=time.monotonic):
        if not isinstance(symbol,str) or symbol not in COMPANY_BY_SYMBOL:
            raise JobError('A supported prepared company is required.')
        cik=COMPANY_BY_SYMBOL[symbol]['cik']
        if not isinstance(filing_id,str) or not re.fullmatch(r'sec:'+cik+r':[0-9]{10}-[0-9]{2}-[0-9]{6}',filing_id,re.ASCII):
            raise JobError('An exact issuer-bound prepared filing is required.')
        self.client,self.symbol,self.filing_id,self.monotonic=sec_client,symbol,filing_id,monotonic

    def feed(self,symbols,mode):
        """Return live SEC metadata for only the prepared company and filing.

        The whole read shares a 12-second deadline; any other symbol or mode raises
        JobError.
        """
        if symbols!=[self.symbol] or mode!='live':
            raise JobError('Prepared metadata reads only its exact company in live mode.')
        deadline=self.monotonic()+12.0
        snapshot=self.client.submissions_snapshot(COMPANY_BY_SYMBOL[self.symbol],deadline=deadline)
        if self.monotonic()>=deadline:
            raise SECDeadlineError('The prepared metadata deadline was reached.')
        # Shared strict issuer/array/publication validation, including the
        # present-CIK check. No accession-prefix/issuer or share-class guessing.
        _strict_window(self.symbol,snapshot)
        result=select_recent(self.symbol,snapshot.payload,snapshot.retrieved_at,filing_ids=(self.filing_id,))
        if self.monotonic()>=deadline:
            raise SECDeadlineError('The prepared metadata deadline was reached.')
        return result


class _CheckedDocuments:
    def __init__(self,client,plan):
        self.client,self.plan,self.changed=client,plan,False

    def _check(self,document):
        receipt=window_receipt(document)
        if (document.raw_sha256 != self.plan.raw_sha256 or receipt['raw_sha256'] != self.plan.raw_sha256
                or receipt['normalized_sha256'] != self.plan.normalized_sha256):
            self.changed=True
            raise JobError('The acquired source differs from its prepared snapshot.')
        return document

    def fetch_brief(self,*args,**kwargs):
        return self._check(self.client.fetch_brief(*args,**kwargs))

    def fetch_windows(self,*args,**kwargs):
        documents=self.client.fetch_windows(*args,**kwargs)
        if type(documents) is not tuple: raise JobError('Every prepared passage must come from the unchanged tuple source contract.')
        return tuple(self._check(document) for document in documents)

    def fetch_index(self,*args,**kwargs):
        return self.client.fetch_index(*args,**kwargs)


class OwnerGenerationService:
    """One prepared plan per issuer/filing, no client-supplied execution config.

    Root's shared worker claims once and dispatches execute(job). Duplicate
    successful work reuses the saved version, with a distinct request receipt.
    Earlier failed/unknown work is not permission for another model attempt.
    """
    def __init__(self,jobs,*,plans,dependencies,cost_db_path,now=utc_now):
        if not isinstance(plans,(tuple,list)) or len(plans)>32 or not callable(dependencies):
            raise JobError('A bounded explicit server plan registry and dependency factory are required.')
        self.jobs,self.dependencies,self.now=jobs,dependencies,now
        self.cost_db_path=Path(cost_db_path).resolve()
        if self.cost_db_path == jobs.path:
            raise JobError('The canonical cost ledger must be separate from the job database.')
        self.plans={}
        for plan in plans:
            if not isinstance(plan,PreparedResearchPlan): raise JobError('Only frozen prepared plans are permitted.')
            config=plan.config
            key=(COMPANY_BY_SYMBOL[config.company_symbol]['cik'],config.filing_id)
            if key in self.plans: raise JobError('An exact issuer/filing cannot select competing active plans.')
            self.plans[key]=plan
        self._execution=threading.Lock()

    def submit(self,*,request_id,symbol,filing_id,previous_version_id=None):
        """Admit a research request for one issuer filing and return its job record.

        Replaying the same request_id returns the original receipt (or raises
        JobConflict if it described different work). A filing without a prepared
        plan is recorded immediately as blocked with `needs_source_selection`.
        """
        if not isinstance(symbol,str) or symbol not in COMPANY_BY_SYMBOL:
            raise JobError('Select a supported company.')
        cik=COMPANY_BY_SYMBOL[symbol]['cik']
        if not isinstance(filing_id,str) or not re.fullmatch(r'sec:'+cik+r':[0-9]{10}-[0-9]{2}-[0-9]{6}',filing_id,re.ASCII):
            raise JobError('Select an exact filing identity for the requested issuer.')
        def replay():
            previous=self.jobs.get_request(request_id)
            if previous is not None and (previous.kind,previous.symbol,previous.version_id,previous.payload.get('filing_id')) != ('research',symbol,previous_version_id,filing_id):
                raise JobConflict('This request identity already belongs to different client work.')
            return previous
        previous=replay()
        if previous is not None:
            return previous
        plan=self.plans.get((cik,filing_id))
        fingerprint=plan.fingerprint if plan else _digest({'unprepared':True,'cik':cik,'filing_id':filing_id})
        payload={'filing_id':filing_id,'plan_id':None if plan is None else plan.plan_id}
        try:
            job=self.jobs.submit(request_id=request_id,kind='research',symbol=symbol,version_id=previous_version_id,
                                 payload=payload,fingerprint=fingerprint)
        except JobConflict:
            # A concurrent request may have admitted the same client body using
            # another immutable server revision. Its original receipt wins.
            previous=replay()
            if previous is None: raise
            return previous
        if plan is None and job.state=='queued':
            return self.jobs.finish(job.job_id,state='blocked',error_code='needs_source_selection')
        return job

    def _runtime(self,plan,dependencies):
        if not isinstance(dependencies,GenerationDependencies) or not isinstance(dependencies.budget,PilotBudgetLedger) or not isinstance(dependencies.store,PilotStore):
            raise JobError('An explicit durable generation runtime is required.')
        budget,config=dependencies.budget,plan.config
        rows=budget.connection.execute('PRAGMA database_list').fetchall()
        actual=[Path(row[2]).resolve() for row in rows if row[1]=='main' and row[2]]
        if actual != [self.cost_db_path] or (budget.start,budget.end,budget.cap)!=(config.period_start,config.period_end,config.cap_usd):
            raise JobError('The prepared plan must use the canonical authorized ledger and period.')
        if budget.cap>Decimal('20') or dependencies.store.read_only:
            raise JobError('The runtime cannot exceed the authorized ceiling or use a read-only result store.')

    def _version(self,store,version_id,cik):
        version=store.get_version(version_id)
        if version is None or version.packet.company_id!=cik:
            raise JobError('The exact previous/result version is unavailable for this issuer.')
        if store.connection.execute('SELECT 1 FROM publications WHERE version_id=?',(version_id,)).fetchone():
            raise JobError('The private job cannot select an already published version.')
        return version

    def _result(self,store,version_id,job,*,previous=None):
        company=COMPANY_BY_SYMBOL[job.symbol]
        version=self._version(store,version_id,company['cik'])
        # This is the existing expiry/private/unreviewed projection, not a
        # review receipt. It rejects synthetic/expired/unreadable results.
        project_owner_draft(version,company=company,now=self.now())
        if previous is None: change='initial_research'
        elif previous.id==version.id: change='unchanged'
        elif previous.packet.event_id!=version.packet.event_id: change='new_filing'
        else:
            old,new=_snapshots(previous),_snapshots(version)
            if not old or not new: raise JobError('The previous source snapshot cannot be compared.')
            change='same_source_new_draft' if old==new else 'changed_source_snapshot'
        stamps=[source.retrieved_at for source in version.packet.evidence]
        checked=max(stamps,key=lambda stamp:datetime.fromisoformat(stamp.replace('Z','+00:00')))
        return {'schema_version':'assistant-research-result-v1','version_id':version.id,
                'event_id':version.packet.event_id,'previous_version_id':job.version_id,
                'change_kind':change,'source_checked_at':checked}

    def execute(self,claimed):
        """Run a claimed research job; at most one runs at a time per service.

        If another execution holds the lock, returns the job's current record
        unchanged. An earlier failed attempt for the same fingerprint blocks a new
        model call; an earlier success is reused.
        """
        if not isinstance(claimed,JobRecord) or claimed.kind!='research':
            raise JobError('A claimed research job is required.')
        if not self._execution.acquire(blocking=False):
            return self.jobs.get(claimed.job_id)
        try:
            job=self.jobs.get(claimed.job_id)
            if job is None or job.state!='running' or job.kind!='research':
                raise JobError('Only the current running research job can execute.')
            return self._execute(job)
        finally:
            self._execution.release()

    def _execute(self,job):
        payload=job.payload
        plan=self.plans.get((COMPANY_BY_SYMBOL[job.symbol]['cik'],payload.get('filing_id')))
        if plan is None or payload!={'filing_id':plan.config.filing_id,'plan_id':plan.plan_id} or job.fingerprint!=plan.fingerprint:
            return self.jobs.finish(job.job_id,state='blocked',error_code='needs_source_selection')
        # Any earlier terminal attempt is authoritative. A new UUID is not a
        # retry authorization; success can be reused without reacquiring sources.
        prior=self.jobs.find('research',None,job.fingerprint,states=('succeeded',),exclude_job_id=job.job_id)
        failed=self.jobs.find('research',None,job.fingerprint,states=('failed',),exclude_job_id=job.job_id) if prior is None else None
        if failed is not None:
            return self.jobs.finish(job.job_id,state='blocked',error_code=failed.error_code or 'generation_failed')
        try:
            with self.dependencies(plan) as runtime:
                self._runtime(plan,runtime)
                previous=None
                if job.version_id is not None:
                    try: previous=self._version(runtime.store,job.version_id,COMPANY_BY_SYMBOL[job.symbol]['cik'])
                    except Exception:
                        return self.jobs.finish(job.job_id,state='blocked',error_code='evidence_unavailable')
                    if previous.packet.event_id==plan.config.filing_id and not _snapshots(previous):
                        return self.jobs.finish(job.job_id,state='blocked',error_code='evidence_unavailable')
                if prior is not None:
                    result=self._result(runtime.store,prior.result['version_id'],job,previous=previous)
                    return self.jobs.finish(job.job_id,state='succeeded',result=result)
                if not plan.config.source_permissions.permits_model(self.now()):
                    return self.jobs.finish(job.job_id,state='blocked',error_code='evidence_unavailable')
                if runtime.budget.snapshot()['remaining_usd'] < plan.config.execution.maximum_cost_usd:
                    return self.jobs.finish(job.job_id,state='blocked',error_code='budget_exhausted')
                checked=_CheckedDocuments(runtime.document_client,plan)
                config=replace(plan.config,call_id='assistant-research:'+plan.fingerprint)
                outcome=generate(config,metadata_service=runtime.metadata_service,document_client=checked,
                                 provider=runtime.provider,budget=runtime.budget,store=runtime.store,now=self.now)
                if outcome.state=='review_required' and outcome.version_id is not None:
                    result=self._result(runtime.store,outcome.version_id,job,previous=previous)
                    return self.jobs.finish(job.job_id,state='succeeded',result=result)
                if checked.changed: code='source_changed'
                elif outcome.state=='rejected': code='answer_rejected'
                elif outcome.state=='blocked' and outcome.reasons==('Budget reservation was refused; nothing was sent.',): code='budget_exhausted'
                else: code='generation_failed'
                return self.jobs.finish(job.job_id,state='blocked' if outcome.state=='blocked' or checked.changed else 'failed',error_code=code)
        except Exception:
            # No raw provider/path/source/credential exception crosses the job boundary.
            return self.jobs.finish(job.job_id,state='failed',error_code='generation_failed')
