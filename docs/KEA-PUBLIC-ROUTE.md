# Letting friends reach Kea's server (Tailscale Funnel)

> **Historical (December 10, 2026).** Replaced by Supabase serving; see [Supabase and launch serving](design/supabase-and-launch-serving.md). Status of every doc: [docs index](README.md).

Written December 3, 2026. Docs only: nothing here has been run.

Today the Kea server listens on your Mac and is reachable only inside your tailnet (Tailscale Serve), so only your phone can use it. Friends in the beta need a public HTTPS address. Tailscale Funnel gives one without new hosting: `https://<machine>.<tailnet>.ts.net` on the public internet, forwarded to the same local server.

## What becomes public

Anyone on the internet can reach the server's address. What they can do depends on the token they send:

| Caller | Token | Routes |
|---|---|---|
| You | the existing owner session token | everything, as today |
| A signed-in Kea user | their Supabase access token (checked with Supabase, cached 5 minutes) | analyst desk, memos, runs, chat, trace, news, lenses; price charts and quotes |
| Anyone else | none or invalid | nothing (401) |

Signed-in users have daily limits (chat 40, new analyses 1, news scans 3 by default) so a friend can't spend your research budget. Your brokerage, owner drafts, filing watch, company directory and every other owner route answer 401 to them.

## Before turning it on

1. **Set the Supabase variables** in the server's private env file: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and optionally `SUPABASE_SERVICE_ROLE_KEY` (for tailoring). Restart the server. Without them, only the owner token works, public or not.
2. **Allow Funnel for this machine** in the Tailscale admin console (Access controls › add the `funnel` node attribute for this device). Funnel serves only on ports 443, 8443 and 10000.
3. **Check the owner token is long and random.** On a public address it's the only thing between the internet and your brokerage routes. The server already rejects anything shorter than its token format and rate-limits by address.

## Turning it on and off

From the Mac, with the server on its usual local port (the same port Tailscale Serve forwards to today):

```sh
tailscale funnel status
tailscale funnel --bg --https=8443 http://127.0.0.1:<server-port>
tailscale funnel --https=8443 off
```

Using 8443 keeps Funnel separate from your existing private Serve on 443, so your own phone's setup doesn't change. The app's `AnalystURL` in `KeaConfig.plist` then points at `https://<machine>.<tailnet>.ts.net:8443`.

## Recommended next step: a users-only public listener

Funnel exposes the whole server, and owner routes are protected only by the owner token. Safer is a second listener for the public port that refuses the owner token outright and serves only the signed-in-user routes, while your private Serve address keeps the owner routes. It is a small change (a flag on the handler that turns off the owner path) and should come before inviting people beyond close friends.

## Limits of this setup

- The server runs on your Mac: if the Mac sleeps, restarts or loses its connection, Kea is down for everyone. Keep-awake settings help; moving the server to a host is the lasting fix.
- One machine, one worker: a new analysis takes about ten minutes and runs one at a time, so a second request waits.
- Prices come from Alpha Vantage closes, licensed for personal use; a licensed feed is needed before people outside the private beta use it.
