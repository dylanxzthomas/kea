# Kea on iPhone

Kea build 4 is installed on the paired iPhone. Build 6 adds Updates, company switching and Financials. See [build status](BUILD-STATUS.md) for the installation checkpoint.

## The three pieces

| Piece | What it is | Where it runs |
|---|---|---|
| **Kea app** | Briefs, sources, questions and saves. | Your iPhone |
| **Kea server** | Stores the briefs, serves financial figures, checks filings and handles cited Ask requests. It holds the OpenAI key. | Your Mac |
| **Tailscale** | The private connection between the phone and the Mac. | Mac and iPhone |

## Where things stand today

The Mac runs Kea on your private Tailscale connection. Your received connection file is called **Research connection.json**. You already confirmed the GOOG brief, cited Ask and Save → Continue on the iPhone.

In Tailscale on the phone, find the received **Research connection.json** and save it to Files on the iPhone. Then import it using the steps below. The file's server address must match the operator's exact private HTTPS node address; do not paste its token into chat or include the file in reading-data exports.

## Connecting, once the session file exists

1. Open Kea, then **Private desk → Connect → Choose session file**.
2. Pick the session file. The app shows the server's HTTPS address for you to check before anything is sent.
3. Before tapping **Connect**, you may switch on **Remember new connection on this iPhone**. It is off unless you choose it; with it off, you choose the file again after the app restarts. Tap **Connect** only if the displayed address is your Mac. Remember saves only after that exact connection succeeds.

The session file holds only the app's session for your server. It never contains the OpenAI key, which stays on the Mac.

## A useful five-minute loop

1. **Open GOOG** from the Private desk.
2. **Read the possible interpretation first.** It is AI-written and labeled "not a forecast". The E1 and E2 chips under it are the sources it rests on.
3. **Tap a source chip (E1).** The evidence sheet shows the exact passage from the SEC filing, with when it was published and retrieved. Tap **Done**; you return to the same place.
4. **Optional Ask.** Tap **Ask** in the top bar, or scroll to *Ask about this brief* and tap **Ask a question**. **Explain this brief** fills in a question. Tap **Ask** in that panel to submit one paid request about the open version and get an answer with source citations.
5. **Save it** (box icon, top right). The next time you open the app, **Continue** takes you back to that version, even without a connection.

## Research and financials in build 6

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
- SEC checks run on request. News and Alerts are marked pending in build 6.
- Save keeps the exact brief and its permitted evidence. The current connection holds Ask conversations in memory.
