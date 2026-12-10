//
//  ProactivePane.swift
//  Sentient OS macOS
//
//  Settings → Sidekick: standing instructions and the speed-vs-intelligence
//  slider (ComputerUseSpeed — the model/effort EVERY computer-use run rides, per engine). The strings
//  persist and autosave. The Sidekick editor writes SidekickMemory.md; its defaults mirror refreshes the editor after
//  agent writes. External edits refresh on appearance and app activation.
//

import SwiftUI

struct ProactivePane: View {
    @AppStorage(CustomInstructions.sidekickKey) private var sidekickContext = ""
    @State private var memoryText = ""
    @State private var memoryError: String?
    @State private var hasUnsavedMemoryEdit = false
    @AppStorage(ComputerUseSpeed.key) private var speedRaw = ComputerUseSpeed.faster.rawValue
    /// The slider drives the subscription engines (ChatGPT and Claude); a custom frontier model
    /// carries ONE reasoning level set in AI Models & Accounts (provider quirks make per-run
    /// tuning unsafe there). Sentient's hosted service manages its own model and effort.
    @AppStorage(ModelBackend.key) private var backendRaw = ModelBackend.chatgpt.rawValue
    @AppStorage(SessionRecorder.appsKey) private var remembersApps = false
    @State private var forgotten = false
    @AppStorage(OverseerFrontDoor.key) private var frontDoor = OverseerFrontDoor.starchart.rawValue
    @AppStorage(Dock.pressKey) private var pressToExpand = false
    @AppStorage(OverseerVoice.enabledKey) private var speakReplies = true
    @AppStorage(OverseerVoice.modelKey) private var voiceModel = ""
    @AppStorage(OverseerQuickReply.key) private var quickReplies = true

    private var backend: ModelBackend { ModelBackend(rawValue: backendRaw) ?? .chatgpt }
    private var sliderLive: Bool { backend == .chatgpt || backend == .claude }

    var body: some View {
        SettingsPane(title: "Sidekick",
                     whisper: "Make everyday help feel like your own.") {
            VStack(alignment: .leading, spacing: 32) {
                SettingsGroup(label: "Custom instructions") {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsProse("Sidekick learns your preferences as you work. Edit its instructions anytime.")
                        SettingsTextBox(placeholder: "Use WhatsApp for messages and Safari for browsing.", text: Binding(
                            get: { memoryText }, set: saveMemory))
                            .frame(height: 104)
                            .accessibilityLabel("Sidekick custom instructions")
                        if let memoryError {
                            Text(memoryError).font(.system(size: 12)).foregroundStyle(.red)
                                .accessibilityLabel("Sidekick memory error: " + memoryError)
                            if hasUnsavedMemoryEdit {
                                Button("Retry saving") { saveMemory(memoryText) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }

                SettingsGroup(label: "Speed & intelligence",
                              description: "Choose how much thought goes into computer tasks.") {
                    VStack(alignment: .leading, spacing: 16) {
                        SpeedIntelligenceSlider(selection: Binding(
                            get: { ComputerUseSpeed(rawValue: speedRaw) ?? .faster },
                            set: { speedRaw = $0.rawValue }))
                            .disabled(!sliderLive)
                            .allowsHitTesting(sliderLive)
                            .opacity(sliderLive ? 1 : 0.4)
                        SettingsProse(sliderLive
                            ? "Faster for everyday tasks. Smarter for the tricky ones."
                            : backend == .sentient
                                ? "Sentient selects the supported model for covered inference. View your allowance in AI Models & Accounts."
                                : "Your custom model uses the reasoning level set in AI Models & Accounts.")
                    }
                }

                SettingsGroup(label: "Ask the Overseer",
                              description: "Sentient can open to the Starchart, where you talk to the Overseer, or to the classic view.") {
                    SettingsRow(title: "Open to",
                                subtitle: "The other is always a button away. The classic view is lighter on battery.") {
                        Picker("Open to", selection: $frontDoor) {
                            ForEach(OverseerFrontDoor.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }
                    SettingToggleLine(title: "Click to open the box",
                                      sub: "At rest the Starchart's box is a small circle. Off, it opens when you point at it; on, it opens when you click it.",
                                      isOn: $pressToExpand)
                    SettingToggleLine(title: "Speak replies",
                                      sub: OverseerVoice.shared.installed
                                        ? "The Overseer says its replies aloud in your voice model, at the Starchart's volume. Everything runs on this Mac."
                                        : "Needs a voice on this Mac. Until then replies are typed only.",
                                      isOn: $speakReplies)
                    let voices = OverseerVoice.models
                    if speakReplies && voices.count > 1 {
                        SettingsRow(title: "Voice",
                                    subtitle: "The voice models set up on this Mac. A new choice is used from the next reply.") {
                            Picker("Voice", selection: Binding(
                                get: { OverseerVoice.model?.name ?? "" },
                                set: { voiceModel = $0 })) {
                                ForEach(voices, id: \.name) { v in
                                    Text(OverseerVoice.label(v.name)).tag(v.name)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 220)
                        }
                    }
                    SettingToggleLine(title: "Quick replies",
                                      sub: "Plain conversation in the Starchart's box gets a fast, light answer in about two seconds. Anything that does something still goes to Sidekick as usual.",
                                      isOn: $quickReplies)
                }

                SettingsGroup(label: "Where you left off",
                              description: "When you come back after a while, Home shows what you were doing and what changed.") {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingToggleLine(title: "Remember apps and documents",
                                          sub: "Also note which apps, windows and documents you use, so Welcome back can reopen them. Kept on this Mac for 14 days, never shared.",
                                          isOn: $remembersApps)
                        HStack(spacing: 10) {
                            SettingsPillButton(title: "Forget what's remembered") {
                                SessionRecorder.shared.forget()
                                forgotten = true
                            }
                            if forgotten {
                                Text("Forgotten.").font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
                            }
                        }
                    }
                }

                Text("Instructions and preferences save automatically.")
                    .font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
            }
        }
        .onAppear(perform: refreshMemory)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshMemory()
        }
        .onChange(of: sidekickContext) { _, value in
            if !hasUnsavedMemoryEdit { memoryText = value; memoryError = nil }
        }
    }

    private func refreshMemory() {
        // Keep a failed save visible and editable; activation must not silently discard it.
        guard !hasUnsavedMemoryEdit else { return }
        do {
            memoryText = try SidekickInstructionStore.read().text
            memoryError = nil
        } catch {
            memoryError = "Couldn’t read Sidekick memory. " + error.localizedDescription
            SidekickDiagnostics.failure(.memoryRead, reason: .readFailed, source: .memoryEditor)
        }
    }

    private func saveMemory(_ text: String) {
        memoryText = text
        hasUnsavedMemoryEdit = true
        do {
            try CustomInstructions.saveSidekick(text)
            hasUnsavedMemoryEdit = false
            memoryError = nil
        } catch {
            memoryError = "Your edit hasn’t been saved. " + error.localizedDescription
            SidekickDiagnostics.failure(.memoryWrite, reason: .writeFailed, source: .memoryEditor)
        }
    }


}

// MARK: - The speed-vs-intelligence slider

/// A compact three-detent slider in the reference's proportions: a THICK pill permanently
/// wearing its own three-stop spectrum (green → cyan → purple) at full strength, the detent
/// dots living inside, and only the white circle moving. Drag or click; the readout underneath
/// names the tier AND the honest spec (GPT-6 Sol · how hard it thinks) — live during a drag.
private struct SpeedIntelligenceSlider: View {
    @Binding var selection: ComputerUseSpeed

    /// The pointer's live position while dragging (nil = resting on the selection's detent).
    @State private var dragFraction: CGFloat?

    private static let width: CGFloat = 300
    private static let trackHeight: CGFloat = 24
    private static let thumb: CGFloat = 28          // slightly proud of the track, like the reference
    /// The slider's own three-stop spectrum: the app green → cyan → purple.
    private static let spectrum = [Theme.Ink.green,
                                   Color(red: 0.13, green: 0.83, blue: 0.93),
                                   Color(red: 0.66, green: 0.33, blue: 0.97)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            track
                .frame(width: Self.width, height: Self.thumb)
            // One line under the pill: the landed tier under the left edge, the honest
            // model spec under the right — both live during a drag.
            HStack(alignment: .firstTextBaseline) {
                Text(hovered.label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                Text(hovered.modelLine)
                    .font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
            }
            .frame(width: Self.width)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed and intelligence")
        .accessibilityValue("\(selection.label), \(selection.modelLine)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection = Self.tier(nearest: min(Self.fraction(of: selection) + 0.5, 1))
            case .decrement: selection = Self.tier(nearest: max(Self.fraction(of: selection) - 0.5, 0))
            @unknown default: break
            }
        }
    }

    private var fraction: CGFloat { dragFraction ?? Self.fraction(of: selection) }
    /// The tier the thumb is nearest RIGHT NOW — previews in the readout mid-drag.
    private var hovered: ComputerUseSpeed { Self.tier(nearest: fraction) }

    private static func fraction(of tier: ComputerUseSpeed) -> CGFloat {
        switch tier {
        case .faster: 0
        case .medium: 0.5
        case .smarter: 1
        }
    }

    private static func tier(nearest f: CGFloat) -> ComputerUseSpeed {
        f < 0.25 ? .faster : (f < 0.75 ? .medium : .smarter)
    }

    private var track: some View {
        let usable = Self.width - Self.thumb
        let center = fraction * usable + Self.thumb / 2
        let gradient = LinearGradient(colors: Self.spectrum,
                                      startPoint: .leading, endPoint: .trailing)

        return ZStack(alignment: .leading) {
            // The permanent spectrum: the whole gradient always dresses the pill at full
            // strength, its glow breathing underneath.
            gradient
                .frame(width: Self.width, height: Self.trackHeight)
                .clipShape(Capsule())
                .blur(radius: 10)
                .opacity(0.4)
            gradient
                .frame(width: Self.width, height: Self.trackHeight)
                .clipShape(Capsule())

            // The detents, living INSIDE the pill.
            ForEach([CGFloat](arrayLiteral: 0, 0.5, 1), id: \.self) { f in
                Circle()
                    .fill(.white.opacity(0.4))
                    .frame(width: 4, height: 4)
                    .offset(x: f * usable + Self.thumb / 2 - 2)
            }

            // The one moving thing.
            Circle()
                .fill(.white)
                .frame(width: Self.thumb, height: Self.thumb)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .offset(x: center - Self.thumb / 2)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let f = min(max((g.location.x - Self.thumb / 2) / usable, 0), 1)
                    withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.85)) {
                        dragFraction = f
                    }
                }
                .onEnded { _ in
                    let landed = hovered
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        selection = landed
                        dragFraction = nil
                    }
                }
        )
    }
}

#Preview("Sidekick pane") {
    ProactivePane()
        .background(Theme.bg)
        .frame(width: 720, height: 760)
}
