"""Optional curated policies: authored manifest/runtime/source, no live credentials."""
from dataclasses import asdict, FrozenInstanceError, replace
from datetime import datetime
from decimal import Decimal
from hashlib import sha256
import io
import json
from unittest.mock import patch
import unittest
import uuid

from backend import assistant_runtime as runtime, owner_jobs, research_api
from backend.documents import DocumentClient, FetchResponse, _normalize_snapshot
from backend.owner_auto_generation import OwnerAutoGenerationService
from backend.owner_jobs import filing_watch_request_id
from backend.research import ProviderIdentity
from tests.test_assistant_api import request
from tests import test_assistant_runtime as existing, test_generate_research as gen
from tests import test_owner_auto_generation as authored
from tests.test_financial_context import value as financial_context_fixture


class CuratedRuntimeTests(unittest.TestCase):
    def setUp(self):
        self.f=existing.RuntimeTests();self.f.setUp();self.addCleanup(self.f.doCleanups)
        self.template=json.loads(self.f.plan_path.read_text())
        self.template['source_permissions']['excerpt_display']=False
        self.template['source_permissions']['derivative_display']=False
        self.template_path=self.f.root/'auto-template.json'
        self.template_path.write_text(json.dumps(self.template))
        self.group={'schema':runtime.AUTO_SCHEMA,'issuers':[{'template_id':'authored-nvda-auto-v1','config_path':'auto-template.json','rules':[asdict(authored.rule())]}]}
        self.f.value['plans']=[];self.f.value['questions']=None;self.f.value['auto_policies']=self.group

    def load(self):return self.f.load()

    def test_legacy_omission_and_empty_optional_group_keep_prepared_only_behavior(self):
        del self.f.value['auto_policies']
        config=self.load()
        self.assertEqual(config.auto_policies,())
        self.assertIn('0 curated issuer policies (none)',runtime.configured_coverage(config))
        self.f.value['auto_policies']={'schema':runtime.AUTO_SCHEMA,'issuers':[]}
        self.assertEqual(self.load().auto_policies,())

    def test_closed_versioned_rules_and_frozen_template_are_loaded_without_discovery(self):
        config=self.load();policy=config.auto_policies[0]
        self.assertEqual(policy.template_id,'authored-nvda-auto-v1')
        self.assertEqual(policy.template.company_symbol,'NVDA')
        self.assertEqual(policy.rules[0].forms,('10-Q','10-K'))
        self.assertFalse(policy.template.source_permissions.excerpt_display)
        fingerprint=policy.fingerprint
        self.template_path.write_text('invalid after explicit load')
        self.group['issuers'][0]['rules'][0]['passages'][0]['start_heading']='changed mutable caller data'
        self.assertEqual(policy.fingerprint,fingerprint)
        with self.assertRaises(FrozenInstanceError):policy.template_id='different'
        with self.assertRaises(FrozenInstanceError):policy.rules[0].rule_id='different'
        self.assertIn('NVDA:10-K,10-Q',runtime.configured_coverage(config))
        self.assertIn('No current source layout',runtime.configured_coverage(config))

    def test_auto_dryrun_does_not_read_credentials_environment_databases_or_start_clients(self):
        self.load();before=self.f.tree()
        with patch.object(runtime,'_credentials',side_effect=AssertionError('credential lookup')), \
             patch.object(runtime,'verify_runtime_state',side_effect=AssertionError('database content')), \
             patch.object(runtime,'build_runtime',side_effect=AssertionError('worker/client construction')):
            out=io.StringIO();err=io.StringIO()
            self.assertEqual(runtime.main(['--config',str(self.f.path)],out=out,err=err,environment=existing.NoEnvironment()),0)
        self.assertIn('1 curated issuer policies (NVDA:10-K,10-Q)',out.getvalue())
        self.assertIn('No current source layout',out.getvalue())
        self.assertEqual(err.getvalue(),'');self.assertEqual(before,self.f.tree())

    def test_malformed_closed_shapes_form_conflicts_witnesses_and_bounds_refuse(self):
        original=json.dumps(self.f.value)
        mutations=[
            lambda v:v.update(auto_policies=None),
            lambda v:v['auto_policies'].update(schema='unknown-v2'),
            lambda v:v['auto_policies'].update(extra=True),
            lambda v:v['auto_policies'].update(issuers={}),
            lambda v:v['auto_policies'].update(issuers=v['auto_policies']['issuers']*17),
            lambda v:v['auto_policies']['issuers'][0].update(extra=True),
            lambda v:v['auto_policies']['issuers'][0].update(rules=[]),
            lambda v:v['auto_policies']['issuers'][0].update(rules=v['auto_policies']['issuers'][0]['rules']*2),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0].update(source_url='https://untrusted.invalid'),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0].update(forms='10-Q'),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0].update(forms=['6-K']),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0].update(passages=[]),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0]['passages'][0].update(period_literals=[]),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0]['passages'][0].update(unit_literals='USD'),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0]['passages'][0].update(raw_body='not permitted'),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0]['passages'][0].update(maximum_characters=2001),
            lambda v:v['auto_policies']['issuers'][0]['rules'][0]['passages'][0].update(minimum_characters=True),
        ]
        for mutation in mutations:
            self.f.value=json.loads(original);mutation(self.f.value)
            with self.subTest(mutation=mutations.index(mutation)),self.assertRaises(ValueError):self.load()

    def test_template_period_cap_normalized_facts_and_old_windows_refuse(self):
        original=json.dumps(self.template)
        mutations=[lambda v:v['budget'].update(period_end='2026-11-23T00:00:00Z'),
                   lambda v:v['budget'].update(cap_usd='0.5'),
                   lambda v:v['execution'].update(maximum_cost_usd='0.21'),
                   lambda v:v.update(financial_context=financial_context_fixture()),
                   lambda v:v.update(start_character=1),
                   lambda v:v.update(baseline_source={'filing_id':gen.BASELINE_FILING,'start_character':0,'maximum_excerpt_characters':200}),
                   lambda v:v.update(source_document={'filename':'old-exhibit.htm','sequence':2,'document_type':'EX-99.1'}),
                   lambda v:v.update(current_context={'start_character':10000,'maximum_excerpt_characters':200},maximum_excerpt_characters=200),
                   lambda v:v.update(current_context={'start_character':10000,'maximum_excerpt_characters':200},
                       supporting_context={'start_character':20000,'maximum_excerpt_characters':200},maximum_excerpt_characters=200)]
        for mutation in mutations:
            value=json.loads(original);mutation(value);self.template_path.write_text(json.dumps(value))
            with self.subTest(mutation=mutations.index(mutation)),self.assertRaises(ValueError):self.load()
        self.template_path.write_text(original)
        config=self.load()
        with self.assertRaises(ValueError):replace(config,auto_policies=(config.auto_policies[0],)*2)
        with self.assertRaises(ValueError):replace(config,cap_usd=Decimal('.5'))

    def test_duplicate_template_or_issuer_alias_or_rule_identity_refuses(self):
        first=self.group['issuers'][0]
        self.group['issuers'].append(dict(first,template_id='other-nvda-template'))
        with self.assertRaises(ValueError):self.load()
        self.group['issuers']=self.group['issuers'][:1]
        extra=asdict(authored.rule());extra['forms']=['10-K']
        first['rules'][0]['forms']=['10-Q'];first['rules'].append(extra)
        with self.assertRaises(ValueError):self.load()  # same rule identity, competing definitions

    def test_auto_only_assembly_admission_and_immediate_completed_receipt_share_clock(self):
        self.check_completed_receipt(auto=True)

    def test_prepared_only_immediate_completed_receipt_uses_same_reader_clock(self):
        self.check_completed_receipt(auto=False)

    def test_newly_watched_filing_and_manual_create_reuse_only_equivalent_evidence(self):
        self.f.value["filing_watch_enabled"] = True
        config = self.load()
        symbol, cik = "NVDA", "0001045810"
        accession = "0001045810-26-999992"
        event = f"sec:{cik}:{accession}"
        clock = existing.NOW
        seen_new = False
        document_body = authored.RAW
        document_budgets = []

        class FixedTime(datetime):
            @classmethod
            def now(cls, tz=None):
                current = datetime.fromisoformat(clock)
                return current.astimezone(tz) if tz is not None else current.replace(tzinfo=None)

        def metadata_fetch(url, **bounds):
            requested_cik = url.rsplit("CIK", 1)[1].split(".")[0]
            rows = []
            if requested_cik == cik:
                rows.append(("0001045810-26-999991", "10-Q", "2026-11-19",
                             "authored-old.htm", "2026-11-19T19:00:00Z"))
                if seen_new:
                    rows.insert(0, (accession, "10-Q", "2026-11-19",
                                    "authored-new.htm", "2026-11-19T20:05:00Z"))
            fields = ("accessionNumber", "form", "filingDate", "primaryDocument", "acceptanceDateTime")
            recent = {field: [row[position] for row in rows] for position, field in enumerate(fields)}
            return json.dumps({"cik": requested_cik, "filings": {"recent": recent}}).encode()

        def sec_factory(user_agent, cache_dir):
            client = research_api.SECClient(user_agent, cache_dir=cache_dir, fetcher=metadata_fetch)
            client.throttle = gen.Throttle()
            return client

        def document_factory(user_agent, *, throttle, stream_budget_seconds=30):
            def fetch(request, **bounds):
                self.assertTrue(request.full_url.endswith("/authored-new.htm"))
                document_budgets.append(stream_budget_seconds)
                return FetchResponse(200, document_body, request.full_url)
            return DocumentClient(user_agent, throttle=throttle, fetcher=fetch, now=lambda: clock,
                                  stream_budget_seconds=stream_budget_seconds)

        provider = gen.Provider()
        provider.identity = ProviderIdentity("offline-fixture", "fixture-generation-model", False)
        with patch.object(owner_jobs, "datetime", FixedTime), patch.object(research_api, "datetime", FixedTime), \
                patch.object(runtime, "SECClient", side_effect=sec_factory), \
                patch.object(runtime, "DocumentClient", side_effect=document_factory), \
                patch.object(runtime, "OpenAIResearchProvider", return_value=provider):
            handle = runtime.build_runtime(config, api_key="authored-placeholder-not-a-key", token="a" * 64)
            self.addCleanup(handle.close)
            service = handle.service
            watch = service.filing_watch
            watch.tick(service)
            self.assertEqual(service.jobs.research_for_filing(event), ())
            seen_new, clock = True, "2026-11-19T20:30:00Z"
            for cached in config.sec_cache_dir.glob("*.json"):
                cached.unlink()
            watch.tick(service)
            watched = service.jobs.get_request(filing_watch_request_id(event))
            self.assertEqual(watched.state, "queued")
            manual_body = {"request_id": str(uuid.uuid4()), "symbol": symbol, "filing_id": event,
                           "previous_version_id": None}
            manual = service.submit_research(manual_body)

            first = service.run_one()
            self.assertEqual(first.job_id, watched.job_id)
            self.assertEqual(first.state, "succeeded", first.receipt())
            version_id = first.result["version_id"]
            original = service.owner.reader.get_version(cik, version_id)
            self.assertIn(sha256(authored.RAW).hexdigest(), " ".join(original.packet.unknowns))

            clock = "2026-11-19T20:31:00Z"
            document_body = authored.RAW + b"<!-- harmless archive markup -->"
            reused = service.run_one()
            self.assertEqual(reused.job_id, manual.job_id)
            self.assertEqual(reused.state, "succeeded", reused.receipt())
            self.assertEqual(reused.result["version_id"], version_id)
            self.assertEqual(reused.result["source_checked_at"], clock)
            self.assertEqual(service.owner.reader.get_version(cik, version_id), original)
            self.assertEqual(provider.calls, 1)
            self.assertEqual(service.receipt(manual.job_id)["state"], "succeeded")

            clock = "2026-11-19T20:32:00Z"
            document_body = authored.RAW.replace(b"Authored source-only body.", b"Authored changed operating context.")
            service.submit_research({**manual_body, "request_id": str(uuid.uuid4()), "previous_version_id": version_id})
            changed = service.run_one()
            self.assertEqual(changed.state, "succeeded", changed.receipt())
            self.assertEqual(changed.result["previous_version_id"], version_id)
            self.assertEqual(changed.result["change_kind"], "changed_source_snapshot")
            self.assertNotEqual(changed.result["version_id"], version_id)
            self.assertEqual(provider.calls, 2)
            self.assertEqual(document_budgets, [75.0, 30.0, 30.0])
            self.assertEqual(watch.budget_snapshot()["committed_usd"], Decimal(".010"))

            status, updates, _ = request(service, "/owner/v1/filing-watch")
            self.assertEqual(status, 200)
            item = next(item for item in updates["items"] if item["event_id"] == event)
            self.assertEqual((item["status"], item["version_id"]), ("ready", changed.result["version_id"]))
            draft = service.owner.draft(symbol, item["version_id"])
            self.assertEqual((draft["review_status"], draft["publication_status"]), ("not_verified", "unpublished"))

    def check_completed_receipt(self, *, auto):
        filing_id = 'sec:0001045810:0001045810-26-999992' if auto else gen.FILING
        if not auto:
            self.f.value.pop('auto_policies')
            normalized, raw_hash = _normalize_snapshot(authored.RAW, 'text/html')
            self.f.value['plans'] = [{'plan_id': 'authored-exact-plan', 'config_path': 'auto-template.json',
                'raw_sha256': raw_hash, 'normalized_sha256': sha256(normalized.encode('utf-8')).hexdigest()}]
        config=self.load()
        precise=datetime.fromisoformat(existing.NOW).replace(microsecond=500000)
        class FrozenDateTime(datetime):
            @classmethod
            def now(cls,tz=None):return precise.astimezone(tz) if tz is not None else precise.replace(tzinfo=None)
        metadata_calls=[];body_calls=[];clients=[]
        payload={'cik':'0001045810','filings':{'recent':{'accessionNumber':[filing_id.rsplit(':',1)[1]],'form':['10-Q'],
            'filingDate':['2026-11-17'],'primaryDocument':['authored-new.htm'],'acceptanceDateTime':['2026-11-17T18:00:00Z']}}}
        def metadata_fetch(url,**bounds):metadata_calls.append((url,bounds));return json.dumps(payload).encode()
        def sec_factory(user_agent,cache_dir):
            client=research_api.SECClient(user_agent,cache_dir=cache_dir,fetcher=metadata_fetch);clients.append(client);return client
        def body_fetch(request,**bounds):body_calls.append((request.full_url,bounds));return FetchResponse(200,authored.RAW,request.full_url)
        def doc_factory(user_agent,*,throttle):return DocumentClient(user_agent,throttle=throttle,fetcher=body_fetch)
        provider=gen.Provider();provider.identity=ProviderIdentity('offline-fixture','fixture-generation-model',False)
        with patch.object(owner_jobs,'datetime',FrozenDateTime),patch.object(research_api,'datetime',FrozenDateTime), \
             patch.object(runtime,'SECClient',side_effect=sec_factory),patch.object(runtime,'DocumentClient',side_effect=doc_factory), \
             patch.object(runtime,'OpenAIResearchProvider',return_value=provider):
            handle=runtime.build_runtime(config,api_key='authored-placeholder-not-a-key',token='a'*64)
            self.addCleanup(handle.close)
            self.assertEqual(isinstance(handle.service.generation,OwnerAutoGenerationService),auto)
            self.assertEqual(metadata_calls,[]);self.assertEqual(body_calls,[]);self.assertEqual(provider.calls,0)
            self.assertTrue(handle.service.capabilities()['research_enabled'])
            request={'request_id':str(uuid.uuid4()),'symbol':'NVDA','filing_id':filing_id,'previous_version_id':None}
            queued=handle.service.submit_research(request)
            self.assertEqual(queued.state,'queued');self.assertEqual(metadata_calls,[])
            result=handle.service.run_one()
            self.assertEqual(result.state,'succeeded',result.receipt())
            # No one-second sleep or retry: same closed source/owner result must
            # be readable immediately, even with a precise job clock at .500.
            receipt=handle.service.receipt(result.job_id)
            self.assertEqual(receipt['state'],'succeeded')
            draft=handle.service.owner.draft('NVDA',receipt['result']['version_id'])
            self.assertEqual(draft['review_status'],'not_verified');self.assertEqual(draft['publication_status'],'unpublished')
            self.assertFalse(draft['sources'][0]['permissions']['excerpt_display'])
            self.assertFalse(draft['sources'][0]['permissions']['derivative_display'])
            self.assertEqual(provider.calls,1);self.assertEqual(len(metadata_calls),1);self.assertEqual(len(body_calls),1)
            self.assertIs(handle.service.owner.filing_checker.client,clients[0])
            dependency_config = config.auto_policies[0].template if auto else config.plans[0]
            with handle.service.generation.dependencies(dependency_config) as deps:
                self.assertIs(deps.document_client.throttle,deps.metadata_service.client.throttle)
                self.assertEqual(deps.budget.snapshot()['committed_usd'],Decimal('.005'))
            self.assertEqual(handle.service.submit_research(request).job_id,queued.job_id)
            self.assertEqual(provider.calls,1)


if __name__=='__main__':unittest.main()
