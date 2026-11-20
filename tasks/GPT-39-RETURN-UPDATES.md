# Return to privately read research

GPT implementation on `gpt/return-updates-20`, from Root `9ac3b86`. Root's metadata-origin helper `2b30021` was consumed as the explicitly authorized dependency (`8ea3a75` here); no helper permission behavior was edited in this lane. Own commit changes only the new return ledger/checker, limited Store/Reader/Desk integration and this report. This is GPT work, not an additional Claude run.

## Product behavior

The private desk adds at most three exact-version routes. With no remembered read, rows say **Research ready** and show the original draft-generation clock. With an actually opened earlier version, a different unseen version must have a strictly later original generation time: the labels distinguish **Research from a different filing** from **New draft from the same filing**. They do not promise a newer SEC disclosure, changed business facts, prices, thesis changes or monitoring.

Already-seen/equal-clock/older candidates get no new badge. The existing Continue/company/source/explicit SEC-check paths remain. Reload inspection clocks never enter comparison identity. Loading or failed company lists are excluded from update rows; missing/empty/partial availability produces no blanket quiet/no-news claim. Successfully loaded companies can still supply relevant rows without claiming the others were checked.

## Persistent boundary

`OwnerReturnLedger(files:now:)` owns only `owner-return.json` in the existing private-owner folder, separate from immutable `owner-saved.json`, questions and public reading data. Schema `owner-return-v1` contains only canonical server origin, company CIK, exact version/event identifiers, original generation clock and the first verified reader-open time. No title, question, token, financial/source text, standalone source/packet hash, cost or provider record is saved. Version IDs remain the required original identifiers.

The file is bounded at4MB, eight origins, one hundred issuers per origin and eight seen versions per issuer. The highest-generation read remains the watermark even when an older saved version is opened or an older seen ID has fallen out of the eight-entry set. Equal generation clocks do not establish newer research. GOOG/GOOGL-style aliases share issuer markers through CIK; routes preserve the actual requested company wrapper. A namespace identifies one explicitly selected operator service, not a verified person or multi-user account.

Loading enforces closed fields, exact schema, identifiers, UTC/date bounds, watermark consistency, duplicate/bounds checks and canonical origin spelling. Corrupt/newer/oversized files stay byte-for-byte in place; writes/comparisons are blocked with a visible warning. Before a write, a bounded byte snapshot detects a file changed since load and similarly preserves it. No recovery copy is silently replaced and no migration/default baseline is written over unreadable data. Valid writes use the existing atomic protected-file adapter. This assumes the app's single owner store; it is not an atomic cross-process compare-and-swap protocol.

Public Settings currently resets/exports the separate public reading-data store and already excludes private saved research. That behavior was inspected and preserved. The desk footnote states that private markers remain on disconnect and are excluded from public reading-data export/reset; no preference or new deletion control was added.

## Integration API

- `OwnerResearchStore.returnLedger` is the owned ObservableObject; `returnOrigin` is published, derived only from the explicitly accepted connection using Root's `OwnerConnectionPolicy.canonicalOrigin(forValidatedAddress:)`, and cleared on disconnect.
- `owner.markReturnRead(draft)` requires current connection, readable/verified exact DTO and a matching current-session verified listing or foreground detail binding for symbol/version/event/generation. Listing/desk prefetch never marks reads. Offline saves and saves from an unverified other origin do not acquire a guessed origin.
- The active, uncovered Reader calls the marker on appearance/version change/foreground/source return. It changes no save, quote, source mark, reading anchor or research version.
- `ledger.assessment(origin:companyID:summary:)` returns first-ready, different-filing, same-filing, seen, older/uncertain or unavailable; `markRead(_:origin:)` is the persistence boundary. The desk observes the child ledger directly.

Root integration must regenerate the project and add `App/OwnerConnectionPolicy.swift` plus `App/OwnerReturnLedger.swift` to shared Foundation sources, with `owner_return` as a checker. Project generator/runner/CI files were not edited here.

## Verification and remaining limits

**82 focused native checks passed** with authored metadata/owner DTOs and temporary files: first visit; restart; same/different filing; equal clocks; no old-save/watermark regression or resurrected old badge; origin isolation; eight-version/eight-origin/one-hundred-company bounds including tied-clock retention; no prohibited payload fields; corrupt/newer/oversized/after-load replacement preservation; current exact connection binding; desk/list reads do not mark; failed refresh retains baseline; offline/foreign saved reads do not guess origin.

The unsigned generic iOS Simulator Debug build passed using a temporary snapshot of tracked App sources plus the new ledger and the unchanged generator (32Swift files), preserving Root-owned project files. Final snapshot includes the recovery guard. Swift parsing and `git diff --check` passed. No app was installed/launched, no simulator/device gesture was driven, and no real app/user data, credentials, operator cache, source or model request was accessed.

Runtime QA remains: first visit dated-ready rows; open a real exact draft, return/relaunch and confirm its marker; show later same/different-filing routes; reopen an older saved version without a new badge; failed/partial reload with baseline retained; large-text/VoiceOver row clarity and direct-route/source-return continuity. Builds and authored checks do not prove those actual gestures or retention/demand.
