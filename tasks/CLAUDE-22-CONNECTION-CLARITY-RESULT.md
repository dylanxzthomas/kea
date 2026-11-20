# CLAUDE-22 result: connection clarity, cited-source order, phone quickstart

Branch `claude/noon-connection-22`, worktree `/Users/dylanszeto/Projects/investment-research-claude-connection-22`, base `ceee37b`. Done 10:41–10:50 AM PT, November 20, 2026, by Claude (Opus 5.5, included allowance).

- No paid call, no gestures, and no install or relaunch on the dedicated device.
- No credential, Keychain, cache or app-container reads.

## Changes

### 1. `App/OwnerWorkspaceViews.swift`, `OwnerConnectionView` only

Three footers now depend on `owner.canRememberConnection`. Where Remember is available (physical iPhone), the wording is unchanged. Where it isn't (simulator), each footer describes a memory-only connection:

| Section | Without Remember |
|---|---|
| Connect with a session file | "…The file is not copied. On this device the connection is kept in memory only: after the app restarts, choose the file again." (was "Remembering its verified connection is optional.") |
| Session token | "Kept in memory only on this device; after the app restarts, connect again. …" (was "Memory-only unless you explicitly choose Remember above. …", referring to a control that isn't shown) |
| Review HTTPS server | "…This connection is kept in memory only on this device." (was "Remember applies only after this exact connection is verified.") |

Unchanged:
- The Remember section, the remembered-connection section and the `rememberedConnectionWarning` section with its Forget button. Real read/removal failures on a physical device still show.
- Connect buttons, their order and the primary "Choose session file" action.
- No store, API, model or permission change, and no Keychain query or delete.

### 2. `App/OwnerQuestionViews.swift`, `OwnerAnswerPresentation.sourceRoutes` only

For an answered result, the cited-source list now follows **this draft's own source order**, which is the order E1, E2, E3… are assigned in (`OwnerDraft.evidenceLabels`). It no longer follows citation order (the observed E2, E1, E3). Only sources the answer cites are listed, matched by exact UTF-8 id, and ids are never sorted.

Unchanged:
- Each route's quotations: exact citation and source-version match, deduplicated by bytes.
- Insufficient-evidence recovery: every draft source, no invented quotes.
- The other-version guard.
- Copy permission and access checks.

### 3. `docs/PHONE-QUICKSTART.md` (new)

- **Roles:** the iPhone app, the Mac server and Tailscale as a temporary private link.
- **Current state:** signed `603a58f` is on the phone and reportedly opens. Mac Tailscale 1.104.7 is at permissions/login. No HTTPS origin or phone-to-server flow is verified.
- **Connecting:** the steps once a session file exists. The file holds only the app session, never the OpenAI key.
- **The GOOG loop:** interpretation → E-source → Done → optional Ask → Save/Continue.
- **Costs:** free reading and Check SEC filings are kept apart from paid Ask and Create. The existing $20 total ceiling is not a new allowance.
- **Labels:** everything stays unreviewed.
- **Not invented:** no hostname, address, token, account, completed connection or portfolio.

## Tests

`tests/native/owner_question_ux_check.swift` is the Swift body that `tests/native/check_owner_question_ux.py` compiles and runs. The regression went into that body; the `.py` runner is unchanged.

- **One existing case updated.** It had asserted citation order (`[third, first]`), which is the behavior this task replaces. It now asserts draft order (`[first, third]`) with the same quotations. The other existing cases are unchanged.
- **One new multi-source regression.** It reorders the authored draft so the highest opaque id is E1, and has an answer cite all three sources in E3, E2, E1 order. It asserts that the routes come out E1, E2, E3 (neither citation order nor sorted-id order), each with exactly its own unchanged quotation.

## Checks (none is a UI pass)

| Check | Result |
|---|---|
| `python3 tests/native/check_owner_question_ux.py` | PASS, 21 checks |
| `python3 scripts/check_owner_native.py` | all 14 runners PASS |
| Generic Debug simulator build, Xcode 27.0, my own derived data | BUILD SUCCEEDED, no Swift warnings |

The new footers and the list order have not been seen on a device. Root's next combined install and a free UI pass will show them.

## Read-only review: first-use and help text, accessibility gaps (10:50 AM)

These come from reading source only. No UI was run, and no files outside my scope were edited.

1. **Help doesn't lead to private saves.** In Help & support (`SupportHelpView.swift`), the primary "Saved research" button opens the public Saved tab. Private saves are not there: they live under Continue on the desk and Settings › Privately saved versions. Settings itself says they "stay out of Today's feed, Saved". A real-company user who looks for a private save through Help lands on the wrong list, and none of the six help answers mentions the private desk, Ask, Create, Continue, or reconnecting after a restart.
2. **"Connect research" vs "Private desk" on onboarding** (`OnboardingViews.swift`). "Connect research" sits next to "Choose companies" and connects the separate public feed. The real-company path, "Private desk", is the last row, under the line "Fictional examples. No account or connection needed." A first-time real user is likely to tap "Connect research" expecting their own companies.
3. **Help's date answer is outdated for private sources.** It says "Published is the source's publication date". Private evidence sheets show a filing calendar date in the title and a zoned publication instant, and the sheet has its own caption explaining the difference; Help doesn't match it.
4. **Create has no separate confirmation** (`OwnerResearchJobViews.swift`), as reported in task 20. Expanding "Research this filing" shows the allowance note, and then one tap starts a paid job. It does have an accessibility hint saying so. Ask has the same single-tap design, but its "Explain this brief" starter only fills the field, and its hint says so.
5. **Accessibility still unverified:**
   - VoiceOver has not been listened to on the desk, reader, ask sheet or connection sheet.
   - The answer view at accessibility size 2 was seen only in a synthetic harness (task 20), never on real data.
   - Reduce Motion has not been tested live.
   - The new connection footers have not been seen at large sizes; they are standard Form footers and should wrap.

If Root agrees, the smallest fixes in files I don't own:
- **Help:** add one "Private desk" answer covering Continue, Settings › Privately saved, reconnecting after a restart, and free versus paid actions. Point it at the private desk rather than only Saved.
- **Onboarding:** rename "Connect research" to say it connects the public feed, or move "Private desk" above it.
