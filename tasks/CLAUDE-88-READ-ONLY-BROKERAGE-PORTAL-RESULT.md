# CLAUDE-88 result: connect a brokerage from Portfolio

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-read-only-brokerage-portal-88`, at its prepared base `d0049ce` (CLAUDE-87 chart plus the `brokerage-connect-v1` server contract). I read `AGENTS.md`, `docs/BROKERAGE-CONNECTION.md`, and the server's portal check in `backend/owner_brokerage.py` (read only) first.

Not changed or used: backend, real provider requests, accounts, signing, installation, sending data, paid models, the simulator, brokerage position writes or any trading flow.

## Changes

- **`App/OwnerResearchModels.swift`:**
  - **Receipt:** new `BrokerageConnectReceipt` (`brokerage-connect-v1`), with exact statuses `available`, `not_configured`, `try_again` and `unavailable`. An unknown status doesn't decode. `portal()` returns the URL only for `available`, and throws if any other status carries one.
  - **URL check:** `portalURL(_:)` applies the rules on the client, though the server checks too:
    - **Text:** the original ASCII URL (printable bytes only, at most 3,072), with no fragment.
    - **Address:** exactly `https://app.snaptrade.com/snapTrade/redeemToken?`, so no credentials, port, other host, case variant or extra path.
    - **Fields:** 1–5 `key=value` fields with distinct raw keys. There must be exactly one `token`: nonempty, at most 2,048 characters, and after percent-decoding only `A–Z a–z 0–9 + / = _ -`. A raw `+` stays a literal `+`. The only other keys allowed are `clientId`, `broker`, `connectionPortalVersion` and `sessionId`, each with a nonempty printable ASCII value of at most 512.
  - **Outcomes:** new `BrokerageConnectOutcome`: portal, unsupported, not configured, try again, unavailable, in progress.
- **`App/OwnerResearchAPIClient.swift`:** `brokerageConnect()` sends `POST /owner/v1/brokerage-connect` with the body exactly `{}`, the private bearer and JSON content type, and validates the receipt. 404, 405 and 501 → nil (older server); other failures throw.
- **`App/OwnerResearchStore.swift`:**
  - **Loader:** optional `brokerageConnect`, with a `nil` default, so existing initialisers compile unchanged.
  - **`openBrokerageConnection()`:**
    - requires the current connected owner session;
    - blocks reentry for that session (`.inProgress`);
    - discards any completion that crosses a disconnect, a session switch or cancellation;
    - revalidates the receipt.

  `readBrokeragePortfolio()` never calls it.
- **`App/PortfolioPositions.swift`** (linked accounts only):
  - **Actions:** **Connect a brokerage** when the configured receipt has no accounts, and **Link another brokerage** after the account list (identifier `brokerage.connect`). Each has the copy: "Opens SnapTrade, where you choose a brokerage and grant read-only access. Kea can read holdings and balances but can’t place trades or move money."
  - **While opening:** a tap shows "Opening SnapTrade" and can't be repeated.
  - **Browser:** an `available` link opens with the existing `SafariView` (`SFSafariViewController`) over Portfolio. The link is held only in memory, and the browser closes on a session change.
  - **On close:** accounts are read again through a separate snapshot counter, so the quote request's own refresh value isn't bumped. The screen says: "Accounts were read again. If you finished linking in SnapTrade and don’t see a new account yet, refresh again in a moment." Closing is never treated as success.
  - **Messages:** try again, unavailable, failed, not configured, and "This private desk can’t open SnapTrade from Kea…", which adds the SnapTrade dashboard link when the setup help isn't already shown.
  - **Unchanged:** an unconfigured runtime keeps the existing text and setup help without a Connect action. Local and sample Portfolio, the account and total value charts, and the quote refresh are untouched.
- **New:** `tests/native/brokerage_connect_check.swift` and `tests/native/check_brokerage_connect.py`.

The link is never logged, persisted, shown as text or passed to diagnostics. No callback URL or other input is sent.

## Checks

- **`python3 tests/native/check_brokerage_connect.py`: passed.** It covers:
  - **4 valid portals:** the backend test's link with a literal `+` (opened unchanged), base64url, all optional keys, and a 2,048-character token.
  - **30 unsafe portals:**
    - **Scheme and address:** HTTP, uppercase scheme, another host, a trailing-dot host, credentials, an authority swap, a port.
    - **Path and fragment:** another path, path case, an extra path, empty and nonempty fragments.
    - **Keys:** a duplicate token, an unknown key, an encoded key, a duplicate optional key.
    - **Values:** a control character, a space for the `+`, a non-base64 token, a 2,049-character token, an empty token, no token, no query, a field without a value, an empty optional value, a trailing separator, an invalid escape, non-ASCII, whitespace, six fields.
  - **Receipt states:** every status, with and without a URL. An available receipt without a URL, a bad URL, a wrong schema, an unknown status and a non-string URL are all refused.
  - **Transport, through a stub URL transport:**
    - exactly one `POST /owner/v1/brokerage-connect`, with body `{}`, JSON content type and the private bearer;
    - 404, 405 and 501 → older server; 503 throws; an unsafe URL from the server throws;
    - `brokeragePortfolio()` makes only GET requests and never reaches the connect route.
  - **Store:**
    - disconnected throws;
    - two Portfolio reads make zero connect calls;
    - each state maps to its outcome, and an older server or a missing loader gives `.unsupported`;
    - a second tap while opening gives `.inProgress`, and a retry after completion opens again;
    - completions crossing a disconnect, a session switch or cancellation are discarded;
    - a new session isn't blocked by an abandoned request;
    - a malformed receipt from a loader is refused.
- **Mutation sanity:** each of these made the check fail at runtime, and the three files were restored and compared with `cmp`:
  - allowing unknown keys or duplicate keys;
  - a 4,096-character token, or any token characters;
  - a URL on other statuses;
  - no reentry guard, or no stale-completion guard;
  - the store skipping validation;
  - a non-`{}` body;
  - 405 not treated as an older server.

  Removing the explicit `#` check survives, because the parsed URL's own fragment check still rejects both fragment cases.

  My first run's compile-error flag had matched Swift's runtime "Fatal error:" text, so I re-ran those mutations with a strict compile-error pattern: all were runtime catches.
- **Full suite:** `python3 scripts/check_owner_native.py` passed ("Private-owner Foundation checks passed").
- **Also passed:** `check_portfolio_positions.py`, `check_brokerage_combined_history.py`, and `check_owner_http.py` (with `PYTHONPATH=.`).
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Unverified

- **On screen:** I didn't run the simulator (Codex owns simulator testing) or a device. The Connect and Link buttons, the opening progress, the full-screen SnapTrade browser, its Close and the refresh note haven't been seen.
- **Live provider:** I made no real SnapTrade portal request. The consent flow, the link's five-minute lifetime and a newly linked account appearing after one or two refreshes are untested.
- **In-progress reply:** if the store reports `.inProgress`, which the view's own guard should prevent, the view shows the try-again note rather than staying on "Opening".
