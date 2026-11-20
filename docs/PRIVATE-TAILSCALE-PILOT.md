# Private iPhone pilot connection

November 20, 2026. Research is installed on the confirmed iPhone and the user reports it opens. The Mac now has the official Tailscale 1.104.7 client, with vendor checksum and code signature verified. The user completed permissions, sign-in and Serve/HTTPS activation. The node name `desktop` is an infrastructure name, independent of the app's working name, Research.

## Verified connection boundary

- A user-authorized background node Serve mapping forwards private HTTPS port443 at its exact node hostname to HTTP `127.0.0.1:8788`. No public Funnel mapping is present. The temporary foreground listener fully exited before its replacement was configured.
- Ordinary system TLS verification succeeds. No trust exception, Host rewrite, localhost-origin bypass or forwarded-identity authentication was added.
- The runtime allows that one canonical HTTPS origin. Its database paths, owner token, prepared templates, models, per-attempt limits and immutable budget period/cap are preserved. The old process fully exited before its replacement started, with zero queued/running jobs.
- Unauthenticated requests receive401; the authenticated directory returns200; a mismatched Origin receives403.
- The actual production Swift URLSession client completed the original question and research request UUID replays, exact-version reads, durable result polling, and temporary two-version save/offline/reopen checks over HTTPS. Both cost ledgers remained unchanged. These checks establish native HTTPS framing and replay behavior on the Mac, not physical-phone gestures.
- One same-account iOS peer is online. Its network enrollment alone does not prove the Research app imported its session or reached the server.

## Remaining delivery gates

The session file has a closed three-field app format: schema, exact server address and app bearer token. It contains no model-provider credential. Automatic approval review initially rejected its transfer and a persistent mapping; the user then explicitly authorized both actions. The exact session file was sent successfully over encrypted Taildrop to the single online same-account iOS peer. This establishes sender-side completion, not receipt/import by Research. The background mapping passed the same401/200/403 authentication/origin checks.

The user subsequently confirmed companies appearing, the exact newest GOOG brief opening, a cited answer appearing after an explicit Ask, and Save → close desk → Continue reopening the same brief. The succeeded phone question and its version binding were independently checked, and source QA found no material error within the selected evidence. See [the phone-loop record](../tasks/GPT-59-PHONE-PRIVATE-LOOP.md) for user reports versus independent checks. Physical forced-quit/offline/reconnect, evidence-sheet return and Remember/passcode Keychain behavior remain untested; Remember defaults off. Create remains separately explicit and was not tapped on the phone in this pass.

## Operating dependencies

This is a personal Mac-hosted pilot. The Mac must remain awake and its research service and Tailscale must be running; the phone must have Tailscale connected. Saved versions remain readable offline. There are no scheduled source/model calls, monitoring promises, brokerage connector or live-price feed.

The verified development provisioning profile expires November27 at18:05:03UTC. This is a development installation, separate from AppStore/TestFlight distribution. The newer signed UI update is prepared, but the user chose to install it later; the currently working phone build remains in place.

The existing successor API period ends at07:00 Pacific November21, with its frozen18.92931100USD cap drawn from the original20USD total grant. Restarting must preserve that exact period/cap and all earlier ledger histories and unknown holds. Do not allocate a fresh20USD budget. Paid work after this period requires a separately reviewed same-grant continuation; server reading and TLS/network lifetime are distinct from API allowance.

Inspect Serve status before changing mappings. The reviewed removal command is `tailscale serve --https=443 off` for the background node mapping. Do not reset unrelated mappings or enable Funnel. The Mac client requires `TAILSCALE_BE_CLI=1` when its app executable is used as the CLI. The operator's private configuration, PID/log and receipts remain Git-ignored; no session file or credential belongs in Git.

## Restart the reader after the AI allowance ends

The running assistant continues to serve existing drafts after its period expires, and new paid jobs are rejected. If the Mac or assistant process restarts before the allowance is renewed, use the private owner reader on the same loopback address, through the existing private Serve mapping. Run it only when the old process has exited and released its port. Supply the existing owner token through `OWNER_RESEARCH_TOKEN` in the process environment. Use the same research database path and the exact approved origin from the operator's runtime manifest.

```sh
python3 -m backend.owner_api --owner-inspection \
  --database /absolute/private/research.sqlite3 \
  --port 8788 --https-origin https://your-exact-private-host
```

That mode serves the company directory and retained briefs through the existing iPhone connection. Ask and Create are unavailable, and pending or past assistant jobs are preserved for the full runtime. The command starts no job worker and uses neither model credentials nor the AI cost ledger. The TLS proxy continues to supply the certificate and must preserve the configured external Host. The app's session file and local saves need no change. Leave `--enable-filing-checks` off for a stored-research-only restart.
