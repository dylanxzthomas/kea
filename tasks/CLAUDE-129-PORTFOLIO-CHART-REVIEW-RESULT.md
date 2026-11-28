# CLAUDE-129 result: portfolio chart delay review

Run by Claude Opus 5.5 on included allowance, November 28, 2026, in `/Users/dylanszeto/Projects/kea-claude-portfolio-chart-review-129` on `claude/kea-portfolio-chart-review-129`. Head before review was `51fe619` (task prep on `3c87fa4`). No paid model calls, live account or private file reads, simulator, release or network reads.

**Outcome: review only, no app change.** The measured repeat work on the chart's scrub path is small. The remaining candidates need either device profiling or a change to the protected journal reads that doesn't fit this window.

## Measured: Foundation work repeated per scrub step

Each scrub step sets `selection.picked`, which re-renders `CombinedBrokerageHistoryView.series`. That re-render repeats this work:

- **In `series`:** it rebuilds the visible samples with `ValueHistoryRange.samples` over every point in the group, finds the picked sample, and computes `change(from:)`.
- **In `ValueHistoryChart.body`:** it builds `ValueHistoryRange.utc` (a new `Calendar`), runs `ValueHistorySample.nearestIndex` (a binary search), makes a linear pass for `verticalDomain`, and makes a linear marker filter in `pointMarks`.

I timed exactly these calls in a scratch harness. It extracted the Foundation-only `ValueHistorySample` and `ValueHistoryRange` from `App/BrokerageValueHistory.swift` and compiled them with the owner sources under `swiftc -O -wmo` on this Mac. The input was fictional daily balances with cents. I averaged 500 scrub steps.

| Fictional history | Range (visible samples) | Per scrub step |
|---|---|---|
| 400 days | 1M (32) | 0.045 ms |
| 400 days | 1Y (366) | 0.085 ms |
| 2,000 days | 1M (32) | 0.198 ms |
| 2,000 days | 1Y (366) | 0.248 ms |

At 1–2% of a 16.7 ms frame, even at about five and a half years of daily points, this isn't the remaining lag. Caching it would add state that must stay in step with source, currency group, range and the latest brokerage point, for well under a millisecond. So I didn't change it.

The same timing caveat applies as in CLAUDE-126 to CLAUDE-128: optimized macOS numbers understate iPhone Debug builds, so treat them as relative. Swift Charts' own layout and drawing per scrub step (`LinePlot`/`LineMark`, the point marks and axes) can't be measured off-device. It is the likelier cost and needs Instruments on the iPhone.

## Showing and switching sources

Switching between brokerage estimates, recorded balances and statement closes reads already prepared state:

- `history(for:)` returns `state?.chartableHistory` or `currentLocalHistories`.
- The local histories, provider read, combination and snapshot are prepared in detached tasks (`readLocalHistories`, `readProviderHistory`).

I found no file decode or receipt validation in those bodies, and the earlier 6df66e2 and 0a1e2b7 work isn't repeated here.

## Found, not measured or changed

Two subviews read the protected balance journal synchronously on the main thread in `load()`:

- `RecordedBrokerageBalancesView.load()` at `App/BrokerageValueHistory.swift:1945`
- `StatementBalancesView.load()` at `App/BrokerageValueHistory.swift:2155`

Both run on appear, and the statements view also runs on the `statementsChanged` notification. Neither is on the chart scrub path, and each decodes one small scope file. Neither was timed, because timing them needs fictional journal files laid out as the protected store expects, and there wasn't time to set that up safely. Moving these reads off the main thread must stay coordinated with the journal's writes, as the task requires. That's a follow-up to measure first, not a change to make blind.

## Checks actually run

- The scratch timing harness above (fictional data only), compiled and run once. The harness lives in the session scratchpad and its binary was deleted. Nothing was added to `tests/native`, because no app code changed.
- No app typecheck or existing checks were needed, because `App/` is unchanged.

## Still needs device verification

- An Instruments Time Profiler or hitch trace while scrubbing the combined chart at 1Y and the longest available range, with recorded and statement sources.
- First open of the recorded and statement balance lists, to size the two `load()` reads.
