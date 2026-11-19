# Independent first-value / recovery cross-review

November 19, 2026, 9:06 AM Pacific. Read-only inspection of actual Claude's uncommitted `claude/first-value-08` presentation diff in `/Users/dylanszeto/Projects/investment-research-claude`, plus its saved simulator screenshots and the existing Swift store and Python metadata/pilot response semantics. No presentation edits or runtime interactions performed by this reviewer. Line numbers below refer to that inspected Claude working tree; it was still changing.

## Findings

### P2 — An empty successful response does not prove the server has no publications

`App/CompanyViews.swift:332–336` enters the new connected empty branch whenever mode is live, the company is followed, nothing is locally loaded and the store is neither loading nor transport-failed. It says the server has no published items, but `ResearchStore.swift:299–308` marks every schema-valid HTTP response as `.loaded`, including empty responses with warnings. The metadata service returns an empty successful response when SEC identity is missing (`backend/research_api.py:280–284`) or source acquisition fails (`:285–294`). The pilot service can also return no items because stored publications cannot be read or have been withheld by current review/source checks (`backend/pilot_api.py:45–63`). Therefore this branch also runs when publication existence is unknown or actual stored publications were withheld, and the hub does not show those response warnings. A reachable server is not successful source/research acquisition.

The actual copy is visible in `tasks/CLAUDE-08-screenshots/06-after-hub-research-filings-and-check-again.png`; screenshot 07 separately shows the transport-failed branch, which correctly distinguishes that failure from no news. Screenshot 06 does not exercise each logical failure condition; the backend/store analysis establishes those additional paths statically.

Use a local-scope title such as **No research loaded for NVDA** and explain that no usable items were returned, with the existing reason/retry route available. Do not diagnose absent server publications from this state. Preserve the useful SEC destination. Verify the same hub with an HTTP-200 source/storage-error response as well as genuinely empty publication storage, since simply switching the server off exercises another branch.

### P2 — A generated SEC browse URL is not verified document availability

The same `CompanyViews.swift:336` message says original filings are available now. `ResearchCompany.edgarURL` (`App/ResearchModels.swift:25–28`) only builds an issuer's SEC browse URL; its own comment explicitly says this does not mean a filing was acquired or analyzed. No source availability check supports the new assertion, including when the server's source fetch just failed. The actual button correctly offers an external route, and it is useful. Describe the available action instead: **You can open its SEC filings page.** This removes an unsupported availability claim without adding any feature or making retry the sole action.

## Screenshot-confirmed improvements

- `10-before-ax5-17e-capsule-clips-wrapped-label.png` visibly cuts the wrapped **Your companies** label into the capsule edge. `11-after-ax5-17e-actions-before-notes-label-fits.png` visibly contains that two-line label inside the rounded rectangle. The latest source also places recovery actions before expanded server notes.
- `13-before-ax5-17e-status-icon-overlaps-title.png` visibly puts the status icon against the start of the large title. `15-after-ax5-17e-status-icon-stacked.png` separates the icon above the title. The title continues below the screenshot and can be scrolled; this frame does not prove the whole section or action layout.
- `14-after-ax5-17e-company-row-aligned.png` shows the NVIDIA name aligned with its row's leading content at the large size. This is consistent with the added full-width leading frame. It is visual alignment evidence, not a VoiceOver/hit-target result.
- `06-after-hub-research-filings-and-check-again.png` and `07-hub-research-server-down.png` both visibly offer SEC filing navigation and a retry/check action. The loaded-empty screen is no longer refresh-only. No actual SEC page load was independently observed in this review.

## Evidence limits and final recapture

`04-after-today-connected-empty-reason-visible.png` is an intermediate frame: it shows all notes above the empty-state action, and says notes are above. The latest source says notes are below and places them after the actions. Do not present frame 04 as the final Today layout. Frame 11 shows the subsequent ordering at a scrolled location and label containment. Frame 09 shows that an AX5 initial viewport is largely header/status/title; it does not establish an action on the first screen. The source comment claiming actions stay on the first screen at large sizes is stronger than the frames support. The gain actually shown is actions **before lengthy notes**, reachable by scrolling.

Expanded notes are useful explanations, but the current payload includes several long general scope/implementation notices. This review does not request a new warning system or hide errors. Retain reasons and keep the useful action before them as implemented; assess the final frame after copy corrections rather than claiming a measured first-use speed win. Full notes below the visible viewport remain accessible by scrolling; these still images cannot verify VoiceOver order.

Re-capture one final default-size Today empty state with the latest ordering, plus the corrected company empty state and an HTTP-200 source/storage-warning hub. Preserve the AX5 action/label and stacked-status evidence. Generic builds, screenshot inspection and existing scripted checks do not demonstrate first useful real-company research, actual user comprehension/retention, current source availability or physical-device quality.
