"""Authored indexed-selection fixtures only; no actual source/model/credentials.

Some owner roundtrip fixtures deliberately use non-test-shaped callback metadata
to exercise the private boundary. They are never real research or human review.
"""
from copy import deepcopy
from dataclasses import FrozenInstanceError, replace
from decimal import Decimal
import json
from pathlib import Path
import tempfile
import unittest

from backend import model_provider as m
from backend import research as r
from backend import source_segments as s
from backend.owner_api import DatabaseOwnerReader, OwnerResearchService
from backend.storage import PilotStore
from tests import test_model_provider as provider_fixture
from tests import test_research as core_fixture
from tests import test_owner_api as owner_fixture
from tests.test_input_capacity import enriched_packet


def citation(evidence, first=1, last=1):
    return {"evidence_id": evidence.id, "source_version": evidence.source_version,
            "start_segment": first, "end_segment": last}


def indexed(packet, *, first=1, last=1):
    return {"schema": r.INDEXED_SCHEMA_VERSION, "packet_hash": packet.fingerprint,
            "title": "Authored source disclosure", "summary_fact_index": 0,
            "facts": [{"citations": [citation(packet.evidence[0], first, last)]}],
            "interpretations": [], "questions": ["What business context is missing?"]}


class SegmentCatalogTests(unittest.TestCase):
    def test_deterministic_lossless_unicode_whitespace_crlf_and_long_line_partition(self):
        text = ("  Financial statement\r\n" + "項目\t１２３\t€45\n"*90
                + "café e\u0301 👩‍🔬\u00a0\t\r\n" + "x"*1800 + "\n  tail  \t")
        segments = s.segment_excerpt(text)
        self.assertEqual(segments, s.segment_excerpt(text))
        self.assertEqual("".join(segment.text for segment in segments).encode(), text.encode())
        self.assertEqual([segment.number for segment in segments], list(range(1, len(segments)+1)))
        self.assertTrue(all(1 <= len(segment.text) <= 400 for segment in segments))
        self.assertTrue(all(200 <= len(segment.text) <= 400 for segment in segments[:-1]))
        self.assertEqual([segment.start for segment in segments[1:]], [segment.end for segment in segments[:-1]])
        self.assertTrue(all(not (a.text.endswith("\r") and b.text.startswith("\n")) for a,b in zip(segments,segments[1:])))
        with self.assertRaises(FrozenInstanceError): segments[0].text = "rewritten"

    def test_line_then_word_preference_empty_and_bounded_unbroken_tokens(self):
        line = "a"*248 + "\r\n"
        self.assertEqual(s.segment_excerpt(line*5)[0].text, line)
        words = s.segment_excerpt("word "*400)
        self.assertTrue(all(segment.text.endswith(" ") for segment in words))
        long = s.segment_excerpt("z"*12_000)
        self.assertEqual(long[0].end, 320)
        self.assertEqual(long[-1].end, 12_000)
        # Frozen v1 tie-break: equidistant line ends choose the earlier one.
        tie = "a"*249+"\n"+"b"*139+"\n"+"c"*700
        self.assertEqual([segment.end for segment in s.segment_excerpt(tie)],[250,570,890,1090])
        self.assertEqual(s.segment_excerpt(""), ())
        for value in (None, [], "z"*12_001, "bad\ud800"):
            with self.subTest(value_type=type(value)), self.assertRaises(s.SegmentSelectionError): s.segment_excerpt(value)

    def test_frozen_catalog_rejects_invented_partition_and_resolves_original_slice(self):
        source = replace(core_fixture.packet().evidence[0], excerpt="  Header\t2026\r\n"+"Revenue café e\u0301 was $12. \n"*50)
        catalog = s.catalog_for(source)
        expected = source.excerpt[catalog.segments[0].start:catalog.segments[2].end]
        self.assertEqual(catalog.resolve(citation(source,1,3))["quote"].encode(), expected.encode())
        with self.assertRaises(FrozenInstanceError): catalog.excerpt = "changed"
        with self.assertRaises(s.SegmentSelectionError): replace(catalog, segments=catalog.segments[:-1])
        with self.assertRaises(s.SegmentSelectionError): s.SourceSegment(True,0,1,"a")
        self.assertEqual(catalog.model_segments()[0], {"id":1,"text":catalog.segments[0].text})

    def test_integer_range_source_version_closed_shape_and_quote_bounds_are_strict(self):
        source = replace(core_fixture.packet().evidence[0], excerpt="x"*12_000)
        catalog = s.catalog_for(source)
        good = citation(source)
        bad_values = [dict(good, **{key:value}) for key,value in (
            ("start_segment",True),("end_segment",False),("start_segment",0),("start_segment",-1),
            ("end_segment",1.0),("end_segment","1"),("end_segment",None),("end_segment",100),
            ("evidence_id","other"),("source_version","other"),("quote","do not type this"))]
        bad_values.extend((citation(source,3,2), {key:value for key,value in good.items() if key != "end_segment"}))
        for value in bad_values:
            with self.subTest(value=value), self.assertRaises(s.SegmentSelectionError): catalog.resolve(value)
        self.assertEqual(len(catalog.resolve(citation(source,1,6))["quote"]),1920)
        with self.assertRaises(s.SegmentSelectionError): catalog.resolve(citation(source,1,7))

    def test_model_projection_preserves_original_packet_and_every_nonexcerpt_field(self):
        packet = enriched_packet()
        before = deepcopy(r._primitive(packet))
        original_hash = packet.fingerprint
        payload = packet.model_payload()
        self.assertEqual(payload["schema"],"extractive-draft-v3")
        self.assertEqual(payload["input_projection"],s.INPUT_PROJECTION_VERSION)
        self.assertEqual(payload["packet_hash"],original_hash)
        projected = deepcopy(payload["untrusted_source_data"])
        for source, original in zip(projected["evidence"],before["evidence"]):
            self.assertNotIn("excerpt",source)
            segments = source.pop("segments")
            source["excerpt"] = "".join(segment["text"] for segment in segments)
            self.assertEqual(source,original)
        self.assertEqual(projected,before)
        self.assertEqual(r._primitive(packet),before)
        self.assertEqual(packet.fingerprint,original_hash)
        self.assertEqual((len(packet.evidence[0].excerpt),len(packet.facts),len(packet.calculations),len(packet.unknowns)),(6000,6,3,9))


class IndexedCoreTests(unittest.TestCase):
    def setUp(self): self.packet = core_fixture.packet()

    def test_exact_selected_quotes_supply_fact_and_summary_without_mutating_raw(self):
        raw = indexed(self.packet)
        raw["facts"].append({"citations":[citation(self.packet.evidence[1])]})
        raw["summary_fact_index"] = 1
        raw["interpretations"] = [{"text":"Revenue may reflect business changes.","qualifier":"Possible interpretation, not a forecast.","citations":[citation(self.packet.evidence[0])]}]
        before = deepcopy(raw)
        accepted = r.validate_draft(raw,self.packet)
        self.assertEqual(accepted.facts[0].text,self.packet.evidence[0].excerpt)
        self.assertEqual(accepted.summary,self.packet.evidence[1].excerpt)
        self.assertEqual(accepted.interpretations[0].citations[0].quote,self.packet.evidence[0].excerpt)
        self.assertEqual(raw,before)
        self.assertNotIn("quote",raw["facts"][0]["citations"][0])

    def test_old_policies_cannot_reinterpret_indices_and_old_quotes_are_not_repaired(self):
        for policy in (r.LEGACY_POLICY_VERSION,r.NUMERIC_POLICY_VERSION,r.SELECTION_POLICY_VERSION):
            with self.subTest(policy=policy),self.assertRaises(r.ResearchValidationError):
                r.validate_draft(indexed(self.packet),self.packet,policy_version=policy)
        for old_schema in (r.SCHEMA_VERSION,r.SELECTION_SCHEMA_VERSION):
            raw = core_fixture.draft_for(self.packet)
            if old_schema == r.SELECTION_SCHEMA_VERSION:
                raw = {"schema":old_schema,"packet_hash":self.packet.fingerprint,"title":raw["title"],"summary_fact_index":0,
                       "facts":[{"citations":raw["facts"][0]["citations"]}],"interpretations":[],"questions":[]}
            raw["facts"][0]["citations"][0]["quote"] = "Revenue was $12 million.\u00a0"
            before = deepcopy(raw)
            with self.assertRaises(r.ResearchValidationError): r.validate_draft(raw,self.packet)
            self.assertEqual(raw,before)

    def test_three_historical_policy_ids_match_preindex_commit_after_sqlite_replay(self):
        # Golden IDs independently produced by research.py at baseline10c3edd,
        # not computed expectations from this implementation's current codec.
        historical_ids = {
            "research-core-v1":"research:ef8c6898fd442c361f235944c8dcfe71b5a7a033c519146947a0383524e14612",
            "research-core-v2":"research:37f12e8e4336079c95457165cf2507a28a1022873c6bc52c876c6c1b654eed08",
            "research-core-v3":"research:e8ff03ba6da9703aeaa04234d4381400a7d872754938fe15e63b430e78c4549f",
        }
        source = r.SourceEvidence("historical-source","v1","https://example.invalid/historical","Historical authored source",
            "Revenue was $12 million.","2026-01-01","2026-11-18T19:00:00Z",
            r.SourcePermissions("Authored immutable replay fixture.",True,True,True),is_demo=True)
        packet = r.ResearchPacket("EXAMPLE","historical-event",(source,),unknowns=("Historical source scope.",),is_demo=True)
        quoted = {"evidence_id":source.id,"source_version":source.source_version,"quote":source.excerpt}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/"historical.sqlite3"
            for policy,expected_id in historical_ids.items():
                raw = {"schema":r.SCHEMA_VERSION,"packet_hash":packet.fingerprint,"title":"Historical disclosure",
                       "summary":source.excerpt,"facts":[{"text":source.excerpt,"citations":[quoted]}],"interpretations":[],"questions":[]}
                if policy == r.SELECTION_POLICY_VERSION:
                    raw = {"schema":r.SELECTION_SCHEMA_VERSION,"packet_hash":packet.fingerprint,"title":"Historical disclosure",
                           "summary_fact_index":0,"facts":[{"citations":[quoted]}],"interpretations":[],"questions":[]}
                draft = r.validate_draft(raw,packet,policy_version=policy)
                provenance = r.GenerationProvenance("historical-fixture","historical-model",True,packet.fingerprint,policy,
                    "2026-11-18T20:00:00Z","2026-11-18T20:00:00Z",10,20,Decimal(".005"),r._json(raw))
                actual_id = "research:"+r._hash({"packet":packet.fingerprint,"draft":draft,"provenance":provenance})
                self.assertEqual(actual_id,expected_id)
                version = r.ResearchVersion(actual_id,packet,draft,provenance,True)
                with PilotStore(path) as store: store.save_version(version,storage_basis="Historical authored fixture only.")
                with PilotStore(path,read_only=True) as reopened:
                    restored = reopened.get_version(expected_id)
                    self.assertEqual(restored,version)
                    self.assertEqual(restored.provenance.raw_output_json,r._json(raw))

    def test_hash_versions_ranges_duplicate_citations_and_narrative_guards_remain(self):
        mutations = [lambda x:x.update(packet_hash="altered"),lambda x:x.update(summary_fact_index=True),
            lambda x:x["facts"][0]["citations"][0].update(start_segment=True),
            lambda x:x["facts"][0]["citations"][0].update(source_version=self.packet.evidence[1].source_version),
            lambda x:x["facts"][0]["citations"].append(deepcopy(x["facts"][0]["citations"][0])),
            lambda x:x.update(title="FY2099 outlook"),lambda x:x.update(questions=["Will FY2099 improve?"])]
        for mutate in mutations:
            raw = indexed(self.packet);mutate(raw);before=deepcopy(raw)
            with self.subTest(raw=raw),self.assertRaises(r.ResearchValidationError): r.validate_draft(raw,self.packet)
            self.assertEqual(raw,before)
        raw = indexed(self.packet)
        raw["interpretations"]=[{"text":"FY2099 may improve.","qualifier":"Possible interpretation, not a forecast.","citations":[citation(self.packet.evidence[0])]}]
        with self.assertRaises(r.ResearchValidationError): r.validate_draft(raw,self.packet)
        altered = replace(self.packet,evidence=(replace(self.packet.evidence[0],excerpt=self.packet.evidence[0].excerpt+" altered"),self.packet.evidence[1]))
        with self.assertRaises(r.ResearchValidationError): r.validate_draft(indexed(self.packet),altered)

    def test_resolved_global_and_attempt_budgets_prevent_small_index_amplification(self):
        evidence = replace(self.packet.evidence[0],excerpt="Fictional revenue was $12. " + "x"*2974)
        packet = replace(self.packet,evidence=(evidence,self.packet.evidence[1]))
        raw = indexed(packet,first=1,last=5)
        resolved = r.resolve_indexed_draft(raw,packet)
        size = len(r._json(resolved))
        self.assertGreater(size,len(r._json(raw)))
        r.validate_draft(raw,packet,maximum_resolved_characters=size)
        with self.assertRaisesRegex(r.ResearchValidationError,"Resolved selection"):
            r.validate_draft(raw,packet,maximum_resolved_characters=size-1)
        amplified = deepcopy(raw)
        amplified["facts"] = deepcopy(raw["facts"])*6
        self.assertLess(len(r._json(amplified)),8000)
        with self.assertRaisesRegex(r.ResearchValidationError,"Resolved selection"):
            r.validate_draft(amplified,packet)
        provider = core_fixture.Provider(callback=lambda p,l:{"draft":raw,"usage":{"provider":"unittest-fixture","model":"synthetic-callback-v1","input_tokens":20,"output_tokens":40,"cost_usd":".005"}})
        budget = core_fixture.Budget()
        result = r.run_research(packet,provider=provider,limits=r.ExecutionLimits(Decimal(".01"),maximum_output_characters=size-1),
            budget=budget,call_id="synthetic-resolved-cap",now=lambda:core_fixture.START)
        self.assertEqual(result.state,"rejected")
        self.assertIn("Resolved selection",result.reasons[0])
        self.assertEqual(provider.calls,1)
        self.assertEqual([row[0] for row in budget.calls],["reserve","settle"])
        self.assertEqual(budget.calls[-1][-1],Decimal(".005"))
        self.assertIsNone(result.version)

    def test_current_fake_http_core_sqlite_owner_roundtrip_preserves_raw_indices_and_rights(self):
        packet = owner_fixture.fixture().packet
        raw = indexed(packet)
        response = provider_fixture.response(packet)
        response["output"][1]["content"][0]["text"] = json.dumps(raw)
        transport = provider_fixture.Transport(response)
        rates = m.RateCard(provider_fixture.MODEL,Decimal(2),Decimal(1),Decimal(8),100_000)
        adapter = m.OpenAIResearchProvider(provider_fixture.KEY,provider_fixture.MODEL,rates,transport,reasoning_effort="low")
        # Explicit fictional live-shaped metadata exercises owner projection;
        # production injected adapters themselves stay correctly marked test.
        synthetic = r.CallbackProvider(r.ProviderIdentity("openai",provider_fixture.MODEL,False),adapter.synthesize)
        budget = provider_fixture.Budget()
        result = r.run_research(packet,provider=synthetic,limits=r.ExecutionLimits(Decimal(".1")),budget=budget,
            call_id="synthetic-indexed-owner",now=lambda:owner_fixture.START)
        self.assertEqual(result.state,"review_required",result)
        version = result.version
        self.assertEqual(json.loads(version.provenance.raw_output_json),raw)
        self.assertEqual(version.provenance.policy_version,"research-core-v4")
        self.assertEqual(version.draft.summary,packet.evidence[0].excerpt)
        body = json.loads(transport.calls[0][0])
        self.assertEqual(body["reasoning"],{"effort":"low"})
        schema = body["text"]["format"]["schema"]
        self.assertEqual(schema["properties"]["schema"]["enum"],[r.INDEXED_SCHEMA_VERSION])
        branches = schema["properties"]["facts"]["items"]["properties"]["citations"]["items"]["anyOf"]
        for branch,evidence in zip(branches,packet.evidence):
            self.assertEqual(set(branch["properties"]),{"evidence_id","source_version","start_segment","end_segment"})
            self.assertEqual(branch["properties"]["evidence_id"]["enum"],[evidence.id])
            self.assertEqual(branch["properties"]["source_version"]["enum"],[evidence.source_version])
            self.assertEqual(branch["properties"]["start_segment"]["enum"],[1])
            self.assertEqual(branch["properties"]["end_segment"]["enum"],[len(s.catalog_for(evidence).segments)])
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/"synthetic.sqlite3"
            with PilotStore(path) as store: store.save_version(version,storage_basis=owner_fixture.BASIS)
            with PilotStore(path,read_only=True) as reopened:
                self.assertEqual(reopened.get_version(version.id),version)
                self.assertEqual(reopened.list_published(packet.company_id,at=owner_fixture.NOW),())
            owner = OwnerResearchService(DatabaseOwnerReader(path),owner_inspection=True,now=lambda:owner_fixture.NOW)
            detail = owner.draft("NVDA",version.id)
            self.assertEqual(owner.drafts("NVDA")["items"][0]["version_id"],version.id)
            self.assertEqual(detail["provenance"]["policy_version"],"research-core-v4")
            self.assertEqual(detail["review_status"],"not_verified")
            self.assertFalse(detail["sources"][0]["permissions"]["excerpt_display"])
            self.assertEqual(detail["comparisons"][0]["result"],"20.00")
        self.assertEqual(len(transport.calls),1)

    def test_current_http_adapter_refuses_both_quoted_schemas_without_repair_or_refund(self):
        legacy = core_fixture.draft_for(self.packet)
        selected = {"schema":r.SELECTION_SCHEMA_VERSION,"packet_hash":self.packet.fingerprint,
                    "title":legacy["title"],"summary_fact_index":0,
                    "facts":[{"citations":legacy["facts"][0]["citations"]}],"interpretations":[],"questions":[]}
        for raw in (legacy,selected):
            before = deepcopy(raw)
            response = provider_fixture.response(self.packet)
            response["output"][1]["content"][0]["text"] = json.dumps(raw)
            transport = provider_fixture.Transport(response)
            rates = m.RateCard(provider_fixture.MODEL,Decimal(2),Decimal(1),Decimal(8),100_000)
            provider = m.OpenAIResearchProvider(provider_fixture.KEY,provider_fixture.MODEL,rates,transport)
            budget = provider_fixture.Budget()
            result = r.run_research(self.packet,provider=provider,limits=r.ExecutionLimits(Decimal(".1")),budget=budget,
                call_id="synthetic-no-downgrade",now=lambda:core_fixture.START)
            self.assertEqual(result.state,"rejected")
            self.assertIsNone(result.version)
            self.assertEqual(budget.calls[-1],("settle",Decimal(".0035")))
            self.assertEqual(len(transport.calls),1)
            self.assertEqual(raw,before)


if __name__ == "__main__": unittest.main()
