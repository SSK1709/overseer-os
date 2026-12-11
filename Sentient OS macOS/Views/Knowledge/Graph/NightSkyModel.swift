//
//  NightSkyModel.swift
//  Sentient OS macOS
//
//  The Starchart's brain: owns the graph, the orbits and the camera, advances everything once per
//  frame (tick — called from the Canvas closure, so there are NO per-frame @State/@Published
//  writes; see Orb.swift's performance rules), and answers all interaction math (hit-testing,
//  pan/zoom-at-cursor, hover focus, the photon pulses, the back-from-reader highlight, zooming
//  into a solar system and back out). Published state is only what SwiftUI overlays need at human
//  speed: the loaded graph, the hover card, the selection and the open solar system.
//
//  Two views share one camera: the galaxy (every solar system orbiting the black hole) and a
//  solar system up close (the camera follows it as it orbits; its star and planets turn).
//
//  Key methods: load(vault:) · tick(now:size:) · toScreen/toWorld · hitTest · updateHover ·
//  panBy/zoom(by:at:) · enterSystem/leaveSystem · highlight(url:) · spotlight · setAttention ·
//  didEnter/didExit (the Starchart's sounds).
//

import SwiftUI
import AppKit
import Combine

/// The viewport: `pan` is the screen-space offset of the black hole from the viewport center.
struct SkyCamera {
    var pan: CGPoint = .zero
    var zoom: CGFloat = 1
    var initialized = false
}

/// One shot of light travelling from one body to another along their thread. `ambient` is the rare
/// idle "synapse fires" moment; `neural` relays from body to body while Sidekick thinks or works;
/// `inflow` flows toward the black hole while the knowledge base is being updated.
struct SkyPulse {
    enum Kind { case ambient, neural, inflow }
    let from: Int
    let to: Int
    let start: TimeInterval
    let duration: TimeInterval
    var kind: Kind = .ambient
    var hops = 0
}

/// What the hover card shows (published only when the hovered star changes).
struct SkyHoverInfo: Equatable {
    let url: URL
    let title: String
    let domainName: String
    let preview: String
    let recentlyChanged: Bool
    var needsReview = false
    /// Knowledge insights: a fact in this note that may be out of date.
    var stale: String? = nil
    let anchor: CGPoint          // the star's screen position when hover began
    var kind: SkyEntityKind = .note
    /// The obelisk's card is wider and taller: its preview is the summary of every agent.
    var isObelisk: Bool { kind == .obelisk }
}

final class NightSkyModel: ObservableObject {
    @Published private(set) var graph: SkyGraph?
    @Published private(set) var hoverInfo: SkyHoverInfo?
    /// Stars the user picked (⌘- or ⇧-click), in the order picked. Kept by URL across reloads.
    @Published private(set) var selection: [URL] = []
    /// The solar system open up close (an index into `orbits.systems`), or nil for the galaxy.
    @Published private(set) var focusedSystem: Int?

    private(set) var orbits: StarchartOrbits?
    var camera = SkyCamera()
    var minimumZoom: CGFloat = 0.35
    static let maximumZoom: CGFloat = 8
    var animates = true {
        didSet {
            guard oldValue != animates else { return }
            lastTick = nil
            if !animates { pulses = [] }
            objectWillChange.send()
        }
    }
    /// The Knowledge window plays the Starchart's sounds; embedded examples stay silent.
    var soundsEnabled = false
    /// Clicking a solar system zooms into it (the Knowledge window). Off in embedded examples,
    /// where a click opens the note directly.
    var systemsZoom = true

    // Per-star ignite blend (0…1), eased every tick — hover, neighbors, and the highlight ride it.
    private(set) var glow: [Double] = []
    private(set) var hoverIndex: Int?
    private(set) var focusIndex: Int?          // outlives hover until the blend fades out
    private(set) var focusNeighbors: Set<Int> = []
    private(set) var focusBlend: Double = 0    // global dim-the-rest amount
    /// The hovered body's own light (0…1): its threads ignite with it. Separate from focusBlend, so
    /// a spotlight dimming the sky doesn't keep a body you hovered earlier lit.
    private(set) var hoverBlend: Double = 0
    /// The solar system under the pointer in the galaxy view (its rings and name light up).
    private(set) var hoveredSystem: Int?
    private(set) var hoveredSystemBlend: Double = 0
    private(set) var hoveredSystemShown: Int?

    // The "you were just reading this" glow when returning from the reader.
    private var pendingHighlightURL: URL?
    private(set) var highlightIndex: Int?
    private var highlightBlend: Double = 0

    // The Overseer spotlight: notes Sidekick asked to show, lit and labelled for ~30 s; notes an
    // insight's Show on map points at, for 5 s.
    private var spotlightURLs: [URL] = []
    private var spotlightUntil: Date?
    private(set) var spotlightSet: Set<Int> = []
    private(set) var spotlightBlend: Double = 0
    static let spotlightHold: TimeInterval = 30
    /// Show on map: lit for this long, then the 2.6 s fade, 5 s in all.
    static let insightSpotlightHold: TimeInterval = 2.4

    // Notes that need the user (AI changes waiting for review): they pulse.
    private var attentionURLs: Set<URL> = []
    private(set) var attentionSet: Set<Int> = []
    /// Knowledge insights (KnowledgeInsights): suggested links drawn as ghost threads, notes with a
    /// fact that may be out of date, and each solar system's summary. Paths are matched to bodies on
    /// every load.
    private(set) var insights: KnowledgeInsights.Insights?
    private var insightsRoot: URL?
    private(set) var ghostLinks: [(Int, Int)] = []
    private(set) var staleFacts: [Int: String] = [:]

    // Selection (indices of `selection` in the current graph) and the ⌥-drag link gesture.
    private(set) var selectedSet: Set<Int> = []
    struct LinkDrag { let from: Int; var pointer: CGPoint; var target: Int? }
    private(set) var linkDrag: LinkDrag?

    private(set) var pulses: [SkyPulse] = []

    // The presence signal (OverseerPresence) as the black hole wears it, eased every tick.
    /// The disk's rotation clock: advances faster while Sidekick works, so speed changes never jump.
    private(set) var diskPhase: Double = 0
    private(set) var diskEnergy: Double = 1
    private(set) var haloColor: SIMD3<Double> = [0.75, 0.85, 1]
    private(set) var haloStrength: Double = 0       // already includes the pulse
    private var haloBase: Double = 0
    private var spinRate: Double = 1
    private var presenceClock: Double = 0
    private var nextPulseAt: TimeInterval = .infinity
    private var nextNeuralAt: TimeInterval = 0
    private var nextInflowAt: TimeInterval = 0
    /// Who relays to whom: the threads, plus the black hole linked to every solar system's star
    /// (so the hole takes part even when the Overview links to nothing).
    private var relayNeighbors: [[Int]] = []
    /// The next body on the way to the black hole (a breadth-first tree from it), -1 for the hole.
    private var inflowParent: [Int] = []

    // Presence moments: the hole's heartbeat while Sidekick waits, and rings of light on a finish.
    private var lastPresence: OverseerPresence = .idle
    private var beatWeight: Double = 0
    private var beatClock: Double = 0
    /// 0…1, the heartbeat now (StarchartSpace.metal brightens and swells the light with it).
    private(set) var holeBeat: Double = 0
    /// Thinking or working: the light beats like a heart (lub-dub), dimming between beats, in place
    /// of a coloured ring. 0…1, eased in and out.
    private var workWeight: Double = 0
    private var workClock: Double = 0
    /// What the shader gets as energy: the presence's, dimmed between the work heartbeats.
    var lightEnergy: Double { diskEnergy * (1 - 0.4 * workWeight) }

    /// While Sidekick thinks or works the Starchart shows it with the heartbeat, not a halo ring.
    static func starchartLook(_ presence: OverseerPresence) -> OverseerPresence.Look {
        var look = presence.look
        if presence == .thinking || presence == .acting { look.haloStrength = 0 }
        return look
    }
    private struct Wave { let start: TimeInterval; let color: SIMD3<Double>; let reach: Double; let strength: Double }
    private var waves: [Wave] = []
    /// For the shader: two rings (radius in shadow radii, strength; radius < 0 = none) and their colour.
    private(set) var waveUniform: SIMD4<Double> = [-1, 0, -1, 0]
    private(set) var waveColor: SIMD3<Double> = [1, 1, 1]

    // Motion rates: the orbits hold still while the pointer rests on a body.
    private var galaxyRate: Double = 1
    private var planetRate: Double = 1

    // The solar-system view: 0 = galaxy, 1 = up close (eased; dims the rest and veils the disk).
    private(set) var systemBlend: Double = 0
    /// The system drawn up close: the open one, or the one just left while the blend fades out.
    private(set) var shownSystem: Int?
    private struct CameraMove {
        var start: TimeInterval?
        let duration: TimeInterval
        let fromPan: CGPoint
        let fromZoom: CGFloat
        let toZoom: CGFloat
        let toPan: CGPoint?         // nil: follow the open system
        var easeOut = false         // the arrival: fast out of the dark, gentle settle
    }
    private var cameraMove: CameraMove?
    private var galaxyCamera: SkyCamera?
    private var systemOffset: CGPoint = .zero
    private var systemZoom: CGFloat = 4
    private var viewSize: CGSize = CGSize(width: 1200, height: 760)

    // Sound bookkeeping.
    private var entered = false
    private var quietExit = false
    private var attentionChimePending = false

    // The arrival: opening the Starchart zooms in from a black screen, with its sounds.
    /// Shown while the arrival plays (the HUD and clicks wait for it). Published from the tick
    /// only asynchronously, never during the render.
    @Published private(set) var arriving = false
    /// The black over the sky (1 = black screen), eased out as the zoom begins.
    private(set) var blackout: Double = 0
    /// Names (system labels, titles) fade in at the end of the arrival, once the chart has size.
    private(set) var arrivalLabels: Double = 1
    private var arrivalPending = false
    private var arrivalStart: TimeInterval?
    static let arrivalDuration: TimeInterval = 3.4
    static let blackoutDuration: TimeInterval = 1.3
    static let arrivalDepth: CGFloat = 0.045        // the zoom starts this far out

    private var lastTick: TimeInterval?

    // Title placement memory (SkyRenderer.drawTitles): each name's spot round its body and its
    // eased visibility, so names fade and keep their place instead of popping as bodies orbit.
    struct LabelMemory { var slot: Int; var alpha: Double }
    private(set) var labelMemory: [Int: LabelMemory] = [:]
    private var lastLabelTime: TimeInterval?

    /// Seconds since the last title pass (clamped), for easing.
    func labelStep(now: TimeInterval) -> Double {
        defer { lastLabelTime = now }
        guard animates, let last = lastLabelTime else { return 1 }
        return min(max(now - last, 0), 0.1)
    }

    /// Ease a name toward `target` visibility. A change of spot happens only once the name has
    /// faded out at the old one, so it never jumps.
    func easeLabel(_ i: Int, slot: Int, toward target: Double, dt: Double) -> LabelMemory {
        var m = labelMemory[i] ?? LabelMemory(slot: slot, alpha: 0)
        let k = 1 - exp(-dt * 9)
        if m.slot != slot {
            m.alpha -= m.alpha * k + dt * 2
            if m.alpha <= 0.02 { m.slot = slot; m.alpha = 0 }
        } else {
            m.alpha += (target - m.alpha) * k
        }
        if dt >= 1 { m = LabelMemory(slot: slot, alpha: target) }          // static: no easing
        labelMemory[i] = m
        return m
    }

    /// Names not drawn this pass fade from memory.
    func forgetLabels(except drawn: Set<Int>, dt: Double) {
        for (i, var m) in labelMemory where !drawn.contains(i) {
            m.alpha -= dt * 4
            if m.alpha <= 0 { labelMemory[i] = nil } else { labelMemory[i] = m }
        }
    }
    private var preservesPreviewGraph = false
    private var loadRevision: UInt64 = 0

    // MARK: Loading

    /// Build (or refresh) the graph from the vault. First load runs the entrance (everything
    /// unwinds out of the black hole); re-entries keep the clocks, so nothing jumps.
    @MainActor
    func load(vault: KnowledgeVault?) async {
        guard !Task.isCancelled else { return }
        loadRevision &+= 1
        let revision = loadRevision
        // A missing vault is an authoritative new snapshot, not permission to leave deleted
        // notes clickable. Only the explicit preview factory keeps its synthetic nil-vault sky.
        guard let vault else {
            if !preservesPreviewGraph { clearVault() }
            return
        }
        var g = await Task.detached(priority: .userInitiated) { SkyGraph.build(from: vault) }.value
        guard !Task.isCancelled, revision == loadRevision else { return }
        g.hues = SkyGraph.hues(for: g.domains, previous: graph)   // a system keeps its colour
        preservesPreviewGraph = false
        let oldGraph = graph, oldPos = orbits?.pos
        let focusedDomain = focusedSystem.flatMap { orbits?.systems.indices.contains($0) == true ? orbits?.systems[$0].domain : nil }
        let focusedName = focusedDomain.flatMap { graph?.domains.indices.contains($0) == true ? graph?.domains[$0] : nil }
        if let old = orbits {
            orbits = StarchartOrbits(graph: g, entrance: false, clocks: old.clocks, previous: old)
        } else {
            orbits = StarchartOrbits(graph: g, entrance: true)
            Log("Starchart: \(g.nodes.count) notes · \(g.edges.count) threads · \(g.domains.count) solar systems")
        }
        graph = g
        spawnDissolves(old: oldGraph, oldPos: oldPos, new: g, root: vault.root)
        spawnBirths(old: oldGraph, new: g)
        labelMemory = [:]
        glow = [Double](repeating: 0, count: g.nodes.count)
        pulses = []
        buildRelays()
        clearFocus()
        // Keep the open solar system open when its folder still exists.
        if focusedSystem != nil {
            let s = focusedName.flatMap { name in orbits?.systems.firstIndex { g.domains[$0.domain] == name } }
            if let s { focusedSystem = s; shownSystem = s }
            else { shownSystem = nil; leaveSystem() }   // its folder is gone: ease back out to the galaxy, not into empty space
        }
        resolvePendingHighlight()
        resolveSpotlight()
        resolveSelection()
        resolveAttention()
        resolveInsights()
    }

    private func clearVault() {
        orbits = nil
        glow = []
        clearFocus()
        pendingHighlightURL = nil
        highlightIndex = nil
        highlightBlend = 0
        spotlightURLs = []; spotlightSet = []; spotlightUntil = nil; spotlightBlend = 0
        selection = []; selectedSet = []; linkDrag = nil
        attentionSet = []
        focusedSystem = nil; shownSystem = nil; cameraMove = nil; systemBlend = 0
        pulses = []
        nextPulseAt = .infinity
        lastTick = nil
        galaxyRate = 1; planetRate = 1
        relayNeighbors = []; inflowParent = []
        labelMemory = [:]
        waves = []; waveUniform = [-1, 0, -1, 0]
        dissolves = []
        births = []
        graph = nil
    }

    // MARK: Dissolving: a deleted note or agent breaks into shards that drift to the Derelict

    struct SkyDissolve {
        let origin: CGPoint            // world, where it was
        let lost: URL?                 // the lost note it becomes in the Derelict, if it's there yet
        let kind: SkyEntityKind
        let seed: Double
        var start: TimeInterval? = nil // set by the first animated tick after the arrival
    }
    static let dissolveDuration: TimeInterval = 4.4
    /// When the lost note it became fades in among the Derelict's dead stars.
    static let dissolveLanding: TimeInterval = 3.0
    /// More vanishing at once is a bulk change (the knowledge update): no show for that.
    static let dissolveLimit = 12
    private(set) var dissolves: [SkyDissolve] = []
    /// The Derelict's wreck, where the shards go (looked up only while something is dissolving).
    var wreckIndex: Int? { graph?.nodes.firstIndex { $0.kind == .wreck } }

    /// Notes and agents in the old sky that are gone from the new one and whose files are gone
    /// (a moved or renamed note isn't lost) dissolve from where they were.
    private func spawnDissolves(old: SkyGraph?, oldPos: [CGPoint]?, new g: SkyGraph, root: URL) {
        guard animates, let old, let oldPos, wreckIndex != nil else { return }
        let present = Set(g.nodes.map(\.url))
        let lostIDs = Set(g.nodes.filter { $0.kind == .lost }.map(\.url))
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var gone: [SkyDissolve] = []
        for (i, n) in old.nodes.enumerated() where (n.kind == .note || n.kind == .agent) && !n.isRoot && !present.contains(n.url) {
            guard oldPos.indices.contains(i) else { continue }
            let file = n.kind == .note ? n.url : n.document
            if let file, FileManager.default.fileExists(atPath: file.path) { continue }
            let lost = file.flatMap { f -> URL? in
                let path = f.resolvingSymlinksInPath().standardizedFileURL.path
                guard path.hasPrefix(rootPath) else { return nil }
                let id = Derelict.identity(String(path.dropFirst(rootPath.count)))
                return lostIDs.contains(id) ? id : nil
            }
            gone.append(SkyDissolve(origin: oldPos[i], lost: lost, kind: n.kind, seed: n.twinklePhase))
        }
        guard !gone.isEmpty, gone.count <= Self.dissolveLimit else { return }
        gone.forEach(dissolve)
        Log("Starchart: \(gone.count) dissolving toward the Derelict")
    }

    func dissolve(_ d: SkyDissolve) { dissolves.append(d) }

    /// The dissolves' clocks: they start once the sky is arrived and showing, and end on their own.
    private func advanceDissolves(now: TimeInterval) {
        guard !dissolves.isEmpty else { return }
        let ready = !arrivalPending && arrivalStart == nil
        for k in dissolves.indices where dissolves[k].start == nil && ready { dissolves[k].start = now }
        dissolves.removeAll { $0.start.map { now - $0 > Self.dissolveDuration } ?? false }
    }

    /// A lost note still waiting for its shards to reach it stays hidden, then fades in.
    func lostReveal(_ url: URL, t: TimeInterval) -> Double {
        guard !dissolves.isEmpty, let d = dissolves.first(where: { $0.lost == url }) else { return 1 }
        guard let start = d.start else { return 0 }
        return min(1, max(0, (t - start - Self.dissolveLanding) / 0.9))
    }

    // MARK: Coalescing: a new agent gathers out of light, the obelisk glowing with it

    struct SkyBirth {
        let url: URL                   // the agent's identity in the sky
        let seed: Double
        var start: TimeInterval? = nil // set by the first animated tick once the sky is showing
    }
    /// Light gathers until the flash, when the body has formed; the afterglow fades by the end.
    static let birthFlash: TimeInterval = 2.0
    static let birthDuration: TimeInterval = 3.8
    /// More agents appearing at once is a bulk change (a restore, a sync): no show for that.
    static let birthLimit = 6
    private(set) var births: [SkyBirth] = []
    /// The obelisk, where the light comes from (looked up only while an agent is forming).
    var obeliskIndex: Int? { graph?.nodes.firstIndex { $0.kind == .obelisk } }

    /// Agents in the new sky that weren't in the old one (created, reborn, renamed) coalesce.
    /// Never on the first load: everything is new then, and the entrance has its own show.
    private func spawnBirths(old: SkyGraph?, new g: SkyGraph) {
        guard animates, let old else { return }
        let before = Set(old.nodes.map(\.url))
        let forming = Set(births.map(\.url))
        let fresh = g.nodes.filter { $0.kind == .agent && !before.contains($0.url) && !forming.contains($0.url) }
        guard !fresh.isEmpty, fresh.count <= Self.birthLimit else { return }
        births += fresh.map { SkyBirth(url: $0.url, seed: $0.twinklePhase) }
        Log("Starchart: \(fresh.count) agent(s) coalescing")
    }

    private func advanceBirths(now: TimeInterval) {
        guard !births.isEmpty else { return }
        let ready = !arrivalPending && arrivalStart == nil
        var started = false
        for k in births.indices where births[k].start == nil && ready { births[k].start = now; started = true }
        if started { sound(.obelisk) }
        births.removeAll { $0.start.map { now - $0 > Self.birthDuration } ?? false }
    }

    /// How formed a body is: hidden while its light gathers, fading in through the flash.
    func birthReveal(_ url: URL, t: TimeInterval) -> Double {
        guard !births.isEmpty, let b = births.first(where: { $0.url == url }) else { return 1 }
        guard let start = b.start else { return 0 }
        return Self.smooth((t - start - (Self.birthFlash - 0.3)) / 0.7)
    }

    /// The obelisk's extra glow while an agent forms: rising with the gathering light, peaking at
    /// the flash, then easing back.
    func birthGlow(_ t: TimeInterval) -> Double {
        births.compactMap(\.start).map { Self.birthEnvelope(t - $0) }.max() ?? 0
    }

    nonisolated static func birthEnvelope(_ age: TimeInterval) -> Double {
        guard age >= 0, age <= birthDuration else { return 0 }
        if age < birthFlash { return smooth(age / birthFlash) }
        return 1 - smooth((age - birthFlash) / (birthDuration - birthFlash))
    }

    nonisolated static func smooth(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    // MARK: The frame tick (called from the Canvas closure — main thread, no published writes)

    func tick(now: TimeInterval, size: CGSize) {
        guard let orbits, let graph else { return }
        viewSize = size
        if !camera.initialized {
            camera.zoom = galaxyFitZoom(size)
            camera.initialized = true
        }
        if !animates {
            // Static presentation still responds to deliberate pan/zoom and hover. It has no
            // ambient motion, pulse scheduling or catch-up after hidden time.
            if orbits.isAwake { orbits.settle() }
            if let move = cameraMove {
                camera.zoom = move.toZoom
                if let to = move.toPan { camera.pan = to }
                cameraMove = nil
            }
            if let s = focusedSystem { camera.pan = followPan(s, zoom: camera.zoom) }
            systemBlend = focusedSystem == nil ? 0 : 1
            shownSystem = focusedSystem
            hoveredSystemBlend = hoveredSystem == nil ? 0 : 1
            hoveredSystemShown = hoveredSystem
            if !spotlightActive { spotlightSet = [] }
            spotlightBlend = spotlightSet.isEmpty ? 0 : 1
            for i in glow.indices {
                let hover: Double = i == hoverIndex ? 1 : (hoverIndex != nil && focusNeighbors.contains(i) ? 0.75 : 0)
                glow[i] = max(hover, i == highlightIndex ? highlightBlend : 0, spotlightSet.contains(i) ? 1 : 0)
            }
            focusBlend = hoverIndex == nil ? spotlightBlend : 1
            hoverBlend = hoverIndex == nil ? 0 : 1
            if hoverIndex == nil { focusIndex = nil; focusNeighbors = [] }
            pulses = []; lastTick = nil; waves = []; waveUniform = [-1, 0, -1, 0]; holeBeat = 0
            dissolves = []
            births = []
            if arrivalPending || arrivalStart != nil { finishArrival(playSounds: arrivalPending) }
            let presence = OverseerPresence.current()
            if presence != lastPresence {
                if presence == .waiting { sound(.nextNode) }
                lastPresence = presence
            }
            let look = Self.starchartLook(presence)           // static: the state's look, no motion
            diskEnergy = look.energy; haloColor = look.halo; haloStrength = look.haloStrength
            chimeForAttentionIfDue()
            return
        }
        #if DEBUG
        // Frame-hitch diagnostics: a gap well over a 60 Hz frame while the sky is animating.
        if let last = lastTick, now - last > (cameraMove == nil ? 0.045 : 0.024), now - last < 2 {
            let phase = cameraMove == nil ? "steady" : (arrivalStart != nil ? "arrival" : (focusedSystem != nil ? "zooming in" : "zooming out"))
            let front = NSApp.isActive && (NSApp.keyWindow?.occlusionState.contains(.visible) ?? false)
            Log(String(format: "Starchart hitch: %.0f ms · %@ · %@", (now - last) * 1000, phase, front ? "app in front" : "app in background"))
        }
        #endif
        let dt = lastTick.map { min(max(now - $0, 0), 1.0 / 20) } ?? 1.0 / 60
        lastTick = now
        advanceArrival(now: now)
        advanceDissolves(now: now)
        advanceBirths(now: now)
        let presence = OverseerPresence.current()
        easePresence(dt: dt, look: Self.starchartLook(presence))
        reactToPresence(presence, now: now, dt: dt)

        // The orbits ease to a stop while the pointer rests on a body or a link is being drawn.
        let hold = hoverIndex != nil || linkDrag != nil
        let k = 1 - exp(-dt * 5)
        galaxyRate += ((hold ? 0 : 1) - galaxyRate) * k
        planetRate += ((hold ? 0 : 1) - planetRate) * k
        orbits.step(elapsed: dt, galaxyRate: galaxyRate, planetRate: planetRate)
        advanceCamera(now: now, dt: dt)

        // Ease the ignite blends toward their targets (breathe in ~fast, out soft).
        let rate = 1 - exp(-dt * 9)
        if !spotlightSet.isEmpty {
            if spotlightActive {
                spotlightBlend += (1 - spotlightBlend) * (1 - exp(-dt * 3))     // ease in
            } else {
                spotlightBlend -= dt / 2.6                                      // fade like the return highlight
                if spotlightBlend <= 0 { spotlightBlend = 0; spotlightSet = [] }
            }
        }
        for i in glow.indices {
            var target: Double = 0
            if i == hoverIndex { target = 1 }
            else if hoverIndex != nil && focusNeighbors.contains(i) { target = 0.75 }
            if i == highlightIndex { target = max(target, highlightBlend) }
            if spotlightSet.contains(i) { target = max(target, spotlightBlend) }
            glow[i] += (target - glow[i]) * rate
        }
        let globalTarget: Double = hoverIndex != nil ? 1 : spotlightBlend
        focusBlend += (globalTarget - focusBlend) * rate
        hoverBlend += ((hoverIndex != nil ? 1 : 0) - hoverBlend) * rate
        // The hovered body lets go once its own light has faded, whatever the spotlight is doing.
        if hoverIndex == nil && hoverBlend < 0.02 { focusIndex = nil; focusNeighbors = [] }

        // The hovered solar system's rings fade in and out.
        if let h = hoveredSystem, focusedSystem == nil {
            if hoveredSystemShown != h { hoveredSystemShown = h; hoveredSystemBlend = 0 }
            hoveredSystemBlend += (1 - hoveredSystemBlend) * (1 - exp(-dt * 8))
        } else {
            hoveredSystemBlend -= dt * 3
            if hoveredSystemBlend <= 0 { hoveredSystemBlend = 0; hoveredSystemShown = nil }
        }

        // The return-from-reader highlight decays over ~2.6s.
        if highlightIndex != nil {
            highlightBlend -= dt / 2.6
            if highlightBlend <= 0 { highlightBlend = 0; highlightIndex = nil }
        }

        // While the Overseer speaks, the thinking pulses along the threads rest too.
        let pulsing = MainActor.assumeIsolated { OverseerSpeech.shared.speaking(at: now) } ? OverseerPresence.idle : presence
        if orbits.alpha < 0.25 { advancePulses(now: now, presence: pulsing, graph: graph, orbits: orbits) }
        chimeOnAttentionBeat(now: now, size: size, orbits: orbits)
    }

    /// Ease the black hole toward the presence's look (~0.4 s), advance the disk clock at the
    /// eased spin rate, and apply the halo's slow pulse.
    private func easePresence(dt: Double, look: OverseerPresence.Look) {
        let k = 1 - exp(-dt * 2.5)
        diskEnergy += (look.energy - diskEnergy) * k
        spinRate += (look.spin - spinRate) * k
        haloColor += (look.halo - haloColor) * k
        haloBase += (look.haloStrength - haloBase) * k
        presenceClock = (presenceClock + dt).truncatingRemainder(dividingBy: 3600)
        let pulse = look.pulseHz > 0 ? 0.7 + 0.3 * sin(2 * .pi * look.pulseHz * presenceClock) : 1
        haloStrength = haloBase * pulse
        diskPhase = (diskPhase + dt * spinRate).truncatingRemainder(dividingBy: 7200)
    }

    // MARK: Presence moments

    /// Waiting: the hole beats (and chimes once, like a note that needs the user), with a soft amber
    /// ring on each beat. Done / failed: two green or red rings emanate from the centre.
    private func reactToPresence(_ presence: OverseerPresence, now: TimeInterval, dt: Double) {
        if presence != lastPresence {
            switch presence {
            case .waiting: sound(.nextNode)
            case .done: emitWaves(now: now, color: [0.45, 1, 0.62])
            case .failed: emitWaves(now: now, color: [1, 0.33, 0.28])
            default: break
            }
            lastPresence = presence
        }
        let waiting = presence == .waiting
        beatWeight += ((waiting ? 1 : 0) - beatWeight) * (1 - exp(-dt * 3))
        let period = 1.4
        if waiting {
            let before = beatClock
            beatClock += dt
            if floor(before / period) != floor(beatClock / period) {
                waves.append(Wave(start: now, color: [1, 0.86, 0.55], reach: 5.5, strength: 0.8))
            }
        } else {
            beatClock = 0
        }
        let phase = (beatClock / period).truncatingRemainder(dividingBy: 1)
        let waitBeat = beatWeight * exp(-phase * 5) * (1 - exp(-phase * 40))      // a quick swell, slow fall

        // Thinking or working: a heartbeat, lub-dub every 1.1 s (a little quicker while working),
        // the nextNode chime sounding on each beat.
        // While the Overseer speaks a reply, its heartbeat rests (the run often outlasts the reply).
        let speaking = MainActor.assumeIsolated { OverseerSpeech.shared.speaking(at: now) }
        let working = (presence == .thinking || presence == .acting) && !speaking
        workWeight += ((working ? 1 : 0) - workWeight) * (1 - exp(-dt * 3))
        if workWeight > 0.001 {
            let before = workClock
            workClock = (workClock + dt * (presence == .acting ? 1.15 : 1)).truncatingRemainder(dividingBy: 3600)
            // The nextNode chime on every beat (the lub), from the first one, while still working.
            if working, before == 0 || floor(before / 1.1) != floor(workClock / 1.1) { sound(.nextNode) }
        } else {
            workClock = 0
        }
        let p = (workClock / 1.1).truncatingRemainder(dividingBy: 1)
        func thump(_ t: Double) -> Double { t < 0 ? 0 : exp(-t * 9) * (1 - exp(-t * 70)) * 1.25 }
        let heart = min(1, thump(p) + 0.65 * thump(p - 0.24))
        // Ask the Overseer: it flashes and swells with each word of its reply (OverseerSpeech).
        let talk = MainActor.assumeIsolated { OverseerSpeech.shared.talkLevel(at: now) }
        holeBeat = max(waitBeat, workWeight * heart, 0.9 * talk)

        // Advance the rings: out from the shadow, easing, fading as they go.
        let outer = Double((orbits?.outerRadius ?? 470) / StarchartGeometry.shadowRadius)
        waves.removeAll { now - $0.start > 2.4 }
        var rings: [(Double, Double)] = []
        for w in waves.suffix(2) {
            let p = (now - w.start) / (w.reach < 4 ? 1.2 : 2.2)
            guard p >= 0, p <= 1 else { continue }
            let reach = min(w.reach, outer * 0.95)
            rings.append((1 + (reach - 1) * (1 - pow(1 - p, 2.2)), w.strength * pow(1 - p, 1.4) * min(1, p * 12)))
            waveColor = w.color
        }
        waveUniform = [rings.count > 0 ? rings[0].0 : -1, rings.count > 0 ? rings[0].1 : 0,
                       rings.count > 1 ? rings[1].0 : -1, rings.count > 1 ? rings[1].1 : 0]
    }

    private func emitWaves(now: TimeInterval, color: SIMD3<Double>) {
        let outer = Double((orbits?.outerRadius ?? 470) / StarchartGeometry.shadowRadius)
        waves = [Wave(start: now, color: color, reach: outer, strength: 0.9),
                 Wave(start: now + 0.4, color: color, reach: outer, strength: 0.6)]
    }

    // MARK: Light along the threads

    private func buildRelays() {
        guard let graph, let orbits else { relayNeighbors = []; inflowParent = []; return }
        var neighbors = graph.adjacency.map { Array(Set($0)) }
        if let root = graph.rootIndex {
            for sys in orbits.systems where !neighbors[root].contains(sys.star) {
                neighbors[root].append(sys.star)
                neighbors[sys.star].append(root)
            }
        }
        relayNeighbors = neighbors
        // Breadth-first from the hole; anything unreachable goes via its own star, else straight in.
        var parent = [Int](repeating: -2, count: graph.nodes.count)
        if let root = graph.rootIndex {
            parent[root] = -1
            var queue = [root], head = 0
            while head < queue.count {
                let n = queue[head]; head += 1
                for m in neighbors[n] where parent[m] == -2 { parent[m] = n; queue.append(m) }
            }
            for i in parent.indices where parent[i] == -2 {
                let star = system(of: i).map { orbits.systems[$0].star }
                parent[i] = (star != nil && star != i && parent[star!] != -2) ? star! : root
            }
        }
        inflowParent = parent
    }

    private func pulseDuration(_ a: Int, _ b: Int, orbits: StarchartOrbits, speed: CGFloat) -> TimeInterval {
        let d = (orbits.pos[a] - orbits.pos[b]).length
        return TimeInterval(min(max(d / speed, 0.28), 1.4))
    }

    /// Ambient synapses at rest; a relaying neural network while Sidekick thinks or works; beams
    /// flowing down the threads into the black hole while the knowledge base updates.
    private func advancePulses(now: TimeInterval, presence: OverseerPresence, graph: SkyGraph, orbits: StarchartOrbits) {
        let neuralTarget = presence == .acting ? 90 : (presence == .thinking ? 45 : 0)
        let updating = presence == .updating

        // Finished pulses relay onward.
        var next: [SkyPulse] = []
        for p in pulses where now - p.start > p.duration {
            switch p.kind {
            case .neural where neuralTarget > 0 && p.hops < 7 && relayNeighbors.indices.contains(p.to):
                var options = relayNeighbors[p.to].filter { $0 != p.from }
                if options.isEmpty { options = relayNeighbors[p.to] }
                let branches = Double.random(in: 0...1) < 0.22 ? 2 : (Double.random(in: 0...1) < 0.85 ? 1 : 0)
                for target in options.shuffled().prefix(branches) {
                    next.append(SkyPulse(from: p.to, to: target, start: now,
                                         duration: pulseDuration(p.to, target, orbits: orbits, speed: 340),
                                         kind: .neural, hops: p.hops + 1))
                }
            case .inflow where inflowParent.indices.contains(p.to) && inflowParent[p.to] >= 0:
                let parent = inflowParent[p.to]
                next.append(SkyPulse(from: p.to, to: parent, start: now,
                                     duration: pulseDuration(p.to, parent, orbits: orbits, speed: 260), kind: .inflow))
            default: break
            }
        }
        pulses.removeAll { now - $0.start > $0.duration }
        if neuralTarget == 0 { pulses.removeAll { $0.kind == .neural && $0.start > now } }
        pulses.append(contentsOf: next)

        // New neural shots, from anywhere (the hole included), up to the state's level.
        if neuralTarget > 0, now >= nextNeuralAt, !relayNeighbors.isEmpty {
            let live = pulses.filter { $0.kind == .neural }.count
            if live < neuralTarget {
                let from = graph.rootIndex.flatMap { Double.random(in: 0...1) < 0.15 ? $0 : nil }
                    ?? Int.random(in: 0..<relayNeighbors.count)
                if let to = relayNeighbors[from].randomElement() {
                    pulses.append(SkyPulse(from: from, to: to, start: now,
                                           duration: pulseDuration(from, to, orbits: orbits, speed: 340), kind: .neural))
                }
            }
            nextNeuralAt = now + Double.random(in: 0.008...0.035)
        }

        // Updating: every body sends light toward the hole, a wave of them every 1.4 s.
        if updating, now >= nextInflowAt, inflowParent.count == graph.nodes.count {
            let senders = graph.nodes.indices.filter { inflowParent[$0] >= 0 }.shuffled().prefix(40)
            for i in senders {
                let parent = inflowParent[i]
                pulses.append(SkyPulse(from: i, to: parent, start: now + Double.random(in: 0...0.9),
                                       duration: pulseDuration(i, parent, orbits: orbits, speed: 260), kind: .inflow))
            }
            nextInflowAt = now + 1.4
        }

        // At rest: the rare synapse.
        if neuralTarget == 0, !updating, !graph.edges.isEmpty {
            if nextPulseAt == .infinity { nextPulseAt = now + Double.random(in: 2.0...4.0) }
            if now >= nextPulseAt {
                let e = graph.edges[Int.random(in: 0..<graph.edges.count)]
                pulses.append(SkyPulse(from: e.a, to: e.b, start: now, duration: 1.35))
                nextPulseAt = now + Double.random(in: 4.5...8.5)
            }
        }
        if pulses.count > 220 { pulses.removeFirst(pulses.count - 220) }
    }

    // MARK: Solar systems (zoom in, follow, zoom out)

    /// The node's solar system, or nil (the hole, rogue bodies).
    func system(of i: Int) -> Int? {
        guard let orbits, orbits.systemOf.indices.contains(i), orbits.systemOf[i] >= 0 else { return nil }
        return orbits.systemOf[i]
    }

    func systemName(_ s: Int) -> String? {
        guard let orbits, let graph, orbits.systems.indices.contains(s) else { return nil }
        let d = orbits.systems[s].domain
        return graph.domains.indices.contains(d) ? graph.domains[d] : nil
    }

    /// The bodies of a system: its star first, then its planets innermost first.
    func members(of s: Int) -> [Int] {
        guard let orbits, orbits.systems.indices.contains(s) else { return [] }
        return [orbits.systems[s].star] + orbits.systems[s].planets
    }

    /// Fly into a solar system; the camera then follows it round the black hole.
    func enterSystem(_ s: Int) {
        guard let orbits, orbits.systems.indices.contains(s), focusedSystem != s else { return }
        if focusedSystem == nil { galaxyCamera = camera }
        dismissHover()
        hoveredSystem = nil
        systemOffset = .zero
        let ext = orbits.systems[s].extent + 30
        systemZoom = min(max(min(viewSize.width, viewSize.height / StarchartGeometry.squash) / (2 * ext * 1.2), 1.8), 6.5)
        cameraMove = CameraMove(start: nil, duration: 1.0, fromPan: camera.pan, fromZoom: camera.zoom,
                                toZoom: systemZoom, toPan: nil)
        focusedSystem = s
        shownSystem = s
        if obeliskOpen { obeliskOpen = false }
        sound(.zoomIn)
        redrawIfStatic()
    }

    /// Back out to the galaxy, where the camera was before.
    func leaveSystem() {
        if obeliskOpen { obeliskOpen = false }
        guard focusedSystem != nil else { return }
        dismissHover()
        let to = galaxyCamera ?? SkyCamera(pan: .zero, zoom: galaxyFitZoom(viewSize), initialized: true)
        cameraMove = CameraMove(start: nil, duration: 0.9, fromPan: camera.pan, fromZoom: camera.zoom,
                                toZoom: to.zoom, toPan: to.pan)
        focusedSystem = nil
        sound(.zoomOut)
        redrawIfStatic()
    }

    #if DEBUG
    /// DEBUG: zoom into every solar system and back out, for profiling, when another process posts
    /// `com.overseeros.debug.starchartZoomBench` (Scripts/profile_starchart_zooms.sh does, while it
    /// records a Time Profiler trace).
    private var zoomBench: NSObjectProtocol?
    private var zoomBenchLine: NSObjectProtocol?
    func installZoomBench() {
        guard zoomBench == nil else { return }
        zoomBench = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.overseeros.debug.starchartZoomBench"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.runZoomBench(line: false) }
        }
        // The same, with the Overseer's line typing throughout (BENCH_LINE=1).
        zoomBenchLine = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.overseeros.debug.starchartZoomBenchLine"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.runZoomBench(line: true) }
        }
    }
    private func runZoomBench(line: Bool) {
        Task { @MainActor [weak self] in
            guard let count = self?.orbits?.systems.count else { return }
            Log("Starchart bench: start (\(count) systems\(line ? ", with the line" : ""))")
            for s in 0..<count {
                if line {
                    OverseerSpeech.shared.say("Stars twinkle because the air above you is never still. Layers of warm and cool air bend their light, so it reaches you in flickers. Planets twinkle less, since they show as tiny discs rather than points, and their light averages out.")
                }
                self?.enterSystem(s)
                try? await Task.sleep(for: .seconds(2.5))
                self?.leaveSystem()
                try? await Task.sleep(for: .seconds(2))
            }
            Log("Starchart bench: end")
        }
    }
    #endif

    /// A zoom or pan animation is under way (frame diagnostics).
    var isMovingCamera: Bool { cameraMove != nil }

    private func followPan(_ s: Int, zoom: CGFloat) -> CGPoint {
        guard let orbits else { return camera.pan }
        let c = StarchartGeometry.project(orbits.systemCenter(s))
        return CGPoint(x: -c.x * zoom + systemOffset.x, y: -c.y * zoom + systemOffset.y)
    }

    private func advanceCamera(now: TimeInterval, dt: Double) {
        systemBlend += ((focusedSystem == nil ? 0 : 1) - systemBlend) * (1 - exp(-dt * 4))
        if focusedSystem == nil && systemBlend < 0.01 { systemBlend = 0; shownSystem = nil }
        if var move = cameraMove {
            if move.start == nil { move.start = now; cameraMove = move }
            let p = min(1, max(0, (now - (move.start ?? now)) / move.duration))
            let e = move.easeOut ? 1 - pow(1 - p, 4)                              // ease out
                                 : (p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2) // ease in-out
            let z = CGFloat(exp(log(Double(move.fromZoom)) + (log(Double(move.toZoom)) - log(Double(move.fromZoom))) * e))
            let target = move.toPan ?? focusedSystem.map { followPan($0, zoom: z) } ?? move.fromPan
            camera.zoom = z
            camera.pan = CGPoint(x: move.fromPan.x + (target.x - move.fromPan.x) * CGFloat(e),
                                 y: move.fromPan.y + (target.y - move.fromPan.y) * CGFloat(e))
            if p >= 1 { cameraMove = nil }
        } else if let s = focusedSystem {
            camera.pan = followPan(s, zoom: camera.zoom)
        }
    }

    private func galaxyFitZoom(_ size: CGSize) -> CGFloat {
        let outer = orbits?.reachRadius ?? 470
        let fit = min(size.width / (outer * 2 * 1.04), size.height / (outer * 2 * StarchartGeometry.squash * 1.04))
        return min(max(fit, minimumZoom), 1.1)
    }

    // MARK: Camera math

    /// Fit an embedded example using the actual settled graph, without changing the normal
    /// Knowledge page's camera. Call on viewport-size changes, not on every render or reopen.
    func fitToContent(in size: CGSize, padding: CGFloat = 24) {
        guard let orbits, size.width > 2 * padding, size.height > 2 * padding else { return }
        let r = orbits.reachRadius * 0.92
        let corners = [CGPoint(x: -r, y: -r), CGPoint(x: r, y: -r), CGPoint(x: -r, y: r), CGPoint(x: r, y: r)]
            .map(StarchartGeometry.project)
        let minX = corners.map(\.x).min()!, maxX = corners.map(\.x).max()!
        let minY = corners.map(\.y).min()!, maxY = corners.map(\.y).max()!
        let scale = min((size.width - 2 * padding) / max(1, maxX - minX),
                        (size.height - 2 * padding) / max(1, maxY - minY))
        camera.zoom = min(1.1, max(minimumZoom, scale))
        camera.pan = .zero
        camera.initialized = true
        if hoverInfo != nil { clearHover() }
        objectWillChange.send()
    }

    private func redrawIfStatic() { if !animates { objectWillChange.send() } }

    /// The disk plane → screen map as an affine transform (for orbit rings drawn as paths).
    func worldTransform(size: CGSize) -> CGAffineTransform {
        let z = camera.zoom, c = StarchartGeometry.rollCos, s = StarchartGeometry.rollSin
        let q = StarchartGeometry.squash
        return CGAffineTransform(a: c * z, b: s * z, c: -s * q * z, d: c * q * z,
                                 tx: size.width / 2 + camera.pan.x, ty: size.height / 2 + camera.pan.y)
    }

    /// Where a solar system's centre is on screen (Ask the Overseer sets its reply by it).
    func systemOnScreen(_ s: Int, size: CGSize) -> CGPoint? {
        guard let orbits else { return nil }
        return toScreen(orbits.systemCenter(s), size: size)
    }

    func toScreen(_ w: CGPoint, size: CGSize) -> CGPoint {
        let r = StarchartGeometry.project(w)
        return CGPoint(x: size.width / 2 + camera.pan.x + r.x * camera.zoom,
                       y: size.height / 2 + camera.pan.y + r.y * camera.zoom)
    }

    func toWorld(_ s: CGPoint, size: CGSize) -> CGPoint {
        StarchartGeometry.unproject(CGPoint(x: (s.x - size.width / 2 - camera.pan.x) / camera.zoom,
                                            y: (s.y - size.height / 2 - camera.pan.y) / camera.zoom))
    }

    func panBy(dx: CGFloat, dy: CGFloat) {
        guard cameraMove == nil else { return }
        if focusedSystem != nil {
            let limit = max(viewSize.width, viewSize.height) * 0.5
            systemOffset.x = min(max(systemOffset.x + dx, -limit), limit)
            systemOffset.y = min(max(systemOffset.y + dy, -limit), limit)
            if let s = focusedSystem { camera.pan = followPan(s, zoom: camera.zoom) }
        } else {
            camera.pan.x += dx
            camera.pan.y += dy
            clampPan()
        }
        dismissHover()
        redrawIfStatic()
    }

    /// Zoom keeping the world point under the cursor fixed (Figma-style). Inside a solar system
    /// the zoom centres on it; zooming well out of it returns to the galaxy.
    func zoom(by factor: CGFloat, at s: CGPoint, size: CGSize) {
        guard cameraMove == nil else { return }
        let newZoom = min(max(camera.zoom * factor, minimumZoom), Self.maximumZoom)
        if let sys = focusedSystem {
            if newZoom < systemZoom * 0.6 { leaveSystem(); return }
            systemOffset = systemOffset * (newZoom / camera.zoom)
            camera.zoom = newZoom
            camera.pan = followPan(sys, zoom: newZoom)
        } else {
            let w = toWorld(s, size: size)
            camera.zoom = newZoom
            let r = StarchartGeometry.project(w)
            camera.pan = CGPoint(x: s.x - size.width / 2 - r.x * newZoom,
                                 y: s.y - size.height / 2 - r.y * newZoom)
            clampPan()
        }
        dismissHover()
        redrawIfStatic()
    }

    private func clampPan() {
        let limit = (orbits?.reachRadius ?? 470) * 1.1 * camera.zoom + 200
        camera.pan.x = min(max(camera.pan.x, -limit), limit)
        camera.pan.y = min(max(camera.pan.y, -limit), limit)
    }

    // MARK: Hit testing + hover

    /// Nearest body within a forgiving reach of the cursor (screen point), or nil. Inside a solar
    /// system only its own bodies answer.
    func hitTest(_ s: CGPoint, size: CGSize) -> Int? {
        guard let orbits, let graph else { return nil }
        let zf = CGFloat(pow(Double(camera.zoom), 0.62))
        let candidates: [Int] = focusedSystem.map { members(of: $0) } ?? Array(graph.nodes.indices)
        var best: (i: Int, d: CGFloat)?
        for i in candidates where orbits.pos.indices.contains(i) {
            let n = graph.nodes[i]
            let reach = n.isRoot ? StarchartGeometry.shadowRadius * camera.zoom
                                 : max(12, SkyRenderer.bodyRadius(n, zf: zf, close: systemBlend) * 1.5)
            let d = (toScreen(orbits.pos[i], size: size) - s).length
            if d < reach && d < (best?.d ?? .infinity) { best = (i, d) }
        }
        return best?.i
    }

    /// The solar system whose area is under the cursor (galaxy view only).
    func systemHit(_ s: CGPoint, size: CGSize) -> Int? {
        guard focusedSystem == nil, systemsZoom, let orbits else { return nil }
        return orbits.system(at: toWorld(s, size: size))
    }

    /// Where the cursor is over the sky (nil when it's off it): system names brighten as it nears.
    /// Not published: the renderer reads it every frame.
    var pointer: CGPoint?

    func updateHover(_ s: CGPoint, size: CGSize) {
        pointer = s
        guard linkDrag == nil, cameraMove == nil else { return }
        let hit = hitTest(s, size: size)
        if focusedSystem == nil { hoveredSystem = hit.flatMap(system(of:)) ?? systemHit(s, size: size) }
        guard hit != hoverIndex else { return }
        hoverIndex = hit
        if let h = hit, let graph, let orbits {
            focusIndex = h
            focusNeighbors = Set(graph.adjacency[h])
            let n = graph.nodes[h]
            hoverInfo = SkyHoverInfo(url: n.url,
                                     title: n.title,
                                     domainName: hoverPlace(h),
                                     preview: n.preview,
                                     recentlyChanged: n.recentlyChanged,
                                     needsReview: n.kind == .note && attentionSet.contains(h),
                                     stale: staleFacts[h],
                                     anchor: toScreen(orbits.pos[h], size: size),
                                     kind: n.kind)
            sound(.hover)                                   // the light too
        } else {
            hoverInfo = nil
        }
    }

    /// What the hover card names above the title: the body's role and its solar system.
    private func hoverPlace(_ i: Int) -> String {
        guard let graph else { return "" }
        let n = graph.nodes[i]
        if n.isRoot { return "The Overseer · Overview" }
        if n.kind == .obelisk {
            let planets = system(of: i).flatMap { s in orbits?.systems.indices.contains(s) == true ? orbits?.systems[s].planets : nil } ?? []
            let count = planets.filter { graph.nodes[$0].kind == .agent }.count
            return "Obelisk · \(count) agent\(count == 1 ? "" : "s")"
        }
        if n.kind == .wreck {
            let count = system(of: i).flatMap { s in orbits?.systems.indices.contains(s) == true ? orbits?.systems[s].planets.count : nil } ?? 0
            return "The Derelict · \(count) lost"
        }
        if n.kind != .note {
            return n.kind.label + (system(of: i).flatMap(systemName).map { " · \($0)" } ?? " · near the hole")
        }
        guard let s = system(of: i), let name = systemName(s) else { return "Rogue planet" }
        if orbits?.systems[s].star == i { return "Star · \(name)" }
        return (orbits?.orbit(of: i)?.dwarf == true ? "Dwarf planet · " : "Planet · ") + name
    }

    func clearHover() {
        pointer = nil
        hoveredSystem = nil
        dismissHover()
    }

    private func dismissHover() {
        guard hoverIndex != nil || hoverInfo != nil else { return }
        hoverIndex = nil
        hoverInfo = nil
    }

    /// Kept for callers that release gestures when the page goes away; bodies are not draggable.
    func endDrag() {}

    /// A body's identity (a note's file URL, or an entity's `overseer-…:` id).
    func nodeURL(_ i: Int) -> URL? {
        guard let graph, graph.nodes.indices.contains(i) else { return nil }
        return graph.nodes[i].url
    }

    /// The file opening this body shows (a note, or an entity's defining document), if any.
    func openURL(_ i: Int) -> URL? {
        guard let graph, graph.nodes.indices.contains(i) else { return nil }
        return graph.nodes[i].openURL
    }

    /// Only notes can be linked (a link is a [[wikilink]] written into a note).
    func isNote(_ i: Int) -> Bool {
        guard let graph, graph.nodes.indices.contains(i) else { return false }
        return graph.nodes[i].kind == .note && !graph.nodes[i].isRoot
    }

    /// The hover card's frame — ONE source of truth shared by the SwiftUI overlay (position) and
    /// the renderer (so star labels never slide underneath the card). Prefers below-right of the
    /// star, flipping near the window's edges.
    func hoverCardRect(in size: CGSize) -> CGRect? {
        guard let info = hoverInfo else { return nil }
        let w = min(info.isObelisk ? 300 : 250, max(1, size.width - 32))
        let h: CGFloat = info.isObelisk ? 190 : 112 + (info.needsReview ? 14 : 0) + (info.stale != nil ? 34 : 0)
        var x = info.anchor.x + 24
        if x + w > size.width - 16 { x = info.anchor.x - 24 - w }
        var y = info.anchor.y + 26
        if y + h > size.height - 16 { y = info.anchor.y - 26 - h }
        x = min(max(16, x), max(16, size.width - w - 16))
        y = min(max(16, y), max(16, size.height - h - 16))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Where StarchartSpace.metal centres the black hole this frame, its shadow radius and the
    /// disk's outer radius (in the disk's plane), all in points. The disk grows with the entrance.
    func singularity(size: CGSize) -> (center: CGPoint, radius: CGFloat, outer: CGFloat) {
        let outer = (orbits?.outerRadius ?? 470) * CGFloat(0.25 + 0.75 * (orbits?.reveal ?? 1))
        guard camera.initialized else { return (CGPoint(x: -1e5, y: -1e5), 1, 2) }
        let swell = 1 + 0.08 * CGFloat(holeBeat)
        return (toScreen(.zero, size: size), StarchartGeometry.shadowRadius * camera.zoom * swell, outer * camera.zoom)
    }

    // MARK: The back-from-reader highlight

    /// Make this note's star glow for a beat when the sky next appears ("you were just here").
    func highlight(_ url: URL) {
        pendingHighlightURL = url
        resolvePendingHighlight()
        redrawIfStatic()
    }

    private func resolvePendingHighlight() {
        guard let url = pendingHighlightURL, let graph else { return }
        pendingHighlightURL = nil
        guard let i = graph.nodes.firstIndex(where: { $0.url == url }) else { return }
        highlightIndex = i
        highlightBlend = 1.0
    }

    // MARK: Selection (the command surface)

    func toggleSelection(_ i: Int) {
        guard let url = nodeURL(i), graph?.nodes[i].isRoot == false else { return }
        if let at = selection.firstIndex(of: url) {
            selection.remove(at: at)
            sound(.deselect)
        } else {
            selection.append(url)
            sound(.mark)
        }
        resolveSelection()
        redrawIfStatic()
    }

    /// Select exactly these notes (those not in the sky are kept for the next load).
    func select(_ urls: [URL]) {
        selection = urls
        resolveSelection()
        redrawIfStatic()
    }

    func clearSelection() {
        guard !selection.isEmpty else { return }
        selection = []; selectedSet = []
        sound(.deselect)
        redrawIfStatic()
    }

    func isSelected(_ i: Int) -> Bool { selectedSet.contains(i) }

    func isNote(_ url: URL) -> Bool { SkyEntityKind(identity: url) == .note }

    func nodeTitle(_ url: URL) -> String {
        graph?.nodes.first { $0.url == url }?.title ?? url.deletingPathExtension().lastPathComponent
    }

    private func resolveSelection() {
        guard let graph else { selectedSet = []; return }
        let index = Dictionary(graph.nodes.indices.map { (graph.nodes[$0].url, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = selection.filter { index[$0] != nil }
        if kept != selection { selection = kept }
        selectedSet = Set(kept.compactMap { index[$0] })
    }

    // MARK: ⌥-drag to link

    func beginLinkDrag(_ i: Int, at s: CGPoint) {
        guard isNote(i) else { return }
        dismissHover()
        linkDrag = LinkDrag(from: i, pointer: s, target: nil)
        redrawIfStatic()
    }

    func updateLinkDrag(_ s: CGPoint, size: CGSize) {
        guard var drag = linkDrag else { return }
        drag.pointer = s
        let hit = hitTest(s, size: size)
        drag.target = (hit != drag.from && hit.map(isNote) == true) ? hit : nil
        linkDrag = drag
        redrawIfStatic()
    }

    /// Ends the gesture; returns (from, to) when it ended on another star.
    func endLinkDrag() -> (from: URL, to: URL)? {
        defer { linkDrag = nil; redrawIfStatic() }
        guard let drag = linkDrag, let target = drag.target,
              let from = nodeURL(drag.from), let to = nodeURL(target) else { return nil }
        return (from, to)
    }

    // MARK: The Overseer spotlight

    /// Light these notes (and dim the rest) for a while, labelled, so the user can find them.
    /// Notes not in the current graph are matched when the next graph loads. Spotlit notes may be
    /// in any solar system, so an open one closes first.
    func spotlight(_ urls: [URL], hold: TimeInterval = spotlightHold) {
        guard !urls.isEmpty else { return }
        if focusedSystem != nil { leaveSystem() }
        spotlightURLs = urls
        spotlightUntil = Date().addingTimeInterval(hold)
        resolveSpotlight()
        redrawIfStatic()
    }

    /// Start the spotlight's fade now (the user came back from reading one of its notes), the same
    /// way the "you were just here" highlight fades.
    func releaseSpotlight() {
        guard let until = spotlightUntil, until > Date() else { return }
        spotlightUntil = Date()
        redrawIfStatic()
    }

    private var spotlightActive: Bool { spotlightUntil.map { Date() < $0 } ?? false }

    private func resolveSpotlight() {
        guard let graph, spotlightActive else { return }
        let wanted = Set(spotlightURLs.map(\.standardizedFileURL))
        spotlightSet = Set(graph.nodes.indices.filter { wanted.contains(graph.nodes[$0].url.standardizedFileURL) })
    }

    // MARK: Attention (notes waiting for the user pulse, with a chime)

    /// The notes that need the user (AI changes awaiting review). New ones chime while the
    /// Starchart is open; on entering, the chime follows the entrance.
    func setAttention(_ urls: Set<URL>) {
        let before = attentionSet
        attentionURLs = Set(urls.map(\.standardizedFileURL))
        resolveAttention()
        if !animates, entered, graph != nil, !attentionChimePending, !attentionSet.subtracting(before).isEmpty {
            sound(.nextNode)
        }
        redrawIfStatic()
    }

    // MARK: Knowledge insights

    func setInsights(_ insights: KnowledgeInsights.Insights?, root: URL?) {
        self.insights = insights
        insightsRoot = root
        resolveInsights()
        redrawIfStatic()
    }

    /// A solar system's one-line summary, when the insights have one.
    func systemSummary(_ s: Int) -> String? { systemName(s).flatMap { insights?.summary(of: $0) } }

    private func resolveInsights() {
        guard let graph, let insights, let root = insightsRoot?.standardizedFileURL else { ghostLinks = []; staleFacts = [:]; return }
        var index: [URL: Int] = [:]
        for i in graph.nodes.indices where graph.nodes[i].kind == .note { index[graph.nodes[i].url.standardizedFileURL] = i }
        func body(_ path: String) -> Int? { index[root.appendingPathComponent(path).standardizedFileURL] }
        ghostLinks = insights.links.compactMap { l in body(l.from).flatMap { a in body(l.to).map { (a, $0) } } }
        var stale: [Int: String] = [:]
        for s in insights.stale { if let i = body(s.note), stale[i] == nil { stale[i] = s.fact } }
        staleFacts = stale
    }

    private func resolveAttention() {
        guard let graph else { attentionSet = []; return }
        attentionSet = Set(graph.nodes.indices.filter {
            graph.nodes[$0].needsAttention || attentionURLs.contains(graph.nodes[$0].url.standardizedFileURL)
        })
    }

    /// One beat of the attention pulse: every waiting body's ring is born on it (SkyRenderer), and
    /// the nextNode chime sounds with it while one of them is on screen.
    static let attentionPeriod: Double = 2.2
    private var attentionBeat: Int?

    private func chimeOnAttentionBeat(now: TimeInterval, size: CGSize, orbits: StarchartOrbits) {
        let beat = Int(floor(now / Self.attentionPeriod))
        guard beat != attentionBeat else { return }
        attentionBeat = beat
        guard entered, !attentionSet.isEmpty, !arrivalPending, arrivalStart == nil, orbits.alpha < 0.3 else { return }
        attentionChimePending = false
        let shown = systemBlend > 0.5 ? shownSystem : nil
        let visible = attentionSet.contains { i in
            guard orbits.pos.indices.contains(i), shown == nil || system(of: i) == shown else { return false }
            let p = toScreen(orbits.pos[i], size: size)
            return p.x > -20 && p.x < size.width + 20 && p.y > -20 && p.y < size.height + 20
        }
        if visible { sound(.nextNode) }
    }

    private func chimeForAttentionIfDue() {
        guard attentionChimePending, !arrivalPending, arrivalStart == nil, let orbits, orbits.alpha < 0.3 else { return }
        attentionChimePending = false
        if !attentionSet.isEmpty { sound(.nextNode) }
    }

    // MARK: Entering and leaving (the Starchart's sounds)

    /// The Starchart came on screen. In the Knowledge window it arrives: the screen starts black
    /// and the first frame with a graph zooms in out of it, the entrance sounds starting on that
    /// same frame (not before the graph has loaded). Without motion the sounds play at once.
    func didEnter() {
        guard !entered else { return }
        entered = true
        attentionChimePending = true
        guard soundsEnabled else { return }
        StarchartSound.shared.wake()          // audio hardware up while the graph loads
        if animates {
            arrivalPending = true
            arrivalStart = nil
            blackout = 1
            arrivalLabels = 0
            arriving = true
        } else {
            playEntranceSounds()
        }
    }

    private func playEntranceSounds() {
        guard soundsEnabled, entered else { return }
        StarchartSound.shared.play(.zoomEnter)
        StarchartSound.shared.play(.enter)
        StarchartSound.shared.startLoop()
    }

    /// Start the arrival on the first animated frame that has a graph, then fade the black.
    private func advanceArrival(now: TimeInterval) {
        if arrivalPending {
            arrivalPending = false
            arrivalStart = now
            let target = camera.zoom
            camera.zoom = target * Self.arrivalDepth
            cameraMove = CameraMove(start: now, duration: Self.arrivalDuration, fromPan: camera.pan,
                                    fromZoom: camera.zoom, toZoom: target,
                                    toPan: focusedSystem == nil ? camera.pan : nil, easeOut: true)
            playEntranceSounds()
        }
        guard let start = arrivalStart else { return }
        let p = min(1, max(0, (now - start) / Self.blackoutDuration))
        blackout = 1 - p * p * (3 - 2 * p)
        let l = min(1, max(0, ((now - start) / Self.arrivalDuration - 0.55) / 0.45))
        arrivalLabels = l * l * (3 - 2 * l)
        if now - start >= Self.arrivalDuration { finishArrival(playSounds: false) }
    }

    private func finishArrival(playSounds: Bool) {
        arrivalPending = false
        arrivalStart = nil
        blackout = 0
        arrivalLabels = 1
        if playSounds { playEntranceSounds() }
        if arriving { DispatchQueue.main.async { [weak self] in self?.arriving = false } }
    }

    /// The Starchart left the screen. After opening a note the exit is silent (the note's own
    /// sound already played).
    func didExit() {
        guard entered else { return }
        entered = false
        if obeliskOpen { obeliskOpen = false }
        attentionChimePending = false
        if arrivalPending || arrivalStart != nil {
            // Left mid-arrival: land the camera where it was headed.
            if let move = cameraMove, move.easeOut { camera.zoom = move.toZoom; if let p = move.toPan { camera.pan = p }; cameraMove = nil }
            finishArrival(playSounds: false)
        }
        let quiet = quietExit
        quietExit = false
        guard soundsEnabled else { return }
        if !quiet { StarchartSound.shared.play(.exit) }
        StarchartSound.shared.stopLoop()
        StarchartSound.shared.sleepSoon()
    }

    /// A body was opened: the teleport sound, and the exit that follows stays quiet.
    /// The obelisk's summary panel (clicking the obelisk): every agent and what it does.
    @Published var obeliskOpen = false

    func openObelisk(_ i: Int) {
        if let s = system(of: i), focusedSystem != s { enterSystem(s) }
        dismissHover()
        sound(.obelisk)
        obeliskOpen = true
    }

    func closeObelisk() {
        guard obeliskOpen else { return }
        obeliskOpen = false
        sound(.deselect)
    }

    /// A lost note was reborn from the Derelict.
    func reborn() { sound(.select) }

    func willOpen() {
        sound(.select)
        quietExit = true
    }

    private func sound(_ cue: StarchartSound.Cue) {
        guard soundsEnabled, entered else { return }
        StarchartSound.shared.play(cue)
    }

    // MARK: Preview factory (deterministic — renders the mock galaxy already settled)

    static func preview(graph: SkyGraph = .mock(), hovering: Int? = nil, minimumZoom: CGFloat = 0.35) -> NightSkyModel {
        let m = NightSkyModel()
        m.preservesPreviewGraph = true
        m.minimumZoom = minimumZoom
        let g = graph
        m.graph = g
        m.orbits = StarchartOrbits(graph: g, entrance: false)
        m.buildRelays()
        m.glow = [Double](repeating: 0, count: g.nodes.count)
        if let h = hovering, g.nodes.indices.contains(h) {
            m.hoverIndex = h
            m.focusIndex = h
            m.focusNeighbors = Set(g.adjacency[h])
            m.focusBlend = 1
            m.hoverBlend = 1
            m.glow[h] = 1
            for n in g.adjacency[h] { m.glow[n] = 0.75 }
        }
        return m
    }

    private func clearFocus() {
        hoverIndex = nil
        hoverInfo = nil
        hoveredSystem = nil
        focusIndex = nil
        focusNeighbors = []
        focusBlend = 0
        hoverBlend = 0
    }
}
