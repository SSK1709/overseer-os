//
//  StarchartOrbits.swift
//  Sentient OS macOS
//
//  Where everything in the Starchart is, every frame. Every note lives inside the black hole's
//  accretion disk. Each top-level folder is a solar system: its richest note is the star, the
//  rest are planets on their own orbits around it (Kepler-style: inner planets faster), and the
//  sparsest notes are dwarf planets on small, eccentric orbits. The solar systems themselves orbit
//  the black hole together, on one or more bands, so they never collide. Notes at the vault's top
//  level drift on their own as rogue bodies near the hole; the root README is the hole itself.
//
//  Positions are in the disk's own plane (world units, the hole at the origin); NightSkyModel
//  projects them with the disk's tilt (StarchartGeometry) so they sit in the shader's clouds.
//  Deterministic: the same vault always draws the same chart, and the clocks carry across
//  reloads so a refresh never jumps.
//
//  Key API: init(graph:entrance:clocks:) · step(elapsed:galaxyRate:planetRate:) · settle() ·
//  pos · systems · systemOf · orbit(of:) · spinPhase(_:) · alpha (the entrance, 1 → 0).
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation
import CoreGraphics

/// The disk's shape, shared by the layout, the camera and StarchartSpace.metal.
nonisolated enum StarchartGeometry {
    static let shadowRadius: CGFloat = 56          // the hole's shadow (world units)
    static let roll: CGFloat = -0.18               // the disk ellipse's on-screen tilt (rad)
    static let squash: CGFloat = 0.78              // minor/major axis ratio: nearly face-on
    static let rogueRadius: CGFloat = 128          // loose top-level notes drift here
    static let systemOrbitPeriod: Double = 9 * 60  // the solar systems go round the hole once in 9 min
    static let innerPlanetPeriod: Double = 26      // the innermost planet goes round its star in 26 s
    static let entranceDuration: Double = 2.4

    /// Disk plane → screen-plane offset (before zoom): foreshorten, then tilt.
    static let rollCos = cos(roll), rollSin = sin(roll)   // computed once (project runs per body, per frame)

    @inline(__always)
    static func project(_ w: CGPoint) -> CGPoint {
        let y = w.y * squash
        return CGPoint(x: w.x * rollCos - y * rollSin, y: w.x * rollSin + y * rollCos)
    }

    static func unproject(_ p: CGPoint) -> CGPoint {
        let x = p.x * rollCos + p.y * rollSin, y = -p.x * rollSin + p.y * rollCos
        return CGPoint(x: x, y: y / squash)
    }
}

/// One solar system: a folder's notes around its brightest note.
struct StarchartSystem {
    let domain: Int
    let star: Int                 // node index of the star (the folder's richest note)
    let planets: [Int]            // node indices, innermost first
    let band: CGFloat             // distance of its star from the hole
    let angle: Double             // its place on the band at clock 0
    let extent: CGFloat           // radius of its outermost orbit
    /// Out of orbit: it holds its place beside the disk instead of turning round the hole
    /// (the agents' system, round its obelisk).
    var fixed = false
}

/// A body's orbit around its centre (a star, or the hole for rogue bodies).
struct StarchartOrbit {
    let a: CGFloat                // semi-major axis
    let e: CGFloat                // eccentricity (0 for planets, ~0.2–0.3 for dwarf planets)
    let periapsis: Double         // direction of the closest approach
    let phase: Double             // true anomaly at clock 0
    let omega: Double             // rad/s
    let dwarf: Bool
    let spinRate: Double          // the body's own rotation, rad/s

    /// Offset from the centre at this clock (polar ellipse with the centre at one focus).
    func offset(at clock: Double) -> CGPoint {
        let theta = phase + omega * clock
        let r = a * (1 - e * e) / (1 + e * CGFloat(cos(theta - periapsis)))
        return CGPoint(x: r * CGFloat(cos(theta)), y: r * CGFloat(sin(theta)))
    }
}

final class StarchartOrbits {
    struct Clocks { var galaxy: Double = 0; var planets: Double = 0 }

    let systems: [StarchartSystem]
    /// Node index → index into `systems`, or -1 (the hole, rogue bodies).
    let systemOf: [Int]
    /// The disk's outer radius: just past the outermost system.
    let outerRadius: CGFloat
    /// What the camera must be able to show: the disk, and any system parked beside it.
    let reachRadius: CGFloat
    /// Where a detached system is parked (disk-plane angle): upper left on screen.
    static let detachedAngle = -2.45
    /// Where the Derelict is parked: opposite, lower right on screen.
    static let derelictAngle = -2.45 + Double.pi
    private let orbits: [StarchartOrbit?]           // per node; nil for stars and the hole
    private let graph: SkyGraph
    private(set) var pos: [CGPoint]
    private(set) var alpha: Double                  // 1 = the entrance just began → 0 = settled
    private(set) var clocks: Clocks
    private var entranceTime: Double = 0

    var isAwake: Bool { alpha > 0 }

    /// Each system's band by folder name, so a reload keeps every system where it was.
    private(set) var bandByName: [String: Int] = [:]
    private(set) var bandCount = 1

    /// `previous`: the sky this replaces. Surviving systems keep their bands, and systems sit on a
    /// band in name order, so deleting or adding a note never reshuffles the galaxy.
    init(graph: SkyGraph, entrance: Bool, clocks: Clocks = Clocks(), previous: StarchartOrbits? = nil) {
        self.graph = graph
        self.clocks = clocks
        alpha = entrance ? 1 : 0
        let count = graph.nodes.count

        // Members per folder, richest first; the richest note is the star (other kinds orbit it).
        // An obelisk always takes the centre: in the agents' system no agent or note is the star.
        var members = [[Int]](repeating: [], count: graph.domains.count)
        for (i, n) in graph.nodes.enumerated() where !n.isRoot && n.domain >= 0 && n.domain < members.count {
            members[n.domain].append(i)
        }
        for d in members.indices {
            members[d].sort {
                let a = graph.nodes[$0], b = graph.nodes[$1]
                if a.kind.isLandmark != b.kind.isLandmark { return a.kind.isLandmark }
                if (a.kind == .note) != (b.kind == .note) { return a.kind == .note }
                return a.richness != b.richness ? a.richness > b.richness : $0 < $1
            }
        }
        // The obelisk's system keeps apart: off the bands, parked beside the disk (below).
        let detached = members.indices.filter { !members[$0].isEmpty && graph.nodes[members[$0][0]].kind.isLandmark }
        let filled = members.indices.filter { !members[$0].isEmpty && !detached.contains($0) }

        // Bands: one ring for a few systems, more for many. Bigger systems take the outer bands.
        let n = filled.count
        let bandCount = n <= 7 ? 1 : (n <= 16 ? 2 : 3)
        let bandRadii: [CGFloat] = switch bandCount {
        case 1: [255]
        case 2: [215, 350]
        default: [190, 288, 386]
        }
        let bySize = filled.sorted { members[$0].count != members[$1].count ? members[$0].count > members[$1].count : $0 < $1 }
        var bandOf: [Int: Int] = [:]
        for (rank, d) in bySize.enumerated() { bandOf[d] = bandCount - 1 - rank % bandCount }
        if let previous, previous.bandCount == bandCount {
            for d in filled { if let b = previous.bandByName[graph.domains[d]] { bandOf[d] = b } }
        }
        var perBand = [[Int]](repeating: [], count: bandCount)
        for d in filled.sorted(by: { graph.domains[$0] < graph.domains[$1] }) { perBand[bandOf[d]!].append(d) }
        self.bandCount = bandCount
        bandByName = Dictionary(uniqueKeysWithValues: filled.map { (graph.domains[$0], bandOf[$0]!) })

        var systems: [StarchartSystem] = []
        var systemOf = [Int](repeating: -1, count: count)
        var orbits = [StarchartOrbit?](repeating: nil, count: count)
        let radialRoom: CGFloat = bandCount == 1 ? 110 : (bandRadii[1] - bandRadii[0]) * 0.47
        for (b, domains) in perBand.enumerated() {
            let r = bandRadii[b]
            let slots = max(domains.count, 1)
            let arcRoom = 2 * .pi * r / CGFloat(slots) * 0.42
            for (j, d) in domains.enumerated() {
                let wanted = 16 + 5.2 * CGFloat(members[d].count - 1)
                let cap = min(84, radialRoom, arcRoom)
                let angle = -Double.pi / 2 + 2 * .pi * Double(j) / Double(slots) + Double(b) * .pi / Double(slots)
                let placed = Self.placeSystem(members[d], name: graph.domains[d], graph: graph, previous: previous,
                                              extent: max(18, min(wanted, cap)), cap: max(18, cap), orbits: &orbits)
                systemOf[placed.star] = systems.count
                for p in placed.planets { systemOf[p] = systems.count }
                systems.append(StarchartSystem(domain: d, star: placed.star, planets: placed.planets, band: r, angle: angle,
                                               extent: placed.extent))
            }
        }
        // Detached systems: beyond the outermost band, up and to the left on screen, holding still.
        let diskEdge = (systems.map { $0.band + $0.extent }.max() ?? 330) + 95
        var parked: [Double: Int] = [:]                 // systems already parked at each angle
        for d in detached {
            let angle = graph.nodes[members[d][0]].kind == .wreck ? Self.derelictAngle : Self.detachedAngle
            let j = parked[angle, default: 0]
            parked[angle] = j + 1
            let placed = Self.placeSystem(members[d], name: graph.domains[d], graph: graph, previous: previous,
                                          extent: max(30, min(16 + 7 * CGFloat(members[d].count - 1), 96)), cap: 96,
                                          orbits: &orbits)
            let extent = placed.extent
            systemOf[placed.star] = systems.count
            for p in placed.planets { systemOf[p] = systems.count }
            let band = max(400, diskEdge) + 70 + extent + CGFloat(j) * (2 * extent + 40)
            systems.append(StarchartSystem(domain: d, star: placed.star, planets: placed.planets, band: band,
                                           angle: angle, extent: extent, fixed: true))
        }
        // Rogue bodies: top-level notes outside any folder, on their own ring near the hole.
        let rogues = graph.nodes.indices.filter { !graph.nodes[$0].isRoot && graph.nodes[$0].domain < 0 }
        for (k, i) in rogues.enumerated() {
            let phase = 2 * .pi * Double(k) / Double(max(rogues.count, 1)) + graph.nodes[i].twinklePhase * 0.2
            let a = StarchartGeometry.rogueRadius + CGFloat(k % 3) * 9
            orbits[i] = StarchartOrbit(a: a, e: 0, periapsis: 0, phase: phase,
                                       omega: 2 * .pi / StarchartGeometry.systemOrbitPeriod,
                                       dwarf: false, spinRate: 0.8)
        }
        self.systems = systems
        self.systemOf = systemOf
        self.orbits = orbits
        outerRadius = max(400, (systems.filter { !$0.fixed }.map { $0.band + $0.extent }.max() ?? 330) + 95)
        reachRadius = max(outerRadius, (systems.filter(\.fixed).map { $0.band + $0.extent + 30 }.max() ?? 0))
        pos = [CGPoint](repeating: .zero, count: count)
        recompute()
    }

    /// A system's star, planets and orbits. Against the sky it replaces (`previous`), a reload
    /// changes only what changed: the star stays the star while it is still here, every surviving
    /// planet keeps its own orbit, and only a new planet gets a fresh one. Without this, deleting
    /// one note re-ranked every planet after it, and the whole system rearranged itself at once.
    private static func placeSystem(_ members: [Int], name: String, graph: SkyGraph, previous: StarchartOrbits?,
                                    extent fresh: CGFloat, cap: CGFloat, orbits: inout [StarchartOrbit?])
        -> (star: Int, planets: [Int], extent: CGFloat) {
        var star = members[0]
        var old: StarchartSystem?
        if let previous {
            old = previous.systems.first { previous.graph.domains.indices.contains($0.domain) && previous.graph.domains[$0.domain] == name }
            if let old, !graph.nodes[star].kind.isLandmark {
                let url = previous.graph.nodes[old.star].url
                if let kept = members.first(where: { graph.nodes[$0].url == url }) { star = kept }
            }
        }
        let planets = members.filter { $0 != star }
        let extent = old.map { min(max($0.extent, fresh), max($0.extent, cap)) } ?? fresh
        var oldOrbit: [URL: StarchartOrbit] = [:]
        if let previous, let old {
            for p in old.planets { if let o = previous.orbits[p] { oldOrbit[previous.graph.nodes[p].url] = o } }
        }
        for (k, p) in planets.enumerated() {
            orbits[p] = oldOrbit[graph.nodes[p].url] ?? planetOrbit(graph.nodes[p], k: k, of: planets.count, extent: extent)
        }
        let innermostFirst = planets.sorted { (orbits[$0]?.a ?? 0, $0) < (orbits[$1]?.a ?? 0, $1) }
        return (star, innermostFirst, extent)
    }

    /// Planet k of m: richer planets orbit closer. Spacing fills the system's extent; phases are
    /// spread by the golden angle so neighbours on adjacent orbits sit apart.
    private static func planetOrbit(_ node: SkyNode, k: Int, of m: Int, extent: CGFloat) -> StarchartOrbit {
        let r0: CGFloat = 13
        let f = m <= 1 ? 0.45 : pow(CGFloat(k) / CGFloat(m - 1), 0.9)
        let a = r0 + (extent - r0) * f
        let dwarf = node.richness < 0.18
        let e: CGFloat = dwarf ? 0.2 + 0.1 * CGFloat(node.twinkleSpeed - 1.1) / 2.1 : 0
        let period = StarchartGeometry.innerPlanetPeriod * pow(Double(a / r0), 1.5)
        return StarchartOrbit(a: dwarf ? a * 0.92 : a, e: e,
                              periapsis: node.twinklePhase * 2.3,
                              phase: Double(k) * 2.39996 + node.twinklePhase,
                              omega: 2 * .pi / period,
                              dwarf: dwarf,
                              spinRate: 0.5 + node.twinkleSpeed * 0.4)
    }

    // MARK: Time

    /// Advance the clocks; a rate of 0 holds that motion still (hover, a link being drawn).
    func step(elapsed: Double, galaxyRate: Double, planetRate: Double) {
        clocks.galaxy += elapsed * galaxyRate
        clocks.planets += elapsed * planetRate
        if alpha > 0 {
            entranceTime += elapsed
            alpha = max(0, 1 - entranceTime / StarchartGeometry.entranceDuration)
        }
        recompute()
    }

    func settle() {
        alpha = 0
        recompute()
    }

    // MARK: Geometry

    func systemCenter(_ s: Int) -> CGPoint {
        guard systems.indices.contains(s) else { return .zero }
        return pos[systems[s].star]
    }

    func orbit(of i: Int) -> StarchartOrbit? { orbits.indices.contains(i) ? orbits[i] : nil }

    /// The body's own rotation angle (for the meridians drawn on planets up close).
    func spinPhase(_ i: Int) -> Double {
        (orbit(of: i)?.spinRate ?? 0.4) * clocks.planets + graph.nodes[i].twinklePhase
    }

    /// Which system's area holds this disk-plane point (its outermost orbit plus a margin), if any.
    func system(at w: CGPoint) -> Int? {
        var best: (s: Int, d: CGFloat)?
        for (s, sys) in systems.enumerated() {
            let d = (pos[sys.star] - w).length
            if d < sys.extent + 12 && d < (best?.d ?? .infinity) { best = (s, d) }
        }
        return best?.s
    }

    /// 0 → 1 as the entrance unwinds (eased); the disk grows with it.
    var reveal: Double { 1 - pow(alpha, 3) }

    private func recompute() {
        let galaxyTurn = 2 * .pi / StarchartGeometry.systemOrbitPeriod * clocks.galaxy
        // The entrance: everything unwinds out of the hole along a spiral and settles in place.
        let p = 1 - alpha
        let ease = 1 - pow(1 - p, 3)
        let scale = CGFloat(0.12 + 0.88 * ease)
        let twist = (1 - ease) * 1.6
        func place(_ w: CGPoint) -> CGPoint {
            guard alpha > 0 else { return w }
            let c = CGFloat(cos(-twist)), s = CGFloat(sin(-twist))
            return CGPoint(x: (w.x * c - w.y * s) * scale, y: (w.x * s + w.y * c) * scale)
        }
        for sys in systems {
            let ang = sys.angle + (sys.fixed ? 0 : galaxyTurn)
            let center = CGPoint(x: sys.band * CGFloat(cos(ang)), y: sys.band * CGFloat(sin(ang)))
            pos[sys.star] = place(center)
            for planet in sys.planets {
                guard let o = orbits[planet] else { continue }
                pos[planet] = place(center + o.offset(at: clocks.planets))
            }
        }
        for (i, n) in graph.nodes.enumerated() where n.isRoot { pos[i] = .zero }
        for (i, n) in graph.nodes.enumerated() where !n.isRoot && n.domain < 0 {
            guard let o = orbits[i] else { continue }
            pos[i] = place(o.offset(at: clocks.galaxy))
        }
    }
}

// MARK: - Vector helpers (world positions are CGPoints; the whole sky shares these)

extension CGPoint {
    static func + (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x + r.x, y: l.y + r.y) }
    static func - (l: CGPoint, r: CGPoint) -> CGPoint { CGPoint(x: l.x - r.x, y: l.y - r.y) }
    static func * (l: CGPoint, r: CGFloat) -> CGPoint { CGPoint(x: l.x * r, y: l.y * r) }
    static func += (l: inout CGPoint, r: CGPoint) { l = l + r }
    static func -= (l: inout CGPoint, r: CGPoint) { l = l - r }
    var length: CGFloat { sqrt(x * x + y * y) }
}
