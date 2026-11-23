# CLAUDE-63 result · Find saved research without a connection

This was an actual Claude Opus 5.5 run in the Claude Code desktop app on November 23 2026, using included allowance only.

- **Branch:** new branch `claude/kea-saved-research-search-63`, created at `84f1168` in the worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`. `claude/kea-filing-alert-delivery-62` (`29c480a`) is untouched.
- **Not used:** simulator, `xcodebuild`, network, providers, paid calls, and app target or project edits.

## Files

- **`App/SavedResearchSearch.swift`** (new): a Foundation-only matcher.
- **`App/SavedViews.swift`:** the search field, results and private result row. The public row is extracted into `publicRow(_:)` so the normal list and search share it.
- **`App/OwnerWorkspaceViews.swift`** (`OwnerSavedList` only): the exact private opening is now `OwnerSavedList.start(_:in:)`. The list and Saved search both use it, and it is unchanged otherwise. The `FOUNDATION SAVED OPENING` block was not edited.
- **`tests/native/saved_research_search_check.swift`** (new).
- **`tasks/CLAUDE-63-SAVED-SEARCH-RESULT.md`:** this report.

## Behavior

### Search field

- The Saved tab has `.searchable` with the prompt "Ticker, company or saved title".
- Autocorrection and auto-capitalization are off.
- The query is `@State` only: never stored, sent or used to connect.

### Pinned links

The "Private research" and "Company notes" links stay at the top while searching.

### What is searched

Only what each row may already show:

- **Public and sample saves:** ticker, company name and title.
- **Private saves the access guard allows** (`owner.availableSavedDraft`): ticker, saved company name and saved title.
- **Private saves the guard withholds** (expired or unreadable access): ticker and the **public directory** name for that ticker only. The saved title and the saved company name are never matched or shown.

### Matching

- Matching is case-, accent- and width-insensitive.
- Every query word must begin a word of the ticker, company or shown title, so "semi" finds Semiconductor but "idia" doesn't find NVIDIA.
- Results are ordered as follows:
  1. an exact ticker
  2. then a ticker or company match
  3. then title-only matches
  4. newest save first within each group, with undated saves last

### Results

- **Private results come first**, under "Private · N". Each row carries a lock and the label "Private research · review not verified" (VoiceOver: "Private research. …"). An available row opens with the same rule as Privately saved, re-checked at the tap, into `OwnerWorkspaceView` with `.draft(symbol:versionID:preferSaved: true)`. That reads this device's copy, with no request or reconnect.
- **Unavailable private results** show "Saved version unavailable" and open nothing. Removal and Remove-all stay in Private research, unchanged.
- **Public and sample results** use the existing `SavedRow`, which keeps the coverage and sample badges and the "different version" note. They keep the swipe Remove and context menu, and the undo bar works during a search.

### Empty states

- **No search:** the existing "No public or sample saves" state with "Find something to read" is unchanged.
- **No matching results:** shows "No saved research matches “…”", one line on what is searched, and a **Clear search** button (`saved.search.clear`).

## Checks run

### Commands

From the worktree root:

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/SavedResearchSearch.swift tests/native/saved_research_search_check.swift -o "$SCRATCH/check" && "$SCRATCH/check"
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

### Results

- **Foundation check:** passed, 24 assertions. It covers:
  - folding
  - public, sample and private kinds and distinct ids
  - exact ticker vs prefix (GOOG vs GOOGL), class tickers (BRK.B)
  - word-prefix only
  - company AND matching
  - directory name for an unavailable private save
  - the withheld saved title and company never matched
  - title ranking below identity
  - newest-first and undated-last ordering
  - sample kind preserved
- **iOS 17 simulator typecheck:** all `App/*.swift` passed with 0 errors, and no warnings in the three changed app files.
- **Mutations:** 10 deliberate mutations, all caught:
  - withheld title kept
  - saved company used when unavailable
  - substring matching
  - any-word matching
  - no exact-ticker rank
  - title ranked as identity
  - oldest first
  - shared public/private ids
  - no folding
  - sample labeled as public

## Simulator walkthrough (route and data)

### Route

- Saved tab (`router.show(.saved)`, root `SavedView`).
- Pull down for the search field on the large-title list.

Accessibility identifiers:

- `saved.privateResearch`
- `saved.notebook`
- `saved.search.clear`
- `saved.search.private.<SYMBOL>`

### Public and sample data

1. In Sample mode, bookmark two sample briefs from Today, for example NVDA "Revenue grew 12%. Operating margin fell three points." (id `sample:NVDA:margin-v1`) and TSM "A bigger capital plan, without a timeline" (`sample:TSM:capacity-v1`).
2. Then search for each of these and check the expected result:

| Search | Expected |
|---|---|
| `nvda` | Only the NVDA row, with its sample badge |
| `taiwan semi` | The TSM row |
| `margin` | The NVDA row, matched by title |
| `zzz` | The empty state, then **Clear search** restores the full list |

3. Swipe Remove on a result, then tap Undo in the bar.

### Private data

1. While connected, save one private version from the private desk, for example AAPL.
2. Disconnect or turn on airplane mode.
3. Search `aapl` or a word from its saved title. The lock row appears under "Private · 1".
4. Tap it. The exact saved version opens in the private workspace with no connection, and closing it returns to Saved.

### Unavailable private save

Use a private save whose source access has expired, so Privately saved shows "Saved version unavailable".

- Searching its ticker or the directory company name shows the lock row "Saved version unavailable". It isn't tappable.
- Searching a word from its saved title finds nothing.

## Gaps and not verified

- **No device run:** no simulator UI, taps, VoiceOver, large text or keyboard check. In particular, these are unverified:
  - search field placement with the large title
  - the undo bar while the keyboard is up
  - the full-screen private reader presented from the Saved tab rather than from Privately saved
- **Private reader on an older OS:** private search results open the reader from `SavedView`, the same as other tabs already do with `OwnerWorkspaceView`, but that path hasn't been checked on iOS 17.
- **Not searched:** private search does not search summary or body text, and public search doesn't either. Only the ticker, company and title are matched, as asked.
- **CI:** not wired into CI.
