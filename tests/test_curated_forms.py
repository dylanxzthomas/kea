"""Authored format paths only: no actual issuer coverage, sources or provider."""
from contextlib import contextmanager
from dataclasses import asdict, replace
from decimal import Decimal
from hashlib import sha256
import json
import unittest
from unittest.mock import patch
import uuid

from backend import documents as d, generate_research as g, source_documents as sd
from backend import assistant_runtime, owner_auto_generation as auto
from backend import planned_source_acquisition as acquisition, research_api
from backend.owner_generation import GenerationDependencies, OwnerGenerationService, PreparedMetadataService
from backend.owner_jobs import JobStore
from backend.owner_projection import project_owner_draft
from backend.source_planner import SelectionRule
from backend.storage import PilotStore
from tests import test_generate_research as gt, test_planned_source_acquisition as source


ACCESSION = '0001193125-26-999991'  # Authored filing-agent prefix, distinct from issuer CIK.


def descriptor(symbol, form):
    company = research_api.COMPANY_BY_SYMBOL[symbol]
    payload = {'cik':company['cik'], 'filings':{'recent':{
        'accessionNumber':[ACCESSION], 'form':[form], 'filingDate':['2026-11-17'],
        'primaryDocument':['authored-primary.htm'], 'acceptanceDateTime':['2026-11-17T18:00:00Z']}}}
    item = research_api.normalize_submissions(company, payload, '2026-11-18T18:00:00Z')[0][0]
    return payload, item


def index(item, form, symbol, *, extra='', cik=None, accession=None):
    parent = sd.FilingIdentity(research_api.COMPANY_BY_SYMBOL[symbol]['cik'], ACCESSION, form,
                              'authored-primary.htm', item['published_at'])
    def row(sequence, filename, kind, *, href=None):
        url = parent.archive_path + filename if href is None else href
        return f'<tr><td>{sequence}</td><td>Authored file</td><td><a href="{url}">{filename}</a></td><td>{kind}</td><td>1234</td></tr>'
    body = (f'<html><body>SEC Accession No. {accession or ACCESSION} CIK: {cik or parent.cik}'
            '<table summary="Document Format Files"><tr><th>Seq</th><th>Description</th><th>Document</th><th>Type</th><th>Size</th></tr>'
            + row(1,parent.primary_filename,form) + row(2,'authored-report.htm','EX-99.1') + extra + '</table></body></html>')
    return body.encode(), parent, row


class CuratedFormsTests(unittest.TestCase):
    def setUp(self):
        self.f = gt.GenerationTests(); self.f.setUp(); self.addCleanup(self.f.tearDown)
        self.f.provider.identity = replace(self.f.provider.identity, is_test=False)
        self.calls = []

    def config(self, symbol, item):
        return replace(self.f.config, company_symbol=symbol, filing_id=item['id'],
            source_permissions=replace(self.f.config.source_permissions, excerpt_display=False, derivative_display=False),
            execution=replace(self.f.config.execution, maximum_cost_usd=Decimal('.05')))

    def client(self, item, raw_index=None, parent=None, body=source.RAW):
        clocks = iter(['2026-11-18T19:00:00Z','2026-11-18T19:00:01Z'])
        def fetch(request, **bounds):
            self.calls.append((request.full_url,bounds))
            response = raw_index if parent is not None and request.full_url == parent.index_url else body
            return d.FetchResponse(200,response,request.full_url)
        return d.DocumentClient('Authored fixture fixture@invalid.invalid', throttle=self.f.throttle,
                                fetcher=fetch, now=lambda:next(clocks))

    def acquire(self, symbol, item, rule, client):
        return acquisition.acquire_planned_source(item, symbol=symbol, filing_id=item['id'], rule=rule,
            document_client=client, source_basis=source.BASIS)

    def generate(self, captured, config):
        plan = captured.prepared_plan(config)
        result = g.generate(plan.config, metadata_service=captured.metadata_service,
            document_client=captured.document_client, provider=self.f.provider,
            budget=self.f.budget, store=self.f.store, now=lambda:gt.NOW)
        return plan, result

    def test_primary_424b4_one_body_replays_core_saves_private_and_preserves_receipts(self):
        _, item = descriptor('ANT','424B4')
        rule = SelectionRule('authored-prospectus','primary',('424B4',),source.rule().passages)
        with self.acquire('ANT',item,rule,self.client(item)) as captured:
            self.assertEqual(captured.status,'ready',captured.reason)
            self.assertEqual(captured.selection.source.filing.form,'424B4')
            self.assertIsNone(captured.selection.source.indexed_document)
            plan, result = self.generate(captured,self.config('ANT',item))
            self.assertEqual(result.state,'review_required',result)
            self.assertIsNone(plan.config.source_document)
            self.assertEqual(plan.raw_sha256,sha256(source.RAW).hexdigest())
        self.assertEqual([url for url,_ in self.calls],[item['filing_url']])
        self.assertEqual(self.f.provider.calls,1)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],Decimal('.005'))
        with PilotStore(self.f.research_db,read_only=True) as reopened:
            version = reopened.get_version(result.version_id)
            dto = project_owner_draft(version,company=research_api.COMPANY_BY_SYMBOL['ANT'],now=gt.NOW)
            self.assertEqual(dto['event_id'],item['id'])
            self.assertEqual(dto['sources'][0]['url'],item['filing_url'])
            self.assertFalse(dto['sources'][0]['permissions']['excerpt_display'])
            self.assertEqual(dto['publication_status'],'unpublished')

    def test_six_k_unique_ex991_index_body_replay_preserves_both_clocks_and_full_index_hash(self):
        _, item = descriptor('TSM','6-K')
        raw_index, parent, _ = index(item,'6-K','TSM')
        rule = SelectionRule('authored-foreign-report','index_bound_ex99_1',('6-K',),source.rule().passages)
        with self.acquire('TSM',item,rule,self.client(item,raw_index,parent)) as captured:
            self.assertEqual(captured.status,'ready',captured.reason)
            bound = captured.selection.source.indexed_document
            self.assertEqual(bound.filing.form,'6-K')
            self.assertNotEqual(ACCESSION[:10],bound.filing.cik)
            self.assertEqual(bound.index_raw_sha256,sha256(raw_index).hexdigest())
            self.assertEqual(bound.index_retrieved_at,'2026-11-18T19:00:00Z')
            self.assertEqual(captured.selection.source.retrieved_at,'2026-11-18T19:00:01Z')
            plan,result = self.generate(captured,self.config('TSM',item))
            self.assertEqual(result.state,'review_required',result)
            self.assertEqual(plan.config.source_document,sd.ExhibitSelection('authored-report.htm',2))
            evidence = self.f.provider.packet.evidence[0]
            self.assertEqual(evidence.url,parent.document_url('authored-report.htm'))
            self.assertTrue(any(bound.index_raw_sha256 in note and 'index retrieved 2026-11-18T19:00:00Z' in note
                                for note in self.f.provider.packet.unknowns))
            self.assertTrue(any('2026-11-18T19:00:01Z' == s.retrieved_at for s in self.f.provider.packet.evidence))
        self.assertEqual([url for url,_ in self.calls],[parent.index_url,parent.document_url('authored-report.htm')])
        self.assertNotIn(item['filing_url'],[url for url,_ in self.calls])
        self.assertEqual(self.f.provider.calls,1)
        with PilotStore(self.f.research_db,read_only=True) as reopened:
            dto = project_owner_draft(reopened.get_version(result.version_id),company=research_api.COMPANY_BY_SYMBOL['TSM'],now=gt.NOW)
            self.assertEqual(dto['sources'][0]['retrieved_at'],'2026-11-18T19:00:01Z')
            self.assertEqual(dto['review_status'],'not_verified')

    def test_equivalent_inputs_keep_the_exact_bound_exhibit_url(self):
        _, item = descriptor('TSM', '6-K')
        raw_index, parent, _ = index(item, '6-K', 'TSM')
        rule = SelectionRule('authored-foreign-report', 'index_bound_ex99_1', ('6-K',), source.rule().passages)
        inputs = []

        def collect(packet):
            inputs.append(auto._substantive_input(packet))
            return 'research:' + 'a' * 64

        for body, exhibit_index in (
            (source.RAW, raw_index),
            (source.RAW + b'<!-- formatting only -->', raw_index + b'<!-- formatting only -->'),
            (source.RAW, raw_index.replace(b'authored-report.htm', b'another-report.htm')),
        ):
            with self.acquire('TSM', item, rule, self.client(item, exhibit_index, parent, body)) as captured:
                plan = captured.prepared_plan(self.config('TSM', item))
                result = g.generate(plan.config, metadata_service=captured.metadata_service,
                                    document_client=captured.document_client, provider=self.f.provider,
                                    budget=self.f.budget, store=self.f.store, now=lambda: gt.NOW,
                                    reuse_equivalent=collect)
                self.assertEqual(result.state, 'reused')
        self.assertEqual(inputs[0], inputs[1])
        self.assertNotEqual(inputs[0], inputs[2])
        self.assertEqual(self.f.provider.calls, 0)

    def test_bad_or_ambiguous_six_k_index_never_fetches_report_or_falls_back_to_cover(self):
        _, item = descriptor('TSM','6-K')
        good,parent,row = index(item,'6-K','TSM')
        cases = [good.replace(b'</table>',row(3,'other-report.htm','EX-99.1').encode()+b'</table>'),
                 good.replace(b'EX-99.1',b'EX-99.2'),
                 good.replace(b'<td>1234</td>',b'<td>invalid-size</td>',1),
                 good.replace(b'<td>6-K</td>',b'<td>8-K</td>',1),
                 good.replace(b'authored-primary.htm',b'changed-primary.htm'),
                 good.replace((parent.archive_path+'authored-report.htm').encode(),b'https://untrusted.invalid/report.htm'),
                 good.replace(parent.cik.encode(),b'0000320193',1),
                 good.replace(ACCESSION.encode(),b'0001193125-26-999990',1),
                 good.replace(parent.archive_path.encode(),b'/Archives/edgar/data/1/000119312526999991/',1)]
        rule = SelectionRule('authored-foreign-report','index_bound_ex99_1',('6-K',),source.rule().passages)
        for raw in cases:
            self.calls.clear()
            with self.subTest(raw_hash=sha256(raw).hexdigest()):
                try:
                    with self.acquire('TSM',item,rule,self.client(item,raw,parent)) as captured:
                        self.assertEqual(captured.status,'needs_source_selection')
                        with self.assertRaises(acquisition.PlannedAcquisitionError):captured.prepared_plan(self.config('TSM',item))
                except ValueError:
                    pass  # Full-index binding refuses malformed/foreign records.
                self.assertEqual([url for url,_ in self.calls],[parent.index_url])
        self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)

    def test_six_k_report_without_financial_witnesses_is_not_replaced_by_cover(self):
        _,item = descriptor('TSM','6-K')
        raw_index,parent,_ = index(item,'6-K','TSM')
        rule = SelectionRule('authored-foreign-report','index_bound_ex99_1',('6-K',),source.rule().passages)
        with self.acquire('TSM',item,rule,self.client(item,raw_index,parent,body=b'<p>Authored cover only; see attached report.</p>')) as captured:
            self.assertEqual(captured.status,'needs_source_selection')
            self.assertEqual(captured.selection.passages,())
        self.assertEqual([url for url,_ in self.calls],[parent.index_url,parent.document_url('authored-report.htm')])
        self.assertEqual(self.f.provider.calls,0)

    def test_six_k_explicit_override_cannot_bypass_unique_ex991_requirement_or_contact(self):
        _,item = descriptor('TSM','6-K')
        raw_index,parent,row = index(item,'6-K','TSM')
        ambiguous,_,_ = index(item,'6-K','TSM',extra=row(3,'another-report.htm','EX-99.1'))
        rule = SelectionRule('authored-foreign-report','index_bound_ex99_1',('6-K',),source.rule().passages)
        for raw in (raw_index,ambiguous):
            client=self.client(item,raw,parent)
            with acquisition.acquire_planned_source(item,symbol='TSM',filing_id=item['id'],rule=rule,
                    document_client=client,source_basis=source.BASIS,
                    exhibit_selection=sd.ExhibitSelection('authored-report.htm',2)) as captured:
                self.assertEqual(captured.reason_code,'unsupported_scope')
                self.assertEqual(captured.status,'needs_source_selection')
        self.assertEqual(self.calls,[])
        self.assertEqual(self.f.provider.calls,0)

    def test_unsupported_scopes_and_forms_refuse_before_any_acquisition(self):
        for scope,forms in [('primary',('6-K',)),('index_bound_ex99_1',('424B4',)),
                            ('primary',('S-1',)),('primary',('20-F',)),('index_bound_ex99_1',('6-K/A',)),
                            ('primary',('424B4/A',)),('primary',('8-K',))]:
            with self.subTest(scope=scope,forms=forms),self.assertRaises(ValueError):
                SelectionRule('authored-unsupported',scope,forms,source.rule().passages)
        # A valid rule cannot be repurposed for another actual descriptor form.
        for symbol,form in [('TSM','6-K'),('ANT','424B4')]:
            _,item = descriptor(symbol,form)
            with self.acquire(symbol,item,source.rule(),self.client(item)) as captured:
                self.assertEqual(captured.reason_code,'unsupported_scope')
        self.assertEqual(self.calls,[])
        self.assertEqual(self.f.provider.calls,0)

    def test_424b4_exhibit_binder_explicitly_refuses_even_a_well_formed_index(self):
        _,item = descriptor('ANT','424B4')
        raw_index,parent,_ = index(item,'424B4','ANT')
        with self.assertRaises(sd.SourceDocumentError):
            sd.bind_exhibit(raw_index,index_url=parent.index_url,retrieved_at='2026-11-18T19:00:00Z',
                content_type='text/html',filing=parent,selection=sd.ExhibitSelection('authored-report.htm',2))
        with self.assertRaises(sd.SourceDocumentError):
            sd.IndexedDocument(parent,sd.ExhibitSelection('authored-report.htm',2),
                parent.document_url('authored-report.htm'),parent.index_url,sha256(raw_index).hexdigest(),
                '2026-11-18T19:00:00Z',1234)

    def test_runtime_closed_optional_rules_accept_only_explicit_new_form_scope_pairs(self):
        path = self.f.directory/'authored-template.json'
        value = gt.config_value()
        value['execution']['maximum_cost_usd']='.05'
        path.write_text(json.dumps(value))
        for scope,forms in [('primary',('10-Q','10-K','424B4')),('index_bound_ex99_1',('8-K','6-K'))]:
            rule = SelectionRule('authored-form-mapping',scope,forms,source.rule().passages)
            entry = {'schema':assistant_runtime.AUTO_SCHEMA,'issuers':[{'template_id':'authored-only',
                'config_path':path.name,'rules':[json.loads(json.dumps(asdict(rule)))]}]}
            policy = assistant_runtime._auto_policies(entry,self.f.directory)[0]
            self.assertEqual(policy.rules[0],rule)
            self.assertIsNone(policy.template.financial_context)

    def test_six_k_active_period_ending_after_index_blocks_body_and_model_via_auto_guard(self):
        payload,item = descriptor('TSM','6-K')
        raw_index,parent,_ = index(item,'6-K','TSM')
        config = self.config('TSM',item)
        rule = SelectionRule('authored-foreign-report','index_bound_ex99_1',('6-K',),source.rule().passages)
        clock = [gt.NOW]
        metadata_calls=[]
        def metadata(url,**bounds):metadata_calls.append((url,bounds));return json.dumps(payload).encode()
        sec = research_api.SECClient('Authored fixture fixture@invalid.invalid',cache_dir=self.f.directory/'cache',fetcher=metadata)
        sec.throttle=self.f.throttle
        def fetch(request,**bounds):
            self.calls.append((request.full_url,bounds))
            self.assertEqual(request.full_url,parent.index_url)
            clock[0]=config.period_end
            return d.FetchResponse(200,raw_index,request.full_url)
        client=d.DocumentClient(sec.user_agent,throttle=sec.throttle,fetcher=fetch,now=lambda:'2026-11-18T19:00:00Z')
        jobs=JobStore(self.f.directory/'jobs.sqlite3',now=lambda:clock[0])
        @contextmanager
        def dependencies(c):
            yield GenerationDependencies(PreparedMetadataService(sec,symbol=c.company_symbol,filing_id=c.filing_id),
                client,self.f.provider,self.f.budget,self.f.store)
        known=OwnerGenerationService(jobs,plans=(),dependencies=lambda _:None,cost_db_path=self.f.cost_db,now=lambda:clock[0])
        service=auto.OwnerAutoGenerationService(jobs,known=known,
            policies=(auto.AutoIssuerPolicy('authored-tsm-only',config,(rule,)),),dependencies=dependencies,now=lambda:clock[0])
        with patch.object(research_api,'utc_now',return_value='2026-11-18T18:00:00Z'):
            queued=service.submit(request_id=str(uuid.uuid4()),symbol='TSM',filing_id=item['id'])
            done=service.execute(jobs.claim(queued.job_id))
        self.assertEqual(done.state,'blocked',done.receipt())
        self.assertEqual(done.error_code,'budget_exhausted')
        self.assertEqual(len(metadata_calls),1)
        self.assertEqual([url for url,_ in self.calls],[parent.index_url])
        self.assertEqual(self.f.provider.calls,0)
        self.assertEqual(self.f.budget.snapshot()['committed_usd'],0)


if __name__ == '__main__':
    unittest.main()
