//
//  StarchartBodies.swift
//  Sentient OS macOS
//
//  The real bodies the Starchart's stars and planets are modelled on. Each solar system's star is
//  a real star (its colour is that star's surface temperature, its size its class: dwarf, main
//  sequence, giant, supergiant), assigned by folder in size order. Each planet is a real planet,
//  chosen by how much its note holds: the richest notes become gas giants, middling ones ice giants
//  and worlds like Earth, small ones rocky planets, and the sparsest dwarf planets. A system never
//  repeats a planet while it has others left in that tier. Assignment is stable per note (hashed
//  from its path), so a note is the same world every night.
//  Used by StarchartOrbits (assignment), SkyRenderer (colours, sizes, the surface shaders'
//  `kind`), NightSkyModel (the hover card's "modelled on" line) and StarchartBodies.metal.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import CoreGraphics

nonisolated struct RealStar: Sendable {
    enum Size: Sendable { case dwarf, main, subgiant, giant, supergiant }

    let name: String
    let kind: String             // spectral type and class, as written in a star atlas
    let temperature: Double      // effective surface temperature (K)
    let size: Size

    /// Drawn radius multiplier for the class (real ratios span 1000×; these keep it readable).
    var scale: CGFloat {
        switch size {
        case .dwarf: 0.78
        case .main: 1.0
        case .subgiant: 1.06
        case .giant: 1.16
        case .supergiant: 1.32
        }
    }

    /// Convection cells across the disc: a red supergiant shows a few huge cells, the Sun many
    /// small granules, a hot blue star an almost smooth face.
    var cells: Double {
        if temperature > 8500 { return 14 }
        switch size {
        case .supergiant: return temperature < 4500 ? 3.2 : 6
        case .giant: return 5.5
        default: return 9
        }
    }

    /// Starspots (cool, active stars), 0…1. The Sun's own level is 0.5.
    var activity: Double {
        if temperature > 7000 { return 0 }
        switch size {
        case .dwarf: return 0.9                   // flare-star red dwarfs are heavily spotted
        case .supergiant: return 0                // their mottling is giant convection cells instead
        case .giant: return 0.15
        default: return 0.5
        }
    }

    /// The star's colour: a blackbody at its temperature, chroma lifted a little so classes read
    /// apart on a dark sky (photographs of stars look this way too).
    var rgb: (r: Double, g: Double, b: Double) {
        let c = Blackbody.rgb(temperature)
        let luma = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        func lift(_ v: Double) -> Double { min(1, max(0, luma + (v - luma) * 1.75)) }
        let l = (r: lift(c.r), g: lift(c.g), b: lift(c.b))
        let m = max(l.r, l.g, l.b, 0.001)
        return (l.r / m, l.g / m, l.b / m)
    }

    /// Ordered so neighbouring folders get contrasting stars; folder index wraps round it.
    static let catalog: [RealStar] = [
        RealStar(name: "the Sun", kind: "G2 V · yellow dwarf", temperature: 5772, size: .main),
        RealStar(name: "Rigel", kind: "B8 Ia · blue supergiant", temperature: 12100, size: .supergiant),
        RealStar(name: "Betelgeuse", kind: "M1 Ia · red supergiant", temperature: 3600, size: .supergiant),
        RealStar(name: "Sirius A", kind: "A1 V · white main-sequence star", temperature: 9940, size: .main),
        RealStar(name: "Arcturus", kind: "K1.5 III · orange giant", temperature: 4286, size: .giant),
        RealStar(name: "Spica", kind: "B1 V · blue-white star", temperature: 22400, size: .main),
        RealStar(name: "Proxima Centauri", kind: "M5.5 V · red dwarf", temperature: 3042, size: .dwarf),
        RealStar(name: "Vega", kind: "A0 V · white main-sequence star", temperature: 9602, size: .main),
        RealStar(name: "Aldebaran", kind: "K5 III · orange giant", temperature: 3910, size: .giant),
        RealStar(name: "Polaris", kind: "F7 Ib · yellow supergiant", temperature: 6015, size: .supergiant),
        RealStar(name: "Antares", kind: "M1.5 Iab · red supergiant", temperature: 3570, size: .supergiant),
        RealStar(name: "Deneb", kind: "A2 Ia · white supergiant", temperature: 8525, size: .supergiant),
        RealStar(name: "Alpha Centauri B", kind: "K1 V · orange dwarf", temperature: 5260, size: .main),
        RealStar(name: "Procyon A", kind: "F5 IV · yellow-white subgiant", temperature: 6530, size: .subgiant),
    ]

    static func forDomain(_ d: Int) -> RealStar { catalog[max(d, 0) % catalog.count] }
}

nonisolated struct RealPlanet: Sendable, Equatable {
    enum Tier: Sendable { case giant, middle, rocky, dwarf }

    let name: String
    let kind: String             // what it is, for the hover card
    let shader: Int              // the surface StarchartBodies.metal paints (see planetSurface)
    let color: (r: Double, g: Double, b: Double)   // its colour seen as a point of light
    let rings: Bool
    let glows: Bool              // gives off its own light (a lava world, a hot dark giant)
    let scale: CGFloat           // drawn radius multiplier within its tier

    static func == (a: RealPlanet, b: RealPlanet) -> Bool { a.shader == b.shader }

    static let mercury = RealPlanet(name: "Mercury", kind: "rocky planet", shader: 0, color: (0.62, 0.60, 0.57), rings: false, glows: false, scale: 0.85)
    static let venus = RealPlanet(name: "Venus", kind: "rocky planet under sulphuric clouds", shader: 1, color: (0.95, 0.86, 0.62), rings: false, glows: false, scale: 1.0)
    static let earth = RealPlanet(name: "Earth", kind: "ocean world", shader: 2, color: (0.42, 0.62, 0.95), rings: false, glows: false, scale: 1.0)
    static let mars = RealPlanet(name: "Mars", kind: "rocky planet", shader: 3, color: (0.86, 0.45, 0.27), rings: false, glows: false, scale: 0.9)
    static let jupiter = RealPlanet(name: "Jupiter", kind: "gas giant", shader: 4, color: (0.90, 0.78, 0.62), rings: false, glows: false, scale: 1.15)
    static let saturn = RealPlanet(name: "Saturn", kind: "ringed gas giant", shader: 5, color: (0.93, 0.85, 0.62), rings: true, glows: false, scale: 1.0)
    static let uranus = RealPlanet(name: "Uranus", kind: "ice giant", shader: 6, color: (0.65, 0.88, 0.90), rings: false, glows: false, scale: 1.0)
    static let neptune = RealPlanet(name: "Neptune", kind: "ice giant", shader: 7, color: (0.36, 0.52, 0.98), rings: false, glows: false, scale: 1.0)
    static let pluto = RealPlanet(name: "Pluto", kind: "dwarf planet", shader: 8, color: (0.85, 0.72, 0.58), rings: false, glows: false, scale: 1.0)
    static let ceres = RealPlanet(name: "Ceres", kind: "dwarf planet", shader: 9, color: (0.58, 0.57, 0.55), rings: false, glows: false, scale: 0.9)
    static let eris = RealPlanet(name: "Eris", kind: "dwarf planet", shader: 10, color: (0.93, 0.93, 0.95), rings: false, glows: false, scale: 1.0)
    static let makemake = RealPlanet(name: "Makemake", kind: "dwarf planet", shader: 11, color: (0.86, 0.58, 0.44), rings: false, glows: false, scale: 0.95)
    static let hd189733b = RealPlanet(name: "HD 189733 b", kind: "hot Jupiter (its real colour is this deep blue)", shader: 12, color: (0.30, 0.45, 1.00), rings: false, glows: false, scale: 1.1)
    static let cancri55e = RealPlanet(name: "55 Cancri e", kind: "lava world", shader: 13, color: (1.00, 0.45, 0.20), rings: false, glows: true, scale: 0.95)
    static let kepler7b = RealPlanet(name: "Kepler-7b", kind: "puffy gas giant with bright clouds", shader: 14, color: (0.95, 0.93, 0.88), rings: false, glows: false, scale: 1.2)
    static let tres2b = RealPlanet(name: "TrES-2b", kind: "the darkest known planet", shader: 15, color: (0.75, 0.22, 0.16), rings: false, glows: true, scale: 1.05)

    static func tier(richness: Double, dwarf: Bool) -> Tier {
        if dwarf { return .dwarf }
        if richness >= 0.6 { return .giant }
        if richness >= 0.35 { return .middle }
        return .rocky
    }

    static func choices(_ tier: Tier) -> [RealPlanet] {
        switch tier {
        case .giant: [jupiter, saturn, hd189733b, kepler7b, tres2b]
        case .middle: [neptune, uranus, earth, cancri55e]
        case .rocky: [mars, venus, mercury, earth]
        case .dwarf: [pluto, ceres, eris, makemake]
        }
    }

    /// The planet for a note: its tier's list, starting at a stable per-note offset, skipping
    /// worlds this system already has (repeats only once the tier runs out).
    static func pick(richness: Double, dwarf: Bool, seed: Double, taken: inout [RealPlanet]) -> RealPlanet {
        let list = choices(tier(richness: richness, dwarf: dwarf))
        let start = Int((seed.truncatingRemainder(dividingBy: 1) + 1) * 997) % list.count
        for k in 0..<list.count {
            let p = list[(start + k) % list.count]
            if !taken.contains(p) { taken.append(p); return p }
        }
        return list[start]
    }
}

/// Blackbody colour (Tanner Helland's fit), linear 0…1 per channel.
nonisolated enum Blackbody {
    static func rgb(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let t = min(max(kelvin, 1000), 40000) / 100
        let r = t <= 66 ? 1 : min(1, max(0, 1.29293618606 * pow(t - 60, -0.1332047592)))
        let g = t <= 66 ? min(1, max(0, 0.39008157876 * log(t) - 0.63184144378))
                        : min(1, max(0, 1.12989086089 * pow(t - 60, -0.0755148492)))
        let b = t >= 66 ? 1 : (t <= 19 ? 0 : min(1, max(0, 0.54320678911 * log(t - 10) - 1.19625408914)))
        return (r, g, b)
    }
}
