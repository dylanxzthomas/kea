# Final native presentation and build checkpoint — November 20

Completed by **04:31 Pacific**, before the requested 05:15 checkpoint.

Source base: `aa65a582a9cb2acd62165e409de3f7fd9a407e0f`. Worktree: `/Users/dylanszeto/Projects/investment-research-research-action-20`, branch `gpt/final-native-check-20`. The authorized presentation changes are committed as **`211835ce036d210d9b25a8125c5d3a016690c23e`**. Both builds used these exact app-source bytes; no app source changed after building. Other pending files in Root's worktree were not copied or built.

## Delivered presentation change

- Grounded comparisons remain first. A meaningful written interpretation now precedes long source tables even when the brief has no normalized comparison. The literal qualifier stays with the exact interpretation; source chips and complete supporting quotations remain one action away in the reader.
- The company-page hero shows that exact interpretation with an AI-written/not-reviewed label. A facts-only table hero shows the title and an honest selected-excerpt scope, then opens the full draft. It neither truncates financial cells nor fabricates a replacement summary. A prose source summary remains labeled as a source statement.
- A shared pure selection policy excludes qualifier-only output. Reader body order and checkpoint order use the same policy. Existing `top`, comparison, `interpretation`, `facts`, `questions`, source and remaining IDs are unchanged. Saved anchors still name their original semantic sections.
- The existing early Ask entry stays with source-only/no-comparison drafts; other Ask placement and all session/transport guards remain. No capability request, generation, save replacement or version rewrite was introduced.

Changed app files: `App/OwnerDraftReader.swift`, `App/OwnerWorkspaceViews.swift`. Added authored policy/checkpoint tests: `tests/native/check_owner_brief_presentation.py`, `tests/native/owner_brief_presentation_check.swift`. Models, stores, transport, backend, project configuration and source DTOs were not changed in this slice.

## Final build artifacts

| Configuration | Destination | App bundle |
| --- | --- | --- |
| Debug, unsigned | Generic iOS Simulator | `/tmp/investment-final-native-aa65a58-debug20/Build/Products/Debug-iphonesimulator/Research.app` |
| Release, unsigned | Generic iOS device | `/tmp/investment-final-native-aa65a58-release20/Build/Products/Release-iphoneos/Research.app` |

Both builds passed once. They used separate DerivedData directories, independent of Root's `/tmp/investment-root-owner-ui`.

Run from the worktree above:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-debug20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-final-native-aa65a58-debug20.log 2>&1

xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/investment-final-native-aa65a58-release20 \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' -jobs 2 build \
  > /tmp/investment-final-native-aa65a58-release20.log 2>&1
```

The compiler sandbox flag is a build-environment setting; app transport/privacy settings were not relaxed. Release is an unsigned compilation artifact, not a signed physical-iPhone installation.

Artifact fingerprints are recorded in `/tmp/investment-final-native-aa65a58-artifacts20.json`. Key SHA-256 values:

- Debug `Research`: `1db68c06a7cb8b81e028931a84620baff999377624911dcef11db46810e3270c`
- Debug `Research.debug.dylib`: `81267f124ed3ddbddd50fa0193291ac8b7b3a9dea2fc26c75ae616acc6ab4163`
- Release `Research`: `61fdf3956c6e76b84ad8a34f9d0d59ebedc5181440e7e13ff24aca2e472ab39c`

## Native checks

All requested checks passed, **1,050 authored assertions in total**:

| Check | Result | Log |
| --- | --- | --- |
| `python3 scripts/check_owner_native.py` | 12 Foundation suites / 905 checks | `/tmp/investment-final-native-aa65a58-owner20.log` |
| `python3 tests/native/check_owner_question_ux.py` | 17 question recovery/copy checks | `/tmp/investment-final-native-aa65a58-question20.log` |
| `python3 tests/native/check_settings_panel_lifecycle.py` | 19 transition ownership checks | `/tmp/investment-final-native-aa65a58-settings20.log` |
| `python3 -m unittest tests.test_owner_quote_display tests.test_owner_reader_layout -q` | 22 quote-display + 27 reading-section cases | `/tmp/investment-final-native-aa65a58-reader20.log` |
| `python3 tests/native/check_owner_brief_presentation.py` | 60 production policy/reordered-checkpoint cases | `/tmp/investment-final-native-aa65a58-policy20.log` |

The new policy checker extracts the actual production policy and `OwnerReaderLayout` declarations verbatim. It checks qualifier-only exclusion, exact qualifier preservation, prose/source labeling, table overview selection, comparison priority, one occurrence of each checkpoint, early Ask's lack of a checkpoint, and restoration of every measured semantic ID across source-only, interpreted and comparison layouts. It also verifies selection does not rewrite the encoded draft. These use authored data and geometry, not real financial conclusions or device measurements.

Integration/CI interface for the new checker: `python3 tests/native/check_owner_brief_presentation.py`. Existing CI files were not changed in this slice. Passed checks were not rerun without a change or failure.

## Source and bundle settings

Source `App/Info.plist`, built Debug `Info.plist` and built Release `Info.plist` all passed the same assertions:

- Exact `NSLocalNetworkUsageDescription`: `Connect to the private research server you choose on your local network.`
- `NSAppTransportSecurity.NSAllowsLocalNetworking == true`; `NSAllowsArbitraryLoads` absent/false.
- `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` absent, therefore false by platform default.
- Both built bundles identify `com.dylanszeto.research`, minimum iOS `17.0`.

The exact final assertion command read only these source/build plists:

```sh
python3 - <<'PY' > /tmp/investment-final-native-aa65a58-manifests20.log
from pathlib import Path
import plistlib
source=Path('/Users/dylanszeto/Projects/investment-research-research-action-20/App/Info.plist')
debug=Path('/tmp/investment-final-native-aa65a58-debug20/Build/Products/Debug-iphonesimulator/Research.app/Info.plist')
release=Path('/tmp/investment-final-native-aa65a58-release20/Build/Products/Release-iphoneos/Research.app/Info.plist')
purpose='Connect to the private research server you choose on your local network.'
for label,path in (('source',source),('Debug',debug),('Release',release)):
    value=plistlib.loads(path.read_bytes())
    assert value['NSLocalNetworkUsageDescription']==purpose
    assert value['NSAppTransportSecurity']['NSAllowsLocalNetworking'] is True
    assert value['NSAppTransportSecurity'].get('NSAllowsArbitraryLoads',False) is False
    assert value.get('UIFileSharingEnabled',False) is False
    assert value.get('LSSupportsOpeningDocumentsInPlace',False) is False
    print(label, 'PASS: exact local-network purpose; local networking only; file sharing and opening documents in place absent/false.')
    if label!='source':
        assert value['CFBundleIdentifier']=='com.dylanszeto.research'
        assert value['MinimumOSVersion']=='17.0'
        print(label,'bundle',value['CFBundleIdentifier'],'minimum iOS',value['MinimumOSVersion'])
print('PASS: source and both built Info.plists; no app container was accessed.')
PY
```

Both bundled privacy manifests passed:

```sh
plutil -lint \
  /tmp/investment-final-native-aa65a58-debug20/Build/Products/Debug-iphonesimulator/Research.app/PrivacyInfo.xcprivacy \
  /tmp/investment-final-native-aa65a58-release20/Build/Products/Release-iphoneos/Research.app/PrivacyInfo.xcprivacy
```

## Scope and remaining verification

No app was installed or launched. No user app container, saved positions, operator cache, credentials or keys were read. No source acquisition, provider/API request, clipboard mutation or GUI action ran. Root owns installation and preservation of existing saves.

Compilation and authored geometry do not establish actual first-screen height, table-column readability, gestures, save/resume behavior on the installed app, modal focus, VoiceOver, Reduce Motion runtime, local-network permission prompts or physical-device access. This slice also does not approve the model's financial explanation, establish source completeness or imply publication/human review. The complete source quotations and original provenance remain available for that separate evaluation.
