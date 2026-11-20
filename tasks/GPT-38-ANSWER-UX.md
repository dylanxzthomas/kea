# Private answer hierarchy and continued questions

Implemented in `gpt/answer-ux-20` from Root `8cd3828`. Applied the existing-project redesign skill with native judgment: retained SwiftUI, existing typography/palette/components and the sheet/evidence flow. Owned only `App/OwnerQuestionViews.swift`, `App/OwnerQuestionStore.swift`, additions to `tests/native/owner_questions_check.swift`, and this report.

## What changed

Qualified interpretations now precede the raw source statements. Each interpretation retains its exact text, qualifier, immediate citation chips and one-action complete supporting quotations. All source-fact text/citations remain unchanged behind the initially closed **Quoted source support** disclosure. Facts-only answers explicitly direct the person to those quotations; insufficient-evidence status and fixed limitations remain visible. The scope header is shorter while retaining private AI/unreviewed, exact-version/excerpt scope, no web/full-filing coverage and unchanged stored-brief meaning. Detailed attribution, clocks, provenance and all server limitations remain available. Source-expiry access checks and shared viewed-source marks are unchanged.

Quote/history disclosures and count-change scrolling explicitly disable inherited animation. Large tables are not interpolated through layout transitions, including with Reduce Motion enabled. Evidence focus deduplicates quote bytes with `Set<Data>`, preserving distinct NFC/NFD quotations rather than treating canonically equivalent Swift strings as identical. No source, quote, amount, request or stored draft was repaired or rewritten.

The two-question limit is now per explicit cycle. After two **verified terminal** outcomes (`answered`, `insufficientEvidence`, `failed`, `blocked`), **New question** archives those turns, clears the field and opens a new cycle. That local action performs no capability/status/submission read, creates no UUID and makes no inference request. Only the next explicit Ask creates a fresh request ID. The editor says **Another question** and clearly states that previous questions/answers are not sent as context. The closed request shape is unchanged.

`Thread.history` retains completed turns for the exact symbol/version and connection, with at most eight completed turns total including the current cycle. Oldest completed turns are evicted by request chronology, with stable timestamp ties. An explicit retry of an earlier-position known failure preserves its old receipt and does not misorder newer requests. History is expandable and read-only; its source buttons still work. Disconnect clears it with the existing session state. It is not persisted across app termination.

Pending, queued, running, delivery-uncertain, lost-contact, polling-limited and verification-rejected requests cannot be archived/reset or replaced by a new Ask. Their original request bodies, IDs and phases remain intact. Existing same-ID **Send again** and status-only **Check status** remain explicit recovery actions. The old Edit action incorrectly dropped a possibly admitted `.notSent` identity; **Use text later** now copies only, retaining that identity and blocking another Ask until its status is resolved. Unverified responses remain hidden; no rejected record is silently treated as terminal success/failure.

Store integration helpers:

```swift
questions.canStartNewQuestion(symbol: symbol, versionID: version)
questions.startNewQuestion(symbol: symbol, versionID: version) // Bool; local only
questions.thread(symbol, version).history
```

## Verification

- **226 focused native Foundation checks passed**, using authored source/answer fixtures and an in-memory URLProtocol. Added coverage for completed-cycle recovery, eight-turn total retention, exact quotation/citation retention, failed-retry chronology, two blocked outcomes, no automatic calls/UUIDs on New question, independent next-Ask IDs, disconnect clearing, and preserving/not resubmitting unresolved identities across attempted reset/edit/new Ask actions.
- Swift parsing and `git diff --check` passed.
- Unsigned generic iOS Simulator Debug build passed. An initial sandboxed build failed because Xcode's SwiftUI macro process could not execute; the authorized unsandboxed generic build succeeded. No source-code failure was inferred from that environment error.
- No app was installed/launched, no simulator/device gesture was driven, and no credential, private operator cache, real provider or source request was accessed in this lane.

Remaining runtime QA: inspect the actual answer's first screen at normal/large accessibility text sizes; open/close complete source support with Reduce Motion both ways; open a source and return with viewed marks/position intact; complete two terminal turns, start a new cycle and reopen its retained history; verify keyboard/Done continuity. Actual source/semantic quality remains separate from these UI/store checks; the existing GOOG03 header-citation limitation is not repaired by presentation ordering.
