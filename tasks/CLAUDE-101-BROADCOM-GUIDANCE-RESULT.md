# CLAUDE-101 result: Broadcom results against management guidance

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-broadcom-guidance-101`, from `14cce30`. Not pushed. No paid calls, and no fixture in the shipped view.

Not changed: `OwnerFilingWatch.swift`, backend, transport, source paths, NVIDIA's `IssuerOutlookSection`, TSM.

## Changes (`App/EarningsCallViews.swift`)

- **`IssuerEarningsRelease`** (Foundation part) gains `guidance` (this release's `verifiedBroadcomGuidance(now:)`) and `priorGuidance`.
- **`comparison(for:among:)`:** an earlier point qualifies only when it is:
  - for the same exact `targetPeriodEnd` as this quarter's reported USD revenue;
  - from a different release (`eventId`);
  - published before this release and before that quarter ended.

  Two earlier releases with different points for one quarter give no comparison. The result is the actual figure, the point and the difference. No range is invented, and margins aren't compared.
- **Archive and monitor copies** of one release (same event, publication, exhibit and revenue):
  - **Conflict:** any differing guidance field drops only the guidance; revenue and EPS stay. A field differs when the raw wires disagree (even if one fails verification) or the verified values do. Retrieval time and `"29400"` against `"29400.0"` don't count.
  - **Later copies:** once conflicted, a later agreeing copy can't restore it.
- **Earnings reader, Broadcom quarter:**
  - **"Against earlier management guidance":** actual revenue, the earlier release's approximate point (with its date) and the signed difference. Both original SEC documents are linked.
  - **"Management outlook"**, separate:
    - Q/FY, "Issued …" date, about-revenue and "for the quarter ending …";
    - the non-GAAP operating margin, labelled as not compared with GAAP results;
    - a dated note once that quarter has ended.

  Releases with no guidance keep the existing exhibit link.

## What ran

- **`python3 tests/native/check_broadcom_guidance.py /tmp/kea-broadcom-guidance-verified.json`: passed.** It uses root's read-only capture, which isn't committed. Coverage:
  - **Q3 FY2026:** USD 29,591M actual against about USD 29,400M from the June 3 release, a difference of +191M. Both document links are correct.
  - **Q4 FY2026 outlook:** about USD 34.8B for the quarter ending November 1, 2026, at about 66% non-GAAP. It's dated and, as of today, expired.
  - **No comparison when:**
    - the target is one day off;
    - it's the same release;
    - the guidance was published after the quarter ended, or after the selected release;
    - two earlier points conflict;
    - the currency isn't USD;
    - there's no earlier release.
  - **Conflicting copies:** revenue and guidance values, an unverifiable field in either order, and a third agreeing copy. Earnings are kept in every case.
  - **Non-conflicting copies:** a retrieval-only difference, and a copy with no guidance.
  - **Other:** NVIDIA sees none of it, and USD formatting ("USD 29.591B", "+USD 191M").
- **Mutation checks:** making the target match always true failed the check ("exact quarter end only"), and so did disabling the raw-field conflict test. The file was restored and confirmed with `cmp`.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` found zero errors or warnings.
- **Not run:**
  - **Combined suites and simulator:** root's. To check: AVGO → Earnings → Q3 FY2026 shows the comparison and both links; Q2 shows its dated, expired outlook; large text; NVIDIA and TSM are unchanged.
