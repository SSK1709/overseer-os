//
//  StarchartWarmup.swift
//  Sentient OS macOS
//
//  First-use costs taken ahead of time, so they don't land mid-animation. The first time a
//  stitchable shader draws, it is compiled into a GPU pipeline; the first time a font is drawn, it
//  is loaded. In the Starchart both happened during the first zoom into a solar system (the planet
//  and star faces and the serif note titles appear then), which dropped frames. This compiles the
//  three Starchart shaders and loads the two fonts while the Knowledge window mounts, off the
//  animation. Safe to call more than once.
//  Called from NightSkyView (with the sound preload). Shaders: StarchartSpace.metal,
//  StarchartBodies.metal.
//

import SwiftUI
import AppKit

@MainActor
enum StarchartWarmup {
    private static var started = false

    static func run() {
        guard !started else { return }
        started = true

        // Fonts: the note titles (serif) and the solar-system names (monospaced).
        let serif = NSFont.systemFont(ofSize: 10.5).fontDescriptor.withDesign(.serif)
            .flatMap { NSFont(descriptor: $0, size: 10.5) }
        let mono = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        for font in [serif, mono].compactMap({ $0 }) {
            _ = NSAttributedString(string: "Agy Starchart 0123", attributes: [.font: font]).size()
        }

        // Shaders: compile each pipeline now with stand-in arguments of the right types.
        let f: Shader.Argument = .float(0)
        let planet = ShaderLibrary.planetSurface(.float4(0, 0, 1, 0), .float2(1, 0), f, f, f, f, .float(1))
        let star = ShaderLibrary.starSurface(.float4(0, 0, 1, 0), .float3(1, 1, 1), f, f, f, f, .float(1))
        let space = ShaderLibrary.starchartSpace(
            f, .float2(0, 0), .float(1), .float(2), .float2(0, 0), f, .float(0.78), .float(1),
            .float3(0, 0, 0), f, f, f, .float4(-1, 0, -1, 0), .float3(0, 0, 0),
            StarchartNebula.argument, StarchartNebula.rectArgument)
        Task(priority: .utility) {
            try? await planet.compile(as: .shapeStyle)
            try? await star.compile(as: .shapeStyle)
            try? await space.compile(as: .colorEffect)
        }
    }
}
