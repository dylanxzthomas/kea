# First-use Ask availability recovery

Scoped native change from integration `6239022`, isolated `gpt/first-use-20`. Root approved ownership of `OwnerQuestionStore.swift`, `OwnerQuestionViews.swift`, the existing native questions checker and this report. Settings, the draft reader, project configuration, user saves, operator caches and real credentials/services were untouched.

## Concrete friction

If a person opened Ask while the connected server was read-only or questions were disabled, `OwnerQuestionStore.prepare()` cached `.disabled` for the entire session. The disabled composer showed only an explanation. Enabling the server later and reopening Ask could not refresh that state. Reconnecting was the only existing way to clear it, and a new session clears the in-memory questions/answers. The Create flow already provided an explicit free capability recheck.

## Resulting behavior

The disabled Ask composer now offers **Check question availability**. It performs only the existing capability GET, then reveals the ordinary editor if questions became enabled, using the server's current text limit. Original source/brief fallback copy remains. The accessibility hint states that the check reads whether questions are turned on and does not send a question; it does not promise budget, an answer or successful research.

`prepare(force: Bool = false)` preserves every legacy/default call. Opening a known disabled/enabled sheet still does not automatically recheck. Only the explicit button forces a new capability read; repeated taps while a read is pending share that read. The method never clears the thread, allocates a question UUID, submits a POST, restarts polling or spends research allowance. Answers, typed text and uncertain request identities remain in the same session. Failed capability reads retain them and use the existing Try again route. Existing cancellation/session checks reject late old-connection replies.

## Verification

- **245 existing-plus-new Foundation checks passed** using the real questions/store/client runner, authored fixtures and in-memory HTTP only (233 previous +12 new). New cases cover disabled→enabled recovery, changed server text limit, no automatic read on reopen/adoption, zero submit/job calls on recheck, typed text and answered/uncertain identity preservation through disabled/failure/recovery, busy-state preservation, one in-flight GET, and late replacement-session/disconnect replies.
- `OwnerQuestionViews.swift` Swift parse passed. No schemas, client transport, authentication, request IDs, source validation or budget behavior changed.
- **Generic unsigned Debug iOS build succeeded**, using this worktree and separate temporary DerivedData. Command: `xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /tmp/investmentresearch-first-use-20 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO OTHER_SWIFT_FLAGS='-Xfrontend -disable-sandbox' build`. Log remains in `/tmp/investmentresearch-first-use-20-build.log`; no signing/provisioning or app installation requested.

No source/model/live backend calls, simulator/DD07 control, physical phone operation, user-state reads/writes, paid requests or real accessibility gestures were performed. The button's actual visual placement, VoiceOver announcement and same-connection recovery taps remain runtime QA for Root. This fixes one recovery dead end; it is not a broader feature expansion or a retention/payment claim.
