"""Actual bounded loopback owner-request acceptance with authored temporary data.

No external/source/model requests or operator/API credential files. Both servers
exist only for this test, with frozen limiter clocks for reproducible admission.
"""
from hashlib import sha256
import json
from pathlib import Path
import secrets
import tempfile
import threading
from urllib import error, request
from urllib.parse import urlencode

from backend import owner_api as api
from backend.http_limits import RateLimits, RequestLimiter
from backend.storage import PilotStore
from tests.test_owner_api import BASIS, fixture
from tests.test_owner_request_budget import PRIORITY


def main():
    with tempfile.TemporaryDirectory(prefix="owner-request-budget-") as directory:
        database = Path(directory) / "fictional.sqlite3"
        with PilotStore(database) as store:
            versions = {symbol: fixture(symbol=symbol, event="capacity-"+symbol) for symbol in PRIORITY}
            for version in versions.values(): store.save_version(version, storage_basis=BASIS)
        before = sha256(database.read_bytes()).hexdigest()
        token = secrets.token_hex(32)  # Dedicated fictional-test session only.
        service = api.OwnerResearchService(api.DatabaseOwnerReader(database), owner_inspection=True)
        lists = ["/owner/v1/drafts?"+urlencode({"symbol": symbol}) for symbol in PRIORITY]
        details = ["/owner/v1/draft?"+urlencode({"symbol": symbol, "version_id": versions[symbol].id}) for symbol in PRIORITY]
        # Four already-admitted canceled figure reads are deliberately counted
        # in each phase; this is a traffic envelope, not a real UI trace.
        sequence = ["/owner/v1/companies"] + lists + details[:4] + details + lists + details[:4] + details + details[:2]
        assert len(sequence) == 31
        opener = request.build_opener(request.ProxyHandler({}))
        checks = 0
        for limits, legacy in ((RateLimits(), True), (api.OWNER_RATE_LIMITS, False)):
            limiter = RequestLimiter(limits, clock=lambda: 0.0)
            try:
                server = api.make_server(("127.0.0.1", 0), service, token=token, limiter=limiter)
            except OSError as exc:
                raise SystemExit("BLOCKED: actual temporary loopback bind is unavailable; no simulated success claimed.") from exc
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            address = "http://127.0.0.1:"+str(server.server_port)
            def get(path):
                pending = request.Request(address+path, headers={"Authorization": "Bearer "+token})
                try:
                    with opener.open(pending, timeout=5) as response:
                        status, headers, data = response.status, response.headers, response.read(2_000_001)
                except error.HTTPError as exc:
                    with exc: status, headers, data = exc.code, exc.headers, exc.read(2_000_001)
                assert token.encode() not in data
                assert headers.get("Cache-Control") == "no-store" and len(data) <= 2_000_000
                return status, headers, json.loads(data)
            try:
                if legacy:
                    statuses = [get(path)[0] for path in sequence[:13]]
                    assert statuses == [200]*12+[429], statuses
                    checks += 1
                    print("PASS actual HTTP: legacy12 accepts first12 valid reads then rejects13th.")
                else:
                    for path in sequence:
                        status, _, value = get(path)
                        assert status == 200, status
                        if value["schema_version"] == "owner-draft-v1":
                            assert value["review_status"] == "not_verified" and value["publication_status"] == "unpublished"
                            assert value["company"]["symbol"] in PRIORITY
                            assert all(not s["permissions"]["excerpt_display"] and not s["permissions"]["derivative_display"] for s in value["sources"])
                        checks += 1
                    assert get(details[0])[0] == 200  # exact32 boundary
                    status, headers, value = get(details[0])
                    assert status == 429 and headers.get("Retry-After") == "1" and set(value) == {"error"}
                    checks += 2
                    print("PASS actual HTTP: owner32 accepts31-request startup/open/refresh envelope and32nd;33rd gets429+Retry-After.")
            finally:
                server.shutdown(); server.server_close(); thread.join(timeout=2)
                if thread.is_alive(): raise RuntimeError("Temporary listener failed bounded cleanup")
        assert sha256(database.read_bytes()).hexdigest() == before
        assert sorted(path.name for path in Path(directory).iterdir()) == [database.name]
        checks += 2
        print(f"PASS: {checks} actual HTTP capacity/private-status/no-store/read-only checks; temporary listeners cleaned up.")


if __name__ == "__main__": main()
