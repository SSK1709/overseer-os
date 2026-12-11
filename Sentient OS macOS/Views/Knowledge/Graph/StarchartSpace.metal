//
//  StarchartSpace.metal
//  Sentient OS macOS
//
//  The Starchart's backdrop, rendered per pixel: deep space with faint nebulae and a procedural
//  starfield, and at its centre a light: a blinding white point inside a warm orange glow, fine
//  rays of light fanning out from it in every direction, and a long horizontal streak across it,
//  the way a lens catches a light that bright. It breathes a little, its rays shimmer, and it
//  burns brighter while Sidekick works. (Sentient OS has a black hole here; the fork replaced it.)
//  The notes still live in a tilted plane round it (NightSkyModel projects that plane), and the
//  presence waves travel out through it.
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

/// tint: the time of day (NightSkyView's SkyHour): warmer in the evening, cooler late at night.
/// It colours the indigo and the nebulae only, never the stars.
float3 sky(float2 p, float2 pan, texture2d<half> nebulaTex, float4 nebulaRect, float3 tint) {
    float3 c = float3(0.018, 0.012, 0.050) * tint;              // deep indigo
    c += sampleNebula(nebulaTex, nebulaRect, p + pan * 0.05) * tint;
    c += starLayer(p + pan * 0.03, 9.0, 0.30, 0.50, 0.35, 0.60);
    c += starLayer(p + pan * 0.07, 23.0, 0.45, 0.85, 0.45, 0.90);
    c += starLayer(p + pan * 0.14, 70.0, 0.55, 2.00, 0.55, 1.20);
    return c;
}

// MARK: The light at the centre
//
// Units are points unless named. `scale` is the light's size (StarchartGeometry.shadowRadius × zoom).

float sq(float x) { return x * x; }

/// A fan of fine rays out of the centre: `count` sectors round the circle, each holding one ray at
/// its own angle, length, strength and shimmer. Thin near the centre, widening a little outward.
float rayFan(float2 o, float rpx, float scale, float time, float count, float salt, float width, float reach) {
    float ang = atan2(o.y, o.x);
    float cell = floor((ang / 6.2831853 + 0.5) * count);
    float sum = 0.0;
    for (int k = -1; k <= 1; k++) {
        float c = cell + float(k);
        float cw = c - count * floor(c / count);
        float h1 = hash12(float2(cw, salt)), h2 = hash12(float2(cw, salt + 7.3)), h3 = hash12(float2(cw, salt + 3.1));
        float rayA = (c + 0.15 + 0.7 * h1) / count * 6.2831853 - 3.1415927;
        float d = ang - rayA;
        d -= 6.2831853 * round(d / 6.2831853);
        if (cos(d) <= 0.0) continue;
        float perp = rpx * abs(sin(d));
        float w = width * (1.0 + rpx / (scale * 5.0));
        float len = reach * scale * (0.3 + 0.7 * h2 * h2);
        // Each ray brightens and fades on its own slow cycle, sometimes nearly vanishing.
        float shimmer = sq(0.5 + 0.5 * sin(time * (0.22 + 0.45 * h3) + h1 * 31.0)) * 0.92 + 0.08;
        sum += exp(-sq(perp / w)) * exp(-rpx / len) * (0.25 + 0.75 * h3) * shimmer;
    }
    return sum;
}

/// The light, before exposure: core, glow, rays and the horizontal streak.
float3 centreLight(float2 o, float scale, float time, float beat) {
    float rpx = max(length(o), 1e-3);
    float rs = rpx / scale;
    float breathe = 0.93 + 0.05 * sin(time * 0.9) + 0.02 * sin(time * 3.7 + 1.3);
    float3 white = float3(1.0, 0.97, 0.9);
    float3 hot = float3(1.0, 0.8, 0.52);
    float3 warm = float3(1.0, 0.5, 0.17);
    float3 c = white * exp(-sq(rs / 0.1)) * 7.0              // the point itself, blinding
             + hot * exp(-rs / 0.28) * 2.2                   // its hot inner glow
             + warm * (0.7 / (1.0 + sq(rs / 0.75)))          // the broad orange glow
             + warm * exp(-rs / 3.2) * 0.07;                 // light scattered far out
    // The aura: a soft, round bloom of gold light round the centre, swelling with the heartbeat.
    float aura = 1.0 + 0.35 * beat;
    c += float3(1.0, 0.72, 0.38) * exp(-sq(rs / (1.15 * aura))) * 0.55
       + float3(1.0, 0.86, 0.64) * exp(-sq(rs / (0.5 * aura))) * 0.6;
    // A few fine rays, and fewer broader, softer ones, each fading in and out.
    float fine = rayFan(o, rpx, scale, time, 16.0, 1.7, 0.6, 5.5);
    float broad = rayFan(o, rpx, scale, time * 0.6, 6.0, 9.1, 2.2, 3.0);
    c += float3(1.0, 0.88, 0.7) * (fine * 0.5 + broad * 0.2) * smoothstep(0.04, 0.3, rs);
    // The horizontal streak: a hairline and a soft band, long and warm.
    float streak = exp(-sq(o.y / (scale * 0.028))) * exp(-abs(o.x) / (scale * 4.5)) * 0.9
                 + exp(-sq(o.y / (scale * 0.11))) * exp(-abs(o.x) / (scale * 2.2)) * 0.22;
    c += float3(1.0, 0.8, 0.58) * streak;
    // The heartbeat: the whole light flares on each beat.
    return c * breathe * (1.0 + 1.6 * beat);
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
/// heartbeat while Sidekick thinks, works or waits for the user · waves: two rings of light travelling out from the
/// shadow (radius in shadow radii, strength; radius < 0 = off) in waveColor (finish, fail, waiting) ·
/// nebulaTex, nebulaRect: the baked nebula and the points it covers (origin xy, size zw) ·
/// skyTint: the time of day's colour for the indigo and nebulae (1,1,1 by day).
[[ stitchable ]] half4 starchartSpace(float2 position, half4 color, float time, float2 hole,
                                      float shadowR, float outerR, float2 pan, float roll, float squash,
                                      float energy, float3 halo, float haloStrength, float veil,
                                      float beat, float4 waves, float3 waveColor,
                                      texture2d<half> nebulaTex, float4 nebulaRect, float3 skyTint) {
    float2 o = position - hole;
    float rpx = max(length(o), 1e-3);
    float rs = rpx / shadowR;
    float3 col = sky(position, pan, nebulaTex, nebulaRect, skyTint);

    // The plane the notes live in (for the waves): undo the roll, then the tilt's foreshortening.
    float cr = cos(roll), sr = sin(roll);
    float2 u = float2(cr * o.x + sr * o.y, -sr * o.x + cr * o.y);
    float2 d = float2(u.x, u.y / squash) / shadowR;

    float dim = 1.0 - 0.55 * veil;
    col += centreLight(o, shadowR, time, beat) * energy * dim;
    float shadow = 0.0;

    // The presence halo: a ring of coloured light just outside the shadow, never inside it.
    float outside = smoothstep(0.3, 0.9, rs);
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

    // The halo also recolours the glow after exposure: near the light it's close to white, so
    // added light alone would not show the state's colour there.
    if (haloStrength > 0.001) {
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        float hl = max(dot(halo, float3(0.2126, 0.7152, 0.0722)), 0.05);
        float3 tinted = min(halo * (l / hl) * 1.05, float3(1.0));
        float amount = clamp(haloStrength * 1.9 * outside * (0.75 * haloRing + 0.45 * haloWide), 0.0, 0.85);
        col = mix(col, tinted, amount);
    }

    // Rings of light emanating from the centre (in the notes' plane, so they follow its tilt).
    float rn = length(d);
    for (int k = 0; k < 2; k++) {
        float wr = k == 0 ? waves.x : waves.z;
        float ws = k == 0 ? waves.y : waves.w;
        if (wr < 0.0 || ws <= 0.001) continue;
        float width = 0.16 + 0.07 * wr;
        float wq = (rn - wr) / width;
        float ring = exp(-wq * wq);
        float trail = smoothstep(wr, wr * 0.55, rn) * step(0.6, rn) * 0.18;
        float k2 = clamp(ws * (ring + trail), 0.0, 0.92) * (1.0 - shadow);
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = mix(col, min(waveColor * (0.55 + 0.7 * l), float3(1.0)), k2);    // recolour, so it shows on the glow too
        col += waveColor * 0.25 * k2;
    }
    col = min(col, float3(1.0));
    return half4(half3(col), 1.0h);
}
