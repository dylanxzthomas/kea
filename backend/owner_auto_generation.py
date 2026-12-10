"""Explicit private source-to-brief jobs for curated SEC layouts only.

Existing exact prepared plans retain priority. Unknown layouts do not become
coverage and no job payload is rewritten. A proved SEC download failure may
allow one new watch job before any inference has been attempted.

Design: docs/design/backend-services.md
"""
from contextlib import contextmanager
from dataclasses import dataclass, replace
from decimal import Decimal
from hashlib import sha256
from pathlib import Path
import re
import threading

from .budget import PilotBudgetLedger
from .disclosure_check import DisclosureCheckError
from .source_selection import SelectionError
from .documents import DocumentClient, MAX_DOCUMENT_BYTES, TransientSECDocumentError
from .generate_research import GenerationConfig, generate
from .owner_generation import (GenerationDependencies, OwnerGenerationService,
                               PreparedMetadataService, _CheckedDocuments, _digest, _snapshots)
from .owner_jobs import (JobConflict, JobError, JobRecord, JobStore, MAX_JOBS, WATCH_TRANSIENT_ERROR,
                         filing_watch_request_id, filing_watch_retry_parent, filing_watch_retry_request_id, utc_now)
from .owner_projection import project_owner_draft
from .planned_source_acquisition import acquire_planned_source
from .research import POLICY_VERSION, SOURCE_INSTRUCTIONS, ProviderIdentity, _instant
from .research_api import COMPANY_BY_SYMBOL
from .source_documents import FilingIdentity, _WINDOW_RECEIPT
from .source_planner import SCHEMA_VERSION as PLANNING_POLICY_VERSION, SelectionRule
from .storage import PilotStore


AUTO_POLICY_VERSION = 'owner-auto-generation-v1'
MAX_ISSUER_POLICIES = 16
_RESULT_FIELDS = {'schema_version', 'version_id', 'event_id', 'previous_version_id', 'change_kind', 'source_checked_at'}
_PASSAGE_ROLES = {'current', 'current_context', 'supporting_context'}
_AUTO_PAYLOAD = {'filing_id', 'auto_policy_id'}
_WATCH_RECEIPT_FIELDS = {'form', 'published_at', 'source_url'}
_INDEX_RECEIPT = re.compile(
    r'(Exhibit EX-99\.1, sequence [1-9][0-9]{0,2}; parent sec:[0-9:-]+; index https://www\.sec\.gov/[^;]+); '
    r'index SHA-256 [0-9a-f]{64}; index retrieved [^;]+\.', re.ASCII)


def _substantive_input(packet):
    """Compare curated model inputs without rewriting any stored provenance."""
    if packet.facts or packet.calculations or packet.is_demo or packet.scope != 'event_brief':
        return None
    payload = packet.model_payload()
    del payload['packet_hash']
    data = payload['untrusted_source_data']
    source_ids = {}
    for position, evidence in enumerate(data['evidence'], start=1):
        source_ids[evidence.pop('id')] = position
        del evidence['source_version'], evidence['retrieved_at']
    unknowns = []
    for line in data['unknowns']:
        prefix, separator, receipt = line.partition(': ')
        if not separator or not set(prefix.split(', ')) <= _PASSAGE_ROLES:
            prefix, separator, receipt = '', '', line
        # Keep exact ranges, normalized text hash, and exhibit sequence/URL.
        # Only these server-authored receipt fields carry raw digests/clocks.
        if _WINDOW_RECEIPT.fullmatch(receipt):
            line = prefix + separator + receipt.rsplit('Full acquired-byte SHA-256: ', 1)[0]
        elif indexed := _INDEX_RECEIPT.fullmatch(receipt):
            line = prefix + separator + indexed[1]
        else:
            role, marker, identifier = line.partition(' source evidence ID: ')
            if role in _PASSAGE_ROLES and marker and identifier.endswith('.') and identifier[:-1] in source_ids:
                line = role + marker + str(source_ids[identifier[:-1]]) + '.'
        unknowns.append(line)
    data['unknowns'] = unknowns
    return payload


def _watch_filing(policy, event_id, receipt):
    if type(receipt) is not dict or set(receipt) != _WATCH_RECEIPT_FIELDS or not isinstance(receipt['source_url'], str):
        raise JobError('The watch job requires the exact observed SEC descriptor.')
    filename = receipt['source_url'].rsplit('/', 1)[-1]
    filing = FilingIdentity(policy.cik, event_id.rsplit(':', 1)[-1], receipt['form'], filename, receipt['published_at'])
    if filing.filing_id != event_id or receipt['source_url'] != filing.document_url(filename) or policy.rule_for(filing.form) is None:
        raise JobError('The watch descriptor conflicts with current policy or the exact filing identity.')
    return filing


@dataclass(frozen=True)
class AutoIssuerPolicy:
    """Per-issuer template for automatic research on newly observed filings.

    The template must have a total cap of at most $20 and a per-call ceiling
    of at most $0.20, and carry no pre-selected sources. One to three rules map
    filing forms to curated selection rules; a form may match only one rule.
    """
    template_id: str
    template: GenerationConfig
    rules: tuple[SelectionRule, ...]

    def __post_init__(self):
        config = self.template
        if (not isinstance(self.template_id, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.:-]{0,99}', self.template_id, re.ASCII)
                or not isinstance(config, GenerationConfig) or config.cap_usd > Decimal('20')
                or config.execution.maximum_cost_usd > Decimal('0.20')):
            raise JobError('A bounded explicitly authorized automatic-research template is required.')
        if (config.financial_context is not None or config.baseline_source is not None
                or config.source_document is not None or config.current_context is not None
                or config.supporting_context is not None or config.start_character != 0):
            raise JobError('An automatic template cannot carry normalized facts, a baseline, an exhibit or old source windows.')
        if type(self.rules) is not tuple or not 1 <= len(self.rules) <= 3 or any(not isinstance(rule, SelectionRule) for rule in self.rules):
            raise JobError('One through three explicit curated form rules are required.')
        forms = [form for rule in self.rules for form in rule.forms]
        if len(forms) != len(set(forms)):
            raise JobError('A filing form cannot select competing automatic rules.')

    @property
    def cik(self):
        return COMPANY_BY_SYMBOL[self.template.company_symbol]['cik']

    @property
    def fingerprint(self):
        """Digest of the template, rules and policy versions; identical policies produce identical job fingerprints."""
        # Do not add unknown source hashes or retrieval clocks here. Significant
        # algorithm changes require the explicit planning/auto policy version.
        return _digest({'schema': AUTO_POLICY_VERSION, 'template_id': self.template_id,
                        'template': replace(self.template, call_id='server-owned-at-execution'),
                        'rules': self.rules, 'planning_policy': PLANNING_POLICY_VERSION,
                        'core_policy': POLICY_VERSION,
                        'instructions_sha256': sha256(SOURCE_INSTRUCTIONS.encode('utf-8')).hexdigest()})

    def admission_fingerprint(self, filing_id):
        """Digest binding one filing ID to this policy, used to admit automatic jobs."""
        return _digest({'schema': AUTO_POLICY_VERSION, 'cik': self.cik, 'filing_id': filing_id,
                        'auto_policy': self.fingerprint})

    def rule_for(self, form):
        """Return the selection rule that covers a filing form, or None."""
        return next((rule for rule in self.rules if form in rule.forms), None)


class _AcquisitionBlocked(JobError):
    def __init__(self, code):
        self.code = code
        super().__init__('Source acquisition lost its current authorization or evidence access.')


class _GuardedAcquisitionClient(DocumentClient):
    """Check every real index/body boundary, then use the original client."""
    def __init__(self, original, before_request):
        super().__init__(original.user_agent, throttle=original.throttle, fetcher=original.fetcher,
                         now=original.now, monotonic=original.monotonic)
        self._original, self._before_request = original, before_request
        self.transient_failure = None

    def _acquire(self, url, *, published_at, max_bytes=MAX_DOCUMENT_BYTES):
        self._before_request()
        try:
            return self._original._acquire(url, published_at=published_at, max_bytes=max_bytes)
        except TransientSECDocumentError as failure:
            if failure.source_url == url:
                self.transient_failure = failure
            raise


class OwnerAutoGenerationService:
    """Same submit/execute seam used by the existing one owning job worker.

    Dependencies(config) only opens resources in that worker. Its metadata
    service must be the existing deadline-bound exact-filing adapter, and its
    document client must share that SEC client's actual throttle. This wrapper
    neither starts a worker nor reads configuration/credentials from the system.
    """
    def __init__(self, jobs, *, known, policies, dependencies, watch_dependencies=None, watch_headline=None, now=utc_now):
        if (not isinstance(jobs, JobStore) or not isinstance(known, OwnerGenerationService)
                or known.jobs is not jobs or not callable(dependencies)
                or (watch_dependencies is not None and not callable(watch_dependencies))
                or (watch_headline is not None and not callable(watch_headline))
                or type(policies) is not tuple or len(policies) > MAX_ISSUER_POLICIES):
            raise JobError('Explicit shared jobs, known-plan service and bounded automatic runtime are required.')
        self.jobs, self.known, self.dependencies, self.now = jobs, known, dependencies, now
        self.watch_dependencies = watch_dependencies
        self.watch_headline = watch_headline
        self.cost_db_path = known.cost_db_path
        self.policies = {}
        for policy in policies:
            if not isinstance(policy, AutoIssuerPolicy) or policy.cik in self.policies:
                raise JobError('Each curated issuer must have one unambiguous automatic policy.')
            self.policies[policy.cik] = policy
        self._execution = threading.Lock()
        self._admission = threading.RLock()

    def submit(self, *, request_id, symbol, filing_id, previous_version_id=None, watch_filing=None):
        with self._admission:
            return self._submit(request_id=request_id, symbol=symbol, filing_id=filing_id,
                                previous_version_id=previous_version_id, watch_filing=watch_filing)

    def _submit(self, *, request_id, symbol, filing_id, previous_version_id, watch_filing):
        if not isinstance(symbol, str) or symbol not in COMPANY_BY_SYMBOL:
            raise JobError('Select a supported company.')
        cik = COMPANY_BY_SYMBOL[symbol]['cik']
        if not isinstance(filing_id, str) or not re.fullmatch(r'sec:' + cik + r':[0-9]{10}-[0-9]{2}-[0-9]{6}', filing_id, re.ASCII):
            raise JobError('An exact filing identity for the selected issuer is required.')
        def replay():
            old = self.jobs.get_request(request_id)
            if old is not None and (old.kind, old.symbol, old.version_id, old.payload.get('filing_id')) != ('research', symbol, previous_version_id, filing_id):
                raise JobConflict('This request identity belongs to different client work.')
            return old
        old = replay()
        if old is not None:
            return old
        policy = self.policies.get(cik)
        if request_id == filing_watch_retry_request_id(filing_id):
            raise JobConflict('The automatic SEC retry requires internal admission.')
        if (cik, filing_id) in self.known.plans or policy is None:
            return self.known.submit(request_id=request_id, symbol=symbol, filing_id=filing_id, previous_version_id=previous_version_id)
        payload = {'filing_id': filing_id, 'auto_policy_id': policy.fingerprint}
        if watch_filing is not None:
            _watch_filing(policy, filing_id, watch_filing)
            if request_id != filing_watch_request_id(filing_id):
                raise JobError('An exact internal filing-watch request ID is required.')
            payload['watch_filing'] = watch_filing
        try:
            return self.jobs.submit(request_id=request_id, kind='research', symbol=symbol, version_id=previous_version_id,
                                    payload=payload, fingerprint=policy.admission_fingerprint(filing_id))
        except JobConflict:
            old = replay()
            if old is None:
                raise
            return old

    def submit_watch_retry(self, *, parent, symbol, filing_id, form, published_at, source_url):
        with self._admission:
            return self._submit_watch_retry(parent=parent, symbol=symbol, filing_id=filing_id, form=form,
                                            published_at=published_at, source_url=source_url)

    def _submit_watch_retry(self, *, parent, symbol, filing_id, form, published_at, source_url):
        policy = self.policies.get(COMPANY_BY_SYMBOL[symbol]['cik'])
        descriptor = {'form': form, 'published_at': published_at, 'source_url': source_url}
        if (policy is None or (policy.cik, filing_id) in self.known.plans
                or not filing_watch_retry_parent(parent, event_id=filing_id, symbol=symbol,
                    policy_fingerprint=policy.fingerprint, admission_fingerprint=policy.admission_fingerprint(filing_id), now=self.now())
                or parent.payload['watch_filing'] != descriptor
                or not policy.template.source_permissions.permits_model(self.now())):
            raise JobConflict('The observed filing does not have an eligible automatic SEC retry.')
        _watch_filing(policy, filing_id, descriptor)
        return self.jobs.submit(request_id=filing_watch_retry_request_id(filing_id), kind='research', symbol=symbol,
            version_id=parent.version_id, payload={**parent.payload, 'retry_of': parent.job_id},
            fingerprint=parent.fingerprint, sole_retry_parent=parent)

    def execute(self, claimed):
        """Run a claimed research job.

        Jobs created from a prepared plan are delegated to the prepared service;
        automatic jobs run one at a time, and a concurrent call returns the job's
        current record unchanged.
        """
        if not isinstance(claimed, JobRecord) or claimed.kind != 'research':
            raise JobError('A claimed research job is required.')
        job = self.jobs.get(claimed.job_id)
        if job is None or job.state != 'running' or job.kind != 'research':
            raise JobError('Only the current claimed research job may execute.')
        if set(job.payload) == {'filing_id', 'plan_id'}:
            return self.known.execute(job)
        if not self._execution.acquire(blocking=False):
            return self.jobs.get(job.job_id)
        try:
            return self._execute(job)
        finally:
            self._execution.release()

    def _blocked(self, job, code):
        return self.jobs.finish(job.job_id, state='blocked', error_code=code)

    def _preflight(self, config, runtime):
        # No duck-typed budget/snapshot can replace the actual canonical ledger.
        if (not isinstance(runtime, GenerationDependencies) or not isinstance(runtime.budget, PilotBudgetLedger)
                or not isinstance(runtime.store, PilotStore) or runtime.store.read_only):
            return 'provider_unavailable'
        budget = runtime.budget
        paths = [row[2] for row in budget.connection.execute('PRAGMA database_list') if row[1] == 'main' and row[2]]
        if (len(paths) != 1 or Path(paths[0]).resolve() != self.cost_db_path
                or (budget.start, budget.end, budget.cap) != (config.period_start, config.period_end, config.cap_usd)
                or not Decimal(0) < budget.cap <= Decimal('20')):
            return 'budget_exhausted'
        remaining = budget.snapshot()['remaining_usd']
        for stamp in (self.now(), budget.now()):
            at = _instant(stamp)
            if at < _instant(config.period_start) or (not budget.open_ended and at >= _instant(config.period_end)):
                return 'budget_exhausted'
        if remaining < config.execution.maximum_cost_usd:
            return 'budget_exhausted'
        if not config.source_permissions.permits_model(self.now()):
            return 'evidence_unavailable'
        identity = getattr(runtime.provider, 'identity', None)
        if (not isinstance(identity, ProviderIdentity) or identity.is_test or identity.model != config.model
                or getattr(runtime.provider, 'reasoning_effort', None) != config.reasoning_effort):
            return 'provider_unavailable'
        metadata = runtime.metadata_service
        if (not isinstance(metadata, PreparedMetadataService) or metadata.symbol != config.company_symbol
                or metadata.filing_id != config.filing_id or not isinstance(runtime.document_client, DocumentClient)
                or runtime.document_client.throttle is not getattr(metadata.client, 'throttle', None)):
            return 'provider_unavailable'
        return None

    def _previous(self, runtime, job, config):
        if job.version_id is None:
            return None
        version = self.known._version(runtime.store, job.version_id, COMPANY_BY_SYMBOL[job.symbol]['cik'])
        project_owner_draft(version, company=COMPANY_BY_SYMBOL[job.symbol], now=self.now())
        if version.packet.event_id == config.filing_id and not _snapshots(version):
            raise JobError('Previous source receipts cannot establish a same-event delta.')
        return version

    def _successes(self, job):
        # Existing job history is capped at2000. Read-only internal iteration
        # handles A->B->A without a duplicate paid call when the latest is B.
        with self.jobs._connection() as connection:
            rows = connection.execute("SELECT job_id FROM jobs WHERE kind='research' AND fingerprint=? AND state='succeeded' AND job_id<>? ORDER BY rowid DESC LIMIT ?",
                                      (job.fingerprint, job.job_id, MAX_JOBS)).fetchall()
        return tuple(self.jobs.get(identifier) for (identifier,) in rows)

    def _reuse_candidates(self, runtime, job, config, selection):
        candidates = []
        for old in self._successes(job):
            result = old.result
            if (type(result) is not dict or set(result) != _RESULT_FIELDS or result['schema_version'] != 'assistant-research-result-v1'
                    or result['event_id'] != config.filing_id or result['previous_version_id'] != old.version_id):
                raise JobError('Earlier research result cannot be verified.')
            version = self.known._version(runtime.store, result['version_id'], COMPANY_BY_SYMBOL[job.symbol]['cik'])
            project_owner_draft(version, company=COMPANY_BY_SYMBOL[job.symbol], now=self.now())
            snapshots = _snapshots(version)
            if (not snapshots or version.packet.event_id != config.filing_id
                    or version.provenance.policy_version != POLICY_VERSION or version.provenance.model != config.model):
                raise JobError('Earlier research source/policy cannot be verified.')
            if ({normalized for normalized, _ in snapshots} == {selection.source.normalized_sha256}
                    and version.provenance.provider == runtime.provider.identity.provider):
                candidates.append(version)
        return tuple(candidates)

    def _execute(self, job):
        payload = job.payload
        policy = self.policies.get(COMPANY_BY_SYMBOL[job.symbol]['cik'])
        filing_id = payload.get('filing_id')
        if not isinstance(filing_id, str):
            return self._blocked(job, 'needs_source_selection')
        initial_watch = job.request_id == filing_watch_request_id(filing_id)
        retry = job.request_id == filing_watch_retry_request_id(filing_id)
        keys = set(payload)
        if (policy is None or keys not in (_AUTO_PAYLOAD, _AUTO_PAYLOAD | {'watch_filing'}, _AUTO_PAYLOAD | {'watch_filing', 'retry_of'})
                or ('retry_of' in payload) != retry or ('watch_filing' in payload and not (initial_watch or retry))
                or payload['auto_policy_id'] != policy.fingerprint
                or job.fingerprint != policy.admission_fingerprint(filing_id)):
            return self._blocked(job, 'needs_source_selection')
        watch_filing = _watch_filing(policy, filing_id, payload['watch_filing']) if 'watch_filing' in payload else None
        owner_takeover = False
        if retry:
            if (policy.cik, filing_id) in self.known.plans or not self._valid_retry(job, policy):
                return self._blocked(job, 'superseded_by_owner_request' if self._superseded_retry(job, policy) else 'generation_failed')
        else:
            failed = self.jobs.find('research', None, job.fingerprint, states=('failed',), exclude_job_id=job.job_id)
            if failed is not None:
                owner_takeover = self._manual_after_source_failure(job, failed, policy)
                if not owner_takeover:
                    return self._blocked(job, failed.error_code or 'generation_failed')
                watch_filing = _watch_filing(policy, filing_id, failed.payload['watch_filing'])
        config = replace(policy.template, filing_id=filing_id, call_id='assistant-auto:' + job.fingerprint)
        automatic = initial_watch or retry
        dependencies = self.dependencies
        if self.watch_dependencies is not None and automatic:
            dependencies = self.watch_dependencies
        download_failure = False
        guarded = None
        try:
            with dependencies(config) as runtime:
                code = self._preflight(config, runtime)
                if code is not None:
                    return self._blocked(job, code)
                try:
                    previous = self._previous(runtime, job, config)
                except Exception:
                    return self._blocked(job, 'evidence_unavailable')
                try:
                    feed = runtime.metadata_service.feed([config.company_symbol], 'live')
                except (SelectionError, DisclosureCheckError):
                    return self._blocked(job, 'needs_source_selection')
                items = feed.get('items') if isinstance(feed, dict) and feed.get('mode') == 'live' else None
                if not isinstance(items, list) or len(items) != 1 or type(items[0]) is not dict or items[0].get('id') != filing_id:
                    return self._blocked(job, 'needs_source_selection')
                descriptor = items[0]
                forms = [source.get('excerpt') for source in descriptor.get('sources', []) if type(source) is dict
                    and source.get('title') == 'SEC submissions: form field'
                    and source.get('url') == f"https://data.sec.gov/submissions/CIK{policy.cik}.json"
                    and source.get('published_at') == descriptor.get('published_at')]
                rule = policy.rule_for(forms[0]) if len(forms) == 1 and isinstance(forms[0], str) else None
                if rule is None:
                    return self._blocked(job, 'needs_source_selection')
                if watch_filing is not None and (forms[0], descriptor.get('published_at'), descriptor.get('filing_url')) != (
                        watch_filing.form, watch_filing.published_at, watch_filing.document_url(watch_filing.primary_filename)):
                    return self._blocked(job, 'source_changed')

                def before_source_request():
                    try:
                        self._previous(runtime, job, config)
                    except Exception:
                        raise _AcquisitionBlocked('evidence_unavailable') from None
                    code = self._preflight(config, runtime)
                    if code is not None:
                        raise _AcquisitionBlocked(code)
                    if retry and not self._valid_retry(job, policy):
                        raise _AcquisitionBlocked('superseded_by_owner_request' if self._superseded_retry(job, policy) else 'generation_failed')

                guarded = _GuardedAcquisitionClient(runtime.document_client, before_source_request)
                download_failure = initial_watch and watch_filing is not None
                with acquire_planned_source(descriptor, symbol=config.company_symbol, filing_id=filing_id, rule=rule,
                        document_client=guarded, source_basis=config.source_permissions.basis) as captured:
                    download_failure = False
                    # Source work can cross a period/access boundary. Recheck
                    # before reusing/returning text or reserving any inference.
                    code = self._preflight(config, runtime)
                    if code is not None:
                        return self._blocked(job, code)
                    if automatic and self.watch_headline is not None:
                        reported = captured.earnings_headline()
                        if reported is not None:
                            try:
                                self.watch_headline(reported, expires_at=config.source_permissions.expires_at)
                            except (OSError, ValueError):
                                pass  # The optional figure never blocks source-backed research.
                    if captured.status != 'ready':
                        return self._blocked(job, 'needs_source_selection')
                    try:
                        previous = self._previous(runtime, job, config)
                        candidates = self._reuse_candidates(runtime, job, config, captured.selection)
                    except Exception:
                        return self._blocked(job, 'evidence_unavailable')
                    plan = captured.prepared_plan(config)
                    checked = _CheckedDocuments(captured.document_client, plan)
                    paid_config = replace(plan.config, call_id='assistant-research:' + plan.fingerprint)

                    def reuse_equivalent(packet):
                        inputs = _substantive_input(packet)
                        if inputs is None:
                            return None
                        for version in candidates:
                            if _substantive_input(version.packet) == inputs:
                                code = self._preflight(config, runtime)
                                if code is not None:
                                    raise _AcquisitionBlocked(code)
                                try:
                                    self._previous(runtime, job, config)
                                except Exception:
                                    raise _AcquisitionBlocked('evidence_unavailable') from None
                                return version.id
                        return None

                    @contextmanager
                    def authorize_reservation():
                        # A separate owner request takes precedence if admitted before
                        # this retry commits its reservation. Never hold the lock for inference.
                        with self._admission:
                            if retry and not self._valid_retry(job, policy):
                                raise _AcquisitionBlocked('superseded_by_owner_request' if self._superseded_retry(job, policy) else 'generation_failed')
                            if owner_takeover and not self._manual_after_source_failure(job, failed, policy):
                                raise _AcquisitionBlocked('generation_failed')
                            code = self._preflight(config, runtime)
                            if code is not None:
                                raise _AcquisitionBlocked(code)
                            yield

                    reservation_options = {'reservation_guard': authorize_reservation} if retry or owner_takeover else {}
                    outcome = generate(paid_config, metadata_service=captured.metadata_service, document_client=checked,
                        provider=runtime.provider, budget=runtime.budget, store=runtime.store, now=self.now,
                        reuse_equivalent=reuse_equivalent if candidates else None, **reservation_options)
                    if outcome.state in {'review_required', 'reused'} and outcome.version_id is not None:
                        result = self.known._result(runtime.store, outcome.version_id, job, previous=previous)
                        if outcome.state == 'reused':
                            result['source_checked_at'] = captured.selection.source.retrieved_at
                        return self.jobs.finish(job.job_id, state='succeeded', result=result)
                    if checked.changed:
                        return self._blocked(job, 'source_changed')
                    if outcome.state == 'blocked':
                        return self._blocked(job, 'budget_exhausted' if outcome.reasons == ('Budget reservation was refused; nothing was sent.',) else 'generation_failed')
                    return self.jobs.finish(job.job_id, state='failed', error_code='answer_rejected' if outcome.state == 'rejected' else 'generation_failed')
        except _AcquisitionBlocked as refused:
            return self._blocked(job, refused.code)
        except TransientSECDocumentError as failure:
            code = WATCH_TRANSIENT_ERROR if download_failure and guarded is not None and failure is guarded.transient_failure else 'generation_failed'
            return self.jobs.finish(job.job_id, state='failed', error_code=code)
        except Exception:
            # No source body, exception, credential or account detail escapes.
            return self.jobs.finish(job.job_id, state='failed', error_code='generation_failed')

    def _valid_retry(self, job, policy, *, exclude_job_id=None):
        payload = job.payload
        excluded = {job.job_id, exclude_job_id}
        other_jobs = tuple(other for other in self.jobs.research_for_filing(payload['filing_id']) if other.job_id not in excluded)
        if len(other_jobs) != 1:
            return False
        parent = other_jobs[0]
        return (parent.job_id == payload['retry_of'] and parent.version_id == job.version_id
                and parent.payload.get('watch_filing') == payload['watch_filing']
                and filing_watch_retry_parent(parent, event_id=payload['filing_id'], symbol=job.symbol,
                    policy_fingerprint=policy.fingerprint, admission_fingerprint=job.fingerprint, now=self.now()))

    def _superseded_retry(self, job, policy):
        event = job.payload['filing_id']
        others = [work for work in self.jobs.research_for_filing(event)
                  if work.job_id not in {job.job_id, job.payload['retry_of']}]
        if len(others) != 1:
            return False
        manual = others[0]
        return (manual.state == 'queued' and set(manual.payload) == _AUTO_PAYLOAD and manual.fingerprint == job.fingerprint
                and self._valid_retry(job, policy, exclude_job_id=manual.job_id))

    def _manual_after_source_failure(self, job, failed, policy):
        event = job.payload['filing_id']
        if set(job.payload) != _AUTO_PAYLOAD or not filing_watch_retry_parent(failed, event_id=event, symbol=job.symbol,
                policy_fingerprint=policy.fingerprint, admission_fingerprint=job.fingerprint, now=self.now()):
            return False
        # The normal manual path may take over this exact first attempt after
        # the same cooldown, provided no other request could have spent.
        other_jobs = [other for other in self.jobs.research_for_filing(event) if other.job_id not in {job.job_id, failed.job_id}]
        if not other_jobs:
            return True
        if len(other_jobs) != 1:
            return False
        retry = other_jobs[0]
        return (retry.request_id == filing_watch_retry_request_id(event) and retry.state == 'blocked'
                and retry.error_code == 'superseded_by_owner_request' and retry.payload.get('retry_of') == failed.job_id
                and retry.fingerprint == job.fingerprint)
