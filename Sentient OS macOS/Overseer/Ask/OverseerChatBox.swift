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
//  At rest the box is a small glass circle with three nodes around it (OverseerDock.swift). It
//  swells into the bar on hover (or on a click, with "Press to open the box" on), and stays open
//  while there's anything in it: a draft, the conversation, a panel, a question from Sidekick.
//  Once the pointer has been away a moment it shrinks back into the circle.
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
    private var glow: Double { replyGlow ? 1 : (coordinator.run.isRunning || OverseerFastPath.shared.thinking || OverseerVoice.shared.preparingReply ? 0.45 : 0) }

    @AppStorage(Dock.pressKey) private var pressToExpand = false
    @Namespace private var glassSpace
    /// The bar is in the tree (opening, open or closing back into the circle).
    @State private var barMounted = false
    /// The shell's shape: the circle (false) or the bar (true).
    @State private var expanded = false
    @State private var barShown = false
    @State private var barToken = 0
    /// The pointer is over the box (or, open, over a node or panel), or was a moment ago.
    @State private var engaged = false
    @State private var hovered: Set<String> = []
    @State private var leaveToken = 0
    @State private var panel: OverseerPanel?
    /// The node under the pointer (its name shows above it).
    @State private var hoverNode: String?
    @State private var barWidth: CGFloat = 640
    @State private var localFocus = 0
    /// Esc while he's talking, wherever the keyboard is (after a question it's in the field, so
    /// the sky never saw the key).
    @State private var escMonitor: Any?
    /// Past the first frame on screen (before that the box takes its state without animating).
    @State private var settled = false
    /// Anything that keeps the bar open whatever the pointer does.
    private var holds: Bool {
        chatOpen || panel != nil || coordinator.run.recovery.isPending
            || !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var wantsBar: Bool { holds || engaged }
    private var cardCount: Int { OverseerWidgets.shown(cards).count }

    var body: some View {
        // The panel sits above the glass group, not in it: inside, liquid glass would draw over it.
        VStack(spacing: 12) {
            panelBubble
            SidekickGlassGroup(spacing: Dock.blend) {
                VStack(spacing: 0) {
                    if barMounted {
                        HStack(spacing: 6) { Spacer(); tab; replayButton; Spacer() }
                            .opacity(barShown ? 1 : 0)
                            .allowsHitTesting(barShown)
                    }
                    shell
                }
            }
            // Names and badges above the glass, never blended with or drawn under it.
            .overlay(alignment: .bottom) { decorations }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = min(640, $0) }
        // A zero-size probe: an AppKit view as big as the box would take clicks meant for the sky.
        .background(SidekickWindowPresence(requiresKeyWindow: true) { active in
            presentation.windowActive = active
            OverseerVoice.shared.windowActive = active
            updateFocus()
        }.frame(width: 0, height: 0))
        .onChange(of: wantsBar, initial: true) { _, want in setBar(want) }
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
            OverseerVoice.shared.warm()
            // Asked from the sky with one screen, a screenshot would only show the Starchart: skip it
            // (a smaller request, a quicker reply).
            coordinator.run.capturesScreen = { [weak coordinator] in
                !(coordinator?.starchartChatFocused ?? false) || NSScreen.screens.count > 1
            }
            updateFocus()
            Task { @MainActor in settled = true }
            if escMonitor == nil {
                let coordinator = coordinator
                escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53 else { return event }
                    return MainActor.assumeIsolated {
                        // Only with the Starchart in front and him talking; otherwise Esc does what it did.
                        guard coordinator.starchartChatFocused, OverseerVoice.shared.hush() else { return event }
                        return nil
                    }
                }
            }
            // Esc in the sky closes the box's panel (Welcome back, cards, Workspaces) first.
            OverseerKeys.shared.closers["box"] = {
                guard panel != nil else { return false }
                closePanel()
                return true
            }
        }
        .onChange(of: chatOpen, initial: true) { _, open in
            OverseerSpeech.shared.lineHidden = open
            if open != grown { animate(open) }
            if open && panel != nil { closePanel() }
            updateFocus()
        }
        .onChange(of: isPresented) { _, _ in updateFocus(); greet() }
        #if DEBUG
        // DEBUG (Scripts/profile_overseer_ask.sh): open the box so its composer can take the question.
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.overseeros.debug.openBox"))) { _ in
            if isPresented { OverseerKeys.shared.focusRequest &+= 1 }
        }
        #endif
        // The first keystroke of a question: start loading the voice while it's typed (no AI call;
        // it unloads again after 3 idle minutes if nothing is sent).
        .onChange(of: conversation.draft.isEmpty) { _, empty in
            if !empty, isPresented { OverseerVoice.shared.prepareForReply() }
        }
        // A click on the reply line under the Overseer: the conversation opens.
        .onChange(of: OverseerKeys.shared.conversationRequest) { _, _ in
            guard isPresented else { return }
            setChat(true)
        }
        // "/" in the sky: the bar opens (if it was a circle) and its field takes the keyboard.
        .onChange(of: OverseerKeys.shared.focusRequest) { _, _ in
            guard isPresented else { return }
            if wantsBar { localFocus &+= 1 } else { engaged = true }
        }
        .onChange(of: recorder.briefing?.away.from) { _, _ in greet() }
        .onChange(of: presentation.windowActive) { _, _ in greet() }
        .onDisappear {
            OverseerKeys.shared.closers["box"] = nil
            if let escMonitor { NSEvent.removeMonitor(escMonitor) }
            escMonitor = nil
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
            // An answer to the notch is spoken from the notch instead, and never typed here.
            if isPresented, !OverseerVoice.shared.askedFromNotch, Date().timeIntervalSince(event.createdAt) < 60 {
                OverseerVoice.shared.sayAnswer(event.text)
            }
            replyGlow = true
            glowToken &+= 1
            let token = glowToken
            Task {
                try? await Task.sleep(for: Motion.glowHold)
                if glowToken == token { replyGlow = false }
            }
        }
    }

    /// One glass shape that is the circle at rest and the bar open. The bar is laid out at its full
    /// width throughout and the shape reveals it as it grows, so nothing reflows mid-animation.
    private var shell: some View {
        let radius = expanded ? Motion.radius : Dock.circle / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .bottom) {
            if barMounted {
                bar.frame(width: barWidth)
                    .opacity(barShown ? 1 : 0)
                    .allowsHitTesting(expanded)
            }
            if !expanded { circleFace.transition(.opacity) }
        }
        .frame(width: expanded ? barWidth : Dock.circle, height: expanded ? nil : Dock.circle, alignment: .bottom)
        .clipShape(shape)
        .sidekickGlass(radius: radius, prominent: true, tint: .black.opacity(0.55), morph: ("shell", glassSpace))
        .shadow(color: .black.opacity(0.13), radius: 18, y: 12)
        .overlay { OverseerReplyGlow(strength: glow, animating: glow > 0 && !reduced, radius: radius) }
        .animation(glow > 0 ? Motion.glowIn : Motion.glowOut, value: glow)
        .onHover { region("shell", $0) }
        .overlay { absorbedNodes }
        .overlay(alignment: .bottomLeading) { workspacesNode }
    }

    /// The bar: the conversation (when open), the widgets, the field.
    private var bar: some View {
        VStack(spacing: 0) {
            if mounted { conversationArea }
            // Welcome back and the proactive cards, folded away while you type.
            if showsWidgets {
                OverseerWidgets(coordinator: coordinator, cards: cards, open: openPanel)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            SidekickComposer(coordinator: coordinator, presentation: presentation, isPresented: isPresented,
                             onAccepted: { OverseerVoice.shared.stop(); OverseerVoice.shared.noteAsk(fromNotch: false); ownSend = true },
                             focusRequest: focusRequest &+ localFocus,
                             placeholder: "Ask the Overseer…", autoFocus: false, bare: true,
                             intercept: { OverseerFastPath.shared.take($0, coordinator: coordinator) },
                             held: OverseerFastPath.shared.thinking)
        }
        .animation(reduced ? nil : Motion.widgets, value: showsWidgets)
    }

    /// The circle at rest: a chat bubble, and a dot when there's something unread.
    private var circleFace: some View {
        Button { engaged = true } label: {
            Image(systemName: "bubble.left.fill").font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.Ink.statusInk)
                .frame(width: Dock.circle, height: Dock.circle)
                .overlay(alignment: .topTrailing) {
                    if conversation.unreadCount > 0 {
                        Circle().fill(SidekickStyle.accent).frame(width: 7, height: 7).offset(x: -10, y: 10)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(pressToExpand ? "Ask the Overseer (click to open)" : "Ask the Overseer")
        .accessibilityLabel("Ask the Overseer")
    }

    /// Welcome back and the cards around the circle; taken into the bar (they become its widgets)
    /// as it opens.
    private var absorbedNodes: some View {
        ZStack {
            // Removed (not faded) as the bar opens: liquid glass draws its children itself, so a
            // faded node would still show; removed, its glass melts into the bar's.
            if recorder.briefing != nil && !expanded {
                DockNode(icon: "sunrise", label: "Welcome back", morph: ("welcome", glassSpace),
                         action: { openPanel(.welcome) }, hoverChanged: { region("welcome", $0) })
                    .offset(Dock.around(Dock.welcomeAngle))
                    .transition(absorb(Dock.around(Dock.welcomeAngle)))
            }
            if cardCount > 0 && !expanded {
                DockNode(icon: "sparkles", label: "Proactive cards", morph: ("cards", glassSpace),
                         action: { openPanel(.cards(nil)) }, hoverChanged: { region("cards", $0) })
                    .offset(Dock.around(Dock.cardsAngle))
                    .transition(absorb(Dock.around(Dock.cardsAngle)))
            }
        }
        .frame(width: 0, height: 0)
    }

    /// Workspaces: on the arc at rest; just outside the bar's bottom-left corner when it's open.
    private var workspacesNode: some View {
        let rest = Dock.around(Dock.workspacesAngle)
        let at = expanded ? Dock.workspacesBeside
            : CGSize(width: Dock.circle / 2 + rest.width, height: -Dock.circle / 2 + rest.height)
        return DockNode(icon: WorkspaceManager.shared.busy != nil ? "arrow.triangle.2.circlepath" : "square.stack.3d.up",
                        label: "Workspaces", morph: ("workspaces", glassSpace),
                        action: { openPanel(.workspaces) }, hoverChanged: { region("workspaces", $0) })
            .offset(at)
            .frame(width: 0, height: 0)
    }

    /// A node's centre, from the bottom centre of the glass group (the bottom of the shell).
    private func nodeCenter(_ id: String) -> CGSize? {
        func around(_ angle: Double) -> CGSize {
            let o = Dock.around(angle)
            return CGSize(width: o.width, height: -Dock.circle / 2 + o.height)
        }
        switch id {
        case "welcome": return recorder.briefing != nil && !expanded ? around(Dock.welcomeAngle) : nil
        case "cards": return cardCount > 0 && !expanded ? around(Dock.cardsAngle) : nil
        case "workspaces":
            return expanded ? CGSize(width: -barWidth / 2 + Dock.workspacesBeside.width, height: Dock.workspacesBeside.height)
                : around(Dock.workspacesAngle)
        default: return nil
        }
    }

    /// Each node's badge, and the name of the one under the pointer bubbling up above it.
    private var decorations: some View {
        ZStack {
            ForEach(["workspaces", "welcome", "cards"], id: \.self) { id in
                if let c = nodeCenter(id) {
                    let count = badge(id)
                    if count > 0 {
                        DockBadge(count: count)
                            .offset(x: c.width + Dock.node / 2 - 3, y: c.height - Dock.node / 2 + 3)
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    }
                    if hoverNode == id {
                        DockLabel(text: label(id))
                            .frame(width: 0, height: 0, alignment: .bottom)
                            .offset(x: c.width, y: c.height - Dock.node / 2 - 7)
                            .transition(reduced ? .opacity : .scale(scale: 0.5, anchor: .bottom)
                                .combined(with: .opacity).combined(with: .offset(y: 8)))
                    }
                }
            }
        }
        .frame(width: 0, height: 0)
        .animation(reduced ? .easeOut(duration: 0.12) : Dock.label, value: hoverNode)
        .animation(Dock.label, value: [badge("workspaces"), badge("welcome"), badge("cards")])
    }

    private func label(_ id: String) -> String {
        switch id {
        case "welcome": return "Welcome back"
        case "cards": return cardCount == 1 ? "1 proactive card" : "\(cardCount) proactive cards"
        default: return "Workspaces"
        }
    }

    // MARK: What's new on each node, cleared once seen

    @AppStorage("overseer.dock.seenWelcome") private var seenWelcome: Double = 0
    @AppStorage("overseer.dock.seenCards") private var seenCardsRaw = ""
    @State private var seenRestore = ""
    private var seenCards: Set<String> { Set(seenCardsRaw.split(separator: "\n").map(String.init)) }
    /// The latest restore, if it had trouble (a window not placed, an app or document missing).
    private var restoreKey: String? {
        guard let last = WorkspaceManager.shared.lastReport else { return nil }
        let r = last.report
        guard !r.unplaced.isEmpty || !r.missingApps.isEmpty || r.missingDocuments > 0 || !r.accessibility else { return nil }
        return "\(last.id)\(r)"
    }

    private func badge(_ id: String) -> Int {
        switch id {
        case "welcome":
            guard let b = recorder.briefing, b.away.from.timeIntervalSince1970 != seenWelcome else { return 0 }
            return max(1, b.count)
        case "cards":
            let seen = seenCards
            return OverseerWidgets.shown(cards).filter { !seen.contains($0.id) }.count
        default:
            return restoreKey != nil && restoreKey != seenRestore ? 1 : 0
        }
    }

    private func markSeen(_ panel: OverseerPanel) {
        switch panel {
        case .welcome: if let b = recorder.briefing { seenWelcome = b.away.from.timeIntervalSince1970 }
        case .cards(let id): if let id { markCardSeen(id) }
        case .workspaces: seenRestore = restoreKey ?? ""
        }
    }

    private func markCardSeen(_ id: String) {
        let live = Set(OverseerWidgets.shown(cards).map(\.id))
        var seen = seenCards.intersection(live)
        guard !seen.contains(id) else { return }
        seen.insert(id)
        seenCardsRaw = seen.sorted().joined(separator: "\n")
    }

    /// A node sinking into the bar (or back out of it): toward the middle, shrinking.
    private func absorb(_ from: CGSize) -> AnyTransition {
        reduced ? .opacity : .scale(scale: 0.3).combined(with: .opacity)
            .combined(with: .offset(x: -from.width * 0.8, y: -from.height * 0.8))
    }

    /// The open panel, bubbling up out of the box.
    @ViewBuilder private var panelBubble: some View {
        if let panel {
            panelContent(panel)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
                .onHover { region("panel", $0) }
                .environment(\.colorScheme, .dark)
                .transition(reduced ? .opacity : .scale(scale: 0.35, anchor: .bottom).combined(with: .opacity))
                .id(panel)
        }
    }

    @ViewBuilder private func panelContent(_ panel: OverseerPanel) -> some View {
        switch panel {
        case .welcome:
            if let briefing = recorder.briefing {
                WelcomeBackPanel(briefing: briefing, keepsOnDismiss: true) { closePanel() }.fixedSize(horizontal: false, vertical: true)
            }
        case .cards(let id):
            OverseerCardsPanel(cards: cards, coordinator: coordinator,
                               current: id ?? OverseerWidgets.shown(cards).first?.id, close: closePanel,
                               seen: markCardSeen)
                .frame(width: 380).fixedSize(horizontal: false, vertical: true)
        case .workspaces:
            WorkspacesPanel { closePanel() }
                .frame(width: 380).frame(maxHeight: 380)
                .background(Theme.Ink.cardBG)
        }
    }

    private func openPanel(_ next: OverseerPanel) {
        if chatOpen { setChat(false) }
        markSeen(next)
        withAnimation(reduced ? Motion.reduced : Dock.panel) { panel = panel == next ? nil : next }
    }

    private func closePanel() {
        hovered.remove("panel")
        withAnimation(reduced ? Motion.reduced : Dock.panel) { panel = nil }
    }

    /// The pointer entering or leaving part of the box. At rest only the circle itself opens it
    /// (and only in hover mode); open, the nodes and panel count as part of it too.
    private func region(_ id: String, _ inside: Bool) {
        if id != "shell" && id != "panel" {
            if inside { hoverNode = id } else if hoverNode == id { hoverNode = nil }
        }
        if inside {
            hovered.insert(id)
            leaveToken &+= 1
            if expanded || (id == "shell" && !pressToExpand) { engaged = true }
        } else {
            hovered.remove(id)
            guard hovered.isEmpty else { return }
            leaveToken &+= 1
            let token = leaveToken
            Task { @MainActor in
                try? await Task.sleep(for: pressToExpand ? Dock.pressGrace : Dock.hoverGrace)
                if leaveToken == token && hovered.isEmpty { engaged = false }
            }
        }
    }

    /// The circle swelling into the bar, or shrinking back.
    private func setBar(_ open: Bool) {
        barToken &+= 1
        let token = barToken
        if open {
            if expanded && barMounted {
                withAnimation(reduced ? Motion.reduced : Dock.contentIn) { barShown = true }
                return
            }
            // Coming back to the Starchart with the conversation open: already open, no swell.
            if !settled { barMounted = true; expanded = true; barShown = true; return }
            barMounted = true
            // Mounted at rest this frame, grown from the next, so the swell starts from the circle.
            Task { @MainActor in
                guard barToken == token else { return }
                withAnimation(reduced ? Motion.reduced : Dock.open) { expanded = true }
                withAnimation(reduced ? Motion.reduced : Dock.contentIn) { barShown = true }
                localFocus &+= 1
            }
        } else {
            withAnimation(reduced ? Motion.reduced : Dock.contentOut) { barShown = false }
            withAnimation(reduced ? Motion.reduced : Dock.close) { expanded = false } completion: {
                // Gone from the tree once it's a circle again.
                if barToken == token && !expanded { barMounted = false }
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

    /// Beside the tab: hear the last thing the Overseer said again (it's typed again too).
    @ViewBuilder private var replayButton: some View {
        if OverseerVoice.shared.lastSaid != nil {
            Button { OverseerVoice.shared.replay() } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.Ink.body)
                    .frame(width: 26, height: 24)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)
                        .fill(Theme.Ink.cardBG.opacity(0.85)))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(OverseerVoice.shared.isTalking)
            .opacity(OverseerVoice.shared.isTalking ? 0.5 : 1)
            .help("Hear the Overseer's last reply again")
            .accessibilityLabel("Replay the last reply")
        }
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
    var radius: CGFloat = OverseerChatBox.Motion.radius

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animating)) { context in
            let angle = Angle.degrees(animating ? (context.date.timeIntervalSinceReferenceDate * 40).truncatingRemainder(dividingBy: 360) : 0)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let gradient = AngularGradient(colors: GlowHalo.stops, center: .center, angle: angle)
            ZStack {
                shape.strokeBorder(gradient, lineWidth: 6).blur(radius: 9).opacity(0.55)
                shape.strokeBorder(gradient, lineWidth: 1.25)
            }
            // Drawn by the GPU. Otherwise SwiftUI paints the conic gradient and its blur on the CPU,
            // on the main thread, 30 times a second while he thinks: profiled at 77-101 ms stalls
            // (rgba64_shade_conic_RGB), which froze the sky. The padding keeps the blur inside the group.
            .padding(24).drawingGroup().padding(-24)
        }
        .opacity(strength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
