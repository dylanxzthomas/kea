# Frozen filing-check UI review

Read-only review of Fable **ab7673d** against root's **6d82912** data/store interface. Active uncommitted polish was not inspected or changed. No CUA/device/source/API/model call, production edit or duplicate native/build tests. Root's existing HTTP/native first/quiet/session evidence is not claimed as this review's runtime work.

**No confirmed automatic-source-request or cross-session rendering blocker found. Two truth-copy corrections should land with the UI; other presentation recommendations are separate below.** Register the new `OwnerFilingCheckViews.swift` in the root project before integration/build, as the commit itself notes; its project reference is not part of this presentation-only commit.

## Lifecycle and evidence links

`OwnerFilingCheckSection` checks `owner.isConnected` and obtains `filings.snapshot(for: owner.sessionID)` before rendering. The snapshot also requires the store's matching UUID and checker, so a new owner session cannot show old observations while waiting for adoption callbacks. Workspace adoption runs on appear/session/connection/registry changes, performs validation/state adoption only, and passes a checker only while connected. Registry change/nil checker clears prior state. The only filing-check execution in this UI is the explicit button action; existing stored-draft loading tasks remain separate and no `.task` starts a SEC check.

The store's captured session/operation gates reject late results. Valid per-issuer failures keep their previous successful record and its original clocks; whole-request failure leaves prior observations with an explicit failed-phase notice. Initial results are first snapshots, not “new today”; quiet results remain bounded-window claims. Cache labels explicitly deny a new source contact, and previous metadata clocks are not relabeled as current attempts. Whole-request failure could more clearly prefix the retained summary “Last successful check,” but the existing failure notice already says previous snapshots were kept and no new source check is claimed.

Positive filing→draft links require exact `eventId == filingId`; saved versions must also be accessible. Generic company/stored-draft recovery is separately worded and does not claim it covers the listed filing. SEC URLs come from the validated descriptor path; synthetic originals are disabled. No source bodies/AI drafts are substituted for a metadata result.

## Required truth-copy corrections (P2)

1. **Bound absence to what is actually loaded.** `OwnerFilingCheckViews.swift:303` says “No private draft covers this filing.” Lookup at212–223 examines only the bounded loaded summaries (latest3 per company) and local saves, potentially older than the metadata check. A matching fourth server version can exist while the function returnsnil. Use **“No loaded private draft matches this filing”** or equivalent; do not add a broad DB lookup/new feature just to support the absolute wording.
2. **Deadline does not mean never reached.** Line181 says the check ran out “before this company was reached.” The shared `check_deadline_exceeded` code also covers a source acquisition that started but exhausted its deadline. Use **“The check's time limit expired before a result was available for this company.”** Keep the previous dated result as now; do not infer whether SEC was contacted from this failed receipt.

## Copy/usability recommendations, not additional functional blockers

- The main preamble repeats “no text/no draft/no monitoring/separate reload,” and first-look explanations repeat per issuer. Keep the explicit action and one short scope sentence, then concise outcomes/clocks. The existing collapsed scope disclosure can hold detail; no new feature is needed.
- The collapsed disclosure currently appends raw server warnings naming `unseen`, `new_to_baseline`, `no_new_within_window` and `next_baseline`. Those are useful retained receipt details, but not useful first-line investor copy. Explain the same limits in ordinary words; preserve the original receipt/warnings for inspection rather than blindly deleting unknown warning text.
- “SEC filing index has everything” at143 overstates completeness. “Open the SEC filing index for more filings” is sufficient. “Filed” at274/287 displays `publishedAt` (acceptance/publication or fallback date), not a distinct official filing-date field; a date label matching that contract would be more precise.
- The progress string “one bounded lookup, up to12 seconds” is implementation detail and can be read as an end-to-end guarantee. “Checking recent SEC filings…” is enough; the backend acquisition deadline and native request limit remain independent controls.
- First snapshot means no prior snapshot is held here, including after workspace/store recreation or registry reset. Avoid implying lifetime/auth-session history. New/quiet labels and exact old metadata clocks should remain; they are useful context rather than fluff.

No new tests or scraping are recommended by this review. Root owns project registration/integration; Fable owns actual layout, accessibility, scrolling and active polish. These findings come from frozen code and the declared store contract, not observed screenshots or runtime behavior. `git diff --check` passes for the report-only change.
