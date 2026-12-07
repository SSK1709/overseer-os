//
//  SkyRenderer.swift
//  Sentient OS macOS
//
//  All Canvas drawing for the Night Sky, painter's order: parallax stardust → constellation
//  watermark labels → the center breath → threads (resting, then ignited) → photon pulses →
//  stars (halo/core/ring; the root sun wears the one rotating magic-gradient ring on screen) →
//  note titles (semantic zoom). Stateless: reads NightSkyModel each frame.
//
//  Performance rules inherited from Orb.swift: no per-frame blur filters — every glow here is a
//  layered radial gradient; resting threads batch into two stroked Paths.
//

import SwiftUI

struct SkyRenderer {

    /// Ten desaturated constellation hues (assigned biggest-domain-first, wrapping if needed).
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
        guard let graph = model.graph, let sim = model.sim else { return }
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

        // Space and the singularity are rendered per pixel by OverseerSpace.metal underneath.
        drawConstellationLabels(ctx, size: size, model: model, graph: graph, sim: sim,
                                reveal: threadReveal, dim: 1 - 0.5 * model.focusBlend)
        drawBreath(ctx, size: size, model: model, t: t, reveal: threadReveal)
        drawThreads(ctx, size: size, model: model, graph: graph, sim: sim,
                    reveal: threadReveal, focusSet: focusSet, zf: zf)
        drawPulses(ctx, size: size, model: model, graph: graph, sim: sim, t: t, reveal: threadReveal)
        drawStars(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf,
                  starReveal: starReveal, focusSet: focusSet)
        drawCommandLayer(ctx, size: size, model: model, graph: graph, sim: sim, t: t, zf: zf)
        drawTitles(ctx, size: size, model: model, graph: graph, sim: sim, zf: zf,
                   reveal: starReveal, focusSet: focusSet)
    }

    /// The command surface: a slowly turning ring around each selected star, and the thread being
    /// drawn while the user ⌥-drags from one star toward another.
    private static func drawCommandLayer(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                         graph: SkyGraph, sim: SkySimulation, t: TimeInterval, zf: CGFloat) {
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

    /// The singularity's shadow radius on screen (OverseerSpace.metal renders the hole around it).
    static func horizonRadius(_ zf: CGFloat) -> CGFloat { 34 * zf }

    /// How far (screen px) labels and hit-testing keep clear of the singularity's center.
    private static func sunClearance(_ zf: CGFloat) -> CGFloat { horizonRadius(zf) * 2.2 }

    /// Threads into the singularity run to the shadow's edge and fade out over this distance
    /// from the center, so they sink into the disk's light instead of stopping short.
    private static func threadFadeStart(_ zf: CGFloat) -> CGFloat { horizonRadius(zf) * 3.2 }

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
                                    graph: SkyGraph, sim: SkySimulation,
                                    reveal: Double, focusSet: Set<Int>, zf: CGFloat) {
        guard reveal > 0.01 else { return }
        let dim = 1 - 0.55 * model.focusBlend
        let root = graph.rootIndex
        let horizon = horizonRadius(zf)
        let fadeLength = threadFadeStart(zf) - horizon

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
        var same = Path()
        var cross = Path()
        for e in graph.edges {
            guard let (a, b, sinks) = endpoints(e) else { continue }
            if sinks {
                let c = Color.white.opacity((e.sameDomain ? 0.075 : 0.05) * reveal * dim)
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: sinkingShading(from: a, to: b, outerColor: c, innerColor: c,
                                                   fadeLength: fadeLength), lineWidth: 0.8)
            } else if e.sameDomain { same.move(to: a); same.addLine(to: b) }
            else { cross.move(to: a); cross.addLine(to: b) }
        }
        ctx.stroke(same, with: .color(.white.opacity(0.075 * reveal * dim)), lineWidth: 0.8)
        ctx.stroke(cross, with: .color(.white.opacity(0.05 * reveal * dim)), lineWidth: 0.8)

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

    // MARK: Photon pulses (one synapse firing at a time)

    private static func drawPulses(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: SkySimulation, t: TimeInterval, reveal: Double) {
        for pulse in model.pulses {
            guard graph.edges.indices.contains(pulse.edge) else { continue }
            let e = graph.edges[pulse.edge]
            let progress = max(0, min(1, (t - pulse.start) / pulse.duration))
            var envelope = sin(.pi * progress) * reveal
            let a = model.toScreen(sim.pos[e.a], size: size)
            let b = model.toScreen(sim.pos[e.b], size: size)
            let head = CGPoint(x: a.x + (b.x - a.x) * progress, y: a.y + (b.y - a.y) * progress)
            if let root = graph.rootIndex, e.a == root || e.b == root {
                // A pulse into (or out of) the singularity dissolves inside the disk.
                let zf = CGFloat(pow(Double(model.camera.zoom), 0.62))
                let hole = model.toScreen(sim.pos[root], size: size)
                let d = (head - hole).length
                let h = horizonRadius(zf)
                envelope *= Double(max(0, min(1, (d - h) / (threadFadeStart(zf) - h))))
            }
            guard envelope > 0.01 else { continue }
            let tailP = max(0, progress - 0.13)
            let tail = CGPoint(x: a.x + (b.x - a.x) * tailP, y: a.y + (b.y - a.y) * tailP)
            var trail = Path()
            trail.move(to: tail)
            trail.addLine(to: head)
            ctx.stroke(trail,
                       with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.55 * envelope)]),
                                             startPoint: tail, endPoint: head),
                       lineWidth: 1.2)
            let r = 4.5 * max(model.camera.zoom, 0.6)
            ctx.fill(Path(ellipseIn: CGRect(x: head.x - r, y: head.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [.white.opacity(0.9 * envelope), .clear]),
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

    private static func drawStars(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                  graph: SkyGraph, sim: SkySimulation, t: TimeInterval, zf: CGFloat,
                                  starReveal: Double, focusSet: Set<Int>) {
        let margin: CGFloat = 80
        // Each constellation's richest note is its lead star, drawn with diffraction spikes.
        var leaders: [Int: Int] = [:]                  // domain → node index
        for (i, n) in graph.nodes.enumerated() where !n.isRoot && n.domain >= 0 {
            if let j = leaders[n.domain], graph.nodes[j].richness >= n.richness { continue }
            leaders[n.domain] = i
        }
        let leaderSet = Set(leaders.values)
        for (i, n) in graph.nodes.enumerated() {
            let p = model.toScreen(sim.pos[i], size: size)
            guard p.x > -margin, p.x < size.width + margin, p.y > -margin, p.y < size.height + margin
            else { continue }

            let g = model.glow.indices.contains(i) ? model.glow[i] : 0
            let dim = (focusSet.isEmpty || focusSet.contains(i)) ? 1.0 : 1.0 - 0.62 * model.focusBlend
            let twinkle = 0.94 + 0.06 * sin(t * n.twinkleSpeed + n.twinklePhase)
            let bright = twinkle * dim * starReveal
            let r = starRadius(n, zf: zf)

            if n.isRoot { continue }      // the singularity is rendered by OverseerSpace.metal

            let s = presence(n)
            let boost = leaderSet.contains(i) ? 1.0 : 1.5   // every node but the lead stars, +50%

            // Nanites read as points of light, not shapes: a Gaussian-like bloom in the
            // constellation hue around a white-hot core. Additive blending, so overlapping light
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
        }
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

    /// Constellation names as star-atlas watermarks under the graph (fade out as you zoom in).
    private static func drawConstellationLabels(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                                graph: SkyGraph, sim: SkySimulation,
                                                reveal: Double, dim: Double) {
        let zoom = model.camera.zoom
        let labelA = max(0, min(1, (1.9 - Double(zoom)) / 0.9)) * reveal * dim
        guard labelA > 0.02, !graph.domains.isEmpty else { return }

        var sums = [CGPoint](repeating: .zero, count: graph.domains.count)
        var counts = [Int](repeating: 0, count: graph.domains.count)
        for (i, n) in graph.nodes.enumerated() where n.domain >= 0 {
            sums[n.domain] += sim.pos[i]
            counts[n.domain] += 1
        }
        for (d, name) in graph.domains.enumerated() where counts[d] > 0 {
            let centroid = model.toScreen(sums[d] * (1 / CGFloat(counts[d])), size: size)
            var txt = ctx.resolve(Text(name.uppercased())
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .tracking(3.5))
            txt.shading = .color(.white.opacity(0.20 * labelA))
            ctx.draw(txt, at: centroid, anchor: .center)
        }
    }

    /// Note titles under their stars — zoom-gated at rest (conservative: the resting sky stays
    /// clean), but on hover the whole ignited neighborhood becomes candidates. Placement is
    /// COLLISION-AWARE (map-app style): labels are placed greedily by priority (hovered star →
    /// highlight → busiest neighbors) and any label whose measured rect would overlap an already
    /// placed one — or the hover card — simply isn't drawn. As many names as fit, zero clutter.
    private static func drawTitles(_ ctx: GraphicsContext, size: CGSize, model: NightSkyModel,
                                   graph: SkyGraph, sim: SkySimulation, zf: CGFloat,
                                   reveal: Double, focusSet: Set<Int>) {
        let zoom = Double(model.camera.zoom)
        guard zoom > 1.0 || model.focusIndex != nil || model.highlightIndex != nil else { return }
        let margin: CGFloat = 40

        struct Candidate {
            let i: Int
            let anchor: CGPoint
            let alpha: Double
            let priority: Double     // static per hover session, so placement never flickers
        }
        var candidates: [Candidate] = []
        for (i, n) in graph.nodes.enumerated() {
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
            let r = n.isRoot ? sunClearance(zf) : starRadius(n, zf: zf)
            let priority: Double = i == model.focusIndex ? 3 : (model.isSelected(i) ? 2.5 : (i == model.highlightIndex ? 2 : n.richness))
            candidates.append(Candidate(i: i, anchor: CGPoint(x: p.x, y: p.y + r + 12),
                                        alpha: a, priority: priority))
        }

        candidates.sort { $0.priority != $1.priority ? $0.priority > $1.priority : $0.i < $1.i }
        var placed: [CGRect] = []
        if let card = model.hoverCardRect(in: size) { placed.append(card) }
        for c in candidates {
            var txt = ctx.resolve(Text(graph.nodes[c.i].title).font(.system(size: 10.5, design: .serif)))
            txt.shading = .color(.white.opacity(0.62 * c.alpha * reveal))
            let sz = txt.measure(in: CGSize(width: 360, height: 60))
            let rect = CGRect(x: c.anchor.x - sz.width / 2, y: c.anchor.y - sz.height / 2,
                              width: sz.width, height: sz.height).insetBy(dx: -6, dy: -3)
            guard !placed.contains(where: { $0.intersects(rect) }) else { continue }
            placed.append(rect)
            ctx.draw(txt, at: c.anchor, anchor: .center)
        }
    }
}
