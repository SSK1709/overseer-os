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

    /// Ten desaturated solar-system hues (assigned biggest-domain-first, wrapping if needed).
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
            let tint = domainColor(sys.domain, alpha: 1)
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
            let vis = systemVisibility(i, model: model) * reveal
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
        let dim = 1 - 0.55 * model.focusBlend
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
        for e in graph.edges {
            guard let (a, b, sinks) = endpoints(e) else { continue }
            let vis = edgeVisibility(e)
            if sinks {
                let c = Color.white.opacity((e.sameDomain ? 0.075 : 0.05) * reveal * dim * vis)
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: sinkingShading(from: a, to: b, outerColor: c, innerColor: c,
                                                   fadeLength: fadeLength), lineWidth: 0.8)
            } else if vis > 0.99 && model.systemBlend > 0 { inside.move(to: a); inside.addLine(to: b) }
            else if e.sameDomain { same.move(to: a); same.addLine(to: b) }
            else { cross.move(to: a); cross.addLine(to: b) }
        }
        ctx.stroke(inside, with: .color(.white.opacity(0.10 * reveal * dim)), lineWidth: 0.9)
        ctx.stroke(same, with: .color(.white.opacity(0.075 * reveal * dim * away)), lineWidth: 0.8)
        ctx.stroke(cross, with: .color(.white.opacity(0.05 * reveal * dim * away)), lineWidth: 0.8)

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
                    let c = domainColor(graph.nodes[note].domain, alpha: 0.9 * intensity)
                    shading = sinkingShading(from: pa, to: pb, outerColor: c, innerColor: c,
                                             fadeLength: fadeLength)
                } else {
                    shading = .linearGradient(
                        Gradient(colors: [domainColor(graph.nodes[e.a].domain, alpha: 0.9 * intensity),
                                          domainColor(graph.nodes[e.b].domain, alpha: 0.9 * intensity)]),
                        startPoint: pa, endPoint: pb)
                }
                var wide = ctx
                wide.opacity = 0.28 * intensity
                wide.stroke(p, with: shading, lineWidth: 4.5)
                ctx.stroke(p, with: shading, lineWidth: 1.3)
            }
        }
        if let f = model.focusIndex { ignite(f, intensity: model.focusBlend * reveal) }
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
            let g = max(model.glow.indices.contains(i) ? model.glow[i] : 0, 0.75 * beat)
            let dim = ((focusSet.isEmpty || focusSet.contains(i)) ? 1.0 : 1.0 - 0.62 * model.focusBlend)
                * systemVisibility(i, model: model)
            let twinkle = 0.94 + 0.06 * sin(t * n.twinkleSpeed + n.twinklePhase)
            let bright = twinkle * dim * starReveal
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

            // Nanites read as points of light, not shapes: a Gaussian-like bloom in the
            // solar system's hue around a white-hot core. Additive blending, so overlapping light
            // sums the way it does on a camera sensor.
            var light = ctx
            light.blendMode = .plusLighter
            let haloR = r * (4.5 + 2.5 * s) * (1 + 0.9 * g) * CGFloat(isStar ? 1 - 0.3 * close : 1)
            let ha = (0.14 + 0.46 * s) * bright * boost * (1 + 1.6 * g) * point
            light.fill(circle(p, haloR), with: .radialGradient(Gradient(stops: [
                .init(color: naniteColor(n.domain, richness: s, alpha: ha), location: 0),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.45), location: 0.08),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.14), location: 0.25),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.04), location: 0.5),
                .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: haloR))

            drawChangedBreath(light, n: n, at: p, r: r, t: t, alpha: dim * starReveal)

            if isStar {
                drawSpikes(light, at: p, r: r, domain: n.domain, s: s,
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
                .init(color: coreColor(n.domain, richness: s, alpha: ca * 0.5), location: 0.2 + 0.15 * hot),
                .init(color: coreColor(n.domain, richness: s, alpha: ca * 0.18), location: 0.45 + 0.1 * hot),
                .init(color: coreColor(n.domain, richness: s, alpha: ca * 0.05), location: 0.72),
                .init(color: coreColor(n.domain, richness: s, alpha: 0), location: 1)]
            light.fill(circle(p, coreR), with: .radialGradient(Gradient(stops: coreStops),
                center: p, startRadius: 0, endRadius: coreR))

            // Up close, a planet is an ethereal hexagon, its lit edge facing its star.
            if close > 0.02, !isStar, let si = systemIndex, sim.systems.indices.contains(si) {
                let star = model.toScreen(sim.pos[sim.systems[si].star], size: size)
                drawHexNode(ctx, at: p, r: r * 1.05, toward: star, domain: n.domain, richness: s,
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

    /// The obelisk at the centre of the agents' system: a tall four-sided shard capped by a
    /// pyramidion, hovering and bobbing gently. Two faces (one in shadow, one lit) with a bright
    /// rim; a seam of light that climbs its lit face; a hot point at the apex; an aura and a faint
    /// vertical beam; a pool of light below it (so it reads as floating) and a few motes drifting
    /// round it. Translucent like the hexagon planets, never a solid.
    private static func drawObelisk(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, t: TimeInterval,
                                    phase: Double, glow g: Double, close: Double, alpha: Double) {
        guard alpha > 0.01 else { return }
        let a = alpha * (1 + 0.5 * g)
        let h = min(max(r * 3.6, 12), 128)                  // height
        let w = h * 0.2                                       // base width
        let bob = CGFloat(sin(t * 0.9 + phase)) * h * 0.045
        let c = CGPoint(x: p.x, y: p.y + bob)
        let top = c.y - h * 0.5, bottom = c.y + h * 0.5
        let shoulderY = top + h * 0.13
        let wt = w * 0.36                                     // half-width at the shoulders
        let ridge = c.x + w * 0.07                            // the edge between the faces, seen a little off-centre
        let violet: RGB = (r: 0.62, g: 0.52, b: 1.0)
        func ink(_ rgb: RGB, _ o: Double) -> Color { Color(red: rgb.r, green: rgb.g, blue: rgb.b, opacity: max(0, min(1, o))) }

        var light = ctx
        light.blendMode = .plusLighter

        // Aura, and a faint beam through it.
        let auraR = h * 1.25
        light.fill(circle(c, auraR), with: .radialGradient(Gradient(stops: [
            .init(color: ink(dawn, 0.20 * a), location: 0),
            .init(color: ink(violet, 0.08 * a), location: 0.35),
            .init(color: ink(dawn, 0.02 * a), location: 0.7),
            .init(color: .clear, location: 1)]), center: c, startRadius: 0, endRadius: auraR))
        let beam = CGRect(x: c.x - w * 0.18, y: c.y - h * 1.35, width: w * 0.36, height: h * 2.7)
        light.fill(Path(ellipseIn: beam), with: .linearGradient(Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: ink(dawn, 0.10 * a), location: 0.35),
            .init(color: ink(dawn, 0.16 * a), location: 0.5),
            .init(color: ink(dawn, 0.10 * a), location: 0.65),
            .init(color: .clear, location: 1)]), startPoint: CGPoint(x: c.x, y: beam.minY), endPoint: CGPoint(x: c.x, y: beam.maxY)))

        // The pool of light it floats over (fixed: the gap under it breathes as it bobs).
        let poolY = p.y + h * 0.5 + h * 0.08
        let pulse = 0.5 + 0.5 * sin(t * 1.3 + phase)
        let pool = CGRect(x: c.x - w * 1.7, y: poolY - w * 0.32, width: w * 3.4, height: w * 0.64)
        light.fill(Path(ellipseIn: pool), with: .radialGradient(Gradient(stops: [
            .init(color: ink(dawn, (0.30 + 0.12 * pulse) * a), location: 0),
            .init(color: ink(violet, 0.10 * a), location: 0.5),
            .init(color: .clear, location: 1)]), center: CGPoint(x: c.x, y: poolY), startRadius: 0, endRadius: w * 1.7))
        let ringScale = 0.7 + 0.5 * pulse
        let ring = CGRect(x: c.x - w * 1.5 * ringScale, y: poolY - w * 0.28 * ringScale,
                          width: w * 3 * ringScale, height: w * 0.56 * ringScale)
        light.stroke(Path(ellipseIn: ring), with: .color(ink(dawn, 0.35 * (1 - pulse) * a)), lineWidth: 0.7)

        // The two faces.
        let apex = CGPoint(x: c.x + w * 0.02, y: top)
        let shoulderL = CGPoint(x: c.x - wt, y: shoulderY), shoulderR = CGPoint(x: c.x + wt, y: shoulderY)
        let baseL = CGPoint(x: c.x - w * 0.5, y: bottom), baseR = CGPoint(x: c.x + w * 0.5, y: bottom)
        let ridgeTop = CGPoint(x: ridge - w * 0.03, y: shoulderY), ridgeBase = CGPoint(x: ridge, y: bottom)
        var shade = Path(); shade.addLines([apex, shoulderL, baseL, ridgeBase, ridgeTop]); shade.closeSubpath()
        var lit = Path(); lit.addLines([apex, ridgeTop, ridgeBase, baseR, shoulderR]); lit.closeSubpath()
        var body = ctx
        body.opacity = a
        body.fill(shade, with: .linearGradient(Gradient(stops: [
            .init(color: Color(red: 0.16, green: 0.18, blue: 0.40, opacity: 0.55), location: 0),
            .init(color: Color(red: 0.08, green: 0.09, blue: 0.24, opacity: 0.62), location: 1)]),
            startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))
        // Light from inside: both faces glow, the lit one more, brightest near the apex.
        light.fill(shade, with: .linearGradient(Gradient(stops: [
            .init(color: ink(violet, 0.30 * a), location: 0),
            .init(color: ink(dawn, 0.12 * a), location: 0.5),
            .init(color: ink(violet, 0.16 * a), location: 1)]),
            startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))
        light.fill(lit, with: .linearGradient(Gradient(stops: [
            .init(color: ink(whiter(dawn, 0.5), 0.62 * a), location: 0),
            .init(color: ink(dawn, 0.34 * a), location: 0.4),
            .init(color: ink(dawn, 0.22 * a), location: 0.75),
            .init(color: ink(violet, 0.26 * a), location: 1)]),
            startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: bottom)))

        // Rim light, brightest on the lit edges, and the ridge.
        var rim = Path(); rim.addLines([baseL, shoulderL, apex, shoulderR, baseR]); rim.closeSubpath()
        let edge = max(0.6, min(1.4, h / 90))
        light.stroke(rim, with: .color(ink(dawn, 0.20 * a)), lineWidth: edge * 4)          // soft glow
        light.stroke(rim, with: .color(ink(whiter(dawn, 0.5), 0.75 * a)), lineWidth: edge)
        var ridgeLine = Path(); ridgeLine.addLines([apex, ridgeTop, ridgeBase])
        light.stroke(ridgeLine, with: .color(.white.opacity(0.55 * a)), lineWidth: edge * 0.8)
        var cap = Path(); cap.addLines([shoulderL, ridgeTop, shoulderR])
        light.stroke(cap, with: .color(ink(dawn, 0.45 * a)), lineWidth: edge * 0.7)

        // A seam of light climbing the lit face: short dashes, each brightening in turn.
        if h > 26 {
            let seamX = (ridge + c.x + w * 0.5) / 2 - w * 0.04
            let count = 9
            for k in 0..<count {
                let f = (Double(k) + 0.5) / Double(count)
                let y = bottom - (bottom - shoulderY) * CGFloat(0.08 + 0.84 * f)
                let wave = 0.5 + 0.5 * sin(t * 2.2 - Double(k) * 0.8 + phase)
                let dash = h * 0.035
                var seg = Path(); seg.move(to: CGPoint(x: seamX, y: y - dash)); seg.addLine(to: CGPoint(x: seamX, y: y + dash))
                light.stroke(seg, with: .color(ink(whiter(dawn, 0.6), (0.15 + 0.7 * wave * wave) * a)), lineWidth: edge * 1.1)
            }
        }

        // The apex burns: a hot point with a short cross of light.
        let hot = (0.75 + 0.25 * sin(t * 1.7 + phase)) * a
        let hotR = max(3, h * 0.09)
        light.fill(circle(apex, hotR * 2.2), with: .radialGradient(Gradient(stops: [
            .init(color: .white.opacity(0.95 * hot), location: 0),
            .init(color: ink(dawn, 0.5 * hot), location: 0.18),
            .init(color: ink(dawn, 0.08 * hot), location: 0.55),
            .init(color: .clear, location: 1)]), center: apex, startRadius: 0, endRadius: hotR * 2.2))
        for (dx, dy, len) in [(1.0, 0.0, 3.2), (0.0, 1.0, 2.2)] {
            let l = hotR * CGFloat(len)
            var ray = Path()
            ray.move(to: CGPoint(x: apex.x - CGFloat(dx) * l, y: apex.y - CGFloat(dy) * l))
            ray.addLine(to: CGPoint(x: apex.x + CGFloat(dx) * l, y: apex.y + CGFloat(dy) * l))
            light.stroke(ray, with: .linearGradient(Gradient(stops: [
                .init(color: .clear, location: 0), .init(color: .white.opacity(0.6 * hot), location: 0.5),
                .init(color: .clear, location: 1)]),
                startPoint: CGPoint(x: apex.x - CGFloat(dx) * l, y: apex.y - CGFloat(dy) * l),
                endPoint: CGPoint(x: apex.x + CGFloat(dx) * l, y: apex.y + CGFloat(dy) * l)), lineWidth: edge * 0.8)
        }

        // Motes drifting round it, rising as they go.
        if h > 30 {
            for k in 0..<6 {
                let speed = 0.25 + 0.06 * Double(k)
                let ang = t * speed + Double(k) * 1.047 + phase
                let rise = (t * 0.08 + Double(k) * 0.17).truncatingRemainder(dividingBy: 1)
                let mp = CGPoint(x: c.x + CGFloat(cos(ang)) * w * 1.25,
                                 y: bottom - h * CGFloat(rise) + CGFloat(sin(ang)) * w * 0.3)
                let ma = sin(rise * .pi) * 0.8 * a * (sin(ang) > 0 ? 1 : 0.45)     // dimmer behind it
                light.fill(circle(mp, max(1.2, h * 0.012) * 2.5), with: .radialGradient(Gradient(stops: [
                    .init(color: .white.opacity(ma), location: 0),
                    .init(color: ink(dawn, 0.4 * ma), location: 0.4),
                    .init(color: .clear, location: 1)]), center: mp, startRadius: 0, endRadius: max(1.2, h * 0.012) * 2.5))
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
        case .note, .obelisk:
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
        for (s, sys) in sim.systems.enumerated() where graph.domains.indices.contains(sys.domain) {
            let hovered = s == model.hoveredSystemShown ? model.hoveredSystemBlend : 0
            let c = model.toScreen(sim.pos[sys.star], size: size)
            let below = sys.extent * StarchartGeometry.squash * zoom + 14
            var txt = ctx.resolve(Text(graph.domains[sys.domain].uppercased())
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .tracking(3.2))
            txt.shading = .color(.white.opacity((0.26 + 0.5 * hovered) * labelA))
            ctx.draw(txt, at: CGPoint(x: c.x, y: c.y + below), anchor: .center)
        }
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
                if n.kind == .obelisk { continue }          // it is its own landmark; the card names it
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
