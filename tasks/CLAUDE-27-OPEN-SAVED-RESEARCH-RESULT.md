# CLAUDE-27 result: open any readable saved brief from Settings

November 20, 2026, about 1:20 PM PT. Claude (Opus 5.5, included allowance), on `claude/kea-desk-priorities-27`.

- **Not done:** no paid, source or model calls, and no network requests.
- **Devices and data:** I didn't touch the phone, the dedicated simulator (Fable13 iPhone 17e), the Tailnet, the runtime, credentials or private records.
- **Git:** nothing was pushed or sent.

## Change

`App/OwnerWorkspaceViews.swift` only, in `OwnerSavedList`:

- **Readable rows:** each currently readable saved row is now a button with a chevron. Tapping it opens that exact version in the existing private workspace, over the list: `fullScreenCover` → `OwnerWorkspaceView(start: .draft(symbol:versionID:preferSaved: true))`. This is the same reader and pattern as Today's Continue. Closing the workspace (✕) lands back in Privately saved. As with Continue, Back inside the workspace goes to that company's page.
- **Access guard at the tap:** the tap checks the store's existing guard again (`availableSavedDraft`) before opening. If access ended after the row was drawn, nothing opens.
- **Access guard at the destination:** `OwnerDraftRouteView` is unchanged. It reads the guarded saved copy first. If a version is saved but can't be shown, it displays "Your saved version is unavailable" and never loads a live version, because `loadIfNeeded` refuses any version saved on this device.
- **Unavailable or expired rows:** these stay passive placeholders ("Saved version unavailable"). They show no saved title or text and open nothing.
- **Remove:** swipe Remove and the VoiceOver Remove action stay on both kinds of row.
- **VoiceOver:** readable rows add the hint "Opens this exact saved version of SYMBOL in your private workspace, also when not connected".
- **Helper:** a small `OwnerResearchStore.savedOpening(_:)` helper sits between `BEGIN/END FOUNDATION SAVED OPENING` markers, so the actual production code is compiled into the Foundation check.

## Connected behavior inspected (no semantic change needed)

- **No generation or replacement:** opening a local save starts no generation and no draft request. The route view's saved branch never calls `loadDraft`, and a saved copy always wins over a loaded one.
- **Read markers:** the reader's existing `markReturnRead` path marks a version read only when the currently connected server lists that exact version (version, event and completion time), or has just served it in the foreground. A saved copy opened while connected to a server that doesn't list it, or opened offline, writes no marker. This is the same semantic Continue already uses, so it is preserved.
- **Stored-list reads:** presenting the workspace while connected runs the desk's existing stored-list reads (`loadMissingLists`), exactly as Continue does. These are reads, not generation, and never replace the saved copy that is open.
- **Existing behavior kept:** removing the save from inside the open reader while connected still reloads that version from the server, as it did before this change.

## Verification

| Check | Result |
|---|---|
| `python3 tests/native/check_owner_saved_open.py` (new) | **20** actual-Store checks pass, plus **9** source-structure checks. Authored fixtures and temporary files; see the cases below. |
| Mutation: remove the access guard from `savedOpening` | The check fails at "Expired save neither opens nor exposes its text at the destination". The file was then restored byte for byte. |
| Debug build, generic iOS Simulator, own derived data | **BUILD SUCCEEDED** |
| Release build, generic iOS, unsigned, own derived data | **BUILD SUCCEEDED** |
| Existing `scripts/check_owner_native.py`, `check_owner_question_ux.py`, `check_settings_panel_lifecycle.py`, `check_owner_brief_presentation.py` | See the commit report. |

The new Store check covers:
- Each row opens its own exact version, including an older one that isn't Continue's.
- An unknown version opens nothing.
- No loader request is made while connected or offline.
- No read marker is written for an unverified connected server, or offline.
- Saved bytes are unchanged.
- An expired save neither opens nor exposes its text, stays saved (so the reader shows unavailable rather than requesting), and leaves other saves readable.
- Remove deletes only the chosen save, with no request.

## Not verified

- **On-screen gesture:** not exercised. I created a separate throwaway simulator, `Kea27 Saved Open iPhone 17e` (`D001FBD8-D6E8-467E-97C3-1424E6AF71A8`). I installed this Debug build there and seeded only fictional fixture saves: two readable and one expired. The app launched to onboarding (a `simctl` screenshot only). The simulator tool's access request for that device went unanswered, so no tap reached Settings → Privately saved → row → reader → ✕.
  - **To verify:** grant access to that device and walk Settings → Privately saved. The readable older row should open its own version; the expired row should stay inert; ✕ should return to the list; swipe Remove should still work.
  - **State:** the device is shut down and kept.
- **Physical phone:** not checked, and neither was VoiceOver listening.
- **Live server:** not checked against a real connected server. The marker and no-request behavior rests on the actual Store with authored loaders, plus reading the unchanged route view.

## For GPT integration

- **CI:** add `python3 tests/native/check_owner_saved_open.py` to `.github/workflows/checks.yml` if wanted. It imports `SOURCES` from `scripts/check_owner_native.py` and runs `tests.native.write_owner_fixtures`, so it needs the backend Python environment, like the existing owner checks.
- **No contract change:** no API, contract, backend, persistence-format or store change.

The integration review independently passed the 20 Store checks, the existing private-owner Foundation suite, and an arm64 simulator build after clearing temporary build output. CI runs the focused Store checks. The on-screen gesture remains open.
