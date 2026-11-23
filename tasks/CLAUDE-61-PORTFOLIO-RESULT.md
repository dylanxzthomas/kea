# CLAUDE-61 result · Add a stock to a portfolio from its company page

This was an actual Claude Opus 5.5 run in the Claude Code desktop app on November 23 2026. It used included allowance only.

- **Branch:** new branch `claude/kea-portfolio-from-company-61`, created at Codex's stable commit `48e423c`, in the worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`.
- **Earlier branch untouched:** `claude/kea-screen-cash-flow-60` (`7ddd442`).
- **Not edited:** `App/CompanyViews.swift`, `App/KeaApp.swift`, the project file and the backend.
- **Not used:** accounts, brokerage, providers, quotes, network, paid calls, simulator or `xcodebuild`.

## Files

- **`App/PortfolioPositions.swift`:** the Foundation parts, the entry parameter, and an editor placement mode that reuses `PositionEditor`, `PositionBook` and `portfolio-positions.json`.
- **`tests/native/portfolio_positions_check.swift`:** the existing check, plus a new `verifyQuickAdd` regression.
- **`tasks/CLAUDE-61-PORTFOLIO-RESULT.md`:** this report.

## Integration seam (for Codex)

```swift
PortfolioPositionsView(addingCompany: company) { ticker in … }   // company: the exact ResearchCompany on the page
```

- `addingCompany` defaults to `nil`. The existing `PortfolioPositionsView { ticker in … }` call in `CompanyViews.swift` compiles unchanged and behaves as before.
- Present it as the existing Portfolio sheet with the page's `ResearchCompany`, meaning both the symbol and the 10-digit CIK. Do not pass a symbol alone.
- The view needs the same `ResearchStore` environment object as today. No router or project change is needed beyond the entry point.

## Behavior

### Opening the entry

- **When it opens:** once, on appear. It switches to "My positions" and never to the sample.
- **Authorization:** `PositionQuickAdd.check` authorizes the company against `store.companies`, the current authorized directory. The ticker must be an exact uppercase match, and the listed SEC issuer CIK must equal the page's CIK, which must be 10 digits and nonzero.
- **Alias tickers:** GOOG and GOOGL share an issuer but are never substituted for each other.
- **On failure:** the editor doesn't open, and a message says nothing was opened or saved.
- **Unreadable saved positions:** the existing "couldn't read the saved positions" state is shown instead, and nothing can be written.

### Editor (placement mode of the existing `PositionEditor`)

- **Stock:** fixed and shown with its SEC issuer CIK. There is no stock picker, so a directory refresh can't swap it.
- **Portfolio:** the reader chooses any named local portfolio. The default is the active one, and choosing doesn't write or change the active portfolio.
- **Fields:** shares, average cost and cost currency start blank (currency defaults to USD). Nothing comes from quotes.
- **Stock already in the chosen portfolio:**
  - A section identifies the saved position: shares, average cost and cost basis.
  - The fields stay hidden and Save is disabled until the reader taps "Edit this position", which loads the saved values.
  - Choosing another portfolio after that clears the loaded values.
- **Cancel:** dismisses with no write. Opening and reading never write.

### Saving

- **Re-checks before writing:**
  - The connection key (mode and server) must be unchanged.
  - The directory must still list the same ticker and CIK.
  - If either fails, nothing is written and the editor explains why, so a different connection can't retarget the save.
- **`PositionBook.record(_:in:replacing:)`:** writes once, atomically, with the existing revision check.
  - It writes only to the chosen portfolio and makes that portfolio active, so the reader sees the result.
  - Other positions and portfolios are kept.
  - If the stock exists in two portfolios, each keeps its own position.
  - `replacing` must equal exactly what is saved for that ticker: `nil` for a new holding, or the position the reader chose to edit. Otherwise the write fails with `changed` and nothing is written.
- **After saving:**
  - The editor closes, and the active portfolio shows the row.
  - A line states what was recorded, for example "Added AAPL in Long term: 1.5 shares at USD 180.25 average cost, USD 270.375 cost basis."
- **Storage errors:** behavior is the same as today. Unreadable data stays untouched. A stale revision or another window's write gives `changed`. The parent shows "Reload portfolios", and the editor says nothing was saved.
- **Sample:** quick-add never reads or writes the sample positions. The sample toggle still works as before.

## Checks run

### Commands

From the worktree root:

```sh
xcrun swiftc -parse-as-library App/ResearchModels.swift App/ResearchPersistence.swift App/ResearchAPI.swift App/PortfolioPositions.swift tests/native/portfolio_positions_check.swift -o "$SCRATCH/check" && "$SCRATCH/check"
xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" App/*.swift
```

The first command uses the same compile set as `tests/native/check_portfolio_positions.py`.

### Results

- **Portfolio check:** passed. The existing migration, separate-portfolio, stale-write, unreadable-data, valuation and CSV sections are unchanged. The new quick-add section covers:
  - exact ticker and CIK authorization, including lowercase, unknown, unpadded and other-issuer CIKs, formula-like tickers, and GOOG vs GOOGL
  - connection change (server and mode) and directory change (removed or reissued)
  - a cancel with no write (byte-identical file and unchanged active portfolio)
  - recording into a non-active portfolio
  - the same symbol in two portfolios
  - refusing a silent replacement, then an explicit edit
  - a stale expected position, a stale book after another window's write, a cross-ticker replace, a missing portfolio and zero shares, each leaving the file untouched
  - unreadable data never overwritten
  - sample holdings unchanged
- **iOS 17 simulator typecheck:** all `App/*.swift` at `48e423c` plus this change passed with 0 errors and no warnings in `PortfolioPositions.swift`. This includes the existing `CompanyViews.swift` call site.
- **Mutations:** I applied ten deliberate mutations, and the check caught nine of them:
  - ignore the CIK
  - ignore the connection
  - skip the directory re-check
  - silent replace
  - write the active portfolio instead of the chosen one
  - drop other positions
  - keep the previous active portfolio
  - allow a cross-ticker replace
  - drop the uppercase ticker rule

  The tenth, case-insensitive ticker lookup, survived, but it is equivalent: the uppercase ticker rule already rejects lowercase input. Dropping that rule, alone or together with the case-insensitive lookup, is caught.

## Gaps and not verified

- **No device run:** no simulator UI, real taps, VoiceOver, large-text or keyboard check of the placement editor, and no end-to-end run from a company page. The entry point and router are Codex's.
- **Connection scope:** the connection key covers `ResearchStore` mode and server. It does not cover the private owner-desk session. The directory the portfolio uses is `store.companies`, which is the same as today's Add position.
- **Directory loading:** if a live directory is still loading, authorization uses the list currently in `store.companies` (bundled or previous), the same list the existing Add position uses.
- **Currency default:** the cost currency defaults to USD, as in the existing editor. It is not inferred from the issuer.
- **CI:** the check isn't run in CI from this branch. `tests/native/check_portfolio_positions.py` already runs this test file, and its compile set didn't change.
