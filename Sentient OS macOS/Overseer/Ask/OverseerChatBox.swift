//
//  OverseerChatBox.swift
//  Sentient OS macOS
//
//  Ask the Overseer: the chat box at the bottom of the Starchart. It is Sidekick's own composer
//  over Sidekick's one conversation (the same memory, actions, agents and history as Home and
//  the notch): only where it's drawn differs. A tab attached above the box opens the whole
//  conversation (Sidekick's transcript): the box and the conversation are one glass shape whose
//  top grows upward out of the box and sinks back into it (timings in `Motion`). Closed, the
//  transcript is removed entirely: an AppKit view left over the sky (even a hidden one) would
//  take the sky's clicks. The box is darker glass than Home's, still see-through, and its border
//  glows when the Overseer replies (softer while it works). The Starchart keeps its own
//  SidekickPresentation, so its scroll position never fights Home's.
//  While the box is on screen in the key window, the notch leaves finished replies to it, as it
//  does for Home (CommandCoordinator.starchartChatFocused).
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerChatBox: View {
    let coordinator: CommandCoordinator
    @Bindable var presentation: SidekickPresentation
    /// Home's proactive cards (shared, so a dismissal here is one on Home too).
    let cards: ForYouModel
    /// The Starchart is on screen (Knowledge presented, sky mode).
    var isPresented: Bool
    @Binding var chatOpen: Bool
    var focusRequest: Int
    /// The tallest the full chat may grow (a share of the sky).
    var chatHeight: CGFloat

    /// The conversation growing out of the box, frame by frame.
    enum Motion {
        /// Up out of the box: 0.38 s, the top edge rising and settling with a slight (5 %) spring.
        static let open = Animation.spring(response: 0.38, dampingFraction: 0.8)
        /// Back down into it: 0.26 s, easing in so it speeds up as it sinks.
        static let close = Animation.timingCurve(0.5, 0, 0.75, 0.3, duration: 0.26)
        /// The conversation's text fades in over the last 0.2 s of the rise and out over the first 0.12 s of the fall.
        static let textIn = Animation.easeOut(duration: 0.2).delay(0.14), textOut = Animation.easeIn(duration: 0.12)
        /// Reduce Motion: no rise, a plain 0.14 s fade.
        static let reduced = Animation.easeOut(duration: 0.14)
        /// The reply glow: in over 0.3 s, held 2.6 s after a reply lands, out over 1.2 s.
        static let glowIn = Animation.easeOut(duration: 0.3), glowOut = Animation.easeInOut(duration: 1.2)
        static let glowHold: Duration = .milliseconds(2600)
        static let radius: CGFloat = 18
        /// The widgets folding away as you start typing, and back.
        static let widgets = Animation.spring(response: 0.3, dampingFraction: 0.86)
    }

    @AppStorage(BriefingDeck.key) private var deckRaw = BriefingDeck.defaultRaw
    @State private var recorder = SessionRecorder.shared
    /// Widgets show when there's something to show and the field is empty.
    private var showsWidgets: Bool {
        conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !coordinator.run.recovery.isPending && OverseerWidgets.hasAny(cards)
    }

    @Environment(\.accessibilityReduceMotion) private var reduced
    /// The transcript is in the view tree (opening, open or closing).
    @State private var mounted = false
    /// How far the shape has grown: 0 is the box alone, 1 the whole conversation.
    @State private var grown = false
    @State private var textShown = false
    @State private var replyGlow = false
    @State private var glowToken = 0
    @State private var motionToken = 0
    /// A send from this box also requests navigation (Home scrolls to it). Here the reply is said
    /// under the light instead, so that one request doesn't open the conversation.
    @State private var ownSend = false
    private var conversation: SidekickConversation { coordinator.run.conversation }
    /// Full when a reply lands; softer while the Overseer works.
    private var glow: Double { replyGlow ? 1 : (coordinator.run.isRunning || OverseerFastPath.shared.thinking ? 0.45 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); tab; Spacer() }
            VStack(spacing: 0) {
                if mounted { conversationArea }
                // Welcome back and the proactive cards, folded away while you type.
                if showsWidgets {
                    OverseerWidgets(coordinator: coordinator, cards: cards)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                SidekickComposer(coordinator: coordinator, presentation: presentation, isPresented: isPresented,
                                 onAccepted: { OverseerSpeech.shared.clear(); ownSend = true },
                                 focusRequest: focusRequest,
                                 placeholder: "Ask the Overseer…", autoFocus: false, bare: true,
                                 intercept: { OverseerFastPath.shared.take($0, coordinator: coordinator) },
                                 held: OverseerFastPath.shared.thinking)
            }
            .animation(reduced ? nil : Motion.widgets, value: showsWidgets)
            .sidekickGlass(radius: Motion.radius, prominent: true, tint: .black.opacity(0.55))
            .shadow(color: .black.opacity(0.13), radius: 18, y: 12)
            .overlay { OverseerReplyGlow(strength: glow, animating: glow > 0 && !reduced) }
            .animation(glow > 0 ? Motion.glowIn : Motion.glowOut, value: glow)
        }
        .frame(maxWidth: 640)
        // A zero-size probe: an AppKit view as big as the box would take clicks meant for the sky.
        .background(SidekickWindowPresence(requiresKeyWindow: true) { active in
            presentation.windowActive = active
            updateFocus()
        }.frame(width: 0, height: 0))
        .onAppear {
            presentation.visit(conversation: conversation, running: coordinator.run.isRunning,
                               pending: coordinator.run.recovery.isPending)
            if chatOpen { mounted = true; grown = true; textShown = true }
            // The same cards as Home, loaded here too: with the Starchart as the front door, Home
            // may not have appeared yet.
            cards.coordinator = coordinator
            coordinator.run.proactiveCards = { [weak cards] in cards?.sidekickActions ?? [] }
            cards.ensureVisit(deck: BriefingDeck(rawValue: deckRaw) ?? .real)
            greet()
            // Asked from the sky with one screen, a screenshot would only show the Starchart: skip it
            // (a smaller request, a quicker reply).
            coordinator.run.capturesScreen = { [weak coordinator] in
                !(coordinator?.starchartChatFocused ?? false) || NSScreen.screens.count > 1
            }
            updateFocus()
        }
        .onChange(of: chatOpen, initial: true) { _, open in
            OverseerSpeech.shared.lineHidden = open
            if open != grown { animate(open) }
            updateFocus()
        }
        .onChange(of: isPresented) { _, _ in updateFocus(); greet() }
        .onChange(of: recorder.briefing?.away.from) { _, _ in greet() }
        .onChange(of: presentation.windowActive) { _, _ in greet() }
        .onDisappear {
            coordinator.starchartChatFocused = false
            if chatOpen { conversation.isVisible = false }
        }
        // A question from a running task needs the user: show it.
        .onChange(of: coordinator.run.recovery.content?.id) { _, id in
            if id != nil && isPresented && presentation.windowActive { setChat(true) }
        }
        .onChange(of: conversation.navigationRequest) { _, id in
            if ownSend { ownSend = false; return }
            if id != nil && isPresented { setChat(true) }
        }
        .onChange(of: conversation.previewMessage?.sequence) { _, _ in
            guard let event = conversation.previewMessage?.event, event.kind == .assistantMessage else { return }
            // The Overseer says it under the light (a fresh reply only, not one loaded from history).
            if isPresented, Date().timeIntervalSince(event.createdAt) < 60 { OverseerSpeech.shared.say(event.text) }
            replyGlow = true
            glowToken &+= 1
            let token = glowToken
            Task {
                try? await Task.sleep(for: Motion.glowHold)
                if glowToken == token { replyGlow = false }
            }
        }
    }

    /// The conversation inside the shape, above the field. The transcript keeps its full height
    /// and is revealed by the growing frame, so it's never laid out again mid-animation.
    private var conversationArea: some View {
        VStack(spacing: 0) {
            SidekickTranscript(conversation: conversation, coordinator: coordinator, presentation: presentation,
                               active: isPresented && presentation.windowActive && chatOpen)
                .frame(height: chatHeight)
                .opacity(textShown ? 1 : 0)
            Rectangle().fill(Theme.stroke).frame(height: 1).padding(.horizontal, 16)
                .opacity(textShown ? 1 : 0)
        }
        .frame(height: grown ? chatHeight + 1 : 0, alignment: .bottom)
        .clipped()
        .allowsHitTesting(chatOpen)
        .accessibilityHidden(!chatOpen)
    }

    /// Back after a while, with the sky in front of you: the Overseer says so, once per return.
    private func greet() {
        guard isPresented, presentation.windowActive, !chatOpen, !coordinator.run.isRunning else { return }
        OverseerGreeting.greetIfNew(recorder.briefing)
    }

    private func setChat(_ open: Bool) {
        if chatOpen != open { chatOpen = open }
    }

    private func animate(_ open: Bool) {
        motionToken &+= 1
        let token = motionToken
        if open {
            mounted = true
            // Mounted closed this frame, risen from the next, so the rise starts from the box.
            Task { @MainActor in
                guard motionToken == token else { return }
                withAnimation(reduced ? Motion.reduced : Motion.open) { grown = true }
                withAnimation(reduced ? Motion.reduced : Motion.textIn) { textShown = true }
            }
        } else {
            withAnimation(reduced ? Motion.reduced : Motion.textOut) { textShown = false }
            withAnimation(reduced ? Motion.reduced : Motion.close) { grown = false } completion: {
                // Gone from the tree once closed: nothing of it is left over the sky.
                if motionToken == token && !chatOpen { mounted = false }
            }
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
            let shape = RoundedRectangle(cornerRadius: OverseerChatBox.Motion.radius, style: .continuous)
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
