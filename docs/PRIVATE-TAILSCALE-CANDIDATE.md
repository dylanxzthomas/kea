# Private Tailscale phone route — candidate only

**Later implementation checkpoint:** the operator has since installed the official Mac app, joined the personal tailnet, selected the generic node name `desktop`, and enabled private Serve with ordinary validated TLS. The exact-origin backend switch and production-native HTTPS read/replay/temporary-save checks passed with unchanged ledgers. The user subsequently explicitly authorized background persistence and transfer of the app bearer-session file to the confirmed iPhone. Both actions succeeded; public Funnel is absent and a same-account iOS peer is online. Actual phone import/use remains unverified. See [pilot operation notes](PRIVATE-TAILSCALE-PILOT.md). The review below records the earlier pre-installation state.

Reviewed November 20, 2026 against backend base `6239022`. **Not deployed:** no installation, tailnet join, account/domain selection, certificate request, service/config change or live endpoint test occurred. This is a source/documentation compatibility review, not physical-phone acceptance.

## Recommendation

Use ordinary **node Serve HTTPS → TCP HTTP loopback** if the operator chooses Tailscale. No additional proxy or backend code change is indicated by the inspected implementation. Existing runtime configuration must explicitly allow the selected node's exact HTTPS origin; an unchanged default loopback-origin configuration would reject the external Host.

Serve is private to the tailnet and subject to its access controls; Funnel is the separate public feature and is outside this candidate. Both Mac and iPhone must be connected to the permitted tailnet. HTTPS certificates are required. [Official Serve overview](https://tailscale.com/docs/features/tailscale-serve)

Proposed command, **for later operator execution only**, after installation, enrollment, approved access policy and hostname review:

```sh
tailscale serve --https=443 http://127.0.0.1:8788
```

Use the root mount, no `--service`, Unix socket, path prefix, TCP/PROXY-protocol mode, file sharing or Funnel. Start foreground for acceptance; `--bg` persists across restarts and is a later explicit operational choice. The documented removal command is `tailscale serve --https=443 off`; inspect status and other mappings before changing shared configuration. [Serve CLI](https://tailscale.com/docs/reference/tailscale-cli/serve)

## Compatibility findings

The inspected TCP proxy explicitly copies incoming Host to outbound Host. Its Unix-socket branch instead uses the upstream host. It adds `X-Forwarded-Host`, `X-Forwarded-Proto` and `X-Forwarded-For`; identity headers are sanitized/repopulated. The ordinary JSON transport is Go's HTTP transport, with no response-header timeout set in that constructor. These observations concern the inspected source, not an installed release: confirm the installed version before acceptance. [Official proxy implementation, `reverseProxy.ServeHTTP`, `getTransport`, `addProxyForwardedHeaders`](https://github.com/tailscale/tailscale/blob/main/ipn/ipnlocal/serve.go)

The backend's existing `PrivateHTTPSOriginPolicy` requires one exact external Host and, if Origin exists, that exact HTTPS origin. Configure `https_origins` with the selected real node origin (no path/trailing slash/explicit default port); do not infer it from forwarded headers. A native request normally omits Origin, which is permitted. Cross-site requests and mismatched Origin remain refused. Selecting this policy also rejects old localhost-Host requests on the same listener: clients must use the configured HTTPS base rather than adding a localhost bypass. Relevant code: `backend/http_limits.py`, `backend/assistant_runtime.py`.

`owner_api.py` still requires its dedicated bearer token and refuses cookies. Tailscale identity is an additional network boundary, never an application-auth substitute. Identity headers are absent for tagged devices and can identify shared-device users, so they are not a reliable replacement for the existing token. [Official identity-header behavior](https://tailscale.com/docs/features/tailscale-serve#identity-headers)

The backend intentionally ignores all identity/forwarded headers for authentication and rate-limit identity. Serve connections therefore share the actual loopback peer bucket (owner burst32, sustained1/s), in addition to the global limits. Keep that bound for this personal route; do not trust `X-Forwarded-For` to obtain more capacity.

## Framing, timeouts and retries

The current native client uses a finite JSON `httpBody`, not a streamed upload. The backend requires one Content-Length of1–4096 bytes for assistant POSTs and refuses Transfer-Encoding/Expect. Go carries known body lengths into HTTP/1.1, while unknown lengths may be chunked. **Actual native HTTPS POST framing remains an acceptance gate**; a successful GET alone cannot prove Create/Ask admission. No chunked-parser relaxation or buffering proxy is proposed without a reproduced failure. [Go request/transport documentation](https://pkg.go.dev/net/http#Request)

Go may retry eligible idempotent requests after certain reused-connection failures; it does not provide exactly-once delivery. A finite-body POST without replay support is not an automatic general retry. Preserve the existing body UUID and recover the exact job after an uncertain response; never issue a fresh UUID merely because transport failed. [Go Transport retry rules](https://pkg.go.dev/net/http#Transport)

Create/Ask POSTs enqueue work; the30-second model attempt does not hold that HTTP request open. Filing checks may occupy up to12 seconds; native request/resource limits are15/20 seconds. These existing bounds are compatible in principle but leave finite WAN latency margin. The backend's10-second socket limit remains; no timeout/call/cost bound changes are proposed.

## Privacy and acceptance gates

HTTPS certificate issuance publishes the fully qualified node name in public Certificate Transparency logs even though service access remains private. Review machine/tailnet naming before requesting the certificate; Serve provisions HTTPS certificates automatically, so do not run an additional certificate command unnecessarily. [Official HTTPS privacy notice](https://tailscale.com/docs/how-to/set-up-https-certificates)

Before claiming delivery, the integration owner must verify the selected real Serve mapping has no public Funnel exposure; then test from the iPhone: valid TLS and exact Host, unauthenticated401, authenticated catalog/draft reads, and one authored/non-spending assistant POST/replay/conflict with correct framing. Finally run the user-authorized real Create/Ask workflow with the existing ledger and stable UUID recovery, save/relaunch/return, and confirm disconnection fails without substituting samples. Keep tokens out of URLs, command history, captures and logs. Mac sleep, Tailscale availability and iPhone enrollment remain operational dependencies.

No domain/account has been selected, no token/API key has been read, and no change to public/private research permissions or the cumulative authorized budget is implied.
