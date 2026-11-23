# CLAUDE-56 result · Company thesis notebook

Actual Claude Opus 5.5 run in the Claude Code desktop app, November 23 2026, on included allowance. Worktree `/Users/dylanszeto/Projects/kea-claude-price-alerts-56`, branch `claude/kea-price-alerts-56` (base `eb44704`). The integration branch `gpt/product-focus-08` (`7dd2d77`, price alerts and build 11) was read for route seams and local-storage patterns but not merged. Nothing used an API key, a broker, orders, model jobs or network requests.

## Files

- `App/CompanyNotebookViews.swift` (new). The Foundation model and store, plus the SwiftUI views under `#if os(iOS)`.
- `tests/native/company_notebook_check.swift` (new). A focused Foundation check.
- `tasks/CLAUDE-56-NOTEBOOK-RESULT.md` (this report).

No other owned or shared file was changed: no backend, contract, KeaApp route, project file or canonical doc.

## What it does

- **Identity.** `CompanyNoteIdentity` is the exact ticker plus the zero-padded ten-digit SEC CIK. GOOG and GOOGL notes never merge. A company page lists the other ticker's notes under "Same issuer, other tickers", and they stay with the ticker they were written for. A ticker reused by a different issuer never inherits notes. Followed tickers without a CIK can't take notes, and the page says why. Stored identities must already be canonical, so a file is never silently re-keyed.
- **Note content.** Each note has:
  - a short thesis (600 characters at most)
  - up to 12 evidence links, each with an optional name
  - up to 12 decision criteria
  - up to 12 open questions
  - creation time and most recent edit time
  - the company name at the time of writing, for offline reading
- **Edit time.** A save with no changes keeps the earlier edit time. A note can't move to another ticker or issuer.
- **Source links.** Links must be original `https://` addresses: no `http`, `javascript:`, `file:` or scheme-less input, no embedded credentials, no whitespace or control characters, and a dotted host with a valid port. Addresses are stored exactly as entered, trimmed only. The detail view shows the full address under the link name and opens it in the browser only when tapped. The app never fetches it.
- **Storage.** JSON lives in Application Support/Research via the existing `ResearchFileStore`, which writes atomically with file protection. There are two files:
  - `company-notebook.json` for personal notes
  - `company-notebook-sample.json` for the sample-mode notebook

  Each file records its kind. A file of the wrong kind is refused and left byte-identical, and writes stay blocked until an explicit `eraseAll()`. Corrupt or invalid files are moved aside by the existing unreadable-copy rule and never overwritten. Notes never touch `reading-state.json` or the saved Kea briefs. The detail view labels each note "Your note · not a Kea brief".
- **Views.**
  - `CompanyNotebookView(symbol:)` is the company page: header, New note, exact notes newest first, then same-issuer notes.
  - `CompanyNotebookIndexView()` lists every note newest edit first. Search covers ticker, CIK, company name, note text and source addresses. A "New note for a followed company" menu sits at the top.
  - The note detail view has Edit, a confirmed Delete and "Open <ticker> research".
  - The editor shows errors inline next to each link row.

## Checks run

```sh
xcrun swiftc -swift-version 5 -parse-as-library App/ResearchModels.swift App/ResearchAPI.swift App/ResearchPersistence.swift App/CompanyNotebookViews.swift tests/native/company_notebook_check.swift -o /tmp/company_notebook_check
/tmp/company_notebook_check
```

- **Foundation check.** Passed with 76 assertions. It covers identity canonicalization and rejection, separation across GOOG/GOOGL aliases and reused tickers, accepted and rejected source links, draft trimming and limits, persistence across a simulated relaunch, edit-time semantics, search order, removal, separation of sample and personal notes in both directions, refusal of a wrong-kind file, and preservation of corrupt and tampered files. It uses a temporary directory only.
- **Integration branch.** The same check also passed when compiled against the Foundation sources of `gpt/product-focus-08`.
- **Mutations.** Four deliberate mutations were each caught by the check:
  - issuer-only matching
  - ignoring the file kind
  - allowing credentials
  - allowing non-https
- **iOS typecheck.** `swiftc -typecheck` with the iOS 17 simulator SDK passed over all of `App/*.swift`, on this branch and on a scratch copy of `gpt/product-focus-08` with this file added. Neither produced errors or warnings in the notebook file.

- **Simulator build.** A generic iOS Simulator Debug `xcodebuild` (arm64, unsigned) of a scratch copy of `gpt/product-focus-08` succeeded, with this file and the three route edits below applied. It built with no notebook warnings.

### What was not verified

- **UI taps.** I wrote a UI test in that scratch copy: create a GOOG note, reject an `http` link, save, relaunch, find the note in Saved, search, and check how GOOGL shows the GOOG note. It did not run. The simulator-control tool's access request was unanswered. The UI-test `build-for-testing` then failed with "No space left on device", because free disk fell from about 980 MB to about 150 MB while my simulator was booted.
- **Cleanup.** I stopped, shut the simulator down and deleted the scratch build. Free space returned to about 670 MB.
- **What is unproven.** No screenshot or real tap exists for these views. Relaunch persistence and alias identity are proven only by the Foundation check.

## Integration surface (for the integration owner)

These are the exact edits used in the scratch build. They were not committed here, because these files belong to the integration owner.

```swift
// App/KeaApp.swift — Route
case companyNotebook(symbol: String)
case notebook
// destination switch
case .companyNotebook(let symbol): CompanyNotebookView(symbol: symbol)
case .notebook: CompanyNotebookIndexView()

// App/CompanyViews.swift — CompanyHub, after the price-alerts button
Button("\(company.symbol) notes") {
    router.push(.companyNotebook(symbol: company.symbol), in: originTab)
}.buttonStyle(SecondaryButtonStyle())

// App/SavedViews.swift — first Section, after Private research
Button { router.push(.notebook, in: .saved) } label: {
    Text("Company notes").font(.headline).foregroundStyle(Palette.ink).frame(minHeight: 44, alignment: .leading)
}.accessibilityIdentifier("saved.notebook")
```

After those edits, regenerate the Xcode project with `python3 scripts/generate_project.py`, which picks up `App/*.swift`. Add the check command above to `tests/native/README.md` and CI if wanted.

There are no environment object or `KeaApp` changes. The views use `CompanyNotebookStore.shared(sample:)`, two main-actor singletons, so the Research and Saved routes share one in-memory copy per notebook.

## Open decisions and limits

- **Local data reset.** The existing reset (`ResearchFileStore.isManagedReadingName`) does not include the notebook files, and this lane did not edit that file. If Settings → reset should also clear notes, call `CompanyNotebookStore.personal.eraseAll()` and `CompanyNotebookStore.sample.eraseAll()` from the reset action, or add the two names to the managed list. The privacy data map should then list them.
- **Followable companies.** Notes are written from the directory the current mode uses (sample, public, or the connected owner list), resolved by symbol. A followed ticker with no CIK can't take notes.
- **Export.** No iCloud sync, sharing, export or backup beyond the device's normal app-container backup.
- **Not verified.** Physical-device runs, VoiceOver and large-text layouts, and the system browser hand-off after tapping a link.
