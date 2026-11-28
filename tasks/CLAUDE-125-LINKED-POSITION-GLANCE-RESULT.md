# CLAUDE-125 result: company holding glance

Run by Claude Opus 5.5 on included allowance, November 27, 2026, in `/Users/dylanszeto/Projects/kea-claude-position-glance-125` on `claude/kea-linked-position-glance-125` from `5d868a2`. No paid model calls, live account reads, simulator runs, deployment or merge.

## What changed (`App/PortfolioPositions.swift` only)

`CompanyPositionContext.linkedGlance(_:previous:directory:)` builds `LinkedGlance` from the receipt the owner store already holds. It reuses `brokerageRead` (retained dated holdings) and `linked` (exact issuer, share class and venue matching). It makes no new request, quote read or persistence.

The **Your positions** entry on a company now shows:

- **One account:** the signed share quantity and account name, e.g. "-2.5 shares · Example account A".
- **Several accounts:** a combined quantity, e.g. "15 shares across 2 brokerage accounts". It adds "net" only when long and short positions both appear.
- **Confirmed empty read:** "No linked position in 1 brokerage account".
- **Gaps:** an account whose holdings weren't read, or that reports positions Kea can't identify, counts as incomplete. The entry then says "Not found in the brokerage accounts Kea could read" plus "Holdings check incomplete for 1 of 2 brokerage accounts". It never implies absence or a complete total.
- **Dated holdings:** retained or needs-reconnect holdings are labelled "Last reported holdings" or "Includes last reported holdings".

Manual-holding lines stay as before and appear alongside linked lines. "Shares and cost by account" now shows only when Kea has neither.

When the glance is suppressed:

- **No receipt:** it is suppressed in sample mode, after brokerage access is rejected, when disconnected, and before any read this session. Those paths either clear the store's receipt or are gated in the entry.
- **Removed account:** it drops out via the existing `LinkedPortfolioLastReported.update`.
- **Switching issuer:** the glance is recomputed from the new company's context on every render. No linked state is cached in the view.

After the detail sheet is dismissed, the manual file is now reread on a detached task instead of on the main thread. The same applies to the appearance refresh. The initial read in the view's state is unchanged.

The detail route, `CompanyPositionsSheet`, row styling and `.privacySensitive()` treatment are unchanged.

## Checks actually run

- `python3 tests/native/check_company_position_glance.py` (new, fictional, offline) passed. It covers:
  - GOOG vs GOOGL share-class identity and Apple across one and several accounts
  - net wording and locale formatting
  - a confirmed empty account and a removed account whose old lots don't return
  - a partial read that retains only the matching class's lots
  - unreadable, unsupported and needs-reconnect coverage
  - unavailable, not-configured and absent (rejected or sample) reads
  - a same-ticker other issuer and a same-issuer other venue
- A mutation run that dropped the retained-snapshot label failed the new check as expected. The file was then restored.
- `python3 tests/native/check_portfolio_positions.py` passed.
- `xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios17.0-simulator` over `App/*.swift` reported no errors.

## Not run

- No simulator or device check, per the task: Codex owns the shared simulator, and the disk had about 0.6–0.9 GB free. The entry's on-screen layout and Dynamic Type wrapping are unverified.
