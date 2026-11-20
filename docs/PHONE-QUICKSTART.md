# Kea personal pilot: iPhone quickstart

A short guide for the personal pilot, as of November 20, 2026. Kea is the project name; the installed iPhone app is still labeled **Research**. Dylan is the only user.

## The three pieces

| Piece | What it is | Where it runs |
|---|---|---|
| **Research app** | What you read and tap: briefs, sources, questions, saves. | Your iPhone |
| **Research server** | Stored briefs, SEC metadata checks, and the AI that writes new research or answers questions. It holds the OpenAI key. | Your Mac |
| **Tailscale** | A temporary private link so the phone can reach the Mac. Nothing is opened to the public internet. | Mac and iPhone |

## Where things stand today

- **App:** a signed build of Research (`603a58f`) is installed on your iPhone, and you report it opens.
- **Mac:** Tailscale 1.104.7 is connected. Its server name is `desktop`; that is separate from the app's working name, Research. Private HTTPS is active in the background, with the same authenticated server and API allowance.
- **iPhone network:** a same-account iOS device is online. The app connection file has been sent through Tailscale as **Research connection.json**.
- **Working by your phone reports:** companies, the current GOOG brief, a cited Ask answer, and Save/Continue reopening that brief. The succeeded answer's exact-version binding and source quality were independently checked. Forced-quit/offline/reconnect and Remember on the phone remain untested.

In Tailscale on the phone, find the received **Research connection.json** and save it to Files on the iPhone. Then import it using the steps below. The file's server address must match the operator's exact private HTTPS node address; do not paste its token into chat or include the file in reading-data exports.

## Connecting, once the session file exists

1. Open Research, then the **Private desk**, then **Connect**, then **Choose session file**.
2. Pick the session file. The app shows the server's HTTPS address for you to check before anything is sent.
3. Before tapping **Connect**, you may switch on **Remember new connection on this iPhone**. It is off unless you choose it; with it off, you choose the file again after the app restarts. Tap **Connect** only if the displayed address is your Mac. Remember saves only after that exact connection succeeds.

The session file holds only the app's session for your server. It never contains the OpenAI key, which stays on the Mac.

## A useful five-minute loop

1. **Open GOOG** from the Private desk.
2. **Read the possible interpretation first.** It is AI-written and labeled "not a forecast". The E1 and E2 chips under it are the sources it rests on.
3. **Tap a source chip (E1).** The evidence sheet shows the exact passage from the SEC filing, with when it was published and retrieved. Tap **Done**; you return to the same place.
4. **Optional: Ask.** In the currently installed phone build, scroll to *Ask about this brief* and tap **Ask a question**. In that panel, **Explain this brief** only fills in a question; nothing is sent until you tap **Ask**. Each Ask is one paid request about this exact version, and its answer cites the same E-sources. The next build adds a top-bar Ask shortcut.
5. **Save it** (box icon, top right). The next time you open the app, **Continue** takes you back to that version, even without a connection.

## What costs money and what doesn't

- **Free:** reading briefs and sources, **Check SEC filings** (filing metadata only: form, date and a link), saving, and Continue.
- **Paid, and only when you tap it:** **Ask**, and **Create a private brief from this filing**. Each is one bounded attempt on the Mac; nothing retries by itself.
- **Spending limit:** the existing $20 total ceiling already set on the server covers everything so far. It is not a new allowance.

## Keep in mind

- Everything in the private desk is AI-written, private and unreviewed. Source citations show where a statement comes from. They don't prove the interpretation is right.
- "New draft" means newly written research, not that the company changed.
- Nothing is monitored and no alerts are sent. You check when you want to.
- Saving keeps the brief and evidence, not its conversation. Questions and answers are in memory for the current connection only.
