"""Deterministic in-memory real-handler proof; no sockets, keys, DB or providers."""
import io,json
from types import SimpleNamespace
from pathlib import Path
from backend.owner_api import make_handler as owner_handler
from backend.research_api import make_handler as public_handler
from backend.http_limits import RequestLimiter,RateLimits

class Clock:
 def __init__(self):self.now=0.0
 def __call__(self):return self.now
class MemorySocket:
 def __init__(self,data):self.input=io.BytesIO(data);self.output=bytearray()
 def makefile(self,*args,**kwargs):return self.input
 def settimeout(self,timeout):pass
 def sendall(self,data):self.output.extend(data)
class FixtureReadOnlyService:
 def __init__(self):self.calls=0
 def companies(self):self.calls+=1;return {'schema_version':'owner-companies-v1','companies':[]}
 def drafts(self,symbol):self.calls+=1;return {'schema_version':'owner-drafts-v1','symbol':symbol,'items':[]}
 def draft(self,symbol,version_id):self.calls+=1;return {'schema_version':'fixture-detail','symbol':symbol,'version_id':version_id}

def send(handler,path,*,auth=True,peer='127.0.0.1',method='GET',extra=''):
 # Deliberately fictional local test token, never read from environment/files.
 token='f'*64 if auth else 'e'*64
 headers=f'Host: 127.0.0.1:8788\r\nAuthorization: Bearer {token}\r\nConnection: close\r\n'+extra
 conn=MemorySocket((f'{method} {path} HTTP/1.1\r\n'+headers+'\r\n').encode())
 handler(conn,(peer,123),SimpleNamespace(server_port=8788))
 head,body=bytes(conn.output).split(b'\r\n\r\n',1);status=int(head.split()[1]);fields=dict(x.decode().split(': ',1) for x in head.split(b'\r\n')[1:])
 return {'status':status,'retry_after':fields.get('Retry-After'),'cache_control':fields.get('Cache-Control')}

symbols=['NVDA','ANT','AAPL','TSM','GOOG'];version='research:'+'a'*64
catalog='/owner/v1/companies';lists=['/owner/v1/drafts?symbol='+s for s in symbols];details=['/owner/v1/draft?symbol='+s+'&version_id='+version for s in symbols]
scenarios={'nominal_desk_then_company_hero_and_reader':[catalog]+lists+details+[details[0],details[0]],'nominal_desk_then_five_list_refresh':[catalog]+lists+details+lists,'pessimistic_figure_restart_then_refresh_hero_reader':[catalog]+lists+[details[0]]*4+details+lists+[details[0],details[0]]}
new_details=[x.replace(version,'research:'+'b'*64) for x in details]
scenarios['pessimistic_cold_new_versions_refresh_hero_reader']=[catalog]+lists+[details[0]]*4+details+lists+[new_details[0]]*4+new_details+[new_details[0],new_details[0]]
results=[]
for burst in [12,32]:
 for name,requests in scenarios.items():
  clock=Clock();service=FixtureReadOnlyService();limiter=RequestLimiter(RateLimits(peer_burst=burst),clock=clock);handler=owner_handler(service,token='f'*64,limiter=limiter)
  responses=[send(handler,path) for path in requests]
  results.append({'peer_burst':burst,'scenario':name,'attempted_requests':len(requests),'accepted':sum(r['status']==200 for r in responses),'rate_limited':sum(r['status']==429 for r in responses),'first_429_request_number':next((i+1 for i,r in enumerate(responses) if r['status']==429),None),'service_reads':service.calls,'all_responses_no_store':all(r['cache_control']=='no-store' for r in responses)})
clock=Clock();service=FixtureReadOnlyService();handler=owner_handler(service,token='f'*64,limiter=RequestLimiter(RateLimits(peer_burst=32),clock=clock))
r=[send(handler,catalog) for _ in range(33)];assert [x['status'] for x in r]==[200]*32+[429]
clock.now=.5;half=send(handler,catalog);clock.now=1.0;one=send(handler,catalog);repeat=send(handler,catalog)
assert half['status']==429 and one['status']==200 and repeat['status']==429
clock=Clock();limiter=RequestLimiter(RateLimits(peer_burst=32),clock=clock);global_r=[limiter.check('127.0.0.'+str(1+i%2)).allowed for i in range(49)]
assert global_r==[True]*48+[False]
# Authenticate/body/origin/read-only checks use fresh isolated fixture handlers.
checks={}
for label,kwargs,expected in [('bad_auth',{'auth':False},401),('nonzero_body',{'extra':'Content-Length: 1\r\n'},400),('foreign_origin',{'extra':'Origin: https://outside.invalid\r\n'},403),('read_only_post',{'method':'POST'},405)]:
 h=owner_handler(FixtureReadOnlyService(),token='f'*64,limiter=RequestLimiter(RateLimits(peer_burst=32),clock=Clock()))
 checks[label]=send(h,catalog,**kwargs)['status'];assert checks[label]==expected
public=public_handler(FixtureReadOnlyService(),limiter=RequestLimiter(clock=Clock()));public_r=[send(public,'/v1/companies')['status'] for _ in range(13)]
assert public_r==[200]*12+[429]
assert all(r['accepted']==min(r['attempted_requests'],r['peer_burst']) for r in results)
out={'status':'offline_in_memory_actual_handler_proof_no_network_db_or_real_credentials','clock_for_burst_scenarios_seconds':0,'scenarios':results,'candidate_32_boundary':{'first_32_allowed':True,'request_33_status':429,'retry_after':r[-1]['retry_after'],'at_half_second_status':half['status'],'at_one_second_status':one['status'],'immediate_repeat_status':repeat['status']},'global_48_boundary_two_peers_preserved':True,'public_default_12_boundary_preserved':True,'candidate_auth_origin_body_and_read_only':checks,'unchanged_controls':{'owner_peer_refill_per_second':1,'global_burst':48,'global_refill_per_second':8,'default_workers':8,'maximum_tracked_peers':256,'idle_expiry_seconds':300},'limits':['Candidate32 is explicitly injected into existing real owner handler in this proof; not a production edit or claim about unmerged core code.','Same-time frozen-clock burst is deterministic capacity proof, not runtime timing or reproduction of SwiftUI cancellation interleavings.','Static UI15-request pessimistic case assumes up to4 already-admitted canceled figure reads; actual count depends on scheduling and network timings.']}
Path('/tmp/owner-request-budget25-proof.json').write_text(json.dumps(out,indent=2));print(json.dumps(out,indent=2))
