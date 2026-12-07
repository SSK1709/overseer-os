//
//  StarchartSpace.metal
//  Sentient OS macOS
//
//  The Starchart's backdrop, rendered per pixel: deep indigo space with faint violet nebulae and
//  a procedural starfield, and at its centre the black hole as a swirling vortex. The accretion
//  disk is seen nearly face-on, so it reads as a slightly tilted ellipse: bright cream and orange
//  near the shadow (blue-white on the side turning toward us), purple further out, fading to
//  indigo at the rim, built from layered, terraced cloud bands lit from the centre. The shadow is
//  a black disc with a thin bright rim; on the near side the disk's clouds pass in front of it.
//  Every note in the Starchart lives inside this disk (NightSkyModel projects its world plane
//  with the same tilt, so the nodes and the clouds share one geometry).
//
//  Used from NightSkyView as a SwiftUI .colorEffect (ShaderLibrary.starchartSpace).
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace starchart {

float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

/// Value noise, periodic in x with `period` cells (so polar noise has no seam at ±π).
float pnoise(float2 p, float period) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float x0 = i.x - period * floor(i.x / period);
    float x1 = x0 + 1.0; x1 -= period * floor(x1 / period);
    float a = hash12(float2(x0, i.y)), b = hash12(float2(x1, i.y));
    float c = hash12(float2(x0, i.y + 1.0)), d = hash12(float2(x1, i.y + 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

/// Seamless polar fbm: x is the angle in turns (0…1), y runs along the radius.
float pfbm(float2 p, float period, int octaves) {
    float s = 0.0, a = 0.5, norm = 0.0;
    float2 q = float2(p.x * period, p.y);
    for (int i = 0; i < octaves; i++) {
        s += a * pnoise(q, period);
        norm += a;
        q = q * 2.0 + float2(0.0, 13.7);
        period *= 2.0;
        a *= 0.5;
    }
    return s / norm;
}

float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i), b = hash12(i + float2(1, 0));
    float c = hash12(i + float2(0, 1)), d = hash12(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(float2 p, int octaves) {
    float s = 0.0, a = 0.5;
    const float2x2 m = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6));
    for (int i = 0; i < octaves; i++) {
        s += a * vnoise(p);
        p = m * p + 17.0;
        a *= 0.5;
    }
    return s;
}

/// Star colour from warm (≈3800 K) through white to cool (≈12000 K): a cheap stand-in for a
/// blackbody fit (no pow/log per star).
float3 starColor(float h) {
    const float3 warm = float3(1.00, 0.70, 0.42);
    const float3 white = float3(1.00, 0.96, 0.92);
    const float3 cool = float3(0.74, 0.82, 1.00);
    return h < 0.5 ? mix(warm, white, h * 2.0) : mix(white, cool, h * 2.0 - 1.0);
}

// MARK: Deep space (indigo, violet nebulae, stars)

float3 nebula(float2 p) {
    float2 q = p * 0.0014;
    float2 w = float2(fbm(q, 3), fbm(q + float2(5.2, 1.3), 3));
    float n1 = fbm(q + 1.8 * w, 4);
    float n2 = fbm(q * 1.7 + 2.3 * w + 9.1, 3);
    float dust = smoothstep(0.45, 0.75, fbm(q * 2.6 + 1.3 * w + 3.3, 4));
    float a = smoothstep(0.35, 0.85, n1);
    float b = smoothstep(0.45, 0.90, n2);
    float3 violet = float3(0.30, 0.12, 0.48);
    float3 magenta = float3(0.42, 0.10, 0.36);
    float3 blue = float3(0.10, 0.14, 0.42);
    float3 c = violet * a * a * 0.5 + blue * b * b * 0.45 + magenta * a * b * 0.35;
    return c * (1.0 - 0.8 * dust) * 0.42;
}

/// One star per occupied cell, placed away from the cell's edges so only the pixel's own cell
/// needs evaluating (a 3×3 neighbourhood cost nine times as much for the same picture).
float3 starLayer(float2 p, float cell, float density, float bright, float sigmaMin, float sigmaMax) {
    float2 cid = floor(p / cell);
    if (hash12(cid + 7.31) > density) return float3(0.0);
    float2 sp = (cid + 0.25 + 0.5 * hash22(cid)) * cell;
    float2 dv = p - sp;
    float d2 = dot(dv, dv);
    float m = hash12(cid + 3.7);
    float m2 = m * m;
    float lum = bright * (m2 * m2 * m2 + 0.06);
    float sigma = mix(sigmaMin, sigmaMax, m2);
    float psf = exp(-d2 / (2.0 * sigma * sigma)) + 0.015 * exp(-sqrt(d2) / (sigma * 5.0));
    return starColor(hash12(cid + 1.9)) * lum * psf;
}

/// The nebula is baked once into a small texture (starchartNebula below, NightSkyView's
/// StarchartNebula): it is so low-frequency that sampling it costs a fetch instead of ~11 noise
/// evaluations per pixel. Stored ×4 for precision in an 8-bit image.
float3 sampleNebula(texture2d<half> tex, float4 rect, float2 p) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 uv = (p - rect.xy) / rect.zw;
    return float3(tex.sample(s, uv).rgb) * 0.25;
}

float3 sky(float2 p, float2 pan, texture2d<half> nebulaTex, float4 nebulaRect) {
    float3 c = float3(0.018, 0.012, 0.050);                     // deep indigo
    c += sampleNebula(nebulaTex, nebulaRect, p + pan * 0.05);
    c += starLayer(p + pan * 0.03, 9.0, 0.30, 0.50, 0.35, 0.60);
    c += starLayer(p + pan * 0.07, 23.0, 0.45, 0.85, 0.45, 0.90);
    c += starLayer(p + pan * 0.14, 70.0, 0.55, 2.00, 0.55, 1.20);
    return c;
}

// MARK: The vortex

/// Cloud density at disk-plane radius `rn` (in shadow radii, log-spaced) and angle `ang`.
/// Two spiral layers turning at different rates give the swirl its depth; terracing the
/// result into soft steps gives the layered, stacked-cloud look.
float clouds(float rn, float ang, float time) {
    float lr = log(rn);
    float turn = ang / (2.0 * M_PI_F);
    // Trailing log-spiral arms: constant phase along θ + k·ln r. The pattern turns rigidly (no
    // winding up over time) and drifts slowly inward along ln r.
    float a1 = turn + 0.42 * lr - time * 0.035;
    float a2 = turn + 0.70 * lr - time * 0.052 + 0.37;
    float inflow = time * 0.05;
    float n1 = pfbm(float2(a1, lr * 3.2 + inflow), 6.0, 4);
    float n2 = pfbm(float2(a2, lr * 5.5 + inflow * 1.6 + 7.0), 9.0, 3);
    float d = 0.62 * n1 + 0.38 * n2;
    // Terraces: soft steps, so the clouds read as stacked bands with lit edges.
    float steps = 5.0;
    float s = d * steps;
    float terr = (floor(s) + smoothstep(0.25, 0.75, fract(s))) / steps;
    return mix(d, terr, 0.55);
}

/// Colour of the disk's light at radius `rn` (shadow radii); `side` is +1 on the side turning
/// toward the viewer (right), -1 on the other.
float3 vortexColor(float rn, float side, float outer) {
    float x = clamp((rn - 1.0) / (outer - 1.0), 0.0, 1.0);    // 0 at the shadow, 1 at the rim
    float3 cream = float3(1.00, 0.93, 0.80);
    float3 orange = float3(1.00, 0.60, 0.30);
    float3 magenta = float3(0.78, 0.30, 0.62);
    float3 purple = float3(0.44, 0.22, 0.74);
    float3 indigo = float3(0.13, 0.08, 0.32);
    float3 c;
    if (x < 0.08) c = mix(cream, orange, x / 0.08);
    else if (x < 0.22) c = mix(orange, magenta, (x - 0.08) / 0.14);
    else if (x < 0.5) c = mix(magenta, purple, (x - 0.22) / 0.28);
    else c = mix(purple, indigo, (x - 0.5) / 0.5);
    // The approaching side's inner rim runs blue-white / lavender.
    float blue = max(side, 0.0) * (1.0 - smoothstep(0.0, 0.22, x));
    return mix(c, float3(0.80, 0.82, 1.00), 0.7 * blue);
}

/// Premultiplied disk light and coverage at a disk-plane point (offset from the hole in shadow
/// radii, already un-tilted).
float4 vortex(float2 d, float time, float outer, float energy) {
    float rn = length(d);
    if (rn < 0.9 || rn > outer * 1.08) return float4(0.0);
    float ang = atan2(d.y, d.x);
    float side = d.x / max(rn, 1e-3);
    float c = clouds(rn, ang, time);
    // Light from the centre: inner edges of each cloud band catch it (a sample a little nearer
    // the hole that is less dense means this point is a lit edge).
    float inner = clouds(rn * 0.965, ang, time);
    float lit = clamp((c - inner) * 6.0 + 0.5, 0.0, 1.0);

    float x = clamp((rn - 1.0) / (outer - 1.0), 0.0, 1.0);
    // Brightness: very hot just outside the shadow, falling off through the purple body.
    float glow = 0.16 + 2.4 * exp(-x * 7.0) + 0.75 * exp(-x * 2.2);
    float density = smoothstep(0.22, 0.72, c);
    float body = (0.35 + 0.65 * density) * (0.75 + 0.5 * lit);
    float fadeIn = smoothstep(0.98, 1.12, rn);
    float fadeOut = 1.0 - smoothstep(0.66, 1.0, x) * (1.0 - 0.5 * density);
    float edge = 1.0 - smoothstep(0.9, 1.08, rn / outer);
    float alpha = clamp(fadeIn * fadeOut * edge * (0.25 + 0.75 * density), 0.0, 0.96);
    float3 light = vortexColor(rn, side, outer) * glow * body * energy;
    return float4(light * alpha, alpha);
}

} // namespace starchart

using namespace starchart;

/// Bakes the nebula: pixel `position` of the bake covers point `origin + position * scale`.
[[ stitchable ]] half4 starchartNebula(float2 position, half4 color, float2 origin, float scale) {
    return half4(half3(clamp(nebula(origin + position * scale) * 4.0, 0.0, 1.0)), 1.0h);
}

/// position: this pixel (points) · time: the disk's clock (seconds, faster while Sidekick works) ·
/// hole: singularity centre (points) · shadowR: shadow radius (points) · outerR: the disk's outer
/// radius in its own plane (points) · pan: camera pan (points, for parallax) · roll: the disk's
/// on-screen tilt (rad) · squash: minor/major axis ratio of the disk ellipse · energy, halo,
/// haloStrength: the presence signal (Overseer/OverseerPresence.swift) · veil: 0…1 dims the
/// vortex while a solar system is open, so its planets stay readable · beat: 0…1, the hole's
/// heartbeat while Sidekick waits for the user · waves: two rings of light travelling out from the
/// shadow (radius in shadow radii, strength; radius < 0 = off) in waveColor (finish, fail, waiting) ·
/// nebulaTex, nebulaRect: the baked nebula and the points it covers (origin xy, size zw).
[[ stitchable ]] half4 starchartSpace(float2 position, half4 color, float time, float2 hole,
                                      float shadowR, float outerR, float2 pan, float roll, float squash,
                                      float energy, float3 halo, float haloStrength, float veil,
                                      float beat, float4 waves, float3 waveColor,
                                      texture2d<half> nebulaTex, float4 nebulaRect) {
    energy *= 1.0 + 0.35 * beat;
    float2 o = position - hole;
    float rpx = max(length(o), 1e-3);

    // Weak lensing of the background near the hole: the image sits a little outside its source.
    float srcR = max(rpx - shadowR * shadowR * 0.9 / rpx, 0.0);
    float3 col = rpx < shadowR * 0.965 ? float3(0.0)          // inside the shadow: never seen
                                       : sky(hole + o / rpx * srcR, pan, nebulaTex, nebulaRect);

    // Into the disk plane: undo the on-screen roll, then the tilt's foreshortening.
    float cr = cos(roll), sr = sin(roll);
    float2 u = float2(cr * o.x + sr * o.y, -sr * o.x + cr * o.y);
    float2 d = float2(u.x, u.y / squash) / shadowR;
    float outer = max(outerR / shadowR, 2.0);
    float4 disk = vortex(d, time, outer, energy);
    disk *= (1.0 - 0.55 * veil);

    // The shadow: a black disc with a thin photon rim, brighter on the approaching side.
    float rs = rpx / shadowR;
    float shadow = 1.0 - smoothstep(0.97, 1.0, rs);
    float sideScreen = u.x / rpx;
    float rq = (rs - 1.015) / 0.028;
    float rim = exp(-rq * rq) * (0.55 + 0.45 * max(sideScreen, 0.0));
    float3 rimColor = mix(float3(1.0, 0.82, 0.62), float3(0.85, 0.88, 1.0), max(sideScreen, 0.0));

    // Behind the shadow the disk is hidden; on the near (lower) side its clouds pass in front,
    // mostly on the left, so a little cloud overlaps the shadow's lower-left edge.
    col = col * (1.0 - disk.a) + disk.rgb;                     // the disk over the sky
    col *= 1.0 - shadow;
    float front = 0.0;
    if (shadow > 0.0 && u.y > 0.0) {
        // The near side has thickness: sample the clouds a little further out so wisps reach
        // across the shadow's edge.
        float near = smoothstep(0.05, 0.6, u.y / rpx);
        float leftBias = smoothstep(0.35, -0.55, sideScreen);
        float4 wisp = vortex(d * 1.22, time, outer, energy) * (1.0 - 0.55 * veil);
        front = clamp(near * leftBias * smoothstep(0.3, 0.8, wisp.a) * smoothstep(0.55, 0.9, rs), 0.0, 0.9);
        col += shadow * front * wisp.rgb / max(wisp.a, 1e-3) * 0.8;
    }
    rimColor = mix(rimColor, halo, clamp(haloStrength * 1.4, 0.0, 0.8));
    col += rimColor * rim * (1.6 + 2.2 * beat) * energy * (1.0 - front * 0.6) * (1.0 - 0.4 * veil);

    // Soft inner bloom just outside the shadow.
    float bloom = exp(-max(rs - 1.0, 0.0) * 2.2) * (1.0 - shadow);
    col += float3(1.0, 0.72, 0.48) * 0.10 * bloom * energy * (1.0 - 0.5 * veil);

    // The presence halo: a ring of coloured light just outside the shadow, never inside it.
    float outside = smoothstep(0.92, 1.08, rs);
    float hq = (rs - 1.25) / 0.5;
    float haloRing = exp(-hq * hq);
    float haloWide = exp(-max(rs - 1.0, 0.0) / 1.6);
    if (haloStrength > 0.001) {
        col += halo * haloStrength * outside * (0.6 * haloRing + 0.1 * haloWide);
    }

    // Filmic exposure on luminance (keeps the colour instead of clipping it to white).
    float lum = max(dot(col, float3(0.2126, 0.7152, 0.0722)), 1e-5);
    float mapped = 1.0 - exp(-lum * 1.5);
    col = col * (mapped / lum);
    col = mix(col, float3(mapped), smoothstep(0.75, 1.0, mapped) * 0.5);
    col = min(col, float3(1.0));

    // The halo also recolours the hot inner disk after exposure: the region next to the shadow is
    // near white, so added light alone would not show the state's colour there.
    if (haloStrength > 0.001) {
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        float hl = max(dot(halo, float3(0.2126, 0.7152, 0.0722)), 0.05);
        float3 tinted = min(halo * (l / hl) * 1.05, float3(1.0));
        float amount = clamp(haloStrength * 1.9 * outside * (0.75 * haloRing + 0.45 * haloWide), 0.0, 0.85);
        col = mix(col, tinted, amount);
    }

    // Rings of light emanating from the centre across the disk (in its plane, so they follow its tilt).
    float rn = length(d);
    for (int k = 0; k < 2; k++) {
        float wr = k == 0 ? waves.x : waves.z;
        float ws = k == 0 ? waves.y : waves.w;
        if (wr < 0.0 || ws <= 0.001) continue;
        float width = 0.16 + 0.07 * wr;
        float wq = (rn - wr) / width;
        float ring = exp(-wq * wq);
        float trail = smoothstep(wr, wr * 0.55, rn) * step(1.0, rn) * 0.18;
        float k2 = clamp(ws * (ring + trail), 0.0, 0.92) * (1.0 - shadow);
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = mix(col, min(waveColor * (0.55 + 0.7 * l), float3(1.0)), k2);    // recolour, so it shows on the hot disk too
        col += waveColor * 0.25 * k2;
    }
    col = min(col, float3(1.0));
    return half4(half3(col), 1.0h);
}
