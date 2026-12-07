//
//  SkyRenderer.swift
//  Sentient OS macOS
//
//  All Canvas drawing for the Starchart, painter's order: orbit rings (the hovered or open solar
//  system) → solar-system names → the center breath → threads (resting, then ignited) → photon
//  pulses → bodies (stars with spikes; planets glow like stars and, up close, show a lit, turning
//  globe) → the attention pulse → the command layer → note titles (semantic zoom).
//  The space, the black hole and its disk are StarchartSpace.metal, underneath. Stateless: reads
//  NightSkyModel each frame.
//
//  Performance rules inherited from Orb.swift: no per-frame blur filters — every glow here is a
//  layered radial gradient; resting threads batch into two stroked Paths.
//

import SwiftUI

struct SkyRenderer {

    /// Ten desaturated solar-system hues (assigned biggest-domain-first, wrapping if needed).
    /// Kept as components so cores can be mixed toward white without Color introspection.
    private static let palette: [(r: Double, g: Double, b: Double)] = [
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
    private static func naniteRGB(_ d: Int, richness s: Double) -> (r: Double, g: Double, b: Double) {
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
        let c = naniteRGB(d, richness: richness)
        return Color(red: c.r, green: c.g, blue: c.b, opacity: alpha)
    }

    /// A star's core: white-hot, kissed by its (richness-saturated) hue.
    private static func coreColor(_ d: Int, richness: Double, alpha: Double) -> Color {
        let c = naniteRGB(d, richness: richness)
        let w = 0.70 - 0.25 * richness
        return Color(red: w + (1 - w) * c.r, green: w + (1 - w) * c.g, blue: w + (1 - w) * c.b, opacity: alpha)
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
                   reveal: starReveal, focusSet: focusSet)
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
            let phase = (t / 2.2 + graph.nodes[i].twinklePhase).truncatingRemainder(dividingBy: 1)
            let ringR = r * (1.8 + 3.2 * phase)
            ctx.stroke(circle(p, ringR), with: .color(Color(red: amber.r, green: amber.g, blue: amber.b,
                                                            opacity: 0.75 * (1 - phase) * vis)), lineWidth: 1.3)
            let glowR = r * 4
            light.fill(circle(p, glowR), with: .radialGradient(
                Gradient(colors: [Color(red: amber.r, green: amber.g, blue: amber.b, opacity: 0.22 * vis), .clear]),
                center: p, startRadius: 0, endRadius: glowR))
        }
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
        for (i, n) in graph.nodes.enumerated() {
            let p = model.toScreen(sim.pos[i], size: size)
            guard p.x > -margin, p.x < size.width + margin, p.y > -margin, p.y < size.height + margin
            else { continue }

            let g = model.glow.indices.contains(i) ? model.glow[i] : 0
            let dim = ((focusSet.isEmpty || focusSet.contains(i)) ? 1.0 : 1.0 - 0.62 * model.focusBlend)
                * systemVisibility(i, model: model)
            let twinkle = 0.94 + 0.06 * sin(t * n.twinkleSpeed + n.twinklePhase)
            let bright = twinkle * dim * starReveal
            // Up close, the open system's bodies grow; its planets become globes.
            let close = model.shownSystem != nil && model.system(of: i) == model.shownSystem ? model.systemBlend : 0
            let r = bodyRadius(n, zf: zf, close: close)

            if n.isRoot { continue }      // the singularity is rendered by OverseerSpace.metal

            let s = presence(n)
            let boost = leaderSet.contains(i) ? 1.0 : 1.5   // every node but the lead stars, +50%

            // Nanites read as points of light, not shapes: a Gaussian-like bloom in the
            // solar system's hue around a white-hot core. Additive blending, so overlapping light
            // sums the way it does on a camera sensor.
            var light = ctx
            light.blendMode = .plusLighter
            let haloR = r * (4.5 + 2.5 * s) * (1 + 0.9 * g)
            let ha = (0.14 + 0.46 * s) * bright * boost * (1 + 1.6 * g)
            light.fill(circle(p, haloR), with: .radialGradient(Gradient(stops: [
                .init(color: naniteColor(n.domain, richness: s, alpha: ha), location: 0),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.45), location: 0.08),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.14), location: 0.25),
                .init(color: naniteColor(n.domain, richness: s, alpha: ha * 0.04), location: 0.5),
                .init(color: .clear, location: 1)]), center: p, startRadius: 0, endRadius: haloR))

            // "Changed last night" — a slow dawn-cyan breath around the star.
            if n.recentlyChanged {
                let aR = r * 5
                let aA = (0.10 + 0.07 * sin(t * 1.5 + n.twinklePhase)) * dim * starReveal
                light.fill(circle(p, aR), with: .radialGradient(
                    Gradient(colors: [Color(red: dawn.r, green: dawn.g, blue: dawn.b, opacity: aA), .clear]),
                    center: p, startRadius: 0, endRadius: aR))
            }

            if leaderSet.contains(i) {
                drawSpikes(light, at: p, r: r, domain: n.domain, s: s,
                           alpha: (0.6 + 0.3 * s) * bright * (1 + 0.8 * g),
                           breathe: 1 + 0.06 * sin(t * 0.7 + n.twinklePhase), glow: g)
            }

            let coreR = r * 0.9 * (1 + 0.3 * g)
            let ca = min(1, (0.15 + 0.85 * bright) * (0.6 + 0.4 * s) * boost + 0.3 * g)
            light.fill(circle(p, coreR), with: .radialGradient(Gradient(stops: [
                .init(color: .white.opacity(ca), location: 0),
                .init(color: coreColor(n.domain, richness: s, alpha: ca * 0.85), location: 0.35),
                .init(color: coreColor(n.domain, richness: s, alpha: 0), location: 1)]),
                center: p, startRadius: 0, endRadius: coreR))

            // Up close, a planet is a globe: lit on the side facing its star, with meridians that
            // sweep across as it turns. The glow above stays, so it still shines like a star.
            if close > 0.05, !leaderSet.contains(i), let s0 = model.system(of: i), sim.systems.indices.contains(s0) {
                let star = model.toScreen(sim.pos[sim.systems[s0].star], size: size)
                drawGlobe(ctx, at: p, r: r * 0.95, toward: star, domain: n.domain, richness: s,
                          spin: sim.spinPhase(i), tilt: n.twinklePhase, alpha: close * dim * starReveal)
            }
        }
    }

    /// A small turning planet: a shaded disc lit from `toward`, three meridians on a tilted axis
    /// (their width follows the spin), and a thin bright limb on the lit side.
    private static func drawGlobe(_ ctx: GraphicsContext, at p: CGPoint, r: CGFloat, toward light: CGPoint,
                                  domain: Int, richness s: Double, spin: Double, tilt: Double, alpha: Double) {
        guard r > 2.5 else { return }
        var dir = light - p
        let len = max(dir.length, 0.001)
        dir = dir * (1 / len)
        let c = naniteRGB(domain, richness: max(s, 0.35))
        let lit = CGPoint(x: p.x + dir.x * r * 0.45, y: p.y + dir.y * r * 0.45)
        let disc = circle(p, r)
        ctx.fill(disc, with: .radialGradient(Gradient(stops: [
            .init(color: Color(red: 0.55 + 0.45 * c.r, green: 0.55 + 0.45 * c.g, blue: 0.55 + 0.45 * c.b, opacity: 0.95 * alpha), location: 0),
            .init(color: Color(red: c.r * 0.6, green: c.g * 0.6, blue: c.b * 0.6, opacity: 0.9 * alpha), location: 0.5),
            .init(color: Color(red: c.r * 0.08, green: c.g * 0.08, blue: c.b * 0.12, opacity: 0.95 * alpha), location: 1)]),
            center: lit, startRadius: 0, endRadius: r * 1.9))
        var globe = ctx
        globe.clip(to: disc)
        let axis = 0.35 * sin(tilt)                          // each planet leans its own way
        globe.translateBy(x: p.x, y: p.y)
        globe.rotate(by: .radians(axis))
        for k in 0..<3 {
            let phase = spin + Double(k) * .pi / 3
            let w = r * CGFloat(abs(cos(phase)))
            let front = sin(phase) > 0 ? 0.30 : 0.12          // the near-side meridians read stronger
            globe.stroke(Path(ellipseIn: CGRect(x: -w, y: -r, width: 2 * w, height: 2 * r)),
                         with: .color(.white.opacity(front * alpha)), lineWidth: 0.7)
        }
        globe.stroke(Path(ellipseIn: CGRect(x: -r, y: -r * 0.22, width: 2 * r, height: r * 0.44)),
                     with: .color(.white.opacity(0.16 * alpha)), lineWidth: 0.6)   // the equator
        var limb = ctx
        limb.blendMode = .plusLighter
        limb.stroke(disc, with: .linearGradient(Gradient(colors: [.white.opacity(0.55 * alpha), .clear]),
                                                startPoint: CGPoint(x: p.x + dir.x * r, y: p.y + dir.y * r),
                                                endPoint: CGPoint(x: p.x - dir.x * r * 0.2, y: p.y - dir.y * r * 0.2)),
                    lineWidth: 1)
    }

    /// Diffraction spikes: four long rays plus four short diagonals, each a thin tapered sliver
    /// of light that fades to nothing, so the lead star reads as a star, not a drawn icon.
    private static func drawSpikes(_ light: GraphicsContext, at p: CGPoint, r: CGFloat, domain: Int,
                                   s: Double, alpha: Double, breathe: Double, glow g: Double) {
        let base = r * CGFloat((7 + 3 * s) * breathe * (1 + 0.5 * g))
        let rays: [(angle: Double, length: CGFloat, width: CGFloat, a: Double)] =
            [0, 90, 180, 270].map { ($0, base, r * 0.32, alpha) } +
            [45, 135, 225, 315].map { ($0, base * 0.45, r * 0.22, alpha * 0.55) }
        for ray in rays {
            let th = ray.angle * .pi / 180
            let dir = CGPoint(x: cos(th), y: sin(th))
            let perp = CGPoint(x: -dir.y, y: dir.x)
            let tip = CGPoint(x: p.x + dir.x * ray.length, y: p.y + dir.y * ray.length)
            var path = Path()
            path.move(to: CGPoint(x: p.x + perp.x * ray.width, y: p.y + perp.y * ray.width))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: p.x - perp.x * ray.width, y: p.y - perp.y * ray.width))
            path.closeSubpath()
            light.fill(path, with: .linearGradient(Gradient(stops: [
                .init(color: coreColor(domain, richness: s, alpha: ray.a), location: 0),
                .init(color: naniteColor(domain, richness: s, alpha: ray.a * 0.35), location: 0.3),
                .init(color: .clear, location: 1)]), startPoint: p, endPoint: tip))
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

    /// Note titles under their stars — zoom-gated at rest (conservative: the resting sky stays
    /// clean), but on hover the whole ignited neighborhood becomes candidates. Placement is
    /// COLLISION-AWARE (map-app style): labels are placed greedily by priority (hovered star →
    /// highlight → busiest neighbors) and any label whose measured rect would overlap an already
    /// placed one — or the hover card — simply isn't drawn. As many names as fit, zero clutter.
    private static func drawTitles(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: StarchartOrbits, zf: CGFloat,
                                   reveal: Double, focusSet: Set<Int>) {
        let zoom = Double(model.camera.zoom)
        guard model.arrivalLabels > 0.02,
              zoom > 1.0 || model.focusIndex != nil || model.highlightIndex != nil else { return }
        let margin: CGFloat = 40

        struct Candidate {
            let i: Int
            let anchor: CGPoint
            let alpha: Double
            let priority: Double     // static per hover session, so placement never flickers
        }
        var candidates: [Candidate] = []
        let openMembers: Set<Int>? = model.systemBlend > 0.4 ? model.shownSystem.map { Set(model.members(of: $0)) } : nil
        for (i, n) in graph.nodes.enumerated() {
            if let openMembers, !openMembers.contains(i), !model.isSelected(i) { continue }
            let threshold = n.isRoot ? 1.2 : 2.0 - 0.55 * n.richness
            let g = model.glow.indices.contains(i) ? model.glow[i] : 0
            var a = max(0, min(1, (zoom - threshold) / 0.4))
            if model.isSelected(i) || model.linkDrag?.target == i || model.linkDrag?.from == i {
                a = max(a, 0.95)                           // what the user picked is always named
            } else if i == model.focusIndex || i == model.highlightIndex || focusSet.contains(i) {
                a = max(a, g * 0.92)                       // the ignited neighborhood gets named too
            }
            if !focusSet.isEmpty && !focusSet.contains(i) && !model.isSelected(i) { a *= 1 - 0.62 * model.focusBlend }
            guard a > 0.03 else { continue }
            let p = model.toScreen(sim.pos[i], size: size)
            guard p.x > -margin, p.x < size.width + margin, p.y > -margin, p.y < size.height + margin
            else { continue }
            // The root's label clears the SpinningLogo's ring, not just its (smaller) hit radius.
            let r = n.isRoot ? sunClearance(zoom: model.camera.zoom) : bodyRadius(n, zf: zf, close: model.systemBlend)
            let priority: Double = i == model.focusIndex ? 3 : (model.isSelected(i) ? 2.5 : (i == model.highlightIndex ? 2 : n.richness))
            candidates.append(Candidate(i: i, anchor: CGPoint(x: p.x, y: p.y + r + 12),
                                        alpha: a, priority: priority))
        }

        candidates.sort { $0.priority != $1.priority ? $0.priority > $1.priority : $0.i < $1.i }
        var placed: [CGRect] = []
        if let card = model.hoverCardRect(in: size) { placed.append(card) }
        for c in candidates {
            var txt = ctx.resolve(Text(graph.nodes[c.i].title).font(.system(size: 10.5, design: .serif)))
            txt.shading = .color(.white.opacity(0.62 * c.alpha * reveal * model.arrivalLabels))
            let sz = txt.measure(in: CGSize(width: 360, height: 60))
            let rect = CGRect(x: c.anchor.x - sz.width / 2, y: c.anchor.y - sz.height / 2,
                              width: sz.width, height: sz.height).insetBy(dx: -6, dy: -3)
            guard !placed.contains(where: { $0.intersects(rect) }) else { continue }
            placed.append(rect)
            ctx.draw(txt, at: c.anchor, anchor: .center)
        }
    }
}
