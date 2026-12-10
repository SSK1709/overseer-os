//
//  OverseerNotchSpeakButton.swift
//  Sentient OS macOS
//
//  The notch's speaker button (Ask the Overseer): answers to questions asked from the notch are
//  spoken aloud, never typed in the Starchart; this turns that off and back on, and turning it off
//  stops an answer mid-sentence. Shown beside the microphone in the notch's first prompt and in
//  its reply row, only while the voice is on and set up.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md (The voice)
//

import SwiftUI

struct OverseerNotchSpeakButton: View {
    @AppStorage(OverseerVoice.notchKey) private var speaksAnswers = true
    @AppStorage(OverseerVoice.enabledKey) private var speakReplies = true

    var body: some View {
        if speakReplies && OverseerVoice.shared.installed {
            Button {
                speaksAnswers.toggle()
                if !speaksAnswers { OverseerVoice.shared.stopAudio() }
            } label: {
                Image(systemName: speaksAnswers ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(speaksAnswers ? 0.85 : 0.5))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(speaksAnswers ? "Stop the Overseer speaking answers aloud" : "Let the Overseer speak answers aloud")
            .accessibilityLabel(speaksAnswers ? "Stop speaking answers" : "Speak answers")
            .accessibilityIdentifier("sidekick.notch.speak")
        }
    }
}
