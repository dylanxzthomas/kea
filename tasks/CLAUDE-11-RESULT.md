# CLAUDE-11 result: first-read acceptance after exact-reference motion

Executed November 19, 2026 on branch `claude/first-read-acceptance-11` from root's integrated `9878b8a`. Not merged, pushed or published. No SEC request, model call or paid data.

**One presentation change, in `App/CompanyViews.swift`:** the company hero shows the ticker only, and the SEC CIK moved to Sources › Coverage as a "SEC issuer (CIK)" row (monospaced, selectable). No other defect was observed, so no other file changed. Task-10 recordings are untouched.

## 1. Release first-use route (fresh install, iPhone 17, unsigned Release simulator build)

| Step | Observed | Frame |
|---|---|---|
| Welcome → **Explore sample research** | Opens the NVDA sample brief directly. The "Sample" banner states it describes an imaginary company, not NVIDIA. No signup, paywall or account step. | 02 |
| **Sources in this brief** | Evidence sheet with E1/E2 chips; "Source E1 · No real source · fictional"; fictional text kicker | 03 |
| Done → return | Back in the brief at the same place | — |
| Welcome → **Connect research → Cancel** (second fresh install) | The sheet shows Cancel (08). After Cancel, the welcome screen returns; the stored state has `onboardingComplete: false` and no `mode` key, so connected mode was not selected. | 08 |

A fictional tutorial is not a real research activation; none is claimed.

## 2. Release launch recording (simulator)

**Method:**
- The app was fresh-installed and terminated, so no process was running.
- `simctl io recordVideo` started on the Home screen (Research icon on page 2), then the icon was tapped.
- The recorder writes a frame only when the screen changes.
- Frame times are the decoded presentation timestamps, measured from the start of the recording.

**Definitions:**
- **Launch transition start:** the first frame where the icon zoom begins.
- **First readable content:** the first frame with legible app text (the welcome headline). The welcome screen fades in, so this frame is partly faded.
- **Settled:** the frame after which the content stops changing.

| Trial | Launch transition start | Black app window | First readable content | Settled | Notes |
|---|---|---|---|---|---|
| A (`rec-01-release-launch-from-home.mp4`, frames 01) | 2.783 s | 2.82 → 13.88 s | 13.88 s (faint) → **13.92 s** legible | 14.11 s | ≈ **11.1 s** from the start of the launch transition to first content |
| B (earlier, same installed build) | 3.223 s | 3.30 → 19.52 s | 19.62 s | 19.76 s | ≈ 16.4 s |
| C (first fresh launch after install) | 6.462 s | 6.46 → >11.65 s | not reached before stop | — | Recording ended at 11.65 s; the welcome screen was visible in a later capture |
| Excluded | — | — | — | — | My first tap started a Calendar launch; that run measured Calendar, not this app |

**What the system log shows:** during the long black window the system's own launch-measurement records bracket a period inside the app process. In trial A:
- the process handshake was at 10:31:14.494;
- the launch measurement ended at 10:31:17.985;
- the tap returned at 10:31:05.752 on the host.

So the process itself started about 8.7 s after the tap, and first content followed its launch-measurement end.

**Interpretation, bounded:** in these recordings the delay sits mostly before the app process starts, not after it renders. That points to simulator or host process-spawn latency rather than the app's first view. It is consistent across three runs but varies widely (8–16 s), and an idle Mac simulator is not a device. It is reported as an observed simulator response, not as app cold-launch performance. Device timing and time to a correct real-company finding are not measured.

## 3. Save → leave → terminate/relaunch → reopen → evidence → return (Release)

1. Scrolled the sample brief to "Two readings", tapped the bookmark, and confirmed the fill. Persisted `saved: ['sample:NVDA:margin-v1']`, mode `demo`. (04)
2. `simctl terminate`, then relaunch.
   - Today shows the NVDA row with Sample, Read and Saved labels; the Saved tab badge is 1.
   - The Saved row shows "Saved Nov 19, 2026", Sample, and "Published Nov 14, 2026".
3. Opened from Saved.
   - It reopened at the same "Two readings" position with "Resumed where you left off · Back to top".
   - E1 still showed as viewed (checkmark) after the relaunch. (05)
4. E2 → evidence sheet "Source E2 · Fictional management commentary" (06) → Done.
   - Same position; E2 is now marked viewed. (07)

This validates the ordinary saved-reader flow on fictional content. It does not prove a saved comparison publication.

## 4. Company identity

**Before:** the hero read "NVDA · CIK 0001045810" under the name.

**After** (10, 11, 13, 14):
- The hero shows the name and ticker only. The Following control and, in samples, the "Sample · fictional" label remain.
- Sources › Coverage starts with "SEC issuer (CIK) 0001045810", next to the "Read original filings on SEC EDGAR" action.
- At AX5 on the 17e the row stacks and the 10-digit value fits on one line.
- Nothing else in the hero was removed, and no sector or business fact was added.

## 5. Connected recovery on a real empty pilot server

**Server:** `python3 -m backend.pilot_api` on 127.0.0.1:8787 over the empty scratch pilot database from task 08 (initialized with `operator_cli init`, nothing seeded), with `SEC_USER_AGENT`/`OPENAI_API_KEY` unset. The feed returned 0 items with "No currently publishable reviewed research for these companies yet."

| State | Observed | Frame |
|---|---|---|
| Today | "Nothing to read yet", then Your companies / Refresh, then all four server notes. Status "Research server · updated 10:36 AM"; no sample content. | 09 |
| Followed NVIDIA, Overview | "No research loaded for NVDA", then prominent **Read original filings on SEC EDGAR** and **Check again**, then the server notes below the actions | 10 |
| Server stopped → Check again | "Couldn't refresh research · Could not connect to the server. This isn't the same as having nothing new." with Try again and the filings link. No samples were substituted and nothing was called current. | 12 |

The EDGAR link was not opened, so no sec.gov request was made. The test server was stopped.

**Observation for root (not changed):** after the failed refresh, the earlier server notes are no longer shown on that page, only the failure message. That is honest, but it means the notes are not "still available" in the failure state. This is store behavior (warnings replaced on failure), which root owns.

## 6. Layout and settings

- **Verified:** the changed hero and Coverage layouts at default size (iPhone 17) and at narrow AX5 (iPhone 17e), in dark appearance.
- **Light appearance:** not verified for this change. The app keeps its own dark default theme, so switching the simulator's system appearance to light did not alter it (confirmed). I did not change the in-app Theme.
- **Restored settings:** both simulators are back to `dark`, `large` text and Reduce Motion `0`, as recorded at the start. No host preferences were touched.
- **Simulator data:**
  - The iPhone 17 was reinstalled twice for fresh-install checks and is now connected to the stopped local server.
  - The 17e kept its sample-mode test data and received the Release build.

## Checks

| Check | Result |
|---|---|
| `python3 scripts/generate_project.py` | 17 sources; project unchanged |
| Generic iOS unsigned Debug and Release builds | BUILD SUCCEEDED, no App warnings |
| Release simulator builds (iPhone 17, 17e) | BUILD SUCCEEDED |
| `git diff --check` | OK |

## Not verified

- VoiceOver, haptics, physical devices, light appearance for the changed rows, and device or Release launch performance beyond the simulator recordings above.
- Any real company publication or saved comparison.
- Opening the EDGAR link (deliberately not tapped).
