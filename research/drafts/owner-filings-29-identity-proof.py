import json
from pathlib import Path
from backend.disclosure_check import DisclosureCheckConfig,check_disclosures
from backend.research_api import SubmissionsSnapshot
from backend.owner_filings import OwnerFilingChecker
from tests.test_owner_api import request
from backend.owner_api import OwnerResearchService
class WrongIssuerFixture:
 def submissions_snapshot(self,company):
  return SubmissionsSnapshot({'cik':'0000320193','name':'Fictional wrong-issuer fixture','tickers':['AAPL'],'filings':{'recent':{'accessionNumber':['0000320193-26-999991'],'form':['10-Q'],'filingDate':['2026-11-18'],'primaryDocument':['fictional-wrong-issuer.htm'],'acceptanceDateTime':['2026-11-18T20:00:00Z']}}},'2026-11-19T22:00:00Z','cached_snapshot')
class NoResearchReader:
 def __getattr__(self,key):raise AssertionError('No research access permitted')
checker=OwnerFilingChecker(WrongIssuerFixture(),source_basis='Authored wrong-issuer fixture only; no source acquisition or rights.')
service=OwnerResearchService(NoResearchReader(),owner_inspection=True,filing_checker=checker)
status,body,_=request(service,'/owner/v1/filings?symbols=NVDA')
assert status==200 and body['results'][0]['status']=='unseen'
r=body['results'][0];assert r['company_cik']=='0001045810'
assert r['items'][0]['filing_id']=='sec:0001045810:0000320193-26-999991'
out={'status':'reproduced_wrong_present_cik_mislabeled_success_from_authored_memory_fixture','http_status':status,'supplied_payload_cik':'0000320193','requested_symbol':'NVDA','returned_company_cik':r['company_cik'],'returned_status':r['status'],'returned_filing':r['items'][0],'source_origin':r['acquisition'],'research_reader_accessed':False,'real_network_db_credentials_used':False}
Path('/tmp/owner-filings29-identity-proof.json').write_text(json.dumps(out,indent=2));print(json.dumps(out,indent=2))
