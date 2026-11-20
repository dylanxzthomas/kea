# Reader19 independent review of first WIP

Do not edit Root data/contracts. Please address these in your Reader file before final UI acceptance; still-WIP observations may already be superseded.

1. `appear` accepted only `sectionOrder.contains(raw)` (~482), so legacy nested markers fall to top rather than their parent section. Apply the mapping policy appended to FABLE19 task, only to the local restore destination. Keep the original saved anchor until genuine reading; no saved-schema whitelist.
2. First WIP treated any contentTop change as restored, including an unrelated1pt inset change while target remained1000pt away. The latest WIP measured atEnd removes that issue. Please keep target-arrival/clamp confirmation; do not count unrelated layout callbacks as proof of reaching the saved section. If a bounded retry fallback is retained, preserve the original anchor and do not announce successful resume or immediately persist the fallback due to initial geometry.
3. Restoration guard (~505) checked visible but not active/covered; do not perform programmatic scrolling behind a source/status sheet or while inactive. If deferred for these reasons, scene activation and sheet uncover must call layout.changed(): those flags are plain reference state, so otherwise pending restoration may wait until the user's first scroll and then pull them back.
4. Structured .task cancellation is an improvement. Keep the lifecycle/version binding; check Reader identity reuse when version changes. Do not silently carry layout.started/restored/current from one draft to a different version.

Root will review your final diff, build/install the combined app and then coordinate actual gestures. Root launch/clock Release already passed; do not replace dedicated device before coordinated install.

## Final code and independent evidence

The four WIP findings above were addressed in eb48f22 (Root22f9228); they are historical review findings, not open defects. Root retained the actual helper's27 authored geometry cases in tests/native/owner_reader_layout_check.swift with a macOS extraction/compile runner. They do not substitute for gestures behind a sheet or legacy markers on a device.

Final motion fix0fb55bf (Root983070e) was cross-reviewed independently. The supporting-quote button now mutates state directly, with no generic disclosure transition or relevant ancestor animation(value:) modifier on the current steady-state path. No concrete blocker was found. It does not explicitly suppress every hypothetical inherited transaction; no broader transaction change is justified absent a reproduced recording defect. The actual recording is authoritative for the current path.

Root installed the combined corrected Debug app normally on the dedicated device and launched PID53271. The new opening recording was reported clean by actual Fable: sentence and chips identical in every captured frame. Closing/relaunch acceptance is still pending a final report. At10:38PM the desktop controller began returning an explicit locked-Mac error; an independent inventory returned no native apps with the same error. Earlier no-window failures were a control-interface issue, not evidence of a locked Mac. This new result was presented to the user without a sign-in or credential-reset request.

Root checks: final c0efe14 passed both jobs in CI run44688792453, including quotation/geometry, unsigned Release and privacy. The two original private saves retain their exact versions and save timestamps. Actual local HTTP once: GOOG27.2ms/22651bytes, AAPL8.7ms/19852bytes. A Foundation-only macOS benchmark on a private temporary copy of the actual two-save file measured30.4ms initialization and2.1ms resumable lookup, with original bytes unchanged. None of these timings establishes physical-iPhone render performance. No new source acquisition/model call or provider spend in this pass.
