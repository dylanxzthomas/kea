# Release dependency inventory

> **Stale (December 10, 2026).** Missing the services added since November 28 (Supabase, PostHog, Anthropic, OpenAI). See [operations](design/operations.md). Status of every doc: [docs index](README.md).

November 18, 2026. This is a source inventory, not a completed vulnerability audit or Xcode signed-archive privacy report.

| Surface | Current dependency | Data/access and review scope |
|---|---|---|
| Native app | Apple system frameworks only; no package manager dependencies | SwiftUI/UIKit/Foundation/Combine/UniformTypeIdentifiers/SafariServices. Review linked frameworks and required-reason APIs again in the signed archive. No app analytics/crash/ad/push SDK added. |
| Python pilot and checks | Python standard library, including SQLite | No pip package installation or invented package name. Runtime OS/Python patching remains the operator's responsibility. |
| Support preview | Local HTML/CSS/JavaScript; Python standard-library preview/check tools | No npm dependency, remote font, analytics/cookie SDK or transmission form. Actual host/CDN storage/log behavior remains unknown. |
| GitHub CI | actions/checkout v7.0.1 and actions/setup-python v7.1.0 | Official releases and exact commits opened and verified before pinning. Read-only workflow token; checkout does not persist credentials. These actions execute on CI runners, not inside the shipped app. |

Official release/commit evidence:

- https://github.com/actions/checkout/releases/tag/v7.0.1 -> https://github.com/actions/checkout/commit/3d3c42e5aac5ba805825da76410c181273ba90b1
- https://github.com/actions/setup-python/releases/tag/v7.1.0 -> https://github.com/actions/setup-python/commit/6d4fd22b20465ccc0f7354476588e8df7c9ca0e0

Pins make the reviewed action revision explicit; they do not automatically receive future security fixes. Integration owner must review upstream advisories and new releases before updating. Hosted runner images, Python 3.13 patch selection and Xcode are still platform-managed inputs rather than a hermetic build. CI has not run because this repository has no verified remote.

Before adding a dependency, verify the exact package/repository name through its official registry/vendor, license, maintainer provenance, version and transitive/runtime behavior. Record permissions, outbound hosts, collected fields, purpose/retention and privacy-manifest impact before installation. Do not install packages merely because an AI suggests a plausible name. Update this inventory and the data map with actual changes.
