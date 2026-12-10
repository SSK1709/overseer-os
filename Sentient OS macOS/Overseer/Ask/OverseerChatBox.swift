//
//  OverseerChatBox.swift
//  Sentient OS macOS
//
//  Ask the Overseer: the chat box at the bottom of the Starchart. It is Sidekick's own composer
//  over Sidekick's one conversation (the same memory, actions, agents and history as Home and
//  the notch): only where it's drawn differs. A tab attached above the box opens the whole
//  conversation (Sidekick's transcript): it bubbles up out of the box and back into it (timings
//  in `Motion`). The panel stays mounted once shown, so opening it never lays out the transcript
//  mid-animation. The box is darker glass than Home's, still see-through, and its border glows
//  when the Overseer replies (softer while it works). The Starchart keeps its own
//  SidekickPresentation, so its scroll position never fights Home's.
//  While the box is on screen in the key window, the notch leaves finished replies to it, as it
//  does for Home (CommandCoordinator.starchartChatFocused).
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerChatBox: View {
    let coordinator: CommandCoordinator
    @Bindable var presentation: SidekickPresentation
    /// The Starchart is on screen (Knowledge presented, sky mode).
    var isPresented: Bool
    @Binding var chatOpen: Bool
    var focusRequest: Int
    /// The tallest the full chat may grow (a share of the sky).
    var chatHeight: CGFloat

    /// The conversation's bubble, frame by frame.
    enum Motion {
        /// Out of the box: 0.36 s, springing just past full size (6 %) and settling.
        static let open = Animation.spring(response: 0.36, dampingFraction: 0.78)
        /// Back into it: 0.24 s, easing in so it speeds up as it's drawn down.
        static let close = Animation.timingCurve(0.55, 0, 0.75, 0.25, duration: 0.24)
        /// Where it starts and ends: 8 % of its height and 94 % of its width, from the box's top edge.
        static let collapsedHeight: CGFloat = 0.08, collapsedWidth: CGFloat = 0.94
        /// Reduce Motion: a plain 0.14 s fade.
        static let reduced = Animation.easeOut(duration: 0.14)
        /// The reply glow: in over 0.3 s, held 2.6 s after a reply lands, out over 1.2 s.
        static let glowIn = Animation.easeOut(duration: 0.3), glowOut = Animation.easeInOut(duration: 1.2)
        static let glowHold: Duration = .milliseconds(2600)
    }

    @Environment(\.accessibilityReduceMotion) private var reduced
    /// Mounted on the first open and kept, so later opens animate an already laid-out panel.
    @State private var panelMounted = false
    @State private var replyGlow = false
    @State private var glowToken = 0
    private var conversation: SidekickConversation { coordinator.run.conversation }
    /// Full when a reply lands; softer while the Overseer works.
    private var glow: Double { replyGlow ? 1 : (coordinator.run.isRunning ? 0.45 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            if panelMounted { panel }
            HStack { Spacer(); tab; Spacer() }
            SidekickComposer(coordinator: coordinator, presentation: presentation, isPresented: isPresented,
                             onAccepted: { setChat(true) },
                             focusRequest: focusRequest,
                             placeholder: "Ask the Overseer…", autoFocus: false,
                             glassTint: .black.opacity(0.55))
                .overlay { OverseerReplyGlow(strength: glow, animating: glow > 0 && !reduced) }
                .animation(glow > 0 ? Motion.glowIn : Motion.glowOut, value: glow)
        }
        .frame(maxWidth: 640)
        .background(SidekickWindowPresence(requiresKeyWindow: true) { active in
            presentation.windowActive = active
            updateFocus()
        })
        .onAppear {
            presentation.visit(conversation: conversation, running: coordinator.run.isRunning,
                               pending: coordinator.run.recovery.isPending)
            if chatOpen { panelMounted = true }
            updateFocus()
        }
        .onChange(of: isPresented) { _, _ in updateFocus() }
        .onChange(of: chatOpen) { _, _ in updateFocus() }
        .onDisappear {
            coordinator.starchartChatFocused = false
            if chatOpen { conversation.isVisible = false }
        }
        // A question from a running task needs the user: show it.
        .onChange(of: coordinator.run.recovery.content?.id) { _, id in
            if id != nil && isPresented && presentation.windowActive { setChat(true) }
        }
        .onChange(of: conversation.navigationRequest) { _, id in
            if id != nil && isPresented { setChat(true) }
        }
        .onChange(of: conversation.previewMessage?.sequence) { _, _ in
            guard conversation.previewMessage?.event.kind == .assistantMessage else { return }
            replyGlow = true
            glowToken &+= 1
            let token = glowToken
            Task {
                try? await Task.sleep(for: Motion.glowHold)
                if glowToken == token { replyGlow = false }
            }
        }
    }

    /// The whole conversation, bubbling out of the box's top edge.
    private var panel: some View {
        SidekickTranscript(conversation: conversation, coordinator: coordinator, presentation: presentation,
                           active: isPresented && presentation.windowActive && chatOpen)
            .frame(height: chatHeight)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.Ink.cardBG.opacity(0.9)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .geometryGroup()
            .scaleEffect(x: chatOpen || reduced ? 1 : Motion.collapsedWidth,
                         y: chatOpen || reduced ? 1 : Motion.collapsedHeight, anchor: .bottom)
            .opacity(chatOpen ? 1 : 0)
            .padding(.bottom, 6)
            // Its space is kept while closed (no layout animates), and passes clicks to the sky.
            .allowsHitTesting(chatOpen)
            .accessibilityHidden(!chatOpen)
            .animation(reduced ? Motion.reduced : (chatOpen ? Motion.open : Motion.close), value: chatOpen)
    }

    private func setChat(_ open: Bool) {
        if open && !panelMounted {
            // Lay the panel out collapsed first, then open it on the next frame.
            panelMounted = true
            Task { @MainActor in chatOpen = true }
        } else {
            chatOpen = open
        }
    }

    /// The tab attached to the top of the box: opens and closes the whole conversation.
    private var tab: some View {
        Button { setChat(!chatOpen) } label: {
            HStack(spacing: 6) {
                Image(systemName: chatOpen ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold))
                Text(chatOpen ? "Hide conversation" : "Conversation").font(.system(size: 11, weight: .medium))
                if !chatOpen && conversation.unreadCount > 0 {
                    Circle().fill(SidekickStyle.accent).frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(Theme.Ink.body)
            .padding(.horizontal, 14).padding(.vertical, 5)
            .background(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)
                .fill(Theme.Ink.cardBG.opacity(0.85)))
            .overlay(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(chatOpen ? "Hide the conversation" : "Show the whole conversation")
        .accessibilityLabel(chatOpen ? "Hide conversation" : "Show conversation")
        .disabled(conversation.messages.isEmpty && !chatOpen && !coordinator.run.isRunning)
        .opacity(conversation.messages.isEmpty && !chatOpen && !coordinator.run.isRunning ? 0.5 : 1)
    }

    private func updateFocus() {
        let showing = isPresented && presentation.windowActive
        if coordinator.starchartChatFocused != showing { coordinator.starchartChatFocused = showing }
        let visible = showing && chatOpen
        if conversation.isVisible != visible { conversation.isVisible = visible }
    }
}

/// The box's border lighting up in Sentient's warm-to-cool colours, turning slowly (30 fps, only
/// while it shows; still under Reduce Motion).
private struct OverseerReplyGlow: View {
    var strength: Double
    var animating: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animating)) { context in
            let angle = Angle.degrees(animating ? (context.date.timeIntervalSinceReferenceDate * 40).truncatingRemainder(dividingBy: 360) : 0)
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            let gradient = AngularGradient(colors: GlowHalo.stops, center: .center, angle: angle)
            ZStack {
                shape.strokeBorder(gradient, lineWidth: 6).blur(radius: 9).opacity(0.55)
                shape.strokeBorder(gradient, lineWidth: 1.25)
            }
        }
        .opacity(strength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
