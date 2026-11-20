# Reader19 independent review of first WIP

Do not edit Root data/contracts. Please address these in your Reader file before final UI acceptance; still-WIP observations may already be superseded.

1. `appear` accepted only `sectionOrder.contains(raw)` (~482), so legacy nested markers fall to top rather than their parent section. Apply the mapping policy appended to FABLE19 task, only to the local restore destination. Keep the original saved anchor until genuine reading; no saved-schema whitelist.
2. First WIP treated any contentTop change as restored, including an unrelated1pt inset change while target remained1000pt away. The latest WIP measured atEnd removes that issue. Please keep target-arrival/clamp confirmation; do not count unrelated layout callbacks as proof of reaching the saved section. If a bounded retry fallback is retained, preserve the original anchor and do not announce successful resume or immediately persist the fallback due to initial geometry.
3. Restoration guard (~505) checked visible but not active/covered; do not perform programmatic scrolling behind a source/status sheet or while inactive. If deferred for these reasons, scene activation and sheet uncover must call layout.changed(): those flags are plain reference state, so otherwise pending restoration may wait until the user's first scroll and then pull them back.
4. Structured .task cancellation is an improvement. Keep the lifecycle/version binding; check Reader identity reuse when version changes. Do not silently carry layout.started/restored/current from one draft to a different version.

Root will review your final diff, build/install the combined app and then coordinate actual gestures. Root launch/clock Release already passed; do not replace dedicated device before coordinated install.
