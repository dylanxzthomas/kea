# Today optional-feed clarification — November 20

The normal Today screen could show the private desk's companies/saves and then a large **Pick a few companies** setup block. That block checked the separate feed follow list only, making a working private desk look unfinished.

Only `App/TodayViews.swift` changes. When the private entry is enabled and the feed follow list is empty, a compact secondary section now says **Optional feed**, explains that the private desk has its own companies/saves, and offers **Choose feed companies** through the existing Companies route. Users without the private entry keep the original setup. Existing status, warnings, loading/failure paths and source labels remain unchanged. There is no automatic following, source fetch, token persistence or private/public state migration.

The separate wording audit found no further material change to make: Create is filing-bound and distinguishes changed source/new draft/unchanged result; Ask is scoped to exact excerpts and independent questions; Return labels stored drafts compared with actual reads, not company news or a fresh filing check. Quiet SEC results remain limited to the checked window.

## Validation and handoff

Both incremental unsigned builds passed at **04:38 Pacific**. The previous 905 Foundation checks were not repeated for this Today-only copy/layout change; no test that mirrors the literal copy was added. Source review confirms that only the empty-follow branch and its layout differ.

Run from `/Users/dylanszeto/Projects/investment-research-research-action-20`, branch `gpt/today-feed-clarification-20`:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-debug20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-today-feed20-debug.log 2>&1

xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-release20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-today-feed20-release.log 2>&1
```

Updated app bundles:

- Debug Simulator: `/tmp/investment-final-native-aa65a58-debug20/Build/Products/Debug-iphonesimulator/Research.app`
- Release device: `/tmp/investment-final-native-aa65a58-release20/Build/Products/Release-iphoneos/Research.app`

These reuse the earlier isolated DerivedData paths and replace those bundles with this clarification. Current fingerprints are in `/tmp/investment-today-feed20-artifacts.json`; the earlier GPT-50 fingerprint record describes its earlier build. Both current build plists retain file sharing and opening documents in place absent/false.

No installation, app-container access, source/key read, provider call or GUI action was performed. Root owns installation and preservation of existing saves. First-screen height, taps and accessibility on the installed app remain unverified here.
