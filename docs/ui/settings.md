# Settings

**Status:** current as of December 10, 2026.

**Code:**
- `App/SettingsViews.swift`
- `App/SupportHelpView.swift`
- `App/FeedbackViews.swift`

Settings is a tab. It can also open as a side panel from the right edge, in which case a pinned **‹ Back** returns to where you were. VoiceOver hint: "Closes Settings and returns to where you were."

## Layout, top to bottom

1. **"Settings"** in display 34 Light.
2. **Identity card** on the fluid field:
   - the user's name;
   - two mode tiles, **Portfolio** (linked or not) and **Analyst**.
3. **Account:**
   - **Sign out**.
   - **Delete my account** opens an alert. The alert says what will be deleted and that this can't be undone, and offers Cancel or Delete. Deleting signs out and returns to onboarding.
4. **Invite card:**
   - the user's code;
   - a share button (`ShareLink`), which logs `share_invite`.
5. **Analyst:**
   - Owner only: budget left, cost per run, and calls on the desk.
   - **Meet Kea**: replays the introduction.
   - **Clear conversation**: asks for confirmation first.
6. **Research source:** the reader server address. This is for development and sample setups.
7. **Owner:** the private connection: connect, reconnect, forget. Shown when it applies.
8. **Appearance:** `TextTabs` with **Dark** (the default), **Light** and **Match system**. The change applies immediately.
9. **Support:**
   - **Report a problem** and **Suggest an idea** open the feedback sheet. Shaking the device opens it too.
   - Filing notification settings.
10. **Help:** includes the private desk entry for the owner.
11. **Privacy:**
    - plain-language data notes;
    - an **analytics toggle**, tinted with the focus colour;
    - **Remove recorded balances**, which asks for confirmation inline.
12. **Reading data:**
    - **Review**;
    - **Export**, which opens a file exporter;
    - **Reset**, which asks for confirmation in an alert.
13. **Developer** section, in debug builds only.
14. **Version footer.**

## Row spec

- Rows are 52 pt tall.
- Each row has a 30 pt raised icon tile on the left and a hairline divider below.
- Groups sit on cards with an 18 pt radius and a hairline stroke at 60%.
- At accessibility sizes the row content stacks vertically.

## Feedback sheet

- A screenshot is captured before the sheet appears and shown as a thumbnail. It can be removed.
- **Kind:** Bug, Idea, Other.
- A text field, then **Send**.
- If the device is offline or signed out, the report is queued and the sheet says so.
- Sending logs `feedback_submitted`.

## Intended versus actual

| Intended (Dec 3) | Status |
|---|---|
| A Kea-specific Settings redesign | Partly done: identity card and Kea styling are in, but the list is long and mixes owner and developer tools with member settings. Next pass: hide owner and developer groups for members |
