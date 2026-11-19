# Source-discovery module entry fix

The original c61d5ad implementation's imported `main()` and `-m` dry-run tests missed a real executable-entry failure. Running the advertised module as `__main__` created its own DiscoveredDocument/LiteralMatch classes; DocumentClient's lazy import created distinct canonical CLI-module classes. The wrapper's isinstance checks then rejected an otherwise valid acquired result. No valid source-only output was produced by that path.

Reproduced before the fix using a fresh interpreter, `runpy.run_module('backend.source_discovery', run_name='__main__')`, actual fetch arguments/sys.argv, the real metadata resolver and DocumentClient, and an authored offline HTTP transport. The regression failed with status1 and the static sanitized CLI error before any production code change.

Moved the frozen records, DiscoveryError, literal input validator and pure locator unchanged into `backend/source_passages.py`, a shared module with no executable entry point. The CLI re-exports the existing Python names; DocumentClient now imports the shared owner directly. This avoids executable-module identity coupling rather than aliasing __main__ in sys.modules or weakening type validation. Output schema, bounds, source identity/clock checks and acquisition behavior are unchanged.

The same module-entry regression now passes: exactly one document body/request/throttle; existing5s/16MB transport bounds; correct Unicode code-point position and hashes; permissions false; no canonical executable-CLI import, model/budget/storage imports, external network or real credentials. Existing direct API/imported-main tests also pass. The new test deliberately uses a fresh subprocess so the canonical CLI is not already imported by unittest discovery, and its transport is injected solely for the test. No production fixture transport or special environment mode was added.

Final verification: all **462 offline Python checks** and all **7 reader v1 contract fixtures** passed; documented module dry-run passed. No live source/model call, credential access or production-data write occurred.
