# Assistant async audit and bounded question polling — November 20

Base: `eaab0ac`, branch `gpt/assistant-reliability-audit-20`, isolated worktree `/Users/dylanszeto/Projects/investment-research-research-action-20`.

## Concrete finding

The question poller bounded its 16 sleep intervals (84 seconds total), but did not count successful HTTP time. Against the actual pre-fix store, a controlled clock with each successful status GET taking 14 seconds produced **308 seconds elapsed, 16 GETs, 10 GET starts after 90 seconds, one original POST**. Fourteen seconds is within the real client's 15-second request inactivity / 20-second resource configuration.

The question UI did not promise an exact 90-second response deadline. This was a latency/consistency gap with the research job store, not a duplicate-paid-request or false business-news finding.

The broader controlled audit found no confirmed stale-callback, duplicate-paid-request or incorrect-read-marker defect. Late POST success/error, in-flight GETs ignoring cancellation, replacement sessions, separate exact-version threads and late capability completions remained isolated. An answer arriving after source expiry did not restore the central read permission or create a read marker/save. The ephemeral diagnostic used authored fixtures and the actual stores only; it is not an added production mechanism or a live-provider test.

## Scoped fix

Only `App/OwnerQuestionStore.swift`, `tests/native/owner_questions_check.swift` and this report change.

- Added a default `ProcessInfo.processInfo.systemUptime` clock and a bounded default 90-second polling window, preserving existing initializer callers.
- Before each delay and GET, remaining monotonic time decides whether to admit another status read. Exhaustion retains the same pending request/job and offers the existing manual status recovery.
- A GET already admitted may finish under the unchanged transport limits. Its valid terminal answer is accepted even if it finishes after the polling window. This is not hard cancellation at 90 seconds.
- No API, view, source, budget, request-ID, session, storage or read-marker contract changes. Original unknown requests are not retried automatically; manual status checks never POST another question.

## Validation

The expanded question suite passed **233 checks** (226 prior plus seven boundary cases). The complete native Foundation runner passed **12 suites / 912 checks** once, appropriate because the constructor is also used by the parent owner store and injected fixtures:

```sh
python3 scripts/check_owner_native.py > /tmp/investment-question-window20-native.log 2>&1
```

The new cases verify default slow-GET starts at `[1, 16, 32, 48, 65, 82]`, pause at 96 seconds after that final in-flight read, no new GET at/after 90, retained IDs, manual recovery of the same job without another POST, acceptance of a terminal answer arriving at 96, delayed wake past the window without a GET, and a late valid GET ignored after disconnect.

Both incremental unsigned builds passed with no repetition after success:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-debug20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-question-window20-debug.log 2>&1

xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-release20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-question-window20-release.log 2>&1
```

Updated app bundles replace the earlier handoff bytes at the same isolated paths:

- `/tmp/investment-final-native-aa65a58-debug20/Build/Products/Debug-iphonesimulator/Research.app`
- `/tmp/investment-final-native-aa65a58-release20/Build/Products/Release-iphoneos/Research.app`

Current fingerprints: `/tmp/investment-question-window20-artifacts.json`. Earlier GPT-50/GPT-51 fingerprint records describe their earlier bundles. No manifest or privacy configuration changed.

No installation, app-container/credential/cache/source access, real API/provider call, clipboard action or GUI gesture ran. Root owns installation and save preservation. Real slow-network behavior and installed-app gestures remain unverified; the admission and session behavior above is established with controlled native continuations/clocks.
