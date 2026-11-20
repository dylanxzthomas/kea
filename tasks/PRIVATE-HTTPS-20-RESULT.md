# Explicit private HTTPS connection/origin policy

Implemented in the isolated `gpt/private-https-20` worktree from `1811f62`. No account, certificate, proxy, listener, deployment, provider, credential or app-container operation was performed. This prepares a connection contract; it does not make the Mac reachable from an iPhone.

## Backend integration contract

- `PrivateHTTPSOriginPolicy(origins: tuple[str, ...])` in `backend/http_limits.py` is an immutable, explicitly selected server capability. One through eight distinct canonical HTTPS origins are supported. Origins use lowercase ASCII DNS or canonical dotted IPv4; IPv6 is deliberately unsupported in this slice. No wildcard, encoded/Unicode/trailing-dot host, numeric/hex/octal shorthand IP, credential, path, query, fragment, root slash or explicit default `:443` is accepted. Explicit nondefault ports must be canonical and in 1–65535.
- `policy.allows(headers, *, server_port=None)` requires exactly one exact configured Host authority. An optional single Origin must equal that same configured HTTPS origin; another approved origin is still a mismatch. Cross-site Fetch Metadata is rejected. Forwarded headers do not select policy, establish TLS, or identify the caller; rate limiting continues to use the socket peer.
- `research_api.make_handler(service, *, limiter=None, request_policy=None, maximum_request_body_bytes=0)` defaults to the unchanged loopback-origin guard. A non-null policy must be the typed capability. Public CLI behavior/options are unchanged.
- `owner_api.make_handler` and `make_server` accept/pass the same two optional keywords. Bearer authentication, response/time/rate limits and all existing routes remain unchanged. The server still refuses non-loopback binds. A selected Host policy is **not proof of TLS or proxy authentication**: the operator must independently configure a trusted TLS front end, restrict its reachability, validate the external host, and preserve the configured Host/Origin through the loopback hop.

`maximum_request_body_bytes` is a strict integer in 0–4096. Default0 still rejects every positive body. A configured positive length is allowed only for method POST and literal request target `/assistant/v1/questions` or `/assistant/v1/research` with no query/fragment/alternate spelling. Transfer-Encoding, duplicate/malformed Content-Length and Expect100-continue remain refused. Common parsing never reads a body; owner authentication runs before a derived assistant handler can read it. **This adds no assistant route**: ordinary owner POST still returns405. Root's separate assistant handler must require JSON and read exactly the bounded declared length after authentication.

Illustrative capability construction only, not a deployed origin or listener:

```python
policy = PrivateHTTPSOriginPolicy(("https://owner.example",))
Handler = owner_api.make_handler(
    service, token=owner_token, request_policy=policy,
    maximum_request_body_bytes=4096,
)
```

## Native integration contract

`OwnerConnectionPolicy.baseURL(address: String, allowedHTTPSOrigins: [String] = []) throws -> URL` is independent of the old client and token type. The default reproduces its previous loopback acceptance predicate exactly. Stricter canonical rules apply to configured remote origins; a remote address may additionally have a sole trailing `/`, which returns the canonical root URL. Remote HTTP and unconfigured HTTPS authorities are refused. Malformed/duplicate/oversized allowlists fail rather than silently discarding entries. Failures use static `OwnerConnectionPolicyError.invalidEndpoint` text.

```swift
let base = try OwnerConnectionPolicy.baseURL(
    address: "https://owner.example/",
    allowedHTTPSOrigins: ["https://owner.example"]
)
```

Claude/Root integration must supply this allowlist from the explicit operator/user connection choice, never a source URL or arbitrary server response. Keep the returned base URL immutable for that connection. Retain normal system certificate validation, ephemeral token handling, exact response URL checks and the existing redirect refusal. The helper is for connection construction, **not permission to follow redirects**. No client, UI, Info.plist, project-generation or CI file was changed in this lane.

## Validation and operational limits

- 40 focused Python origin/framing + existing HTTP/owner tests passed; complete Python suite: **516 passed**.
- Standalone native construction checker: **78 passed**. It compares legacy local acceptance against the previous client predicate and covers configured origins/ports, fixed base authority, remote HTTP, credentials/path/query/fragment, duplicates, IP ambiguity and unconfigured redirect destinations.
- HTTP cases use authored in-memory requests. They prove token/origin/framing ordering, no unauthorized body read, exact two-path body allowance, and unchanged default owner405. No remote TLS handshake, signed-device install, forwarding process or actual proxy was tested. Real redirect transport remains the existing client's integration responsibility; the helper tests do not claim an end-to-end remote session.
- A follow-up regression failed before the fix for `POST //assistant/v1/questions`: the standard parser normalizes leading slashes. Positive-body admission now binds the literal request-line target; double/triple-slash aliases fail before any body read.
- Independent composition review ran Root's 13 authored assistant service/HTTP tests against this branch's owner/origin/framing modules: all passed. Reviewed authentication-before-body-read, closed JSON/body bounds, job receipt routing and worker lock-before-recovery/ownership-through-close. No additional blocker found in those seams; the deployment launcher, real TLS and provider execution were not exercised.
- Read-only `command -v` inventory found no `tailscale`, `cloudflared`, `docker` or `vercel` on this process's PATH. No account/configuration/secret inventory or installation followed; absence from PATH is not a claim that no such application exists elsewhere.

Canonical-origin choices were checked against [RFC6454 origin serialization](https://www.rfc-editor.org/rfc/rfc6454.html#section-6.2). Parsing alone is not validation, as documented by [Python's URL parsing security guidance](https://docs.python.org/3/library/urllib.parse.html#url-parsing-security). Redirect rejection remains the explicit [URLSession delegate decision](https://developer.apple.com/documentation/foundation/urlsession(_:task:willperformhttpredirection:newrequest:completionhandler:)), not a promise inferred from this address helper.
