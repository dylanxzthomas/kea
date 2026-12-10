# Kea on iPhone

> **Stale (December 10, 2026).** The private desk and linked accounts moved; see [settings](ui/settings.md) and [portfolio](ui/portfolio.md). Status of every doc: [docs index](README.md).

Open **Portfolio → Linked accounts** to see your brokerage accounts. See [build status](BUILD-STATUS.md) for the current iPhone installation.

## The three pieces

| Piece | What it is | Where it runs |
|---|---|---|
| **Kea app** | Your linked accounts, holdings, filings and research. | Your iPhone |
| **Kea server** | Keeps your brokerage link and serves account data, filings and research. | Your Mac |
| **Tailscale** | The private connection between the phone and the Mac. | Mac and iPhone |

## Restore your linked accounts

The brokerage link lives on your Mac. **This iPhone is disconnected** means the phone needs to restore its private Kea connection before it can read that link. Turn on **Tailscale** on your iPhone and keep the Mac running.

1. In Kea, open **Portfolio → Linked accounts**. If you see **Reconnect linked accounts**, tap it to load your portfolio.
2. If you see **Restore linked accounts**, open it and choose **Research connection.json** from Files. On build 81, tap **Connect Kea → Choose session file** instead. If you received the file in Tailscale, save it to Files first.
3. Check that the displayed address is your Mac’s private server. Opt in to **Remember connection on this iPhone** if you want one-tap access next time. On build 81, turn on **Remember new connection on this iPhone** before choosing the file.
4. Tap **Connect and show my portfolio**, or **Connect** on build 81. Kea returns to the linked accounts after it verifies the connection.

Keep the file private. It grants access to your Kea server and is separate from your Robinhood sign-in.

## A useful five-minute loop

1. **Open GOOG** from the Private desk.
2. **Read the possible interpretation first.** It is AI-written and labeled "not a forecast". The E1 and E2 chips under it are the sources it rests on.
3. **Tap a source chip (E1).** The evidence sheet shows the exact passage from the SEC filing, with when it was published and retrieved. Tap **Done**; you return to the same place.
4. **Optional Ask.** Tap **Ask** in the top bar, or scroll to *Ask about this brief* and tap **Ask a question**. **Explain this brief** fills in a question. Tap **Ask** in that panel to submit one paid request about the open version and get an answer with source citations.
5. **Save it** (box icon, top right). The next time you open the app, **Continue** takes you back to that version, even without a connection.

## Research and financials

1. Open **Updates → Check SEC filings**. Tap a filing to open the original or the exact brief linked to it.
2. Open **Companies**, choose a ticker, then tap **Financials**. Switch between annual and quarterly figures. Tap a figure to open the filing in Kea.
3. On TSM, choose **Quarterly → Revenue → Load reported quarter** for the filed comparison. Anthropic’s Financials opens its audited annual revenue from the final prospectus.
4. Use **Switch company** to move through your priorities. **Saved → Private research** opens your exact saved versions, and **Today → Continue** reopens the last one you saved.

## What costs money and what doesn't

- Reading briefs, opening sources, checking filings, Financials, Save and Continue use no model call.
- **Ask** and **Create a private brief from this filing** use the original $20 total allowance when you submit them.

## Keep in mind

- Private AI briefs link to their evidence and indicate when human review is unverified.
- Updates shows the filing date and brief generation date separately.
- The private server checks followed SEC filings while it is running. Updates shows the latest verified check.
- Save keeps the exact brief and its permitted evidence. The current connection holds Ask conversations in memory.
