//
//  NightSkyView.swift
//  Sentient OS macOS
//
//  The Starchart — the Knowledge window's graph view (it's the window's DEFAULT face). Your
//  knowledge base as a private galaxy inside a black hole's accretion disk: each top-level folder
//  is a solar system orbiting the hole (its richest note the star, the rest planets), wikilinks
//  are threads that ignite on hover, and the root README is the black hole itself.
//  TimelineView(.animation) + the StarchartSpace.metal backdrop + a Canvas render (SkyRenderer);
//  an AppKit event catcher gives real pan (two-finger scroll) / zoom (pinch, mouse wheel,
//  ⌘-scroll) / hover / click (a solar system → zoom into it; a planet up close → open the note)
//  / Esc (→ out of the system, then back to the reader). StarchartSound plays its sound design.
//
//  Data: SkyGraph · motion: StarchartOrbits · brain: NightSkyModel · drawing: SkyRenderer.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import SwiftUI
import AppKit

/// What the Starchart can do beyond opening a note (the command surface). Nil in
/// embedded examples and previews, which then stay look-only.
struct SkyCommands {
    var history: (URL) -> Void
    /// Link every source note to the target note.
    var link: (_ sources: [URL], _ target: URL) -> Void
    var ask: ([URL]) -> Void
}

struct NightSkyView: View {
    let vault: KnowledgeVault?
    var vaultLoaded = true       // false only while KnowledgeView's vault scan is still in flight
    @ObservedObject var model: NightSkyModel
    var entranceReady = true
    var isActive = true
    var animationsEnabled = true
    var showsHUD = true
    var takesKeyboardFocus = true
    var onOpen: (URL) -> Void
    var onExit: () -> Void
    var commands: SkyCommands? = nil
    /// Name the presence under the HUD title (the Knowledge window; not embedded examples).
    var showsPresence = true
    /// Play the Starchart's sounds, and zoom into solar systems on click (the Knowledge window).
    /// Embedded examples stay silent and open notes directly.
    var interactive = false
    /// Notes that need the user (AI changes awaiting review): they pulse in the chart.
    var attention: Set<URL> = []
    @State private var scheduler = AgentScheduler.shared
    @State private var volume = StarchartSound.shared.volume
    /// The level to go back to when the speaker is clicked again after muting.
    @State private var levels = NightSkyView.storedLevels()
    @State private var volumeOpen = false
    private var presence: OverseerPresence { OverseerPresence.current() }
    private struct LoadKey: Equatable {
        let root: URL?
        let ready: Bool
        let active: Bool
        let agents: Int          // AgentScheduler.revision: an agent was approved, paused or ran
        let notes: [URL]         // which notes exist: one deleted or reborn (even as another is added) reloads the sky
    }

    /// Read when the obelisk's panel opens, and again whenever an agent changes (not per frame).
    @State private var obeliskReport: AgentObelisk.Report?
    /// The Quick Notes drop-down under "The Starchart" capsule (QuickNotesPanel).
    @State private var quickNotesOpen = false
    @State private var insightsOpen = false
    /// The window can be seen (on this Space, not minimized or covered). Hidden, the sky stops
    /// drawing: it cost about half a CPU core on another desktop. It picks up where it was.
    @State private var windowVisible = true

    private func readObeliskReport() {
        obeliskReport = model.obeliskOpen ? AgentObelisk.report(root: VaultGenerator.vaultRoot,
            home: OutsideAgentSource.homeOverride ?? FileManager.default.homeDirectoryForCurrentUser) : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let graph = model.graph, !graph.nodes.isEmpty {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive || !entranceReady || !animationsEnabled || !windowVisible)) { tl in
                        let hole = model.singularity(size: geo.size)
                        ZStack {
                            // Deep space + the black hole's vortex, rendered per pixel.
                            Rectangle().fill(.black)
                                .colorEffect(ShaderLibrary.starchartSpace(
                                    .float(animationsEnabled ? model.diskPhase : 0),
                                    .float2(hole.center.x, hole.center.y),
                                    .float(hole.radius),
                                    .float(hole.outer),
                                    .float2(model.camera.pan.x, model.camera.pan.y),
                                    .float(StarchartGeometry.roll),
                                    .float(StarchartGeometry.squash),
                                    .float(model.lightEnergy),         // the presence signal
                                    .float3(model.haloColor.x, model.haloColor.y, model.haloColor.z),
                                    .float(model.haloStrength),
                                    .float(model.systemBlend),
                                    .float(model.holeBeat),            // the heartbeat: Sidekick working or waiting
                                    .float4(model.waveUniform.x, model.waveUniform.y, model.waveUniform.z, model.waveUniform.w),
                                    .float3(model.waveColor.x, model.waveColor.y, model.waveColor.z),
                                    StarchartNebula.argument, StarchartNebula.rectArgument,
                                    SkyHour.argument(tl.date)))
                            // Ask the Overseer: its reply, set into the sky (behind the stars and their names).
                            if showsHUD, interactive, isActive && entranceReady {
                                OverseerReplyLine(model: model, size: geo.size, visible: windowVisible)
                                    .opacity(model.arriving ? 0 : 1)
                            }
                            // Rasterized off the main thread: encoding the sky for the GPU on the main
                            // thread was a quarter of its time while zooming.
                            Canvas(rendersAsynchronously: true) { ctx, size in
                                #if DEBUG
                                if !Thread.isMainThread { Log("Starchart: the Canvas closure ran off the main thread") }
                                #endif
                                let t = animationsEnabled ? tl.date.timeIntervalSinceReferenceDate : 0
                                #if DEBUG
                                let c0 = CFAbsoluteTimeGetCurrent()
                                #endif
                                if isActive && entranceReady { model.tick(now: t, size: size) }
                                SkyRenderer.draw(ctx, size: size, model: model, t: t)
                                #if DEBUG
                                let cms = (CFAbsoluteTimeGetCurrent() - c0) * 1000
                                if cms > (model.isMovingCamera ? 6 : 12) { Log(String(format: "Starchart frame: tick + draw took %.1f ms%@", cms, model.isMovingCamera ? " (camera moving)" : "")) }
                                #endif
                                // The arrival comes out of a black screen; while the window's own entrance
                                // plays, the sky waits in black (not on the last frame it showed).
                                let black = interactive && isActive && !entranceReady ? 1 : model.blackout
                                if black > 0.001 {
                                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(black)))
                                }
                            }
                        }
                    }
                    if isActive && entranceReady {
                        SkyEventCatcher(model: model, takesKeyboardFocus: takesKeyboardFocus, onOpen: onOpen, onExit: onExit,
                                        commands: commands)
                            .allowsHitTesting(!model.arriving)
                    }
                    Group {
                        if showsHUD { hud(graph: graph) }
                        if showsHUD, interactive { muteButton }
                        if showsHUD, let commands, isActive && entranceReady { commandBar(commands) }
                    }
                    .opacity(model.arriving ? 0 : 1)
                    .animation(.easeOut(duration: 0.6), value: model.arriving)
                    // The Overseer's line waits for the sky to arrive before it starts typing.
                    .onChange(of: model.arriving || !(isActive && entranceReady), initial: true) { _, hidden in
                        if showsHUD && interactive { OverseerSpeech.shared.held = hidden }
                    }
                    // Animations are scoped to the overlays: a transaction on the whole stack would
                    // also wrap the live sky (TimelineView + shader) on every hover and zoom.
                    .animation(.easeInOut(duration: 0.35), value: model.focusedSystem)
                    .animation(.easeOut(duration: 0.2), value: model.selection)
                    // Its own container, so the panel's animation never wraps the live sky.
                    ZStack {
                        if model.obeliskOpen, let obeliskReport {
                            ObeliskPanel(report: obeliskReport,
                                         onOpen: { url in model.closeObelisk(); model.willOpen(); onOpen(url) },
                                         onClose: { model.closeObelisk() })
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                                .padding(.trailing, 22).padding(.vertical, 60)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: model.obeliskOpen)
                    // An agent run you asked for (or a scheduled one): waiting, running, finished.
                    ZStack {
                        if showsHUD, interactive, isActive && entranceReady {
                            TimelineView(.periodic(from: .now, by: 30)) { context in
                                let cards = scheduler.visibleCards(now: context.date)
                                if !cards.isEmpty {
                                    AgentRunStack(cards: cards,
                                                  onOpenReport: { url in model.willOpen(); onOpen(url) },
                                                  onShowAgent: { id in model.select([id]) })
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                        .padding(.top, 16)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                            }
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: scheduler.cards)
                    ZStack {
                        if model.hoverInfo != nil, let card = model.hoverCardRect(in: geo.size) {
                            SkyHoverCard(info: model.hoverInfo!, width: card.width)
                                .position(x: card.midX, y: card.midY)
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        }
                    }
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.16), value: model.hoverInfo)
                } else if entranceReady && (model.graph != nil || (vaultLoaded && vault == nil)) {
                    emptyState
                } else if interactive && entranceReady {
                    Color.black      // the graph is still building: the arrival starts from black
                } else {
                    Color.clear      // vault scan / graph build in flight — the entrance covers the gap
                }
            }
        }
        .background(Theme.bg)
        .onChange(of: animationsEnabled, initial: true) { _, enabled in model.animates = enabled }
        .onChange(of: interactive, initial: true) { _, on in
            model.soundsEnabled = on; model.systemsZoom = on
            _ = StarchartNebula.image                       // baked once, before the first frame needs it
            StarchartWarmup.run()                           // shaders compiled, fonts loaded, off the animation
            if on { StarchartSound.shared.preload() }      // decoded before the first entrance
            #if DEBUG
            if on { model.installZoomBench() }
            #endif
        }
        .background(SidekickWindowPresence(requiresActiveApp: false) { windowVisible = $0 }.frame(width: 0, height: 0))
        .onChange(of: attention, initial: true) { _, urls in model.setAttention(urls) }
        // The Starchart's entrance and exit (sounds and music), whenever it comes and goes.
        .onChange(of: isActive && entranceReady, initial: true) { _, inside in
            if inside { model.didEnter() } else { model.didExit() }
        }
        .onDisappear { model.didExit() }
        .onChange(of: model.obeliskOpen) { _, open in readObeliskReport(); if open { quickNotesOpen = false; insightsOpen = false } }
        // Esc closes Quick Notes or Insights (OverseerKeys), before the sky's own Esc.
        .onAppear {
            let notes = $quickNotesOpen, insights = $insightsOpen
            OverseerKeys.shared.closers["sky"] = {
                guard notes.wrappedValue || insights.wrappedValue else { return false }
                withAnimation(.bubbleOut) { notes.wrappedValue = false; insights.wrappedValue = false }
                return true
            }
        }
        .onDisappear { OverseerKeys.shared.closers["sky"] = nil }
        .onChange(of: AgentScheduler.shared.revision) { _, _ in if model.obeliskOpen { readObeliskReport() } }
        // Reruns on every sky entry (silent refresh) AND when the vault first arrives — with the
        // Starchart as the window's default, this view mounts before the async vault
        // scan finishes, so the graph must build the moment the vault lands.
        .task(id: LoadKey(root: vault?.root, ready: entranceReady, active: isActive,
                           agents: AgentScheduler.shared.revision, notes: vault?.allNotes.map(\.url) ?? [])) {
            guard entranceReady, isActive else { return }
            await model.load(vault: vault)
            guard let root = vault?.root else { return }
            let insights = await Task.detached(priority: .utility) { KnowledgeInsights.current(root: root) }.value
            guard !Task.isCancelled else { return }
            model.setInsights(insights, root: root)
        }
    }

    // MARK: HUD (whispers — none of it intercepts the cursor)

    private func hud(graph: SkyGraph) -> some View {
        ZStack {
            Color.clear
            VStack(alignment: .leading, spacing: 5) {
                if let s = model.focusedSystem, let name = model.systemName(s) {
                    MonoCaps("The Starchart · Solar system", size: 9, tracking: 3, color: Theme.Ink.label)
                    Text(name)
                        .font(.system(size: 17, design: .serif))
                        .foregroundStyle(Theme.Ink.statusInk.opacity(0.88))
                    if let summary = model.systemSummary(s) {
                        Text(summary)
                            .font(.system(size: 12.5, design: .serif))
                            .foregroundStyle(Theme.Ink.body)
                            .frame(maxWidth: 340, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                } else {
                    MonoCaps("The Starchart", size: 9, tracking: 3, color: Theme.Ink.label)
                    // The Overseer's serif: the sky speaks in his voice; the map's own words are capitals.
                    Text("Your life, from above.")
                        .font(.system(size: 17, design: .serif))
                        .foregroundStyle(Theme.Ink.statusInk.opacity(0.88))
                }
                // The counts, under the title (they were alone in the bottom-left corner).
                MonoCaps(countsLine(graph), size: 8.5, tracking: 2, color: Theme.Ink.label)
                    .padding(.top, 5)
                if showsPresence, let caption = presence.look.caption {
                    let tint = presence.look.halo
                    HStack(spacing: 6) {
                        Circle().fill(Color(red: tint.x, green: tint.y, blue: tint.z)).frame(width: 6, height: 6)
                        MonoCaps(caption, size: 8.5, tracking: 2,
                                 color: Color(red: tint.x, green: tint.y, blue: tint.z).opacity(0.9))
                    }
                    .padding(.top, 4)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 14).padding(.leading, 22)

            if model.selection.isEmpty || commands == nil {
                HStack(spacing: 8) {
                    Image(systemName: "shield").font(.system(size: 9.5)).foregroundStyle(Theme.Ink.label)
                    // Part of the map, so in its capitals (sans is kept for controls).
                    MonoCaps("Private by design", size: 8.5, tracking: 2, color: Theme.Ink.label)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 16)
            }

            if commands != nil && model.selection.isEmpty {
                MonoCaps(model.focusedSystem == nil
                         ? "Click a solar system to zoom in · ⌘-click to select · ⌥-drag to link"
                         : "Click a planet to open it · Esc or click space to zoom out",
                         size: 8.5, tracking: 1.5, color: Theme.Ink.label.opacity(0.8))
                    // Kept to the right of "Private by design" in the middle: in a narrow window
                    // the hints wrap onto a second line instead of running into it.
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 400, alignment: .trailing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, 17).padding(.trailing, 22)
            }
        }
        .allowsHitTesting(false)
    }

    private func countsLine(_ graph: SkyGraph) -> String {
        if let s = model.focusedSystem {
            let bodies = model.members(of: s).count
            let planets = bodies - 1
            return "1 star · \(planets) planet\(planets == 1 ? "" : "s")"
        }
        let systems = model.orbits?.systems.count ?? graph.domains.count
        return "\(graph.nodes.count) notes · \(graph.edges.count) threads · \(systems) solar system\(systems == 1 ? "" : "s")"
    }

    /// The volumes (remembered), top-right: hover the speaker and a slider each for the music, the
    /// effects and the Overseer's voice cascade down out of it, one after another; click it to mute
    /// or unmute everything; plus the way back out of an open solar system.

    private var speakerSymbol: String {
        let level = volume <= 0 ? 0 : max(levels[.music] ?? 1, levels[.effects] ?? 1, levels[.voice] ?? 1)
        switch level {
        case ...0: return "speaker.slash"
        case ..<0.34: return "speaker.wave.1"
        case ..<0.67: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }

    private func setVolume(_ value: Double) {
        let wasMuted = volume <= 0
        volume = value
        StarchartSound.shared.volume = value
        if wasMuted, value > 0, isActive, entranceReady { StarchartSound.shared.startLoop() }
    }

    private func setLevel(_ channel: StarchartSound.Channel, _ value: Double) {
        levels[channel] = value
        StarchartSound.shared.setLevel(channel, value)
        if volume <= 0, value > 0 { setVolume(1) }      // moving a slider while muted turns sound back on
    }

    private func volumeRow(_ channel: StarchartSound.Channel) -> some View {
        HStack(spacing: 8) {
            Image(systemName: channel.symbol)
                .font(.system(size: 10))
                .frame(width: 14)
            Text(channel.title)
                .font(.system(size: 11))
                .frame(width: 56, alignment: .leading)
            Slider(value: Binding(get: { levels[channel] ?? 1 }, set: { setLevel(channel, $0) }), in: 0...1)
                .controlSize(.mini)
                .frame(width: 96)
                .tint(Theme.Ink.statusInk)
                .accessibilityLabel("\(channel.title) volume")
        }
        .foregroundStyle(Theme.Ink.label)
        .opacity(volume <= 0 ? 0.55 : 1)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.Ink.cardBG.opacity(0.85), in: Capsule())
    }

    /// The gap between one volume slider and the next as they cascade.
    static let cascade: Double = 0.055

    static func storedLevels() -> [StarchartSound.Channel: Double] {
        Dictionary(uniqueKeysWithValues: StarchartSound.Channel.allCases.map { ($0, StarchartSound.level($0)) })
    }

    private var muteButton: some View {
        VStack(alignment: .trailing, spacing: 8) {
            // The sliders cascade down out of the speaker while the pointer is over it or them.
            // Only in the view tree while open, so the closed button costs nothing.
            VStack(alignment: .trailing, spacing: 6) {
                Button {
                    setVolume(volume > 0 ? 0 : 1)
                } label: {
                    Image(systemName: speakerSymbol)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.Ink.label)
                        .frame(width: 28, height: 28)
                        .background(Theme.Ink.cardBG.opacity(0.7), in: Circle())
                }
                .buttonStyle(BubbleButtonStyle())
                .help(volume > 0 ? "Mute the Starchart (hover for its volumes)" : "Turn the Starchart's sound back on")
                if volumeOpen {
                    let channels = StarchartSound.Channel.allCases
                    ForEach(Array(channels.enumerated()), id: \.element) { i, channel in
                        volumeRow(channel)
                            .transition(.bubble(.topTrailing, delay: Double(i) * Self.cascade,
                                                outDelay: Double(channels.count - 1 - i) * Self.cascade * 0.6))
                    }
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.bubble) { volumeOpen = inside }
                if inside { levels = Self.storedLevels() }
            }
            if model.focusedSystem != nil {
                Button { model.leaveSystem() } label: {
                    Label("The Starchart", systemImage: "chevron.backward")
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.Ink.cardBG.opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Ink.statusInk)
                .help("Zoom back out to every solar system (Esc)")
                .transition(.opacity)
            }
            QuickNotesCapsule(open: quickNotesOpen) {
                quickNotesOpen.toggle()
                if quickNotesOpen { model.closeObelisk(); insightsOpen = false }
            }
            if quickNotesOpen {
                QuickNotesPanel(onClose: { quickNotesOpen = false })
                    .transition(.bubble(.topTrailing))
            }
            if commands != nil {
                KnowledgeInsightsCapsule(open: insightsOpen, count: model.insights?.count ?? 0) {
                    insightsOpen.toggle()
                    if insightsOpen { model.closeObelisk(); quickNotesOpen = false }
                }
                if insightsOpen {
                    KnowledgeInsightsPanel(onOpen: { url in insightsOpen = false; model.willOpen(); onOpen(url) },
                                           onShow: { urls in insightsOpen = false; model.spotlight(urls, hold: NightSkyModel.insightSpotlightHold) },
                                           onClose: { insightsOpen = false })
                        .transition(.bubble(.topTrailing))
                }
            }
        }
        .animation(.bubble, value: quickNotesOpen)
        .animation(.bubble, value: insightsOpen)
        .animation(.bubble, value: volumeOpen)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 14).padding(.trailing, 18)
    }

    /// Shown while stars are selected: what is picked, and what can be done with it.
    @ViewBuilder
    private func commandBar(_ commands: SkyCommands) -> some View {
        if !model.selection.isEmpty {
            let titles = model.selection.map(model.nodeTitle)
            HStack(spacing: 12) {
                Text(titles.count == 1 ? titles[0] : "\(titles.count) stars selected")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.Ink.statusInk)
                    .lineLimit(1)
                    .help(titles.joined(separator: ", "))
                Button { commands.ask(model.selection) } label: { Label("Ask Sidekick", systemImage: "sparkles") }
                if titles.count == 1, let url = model.selection.first {
                    Button { model.willOpen(); onOpen(url) } label: { Label("Open", systemImage: "doc.plaintext") }
                    Button { commands.history(url) } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                }
                Button { model.clearSelection() } label: { Label("Clear", systemImage: "xmark") }
            }
            .buttonStyle(.borderless)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.Ink.cardBG.opacity(0.94), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 12)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Orb(size: 92, paused: !isActive || !entranceReady)
            Text("Your sky is still forming.")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.Ink.statusInk)
            Text("Once Sentient has read your life, every note becomes a star.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The door (shared by both sides: "Starchart" in the reader, "Reader" in the sky)

/// The mode switch in the titlebar (both KnowledgeView toolbars mount one via SkyDoorToolbarItem).
/// A native toolbar button — same font and glass as its Edit / Reveal in Finder neighbours —
/// wearing the SkyDoorRim so the other mode is discoverable. ⌘⇧G fires whichever door is mounted.
struct SkyDoor: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: icon)
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(SkyDoorStyle())
        .keyboardShortcut("g", modifiers: [.command, .shift])
    }
}

/// The sky through the day: the indigo and nebulae (never the stars) turn a little warmer around
/// sunset, cooler and deeper late at night, and soft rose at dawn; plain by day. Keyframes by hour
/// of the local clock, eased between, worked out once a minute.
enum SkyHour {
    /// (hour, tint): multipliers on red, green, blue.
    static let keys: [(Double, SIMD3<Float>)] = [
        (0, [0.86, 0.94, 1.18]), (4.5, [0.88, 0.95, 1.15]), (6.5, [1.10, 0.98, 0.98]),
        (9, [1, 1, 1]), (16.5, [1, 1, 1]), (19, [1.22, 0.96, 0.84]), (21.5, [1.08, 0.93, 1.00]),
        (23, [0.90, 0.95, 1.14]), (24, [0.86, 0.94, 1.18])]

    static func tint(hour h: Double) -> SIMD3<Float> {
        let h = h.truncatingRemainder(dividingBy: 24)
        for k in 1..<keys.count where h <= keys[k].0 {
            let (h0, a) = keys[k - 1], (h1, b) = keys[k]
            let x = Float((h - h0) / (h1 - h0))
            return a + (b - a) * (x * x * (3 - 2 * x))
        }
        return keys[0].1
    }

    @MainActor private static var cached: (minute: Int, tint: SIMD3<Float>)?

    @MainActor static func argument(_ date: Date) -> Shader.Argument {
        let minute = Int(date.timeIntervalSinceReferenceDate / 60)
        if cached?.minute != minute {
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            cached = (minute, tint(hour: Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60))
        }
        let t = cached!.tint
        return .float3(t.x, t.y, t.z)
    }
}

/// The door's own shape: its neighbours' font, height, fill and hover (SettingsActionStyle), but a
/// capsule with no square frame, so the rim is its only edge. Inside the toolbar's rounded-rectangle
/// style the capsule rim sat in a rectangle of its own.
private struct SkyDoorStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.settingsCompactLayout) private var compactLayout

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compactLayout ? 13 : 14, weight: .medium))
            .foregroundStyle(Theme.Ink.bright)
            .padding(.horizontal, compactLayout ? 14 : 16)
            .frame(minHeight: compactLayout ? 30 : 36)
            .background(hovered && isEnabled ? Color(white: 0.12) : SettingsStyle.control, in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
            .brightness(configuration.isPressed ? 0.08 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovered = $0 }
            .overlay { SkyDoorRim() }          // inside, so it swells and squashes with the door
            .modifier(BubbleMotion(pressed: configuration.isPressed))
    }
}

/// The slow-moving gradient rim both mode doors wear — field-tested: behind plain glass, users
/// never found the reader at all. Theme.magicGlow (teal → cyan → blue → indigo → purple), muted
/// to a whisper, circles the capsule once every 8s: a soft bloom under a crisp 1pt edge.
/// Cosmetic only — it never intercepts the cursor.
private struct SkyDoorRim: View {
    private static let period: Double = 8.0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @Environment(\.sidekickReduceMotionOverride) private var motionOverride
    /// Its window can be seen: hidden (another desktop, minimized, covered), the rim stops.
    @State private var visible = true
    private var paused: Bool { !enabled || (motionOverride ?? systemReducedMotion) || !visible }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let angle = (t.truncatingRemainder(dividingBy: Self.period) / Self.period) * 360.0
            let rim = AngularGradient(colors: Theme.magicGlow, center: .center, angle: .degrees(angle))
            ZStack {
                Capsule(style: .continuous).strokeBorder(rim, lineWidth: 2.5)
                    .blur(radius: 3).opacity(0.45)
                Capsule(style: .continuous).strokeBorder(rim, lineWidth: 1).opacity(0.8)
            }
            .saturation(0.65)
            // Drawn by the GPU. In the toolbar, SwiftUI otherwise paints this on the CPU on the
            // main thread, conic gradient, blur and all, 30 times a second: profiled at about a
            // ninth of the main thread while the Starchart animated, enough to drop zoom frames.
            .padding(4).drawingGroup().padding(-4)      // room for the blur inside the group
        }
        .allowsHitTesting(false)
        .background(SidekickWindowPresence(requiresActiveApp: false) { visible = $0 }.frame(width: 0, height: 0))
    }
}

/// The door's toolbar seat.
struct SkyDoorToolbarItem: ToolbarContent {
    let icon: String
    let label: String
    let help: String
    var placement: ToolbarItemPlacement = .principal   // sky: top-center · reader: .navigation (top-left)
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
            SkyDoor(icon: icon, label: label, action: action).help(help)
        }
    }
}

// MARK: - The obelisk's summary (click the obelisk)

/// What every agent at the obelisk does: its inscription, then one row per agent with where it runs,
/// when, where it stands and what it last did. A Sentient agent's row opens its contract.
private struct ObeliskPanel: View {
    let report: AgentObelisk.Report
    var onOpen: (URL) -> Void
    var onClose: () -> Void
    @State private var scheduler = AgentScheduler.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    MonoCaps("Obelisk · \(report.rows.count) agent\(report.rows.count == 1 ? "" : "s")",
                             size: 8.5, tracking: 2, color: Theme.Ink.label)
                    Text(AgentObelisk.title).font(.system(size: 19, design: .serif)).foregroundStyle(Theme.Ink.statusInk)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.label)
                        .frame(width: 24, height: 24).background(Theme.Ink.cardBG.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain).help("Close (Esc)")
            }
            Text(report.inscription)
                .font(.system(size: 13, design: .serif)).italic(!report.written)
                .foregroundStyle(Theme.Ink.statusInk.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            HStack(spacing: 10) {
                if scheduler.running == AgentObelisk.title {
                    MonoCaps("Writing its inscription…", size: 7.5, tracking: 1.5, color: Theme.dawnCyan)
                } else {
                    Button("Rewrite inscription") { scheduler.rewriteObelisk() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.dawnCyan)
                }
            }
            .padding(.top, 8)
            Rectangle().fill(Theme.stroke).frame(height: 1).padding(.vertical, 14)
            commandBox
            Rectangle().fill(Theme.stroke).frame(height: 1).padding(.vertical, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(report.rows) { row in rowView(row) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .padding(18)
        .frame(width: 380)
        .frame(maxHeight: 620)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.Ink.cardBG.opacity(0.95), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    // MARK: Command the Obelisk

    @State private var command = ""
    @State private var outcome: AgentScheduler.CommandOutcome?
    @FocusState private var commandFocused: Bool

    private var commandBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoCaps("Command the Obelisk", size: 8.5, tracking: 2, color: Theme.dawnCyan)
            TextField("Describe an agent: what it should do, and when…", text: $command, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .serif))
                .foregroundStyle(Theme.Ink.statusInk)
                .lineLimit(2...5)
                .focused($commandFocused)
                .padding(10)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(commandFocused ? Theme.dawnCyan.opacity(0.6) : Theme.stroke, lineWidth: 1))
                .disabled(scheduler.commanding)
                .onSubmit(send)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if scheduler.commanding {
                    ProgressView().controlSize(.small)
                    MonoCaps("The obelisk is shaping your agent…", size: 7.5, tracking: 1.5, color: Theme.dawnCyan)
                } else {
                    switch outcome {
                    case .created(let name, let file):
                        Text("“\(name)” has risen. It waits for your approval.")
                            .font(.system(size: 11)).foregroundStyle(Theme.Ink.body)
                        Button("Open") { onOpen(file) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.dawnCyan)
                    case .failed(let why):
                        Text(why).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.45))
                    case nil:
                        Text("Return to command. Nothing runs until you approve it.")
                            .font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                    }
                }
                Spacer(minLength: 0)
                Button("Command", action: send)
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.dawnCyan)
                    .disabled(scheduler.commanding || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func send() {
        let text = command
        guard !scheduler.commanding, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        outcome = nil
        Task { @MainActor in
            let result = await scheduler.commandObelisk(text)
            outcome = result
            if case .created = result { command = "" }
        }
    }

    private func rowView(_ row: AgentObelisk.Row) -> some View {
        let amber = Color(red: 1, green: 0.74, blue: 0.32)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.name).font(.system(size: 14, design: .serif)).foregroundStyle(Theme.Ink.statusInk)
                Spacer()
                if let file = row.file {
                    Button("Open") { onOpen(file) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.dawnCyan)
                }
            }
            MonoCaps("\(row.origin) · \(row.schedule)", size: 7.5, tracking: 1.2, color: Theme.Ink.label)
            Text(scheduler.running == row.name ? "Running now…" : scheduler.isQueued(row.name) ? "Waiting to run…" : row.standing)
                .font(.system(size: 11, weight: row.waiting ? .semibold : .regular))
                .foregroundStyle(row.waiting ? amber : Theme.Ink.body)
            if !row.last.isEmpty {
                Text(row.last).font(.system(size: 11)).foregroundStyle(Theme.Ink.body.opacity(0.85)).lineLimit(3)
            }
        }
    }
}

// MARK: - The hover card

private struct SkyHoverCard: View {
    let info: SkyHoverInfo
    var width: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonoCaps(info.domainName, size: 8.5, tracking: 2, color: Theme.Ink.label)
            Text(info.title)
                .font(.system(size: 14, design: .serif))
                .foregroundStyle(Theme.Ink.statusInk)
                .lineLimit(2)
            if !info.preview.isEmpty {
                Text(info.preview)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.Ink.body)
                    .lineLimit(info.isObelisk ? 8 : 2)
                    .fixedSize(horizontal: false, vertical: info.isObelisk)
            }
            if info.recentlyChanged {
                MonoCaps("Changed last night", size: 7.5, tracking: 1.5, color: Theme.dawnCyan)
            }
            if info.needsReview {
                MonoCaps("AI change waiting for your review", size: 7.5, tracking: 1.5,
                         color: Color(red: 1, green: 0.74, blue: 0.32))
            }
            if let stale = info.stale {
                VStack(alignment: .leading, spacing: 2) {
                    MonoCaps("May be out of date", size: 7.5, tracking: 1.5, color: Color(red: 1, green: 0.74, blue: 0.32))
                    Text("“\(stale)”").font(.system(size: 10.5).italic()).foregroundStyle(Theme.Ink.body).lineLimit(2)
                }
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(Theme.Ink.cardBG.opacity(0.94), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .allowsHitTesting(false)
    }
}

// MARK: - Event catcher (real AppKit events: scroll, pinch, drag, hover, click, Esc)

private struct SkyEventCatcher: NSViewRepresentable {
    let model: NightSkyModel
    let takesKeyboardFocus: Bool
    let onOpen: (URL) -> Void
    let onExit: () -> Void
    let commands: SkyCommands?

    func makeNSView(context: Context) -> SkyEventNSView {
        let view = SkyEventNSView()
        view.takesKeyboardFocus = takesKeyboardFocus
        return view
    }

    func updateNSView(_ v: SkyEventNSView, context: Context) {
        v.model = model
        v.takesKeyboardFocus = takesKeyboardFocus
        v.onOpen = onOpen
        v.onExit = onExit
        v.commands = commands
    }

    static func dismantleNSView(_ view: SkyEventNSView, coordinator: ()) {
        view.model?.clearHover()
        _ = view.model?.endLinkDrag()
        view.model = nil; view.onOpen = nil; view.onExit = nil; view.commands = nil
        if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
    }
}

private final class SkyEventNSView: NSView {
    weak var model: NightSkyModel?
    var takesKeyboardFocus = true
    var onOpen: ((URL) -> Void)?
    var onExit: (() -> Void)?
    var commands: SkyCommands?

    private enum DragMode { case none, body(Int), system(Int), pan, link }
    private var dragMode: DragMode = .none
    private var toggleOnClick = false
    private var menuActions: [SkyMenuAction] = []
    private var downPoint: CGPoint = .zero
    private var lastDragPoint: CGPoint = .zero
    private var moved = false

    override var acceptsFirstResponder: Bool { takesKeyboardFocus }
    override var isFlipped: Bool { true }           // match SwiftUI/Canvas coordinates

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.takesKeyboardFocus, self.model != nil, let w = self.window else { return }
            w.makeFirstResponder(self)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited,
                                                 .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    // MARK: Hover

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        model?.updateHover(p, size: bounds.size)
        (model?.hoverIndex != nil || model?.hoveredSystem != nil ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    override func mouseExited(with event: NSEvent) {
        model?.clearHover()
        NSCursor.arrow.set()
    }

    // MARK: Click / drag (a still click opens the note; a drag moves a star or pans the sky)

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // While he's talking, a click on the Overseer stops him (and does nothing else).
        if let model, OverseerVoice.shared.isTalking {
            let hole = model.singularity(size: bounds.size)
            if hypot(p.x - hole.center.x, p.y - hole.center.y) <= max(30, hole.radius * 1.3) {
                OverseerVoice.shared.hush()
                dragMode = .none
                return
            }
        }
        downPoint = p
        lastDragPoint = p
        moved = false
        let flags = event.modifierFlags
        toggleOnClick = commands != nil && (flags.contains(.command) || flags.contains(.shift))
        if let i = model?.hitTest(p, size: bounds.size) {
            if commands != nil && flags.contains(.option) && model?.isNote(i) == true {
                dragMode = .link
                model?.beginLinkDrag(i, at: p)
            } else {
                dragMode = .body(i)
            }
        } else if let s = model?.systemHit(p, size: bounds.size) {
            dragMode = .system(s)
        } else {
            dragMode = .pan
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if (p - downPoint).length > 3 { moved = true }
        switch dragMode {
        case .body, .system, .pan:          // a drag anywhere moves the view
            model?.panBy(dx: p.x - lastDragPoint.x, dy: p.y - lastDragPoint.y)
        case .link:
            model?.updateLinkDrag(p, size: bounds.size)
        case .none:
            break
        }
        lastDragPoint = p
    }

    override func mouseUp(with event: NSEvent) {
        switch dragMode {
        case .body(let i):
            guard !moved, let model else { break }
            if toggleOnClick { model.toggleSelection(i) }
            else if model.graph?.nodes[i].kind == .obelisk { model.openObelisk(i) }   // its summary
            else if model.graph?.nodes[i].kind == .lost, let id = model.nodeURL(i) { rebirth(id) }
            else if model.systemsZoom, model.focusedSystem == nil, let s = model.system(of: i) {
                model.enterSystem(s)                                    // a body far off: fly to its system
            } else if let url = model.openURL(i) {          // a note, or an entity's own file
                model.willOpen()
                onOpen?(url)
            }
        case .system(let s):
            if !moved && !toggleOnClick { model?.enterSystem(s) }
        case .link:
            if let pair = model?.endLinkDrag() { commands?.link([pair.from], pair.to) }
        case .pan:
            guard !moved, !toggleOnClick, let model else { break }
            // A click on the Overseer's reply line opens the conversation it came from.
            if let line = OverseerReplyLine.frame(model: model, size: bounds.size), line.contains(downPoint) {
                OverseerKeys.shared.conversationRequest &+= 1
                break
            }
            if model.focusedSystem != nil { model.leaveSystem() }       // a click on empty space zooms out
            else { model.clearSelection() }                             // …or deselects
        case .none:
            break
        }
        dragMode = .none
    }

    // MARK: Right-click: what can be done with this star (and the selection)

    override func rightMouseDown(with event: NSEvent) {
        guard let model, let commands else { return super.rightMouseDown(with: event) }
        let p = convert(event.locationInWindow, from: nil)
        let menu = NSMenu()
        menuActions = []
        func add(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
            let action = SkyMenuAction(run)
            menuActions.append(action)
            let item = NSMenuItem(title: title, action: #selector(SkyMenuAction.fire), keyEquivalent: "")
            item.target = action
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        let selection = model.selection
        if let i = model.hitTest(p, size: bounds.size), let url = model.nodeURL(i), !(model.graph?.nodes[i].isRoot ?? true) {
            let title = model.nodeTitle(url)
            let file = model.openURL(i)                   // nil for an entity with no file of its own
            if let file {
                add("Open “\(title)”", "doc.plaintext") { [weak self] in self?.model?.willOpen(); self?.onOpen?(file) }
            }
            if model.focusedSystem == nil, model.systemsZoom, let s = model.system(of: i), let name = model.systemName(s) {
                add("Zoom into \(name)", "plus.magnifyingglass") { [weak model] in model?.enterSystem(s) }
            }
            if let file { add("Show History", "clock.arrow.circlepath") { commands.history(file) } }
            if model.graph?.nodes[i].kind == .agent { addAgentCommands(url, to: menu, add) }
            if model.graph?.nodes[i].kind == .project { addWorkspaceCommands(project: title, to: menu, add) }
            if model.graph?.nodes[i].kind == .lost {
                menu.addItem(.separator())
                add("Rebirth “\(title)”…", "arrow.uturn.backward.circle") { [weak self] in self?.rebirth(url) }
            }
            if model.graph?.nodes[i].kind == .obelisk {
                menu.addItem(.separator())
                if AgentScheduler.shared.running == AgentObelisk.title {
                    let item = NSMenuItem(title: "Writing its inscription…", action: nil, keyEquivalent: "")
                    item.isEnabled = false
                    menu.addItem(item)
                } else {
                    add("Rewrite Inscription", "text.quote") { AgentScheduler.shared.rewriteObelisk() }
                }
            }
            menu.addItem(.separator())
            add(model.isSelected(i) ? "Deselect" : "Select", model.isSelected(i) ? "circle.slash" : "circle.dashed") { [weak model] in
                model?.toggleSelection(i)
            }
            let others = selection.filter { $0 != url && model.isNote($0) }
            if model.isNote(i), !others.isEmpty {
                let what = others.count == 1 ? "“\(model.nodeTitle(others[0]))”" : "\(others.count) selected stars"
                add("Link \(what) to “\(title)”", "link") { commands.link(others, url) }
            }
            let askAbout = model.isSelected(i) && selection.count > 1 ? selection : [url]
            add(askAbout.count > 1 ? "Ask Sidekick about \(askAbout.count) stars…" : "Ask Sidekick about “\(title)”…", "sparkles") {
                commands.ask(askAbout)
            }
            if model.graph?.nodes[i].kind == .note, let file {
                menu.addItem(.separator())
                add("Move to Trash…", "trash") { [weak self] in self?.trashNote(file, title: title) }
            }
        } else if !selection.isEmpty {
            add("Ask Sidekick about \(selection.count == 1 ? "“\(model.nodeTitle(selection[0]))”" : "\(selection.count) stars")…", "sparkles") {
                commands.ask(selection)
            }
            add("Clear Selection", "xmark") { [weak model] in model?.clearSelection() }
        } else {
            add("New Agent…", "sparkle.magnifyingglass") { [weak self] in self?.newAgent() }
        }
        model.clearHover()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: Workspaces (Overseer/Workspaces): a project's apps, windows and notes

    private func addWorkspaceCommands(project: String, to menu: NSMenu, _ add: (String, String, @escaping () -> Void) -> Void) {
        let manager = WorkspaceManager.shared
        menu.addItem(.separator())
        for w in Workspaces.forProject(project, in: manager.workspaces).prefix(4) {
            add("Restore Workspace “\(w.name)”", "square.stack.3d.up") { Task { await manager.restore(w.id) } }
        }
        let existing = Workspaces.forProject(project, in: manager.workspaces)
        add(existing.isEmpty ? "Save What's Open as This Project's Workspace" : "Save What's Open as Another Workspace",
            "square.and.arrow.down") {
            Task { await manager.saveCurrent(name: project, project: project) }
        }
    }

    // MARK: Agents (Overseer/Agents): approve, run, pause, resume, create

    private func addAgentCommands(_ id: URL, to menu: NSMenu, _ add: (String, String, @escaping () -> Void) -> Void) {
        let scheduler = AgentScheduler.shared
        guard let contract = scheduler.contracts().first(where: { $0.id == id }) else { return }
        let name = contract.name
        menu.addItem(.separator())
        if scheduler.running == name {
            let item = NSMenuItem(title: "Running now…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return
        }
        switch OverseerAgentRegistry.shared.status(contract) {
        case .invalid:
            let item = NSMenuItem(title: contract.problems.first ?? "Needs fixing", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        case .needsApproval:
            add("Approve “\(name)”…", "checkmark.seal") { [weak self] in self?.approve(contract) }
            add("Deny", "xmark.seal") { scheduler.deny(name) }
        case .denied:
            add("Approve “\(name)”…", "checkmark.seal") { [weak self] in self?.approve(contract) }
        case .paused:
            add("Resume “\(name)”", "play") { scheduler.setPaused(name, false) }
        case .manual where scheduler.isQueued(name), .scheduled where scheduler.isQueued(name):
            let item = NSMenuItem(title: "Waiting to run…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            add("Cancel Run", "xmark.circle") { scheduler.cancelRun(name) }
            add("Pause", "pause") { scheduler.setPaused(name, true) }
        case .manual, .scheduled:
            add("Run “\(name)” Now", "play.circle") { scheduler.runNow(name) }
            add("Pause", "pause") { scheduler.setPaused(name, true) }
        }
        menu.addItem(.separator())
        add("Delete Agent…", "trash") { [weak self] in self?.deleteAgent(contract) }
    }

    /// A lost note comes back: its last version, written where it lived (a recorded change).
    private func rebirth(_ id: URL) {
        let root = VaultGenerator.vaultRoot
        guard let lost = Derelict.find(id, root: root) else { return }
        let folder = (lost.path as NSString).deletingLastPathComponent
        let alert = NSAlert()
        alert.messageText = "Rebirth “\(lost.title)”?"
        alert.informativeText = "It returns to " + (folder.isEmpty ? "the top of your knowledge base" : folder)
            + " as it was when it was lost, and rejoins its solar system. History records it, so it can be undone."
            + (lost.path.hasPrefix(AgentContract.folder + "/") ? " An agent reborn asks for your approval again." : "")
        alert.addButton(withTitle: "Rebirth")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Derelict.rebirth(lost, root: root)
            Log("Starchart: a lost note was reborn")
            model?.reborn()
            OverseerStage.shared.vaultChanged()
        } catch {
            let fail = NSAlert()
            fail.messageText = "Couldn't rebirth “\(lost.title)”"
            fail.informativeText = "\(error)"
            fail.runModal()
        }
    }

    /// A note to the macOS Trash, as a recorded change: it dissolves and drifts to the Derelict.
    private func trashNote(_ file: URL, title: String) {
        let alert = NSAlert()
        alert.messageText = "Move “\(title)” to the Trash?"
        alert.informativeText = "It dissolves and drifts to the Derelict, where you can rebirth it. "
            + "It's also in the macOS Trash, and History records it."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Chronicle.shared.recordChange(root: VaultGenerator.vaultRoot, reason: .editor) {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            }
        } catch {
            let fail = NSAlert()
            fail.messageText = "Couldn't move “\(title)” to the Trash"
            fail.informativeText = error.localizedDescription
            fail.runModal()
            return
        }
        Log("Starchart: a note was moved to the Trash")
        VaultActivity.shared.markChanged()
        OverseerStage.shared.vaultChanged()
    }

    private func deleteAgent(_ contract: AgentContract) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(contract.name)”?"
        alert.informativeText = "Its contract is deleted and it stops running. It drifts to the Derelict, where you can "
            + "rebirth it (it will ask for approval again). Its reports stay in "
            + "\(AgentContract.folder)/\(AgentContract.reportsFolder)."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AgentScheduler.shared.deleteAgent(contract.name)
    }

    /// Approval is the agent's permission to run: say exactly what it is allowed to do.
    private func approve(_ contract: AgentContract) {
        let alert = NSAlert()
        alert.messageText = "Approve “\(contract.name)”?"
        let web = contract.web ? "It can search the web." : "It has no web access."
        let what: String
        if contract.engine == .claudeCode {
            let folder = contract.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "your knowledge base"
            what = "Your own Claude Code runs it, with your login, settings, MCP servers and skills, in \(folder). "
                + "\(contract.access.label) \(web)"
            if contract.access == .full { alert.alertStyle = .critical }
        } else {
            what = (contract.edits.isEmpty ? "It can read your notes but not change them."
                : "It can read your notes and add Related links between them (recorded, undoable from History).") + " " + web
        }
        let desktop = (contract.display == .desktop ? " It also shows a small card on your desktop, updated each run." : "")
            + (contract.browser.allowsOpening ? " " + contract.browser.label : "")
        let unreachable = AgentReach.outOfReach(contract)
        let warning = unreachable.isEmpty ? "" : "\n\nHeads up: its instructions ask it to "
            + unreachable.joined(separator: "; ") + ". It can't do that, and will say so in its report.\n"
        if !unreachable.isEmpty, alert.alertStyle != .critical { alert.alertStyle = .warning }
        alert.informativeText = """
            \(contract.schedule.label). \(what)\(contract.engine == .claudeCode && contract.access == .full
                ? "\n\nFull access: it can run any command and change any file it can reach, without asking. Approve only if you trust these instructions.\n" : "")\(warning)
            It writes its report to \(contract.reportPath).\(desktop)

            This approves the contract as it is now. Any change to the file pauses it until you approve it again.
            """
        alert.addButton(withTitle: "Approve")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AgentScheduler.shared.approve(contract.name)
    }

    private func newAgent() {
        let alert = NSAlert()
        alert.messageText = "New Agent"
        alert.informativeText = "Name it. Its contract opens next: say what it should do and when. Nothing runs until you approve it."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Morning Brief"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn,
              let url = AgentScheduler.shared.newAgent(named: field.stringValue) else { return }
        model?.willOpen()
        onOpen?(url)
    }

    // MARK: Scroll + pinch (trackpad pans, wheel/⌘-scroll/pinch zoom — Figma manners)

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            model?.panBy(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
        } else {
            let scale = event.hasPreciseScrollingDeltas ? 0.01 : 0.05
            model?.zoom(by: exp(event.scrollingDeltaY * scale), at: p, size: bounds.size)
        }
    }

    override func magnify(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        model?.zoom(by: 1 + event.magnification, at: p, size: bounds.size)
    }

    // MARK: Keys (Esc: stop the Overseer talking, close an open panel, clear the selection, then
    // leave the solar system, then back to the reader. "/": type to the Overseer.)

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if plain, event.charactersIgnoringModifiers == "/" {
            OverseerKeys.shared.focusRequest &+= 1
            return
        }
        guard event.keyCode == 53 else { return }
        if OverseerVoice.shared.hush() { return }
        if OverseerKeys.shared.closePanel() { return }
        if let model, model.obeliskOpen { model.closeObelisk() }
        else if let model, !model.selection.isEmpty { model.clearSelection() }
        else if let model, model.focusedSystem != nil { model.leaveSystem() }
        else { onExit?() }
    }
}

/// A context-menu item's action (NSMenuItem needs an Objective-C target).
private final class SkyMenuAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

// MARK: - Previews (SkyRenderer's eyes — the mock galaxy is seeded, so renders are stable)

#Preview("Starchart — settled") {
    NightSkyView(vault: nil, model: .preview(), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Starchart — ignited (hover)") {
    NightSkyView(vault: nil, model: .preview(hovering: 22), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Starchart — hover card") {
    ZStack {
        Color.black
        SkyHoverCard(info: SkyHoverInfo(url: URL(fileURLWithPath: "/mock/a.md"),
                                        title: "Sentient OS – Launch Timeline",
                                        domainName: "Sentient OS",
                                        preview: "Beta invite waves, the Reddit playbook, and what has to be true before strangers see it.",
                                        recentlyChanged: true,
                                        needsReview: true,
                                        anchor: .zero))
    }
    .frame(width: 400, height: 240)
    .preferredColorScheme(.dark)
}

#Preview("Sky door — glow rim") {
    Theme.bg
        .frame(width: 460, height: 140)
        .toolbar {
            SkyDoorToolbarItem(icon: "doc.plaintext", label: "Reader View", help: "") {}
        }
        .preferredColorScheme(.dark)
}

#Preview("Starchart — real vault") {
    NightSkyView(vault: KnowledgeVault.load(), model: NightSkyModel(), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}
