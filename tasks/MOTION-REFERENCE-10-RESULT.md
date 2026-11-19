# Exact motion-reference audit result

November 19, 2026. Branch `gpt/number-motion-reference-10`, worktree `/Users/dylanszeto/Projects/investment-research-motion-reference-10`, base `f0990d8`. Owned documents only; no application implementation, design-system edits or native app manipulation.

## Actual acquisition and observation

Read all four user-provided public Cosmos pages using ordinary HTTPS. Initial sandbox DNS resolution failed; authorized network escalation succeeded. The public HTML exposed exact image/video content URLs and source metadata. CDN requests without a page referral returned 403; an ordinary request with the actual Cosmos page as Referer and a browser User-Agent succeeded. No login, cookie, token, paywall bypass or private endpoint was used.

Reference media was kept temporarily under `/tmp/cosmos-number-motion-10` for internal visual/timing analysis, not copied to the repo or application. `view_image` inspected all three actual JPEGs. `ffmpeg` decoded the actual MP4 to sequential frames and contact sheets; `ffprobe` supplied exact presentation times. A failed optional Pillow contact-sheet attempt (package absent) was replaced by ffmpeg's native crop/tile filters. No media presentation restriction was bypassed, and these are not licensed application assets.

| Element | Actual media | SHA-256 of acquired media |
|---|---|---|
| 464361182 | MP4, 563086 bytes, H.264 720×960, 255 video frames at 29.97 fps | `d35f0247da8cc835a41d71fe9d768f11797484911aa3193449ea369a0473325e` |
| 1567299416 | JPEG, 343611 bytes, 3596×4432 | `41eb2959d46efbbc695ffa5a6dafe7c68263220cca16963f5332ce3a6252027b` |
| 307229196 | JPEG, 405940 bytes, 3000×3000 | `c126f9119c229c157a6350f37be0802bb350e367acea33c11bb85b18fa95eb6e` |
| 1905780437 | JPEG, 76778 bytes, 1000×1000 | `7a437aa94dddeaeb4c2e846496609b5f8e19ee9d8bb530aa34b0abda301ed6fa` |

[NUMBER-MOTION-REFERENCES](../docs/NUMBER-MOTION-REFERENCES.md) records exact links, composition per still, frame/value samples and the adaptation boundaries. Only the first element provides observed motion. Its count-up settles in smaller increments; the exact curve cannot be recovered. No vertical odometer was observed. First 82% occurs at frame 41 / 1.368035s after frame0's visible68%, and persists through at least frame55; this is a visible span, not a proven authored transition duration or onset. Timing on the three JPEGs is unobservable.

## Engineering handoff

Borrow stable numeric hierarchy and finite settling while preserving exact source strings. Use a genuine changed-value trigger; no fake prices/counts, first-mount zero count, repeated loops or old-transition queue. Preserve period, units, scale, source and saved-version context. Static/verified opacity-only Reduce Motion fallback. Any proposed shorter native duration or digit-glyph transition is our product adaptation, not an exact measured replica of the video.

No app changes or tests required for this document-only audit. Verification: public source/media identities, exact frame-time extraction, manual numeral inspection, SHA-256 checks and `git diff --check`. Native implementation behavior, easing, accessibility and device performance remain for actual Claude/implementation QA; none is claimed here.
