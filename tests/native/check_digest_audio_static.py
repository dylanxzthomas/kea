"""Static checks for the digest's spoken briefing (CLAUDE-77): audio session, start/stop rules and plist.

This is a source-only check. It does not play audio, exercise background or lock-screen playback,
or simulate interruptions; those need a device or simulator run.
"""
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parents[2]


def main():
    source = (ROOT / "App/InvestorDigestViews.swift").read_text()
    session = source[source.index("final class DigestSpeechSession"):source.index("struct InvestorDigestView")]
    view = source[source.index("struct InvestorDigestView"):]
    root = (ROOT / "App/KeaApp.swift").read_text()
    player = session[session.index("struct BriefingMiniPlayer"):]

    # One app-wide on-device synthesizer using the shared session's playback/spoken-audio category.
    assert "static let shared = DigestSpeechSession()" in session and "override private init()" in session
    assert session.count("AVSpeechSynthesizer()") == 1 and "AVSpeechSynthesizer()" not in view
    assert "setCategory(.playback, mode: .spokenAudio)" in session
    for forbidden in ("setCategory(.record", "setCategory(.playAndRecord", ".playAndRecord", "AVAudioRecorder", "AVAudioFile", "write(to", "requestRecordPermission",
                      "AVSpeechSynthesisVoice(identifier", "personalVoice", "URLSession", "upload"):
        assert forbidden not in source, f"no {forbidden}"

    # Speech starts only from the Play button; nothing starts or resumes it automatically.
    assert len(re.findall(r"speech\.play\(", view)) == 1
    play = view[view.index("speech.play(") - 200:view.index("speech.play(")]
    assert "Button(" in play, "play is only a button action"
    assert "continueSpeaking" in session and session.count("continueSpeaking") == 1
    resume = session[session.index("func resume()"):session.index("func stop()")]
    assert "continueSpeaking" in resume
    interrupted = session[session.index("private func interrupted"):session.index("private func installRemoteControls")]
    assert "pauseSpeaking" in interrupted and "continueSpeaking" not in interrupted and "resume()" not in interrupted
    assert "speech.resume()" in view and view.count("speech.resume()") == 1
    assert ".oldDeviceUnavailable" in session
    for command in ("playCommand", "pauseCommand", "stopCommand", "togglePlayPauseCommand"):
        assert f"register(commands.{command}" in session
    assert "self.playbackID == session" in session and "command.removeTarget(target)" in session
    now_playing = session[session.index("private func updateNowPlaying"):session.index("private func clearRemoteControls")]
    assert 'MPMediaItemPropertyTitle: "Kea briefing"' in now_playing
    assert "MPNowPlayingInfoPropertyExcludeFromSuggestions" in now_playing
    assert "script." not in now_playing and "account." not in now_playing

    # Leaving the digest can keep playing. Only a change to its own scope or explicit playback controls affect it.
    assert ".onChange(of: speechKey) { previous, _ in" in view
    assert "if speech.isCurrent(previous) { speech.stop() }" in view
    assert not re.search(r"\.on(?:Appear|Disappear).*speech", view)
    assert "Button(action: speech.togglePlayback)" in player
    assert '"Stop briefing"' in player and "speech.stop()" in player
    for boundary in ("owner.sessionID", "store.mode"):
        assert f".onChange(of: {boundary}) {{ _, _ in if speech.script != nil {{ speech.stop() }} }}" in root
    key = view[view.index("private var speechKey"):view.index("private var scopeName")]
    for part in ("owner.sessionID", "isSample", "portfolio", "watched", "selectedDay"):
        assert part in key, f"speech key includes {part}"
    # No speech without usable disclosures.
    assert "Nothing to read aloud for this date." in view

    # Lock-screen listening: audio background mode, and no microphone permission.
    with open(ROOT / "App/Info.plist", "rb") as handle:
        info = plistlib.load(handle)
    assert "audio" in info.get("UIBackgroundModes", [])
    assert "NSMicrophoneUsageDescription" not in info and "NSSpeechRecognitionUsageDescription" not in info
    print("Digest audio static checks passed: one playback/spoken-audio synthesizer, Play-only start, no automatic resume, "
          "stop on briefing scope and connection changes, audio background mode, no microphone or recording. Source-only.")


if __name__ == "__main__":
    sys.exit(main())
