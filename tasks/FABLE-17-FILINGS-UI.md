# Fable17: explicit SEC filing checks in the private desk

User goal: a useful investing assistant for NVDA, ANT, AAPL, TSM and GOOG, continuing through7PM Pacific November19. The three product jobs are daily company attention, an inspectable research brief, and saved research continuity. This task makes the first job more useful without presenting metadata as completed analysis.

## Presentation ownership and seam

Own a new `App/OwnerFilingCheckViews.swift` plus the minimal private-workspace presentation integration. Root owns project references and the backend; the native Foundation worker owns the immutable DTO/validator/client/store seam. Do not edit those Foundation files or introduce another client/token store. Preserve current settings/reader fixes and the ordinary reviewed/sample separation.

The landed/proposed exact seam is `OwnerFilingCheckStore()`, with `adopt(sessionID:companies:checker:)`, explicit `check(symbols:)`, `cancel()`, and `snapshot(for:owner.sessionID)`. The checker is `{ try await owner.checkFilings(symbols: $0) }` while connected. Adoption performs zero I/O. Adopt on appear and changes to session ID, connection and company registry; session-only adoption is insufficient because authentication/catalog completes later. Show state only while owner.isConnected and the matching snapshot exists. Its phase is `.idle`, `.checking`, `.complete`, or `.failed(String)`; its observations have state `.firstSnapshot`, `.newToLastCheck`, `.noNewWithinCheckedWindow`, or `.failed`, requested symbols, exact receipt, locally selected items and optional previousSuccessful. Raw receipt preserves source/cache/attempt clocks and hasMore. Native baselines are memory-only and clear on disconnect/session change; do not imply lifetime monitoring.

## User flow

- A separate, visible **Check SEC filings** action in the private desk. Reloading stored research stays a separate action with its own original read time. No source check on render, connection, navigation or ordinary pull-to-reload.
- Idle explains the narrow useful action. Checking retains research and previous filing results, disables duplicate starts and shows honest progress. There is one bounded metadata operation, no AI/source-body acquisition.
- First snapshot says recent filings are available, with their actual publication dates. It must not call all historical initial results new today. Subsequent results distinguish newly encountered IDs from a quiet checked window.
- Keep the first presentation compact. Group by company; show clear counts/outcomes and a few latest dated original-file links, with disclosure for more if useful. The100-item source window is a cap, not a daily news feed. Preserve hasMore and scope information where the user can inspect it.
- A cached result says when metadata was originally acquired; it is not a new SEC contact. An unavailable company retains its previous successful result with that clock, plus a clear failure. A global failure must not erase existing research or invite fictional substitution.
- Quiet/error results lead naturally to stored company research, saved reading or original issuer/SEC sources. Use the app's visual language and standard number-motion rules; do not count through invented amounts.

## Actual backend state

The optional authenticated GET `/owner/v1/filings?symbols=...` accepts at most five curated symbols and no baseline/contact/URL. Server-side configured contact, one in-flight operation, one12-second aggregate deadline, shared throttle/cache and bounded metadata. Same token/address; Root will restart its service with the explicit capability after integration. No model charge, filing body, research write, review or publication. The response is the exact `sec-disclosure-check-v1` receipt in `docs/SEC-DISCLOSURE-CHECK-CONTRACT.md`; successful no-baseline server results are unseen, and native compares IDs locally.

Root has run the actual CLI for all five: corrected network check succeeded, then immediate cached repeat succeeded with original acquisition clocks. This is not yet native route/UI acceptance. Agent-authored fixtures and actual metadata must stay clearly separated.

## Acceptance

Build against current Root Foundation/project references. Use the dedicated simulator after coordinating with Root. Test explicit first check, quiet repeat, original link and return, partial/global failure with retained results, disconnect clearing, and return to a real stored brief. No automatic polling or model call. Report actual taps separately from code/fixture proof. Settings must keep a pinned dismiss control, interaction shielding, working child navigation and Reduce Motion; the independent review is `tasks/GPT-28-SETTINGS-PANEL-CODE-REVIEW.md`.
