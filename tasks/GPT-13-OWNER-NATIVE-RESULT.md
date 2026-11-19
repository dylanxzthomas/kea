# Independent native owner foundation

November 19, 2026. Branch `gpt/owner-native-foundation-13` based on `2102a7a` plus the approved owner backend commits. New files only: owner models/client, a Foundation runner/fixture helper and scoped docs. No ResearchBrief, existing API/store/persistence, UI or Xcode project edits. Root owns target references, independent owner persistence/session connection and presentation integration.

Public interface and integration examples are in `docs/PRIVATE-OWNER-NATIVE.md`. The memory-only token client exposes authenticated company catalog, bounded list and exact version methods. It accepts only a loopback root address, never encodes tokens into data/URLs/cache keys, uses an ephemeral cookie/credential/cache-free session, refuses redirects, caps streamed JSON at 2 MB and bounds request/resource timeouts to 15/20 seconds. Static errors do not echo raw provider/server bodies. No retry/generation/publication method exists.

Immutable owner DTOs require complete closed fields, including nullable expiry, and preserve explicit private/unpublished/not-verified status independently of reviewed v1 briefs. Reusable `OwnerResearchValidator.validate` overloads support network and saved-snapshot revalidation. Checks cover source/version/exact quotation identity, CIK-driven canonical source binding, source/model/read/expiry clocks, exact financial tokens/periods/scale/Decimal arithmetic, qualifiers and original unknowns. The transmitted partial DTO cannot recompute the full original generation packet/version hash or prove semantic entailment; it validates the available bindings. Root must preserve the wrapper/status through independent local saves and recovery and keep it out of reviewed caches/exports.

Checks:

- Foundation Swift5 module compilation passed.
- `tests/native/owner_api_check.swift`: **61 checks passed**, including actual backend projection consumed by the production client with an in-memory URLProtocol, independent Codable restore, closed/nested fields/nullable expiry, status changes, source/UTC clocks, exact comparison tokens/math, dynamic symbols, header-only bearer/no cookies/cache, bounded streaming, redirect refusal and sanitized HTTP failures.
- `python3 -m unittest tests.test_owner_api -q`: **15 passed**, confirming unchanged backend seam.
- Composition against root `c1afc6a`: authored synthetic selection-v2 fake adapter → core-v3 → SQLite reopen → private owner list/detail → the same **61 native checks passed**. Original raw selection output and exact summary/citations, 20.00 comparison and false public display flags were preserved. The production injected-adapter test flag is correctly withheld by owner inspection; the live-shaped fixture uses explicitly fictional CallbackProvider metadata, matching the owner-boundary test convention. No claim of actual generated research or human approval.
- `git diff --check`: passed.

No real credential/operator directory, private database, actual network/source/model call, paid API use, native UI, simulator or physical-device inspection occurred. User API budget and execution remain root-owned.
