"""Bounded actual-loopback acceptance, never a source/provider/API-key request.

Compile the actual Swift client/Store, start one authenticated temporary owner
server with authored fictional SQLite data, run HTTP/save/restart, then clean up.
No credential file, operator directory or persistent listener is used.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import secrets
import subprocess
import tempfile
import threading
from urllib import error, request

from backend.http_limits import BoundedHTTPServer, RateLimits, RequestLimiter
from backend.owner_api import DatabaseOwnerReader, OwnerResearchService, make_handler
from backend.storage import PilotStore
from tests.test_owner_api import BASIS, fixture


ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-root", type=Path, default=ROOT,
                        help="Read-only checkout containing root-owned OwnerResearchStore/Persistence.swift")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="owner-http-acceptance-") as directory:
        temporary = Path(directory)
        source_paths = [ROOT / "App" / name for name in (
            "ResearchModels.swift", "ResearchAPI.swift", "ResearchPersistence.swift",
            "OwnerResearchModels.swift", "OwnerResearchAPIClient.swift",
        )]
        # Copy the two external review inputs so one compilation uses a stable
        # snapshot even if root is editing its separate integration worktree.
        input_hashes = {}
        for name in ("OwnerResearchPersistence.swift", "OwnerResearchStore.swift"):
            source = (args.native_root / "App" / name).read_bytes()
            target = temporary / name
            target.write_bytes(source)
            source_paths.append(target)
            input_hashes[name] = sha256(source).hexdigest()
        executable = temporary / "owner-http-check"
        compilation = subprocess.run(
            ["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
             *map(str, source_paths), str(ROOT / "tests/native/owner_http_check.swift"), "-o", str(executable)],
            capture_output=True, text=True, timeout=240,
        )
        if compilation.returncode:
            raise SystemExit("Swift acceptance compilation failed:\n" + compilation.stderr[:4000])

        database = temporary / "fictional.sqlite3"
        with PilotStore(database) as store:
            version = fixture()
            store.save_version(version, storage_basis=BASIS)
        database_before = sha256(database.read_bytes()).hexdigest()
        token = secrets.token_hex(32)  # Test-only capability, not an API credential.
        audited = []
        limiter = RequestLimiter(RateLimits(peer_burst=24))
        base = make_handler(OwnerResearchService(DatabaseOwnerReader(database), owner_inspection=True),
                            token=token, limiter=limiter)
        class Handler(base):
            def parse_request(self):
                allowed = super().parse_request()
                # Keep booleans only; never record raw Authorization/targets.
                audited.append({"accepted": allowed, "token_in_url": token in getattr(self, "path", ""),
                                "authorization_present": bool(getattr(self, "headers", {}).get("Authorization"))})
                return allowed
        try:
            server = BoundedHTTPServer(("127.0.0.1", 0), Handler)
        except OSError as exc:
            raise SystemExit("BLOCKED: actual loopback listener is unavailable in this environment; no stub success claimed.") from exc
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        address = "http://127.0.0.1:" + str(server.server_port)
        bootstrap = json.dumps({"schema": "private-owner-session-v1", "address": address, "session_token": token})
        try:
            result = subprocess.run([str(executable), str(temporary / "native-owner-state")],
                                    input=bootstrap, capture_output=True, text=True, timeout=60)
            if token in result.stdout or token in result.stderr:
                raise SystemExit("FAIL: actual Swift acceptance output exposed the temporary session token; output withheld.")
            if result.returncode:
                raise SystemExit("Actual HTTP acceptance failed (no stub substitute):\n" + result.stdout[:1000] + result.stderr[:2500])
            print(result.stdout.strip())

            def status(path, *, authenticated=True, method="GET"):
                headers = {"Authorization": "Bearer " + token} if authenticated else {}
                pending = request.Request(address + path, headers=headers, method=method)
                try:
                    with request.build_opener(request.ProxyHandler({})).open(pending, timeout=5) as response:
                        return response.status
                except error.HTTPError as exc:
                    exc.close()
                    return exc.code
            checks = 0
            for path, auth, method, expected in (
                ("/owner/v1/companies", False, "GET", 401),
                ("/owner/v1/companies?session_token=not-a-credential", False, "GET", 401),
                ("/v1/feed?symbols=NVDA&mode=live", True, "GET", 404),
                ("/generate", True, "GET", 404),
                ("/publish", True, "GET", 404),
                ("/owner/v1/drafts?symbol=NVDA", True, "POST", 405),
            ):
                assert status(path, authenticated=auth, method=method) == expected
                checks += 1
            assert not any(record["token_in_url"] for record in audited)
            assert any(not record["accepted"] for record in audited)
            assert sha256(database.read_bytes()).hexdigest() == database_before
            checks += 3
            print(f"PASS: {checks} actual Python HTTP auth/route/no-URL-token/read-only checks; temporary listener only.")
            for name, digest in input_hashes.items():
                print(f"INPUT {name} sha256={digest}")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)
            if thread.is_alive():
                raise RuntimeError("Temporary owner server did not stop within its cleanup bound.")


if __name__ == "__main__":
    main()
