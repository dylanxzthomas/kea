# Reopen the private Updates feed with one explicit action

Use this separate worktree from the integrated build. Read AGENTS.md. Use the included Claude allowance only. The watcher and real company sources are already live. The scoped UX issue is the disconnected Updates tab sending a returning user into the private desk before they can reconnect.

In App/UpdatesViews.swift only, reuse the existing owner store and OwnerConnectionView. If the user explicitly remembered the endpoint, give them a clear one-tap Reconnect action which calls reconnectRemembered(expectedOrigin:) with the stored display origin. Keep the exact origin visible. If nothing is remembered, open the current verified Connection sheet directly with a Connect action, and leave a real Browse companies fallback. Keep the Private desk route discoverable where appropriate. Preserve rules for forgotten, changed, unsupported and failed connections, local saved reads and large text. Show the existing sanitized failure and a way to recover. Keep the user tap as the trigger. No system credential expansion, no access to token files, no source or model calls for testing.

Commit and report exact changes and tests. Work through 7 PM Mexico City and report any material blockage.
