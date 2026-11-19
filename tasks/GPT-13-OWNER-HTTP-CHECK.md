# Actual private owner HTTP acceptance

November 19, 2026. New test-only Swift/Python runners plus bootstrap additions to the existing lifecycle runner. No production/App/root Store/persistence edits.

**14 actual Swift HTTP/Store checks + 9 actual Python HTTP checks passed.** A real temporary `BoundedHTTPServer` bound to OS-selected `127.0.0.1`; the actual shipping `OwnerResearchAPIClient` used URLSession, without URLProtocol or transport injection. Its production `OwnerResearchStore` imported the bootstrap, connected/listed/opened the exact version, saved and disconnected, then reopened the independent snapshot. Exact private/unreviewed/unpublished status, false public grants, calculation 20.00, provenance and anchor survived. No reviewed state/cache or persisted token was created. SQLite bytes stayed unchanged.

Wrong-token client authentication returned 401. Actual missing/query-only authentication returned 401; public v1/generate/publish routes returned 404; POST returned 405. Request audit retained only booleans and verified that the random test token never entered a URL. No raw Authorization or URL strings were logged. The test token arrived in Swift via stdin, never command arguments or a credential file. The script has compile/request/run/cleanup bounds and shuts down the listener before temporary DB/state deletion.

The default sandbox refused loopback binding, reported honestly as BLOCKED. The identical authorized temporary-only test was rerun with local-network escalation and passed; no public listener or external source/provider was used. Supplemental Python calls explicitly bypass proxies. The short test uses a bounded 24-request peer burst; no production admission limits changed.

**52 lifecycle/bootstrap checks passed**, including the original 31 plus exact bootstrap keys/schema/types, malformed/empty/null/array data, valid JSON at 4,097 bytes refused before any factory call, exact padded 4,096 bytes accepted, and invalid token sizes/characters refused by the actual production client constructor before any network. No verified Store/bootstrap bug was found in these tested paths.

Read-only root Store input `ba48858ba1223d5c83552f451df043a5f248571835ccba894805107025604224`; persistence input `5a9d70ab3566d4edbf71137b8ef8b7fc2412cd9fceb8257c89f1261e3118e91c`. Stable copies were compiled from temporary files. Root owns source changes; this lane commits only tests/docs.

Reproduce with `python3 -m tests.native.check_owner_http --native-root /absolute/path/to/integration-checkout`; complete commands and limits are in `docs/PRIVATE-OWNER-NATIVE.md`. The bootstrap/lifecycle runner uses `tests/native/write_owner_fixtures.py` authored fixtures, not an operator database. `git diff --check` passed.

No API key, operator credential directory, real company source/model call, paid use, publication, native UI/simulator or physical device was read/performed. This confirms local HTTP and persistence behavior, not model research quality or final UI integration.
