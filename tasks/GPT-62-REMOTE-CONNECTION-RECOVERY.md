# Remote connection recovery guidance

Implemented in the separate `gpt/connection-recovery-copy-20` branch from Rootd8ece32. Inspection found that Connection's failed state showed only the existing mapped error; it had no practical server/network recovery guidance.

Only `App/OwnerWorkspaceViews.swift` changed. After the unchanged mapped error, a failed canonical remote HTTPS connection now suggests checking that the research server is online, its computer is awake, and both devices are connected if a private network is used, then connecting again with the existing controls below. This is guidance rather than a diagnosis. It names no provider or hostname and makes no assumption that arbitrary HTTPS uses Tailscale.

The predicate classifies `owner.server` with the existing canonical-origin helper and excludes localhost/127.0.0.1. It never configures an allowed origin or makes a request. Nonfailed states, loopback copy, all Connect controls, source/access policies, saved/offline paths and raw mapped errors remain unchanged. No new state, Store/API code or retries were added.

Verification: `xcrun swiftc -frontend -parse App/OwnerWorkspaceViews.swift` and `git diff --check` passed. No string-mirror tests or broad test/build repetition were added for this copy change. A full combined iOS build, real failure/reconnect gestures, VoiceOver and large-size wrapping remain Root's runtime QA; parsing is not a typechecked app build. No GUI, simulator, device, Keychain, user data, runtime/cache, credentials, source/model or network operations occurred.
