//
//  StarchartNebula.swift
//  Sentient OS macOS
//
//  The Starchart's nebula, baked once. It is so low-frequency that rendering it per pixel every
//  frame (about 17 noise evaluations) was the single largest cost of the backdrop; baked at an
//  eighth of a point per pixel and sampled with linear filtering it looks the same for the cost
//  of one texture fetch. StarchartSpace.metal's starchartNebula does the baking, so there is one
//  definition of the nebula.
//  Used by NightSkyView (passed to starchartSpace as nebulaTex / nebulaRect).
//

import SwiftUI

@MainActor
enum StarchartNebula {
    /// The points the bake covers (origin, size): any window up to 5K, plus parallax.
    static let rect = CGRect(x: -1024, y: -1024, width: 6144, height: 4096)
    static let pointsPerPixel: CGFloat = 8

    /// Baked on first use (a few milliseconds on the GPU).
    static let image: Image = {
        let w = rect.width / pointsPerPixel, h = rect.height / pointsPerPixel
        let bake = Rectangle().fill(.black)
            .colorEffect(ShaderLibrary.starchartNebula(.float2(rect.minX, rect.minY), .float(pointsPerPixel)))
            .frame(width: w, height: h)
        let renderer = ImageRenderer(content: bake)
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return Image(systemName: "circle") }
        return Image(decorative: cg, scale: 1)
    }()

    static var argument: Shader.Argument { .image(image) }
    static var rectArgument: Shader.Argument {
        .float4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height))
    }
}
