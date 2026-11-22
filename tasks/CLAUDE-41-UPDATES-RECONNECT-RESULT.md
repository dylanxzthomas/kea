# CLAUDE-41 result: reopen Updates with one explicit action

Actual Claude Opus 5.5, November 22, 2026, included allowance only. Branch `claude/kea-updates-reconnect-41` from `1c363e8`. No credential expansion, token file access, or source or model calls.

Numbering note: `claude/kea-buildout-40` also has a task named CLAUDE-41 (Why and Outlook, owner-draft-v2). That one is separate from this Updates task.

## Change (`App/UpdatesViews.swift`)

**When Updates is disconnected or failed**, its "What changed" section now resolves one action through the pure `UpdatesReconnect.state(...)` (a Foundation block, checked off-device).

**Remembered connection** (the device supports remembering, an origin was read, and the item has no warning):
- The section shows "Remembered server" with the **exact origin** in monospace, then **Reconnect**.
- The tap calls the existing `owner.reconnectRemembered(expectedOrigin:)` with that displayed origin. The store re-reads the Keychain item and refuses a different origin.
- A start failure shows the same sanitized copy as the connection sheet.
- **Other connection options** opens `OwnerConnectionView`.

**Nothing remembered**, unsupported device, or a warning on the remembered item:
- **Connect** opens the verified `OwnerConnectionView` sheet directly. Forget, replace and new session files stay there.
- The store's remembered-item warning is shown above it.

**Failed connection:** the store's existing sanitized `.failed` message is shown with the same recovery action.

**Always available fallbacks:**
- **Browse companies** (list icon) opens the normal Companies tab.
- **Open Private desk**, where saved private research stays readable offline.

**Loading the remembered origin:** on appear, and when the connection drops, Updates calls `owner.loadRememberedConnection()`. That's the same local Keychain read the sheet makes on open: it never connects or sends anything. Connecting only ever starts from the user's tap.

**Unchanged:** the connected and connecting states, the research feed, News, Alerts and the workspace cover.

## Checks actually run

- `tests/native/check_updates_reconnect.py` compiles the production block. **9 passed**, covering:
  - remembered → reconnect to that exact origin;
  - a plain disconnect shows no failure;
  - a failure keeps its sanitized message and offers reconnect;
  - nothing or an empty origin remembered → Connect;
  - a remembered-item warning → Connect plus the warning;
  - unsupported remembering (simulator) → Connect, with no warning;
  - a failure with nothing remembered.
- Debug simulator build and unsigned Release `generic/platform=iOS` build: both succeeded.
- The private-owner suite, including the connection vault checks behind `reconnectRemembered`, and the settings panel lifecycle check: both passed.

## Not verified

- **On screen:** the simulator access request for "Claude38 Kea Combined" appeared and went unanswered.
- **Remembered path on a device:** the simulator can't exercise it, because the device vault is unavailable there by design. It needs a physical iPhone with Remember enabled.
- VoiceOver listening.
