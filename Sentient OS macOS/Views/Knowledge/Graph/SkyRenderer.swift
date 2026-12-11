//
//  SkyRenderer.swift
//  Sentient OS macOS
//
//  All Canvas drawing for the Starchart, painter's order: orbit rings (the hovered or open solar
//  system) → solar-system names → the center breath → threads (resting, then ignited) → photon
//  pulses → bodies (points of light in their system's hue; stars with diffraction spikes, which
//  sharpen inside an open system, where planets become glowing hexagons; agents and projects add a
//  mark of their kind: a ring with a satellite, corner brackets) → the attention pulse →
//  the command layer → note titles (semantic zoom).
//  The space, the black hole and its disk are StarchartSpace.metal, underneath. Stateless: reads
//  NightSkyModel each frame.
//
//  Performance rules inherited from Orb.swift: no per-frame blur filters — every glow here is a
//  layered radial gradient; resting threads batch into two stroked Paths.
//

import SwiftUI

struct SkyRenderer {

    typealias RGB = (r: Double, g: Double, b: Double)

    /// Ten desaturated solar-system hues, indexed by SkyGraph.hue(domain) (a system keeps its hue
    /// across reloads; see NightSkyModel.load).
    /// Kept as components so cores can be mixed toward white without Color introspection.
    private static let palette: [RGB] = [
        (1.00, 0.80, 0.55),  // gold
        (0.45, 0.85, 0.78),  // teal
        (0.72, 0.62, 1.00),  // violet
        (1.00, 0.62, 0.70),  // rose
        (0.55, 0.75, 1.00),  // sky
        (0.68, 0.88, 0.62),  // sage
        (1.00, 0.72, 0.55),  // peach
        (0.60, 0.62, 0.98),  // indigo
        (0.55, 0.92, 0.80),  // mint
        (0.82, 0.70, 0.98),  // lavender
    ]
    private static let dawn = (r: 0.333, g: 0.757, b: 0.941)   // Theme.dawnCyan's components

    static func domainColor(_ d: Int, alpha: Double = 1) -> Color {
        guard d >= 0 else { return Color(red: 1, green: 0.93, blue: 0.85, opacity: alpha) }   // the sun: warm white
        let c = palette[d % palette.count]
        return Color(red: c.r, green: c.g, blue: c.b, opacity: alpha)
    }

    /// A nanite's light color for a given richness (0…1). Sparse notes sit almost at white; rich
    /// notes go past the palette's pastel toward a fully saturated version of their hue.
    private static func naniteRGB(_ d: Int, richness s: Double) -> RGB {
        guard d >= 0 else { return (1, 0.93, 0.85) }
        let c = palette[d % palette.count]
        let luma = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        let boost = 1 + 1.4 * s                        // stretch chroma away from gray
        func sat(_ v: Double) -> Double { min(1, max(0, luma + (v - luma) * boost)) }
        let k = 0.03 + 0.97 * pow(s, 0.8)             // 0 → white, 1 → saturated hue
        func mix(_ v: Double) -> Double { 1 + (sat(v) - 1) * k }
        return (mix(c.r), mix(c.g), mix(c.b))
    }

    private static func naniteColor(_ d: Int, richness: Double, alpha: Double) -> Color {
        color(naniteRGB(d, richness: richness), alpha: alpha)
    }

    /// A star's core: white-hot, kissed by its (richness-saturated) hue.
    private static func coreColor(_ d: Int, richness: Double, alpha: Double) -> Color {
        let c = naniteRGB(d, richness: richness)
        let w = 0.70 - 0.25 * richness
        return Color(red: w + (1 - w) * c.r, green: w + (1 - w) * c.g, blue: w + (1 - w) * c.b, opacity: alpha)
    }

    static func color(_ c: RGB, alpha: Double) -> Color {
        Color(red: c.r, green: c.g, blue: c.b, opacity: alpha)
    }

    /// Mix toward white.
    static func whiter(_ c: RGB, _ k: Double) -> RGB {
        (c.r + (1 - c.r) * k, c.g + (1 - c.g) * k, c.b + (1 - c.b) * k)
    }

    // MARK: The frame

    static func draw(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel, t: TimeInterval) {
        guard let graph = model.graph, let sim = model.orbits else { return }
        let cam = model.camera
        let zf = CGFloat(pow(Double(cam.zoom), 0.62))          // star sizes scale sub-linearly

        // Assembly reveal: stars ignite as they fly in; threads fade in last, once things settle.
        let heat = sim.alpha
        let starReveal = min(1, (1 - heat) * 3 + 0.15)
        let threadReveal = max(0, min(1, (0.55 - heat) / 0.45))

        let focusSet: Set<Int> = {
            guard let f = model.focusIndex else { return model.spotlightSet }   // Overseer spotlight
            return model.focusNeighbors.union([f])
        }()

        // Space and the singularity are rendered per pixel by StarchartSpace.metal underneath.
        drawOrbitRings(ctx, size: size, model: model, sim: sim)
        drawSystemLabels(ctx, size: size, model: model, graph: graph, sim: sim,
                         reveal: threadReveal, dim: 1 - 0.5 * model.focusBlend)
        drawBreath(ctx, size: size, model: model, t: t, reveal: threadReveal)
        drawThreads(ctx, size: size, model: model, graph: graph, sim: sim,
                    reveal: threadReveal, focusSet: focusSet, zf: zf)
        drawPulses(ctx, size: size, model: model, graph: graph, sim: sim, t: t, reveal: threadReveal)
        drawStars(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf,
                  starReveal: starReveal, focusSet: focusSet)
        drawBirths(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf)
        drawDissolves(ctx, size: size, model: model, sim: sim, t: t, zf: zf)
        drawAttention(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf, reveal: starReveal)
        drawCommandLayer(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf)
        drawTitles(ctx, size: size, model: model, graph: graph, sim: sim, zf: zf,
                   reveal: starReveal, focusSet: focusSet, t: t)
    }

    /// The command surface: a slowly turning ring around each selected star, and the thread being
    /// drawn while the user ⌥-drags from one star toward another.
    private static func drawCommandLayer(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                         graph: SkyGraph, sim: StarchartOrbits, t: TimeInterval, zf: CGFloat) {
        let ring = Color(red: 0.55, green: 0.92, blue: 1.0)
        func ringPath(_ i: Int, scale: CGFloat) -> (Path, CGPoint) {
            let p = model.toScreen(sim.pos[i], size: size)
            let r = max(starRadius(graph.nodes[i], zf: zf) * scale, 9)
            return (Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), p)
        }
        for i in model.selectedSet where graph.nodes.indices.contains(i) {
            let (path, _) = ringPath(i, scale: 2.4)
            var glow = ctx
            glow.blendMode = .plusLighter
            glow.stroke(path, with: .color(ring.opacity(0.22)), lineWidth: 5)
            ctx.stroke(path, with: .color(ring.opacity(0.9)),
                       style: StrokeStyle(lineWidth: 1.2, dash: [5, 3.5], dashPhase: CGFloat(t * 6)))
        }
        guard let drag = model.linkDrag, graph.nodes.indices.contains(drag.from) else { return }
        let start = model.toScreen(sim.pos[drag.from], size: size)
        var end = drag.pointer
        if let target = drag.target, graph.nodes.indices.contains(target) {
            let (path, p) = ringPath(target, scale: 2.8)
            end = p
            ctx.stroke(path, with: .color(ring.opacity(0.95)), lineWidth: 1.6)
        }
        var thread = Path(); thread.move(to: start); thread.addLine(to: end)
        var glow = ctx
        glow.blendMode = .plusLighter
        glow.stroke(thread, with: .color(ring.opacity(0.25)), lineWidth: 6)
        ctx.stroke(thread, with: .color(ring.opacity(drag.target == nil ? 0.6 : 0.95)),
                   style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: drag.target == nil ? [6, 5] : []))
    }

    // MARK: Solar systems

    /// How much a body is dimmed because another solar system is open (1 = not at all).
    static func systemVisibility(_ i: Int, model: NightSkyModel) -> Double {
        guard let shown = model.shownSystem, model.systemBlend > 0 else { return 1 }
        return model.system(of: i) == shown ? 1 : 1 - 0.85 * model.systemBlend
    }

    /// A body's orbit as a screen path (an ellipse with its centre body at one focus).
    private static func orbitPath(_ o: StarchartOrbit, around c: CGPoint, transform: CGAffineTransform) -> Path {
        let b = o.a * sqrt(max(0, 1 - o.e * o.e))
        let rect = CGRect(x: -o.a * o.e - o.a, y: -b, width: 2 * o.a, height: 2 * b)
        let local = CGAffineTransform(rotationAngle: o.periapsis).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
        return Path(ellipseIn: rect).applying(local.concatenating(transform))
    }

    /// The open solar system's orbits (and, in the galaxy, faintly the hovered system's), so its
    /// planets read as going round their star. Dwarf planets' eccentric orbits are dashed.
    private static func drawOrbitRings(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel, sim: StarchartOrbits) {
        let transform = model.worldTransform(size: size)
        func rings(_ s: Int, alpha: Double, boundary: Bool) {
            guard alpha > 0.01, sim.systems.indices.contains(s) else { return }
            let sys = sim.systems[s]
            let c = sim.pos[sys.star]
            let tint = domainColor(model.graph?.hue(sys.domain) ?? sys.domain, alpha: 1)
            for p in sys.planets {
                guard let o = sim.orbit(of: p) else { continue }
                let path = orbitPath(o, around: c, transform: transform)
                ctx.stroke(path, with: .color(tint.opacity(0.16 * alpha)),
                           style: StrokeStyle(lineWidth: 0.8, dash: o.dwarf ? [3, 4] : []))
            }
            if boundary {
                let edge = StarchartOrbit(a: sys.extent + 9, e: 0, periapsis: 0, phase: 0, omega: 0, dwarf: false, spinRate: 0)
                ctx.stroke(orbitPath(edge, around: c, transform: transform),
                           with: .color(tint.opacity(0.32 * alpha)), lineWidth: 1)
            }
        }
        if let shown = model.shownSystem { rings(shown, alpha: model.systemBlend, boundary: false) }
        if let hovered = model.hoveredSystemShown, hovered != model.shownSystem {
            rings(hovered, alpha: model.hoveredSystemBlend * (1 - model.systemBlend) * 0.8, boundary: true)
        }
    }

    /// Notes waiting for the user (AI changes to review): an amber ring that keeps expanding
    /// outward, and a steady warm glow.
    private static func drawAttention(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                      graph: SkyGraph, sim: StarchartOrbits, t: TimeInterval, zf: CGFloat, reveal: Double) {
        guard !model.attentionSet.isEmpty, reveal > 0.05 else { return }
        let amber = (r: 1.0, g: 0.74, b: 0.32)
        var light = ctx
        light.blendMode = .plusLighter
        for i in model.attentionSet where graph.nodes.indices.contains(i) && !graph.nodes[i].isRoot {
            let p = model.toScreen(sim.pos[i], size: size)
            guard p.x > -60, p.x < size.width + 60, p.y > -60, p.y < size.height + 60 else { continue }
            let vis = systemVisibility(i, model: model) * reveal * model.birthReveal(graph.nodes[i].url, t: t)
            let r = max(bodyRadius(graph.nodes[i], zf: zf, close: model.systemBlend), 3)
            let phase = attentionPhase(t)
            let ringR = r * (1.8 + 3.2 * phase)
            ctx.stroke(circle(p, ringR), with: .color(Color(red: amber.r, green: amber.g, blue: amber.b,
                                                            opacity: 0.75 * (1 - phase) * vis)), lineWidth: 1.3)
            let glowR = r * 4
            light.fill(circle(p, glowR), with: .radialGradient(
                Gradient(colors: [Color(red: amber.r, green: amber.g, blue: amber.b, opacity: 0.22 * vis), .clear]),
                center: p, startRadius: 0, endRadius: glowR))
        }
    }

    /// Where the shared attention beat is (0 = a ring is born, and the chime sounds; NightSkyModel).
    private static func attentionPhase(_ t: TimeInterval) -> Double {
        let x = t / NightSkyModel.attentionPeriod
        return x - x.rounded(.down)
    }

    /// The singularity's shadow radius on screen (StarchartSpace.metal renders the hole).
    static func horizonRadius(zoom: CGFloat) -> CGFloat { StarchartGeometry.shadowRadius * zoom }

    /// How far (screen px) labels and hit-testing keep clear of the singularity's center.
    private static func sunClearance(zoom: CGFloat) -> CGFloat { horizonRadius(zoom: zoom) * 1.25 }

    /// Threads into the singularity run to the shadow's edge and fade out over this distance
    /// from the center, so they sink into the disk's light instead of stopping short.
    private static func threadFadeStart(zoom: CGFloat) -> CGFloat { horizonRadius(zoom: zoom) * 2.4 }

    /// Shading for a root thread: `outerColor` at the note, dissolving to nothing at `inner`
    /// (the shadow's edge) over the last stretch inside the accretion disk.
    private static func sinkingShading(from outer: CGPoint, to inner: CGPoint, outerColor: Color,
                                       innerColor: Color, fadeLength: CGFloat) -> GraphicsContext.Shading {
        let len = max((outer - inner).length, 1)
        let solid = max(0, min(1, 1 - fadeLength / len))      // where the fade begins, from `outer`
        return .linearGradient(Gradient(stops: [
            .init(color: outerColor, location: 0),
            .init(color: innerColor, location: solid),
            .init(color: innerColor.opacity(0), location: 1)]),
            startPoint: outer, endPoint: inner)
    }

    /// Move `p` toward `q` by `d` screen px (stops root-incident threads at the sun's rim).
    private static func pulledIn(_ p: CGPoint, toward q: CGPoint, by d: CGFloat) -> CGPoint {
        let dx = q.x - p.x, dy = q.y - p.y
        let len = sqrt(dx * dx + dy * dy)
        guard len > d else { return q }
        return CGPoint(x: p.x + dx / len * d, y: p.y + dy / len * d)
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    // MARK: The center breath (a barely-there luminance wave every ~11s — the heartbeat)

    private static func drawBreath(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   t: TimeInterval, reveal: Double) {
        guard reveal > 0.3 else { return }
        let period = 11.0
        let phase = t.truncatingRemainder(dividingBy: period) / period
        guard phase < 0.5 else { return }
        let p = phase / 0.5
        let ease = 1 - pow(1 - p, 2)
        let center = model.toScreen(.zero, size: size)
        let r = (40 + 560 * ease) * model.camera.zoom
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                 with: .radialGradient(Gradient(colors: [.white.opacity(0.030 * (1 - p) * reveal), .clear]),
                                       center: center, startRadius: 0, endRadius: r))
    }

    // MARK: Threads

    private static func drawThreads(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                    graph: SkyGraph, sim: StarchartOrbits,
                                    reveal: Double, focusSet: Set<Int>, zf: CGFloat) {
        guard reveal > 0.01 else { return }
        // A spotlight (Show on map, Sidekick) dims the other threads harder than hovering does.
        let dim = 1 - max(0.55 * model.focusBlend, model.focusIndex == nil ? 0.8 * model.spotlightBlend : 0)
        let root = graph.rootIndex
        let horizon = horizonRadius(zoom: model.camera.zoom)
        let fadeLength = threadFadeStart(zoom: model.camera.zoom) - horizon

        /// Endpoints with the root's end pulled back to the shadow's edge. `sinks` = the second
        /// point is the root end (endpoints are swapped so the note always comes first).
        func endpoints(_ e: SkyEdge) -> (CGPoint, CGPoint, sinks: Bool)? {
            var a = model.toScreen(sim.pos[e.a], size: size)
            var b = model.toScreen(sim.pos[e.b], size: size)
            var sinks = false
            if e.a == root { a = pulledIn(a, toward: b, by: horizon); swap(&a, &b); sinks = true }
            else if e.b == root { b = pulledIn(b, toward: a, by: horizon); sinks = true }
            return (b - a).length > 2 ? (a, b, sinks) : nil
        }

        // Resting threads batch into two paths (one stroke call each); threads into the
        // singularity are stroked one by one so they can fade into it.
        // Inside an open solar system, its own threads stay; the rest fade back.
        let away = 1 - 0.85 * model.systemBlend
        func edgeVisibility(_ e: SkyEdge) -> Double {
            min(systemVisibility(e.a, model: model), systemVisibility(e.b, model: model))
        }
        var same = Path()
        var cross = Path()
        var inside = Path()
        // A thread is inside the open system when both its ends belong to it. (This was `vis > 0.99`,
        // which every thread passes once systemBlend < 0.012: the last frame of a zoom-out drew them
        // all at the inside brightness, a one-frame flash.)
        var insideSame = Path()
        let shown = model.systemBlend > 0 ? model.shownSystem : nil
        func insideShown(_ e: SkyEdge) -> Bool {
            guard let shown else { return false }
            return model.system(of: e.a) == shown && model.system(of: e.b) == shown
        }
        for e in graph.edges {
            guard let (a, b, sinks) = endpoints(e) else { continue }
            let vis = edgeVisibility(e)
            if sinks {
                let c = Color.white.opacity((e.sameDomain ? 0.075 : 0.05) * reveal * dim * vis)
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: sinkingShading(from: a, to: b, outerColor: c, innerColor: c,
                                                   fadeLength: fadeLength), lineWidth: 0.8)
            } else if insideShown(e) {
                if e.sameDomain { insideSame.move(to: a); insideSame.addLine(to: b) }
                else { inside.move(to: a); inside.addLine(to: b) }
            }
            else if e.sameDomain { same.move(to: a); same.addLine(to: b) }
            else { cross.move(to: a); cross.addLine(to: b) }
        }
        // Inside threads brighten to 0.10 with the zoom in, and back, rather than stepping.
        let b = model.systemBlend
        ctx.stroke(insideSame, with: .color(.white.opacity((0.075 + 0.025 * b) * reveal * dim)), lineWidth: 0.8 + 0.1 * b)
        ctx.stroke(inside, with: .color(.white.opacity((0.05 + 0.05 * b) * reveal * dim)), lineWidth: 0.8 + 0.1 * b)
        ctx.stroke(same, with: .color(.white.opacity(0.075 * reveal * dim * away)), lineWidth: 0.8)
        ctx.stroke(cross, with: .color(.white.opacity(0.05 * reveal * dim * away)), lineWidth: 0.8)

        // Ghost threads: links the knowledge insights suggest, faint and dashed.
        if !model.ghostLinks.isEmpty {
            var ghosts = Path()
            var vis = 0.0
            for (a, b) in model.ghostLinks where sim.pos.indices.contains(a) && sim.pos.indices.contains(b) {
                let pa = model.toScreen(sim.pos[a], size: size), pb = model.toScreen(sim.pos[b], size: size)
                guard (pb - pa).length > 2 else { continue }
                ghosts.move(to: pa); ghosts.addLine(to: pb)
                vis = max(vis, min(systemVisibility(a, model: model), systemVisibility(b, model: model)))
            }
            ctx.stroke(ghosts, with: .color(Color(red: 0.78, green: 0.86, blue: 1).opacity(0.22 * reveal * dim * max(vis, away))),
                       style: StrokeStyle(lineWidth: 0.9, lineCap: .round, dash: [2.5, 5]))
        }

        // Ignited threads: the focused star's edges light up as domain→domain gradients.
        func ignite(_ center: Int, intensity: Double) {
            guard intensity > 0.02 else { return }
            for e in graph.edges where e.a == center || e.b == center {
                guard let (pa, pb, sinks) = endpoints(e) else { continue }
                var p = Path()
                p.move(to: pa)
                p.addLine(to: pb)
                let shading: GraphicsContext.Shading
                if sinks {
                    let note = e.a == root ? e.b : e.a
                    let c = domainColor(graph.hue(graph.nodes[note].domain), alpha: 0.9 * intensity)
                    shading = sinkingShading(from: pa, to: pb, outerColor: c, innerColor: c,
                                             fadeLength: fadeLength)
                } else {
                    shading = .linearGradient(
                        Gradient(colors: [domainColor(graph.hue(graph.nodes[e.a].domain), alpha: 0.9 * intensity),
                                          domainColor(graph.hue(graph.nodes[e.b].domain), alpha: 0.9 * intensity)]),
                        startPoint: pa, endPoint: pb)
                }
                var wide = ctx
                wide.opacity = 0.28 * intensity
                wide.stroke(p, with: shading, lineWidth: 4.5)
                ctx.stroke(p, with: shading, lineWidth: 1.3)
            }
        }
        if let f = model.focusIndex { ignite(f, intensity: model.hoverBlend * reveal) }
        if let h = model.highlightIndex, h != model.focusIndex,
           model.glow.indices.contains(h) {
            ignite(h, intensity: model.glow[h] * 0.7 * reveal)
        }
    }

    // MARK: Light along the threads (synapses, the neural relay, the inflow)

    private static func drawPulses(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: StarchartOrbits, t: TimeInterval, reveal: Double) {
        guard !model.pulses.isEmpty else { return }
        var light = ctx
        light.blendMode = .plusLighter
        let horizon = horizonRadius(zoom: model.camera.zoom)
        let root = graph.rootIndex
        for pulse in model.pulses {
            guard sim.pos.indices.contains(pulse.from), sim.pos.indices.contains(pulse.to) else { continue }
            let raw = (t - pulse.start) / pulse.duration
            guard raw >= 0, raw <= 1 else { continue }
            let progress = pulse.kind == .ambient ? raw : raw * raw * (3 - 2 * raw)
            var a = model.toScreen(sim.pos[pulse.from], size: size)
            var b = model.toScreen(sim.pos[pulse.to], size: size)
            // The hole's end of a thread is its shadow's rim: light leaves it or sinks into it there.
            if pulse.from == root { a = pulledIn(a, toward: b, by: horizon) }
            if pulse.to == root { b = pulledIn(b, toward: a, by: horizon) }
            let vis = min(systemVisibility(pulse.from, model: model), systemVisibility(pulse.to, model: model))
            let envelope: Double
            let color: (r: Double, g: Double, b: Double)
            let tailLength: Double
            let width: CGFloat
            let headR: CGFloat
            switch pulse.kind {
            case .ambient:
                envelope = sin(.pi * progress) * reveal * vis
                color = (1, 1, 1); tailLength = 0.13; width = 1.2; headR = 4.5
            case .neural:
                envelope = min(1, raw * 8) * min(1, (1 - raw) * 6) * reveal * vis
                color = (model.haloColor.x * 0.5 + 0.5, model.haloColor.y * 0.5 + 0.5, model.haloColor.z * 0.5 + 0.5)
                tailLength = 0.35; width = 1.9; headR = 5.5
            case .inflow:
                // Brightens as it nears the hole, then sinks into the rim.
                envelope = min(1, raw * 6) * (pulse.to == root ? min(1, (1 - raw) * 4) : 1) * reveal * vis
                color = (0.80, 0.66, 1.0); tailLength = 0.4; width = 1.6; headR = 4.2
            }
            guard envelope > 0.01 else { continue }
            let head = CGPoint(x: a.x + (b.x - a.x) * progress, y: a.y + (b.y - a.y) * progress)
            let tailP = max(0, progress - tailLength)
            let tail = CGPoint(x: a.x + (b.x - a.x) * tailP, y: a.y + (b.y - a.y) * tailP)
            let c = Color(red: color.r, green: color.g, blue: color.b)
            var trail = Path()
            trail.move(to: tail)
            trail.addLine(to: head)
            if pulse.kind != .ambient {          // the thread itself glows faintly under a shot
                var thread = Path(); thread.move(to: a); thread.addLine(to: b)
                light.stroke(thread, with: .color(c.opacity(0.12 * envelope)), lineWidth: 1.1)
            }
            light.stroke(trail, with: .linearGradient(Gradient(colors: [.clear, c.opacity(0.75 * envelope)]),
                                                      startPoint: tail, endPoint: head),
                         lineWidth: width)
            let r = headR * max(model.camera.zoom, 0.6)
            light.fill(circle(head, r), with: .radialGradient(Gradient(colors: [c.opacity(0.95 * envelope), .clear]),
                                                              center: head, startRadius: 0, endRadius: r))
        }
    }

    // MARK: Stars

    /// Visual weight from richness (already stretched to the vault's range). A gentle curve
    /// keeps mid notes modest so the richest ones clearly stand out.
    static func presence(_ n: SkyNode) -> Double { pow(n.richness, 1.4) }

    /// Sparse notes are small but clearly visible; the richest are about three times wider.
    static func starRadius(_ n: SkyNode, zf: CGFloat) -> CGFloat {
        let world: CGFloat = n.isRoot ? 9 : (2.6 + 5.4 * CGFloat(presence(n)))
        return world * zf
    }

    /// The drawn (and hit) radius: up close (`close` → 1) bodies grow so planets read as globes.
    static func bodyRadius(_ n: SkyNode, zf: CGFloat, close: Double) -> CGFloat {
        starRadius(n, zf: zf) * (1 + 0.55 * CGFloat(close))
    }

    private static func drawStars(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                  graph: SkyGraph, sim: StarchartOrbits, t: TimeInterval, zf: CGFloat,
                                  starReveal: Double, focusSet: Set<Int>) {
        let margin: CGFloat = 80
        // Each solar system's star (its folder's richest note) is drawn with diffraction spikes.
        let leaderSet = Set(sim.systems.map(\.star))
        for (i, n) in graph.nodes.enumerated() where !n.isRoot {     // the hole is the shader's
            let p = model.toScreen(sim.pos[i], size: size)
            guard p.x > -margin, p.x < size.width + margin, p.y > -margin, p.y < size.height + margin
            else { continue }

            // Waiting for approval: the body itself breathes, brighter and larger, in time with its rings.
            let beat = n.needsAttention ? pow(0.5 + 0.5 * cos(attentionPhase(t) * 2 * .pi), 2) : 0
            var g = max(model.glow.indices.contains(i) ? model.glow[i] : 0, 0.75 * beat)
            if n.kind == .obelisk { g = max(g, model.birthGlow(t)) }       // glowing as a new agent forms
            // A spotlight lights its notes much brighter and dims every other body much further.
            let spotlit = model.spotlightSet.contains(i)
            let spotDim = !model.spotlightSet.isEmpty && !spotlit && model.focusIndex == nil ? 0.88 * model.spotlightBlend : 0
            let focusDim = (focusSet.isEmpty || focusSet.contains(i)) ? 0 : 0.62 * model.focusBlend
            let dim = (1 - max(focusDim, spotDim))
                * systemVisibility(i, model: model) * (n.kind == .agent ? model.birthReveal(n.url, t: t) : 1)
            let twinkle = 0.94 + 0.06 * sin(t * n.twinkleSpeed + n.twinklePhase)
            let bright = twinkle * dim * starReveal * (spotlit ? 1 + 0.9 * model.spotlightBlend : 1)
            let systemIndex = model.system(of: i)
            // Up close, the open system's bodies grow; its planets become hexagons, its star sharpens.
            let close = model.shownSystem != nil && systemIndex == model.shownSystem ? model.systemBlend : 0
            let r = bodyRadius(n, zf: zf, close: close)
            let s = presence(n)
            let isStar = leaderSet.contains(i)
            let boost = isStar ? 1.0 : 1.5   // every node but the lead stars, +50%
            // A planet's point of light gives way to its hexagon as the system opens.
            let point = isStar ? 1.0 : 1.0 - 0.8 * close

            // The agents' system has no star: a floating obelisk of light stands at its centre.
            if n.kind == .obelisk {
                drawObelisk(ctx, at: p, r: r, t: t, phase: n.twinklePhase, glow: g, close: close,
                            alpha: dim * starReveal)
                continue
            }
            // The Derelict: a wrecked ship at its centre, dead stars drifting round it.
            if n.kind == .wreck {
                drawWreck(ctx, at: p, r: r, t: t, phase: n.twinklePhase, glow: g, alpha: dim * starReveal)
                continue
            }
            if n.kind == .lost {
                drawLost(ctx, at: p, r: r, t: t, phase: n.twinklePhase, glow: g, close: close,
                         alpha: dim * starReveal * model.lostReveal(n.url, t: t))
                continue
            }
            // A rogue planet (a loose top-level note, no system): a dark world of its own.
            if n.domain < 0 && n.kind == .note {
                // Where it was a moment ago along its orbit round the hole (they turn with the galaxy).
                let w = sim.pos[i]
                let trail = (1...6).map { k -> CGPoint in
                    let a = -0.045 * Double(k), c = CGFloat(cos(a)), sn = CGFloat(sin(a))
                    return model.toScreen(CGPoint(x: w.x * c - w.y * sn, y: w.x * sn + w.y * c), size: size)
                }
                drawRogue(ctx, at: p, r: r, trail: trail, sun: model.singularity(size: size).center,
                          t: t, phase: n.twinklePhase, glow: g, alpha: dim * starReveal * (spotlit ? 1.3 : 1))
                var lit = ctx
                lit.blendMode = .plusLighter
                drawChangedBreath(lit, n: n, at: p, r: r, t: t, alpha: dim * starReveal)
                if model.staleFacts[i] != nil { drawStaleMark(ctx, at: p, r: r, alpha: dim * starReveal) }
                continue
            }

            // Nanites read as points of light, not shapes: a Gaussian-like bloom in the
            // solar system's hue around a white-hot core. Additive blending, so overlapping light
            // sums the way it does on a camera sensor.
            var light = ctx
            light.blendMode = .plusLighter
            let haloR = r * (4.5 + 2.5 * s) * (1 + 0.9 * g) * CGFloat(isStar ? 1 - 0.3 * close : 1)
            let ha = (0.14 + 0.46 * s) * bright * boost * (1 + 1.6 * g) * point
            light.fill(circle(p, haloR), with: .radialGradient(Gradient(stops: [
                .init(color: naniteColor(graph.hue(n.domain), richness: s, alpha: ha), location: 0),
                .init(color: naniteColor(graph.hue(n.domain), richness: s, alpha: ha * 0.45), location: 0.08),
                .init(color: naniteColor(graph.hue(n.domain), richness: s, alpha: ha * 0.14), location: 0.25),
                .init(color: naniteColor(graph.hue(n.domain), richness: s, alpha: ha * 0.04), location: 0.5),
                .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: haloR))

            drawChangedBreath(light, n: n, at: p, r: r, t: t, alpha: dim * starReveal)
            if model.staleFacts[i] != nil { drawStaleMark(ctx, at: p, r: r, alpha: dim * starReveal) }

            if isStar {
                drawSpikes(light, at: p, r: r, domain: graph.hue(n.domain), s: s,
                           alpha: (0.6 + 0.3 * s) * bright * (1 + 0.8 * g),
                           breathe: 1 + 0.06 * sin(t * 0.7 + n.twinklePhase), glow: g, sharp: 0.5 + 0.5 * close)
            }

            // The core: a pinpoint peak with a steep falloff, so the centre never clips to a flat
            // white disc. Inside an open system the star's tightens further to a hard white point.
            let coreR = r * 1.05 * (1 + 0.3 * g) * CGFloat(isStar ? 1 - 0.35 * close : 1)
            let ca = min(1, (0.15 + 0.85 * bright) * (0.6 + 0.4 * s) * boost + 0.3 * g) * point
            let hot = isStar ? 0.35 * close : 0
            let coreStops: [Gradient.Stop] = [
                .init(color: .white.opacity(ca), location: 0),
                .init(color: .white.opacity(ca * (0.62 + 0.3 * hot)), location: 0.07 + 0.12 * hot),
                .init(color: coreColor(graph.hue(n.domain), richness: s, alpha: ca * 0.5), location: 0.2 + 0.15 * hot),
                .init(color: coreColor(graph.hue(n.domain), richness: s, alpha: ca * 0.18), location: 0.45 + 0.1 * hot),
                .init(color: coreColor(graph.hue(n.domain), richness: s, alpha: ca * 0.05), location: 0.72),
                .init(color: coreColor(graph.hue(n.domain), richness: s, alpha: 0), location: 1)]
            light.fill(circle(p, coreR), with: .radialGradient(Gradient(stops: coreStops),
                center: p, startRadius: 0, endRadius: coreR))

            // Up close, a planet is an ethereal hexagon, its lit edge facing its star.
            if close > 0.02, !isStar, let si = systemIndex, sim.systems.indices.contains(si) {
                let star = model.toScreen(sim.pos[sim.systems[si].star], size: size)
                drawHexNode(ctx, at: p, r: r * 1.05, toward: star, domain: graph.hue(n.domain), richness: s,
                            spin: sim.spinPhase(i), t: t, phase: n.twinklePhase, glow: g,
                            alpha: close * dim * starReveal)
            }

            // Other kinds wear a mark of their own over the same light (notes wear none).
            if n.kind != .note {
                drawKindMark(light, kind: n.kind, at: p, r: r, t: t, phase: n.twinklePhase,
                             alpha: (0.55 + 0.45 * g) * dim * starReveal)
            }
        }
    }

    /// A new agent coalescing out of light where it will be: motes drawn in from all round on
    /// tightening spirals, leaving short trails, while a stream of light runs to it from the obelisk
    /// (which glows brighter meanwhile, drawStars); a core that gathers and brightens; then a flash
    /// and a ring as the body forms (birthReveal fades it in), and a few sparks settling.
    private static func drawBirths(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: StarchartOrbits, t: TimeInterval, zf: CGFloat) {
        guard !model.births.isEmpty else { return }
        var light = ctx
        light.blendMode = .plusLighter
        func hash(_ x: Double) -> Double { let v = sin(x) * 43758.5453; return v - floor(v) }
        func ease(_ x: Double) -> Double { NightSkyModel.smooth(x) }
        func ink(_ c: RGB, _ a: Double) -> Color { Color(red: c.r, green: c.g, blue: c.b, opacity: max(0, min(1, a))) }
        let core: RGB = (r: 0.72, g: 0.84, b: 1.0)
        let flash = NightSkyModel.birthFlash, duration = NightSkyModel.birthDuration
        let obelisk = model.obeliskIndex.flatMap { sim.pos.indices.contains($0) ? model.toScreen(sim.pos[$0], size: size) : nil }
        let unit = max(3, 6 * zf)
        let motes = 44, stream = 16

        for b in model.births {
            guard let start = b.start, let i = graph.nodes.firstIndex(where: { $0.url == b.url }), sim.pos.indices.contains(i) else { continue }
            let age = t - start
            guard age >= 0, age < duration else { continue }
            let p = model.toScreen(sim.pos[i], size: size)
            let u = age / flash                                   // 0…1 while gathering
            let env = NightSkyModel.birthEnvelope(age)

            if age < flash {
                // Light drawn in from all round, each mote on its own tightening spiral.
                for k in 0..<motes {
                    let key = b.seed * 53.71 + Double(k) * 7.913
                    let h1 = hash(key), h2 = hash(key + 2.3), h3 = hash(key + 4.9)
                    let delay = 0.45 * h3
                    let uk = min(1, max(0, (u - delay) / (1 - delay)))
                    guard uk > 0, uk < 1 else { continue }
                    func spot(_ v: Double) -> CGPoint {
                        let e = pow(v, 1.7)                               // slow far out, quick at the end
                        let radius = unit * CGFloat(7 + 10 * h2) * CGFloat(1 - e)
                        let turn = h1 * 2 * .pi + (h1 > 0.5 ? 1 : -1) * 2.4 * e
                        return CGPoint(x: p.x + CGFloat(cos(turn)) * radius, y: p.y + CGFloat(sin(turn)) * radius)
                    }
                    let q = spot(uk), tail = spot(max(0, uk - 0.07))
                    let a = min(1, uk * 5) * (0.55 + 0.45 * uk)
                    let col = ink(whiter(core, 0.4 * uk), a)
                    var trail = Path(); trail.move(to: tail); trail.addLine(to: q)
                    light.stroke(trail, with: .color(col.opacity(0.35 * a)), lineWidth: max(0.6, unit * 0.12))
                    let s = max(0.7, unit * CGFloat(0.14 + 0.12 * h2))
                    light.fill(circle(q, s * 3), with: .radialGradient(Gradient(colors: [col, .clear]),
                                                                      center: q, startRadius: 0, endRadius: s * 3))
                }
                // A stream of light from the obelisk, bowed a little, quickening as it nears the flash.
                if let o = obelisk, hypot(p.x - o.x, p.y - o.y) > unit * 4 {
                    let dx = p.x - o.x, dy = p.y - o.y, dist = max(1, hypot(dx, dy))
                    let ctrl = CGPoint(x: (o.x + p.x) / 2 - dy / dist * dist * 0.18, y: (o.y + p.y) / 2 + dx / dist * dist * 0.18)
                    func along(_ s: CGFloat) -> CGPoint {
                        CGPoint(x: (1 - s) * (1 - s) * o.x + 2 * (1 - s) * s * ctrl.x + s * s * p.x,
                                y: (1 - s) * (1 - s) * o.y + 2 * (1 - s) * s * ctrl.y + s * s * p.y)
                    }
                    var beam = Path(); beam.move(to: o); beam.addQuadCurve(to: p, control: ctrl)
                    light.stroke(beam, with: .color(ink(Self.dawn, 0.10 * env)), lineWidth: max(0.8, unit * 0.18))
                    for k in 0..<stream {
                        let h = hash(b.seed * 31.7 + Double(k) * 3.37)
                        let s = (age * (0.55 + 0.5 * u) + h).truncatingRemainder(dividingBy: 1)
                        let q = along(CGFloat(s))
                        let a = env * sin(.pi * s) * 0.8
                        let r = max(0.8, unit * 0.22)
                        light.fill(circle(q, r * 3), with: .radialGradient(Gradient(colors: [ink(whiter(Self.dawn, 0.5), a), .clear]),
                                                                          center: q, startRadius: 0, endRadius: r * 3))
                    }
                }
                // The core gathering where the body will be.
                let cr = unit * CGFloat(0.8 + 2.6 * u)
                light.fill(circle(p, cr), with: .radialGradient(Gradient(colors: [
                    ink(whiter(core, 0.6), 0.75 * u * u), ink(core, 0.25 * u), .clear]), center: p, startRadius: 0, endRadius: cr))
            }

            // The flash as it forms, and a ring going out.
            let f = (age - flash + 0.1) / 1.0
            if f > 0, f < 1 {
                let fr = unit * CGFloat(2 + 4 * f)
                light.fill(circle(p, fr), with: .radialGradient(Gradient(colors: [
                    .white.opacity(0.95 * (1 - f) * (1 - f)), ink(core, 0.35 * (1 - f)), .clear]), center: p, startRadius: 0, endRadius: fr))
                let ring = unit * CGFloat(2 + 13 * ease(f))
                light.stroke(circle(p, ring), with: .color(ink(core, 0.6 * (1 - f))), lineWidth: max(0.8, unit * 0.2 * CGFloat(1 - f)))
            }
            // Sparks settling round it.
            let after = (age - flash) / (duration - flash)
            if after > 0, after < 1 {
                for k in 0..<10 {
                    let key = b.seed * 17.3 + Double(k) * 5.11
                    let ang = hash(key) * 2 * .pi, out = unit * CGFloat(2 + 5 * hash(key + 1) * ease(after))
                    let q = CGPoint(x: p.x + CGFloat(cos(ang)) * out, y: p.y + CGFloat(sin(ang)) * out)
                    let r = max(0.6, unit * 0.15)
                    light.fill(circle(q, r * 3), with: .radialGradient(Gradient(colors: [ink(core, 0.7 * (1 - after)), .clear]),
                                                                      center: q, startRadius: 0, endRadius: r * 3))
                }
            }
            // The obelisk's answering bloom.
            if let o = obelisk {
                let br = max(26, 55 * zf) * CGFloat(1 + 0.35 * env)
                light.fill(circle(o, br), with: .radialGradient(Gradient(colors: [ink(Self.dawn, 0.32 * env), ink(Self.dawn, 0.08 * env), .clear]),
                                                               center: o, startRadius: 0, endRadius: br))
            }
        }
    }

    /// A deleted note or agent coming apart where it was: a flash as the body gives way, then its
    /// shards and a stream of fine embers, each on its own curve, drifting to the Derelict's wreck,
    /// shrinking and cooling to amber as they go; a breath of light at the wreck as they arrive.
    private static func drawDissolves(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                      sim: StarchartOrbits, t: TimeInterval, zf: CGFloat) {
        guard !model.dissolves.isEmpty, let w = model.wreckIndex, sim.pos.indices.contains(w) else { return }
        let target = model.toScreen(sim.pos[w], size: size)
        var light = ctx
        light.blendMode = .plusLighter
        func hash(_ x: Double) -> Double { let v = sin(x) * 43758.5453; return v - floor(v) }
        func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
        let ember: RGB = (r: 1.0, g: 0.60, b: 0.24)
        let burst = 0.7, shards = 12, motes = 30
        var arriving = 0.0
        for d in model.dissolves {
            guard let start = d.start else { continue }
            let age = t - start
            guard age >= 0, age < NightSkyModel.dissolveDuration else { continue }
            let o = model.toScreen(d.origin, size: size)
            let unit = max(3, 6 * zf)
            let core: RGB = d.kind == .agent ? (r: 0.72, g: 0.84, b: 1.0) : (r: 0.93, g: 0.91, b: 1.0)

            // The body gives way: a flash that swells and dies.
            if age < burst + 0.6 {
                let f = age / (burst + 0.6)
                let rr = unit * CGFloat(2 + 3 * f)
                light.fill(circle(o, rr), with: .radialGradient(Gradient(colors: [
                    Color(red: core.r, green: core.g, blue: core.b, opacity: 0.85 * (1 - f) * (1 - f)),
                    Color(red: ember.r, green: ember.g, blue: ember.b, opacity: 0.25 * (1 - f)), .clear]),
                    center: o, startRadius: 0, endRadius: rr))
            }

            let dx = target.x - o.x, dy = target.y - o.y
            let dist = max(1, hypot(dx, dy))
            let nx = -dy / dist, ny = dx / dist
            for k in 0..<(shards + motes) {
                let isShard = k < shards
                let key = d.seed * 97.13 + Double(k) * 12.989
                let h1 = hash(key), h2 = hash(key + 1.7), h3 = hash(key + 3.1), h4 = hash(key + 5.3)
                let ang = h1 * 2 * .pi
                let spread = unit * CGFloat(1.2 + 3.2 * h2) * (isShard ? 1 : 1.7)
                let delay = burst * 0.6 + (isShard ? 0.2 : 0.05) + 0.9 * h3
                let travel = 1.5 + 0.8 * h4
                let u = min(1, max(0, (age - delay) / travel))
                guard age - delay < travel else { continue }                 // arrived
                if u > 0.75 { arriving += isShard ? 1 : 0.4 }
                let open = CGFloat(ease(age / burst))
                let from = CGPoint(x: o.x + CGFloat(cos(ang)) * spread * open, y: o.y + CGFloat(sin(ang)) * spread * open)
                let bend = CGFloat(h2 - 0.5) * dist * 0.55
                let ctrl = CGPoint(x: (from.x + target.x) / 2 + nx * bend, y: (from.y + target.y) / 2 + ny * bend)
                let e = CGFloat(pow(u, 1.6))                                      // slow to leave, quick to land
                let q = CGPoint(x: (1 - e) * (1 - e) * from.x + 2 * (1 - e) * e * ctrl.x + e * e * target.x,
                                y: (1 - e) * (1 - e) * from.y + 2 * (1 - e) * e * ctrl.y + e * e * target.y)
                let fade = (u < 0.8 ? 1 : (1 - u) / 0.2) * min(1, age / 0.25)
                let cool = min(1, u * 1.4)                                       // white-hot to amber
                let col = Color(red: core.r + (ember.r - core.r) * cool, green: core.g + (ember.g - core.g) * cool,
                                blue: core.b + (ember.b - core.b) * cool)
                let shrink = CGFloat(1 - 0.65 * u)
                if isShard {
                    let s = unit * CGFloat(0.55 + 0.5 * h4) * shrink
                    var piece = light
                    piece.translateBy(x: q.x, y: q.y)
                    piece.rotate(by: .radians(t * (1 + 3 * h4) + h1 * 6))
                    var tri = Path()
                    tri.addLines([CGPoint(x: -s, y: -s * 0.45), CGPoint(x: s * 0.9, y: -s * 0.2), CGPoint(x: -s * 0.2, y: s * 0.7)])
                    tri.closeSubpath()
                    piece.fill(tri, with: .color(col.opacity(0.85 * fade)))
                    light.fill(circle(q, s * 2.2), with: .radialGradient(Gradient(colors: [col.opacity(0.3 * fade), .clear]),
                                                                        center: q, startRadius: 0, endRadius: s * 2.2))
                } else {
                    let s = max(0.8, unit * CGFloat(0.16 + 0.14 * h1)) * shrink
                    light.fill(circle(q, s * 3), with: .radialGradient(Gradient(colors: [col.opacity(0.8 * fade), .clear]),
                                                                      center: q, startRadius: 0, endRadius: s * 3))
                }
            }
        }
        // The wreck drinks them in.
        if arriving > 0 {
            let a = min(0.55, arriving * 0.05)
            let rr = max(14, 20 * zf)
            light.fill(circle(target, rr), with: .radialGradient(Gradient(colors: [
                Color(red: ember.r, green: ember.g, blue: ember.b, opacity: a), .clear]), center: target, startRadius: 0, endRadius: rr))
        }
    }

    /// The Derelict's centre: an ornate vessel of ivory and gold, long dead and tarnished, overrun by
    /// a living blight (after the Orokin derelicts, as a loose reference). A lancet hull with gilded
    /// trim and a needle spire at its bow, a great golden crescent arching over it, snapped, its
    /// broken piece drifting free; swept blades beneath; a torn breach in its flank. Fleshy growth
    /// spreads over the hull in clusters, its pustules pulsing a sick amber, tendrils creeping across
    /// the plating and trailing into space, spores drifting off it, gilded debris turning round it.
    private static func drawWreck(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, t: TimeInterval,
                                  phase: Double, glow g: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        let a = alpha
        let L = min(max(r * 5.4, 18), 184)                   // length, spire to stern
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * L, y: y * L) }
        let edge = max(0.5, min(1.3, L / 120))
        let ivory = Color(red: 0.74, green: 0.70, blue: 0.62), ivoryDark = Color(red: 0.30, green: 0.27, blue: 0.24)
        let gold = Color(red: 0.72, green: 0.55, blue: 0.27), goldDark = Color(red: 0.36, green: 0.26, blue: 0.12)
        let flesh = Color(red: 0.42, green: 0.15, blue: 0.10), fleshDark = Color(red: 0.20, green: 0.06, blue: 0.05)
        let pus: RGB = (r: 1.0, g: 0.62, b: 0.22)

        // A sick haze round it.
        var haze = ctx
        haze.blendMode = .plusLighter
        haze.fill(Path(ellipseIn: CGRect(x: p.x - L * 0.8, y: p.y - L * 0.5, width: L * 1.6, height: L * 1.0)),
                  with: .radialGradient(Gradient(stops: [
                    .init(color: Color(red: 0.75, green: 0.45, blue: 0.20, opacity: 0.10 * a), location: 0),
                    .init(color: Color(red: 0.45, green: 0.25, blue: 0.30, opacity: 0.04 * a), location: 0.5),
                    .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: L * 0.8))

        var w = ctx
        w.translateBy(x: p.x, y: p.y)
        w.rotate(by: .radians(-0.22 + 0.05 * sin(t * 0.08 + phase)))     // adrift, turning slowly
        w.opacity = a
        var light = w
        light.blendMode = .plusLighter

        // The great crescent arching over the hull, snapped near its crown.
        func crescent(from a0: Double, to a1: Double) -> Path {
            let c = pt(-0.06, 0.02), ro = 0.36 * L, ri = 0.30 * L
            var path = Path()
            path.addArc(center: c, radius: ro, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            path.addArc(center: c, radius: ri, startAngle: .radians(a1), endAngle: .radians(a0), clockwise: true)
            path.closeSubpath()
            return path
        }
        // Tarnished gold, lit from above: a bright band where it catches the light, dark below.
        let goldShade = GraphicsContext.Shading.linearGradient(Gradient(stops: [
            .init(color: goldDark, location: 0), .init(color: Color(red: 0.93, green: 0.78, blue: 0.45), location: 0.18),
            .init(color: gold, location: 0.32), .init(color: Color(red: 0.45, green: 0.33, blue: 0.16), location: 0.62),
            .init(color: Color(red: 0.16, green: 0.11, blue: 0.06), location: 1)]), startPoint: pt(0, -0.40), endPoint: pt(0, 0.05))
        func noise(_ k: Int, _ salt: Double) -> Double { let v = sin(Double(k) * 12.9898 + salt * 78.233 + phase) * 43758.5453; return v - floor(v) }
        w.fill(crescent(from: .pi * 1.05, to: .pi * 1.42), with: goldShade)
        w.fill(crescent(from: .pi * 1.52, to: .pi * 1.93), with: goldShade)
        var shard = w                                                        // its broken piece, drifting
        shard.translateBy(x: 0.03 * L, y: -0.07 * L)
        shard.rotate(by: .radians(0.25 + 0.04 * sin(t * 0.15 + phase)))
        shard.fill(crescent(from: .pi * 1.44, to: .pi * 1.50), with: goldShade)
        for (a0, a1) in [(Double.pi * 1.05, Double.pi * 1.42), (Double.pi * 1.52, Double.pi * 1.93)] {
            var rim = Path()
            rim.addArc(center: pt(-0.06, 0.02), radius: 0.36 * L, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            light.stroke(rim, with: .color(Color(red: 0.95, green: 0.80, blue: 0.45, opacity: 0.35)), lineWidth: edge * 0.8)
        }

        // Swept blades beneath the stern.
        for (dy, len) in [(CGFloat(0.07), CGFloat(0.20)), (0.11, 0.14)] {
            var blade = Path()
            blade.move(to: pt(-0.20, dy - 0.01))
            blade.addQuadCurve(to: pt(-0.20 - len, dy + 0.12), control: pt(-0.26, dy + 0.02))
            blade.addQuadCurve(to: pt(-0.16, dy + 0.02), control: pt(-0.24, dy + 0.08))
            blade.closeSubpath()
            w.fill(blade, with: .linearGradient(Gradient(colors: [gold, goldDark]), startPoint: pt(-0.2, dy), endPoint: pt(-0.4, dy + 0.12)))
        }

        // The hull: a long lancet of ivory plate.
        var hull = Path()
        hull.move(to: pt(0.46, 0))
        hull.addQuadCurve(to: pt(-0.34, -0.085), control: pt(0.10, -0.13))
        hull.addQuadCurve(to: pt(-0.34, 0.085), control: pt(-0.50, 0))
        hull.addQuadCurve(to: pt(0.46, 0), control: pt(0.10, 0.13))
        hull.closeSubpath()
        w.fill(hull, with: .linearGradient(Gradient(stops: [.init(color: ivory, location: 0), .init(color: Color(red: 0.52, green: 0.48, blue: 0.42), location: 0.45),
                                                            .init(color: ivoryDark, location: 1)]),
                                           startPoint: pt(0, -0.10), endPoint: pt(0, 0.10)))
        // Gilded trim along its spine and keel, and plate seams.
        var spine = Path(); spine.move(to: pt(0.42, -0.012)); spine.addQuadCurve(to: pt(-0.33, -0.07), control: pt(0.08, -0.105))
        w.stroke(spine, with: .color(gold), lineWidth: edge * 1.3)
        var keel = Path(); keel.move(to: pt(0.40, 0.014)); keel.addQuadCurve(to: pt(-0.32, 0.075), control: pt(0.08, 0.10))
        w.stroke(keel, with: .color(goldDark), lineWidth: edge)
        for x in [CGFloat(0.22), 0.02, -0.18] {
            var seam = Path(); seam.move(to: pt(x, -0.085 + abs(x) * 0.05)); seam.addLine(to: pt(x, 0.085 - abs(x) * 0.05))
            w.stroke(seam, with: .color(Color(red: 0.22, green: 0.19, blue: 0.16, opacity: 0.8)), lineWidth: edge * 0.6)
        }
        // Filigree: gilded rings set into the plate.
        for (x, rr) in [(CGFloat(0.12), CGFloat(0.028)), (-0.08, 0.034)] {
            w.stroke(Path(ellipseIn: CGRect(x: (x - rr) * L, y: -rr * L * 0.8, width: rr * 2 * L, height: rr * 1.6 * L)),
                     with: .color(goldDark), lineWidth: edge * 0.8)
        }
        // Up close, the plate tells its age: panel lines and raised greebles, a row of dead ports (one
        // still faintly lit), grime run back from every seam, and a hard highlight along its back.
        if L > 40 {
            var plate = w
            plate.clip(to: hull)
            for k in 0..<18 {                                              // panel lines
                let x = CGFloat(-0.30 + 0.70 * noise(k, 1))
                let y = CGFloat(-0.07 + 0.14 * noise(k, 2))
                let len = CGFloat(0.03 + 0.06 * noise(k, 3))
                var line = Path()
                if noise(k, 4) > 0.5 { line.move(to: pt(x, y)); line.addLine(to: pt(x + len, y)) }
                else { line.move(to: pt(x, y)); line.addLine(to: pt(x, y + len * 0.5)) }
                plate.stroke(line, with: .color(Color(red: 0.18, green: 0.15, blue: 0.13, opacity: 0.7)), lineWidth: edge * 0.5)
            }
            for k in 0..<12 {                                              // greebles: small raised blocks, lit on top
                let x = CGFloat(-0.28 + 0.64 * noise(k, 5)), y = CGFloat(-0.06 + 0.12 * noise(k, 6))
                let gw = CGFloat(0.012 + 0.02 * noise(k, 7)), gh = CGFloat(0.008 + 0.01 * noise(k, 8))
                let r0 = CGRect(x: x * L, y: y * L, width: gw * L, height: gh * L)
                plate.fill(Path(r0), with: .color(Color(red: 0.36, green: 0.33, blue: 0.29)))
                plate.fill(Path(CGRect(x: r0.minX, y: r0.minY, width: r0.width, height: max(0.5, r0.height * 0.3))),
                           with: .color(Color(red: 0.86, green: 0.82, blue: 0.72, opacity: 0.7)))
                plate.fill(Path(CGRect(x: r0.minX, y: r0.maxY, width: r0.width, height: max(0.5, r0.height * 0.5))),
                           with: .color(Color(red: 0.05, green: 0.04, blue: 0.04, opacity: 0.6)))
            }
            for k in 0..<7 {                                               // the ports
                let q = pt(0.30 - 0.075 * CGFloat(k), 0.035 + 0.006 * CGFloat(k))
                let pr = max(0.7, 0.006 * L)
                plate.fill(circle(q, pr), with: .color(Color(red: 0.03, green: 0.03, blue: 0.035)))
                if k == 4 {
                    let blink = 0.5 + 0.5 * sin(t * 0.4 + phase)
                    light.fill(circle(q, pr * 2.5), with: .radialGradient(Gradient(colors: [
                        Color(red: 1, green: 0.7, blue: 0.35, opacity: 0.5 * blink), .clear]), center: q, startRadius: 0, endRadius: pr * 2.5))
                }
            }
            for k in 0..<14 {                                              // grime trailing aft
                let x = CGFloat(-0.25 + 0.65 * noise(k, 9)), y = CGFloat(-0.07 + 0.14 * noise(k, 10))
                let len = CGFloat(0.04 + 0.10 * noise(k, 11))
                plate.fill(Path(CGRect(x: (x - len) * L, y: y * L, width: len * L, height: max(0.6, 0.006 * L))),
                           with: .linearGradient(Gradient(colors: [.clear, Color(red: 0.12, green: 0.09, blue: 0.07, opacity: 0.45)]),
                                                 startPoint: pt(x - len, y), endPoint: pt(x, y)))
            }
            var sheen = Path(); sheen.move(to: pt(0.38, -0.018)); sheen.addQuadCurve(to: pt(-0.26, -0.068), control: pt(0.08, -0.098))
            light.stroke(sheen, with: .color(Color(red: 1, green: 0.96, blue: 0.86, opacity: 0.30)), lineWidth: edge * 0.9)
            // The underside falls into shadow.
            plate.fill(hull, with: .linearGradient(Gradient(colors: [.clear, Color(red: 0.02, green: 0.02, blue: 0.03, opacity: 0.55)]),
                                                   startPoint: pt(0, 0.01), endPoint: pt(0, 0.12)))
        }

        // The needle spire at its bow.
        var spire = Path(); spire.move(to: pt(0.44, 0)); spire.addLine(to: pt(0.62, -0.012))
        w.stroke(spire, with: .color(gold), lineWidth: edge * 1.1)
        light.fill(circle(pt(0.62, -0.012), max(1.2, 0.01 * L)), with: .color(Color(red: 1, green: 0.85, blue: 0.5, opacity: 0.4 + 0.3 * sin(t * 0.9 + phase))))

        // A torn breach in its flank, ribs showing, the blight spilling out of it.
        var breach = Path()
        breach.addLines([pt(-0.04, -0.06), pt(0.04, -0.075), pt(0.07, -0.02), pt(0.03, 0.03), pt(-0.05, 0.02), pt(-0.07, -0.02)])
        breach.closeSubpath()
        // Scorched round the tear, dark inside, the blight's glow deep within.
        w.fill(Path(ellipseIn: CGRect(x: -0.11 * L, y: -0.11 * L, width: 0.21 * L, height: 0.17 * L)),
               with: .radialGradient(Gradient(colors: [Color(red: 0.05, green: 0.03, blue: 0.02, opacity: 0.75), .clear]),
                                     center: pt(0, -0.025), startRadius: 0, endRadius: 0.11 * L))
        w.fill(breach, with: .color(Color(red: 0.05, green: 0.03, blue: 0.03)))
        light.fill(breach, with: .radialGradient(Gradient(colors: [
            Color(red: pus.r, green: pus.g * 0.7, blue: pus.b * 0.6, opacity: 0.35 * (0.7 + 0.3 * sin(t * 0.8 + phase))), .clear]),
            center: pt(0, -0.025), startRadius: 0, endRadius: 0.06 * L))
        for x in [CGFloat(-0.03), 0.01, 0.045] {
            var rib = Path(); rib.move(to: pt(x, -0.065)); rib.addQuadCurve(to: pt(x + 0.01, 0.02), control: pt(x - 0.015, -0.02))
            w.stroke(rib, with: .color(goldDark), lineWidth: edge * 0.8)
        }

        // The blight: fleshy growths in clusters, tendrils creeping over the plate and into space.
        let clusters: [(CGPoint, CGFloat)] = [(pt(0.0, -0.02), 0.06), (pt(-0.27, 0.04), 0.05), (pt(0.25, 0.05), 0.035), (pt(-0.16, -0.20), 0.03)]
        let tendrils: [(CGPoint, CGPoint, CGPoint)] = [
            (pt(0.0, -0.02), pt(0.30, -0.05), pt(0.15, -0.12)), (pt(-0.27, 0.04), pt(-0.10, 0.09), pt(-0.18, 0.12)),
            (pt(0.0, -0.02), pt(-0.12, -0.26), pt(-0.02, -0.18)), (pt(-0.27, 0.04), pt(-0.52, 0.10), pt(-0.40, -0.02)),
            (pt(0.25, 0.05), pt(0.40, 0.16), pt(0.36, 0.06))]
        for (k, (from, to, ctrl)) in tendrils.enumerated() {
            let sway = CGFloat(sin(t * 0.5 + Double(k) * 1.3 + phase)) * 0.012 * L
            for (wd, col) in [(edge * 2.4, fleshDark), (edge * 1.2, flesh)] {
                var tendril = Path(); tendril.move(to: from)
                tendril.addQuadCurve(to: CGPoint(x: to.x + sway, y: to.y - sway), control: ctrl)
                w.stroke(tendril, with: .color(col), style: StrokeStyle(lineWidth: wd, lineCap: .round))
            }
        }
        // Veins: the blight's threads branching out over the plate from each growth.
        if L > 40 {
            for (k, (c, size)) in clusters.enumerated() {
                for j in 0..<6 {
                    let ang = Double(j) * 1.05 + Double(k) * 0.6 + noise(j + k * 7, 12)
                    let len = size * L * CGFloat(1.6 + 1.6 * noise(j + k * 7, 13))
                    let end = CGPoint(x: c.x + CGFloat(cos(ang)) * len, y: c.y + CGFloat(sin(ang)) * len * 0.6)
                    let mid = CGPoint(x: (c.x + end.x) / 2 + CGFloat(sin(ang * 3)) * len * 0.2, y: (c.y + end.y) / 2 + CGFloat(cos(ang * 2)) * len * 0.15)
                    var vein = Path(); vein.move(to: c); vein.addQuadCurve(to: end, control: mid)
                    w.stroke(vein, with: .color(Color(red: 0.30, green: 0.08, blue: 0.06, opacity: 0.85)), style: StrokeStyle(lineWidth: edge * 0.7, lineCap: .round))
                    var twig = Path(); twig.move(to: mid)
                    twig.addLine(to: CGPoint(x: mid.x + CGFloat(cos(ang + 0.9)) * len * 0.3, y: mid.y + CGFloat(sin(ang + 0.9)) * len * 0.2))
                    w.stroke(twig, with: .color(Color(red: 0.30, green: 0.08, blue: 0.06, opacity: 0.6)), style: StrokeStyle(lineWidth: edge * 0.45, lineCap: .round))
                }
            }
        }
        for (k, (c, size)) in clusters.enumerated() {
            for j in 0..<5 {
                let ang = Double(j) * 1.37 + Double(k)
                let off = CGPoint(x: c.x + CGFloat(cos(ang)) * size * L * 0.55, y: c.y + CGFloat(sin(ang)) * size * L * 0.4)
                let br = size * L * (0.35 + 0.12 * CGFloat(j % 3))
                w.fill(circle(off, br), with: .radialGradient(Gradient(colors: [flesh, fleshDark]),
                                                             center: CGPoint(x: off.x - br * 0.3, y: off.y - br * 0.3), startRadius: 0, endRadius: br))
                // A wet sheen where the light catches it.
                let wet = CGRect(x: off.x - br * 0.55, y: off.y - br * 0.62, width: br * 0.55, height: br * 0.32)
                light.fill(Path(ellipseIn: wet), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.85, blue: 0.8, opacity: 0.35), .clear]),
                                                                      center: CGPoint(x: wet.midX, y: wet.midY), startRadius: 0, endRadius: br * 0.3))
            }
            // Its pustules breathe a sick amber, out of step.
            for j in 0..<3 {
                let ang = Double(j) * 2.1 + Double(k) * 0.7
                let q = CGPoint(x: c.x + CGFloat(cos(ang)) * size * L * 0.4, y: c.y + CGFloat(sin(ang)) * size * L * 0.3)
                let beat = 0.5 + 0.5 * sin(t * (1.4 + 0.3 * Double(j)) + Double(k) * 2 + phase)
                let pr = max(1.2, size * L * 0.16) * CGFloat(0.8 + 0.4 * beat)
                light.fill(circle(q, pr * 3), with: .radialGradient(Gradient(colors: [
                    Color(red: pus.r, green: pus.g, blue: pus.b, opacity: (0.35 + 0.5 * beat) * 0.9), .clear]),
                    center: q, startRadius: 0, endRadius: pr * 3))
                w.fill(circle(q, pr), with: .color(Color(red: 0.95, green: 0.70, blue: 0.30, opacity: 0.5 + 0.4 * beat)))
            }
        }

        // Spores drifting off it.
        if L > 30 {
            for k in 0..<10 {
                let life = (t * 0.06 + Double(k) * 0.1 + phase).truncatingRemainder(dividingBy: 1)
                let ang = Double(k) * 0.63 + phase
                let src = clusters[k % clusters.count].0
                let d = CGFloat(life) * 0.45 * L
                let q = CGPoint(x: src.x + CGFloat(cos(ang)) * d, y: src.y + CGFloat(sin(ang)) * d - CGFloat(life) * 0.05 * L)
                let sa = sin(life * .pi) * 0.7
                let sr = max(1, 0.007 * L)
                light.fill(circle(q, sr * 2.2), with: .radialGradient(Gradient(colors: [Color(red: pus.r, green: pus.g * 0.9, blue: pus.b, opacity: sa), .clear]),
                                                                     center: q, startRadius: 0, endRadius: sr * 2.2))
            }
            // Gilded debris turning round it.
            for k in 0..<8 {
                let ang = t * (0.035 + 0.01 * Double(k % 4)) + Double(k) * 0.8 + phase
                let rad = (0.48 + 0.05 * CGFloat(k % 3)) * L
                let c = CGPoint(x: CGFloat(cos(ang)) * rad, y: CGFloat(sin(ang)) * rad * 0.45)
                let s = (0.010 + 0.006 * CGFloat(k % 3)) * L
                var bit = w
                bit.translateBy(x: c.x, y: c.y)
                bit.rotate(by: .radians(t * (0.25 + 0.08 * Double(k)) + Double(k)))
                var frag = Path()
                frag.addLines([CGPoint(x: -s, y: -s * 0.3), CGPoint(x: s, y: -s * 0.5), CGPoint(x: s * 0.6, y: s * 0.5), CGPoint(x: -s * 0.7, y: s * 0.4)])
                frag.closeSubpath()
                bit.fill(frag, with: .color(k % 2 == 0 ? Color(red: 0.55, green: 0.42, blue: 0.22) : Color(red: 0.50, green: 0.47, blue: 0.42)))
            }
        }
    }

    /// A lost note: a dead star. An ashen ember that gutters and flickers, and up close a cracked
    /// hexagon whose edges have broken away, in grey instead of its system's hue.
    /// A rogue planet: a dark world wandering without a star, so it reads against the Overseer's
    /// glare instead of vanishing into it (as points of light did). A cold haze, a near-black disc,
    /// an icy crescent on the side facing the Overseer (its only light), a band turning slowly
    /// across its face, and a short icy trail along its path.
    private static func drawRogue(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, trail: [CGPoint],
                                  sun: CGPoint, t: TimeInterval, phase: Double, glow g: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        let R = max(4.5, r * 1.9) * (1 + 0.25 * CGFloat(g))
        let ice = (r: 0.70, g: 0.88, b: 1.0)
        func iceC(_ a: Double) -> Color { Color(red: ice.r, green: ice.g, blue: ice.b, opacity: max(0, min(1, a))) }
        var light = ctx
        light.blendMode = .plusLighter

        // The trail: a fading, tapering streak through where it has just been.
        var prev = p
        for (k, q) in trail.enumerated() {
            let f = 1 - Double(k) / Double(trail.count)
            var seg = Path(); seg.move(to: prev); seg.addLine(to: q)
            light.stroke(seg, with: .color(iceC(0.32 * f * alpha * (1 + 0.6 * g))),
                         style: StrokeStyle(lineWidth: max(0.6, R * 0.55 * CGFloat(f)), lineCap: .round))
            prev = q
        }
        // A cold haze round it.
        let haze = R * 3.2
        light.fill(circle(p, haze), with: .radialGradient(Gradient(stops: [
            .init(color: iceC(0.22 * alpha * (1 + g)), location: 0.3),
            .init(color: iceC(0.06 * alpha * (1 + g)), location: 0.6),
            .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: haze))

        // The body: near-black, so it stands out against the glare.
        var body = ctx
        body.opacity = alpha
        body.fill(circle(p, R), with: .color(Color(red: 0.03, green: 0.04, blue: 0.08).opacity(0.92)))
        // A band across its face, turning slowly (clipped to the disc).
        body.clip(to: circle(p, R))
        let spin = t * 0.35 + phase * 6
        let bandY = CGFloat(sin(spin)) * R * 0.45
        let tilt = Angle(radians: 0.5 + phase)
        var band = Path(); band.addRect(CGRect(x: -R * 1.2, y: bandY - R * 0.16, width: R * 2.4, height: R * 0.32))
        body.fill(band.applying(CGAffineTransform(rotationAngle: tilt.radians)).applying(CGAffineTransform(translationX: p.x, y: p.y)),
                  with: .color(Color(red: 0.25, green: 0.36, blue: 0.52).opacity(0.45)))

        // The icy crescent on the side facing the Overseer, and a faint full rim.
        let toward = atan2(sun.y - p.y, sun.x - p.x)
        var arc = Path()
        arc.addArc(center: p, radius: R, startAngle: .radians(toward - 1.25), endAngle: .radians(toward + 1.25), clockwise: false)
        light.stroke(arc, with: .color(iceC(0.95 * alpha * (1 + 0.5 * g))),
                     style: StrokeStyle(lineWidth: max(1, R * 0.28), lineCap: .round))
        light.stroke(circle(p, R), with: .color(iceC(0.3 * alpha)), lineWidth: 0.8)
        // A slow shimmer on the rim's brightest point.
        let glint = CGPoint(x: p.x + CGFloat(cos(toward)) * R, y: p.y + CGFloat(sin(toward)) * R)
        let shimmer = 0.6 + 0.4 * sin(t * 1.3 + phase * 9)
        light.fill(circle(glint, R * 0.9), with: .radialGradient(Gradient(colors: [iceC(0.5 * shimmer * alpha), .clear]),
                                                                 center: glint, startRadius: 0, endRadius: R * 0.9))
    }

    private static func drawLost(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, t: TimeInterval,
                                 phase: Double, glow g: Double, close: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        // A guttering flicker: mostly dim, now and then catching.
        let flick = 0.55 + 0.25 * sin(t * 2.3 + phase * 7) * sin(t * 0.7 + phase) + 0.2 * max(0, sin(t * 5.1 + phase * 11))
        let a = alpha * (0.5 + 0.5 * g) * flick
        var light = ctx
        light.blendMode = .plusLighter
        let ash = (r: 0.62, g: 0.58, b: 0.56)
        let haloR = r * 4.2 * (1 + 0.6 * g)
        light.fill(circle(p, haloR), with: .radialGradient(Gradient(stops: [
            .init(color: Color(red: ash.r, green: ash.g, blue: ash.b, opacity: 0.22 * a), location: 0),
            .init(color: Color(red: 0.45, green: 0.36, blue: 0.32, opacity: 0.06 * a), location: 0.3),
            .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: haloR))
        light.fill(circle(p, r * 0.9), with: .radialGradient(Gradient(colors: [
            Color(red: 0.95, green: 0.82, blue: 0.70, opacity: 0.7 * a), Color(red: 0.6, green: 0.35, blue: 0.25, opacity: 0.15 * a), .clear]),
            center: p, startRadius: 0, endRadius: r * 0.9))
        guard close > 0.02 else { return }
        // Up close: a cracked hexagon, two of its edges gone, a fracture across it.
        let R = r * 1.25
        let spin = phase + t * 0.05
        let corners = (0..<6).map { k -> CGPoint in
            let ang = spin + Double(k) * .pi / 3
            return CGPoint(x: p.x + CGFloat(cos(ang)) * R, y: p.y + CGFloat(sin(ang)) * R)
        }
        let gone = Int(phase * 10) % 6
        var hex = Path()
        for k in 0..<6 where k != gone && k != (gone + 3) % 6 {
            hex.move(to: corners[k]); hex.addLine(to: corners[(k + 1) % 6])
        }
        let ink = Color(red: 0.70, green: 0.66, blue: 0.64, opacity: 0.55 * alpha * close)
        ctx.stroke(hex, with: .color(ink), lineWidth: 0.9)
        var crack = Path()
        crack.move(to: corners[gone])
        crack.addLine(to: CGPoint(x: p.x + R * 0.15, y: p.y - R * 0.1))
        crack.addLine(to: CGPoint(x: p.x - R * 0.1, y: p.y + R * 0.2))
        crack.addLine(to: corners[(gone + 3) % 6])
        ctx.stroke(crack, with: .color(ink.opacity(0.4 * alpha * close)), lineWidth: 0.7)
    }

    /// The obelisk: a colossal monolith, floating. A dark armoured spire, faceted and tapering to a
    /// point at both ends, split down its face by a seam through which its core burns; ribbed fins
    /// at its joints, and a beam of light thrown straight up from its tip into the sky. Drawn additively where it glows.
    private static func drawObelisk(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, t: TimeInterval,
                                    phase: Double, glow g: Double, close: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        let a = alpha * (1 + 0.4 * g)
        let h = min(max(r * 4.4, 14), 156)                  // height
        let w = h * 0.30                                      // width at the shoulders
        let bob = CGFloat(sin(t * 0.7 + phase)) * h * 0.035
        let c = CGPoint(x: p.x, y: p.y + bob)
        let top = c.y - h * 0.5, bottom = c.y + h * 0.5
        let upper = top + h * 0.19, lower = bottom - h * 0.25     // shoulders
        let gap = w * 0.04                                    // the seam's half-width
        let violet: RGB = (r: 0.50, g: 0.45, b: 1.0)
        let core = whiter(dawn, 0.35)
        func ink(_ rgb: RGB, _ o: Double) -> Color { Color(red: rgb.r, green: rgb.g, blue: rgb.b, opacity: max(0, min(1, o))) }
        let breathe = 0.82 + 0.18 * sin(t * 1.1 + phase)     // the core's slow pulse
        let edge = max(0.6, min(1.4, h / 100))

        var light = ctx
        light.blendMode = .plusLighter

        // The beam: thrown straight up from the tip, far past it, fading as it climbs.
        let beamTop = top - h * 2.6
        let beamShade: (Double) -> GraphicsContext.Shading = { o in
            .linearGradient(Gradient(stops: [.init(color: .clear, location: 0), .init(color: ink(dawn, 0.35 * o), location: 0.55),
                                             .init(color: ink(core, o), location: 1)]),
                            startPoint: CGPoint(x: c.x, y: beamTop), endPoint: CGPoint(x: c.x, y: top))
        }
        var shaft = light
        shaft.clip(to: Path(CGRect(x: c.x - w, y: beamTop, width: w * 2, height: top - beamTop)))
        for (wide, o) in [(0.55, 0.05), (0.34, 0.07), (0.18, 0.12)] {         // a soft shaft, brighter at its heart
            shaft.fill(Path(ellipseIn: CGRect(x: c.x - w * wide, y: beamTop, width: w * wide * 2, height: (top - beamTop) * 2)),
                       with: beamShade(o * a * breathe))
        }
        light.fill(Path(CGRect(x: c.x - w * 0.06, y: beamTop, width: w * 0.12, height: top - beamTop)), with: beamShade(0.55 * a * breathe))
        for k in 0..<4 {                                                  // filaments wavering in it
            let dx = w * CGFloat(0.16 * sin(t * (0.6 + 0.23 * Double(k)) + Double(k) * 1.9 + phase))
            let flick = 0.5 + 0.5 * sin(t * (2.3 + 0.7 * Double(k)) + Double(k))
            light.fill(Path(CGRect(x: c.x + dx - edge * 0.4, y: beamTop + (top - beamTop) * 0.25, width: edge * 0.8, height: (top - beamTop) * 0.75)),
                       with: beamShade(0.18 * a * flick))
        }

        // Aura round the spire.
        let auraR = h * 0.95
        light.fill(Path(ellipseIn: CGRect(x: c.x - auraR * 0.55, y: c.y - auraR, width: auraR * 1.1, height: auraR * 2)),
                   with: .radialGradient(Gradient(stops: [
                    .init(color: ink(dawn, 0.16 * a), location: 0), .init(color: ink(violet, 0.06 * a), location: 0.45),
                    .init(color: .clear, location: 1)]), center: c, startRadius: 0, endRadius: auraR))

        // The core, burning through the seam (drawn first: the armour closes round it).
        let coreRect = CGRect(x: c.x - w * 0.42, y: top + h * 0.02, width: w * 0.84, height: h * 0.96)
        light.fill(Path(ellipseIn: coreRect), with: .radialGradient(Gradient(stops: [
            .init(color: ink(core, 0.42 * a * breathe), location: 0), .init(color: ink(dawn, 0.12 * a), location: 0.5),
            .init(color: .clear, location: 1)]), center: c, startRadius: 0, endRadius: h * 0.5))
        light.fill(Path(CGRect(x: c.x - gap, y: top + h * 0.03, width: gap * 2, height: h * 0.94)),
                   with: .linearGradient(Gradient(stops: [
                    .init(color: ink(core, 0.3 * a), location: 0), .init(color: ink(whiter(core, 0.5), 0.8 * a * breathe), location: 0.45),
                    .init(color: ink(core, 0.65 * a * breathe), location: 0.7), .init(color: ink(dawn, 0.3 * a), location: 1)]),
                    startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))

        // The spire's half-width at a height (the armour's outline), and a stable per-index noise.
        func halfWidth(_ y: CGFloat) -> CGFloat {
            let y0 = top + h * 0.02, y3 = bottom - h * 0.01
            if y <= upper { return gap + (w * 0.5 - gap) * max(0, (y - y0) / (upper - y0)) }
            if y <= lower { return w * 0.5 + (w * 0.46 - w * 0.5) * (y - upper) / (lower - upper) }
            return w * 0.46 + (gap - w * 0.46) * min(1, (y - lower) / (y3 - lower))
        }
        func noise(_ k: Int, _ salt: Double) -> Double { let v = sin(Double(k) * 12.9898 + salt * 78.233 + phase) * 43758.5453; return v - floor(v) }
        // Shards of stone drifting round it: the ones behind it first, lit at the edge by its core.
        func stones(front: Bool) {
            guard h > 26 else { return }
            for k in 0..<7 {
                let ang = t * (0.09 + 0.025 * Double(k % 3)) + Double(k) * 0.898 + phase
                guard (sin(ang) > 0) == front else { continue }
                let ring = w * CGFloat(1.05 + 0.7 * noise(k, 1))
                let sp = CGPoint(x: c.x + CGFloat(cos(ang)) * ring,
                                 y: c.y + h * CGFloat(0.05 + 0.32 * noise(k, 2)) + CGFloat(sin(ang)) * ring * 0.22)
                let sz = w * CGFloat(0.10 + 0.14 * noise(k, 3)) * (front ? 1 : 0.85)
                var rock = ctx
                rock.opacity = min(1, alpha) * (front ? 1 : 0.7)
                rock.translateBy(x: sp.x, y: sp.y)
                rock.rotate(by: .radians(t * (0.15 + 0.1 * noise(k, 4)) + Double(k)))
                var shard = Path()
                shard.addLines([CGPoint(x: -sz, y: -sz * 0.4), CGPoint(x: -sz * 0.2, y: -sz * 1.1), CGPoint(x: sz * 0.9, y: -sz * 0.5),
                                CGPoint(x: sz * 0.7, y: sz * 0.6), CGPoint(x: -sz * 0.5, y: sz * 0.8)])
                shard.closeSubpath()
                rock.fill(shard, with: .linearGradient(Gradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.24), Color(red: 0.04, green: 0.045, blue: 0.08)]),
                                                       startPoint: CGPoint(x: sz, y: -sz), endPoint: CGPoint(x: -sz, y: sz)))
                var rim = Path(); rim.addLines([CGPoint(x: -sz * 0.2, y: -sz * 1.1), CGPoint(x: sz * 0.9, y: -sz * 0.5), CGPoint(x: sz * 0.7, y: sz * 0.6)])
                var lit = rock; lit.blendMode = .plusLighter
                lit.stroke(rim, with: .color(ink(dawn, 0.45 * a * (front ? 1 : 0.5))), lineWidth: max(0.5, edge * 0.6))
            }
        }
        stones(front: false)

        // The armour: two faceted halves, tapering to a point at each end, the seam between them.
        func half(_ s: CGFloat) -> Path {
            var path = Path()
            path.addLines([CGPoint(x: c.x + s * gap, y: top + h * 0.02), CGPoint(x: c.x + s * w * 0.5, y: upper),
                           CGPoint(x: c.x + s * w * 0.46, y: lower), CGPoint(x: c.x + s * gap, y: bottom - h * 0.01)])
            path.closeSubpath()
            return path
        }
        var body = ctx
        body.opacity = min(1, alpha)
        let dark = Gradient(stops: [.init(color: Color(red: 0.10, green: 0.12, blue: 0.20), location: 0),
                                    .init(color: Color(red: 0.05, green: 0.06, blue: 0.12), location: 0.6),
                                    .init(color: Color(red: 0.03, green: 0.035, blue: 0.08), location: 1)])
        body.fill(half(-1), with: .linearGradient(dark, startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))
        body.fill(half(1), with: .linearGradient(Gradient(stops: [
            .init(color: Color(red: 0.17, green: 0.20, blue: 0.32), location: 0),
            .init(color: Color(red: 0.09, green: 0.11, blue: 0.20), location: 0.55),
            .init(color: Color(red: 0.05, green: 0.06, blue: 0.13), location: 1)]),
            startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))
        // Each half has two facets: the outer one turned away (darker on the left, catching light on the right).
        for s in [CGFloat(-1), 1] {
            var facet = Path()
            facet.addLines([CGPoint(x: c.x + s * w * 0.24, y: top + h * 0.10), CGPoint(x: c.x + s * w * 0.5, y: upper),
                            CGPoint(x: c.x + s * w * 0.46, y: lower), CGPoint(x: c.x + s * w * 0.22, y: bottom - h * 0.09)])
            facet.closeSubpath()
            body.fill(facet, with: .color(s > 0 ? Color(red: 0.20, green: 0.24, blue: 0.38, opacity: 0.55) : Color(red: 0.0, green: 0.0, blue: 0.03, opacity: 0.45)))
            var ridge = Path()
            ridge.move(to: CGPoint(x: c.x + s * w * 0.24, y: top + h * 0.10)); ridge.addLine(to: CGPoint(x: c.x + s * w * 0.22, y: bottom - h * 0.09))
            light.stroke(ridge, with: .color(ink(whiter(dawn, 0.3), (s > 0 ? 0.28 : 0.12) * a)), lineWidth: edge * 0.6)
        }
        // Its glow on the armour's inner edges, and a cold rim light.
        for s in [CGFloat(-1), 1] {
            var inner = Path()
            inner.move(to: CGPoint(x: c.x + s * gap, y: top + h * 0.02)); inner.addLine(to: CGPoint(x: c.x + s * gap, y: bottom - h * 0.01))
            light.stroke(inner, with: .color(ink(dawn, 0.55 * a * breathe)), lineWidth: edge * 1.2)
            var outer = Path()
            outer.addLines([CGPoint(x: c.x + s * gap, y: top + h * 0.02), CGPoint(x: c.x + s * w * 0.5, y: upper),
                            CGPoint(x: c.x + s * w * 0.46, y: lower), CGPoint(x: c.x + s * gap, y: bottom - h * 0.01)])
            light.stroke(outer, with: .color(ink(whiter(dawn, 0.4), (s > 0 ? 0.42 : 0.2) * a)), lineWidth: edge * 0.8)
        }

        // Its surface, up close: weathered plate (specks of grit and wear), bevelled seams lit on their
        // upper lip, shadow gathering beside the burning seam, a cold specular streak down the lit
        // face, and glyphs cut into each half that light in turn, as if read from top to bottom.
        if h > 40 {
            var grit = body
            for k in 0..<Int(min(160, h * 1.2)) {
                let y = top + h * CGFloat(0.06 + 0.88 * noise(k, 5))
                let hw = halfWidth(y)
                guard hw > gap * 2 else { continue }
                let side: CGFloat = noise(k, 6) > 0.5 ? 1 : -1
                let x = c.x + side * (gap + (hw - gap) * CGFloat(0.1 + 0.85 * noise(k, 7)))
                let len = edge * CGFloat(0.8 + 2.4 * noise(k, 8))
                let bright = noise(k, 9) > 0.6
                grit.fill(Path(CGRect(x: x, y: y, width: len, height: edge * 0.55)),
                          with: .color(bright ? Color(red: 0.42, green: 0.46, blue: 0.62, opacity: side > 0 ? 0.22 : 0.10)
                                              : Color(red: 0, green: 0, blue: 0.02, opacity: 0.35)))
            }
        }
        for s in [CGFloat(-1), 1] {
            for f in [CGFloat(0.24), 0.40, 0.56, 0.78] {
                let y = top + h * f, hw = halfWidth(y)
                var lip = Path(); lip.move(to: CGPoint(x: c.x + s * gap * 1.5, y: y)); lip.addLine(to: CGPoint(x: c.x + s * hw * 0.97, y: y))
                body.stroke(lip, with: .color(Color(red: 0, green: 0, blue: 0.02, opacity: 0.55)), lineWidth: edge * 0.9)
                var upperLip = Path(); upperLip.move(to: CGPoint(x: c.x + s * gap * 1.5, y: y - edge * 0.7))
                upperLip.addLine(to: CGPoint(x: c.x + s * hw * 0.97, y: y - edge * 0.7))
                light.stroke(upperLip, with: .color(ink(whiter(dawn, 0.5), (s > 0 ? 0.07 : 0.03) * a)), lineWidth: edge * 0.5)
            }
            // Shadow beside the seam, where the plates fold in toward the core.
            body.fill(half(s), with: .linearGradient(Gradient(stops: [
                .init(color: Color(red: 0, green: 0, blue: 0.03, opacity: 0.55), location: 0), .init(color: .clear, location: 1)]),
                startPoint: CGPoint(x: c.x + s * gap, y: c.y), endPoint: CGPoint(x: c.x + s * w * 0.2, y: c.y)))
            // …and the core's light thrown back onto those inner faces.
            light.fill(half(s), with: .linearGradient(Gradient(stops: [
                .init(color: ink(dawn, 0.20 * a * breathe), location: 0), .init(color: .clear, location: 1)]),
                startPoint: CGPoint(x: c.x + s * gap, y: c.y), endPoint: CGPoint(x: c.x + s * w * 0.12, y: c.y)))
        }
        light.fill(half(1), with: .linearGradient(Gradient(stops: [
            .init(color: .clear, location: 0), .init(color: ink(whiter(dawn, 0.6), 0.14 * a), location: 0.5), .init(color: .clear, location: 1)]),
            startPoint: CGPoint(x: c.x + w * 0.27, y: c.y), endPoint: CGPoint(x: c.x + w * 0.45, y: c.y)))
        if h > 50 {
            let run = (t * 0.35 + phase).truncatingRemainder(dividingBy: 1)         // the reading, top to bottom
            for s in [CGFloat(-1), 1] {
                for k in 0..<14 {
                    let f = 0.16 + 0.68 * CGFloat(k) / 13
                    let y = top + h * f
                    let x = c.x + s * halfWidth(y) * 0.62
                    let gw = w * CGFloat(0.05 + 0.06 * noise(k + (s > 0 ? 40 : 0), 10)), gh = h * 0.012
                    var glyph = Path()
                    switch Int(noise(k + (s > 0 ? 40 : 0), 11) * 4) {
                    case 0: glyph.addRect(CGRect(x: x - gw / 2, y: y - gh, width: gw, height: gh * 2))
                    case 1: glyph.move(to: CGPoint(x: x - gw / 2, y: y)); glyph.addLine(to: CGPoint(x: x + gw / 2, y: y))
                            glyph.move(to: CGPoint(x: x, y: y - gh)); glyph.addLine(to: CGPoint(x: x, y: y + gh))
                    case 2: glyph.move(to: CGPoint(x: x - gw / 2, y: y + gh)); glyph.addLine(to: CGPoint(x: x, y: y - gh))
                            glyph.addLine(to: CGPoint(x: x + gw / 2, y: y + gh))
                    default: glyph.addEllipse(in: CGRect(x: x - gw * 0.35, y: y - gh, width: gw * 0.7, height: gh * 2))
                    }
                    body.stroke(glyph, with: .color(Color(red: 0, green: 0, blue: 0.02, opacity: 0.6)), lineWidth: edge * 0.9)
                    let lit = max(0, 1 - abs(Double(f) - run * 1.2 + 0.1) * 6)
                    light.stroke(glyph, with: .color(ink(core, (0.10 + 0.6 * lit) * a * (s > 0 ? 1 : 0.7))), lineWidth: edge * 0.6)
                }
            }
        }

        // Joints: plates seamed across, each with a fin standing out from the spire, lit at its edge.
        let joints: [CGFloat] = [0.30, 0.47, 0.64]
        for (k, f) in joints.enumerated() {
            let y = top + h * f
            let half = w * (0.5 - 0.04 * (f - 0.3) / 0.34)      // the spire narrows a little toward its base
            let finOut = w * (k == 1 ? 0.30 : 0.18), finH = h * 0.05
            for s in [CGFloat(-1), 1] {
                var seam = Path(); seam.move(to: CGPoint(x: c.x + s * gap, y: y)); seam.addLine(to: CGPoint(x: c.x + s * half, y: y))
                light.stroke(seam, with: .color(ink(dawn, 0.14 * a)), lineWidth: edge * 0.7)
                var fin = Path()
                fin.addLines([CGPoint(x: c.x + s * half, y: y - finH), CGPoint(x: c.x + s * (half + finOut), y: y - finH * 0.35),
                              CGPoint(x: c.x + s * (half + finOut), y: y + finH * 0.35), CGPoint(x: c.x + s * half, y: y + finH)])
                fin.closeSubpath()
                body.fill(fin, with: .color(s > 0 ? Color(red: 0.13, green: 0.15, blue: 0.26) : Color(red: 0.07, green: 0.08, blue: 0.15)))
                var tip = Path(); tip.move(to: CGPoint(x: c.x + s * (half + finOut), y: y - finH * 0.35))
                tip.addLine(to: CGPoint(x: c.x + s * (half + finOut), y: y + finH * 0.35))
                let lit = 0.5 + 0.5 * sin(t * 1.6 - Double(k) * 0.9 + phase)
                light.stroke(tip, with: .color(ink(core, (0.35 + 0.5 * lit) * a)), lineWidth: edge * 1.1)
            }
        }

        stones(front: true)

        // The tip burns where the beam leaves it.
        let hotR = max(3, h * 0.07)
        light.fill(circle(CGPoint(x: c.x, y: top), hotR * 2.4), with: .radialGradient(Gradient(stops: [
            .init(color: .white.opacity(0.95 * a * breathe), location: 0), .init(color: ink(dawn, 0.45 * a), location: 0.2),
            .init(color: .clear, location: 1)]), center: CGPoint(x: c.x, y: top), startRadius: 0, endRadius: hotR * 2.4))

        // Motes rising round it.
        if h > 30 {
            for k in 0..<6 {
                let ang = t * (0.22 + 0.05 * Double(k)) + Double(k) * 1.047 + phase
                let rise = (t * 0.07 + Double(k) * 0.17).truncatingRemainder(dividingBy: 1)
                let mp = CGPoint(x: c.x + CGFloat(cos(ang)) * w * 1.4, y: bottom - (bottom - top) * CGFloat(rise) + CGFloat(sin(ang)) * w * 0.3)
                let ma = sin(rise * .pi) * 0.75 * a * (sin(ang) > 0 ? 1 : 0.4)
                let mr = max(1.2, h * 0.011) * 2.4
                light.fill(circle(mp, mr), with: .radialGradient(Gradient(stops: [
                    .init(color: .white.opacity(ma), location: 0), .init(color: ink(dawn, 0.4 * ma), location: 0.4),
                    .init(color: .clear, location: 1)]), center: mp, startRadius: 0, endRadius: mr))
            }
        }
    }

    /// An agent: a thin dawn-cyan ring with a small satellite turning round it. A project: four
    /// corner brackets, as if framed. Drawn additively over the body's own light.
    private static func drawKindMark(_ light: GraphicsContext, kind: SkyEntityKind, at p: CGPoint, r: CGFloat,
                                     t: TimeInterval, phase: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        let ink = Color(red: dawn.r, green: dawn.g, blue: dawn.b, opacity: 0.75 * alpha)
        switch kind {
        case .note, .obelisk, .wreck, .lost:
            return
        case .agent:
            let ringR = min(max(5, r * 2.3), 44)
            light.stroke(circle(p, ringR), with: .color(ink.opacity(0.55 * alpha)), lineWidth: 0.7)
            let a = t * 0.9 + phase
            let sat = CGPoint(x: p.x + ringR * CGFloat(cos(a)), y: p.y + ringR * CGFloat(sin(a)))
            let sr = min(max(1.0, r * 0.22), 2.2)          // a small, bright point, never a blob
            light.fill(circle(sat, sr * 2), with: .radialGradient(Gradient(stops: [
                .init(color: .white.opacity(0.95 * alpha), location: 0),
                .init(color: Color(red: dawn.r, green: dawn.g, blue: dawn.b, opacity: 0.5 * alpha), location: 0.35),
                .init(color: Color(red: dawn.r, green: dawn.g, blue: dawn.b, opacity: 0), location: 1)]),
                center: sat, startRadius: 0, endRadius: sr * 2))
        case .project:
            let e = min(max(6, r * 1.9), 44), arm = e * 0.45
            var path = Path()
            for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                let c = CGPoint(x: p.x + CGFloat(sx) * e, y: p.y + CGFloat(sy) * e)
                path.move(to: CGPoint(x: c.x - CGFloat(sx) * arm, y: c.y))
                path.addLine(to: c)
                path.addLine(to: CGPoint(x: c.x, y: c.y - CGFloat(sy) * arm))
            }
            light.stroke(path, with: .color(ink), lineWidth: 0.8)
        }
    }

    /// An open system's planet: a translucent hexagon of light, not a solid. A soft glow round
    /// it, a faint inner fill, a crisp bright rim (brightest on the side facing its star), an
    /// inner hexagon turned 30°, faint spokes and a spark at each vertex. It turns slowly.
    private static func drawHexNode(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, toward star: CGPoint,
                                    domain: Int, richness s: Double, spin: Double, t: TimeInterval,
                                    phase: Double, glow g: Double, alpha: Double) {
        guard r > 2, alpha > 0.01 else { return }
        let c = naniteRGB(domain, richness: max(s, 0.4))
        let rim = whiter(c, 0.55)
        var dir = star - p
        dir = dir * (1 / max(dir.length, 0.001))
        let turn = spin * 0.18
        let R = r * CGFloat(1 + 0.12 * g)

        func hexagon(_ radius: CGFloat, _ offset: Double) -> (Path, [CGPoint]) {
            let pts = (0..<6).map { k -> CGPoint in
                let a = offset + Double(k) * .pi / 3
                return CGPoint(x: p.x + radius * CGFloat(cos(a)), y: p.y + radius * CGFloat(sin(a)))
            }
            var path = Path()
            path.move(to: pts[0])
            pts.dropFirst().forEach { path.addLine(to: $0) }
            path.closeSubpath()
            return (path, pts)
        }
        let (outer, vertices) = hexagon(R, turn)
        let (inner, _) = hexagon(R * 0.52, turn + .pi / 6)

        var light = ctx
        light.blendMode = .plusLighter
        // Its glow: wide, faint strokes of the outline stand in for a blur.
        // Layered, so the overlaps fall off softly rather than ending in a band.
        for k in 1...5 {
            light.stroke(outer, with: .color(color(c, alpha: 0.022 * alpha * (1 + g))),
                         lineWidth: R * 0.18 * CGFloat(k))
        }
        // The body: a faint fill, brighter toward the star.
        let lit = CGPoint(x: p.x + dir.x * R * 0.5, y: p.y + dir.y * R * 0.5)
        light.fill(outer, with: .radialGradient(Gradient(stops: [
            .init(color: color(whiter(c, 0.3), alpha: 0.30 * alpha), location: 0),
            .init(color: color(c, alpha: 0.12 * alpha), location: 0.55),
            .init(color: color(c, alpha: 0.04 * alpha), location: 1)]),
            center: lit, startRadius: 0, endRadius: R * 1.6))
        // Spokes and the inner hexagon.
        var spokes = Path()
        for v in vertices { spokes.move(to: p); spokes.addLine(to: v) }
        light.stroke(spokes, with: .color(color(rim, alpha: 0.10 * alpha)), lineWidth: 0.5)
        light.stroke(inner, with: .color(color(rim, alpha: 0.30 * alpha)), lineWidth: 0.6)
        // The rim: a crisp line, brightest where its star lights it.
        light.stroke(outer, with: .color(color(rim, alpha: 0.38 * alpha)), lineWidth: 0.8)
        light.stroke(outer, with: .linearGradient(Gradient(colors: [
            .white.opacity(0.65 * alpha), color(rim, alpha: 0)]),
            startPoint: CGPoint(x: p.x + dir.x * R, y: p.y + dir.y * R),
            endPoint: CGPoint(x: p.x - dir.x * R * 0.3, y: p.y - dir.y * R * 0.3)), lineWidth: 1.1)
        // A spark at each vertex, twinkling in turn.
        for (k, v) in vertices.enumerated() {
            let tw = 0.55 + 0.45 * sin(t * 1.3 + phase * 3 + Double(k) * 1.05)
            let sr = max(1.2, R * 0.12)
            light.fill(circle(v, sr * 2.2), with: .radialGradient(Gradient(colors: [
                .white.opacity(0.55 * tw * alpha), color(c, alpha: 0)]),
                center: v, startRadius: 0, endRadius: sr * 2.2))
        }
        // Its heart: a small, bright point.
        let hr = R * 0.32
        light.fill(circle(p, hr), with: .radialGradient(Gradient(colors: [
            .white.opacity(0.7 * alpha), color(c, alpha: 0)]), center: p, startRadius: 0, endRadius: hr))
    }

    /// "Changed last night" — a slow dawn-cyan breath around the body.
    private static func drawChangedBreath(_ light: GraphicsContext, n: SkyNode, at p: CGPoint, r: CGFloat,
                                          t: TimeInterval, alpha: Double) {
        guard n.recentlyChanged else { return }
        let aR = r * 5
        let aA = (0.10 + 0.07 * sin(t * 1.5 + n.twinklePhase)) * alpha
        light.fill(circle(p, aR), with: .radialGradient(
            Gradient(colors: [Color(red: dawn.r, green: dawn.g, blue: dawn.b, opacity: aA), .clear]),
            center: p, startRadius: 0, endRadius: aR))
    }

    /// Knowledge insights think a fact in this note may be out of date: a thin, broken amber ring.
    private static func drawStaleMark(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, alpha: Double) {
        let ringR = max(r * 2.2, 6)
        ctx.stroke(circle(p, ringR), with: .color(Color(red: 1, green: 0.74, blue: 0.32).opacity(0.45 * alpha)),
                   style: StrokeStyle(lineWidth: 0.9, dash: [ringR * 0.5, ringR * 0.35]))
    }

    /// Diffraction spikes: four long rays plus four short diagonals, each a thin tapered sliver
    /// of light that fades to nothing, so the lead star reads as a star, not a drawn icon.
    /// `sharp` (0.5 in the galaxy view, 1 in an open system) makes them finer and crisper to their tips.
    private static func drawSpikes(_ light: GraphicsContext, at p: CGPoint, r: CGFloat, domain: Int,
                                   s: Double, alpha: Double, breathe: Double, glow g: Double, sharp: Double = 0) {
        let k = CGFloat(sharp)
        let base = r * CGFloat((7 + 3 * s) * breathe * (1 + 0.5 * g)) * (1 - 0.3 * k)
        let thin = 1 - 0.75 * k
        let rays: [(angle: Double, length: CGFloat, width: CGFloat, a: Double)] =
            [0, 90, 180, 270].map { ($0, base, r * 0.32 * thin, alpha) } +
            [45, 135, 225, 315].map { ($0, base * 0.45, r * 0.22 * thin, alpha * 0.55) }
        for ray in rays {
            let th = ray.angle * .pi / 180
            let dir = CGPoint(x: cos(th), y: sin(th))
            let perp = CGPoint(x: -dir.y, y: dir.x)
            let tip = CGPoint(x: p.x + dir.x * ray.length, y: p.y + dir.y * ray.length)
            // A needle: a point at the centre, widest a little way out, a point at the tip, so the
            // eight rays don't pile into a blocky blob where they meet.
            let waist = min(ray.length * 0.12, r * 0.9)
            let w = CGPoint(x: p.x + dir.x * waist, y: p.y + dir.y * waist)
            var path = Path()
            path.move(to: p)
            path.addLine(to: CGPoint(x: w.x + perp.x * ray.width, y: w.y + perp.y * ray.width))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: w.x - perp.x * ray.width, y: w.y - perp.y * ray.width))
            path.closeSubpath()
            // The light holds further out the sharper the star (galaxy view: half; open system: full).
            let stops: [Gradient.Stop] = [
                .init(color: coreColor(domain, richness: s, alpha: ray.a), location: 0),
                .init(color: coreColor(domain, richness: s, alpha: ray.a * (0.35 + 0.4 * sharp)), location: 0.3 + 0.2 * sharp),
                .init(color: naniteColor(domain, richness: s, alpha: ray.a * 0.35 * sharp), location: 0.8),
                .init(color: .clear, location: 1)]
            light.fill(path, with: .linearGradient(Gradient(stops: stops), startPoint: p, endPoint: tip))
        }
    }

    // MARK: Labels

    /// Solar-system names as star-atlas watermarks under each system (galaxy view; they fade as
    /// you zoom in or open a system). The hovered system's name brightens.
    private static func drawSystemLabels(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                         graph: SkyGraph, sim: StarchartOrbits,
                                         reveal: Double, dim: Double) {
        let zoom = model.camera.zoom
        let labelA = max(0, min(1, (2.4 - Double(zoom)) / 0.9)) * reveal * dim * (1 - model.systemBlend) * model.arrivalLabels
        guard labelA > 0.02 else { return }
        // Names pass straight through the Overseer's horizontal flare (their halo keeps them
        // readable): pushing them off it held them at its edge as their system moved, then flipped
        // them across, which looked like snapping.
        struct Item { let s: Int; let c: CGPoint; let reach: CGFloat; let label: (image: Image, size: CGSize); let hovered: Double; let rank: Double }
        var items: [Item] = []
        for (s, sys) in sim.systems.enumerated() where graph.domains.indices.contains(sys.domain) {
            guard let label = systemLabel(graph.domains[sys.domain]) else { continue }
            let hovered = s == model.hoveredSystemShown ? model.hoveredSystemBlend : 0
            items.append(Item(s: s, c: model.toScreen(sim.pos[sys.star], size: size),
                              reach: sys.extent * StarchartGeometry.squash * zoom + 14, label: label,
                              hovered: hovered, rank: hovered * 1e6 + Double(sys.extent)))
        }
        // Names don't crowd: placed most important first (the hovered system, then the larger
        // ones), each under its system if there's room, else above it, else a little lower; a name
        // with no room fades back. Changes of place ease in, so nothing jumps while zooming.
        items.sort { $0.rank > $1.rank }
        var placed: [CGRect] = []
        var seen = Set<Int>()
        for it in items {
            let w = it.label.size.width - 2 * labelHalo, h = it.label.size.height - 2 * labelHalo
            func box(_ y: CGFloat) -> CGRect { CGRect(x: it.c.x - w / 2 - 8, y: y - h / 2 - 3, width: w + 16, height: h + 6) }
            let below = it.c.y + it.reach
            let spots = [below, it.c.y - it.reach, below + h + 6]
            let free = spots.first { y in !placed.contains { $0.intersects(box(y)) } }
            let y = free ?? below
            placed.append(box(y))
            let target = (dy: y - (it.c.y + it.reach), fade: free == nil ? 0.22 : 1.0)
            var now = labelPlacement[it.s] ?? target
            now.dy += (target.dy - now.dy) * 0.22
            now.fade += (target.fade - now.fade) * 0.15
            labelPlacement[it.s] = now
            seen.insert(it.s)
            let at = CGPoint(x: it.c.x, y: it.c.y + it.reach + now.dy)
            // Brighter as the cursor nears (within about 240 pt), brightest on hover.
            let near = model.pointer.map { p in
                max(0, 1 - Double(hypot(p.x - at.x, p.y - at.y)) / 240)
            } ?? 0
            var l = ctx
            l.opacity = min(1, 0.55 + 0.18 * near * near + 0.4 * it.hovered) * labelA * now.fade
            l.draw(it.label.image, in: CGRect(x: at.x - it.label.size.width / 2, y: at.y - it.label.size.height / 2,
                                              width: it.label.size.width, height: it.label.size.height))
        }
        labelPlacement = labelPlacement.filter { seen.contains($0.key) }
    }

    /// Each system name's eased place (offset from under its system) and fade.
    private static var labelPlacement: [Int: (dy: CGFloat, fade: Double)] = [:]

    /// A system's name, set once into an image and reused every frame: laying out tracked text per
    /// label per frame cost more than drawing every star (the zoom's frame drops).
    private static var systemLabels: [String: (image: Image, size: CGSize)] = [:]
    /// Room round a system name's letters for its halo.
    private static let labelHalo: CGFloat = 10
    private static func systemLabel(_ name: String) -> (image: Image, size: CGSize)? {
        if let hit = systemLabels[name] { return hit }
        // A soft dark halo baked in, so the name stays readable over the flares and rays without
        // being drawn any bolder.
        let renderer = ImageRenderer(content: Text(name.uppercased())
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .tracking(3.2)
            .foregroundStyle(.white)
            .fixedSize()
            .shadow(color: .black.opacity(0.9), radius: 3)
            .shadow(color: .black.opacity(0.6), radius: 7)
            .padding(labelHalo))
        renderer.scale = 3
        guard let cg = renderer.cgImage else { return nil }
        let made = (image: Image(decorative: cg, scale: 3), size: CGSize(width: CGFloat(cg.width) / 3, height: CGFloat(cg.height) / 3))
        if systemLabels.count > 200 { systemLabels.removeAll() }
        systemLabels[name] = made
        return made
    }

    /// Note titles by their bodies — zoom-gated at rest (the resting sky stays clean), but on hover
    /// the whole ignited neighbourhood becomes candidates. Placement is COLLISION-AWARE: labels are
    /// placed by priority (hovered → selected → highlight → richest), each trying four spots round
    /// its body (below, above, right, left) and keeping the one it had last frame while it is free,
    /// so names don't jump as bodies orbit past each other. Inside an open solar system no name is
    /// ever dropped: one with no free spot dims instead. In the galaxy, crowded names step aside.
    /// Every change of spot or visibility fades (NightSkyModel.labelMemory), never pops.
    private static func drawTitles(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: StarchartOrbits, zf: CGFloat,
                                   reveal: Double, focusSet: Set<Int>, t: TimeInterval) {
        let dt = model.labelStep(now: t)
        let zoom = Double(model.camera.zoom)
        let gated = model.arrivalLabels > 0.02
            && (zoom > 1.0 || model.focusIndex != nil || model.highlightIndex != nil)
        let margin: CGFloat = 40
        let font = Font.system(size: 10.5, design: .serif)
        warmTitles(graph: graph, ctx: ctx, font: font, idle: !model.isMovingCamera)

        struct Candidate {
            let i: Int
            let p: CGPoint
            let r: CGFloat
            let alpha: Double
            let priority: Double     // static per hover session, so placement never flickers
        }
        var candidates: [Candidate] = []
        let openMembers: Set<Int>? = model.systemBlend > 0.4 ? model.shownSystem.map { Set(model.members(of: $0)) } : nil
        if gated {
            for (i, n) in graph.nodes.enumerated() {
                if let openMembers, !openMembers.contains(i), !model.isSelected(i) { continue }
                if n.kind.isLandmark { continue }          // it is its own landmark; the card names it
                if n.kind == .lost, model.lostReveal(n.url, t: t) < 0.5 { continue }   // its shards are still on the way
                if n.kind == .agent, model.birthReveal(n.url, t: t) < 0.5 { continue }  // still gathering out of light
                let threshold = n.isRoot ? 1.2 : 2.0 - 0.55 * n.richness
                let g = model.glow.indices.contains(i) ? model.glow[i] : 0
                var a = max(0, min(1, (zoom - threshold) / 0.4))
                if model.isSelected(i) || model.linkDrag?.target == i || model.linkDrag?.from == i {
                    a = max(a, 0.95)                           // what the user picked is always named
                } else if i == model.focusIndex || i == model.highlightIndex || focusSet.contains(i) {
                    a = max(a, g * 0.92)                       // the ignited neighbourhood gets named too
                }
                if !focusSet.isEmpty && !focusSet.contains(i) && !model.isSelected(i) { a *= 1 - 0.62 * model.focusBlend }
                guard a > 0.03 else { continue }
                let p = model.toScreen(sim.pos[i], size: size)
                guard p.x > -margin, p.x < size.width + margin, p.y > -margin, p.y < size.height + margin
                else { continue }
                // The root's label clears the shadow, not just its hit radius.
                let r = n.isRoot ? sunClearance(zoom: model.camera.zoom) : bodyRadius(n, zf: zf, close: model.systemBlend)
                let priority: Double = i == model.focusIndex ? 3 : (model.isSelected(i) ? 2.5 : (i == model.highlightIndex ? 2 : n.richness))
                candidates.append(Candidate(i: i, p: p, r: r, alpha: a, priority: priority))
            }
        }
        candidates.sort { $0.priority != $1.priority ? $0.priority > $1.priority : $0.i < $1.i }

        func anchor(_ c: Candidate, slot: Int, size sz: CGSize) -> CGPoint {
            switch slot {
            case 1: CGPoint(x: c.p.x, y: c.p.y - c.r - 12)                          // above
            case 2: CGPoint(x: c.p.x + c.r + 8 + sz.width / 2, y: c.p.y)            // right
            case 3: CGPoint(x: c.p.x - c.r - 8 - sz.width / 2, y: c.p.y)            // left
            default: CGPoint(x: c.p.x, y: c.p.y + c.r + 12)                         // below
            }
        }
        func box(_ a: CGPoint, _ sz: CGSize) -> CGRect {
            CGRect(x: a.x - sz.width / 2, y: a.y - sz.height / 2, width: sz.width, height: sz.height).insetBy(dx: -5, dy: -2)
        }

        var placed: [CGRect] = []
        if let card = model.hoverCardRect(in: size) { placed.append(card) }
        var drawn = Set<Int>()
        for c in candidates {
            let title = graph.nodes[c.i].title
            let sz = titleSize(title, ctx: ctx, font: font)
            let memory = model.labelMemory[c.i]
            let order = [memory?.slot ?? 0] + [0, 1, 2, 3].filter { $0 != (memory?.slot ?? 0) }
            var slot = order[0], free = false
            for s in order where !placed.contains(where: { $0.intersects(box(anchor(c, slot: s, size: sz), sz)) }) {
                slot = s; free = true; break
            }
            // Inside an open system every name stays (dimmed when crowded); in the galaxy it steps aside.
            let target: Double = free ? 1 : (openMembers != nil ? 0.35 : 0)
            let shown = model.easeLabel(c.i, slot: slot, toward: target, dt: dt)
            guard shown.alpha > 0.02 else { continue }
            let at = anchor(c, slot: shown.slot, size: sz)
            if free || openMembers != nil { placed.append(box(at, sz)) }
            var txt = ctx.resolve(Text(title).font(font))
            txt.shading = .color(.white.opacity(0.62 * c.alpha * reveal * model.arrivalLabels * shown.alpha))
            ctx.draw(txt, at: at, anchor: .center)
            drawn.insert(c.i)
        }
        model.forgetLabels(except: drawn, dt: dt)
    }

    /// While the camera rests, lay out a few titles a frame that haven't been yet, so the first zoom
    /// (which reveals dozens of names at once) finds their sizes and glyphs ready instead of laying
    /// them all out in one frame. A few hundred microseconds a frame, only until every title is done.
    private static var warmCursor = 0
    private static var warmCount = -1
    private static func warmTitles(graph: SkyGraph, ctx: GraphicsContext, font: Font, idle: Bool) {
        if warmCount != graph.nodes.count { warmCount = graph.nodes.count; warmCursor = 0 }
        guard idle, warmCursor < graph.nodes.count else { return }
        var budget = 4
        while budget > 0, warmCursor < graph.nodes.count {
            let title = graph.nodes[warmCursor].title
            warmCursor += 1
            guard titleSizes[title] == nil else { continue }
            _ = titleSize(title, ctx: ctx, font: font)
            _ = ctx.resolve(Text(title).font(font))
            budget -= 1
        }
    }

    /// Measured title sizes (a title's size never changes, and measuring every frame is wasted work).
    private static var titleSizes: [String: CGSize] = [:]
    private static func titleSize(_ title: String, ctx: GraphicsContext, font: Font) -> CGSize {
        if let s = titleSizes[title] { return s }
        let s = ctx.resolve(Text(title).font(font)).measure(in: CGSize(width: 360, height: 60))
        if titleSizes.count > 4000 { titleSizes.removeAll() }
        titleSizes[title] = s
        return s
    }
}

