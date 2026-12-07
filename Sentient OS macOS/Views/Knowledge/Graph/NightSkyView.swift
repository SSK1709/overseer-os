//
//  NightSkyView.swift
//  Sentient OS macOS
//
//  The Night Sky — the Knowledge window's graph view (user-facing name: "Constellation View";
//  it's the window's DEFAULT face). Your knowledge base as a private galaxy:
//  notes are twinkling stars sized by connection count, top-level folders are labeled
//  constellations, wikilinks are threads that ignite on hover, and the root README is the sun.
//  TimelineView(.animation) + Canvas render (SkyRenderer); an AppKit event catcher gives real
//  pan (two-finger scroll) / zoom (pinch, mouse wheel, ⌘-scroll) / star dragging / hover / click
//  (→ open the note in the reader) / Esc (→ back to the reader).
//
//  Data: SkyGraph · physics: SkySimulation · brain: NightSkyModel · drawing: SkyRenderer.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Constellation & Reader).md
//

import SwiftUI
import AppKit

/// What the Constellation View can do beyond opening a note (the command surface). Nil in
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
    private var presence: OverseerPresence { OverseerPresence.current() }
    private struct LoadKey: Equatable {
        let root: URL?
        let ready: Bool
        let active: Bool
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let graph = model.graph, !graph.nodes.isEmpty {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive || !entranceReady || !animationsEnabled)) { tl in
                        let hole = model.singularity(size: geo.size)
                        ZStack {
                            // Overseer OS: deep space + the black hole, rendered per pixel.
                            Rectangle().fill(.black)
                                .colorEffect(ShaderLibrary.overseerSpace(
                                    .float(animationsEnabled ? model.diskPhase : 0),
                                    .float2(hole.center.x, hole.center.y),
                                    .float(hole.radius),
                                    .float2(model.camera.pan.x, model.camera.pan.y),
                                    .float(-0.22),
                                    .float(model.diskEnergy),          // the presence signal
                                    .float3(model.haloColor.x, model.haloColor.y, model.haloColor.z),
                                    .float(model.haloStrength)))
                            Canvas { ctx, size in
                                let t = animationsEnabled ? tl.date.timeIntervalSinceReferenceDate : 0
                                if isActive && entranceReady { model.tick(now: t, size: size) }
                                SkyRenderer.draw(ctx, size: size, model: model, t: t)
                            }
                        }
                    }
                    if isActive && entranceReady {
                        SkyEventCatcher(model: model, takesKeyboardFocus: takesKeyboardFocus, onOpen: onOpen, onExit: onExit,
                                        commands: commands)
                    }
                    if showsHUD { hud(graph: graph) }
                    if showsHUD, let commands, isActive && entranceReady { commandBar(commands) }
                    if model.hoverInfo != nil, let card = model.hoverCardRect(in: geo.size) {
                        SkyHoverCard(info: model.hoverInfo!, width: card.width)
                            .position(x: card.midX, y: card.midY)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                } else if entranceReady && (model.graph != nil || (vaultLoaded && vault == nil)) {
                    emptyState
                } else {
                    Color.clear      // vault scan / graph build in flight — the entrance covers the gap
                }
            }
            .animation(.easeOut(duration: 0.16), value: model.hoverInfo)
            .animation(.easeOut(duration: 0.2), value: model.selection)
        }
        .background(Theme.bg)
        .onChange(of: animationsEnabled, initial: true) { _, enabled in model.animates = enabled }
        // Reruns on every sky entry (silent refresh) AND when the vault first arrives — with the
        // Constellation View as the window's default, this view mounts before the async vault
        // scan finishes, so the graph must build the moment the vault lands.
        .task(id: LoadKey(root: vault?.root, ready: entranceReady, active: isActive)) {
            guard entranceReady, isActive else { return }
            await model.load(vault: vault)
        }
    }

    // MARK: HUD (whispers — none of it intercepts the cursor)

    private func hud(graph: SkyGraph) -> some View {
        ZStack {
            Color.clear
            VStack(alignment: .leading, spacing: 5) {
                MonoCaps("Constellation View", size: 9, tracking: 3, color: Theme.Ink.label)
                Text("Your life, from above.")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.Ink.statusInk.opacity(0.85))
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

            MonoCaps("\(graph.nodes.count) notes · \(graph.edges.count) threads · \(graph.domains.count) constellations",
                     size: 9.5, tracking: 2, color: Theme.Ink.label)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.bottom, 16).padding(.leading, 22)

            if model.selection.isEmpty || commands == nil {
                HStack(spacing: 8) {
                    Image(systemName: "shield").font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                    Text("Private by design.")
                        .font(.system(size: 12)).foregroundStyle(Theme.Ink.label)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 16)
            }

            if commands != nil && model.selection.isEmpty {
                MonoCaps("⌘-click to select · ⌥-drag to link · right-click for more",
                         size: 8.5, tracking: 1.5, color: Theme.Ink.label.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, 17).padding(.trailing, 22)
            }
        }
        .allowsHitTesting(false)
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
                    Button { onOpen(url) } label: { Label("Open", systemImage: "doc.plaintext") }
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

// MARK: - The door (shared by both sides: "Constellation View" in the reader, "Reader" in the sky)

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
        .keyboardShortcut("g", modifiers: [.command, .shift])
        .overlay { SkyDoorRim() }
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
    private var paused: Bool { !enabled || (motionOverride ?? systemReducedMotion) }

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
        }
        .allowsHitTesting(false)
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
                    .lineLimit(2)
            }
            if info.recentlyChanged {
                MonoCaps("Changed last night", size: 7.5, tracking: 1.5, color: Theme.dawnCyan)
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
        view.model?.endDrag(); view.model?.clearHover()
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

    private enum DragMode { case none, star(Int), pan, link }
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
        (model?.hoverIndex != nil ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    override func mouseExited(with event: NSEvent) {
        model?.clearHover()
        NSCursor.arrow.set()
    }

    // MARK: Click / drag (a still click opens the note; a drag moves a star or pans the sky)

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        downPoint = p
        lastDragPoint = p
        moved = false
        let flags = event.modifierFlags
        toggleOnClick = commands != nil && (flags.contains(.command) || flags.contains(.shift))
        if let i = model?.hitTest(p, size: bounds.size) {
            if commands != nil && flags.contains(.option) {
                dragMode = .link
                model?.beginLinkDrag(i, at: p)
            } else {
                dragMode = .star(i)
                model?.beginDrag(i)
            }
        } else {
            dragMode = .pan
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if (p - downPoint).length > 3 { moved = true }
        switch dragMode {
        case .star:
            model?.dragStar(to: p, size: bounds.size)
        case .pan:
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
        case .star(let i):
            model?.endDrag()
            if !moved {
                if toggleOnClick { model?.toggleSelection(i) }
                else if let url = model?.nodeURL(i) { onOpen?(url) }
            }
        case .link:
            if let pair = model?.endLinkDrag() { commands?.link([pair.from], pair.to) }
        case .pan:
            if !moved && !toggleOnClick { model?.clearSelection() }   // a click on empty sky deselects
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
            add("Open “\(title)”", "doc.plaintext") { [weak self] in self?.onOpen?(url) }
            add("Show History", "clock.arrow.circlepath") { commands.history(url) }
            menu.addItem(.separator())
            add(model.isSelected(i) ? "Deselect" : "Select", model.isSelected(i) ? "circle.slash" : "circle.dashed") { [weak model] in
                model?.toggleSelection(i)
            }
            let others = selection.filter { $0 != url }
            if !others.isEmpty {
                let what = others.count == 1 ? "“\(model.nodeTitle(others[0]))”" : "\(others.count) selected stars"
                add("Link \(what) to “\(title)”", "link") { commands.link(others, url) }
            }
            let askAbout = model.isSelected(i) && selection.count > 1 ? selection : [url]
            add(askAbout.count > 1 ? "Ask Sidekick about \(askAbout.count) stars…" : "Ask Sidekick about “\(title)”…", "sparkles") {
                commands.ask(askAbout)
            }
        } else if !selection.isEmpty {
            add("Ask Sidekick about \(selection.count == 1 ? "“\(model.nodeTitle(selection[0]))”" : "\(selection.count) stars")…", "sparkles") {
                commands.ask(selection)
            }
            add("Clear Selection", "xmark") { [weak model] in model?.clearSelection() }
        } else {
            return
        }
        model.clearHover()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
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

    // MARK: Keys (Esc returns to the reader; everything else is quietly ignored — no beeps)

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else { return }
        if let model, !model.selection.isEmpty { model.clearSelection() } else { onExit?() }
    }
}

/// A context-menu item's action (NSMenuItem needs an Objective-C target).
private final class SkyMenuAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

// MARK: - Previews (SkyRenderer's eyes — the mock galaxy is seeded, so renders are stable)

#Preview("Night Sky — settled") {
    NightSkyView(vault: nil, model: .preview(), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Night Sky — ignited (hover)") {
    NightSkyView(vault: nil, model: .preview(hovering: 22), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}

#Preview("Night Sky — hover card") {
    ZStack {
        Color.black
        SkyHoverCard(info: SkyHoverInfo(url: URL(fileURLWithPath: "/mock/a.md"),
                                        title: "Sentient OS – Launch Timeline",
                                        domainName: "Sentient OS",
                                        preview: "Beta invite waves, the Reddit playbook, and what has to be true before strangers see it.",
                                        recentlyChanged: true,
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

#Preview("Night Sky — real vault") {
    NightSkyView(vault: KnowledgeVault.load(), model: NightSkyModel(), onOpen: { _ in }, onExit: {})
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.dark)
}
