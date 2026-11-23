# CLAUDE-77 result: listen to a portfolio or watchlist briefing

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-portfolio-audio-77` from `e6d6826`.

Not changed or used:
- brokerage, owner networking, portfolio views or backend;
- microphone, uploads, models, paid calls, saved or shareable audio files, or custom voices;
- signing, installation, or a new simulator run.

## Files

- **`App/InvestorDigestViews.swift`:**
  - **Foundation:** new `DigestBriefingScript`.
  - **iOS:** new `DigestSpeechSession`, an app-wide `AVSpeechSynthesizer` using `AVAudioSession`.
  - **View:** a **Listen** block in `InvestorDigestView` with Play, Pause, Resume and Stop controls and a transcript with source links.
- **`App/Info.plist`:** `UIBackgroundModes` = `audio`, so speech can continue on the lock screen.
- **`tests/native/investor_digest_check.swift`:** a new briefing-script section.
- **`tests/native/check_investor_digest.py`** (new): the digest check had no runner. It compiles the Foundation sources, the digest file, and the production display-name block from `CompanyViews.swift`.
- **`tests/native/check_digest_audio_static.py`** (new): source-only audio checks.

## Behavior (Updates → Watchlist digest / a portfolio's Portfolio updates)

### Listen block

- Appears under "N events · N companies" for the selected day and scope.
- **Availability line:** "Listen · 2 updates · about 1 min · on-device voice", or "Fictional sample briefing · …" in sample mode.
- **Empty day:** with no usable disclosures it reads "Nothing to read aloud for this date." and offers no Play.

### Script (deterministic)

The script is built from the exact entries the digest shows for that day and scope. Each entry has a transcript line and a spoken line.

- **Intro:** "Kea briefing for Nov 19, 2026, your watchlist (or your portfolio Core). 2 updates, most material first."
- **Updates:** ordered by the digest's materiality ranking (earnings releases and monthly revenue first, then periodic reports and material notices, officer notices, other forms, then issuer headlines). At most 8 are read; the rest are pointed to: "2 more updates are in the written digest."
- **Each update:**
  - "NVIDIA (NVDA): Quarterly earnings release."
  - Only for figures the digest verified (CLAUDE-75), the exact quarters and the revenue and EPS pairs.
  - Spoken figures are written out: "57.01 billion US dollars", "up 62.5 percent year over year", "330.98 billion New Taiwan dollars".
  - Headlines keep their publisher.
  - Updates without figures say only their title; nothing else is guessed.
- **Closing:** "Original sources are linked in the transcript. End of briefing."
- **Sample mode:** the intro and every update begin "Fictional sample." in both speech and transcript, with no sources or figures, ending "End of the fictional sample briefing."
- **No advice:** no opinions or recommendations.

### Controls

- **Play** starts speech only when tapped. It never starts by itself.
- While speaking: **Pause** and **Stop**. While paused: **Resume** and **Stop**. After finishing: **Play again**.
- The line being spoken is emphasized in the transcript.

### Transcript

- In a **Transcript** disclosure, each update's text has its original source beside it: **Original SEC filing**, or **Read issuer update** for headlines.
- While a briefing plays, the transcript shows the script being spoken, even if the digest refreshes.

### Audio and lifecycle

- **One session:** a single app-wide on-device synthesizer (`DigestSpeechSession.shared`) with `.playback` / `.spokenAudio`.
  - It deactivates with `notifyOthersOnDeactivation` on Stop or finish.
  - It uses the device's current-language voice.
- **Stopping:**
  - changing the day, portfolio, watchlist scope, sample mode or private session stops speech, and it never restarts;
  - opening another digest stops speech from a different scope;
  - leaving the digest stops it.
- **Interruptions:** a call or Siri pauses speech, and resuming is always the reader's choice.
- **Lock screen:** speech can continue on the lock screen with `UIBackgroundModes` audio. There are no lock-screen media controls; no Now Playing integration was added.

## Checks

- **`python3 tests/native/check_investor_digest.py`: passed** (earlier digest and figure cases plus the new script cases). The script cases cover:
  - **Determinism and order:** the earnings release first, then the periodic report.
  - **Exact text:** the intro and the NVIDIA transcript text.
  - **Spoken forms:** currency and scale, "up"/"down" percent, per-share, the period line.
  - **Sources and gaps:** each update's source, and no figures for a 10-Q.
  - **Closing and timing:** the closing text, counts and minutes.
  - **Empty day:** no script.
  - **Monthly:** the TSMC monthly script with a portfolio scope.
  - **Spoken helper:** cases for negatives, reported millions and small amounts.
  - **Sample:** fictional labels on every spoken and written update, with no sources.
  - **Length and headlines:** the 8-update cap with an omitted count; headline attribution.
- **`python3 tests/native/check_digest_audio_static.py`: passed (source-only).** It checks:
  - one synthesizer with the `.playback` / `.spokenAudio` category;
  - none of: recording categories, `AVAudioRecorder`, `AVAudioFile`, file writes, microphone permission, custom or personal voices, uploads or network calls;
  - Play is a single button action, `continueSpeaking` exists only in `resume()`, and the interruption handler pauses and never resumes;
  - speech stops on the scope/day key change and on disappearance, and the key includes session, sample, portfolio, watched symbols and day;
  - the empty-day text;
  - `UIBackgroundModes == ["audio"]` with no microphone or speech-recognition keys.
- **Mutation sanity:** each of these made a check fail, and the file was restored afterwards:
  - removing the fictional label;
  - ordering by ticker instead of materiality;
  - auto-resuming after an interruption;
  - not stopping on a scope or day change.
- **Other checks:**
  - `plutil -lint App/Info.plist` passed.
  - `python3 scripts/check_owner_native.py` passed.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with and without `-D DEBUG`, with zero warnings.

## Gaps (for root's batched simulator/device check)

- **Audio is unverified.** Background, lock-screen and interruption behavior are only checked statically. Nothing here played audio, locked the screen, received a call or Siri interruption, or confirmed that the system keeps speaking in the background with this Info.plist.
- **Leaving the digest:** whether opening a source in the full-screen browser counts as the digest "disappearing" (which would stop speech) wasn't observed. The transcript and controls are unaffected either way.
- **Lock screen:** there are no lock-screen or Control Center media controls. Stopping or pausing needs the app.
- **Voice and timing:** voice quality and pronunciation of tickers and company names depend on the device's installed voices. The minutes estimate assumes about 150 words a minute.
- **App Store review:** the audio background mode must stay justified by this briefing feature.
