# Local unsigned device archive — November 20

Archive creation and verification completed by **05:53 Pacific**, before the requested 06:10 checkpoint. This is packaging verification only; no device installation or production-readiness claim is made.

## Frozen source and artifact

- Source revision: `ad67a83ba56719676fd55ca7e77aead6faef27b0` on isolated branch `gpt/device-archive-20`.
- App tree: `da5c7480c320677507726eb45f0269242d5197dc`, identical to both `8099941217935ce09c8aeb1233e395fe26f9d037` and `b0e30e6` app sources. No app code changed.
- Archive: `/tmp/investment-device-archive20/Research-ad67a83.xcarchive`
- Product: `/tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app`
- Unique DerivedData: `/tmp/investment-device-archive20/DerivedData`
- Build log: `/tmp/investment-device-archive20-build.log`
- Verification metadata: `/tmp/investment-device-archive20/verification.json`
- File hashes: `/tmp/investment-device-archive20/archive-file-manifest.json`
- Signature-display output: `/tmp/investment-device-archive20/signature-display.txt`

The archive has **11 regular files / 24,437,614 logical bytes** (about 23.31 MiB); `du -sk` reports **23,892 KiB** allocated. Its directory-tree SHA-256 is **`17f63c39c0e6e07ffb65f9cea62175a1fd24e034452cf866b6729fab33aa913b`**. Since `.xcarchive` is a directory, this fingerprint hashes the UTF-8 canonical JSON list of its sorted relative-file records (`path`, `bytes`, each file's SHA-256), with sorted keys, comma/colon separators, `ensure_ascii=False` and no trailing newline.

The device executable SHA-256 is **`1ec9e69d8029fc3875e1dcb13767da8434af7a668c95314be62276925a6bd9d5`**. No IPA or additional exported package was produced.

## Exact build command

Run from `/Users/dylanszeto/Projects/investment-research-research-action-20` at the frozen revision above:

```sh
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath /tmp/investment-device-archive20/Research-ad67a83.xcarchive \
  -derivedDataPath /tmp/investment-device-archive20/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  -jobs 2 archive > /tmp/investment-device-archive20-build.log 2>&1
```

Result: **ARCHIVE SUCCEEDED**. No provisioning-update flag, account/team/certificate discovery, signing, export or upload operation ran. The compiler sandbox flag changes the build environment, not app transport/privacy settings. This standard-library project has no package dependencies.

## Product verification

```sh
file /tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app/Research
xcrun lipo -archs /tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app/Research
xcrun vtool -show-build /tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app/Research
codesign --display --verbose=2 /tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app
plutil -lint /tmp/investment-device-archive20/Research-ad67a83.xcarchive/Products/Applications/Research.app/PrivacyInfo.xcprivacy
```

Observed:

- Mach-O 64-bit executable, **arm64 only**, `LC_BUILD_VERSION` platform **IOS**, minimum **17.0**, SDK **27.0**. This is the device product, not a simulator build.
- Archive `ApplicationProperties.ApplicationPath` is `Applications/Research.app`; product bundle ID is **`com.dylanszeto.research`**, supported platform **iPhoneOS**, `MinimumOSVersion` **17.0**.
- `codesign --display` exits nonzero with **“code object is not signed at all.”** This is a metadata inspection, not signing. No `_CodeSignature` directory or embedded provisioning profile exists.
- Exact local-network purpose: **“Connect to the private research server you choose on your local network.”** `NSAllowsLocalNetworking` is true; arbitrary loads remain absent/false.
- `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are absent, therefore false by platform default.
- Bundled `PrivacyInfo.xcprivacy`: **OK** from `plutil -lint`.

The app's complete relative resource inventory is seven regular files, with no resource subdirectories: `AppIcon60x60@2x.png`, `AppIcon76x76@2x~ipad.png`, `Assets.car`, `Info.plist`, `PkgInfo`, `PrivacyInfo.xcprivacy`, and `Research`. Metadata-only inventory found no `.cache`, operator, provider-key/credential, session-token, saved-user-data or user-document resources. This is a bundle-name inventory, not a content scan of executable constants or a research/license audit.

## Scope

No simulator, physical device, normal app container, Root cache, credentials, keys or environment values were inspected. No app was installed or launched; Root's simulator and private API were untouched. No provisioning update, account/certificate/keychain/team discovery, App Store operation, export or upload ran. No full test suite was repeated for this unchanged-source packaging task.

The unsigned archive does not establish device signing, installation, reachable private HTTPS, local-network prompt behavior, App Store acceptance or investment-output quality. Those are separate from the verified local packaging result.
