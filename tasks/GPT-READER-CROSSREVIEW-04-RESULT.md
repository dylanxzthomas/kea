# Reader cross-review fixes

Worktree: `/Users/dylanszeto/Projects/investment-research-integration-04`.
Branch: `gpt/integration-04`; starting commit `c400961`.

Root explicitly authorized this shared-worktree exception. This change owns only `App/ResearchStore.swift`, the two native checkers below and this report. No persistence, API transport implementation, SwiftUI, shared contract, backend or privacy-document changes are included.

## Fixed findings

The prior `transport_privacy_check.swift` passed even after all five explicit privacy overrides were removed from a temporary API copy. A custom URLProtocol's repeated responses do not establish normal HTTP cookie/cache behavior.

The checker now directly inspects **the shipping `ResearchTransport.session.configuration`** and requires nil cookie storage, automatic-cookie acceptance disabled, nil credential storage, nil URLCache and reload-ignoring-local-cache policy. Its five in-memory API observations remain separate. Assertion wording and stdout explicitly avoid claiming a real HTTP cookie/cache or device traffic test.

This regression check was itself verified: a `/tmp`-only API copy with those overrides removed now exits with the expected configuration failure before stubbed requests run. No shipping API file or actual shared cookie store was modified.

The store's injected-loader boundary now applies the same semantic checks as the network defaults. Feed validation receives the exact requested-symbol set; directory results pass `ResearchCompanyValidator` before replacing published company identity. The new asynchronous cases return an unrelated feed company and duplicate directory IDs, verify failure without cache creation or replacement of valid state, and then verify normal recovery from valid results. No new abstraction, route or data format was introduced.

## Actual validation

| Check | Result |
|---|---|
| Shipping session configuration + in-memory API checker | 5 policy checks + 5 in-memory checks passed |
| Temporary mutation removing the five privacy overrides | Expected exit 1; configuration regression detected |
| Asynchronous store checker | 15 checks passed; temporary files and controlled continuations only |
| Existing native fixture/state checker | Passed, including all five canonical v1 fixtures and persisted semantic/future-version checks |
| Existing local export/reset checker | 43 checks passed; no actual app data touched |
| Diff whitespace check | Passed |

Commands compiled the actual Foundation/Combine app sources with `xcrun swiftc -swift-version 5 -parse-as-library`; transport uses Models + API, asynchronous/data checks additionally use Persistence + Samples + Store, and the fixture checker uses the existing Debug fixture command in `tests/native/README.md`.

No external network, SEC/provider request, paid call, credentials, actual app container, browser cookie processing, simulator interaction or release signing was used. Root owns the final Release/integrated UI checks and correcting the broader privacy-document claims.
