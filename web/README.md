# Private support-site foundation

This dependency-free static site belongs to the **new first-app repository**. It is a private development preview, not a deployed website, operative privacy policy, cookie policy or terms agreement. The working product name is Research. No legal identity, support email, price, retention period or legal guarantee is invented.

## Preview

```sh
python3 web/tools/check_site.py
python3 web/tools/preview.py --port 8866
```

Open `http://127.0.0.1:8866/` on the same computer. The preview server binds loopback only, suppresses request logs, sends no-store/noindex headers and restricts scripts/styles to local assets. Its Content Security Policy prohibits network connections, forms and embedding. It does not deploy anything. If your execution environment blocks server binding, the script reports that failure; inspect the HTML locally in a normal browser environment. Stop with Ctrl-C.

Support works without JavaScript. Native details/summary controls provide keyboard-accessible FAQ expansion. The only JavaScript copies an issue-report template through the browser clipboard after a button press; a visible manual-copy fallback handles unavailable/denied clipboard access. There is no form, submission endpoint, email transmission, mailing list, analytics SDK, cookie, web font, microphone or camera use. A future public host may still record requests; no host privacy claim is made here.

Files:

- `index.html`: task-first support, saved-reading recovery, connection troubleshooting, honest sample/source coverage and a report template.
- `privacy.html`: incomplete development data map updated November 20, 2026, derived from `docs/PRIVACY-DATA-MAP.md`; clearly not a policy.
- `terms.html`: explicit incomplete status and current product scope; no agreement or acceptance action.
- `cookies.html`: incomplete website cookie/storage inventory; distinguishes native app storage and leaves public host/CDN practices unverified.
- `assets/`: local neutral black/white/cool-gray system-sans styles and optional copy action. Responsive columns collapse below 700px; dark appearance and reduced-motion preferences are supported in source.
- `config.json`: explicit publication configuration; all unresolved operator/contact/approval values remain null or false.

## Publication gate

```sh
python3 web/tools/check_site.py --public
```

**This must currently fail.** Never use preview routes as App Store privacy or support URLs. To prepare a release, the operator/integration owner must first verify the actual signed app and chosen hosting/provider data flows; supply genuine identity, verified support contact, public HTTPS origin and a reviewed release commit; complete and review full privacy/terms/cookie documents; and replace the preview content/markers and navigation labels. The documents must be marked `data-policy-approved`, effective dates/approvals must be recorded in configuration, and approvals must match that release commit. The cookie/storage inventory must also be explicitly reviewed and bound to the release commit. The `mode` must be explicitly public. Re-run the public check before any authorized deployment.

The checker validates configuration, local resource/link/anchor structure, preview/public separation and selected semantic HTML requirements. It does not certify legal correctness, test a working support mailbox, inspect hosting logs, check policy completeness or automatically publish a site. Setting boolean approval flags is not a substitute for review, and removing the visible private banner does not make a document approved. A deployment pipeline must actually call this gate; no external deployment pipeline exists yet.

## Verification limits

Offline structure/local-link checks and JavaScript syntax checks were run. Public readiness correctly remains blocked. CSS source provides focus outlines, system type, responsive layout, dark appearance and no mandatory motion. Those are implementation facts, not completed keyboard, screen-reader, contrast or responsive-browser observations. Local HTTP binding was refused by the current execution sandbox, so no visual screenshot or successful server run is claimed.
