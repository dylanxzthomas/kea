"""Authored metadata/temporary-cache checks only; no source, model or real key."""
from copy import deepcopy
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from backend import disclosure_check as d
from backend.research_api import SECClient, SubmissionsSnapshot, COMPANY_BY_SYMBOL


RETRIEVED = "2026-11-18T20:00:00Z"
NOW = "2026-11-19T20:00:00Z"
CONTACT = "Offline Disclosure Fixture discovery@unit.invalid"
BASIS = "Authored metadata fixtures; no actual source rights claimed."


def payload(count=2):
    return {"filings": {"recent": {"accessionNumber": [f"0001045810-26-{900000+i:06d}" for i in range(count)],
        "form": ["10-Q"]*count, "filingDate": ["2026-11-17"]*count,
        "primaryDocument": [f"fictional-{i}.htm" for i in range(count)], "acceptanceDateTime": ["2026-11-17T18:00:00Z"]*count}}}


def baseline(issuers): return {"schema": d.BASELINE_SCHEMA, "issuers": issuers}


def config(symbols=("NVDA",), prior=None): return d.DisclosureCheckConfig(symbols, BASIS, prior)


class SEC:
    def __init__(self, snapshots=None): self.snapshots, self.calls = snapshots or {}, []
    def submissions_snapshot(self, company, *, deadline=None):
        self.calls.append(company["cik"])
        result = self.snapshots.get(company["cik"], SubmissionsSnapshot(payload(), RETRIEVED, "network"))
        if isinstance(result, Exception): raise result
        return result


def check(plan=None, sec=None): return d.check_disclosures(plan or config(), sec_client=sec or SEC(), now=lambda: NOW)


class DisclosureTests(unittest.TestCase):
    def test_first_snapshot_is_unseen_not_today_then_quiet_then_new_to_baseline(self):
        first = check()
        one = first["results"][0]
        self.assertEqual(one["status"], "unseen"); self.assertEqual(len(one["items"]), 2)
        self.assertTrue(all(item["published_at"] == "2026-11-17T18:00:00Z" for item in one["items"]))
        quiet = check(config(prior=first["next_baseline"]))
        self.assertEqual(quiet["results"][0]["status"], "no_new_within_window")
        self.assertEqual(quiet["results"][0]["items"], [])
        sec = SEC({"0001045810": SubmissionsSnapshot(payload(3), RETRIEVED, "network")})
        new = check(config(prior=first["next_baseline"]), sec)
        self.assertEqual(new["results"][0]["status"], "new_to_baseline")
        self.assertEqual(len(new["results"][0]["items"]), 1)
        self.assertEqual(new["results"][0]["items"][0]["published_at"], "2026-11-17T18:00:00Z")
        self.assertEqual(first["next_baseline"]["issuers"]["0001045810"], one["current_filing_ids"])
        self.assertFalse(any(first["permissions"][flag] for flag in ("model_use", "excerpt_display", "derivative_display")))

    def test_network_cache_unknown_and_attempt_clocks_distinct(self):
        for acquisition in ("network", "cached_snapshot", "unknown"):
            result = check(sec=SEC({"0001045810": SubmissionsSnapshot(payload(), RETRIEVED, acquisition)}))["results"][0]
            self.assertEqual(result["attempt_started_at"], NOW); self.assertEqual(result["attempt_completed_at"], NOW)
            self.assertEqual(result["metadata_retrieved_at"], RETRIEVED)
            self.assertEqual(result["source_checked_at"], RETRIEVED if acquisition == "network" else None)
            self.assertEqual(result["cached_retrieved_at"], RETRIEVED if acquisition == "cached_snapshot" else None)

    def test_five_symbol_cap_and_shared_issuer_one_acquisition(self):
        sec = SEC()
        result = check(config(("NVDA", "AAPL", "TSM", "GOOG", "GOOGL")), sec)
        self.assertEqual(len(sec.calls), 4); self.assertEqual(len(set(sec.calls)), 4)
        alphabet = result["results"][-1]
        self.assertEqual(alphabet["symbols"], ["GOOG", "GOOGL"])
        self.assertEqual(alphabet["company_cik"], "0001652044")
        self.assertTrue(all(id.startswith("sec:0001652044:") for id in alphabet["current_filing_ids"]))
        self.assertIn("0001652044", result["next_baseline"]["issuers"])

    def test_partial_failure_retains_failed_exact_previous_baseline(self):
        prior = baseline({"0001045810": ["sec:0001045810:0001045810-25-000001"]})
        sec = SEC({"0001045810": RuntimeError("RAW_CONTACT_BODY_SECRET")})
        result = check(config(("NVDA", "AAPL"), prior), sec)
        failed, good = result["results"]
        self.assertEqual(failed["status"], "failed"); self.assertEqual(good["status"], "unseen")
        self.assertEqual(result["next_baseline"]["issuers"]["0001045810"], prior["issuers"]["0001045810"])
        self.assertIn("0000320193", result["next_baseline"]["issuers"])
        self.assertIsNone(failed["metadata_retrieved_at"]); self.assertIsNone(failed["source_checked_at"])
        self.assertNotIn("SECRET", json.dumps(result)); self.assertNotIn("RAW_CONTACT", json.dumps(result))
        first_failure = check(sec=sec)
        self.assertEqual(first_failure["next_baseline"]["issuers"], {})

    def test_reorder_does_not_invent_new_and_same_id_metadata_change_not_claimed(self):
        first = check()
        data = payload()
        for values in data["filings"]["recent"].values(): values.reverse()
        data["filings"]["recent"]["primaryDocument"][0] = "corrected-name.htm"
        second = check(config(prior=first["next_baseline"]), SEC({"0001045810": SubmissionsSnapshot(data, RETRIEVED, "network")}))
        self.assertEqual(second["results"][0]["status"], "no_new_within_window")
        self.assertTrue(any("metadata revisions" in text for text in second["warnings"]))

    def test_100_result_bound_has_more_recent_scope_not_market_silence(self):
        result = check(sec=SEC({"0001045810": SubmissionsSnapshot(payload(101), RETRIEVED, "network")}))
        self.assertEqual(len(result["results"][0]["items"]), 100)
        self.assertEqual(len(result["next_baseline"]["issuers"]["0001045810"]), 100)
        self.assertTrue(result["results"][0]["has_more"])
        self.assertIn("100_supported_recent", result["scope"])
        self.assertNotIn("raw_sha256", json.dumps(result))

    def test_internal_overflow_observer_keeps_manual_receipt_exact_and_requires_verified_rows(self):
        data = payload(103)
        recent = data["filings"]["recent"]
        recent["form"][100] = "OTHER"
        snapshot = SubmissionsSnapshot(data, RETRIEVED, "network")
        observer = Mock()
        sec = SEC({"0001045810": snapshot})
        manual = check(sec=sec)
        watched = d.check_disclosures(config(), sec_client=sec, now=lambda: NOW, observe_network_overflow=observer)
        self.assertEqual(watched, manual)
        self.assertEqual(sec.calls, ["0001045810"] * 2)
        overflow = observer.call_args.args[1]
        self.assertEqual([item["filing_id"] for item in overflow], [f"sec:0001045810:{accession}" for accession in recent["accessionNumber"][101:]])
        self.assertNotIn(overflow[0]["filing_id"], manual["results"][0]["current_filing_ids"])
        for acquisition, body in (("cached_snapshot", data), ("network", deepcopy(data))):
            if acquisition == "network":
                body["filings"]["recent"]["primaryDocument"][-1] = "../unverified.htm"
            observer.reset_mock()
            source = SEC({"0001045810": SubmissionsSnapshot(body, RETRIEVED, acquisition)})
            result = d.check_disclosures(config(), sec_client=source, now=lambda: NOW, observe_network_overflow=observer)
            observer.assert_not_called()
            if acquisition == "network":
                self.assertEqual(result["results"][0]["status"], "failed")

    def test_empty_supported_window_and_amendment_identity(self):
        empty = check(sec=SEC({"0001045810": SubmissionsSnapshot(payload(0), RETRIEVED, "network")}))
        self.assertEqual(empty["results"][0]["status"], "unseen")
        quiet = check(config(prior=empty["next_baseline"]), SEC({"0001045810": SubmissionsSnapshot(payload(0), RETRIEVED, "network")}))
        self.assertEqual(quiet["results"][0]["status"], "no_new_within_window")
        data = payload(1); data["filings"]["recent"]["form"][0] = "10-Q/A"
        amended = check(config(prior=empty["next_baseline"]), SEC({"0001045810": SubmissionsSnapshot(data, RETRIEVED, "network")}))
        self.assertEqual(amended["results"][0]["items"][0]["form"], "10-Q/A")

    def test_malformed_duplicate_oversized_rows_or_future_clocks_fail_without_baseline_advance(self):
        cases = [{}, payload(5001)]
        duplicate = payload(); duplicate["filings"]["recent"]["accessionNumber"][1] = duplicate["filings"]["recent"]["accessionNumber"][0]; cases.append(duplicate)
        for field, bad in (("primaryDocument", "../evil.htm"), ("form", []), ("filingDate", "2026-02-30"), ("accessionNumber", True), ("acceptanceDateTime", "2027-01-01T00:00:00Z")):
            data = payload(); data["filings"]["recent"][field][0] = bad; cases.append(data)
        prior = baseline({"0001045810": ["sec:0001045810:0001045810-25-000001"]})
        for data in cases:
            result = check(config(prior=prior), SEC({"0001045810": SubmissionsSnapshot(data, RETRIEVED, "network")}))
            self.assertEqual(result["results"][0]["status"], "failed")
            self.assertEqual(result["next_baseline"], prior)
        for snapshot in (SubmissionsSnapshot(payload(), "bad", "network"), SubmissionsSnapshot(payload(), "2027-01-01T00:00:00Z", "network"), SubmissionsSnapshot(payload(), RETRIEVED, "made-up")):
            self.assertEqual(check(sec=SEC({"0001045810": snapshot}))["results"][0]["status"], "failed")

    def test_closed_immutable_config_baseline_rejects_wrongissuer_duplicates_booleans(self):
        for symbols in [(), ("NVDA",)*2, ("UNKNOWN",), ("NVDA","ANT","AAPL","TSM","GOOG","MSFT"), ["NVDA"], (True,)]:
            with self.subTest(symbols=symbols), self.assertRaises(d.DisclosureCheckError): config(symbols)
        id = "sec:0001045810:0001045810-26-000001"
        for prior in [{}, {"schema": d.BASELINE_SCHEMA,"issuers":{},"extra":False}, baseline({"0000320193":[]}), baseline({"0001045810":[id,id]}),
                      baseline({"0001045810":["sec:0000320193:0000320193-26-000001"]}), baseline({"0001045810":True}), baseline({"0001045810":[id]*101})]:
            with self.subTest(prior=prior), self.assertRaises(d.DisclosureCheckError): config(prior=prior)
        original = baseline({"0001045810":[id]}); plan = config(prior=original)
        original["issuers"]["0001045810"].clear()
        self.assertEqual(dict(plan.baseline)["0001045810"], (id,))

    def test_present_wrong_or_malformed_payload_cik_refused_before_normalization(self):
        prior=baseline({"0001045810":["sec:0001045810:0001045810-25-000001"]})
        for claimed in [320193,"0000320193",True,False,None,1045810.0,0,-1,10_000_000_000,"00010458100"," 1045810","+1045810","1e6","１０４５８１０",[],{}]:
            data=payload();data["cik"]=claimed
            with self.subTest(claimed=claimed),patch.object(d,"select_recent",wraps=d.select_recent) as parser:
                result=check(config(prior=prior),SEC({"0001045810":SubmissionsSnapshot(data,RETRIEVED,"cached_snapshot")}))
            parser.assert_not_called()
            self.assertEqual(result["results"][0]["status"],"failed")
            self.assertEqual(result["next_baseline"],prior)

    def test_present_matching_cik_numeric_formats_and_absent_legacy_payload(self):
        for claimed in [1045810,"1045810","0001045810"]:
            data=payload();data["cik"]=claimed
            result=check(sec=SEC({"0001045810":SubmissionsSnapshot(data,RETRIEVED,"cached_snapshot")}))
            self.assertEqual(result["results"][0]["status"],"unseen")
        self.assertEqual(check()["results"][0]["status"],"unseen")

    def test_filing_agent_accession_and_alphabet_alias_names_not_mistaken_for_issuer(self):
        data=payload(1);data["cik"]=2130357
        data["filings"]["recent"]["accessionNumber"][0]="0001628280-26-074944"
        result=check(config(("ANT",)),SEC({"0002130357":SubmissionsSnapshot(data,RETRIEVED,"cached_snapshot")}))
        item=result["results"][0]["items"][0]
        self.assertEqual(item["filing_id"],"sec:0002130357:0001628280-26-074944")
        self.assertIn("/2130357/000162828026074944/",item["primary_url"])
        data=payload(1);data.update(cik="0001652044",name="Alphabet Inc.",tickers=["GOOGL","GOOG"])
        sec=SEC({"0001652044":SubmissionsSnapshot(data,RETRIEVED,"cached_snapshot")})
        result=check(config(("GOOG","GOOGL")),sec)
        self.assertEqual(result["results"][0]["status"],"unseen")
        self.assertEqual(len(sec.calls),1)

    def test_existing_sec_transport_cache_receipt_and_tuple_compatibility(self):
        with tempfile.TemporaryDirectory() as directory:
            fetch = Mock(return_value=json.dumps(payload()).encode())
            sec = SECClient(CONTACT, cache_dir=Path(directory), fetcher=fetch)
            with patch("backend.research_api.utc_now", return_value=RETRIEVED):
                first = sec.submissions_snapshot(COMPANY_BY_SYMBOL["NVDA"])
            cached = sec.submissions_snapshot(COMPANY_BY_SYMBOL["NVDA"])
            self.assertEqual((first.acquisition, cached.acquisition), ("network", "cached_snapshot"))
            self.assertEqual(first.retrieved_at, cached.retrieved_at)
            self.assertEqual(sec.submissions(COMPANY_BY_SYMBOL["NVDA"]), (payload(), RETRIEVED))
            fetch.assert_called_once()
            file = Path(directory)/"0001045810.json"
            old = json.loads(file.read_text()); old["cached_at_epoch"] -= 301; file.write_text(json.dumps(old))
            self.assertEqual(sec.submissions_snapshot(COMPANY_BY_SYMBOL["NVDA"]).acquisition, "network")
            self.assertEqual(fetch.call_count, 2)


    def test_actual_client_check_then_cached_baseline_roundtrip(self):
        with tempfile.TemporaryDirectory() as directory:
            fetch = Mock(return_value=json.dumps(payload()).encode())
            sec = SECClient(CONTACT, cache_dir=Path(directory), fetcher=fetch)
            with patch("backend.research_api.utc_now", return_value=RETRIEVED):
                first = check(sec=sec)
            second = check(config(prior=first["next_baseline"]), sec)
            self.assertEqual(first["results"][0]["source_checked_at"], RETRIEVED)
            self.assertEqual(second["results"][0]["status"], "no_new_within_window")
            self.assertEqual(second["results"][0]["cached_retrieved_at"], RETRIEVED)
            self.assertIsNone(second["results"][0]["source_checked_at"])
            self.assertEqual(first["next_baseline"], second["next_baseline"])
            fetch.assert_called_once()


class CLITests(unittest.TestCase):
    def args(self): return ["--symbols","NVDA,ANT,AAPL,TSM,GOOG","--source-basis",BASIS]
    def test_dryrun_no_environment_clients_writes_or_claimed_receipt(self):
        env = Mock(); env.get.side_effect = AssertionError("Read environment")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "SECClient", side_effect=AssertionError("Constructed client")):
            self.assertEqual(d.main(self.args(), out=out, err=err, environment=env), 0)
        env.get.assert_not_called(); self.assertIn("Dry-run", out.getvalue()); self.assertEqual(err.getvalue(), "")
        self.assertNotIn("results", out.getvalue())
    def test_fetch_only_sec_identity_sanitized_json_and_failure_exit(self):
        env = Mock(); env.get.side_effect = lambda name, default: CONTACT if name == "SEC_USER_AGENT" else self.fail("Read provider credential")
        sec = SEC({"0001045810": RuntimeError("SECRET")})
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "SECClient", return_value=sec):
            self.assertEqual(d.main(self.args()+["--fetch"], out=out, err=err, environment=env), 0)
        value = json.loads(out.getvalue()); self.assertEqual(value["results"][0]["status"], "failed")
        self.assertNotIn("SECRET", out.getvalue()+err.getvalue()); self.assertNotIn(CONTACT, out.getvalue())
        env.get.assert_called_once_with("SEC_USER_AGENT", "")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(d, "SECClient", return_value=sec):
            self.assertEqual(d.main(["--symbols","NVDA","--source-basis",BASIS,"--fetch"],out=out,err=err,environment=env),1)
        self.assertEqual(json.loads(out.getvalue())["results"][0]["status"], "failed")
    def test_bad_duplicate_and_oversized_baseline_before_environment(self):
        for raw in ['{"schema":"sec-disclosure-baseline-v1","issuers":{},"issuers":{}}', 'null', 'x'*65537]:
            env = Mock(); env.get.side_effect = AssertionError("Read environment")
            out, err = io.StringIO(), io.StringIO()
            # Explicit JSON null is refused rather than silently becoming no baseline.
            expected = 1
            self.assertEqual(d.main(self.args()+["--baseline-json",raw],out=out,err=err,environment=env),expected)
            env.get.assert_not_called()
    def test_fresh_module_fetch_entry_and_no_model_imports(self):
        code = '''import io,os,runpy,sys,contextlib
from unittest.mock import patch
from backend.research_api import SECClient,SubmissionsSnapshot
payload={"filings":{"recent":{"accessionNumber":[],"form":[],"filingDate":[],"primaryDocument":[]}}}
out,err=io.StringIO(),io.StringIO()
with patch.object(SECClient,"submissions_snapshot",return_value=SubmissionsSnapshot(payload,"2026-11-18T20:00:00Z","cached_snapshot")),patch.dict(os.environ,{"SEC_USER_AGENT":"Offline Fixture fixture@unit.invalid"},clear=True),patch.object(sys,"argv",["backend.disclosure_check","--symbols","NVDA","--source-basis","Fictional test only","--fetch"]),contextlib.redirect_stdout(out),contextlib.redirect_stderr(err):
 try: runpy.run_module("backend.disclosure_check",run_name="__main__")
 except SystemExit as result: assert result.code==0,(result.code,err.getvalue())
assert '"source_checked_at": null' in out.getvalue()
assert not any(name in sys.modules for name in ("backend.research","backend.model_provider","backend.budget","backend.storage","backend.generate_research"))
print("PASS module check")'''
        result = subprocess.run([sys.executable,"-c",code],cwd=Path(__file__).resolve().parents[1],capture_output=True,text=True,timeout=10)
        self.assertEqual(result.returncode,0,result.stderr); self.assertIn("PASS module check",result.stdout)


if __name__ == "__main__": unittest.main()
