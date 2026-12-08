//
//  StarchartSpace.metal
//  Sentient OS macOS
//
//  The Starchart's backdrop, rendered per pixel: deep space with faint nebulae and a procedural
//  starfield, and at its centre a black hole with a physically modelled thin accretion disk seen
//  at about 39°: blackbody colour from the Novikov–Thorne temperature profile, Doppler beaming and
//  gravitational redshift (the approaching side brighter and bluer), the far side lensed into an
//  arc over the top of the shadow, the near side crossing in front of it, and a photon ring.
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

// MARK: The accretion disk (a thin disk round a Schwarzschild black hole)
//
// Units are shadow radii. The shadow of a non-spinning hole has radius 3√3 M ≈ 5.2 M; the disk's
// inner edge is the innermost stable orbit, 6 M ≈ 1.15 shadow radii. Its temperature follows the
// Novikov–Thorne profile T ∝ r^-3/4 (1 − √(r_in/r))^1/4 (zero at the inner edge, peaking at
// 1.36 r_in), each point is Doppler-shifted and beamed by its orbital motion (the side turning
// toward us is brighter and bluer) and redshifted by gravity, and the light's colour is a
// blackbody at the observed temperature. Light from the far side of the disk is bent over the top
// of the shadow (and, thinly, under it), the arc seen in simulations of real black holes.

constant float R_IN = 1.15;           // innermost stable circular orbit (shadow radii)
constant float M_PER_SHADOW = 5.196;  // gravitational radii per shadow radius
constant float T_PEAK = 6300.0;       // the disk's hottest emitted temperature (K)

float3 blackbody(float kelvin) {
    float t = clamp(kelvin, 1000.0, 40000.0) / 100.0;
    float r = t <= 66.0 ? 1.0 : clamp(1.29293618606 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
    float g = t <= 66.0 ? clamp(0.39008157876 * log(t) - 0.63184144378, 0.0, 1.0)
                        : clamp(1.12989086089 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
    float b = t >= 66.0 ? 1.0
            : (t <= 19.0 ? 0.0 : clamp(0.54320678911 * log(t - 10.0) - 1.19625408914, 0.0, 1.0));
    return float3(r, g, b);
}

/// Emitted temperature at radius `rn`, as a fraction of the peak.
float diskTemperature(float rn) {
    float x = max(rn / R_IN, 1.0);
    return pow(x, -0.75) * pow(max(1.0 - rsqrt(x), 0.0), 0.25) / 0.48787;
}

/// Turbulent structure: two trailing log-spiral layers turning at different rates (the inner
/// disk turns faster), smoothed, so the disk reads as streaming gas rather than a flat ring.
float clouds(float rn, float ang, float time) {
    float lr = log(rn);
    float turn = ang / (2.0 * M_PI_F);
    float a1 = turn + 0.42 * lr - time * 0.035;
    float a2 = turn + 0.70 * lr - time * 0.052 + 0.37;
    float inflow = time * 0.05;
    float n1 = pfbm(float2(a1, lr * 3.2 + inflow), 6.0, 4);
    float n2 = pfbm(float2(a2, lr * 7.5 + inflow * 1.6 + 7.0), 11.0, 3);
    return 0.6 * n1 + 0.4 * n2;
}

/// Premultiplied light and coverage of the disk at disk-plane point `d` (shadow radii).
/// `sinI`: sine of the viewing inclination (from the ellipse's squash).
float4 diskLight(float2 d, float time, float outer, float energy, float sinI) {
    float rn = length(d);
    if (rn < R_IN * 0.97 || rn > outer * 1.08) return float4(0.0);
    float ang = atan2(d.y, d.x);
    float density = clouds(rn, ang, time);

    // Relativistic shifts. Circular Keplerian orbit: speed β = (M/r)^½; the line-of-sight part is
    // largest on the left and right of the hole (+x turns toward us). g = observed/emitted.
    float rM = rn * M_PER_SHADOW;
    float beta = rsqrt(rM);
    float losBeta = beta * sinI * (d.x / rn);
    float g = sqrt(max(1.0 - 3.0 / rM, 0.02)) / (1.0 - losBeta);

    float tn = diskTemperature(rn);
    float3 color = blackbody(T_PEAK * tn * g);
    float cl = dot(color, float3(0.2126, 0.7152, 0.0722));
    color = max(cl + (color - cl) * 1.45, 0.0);           // chroma lifted, as photographs show it
    // Intensity ∝ g⁴T⁴ physically; g³·T^3.4 keeps that contrast but leaves the outer disk visible.
    float streak = smoothstep(0.2, 0.8, density);
    float intensity = 1.25 * pow(g, 3.0) * pow(tn, 3.4) * (0.18 + 1.6 * streak * streak);

    float fadeIn = smoothstep(R_IN * 0.97, R_IN * 1.06, rn);
    float x = clamp((rn - 1.0) / (outer - 1.0), 0.0, 1.0);
    float fadeOut = 1.0 - smoothstep(0.62, 1.0, x) * (1.0 - 0.45 * smoothstep(0.35, 0.75, density));
    float edge = 1.0 - smoothstep(0.86, 1.06, rn / outer);
    float alpha = clamp(fadeIn * fadeOut * edge * (0.35 + 0.6 * streak), 0.0, 0.97);
    return float4(color * intensity * energy * alpha, alpha);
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
    float rs = rpx / shadowR;

    // Weak lensing of the background near the hole: the image sits a little outside its source.
    float srcR = max(rpx - shadowR * shadowR * 0.9 / rpx, 0.0);
    float3 col = rs < 0.965 ? float3(0.0)                       // inside the shadow: never seen
                            : sky(hole + o / rpx * srcR, pan, nebulaTex, nebulaRect);

    // Into the disk plane: undo the on-screen roll, then the inclination's foreshortening.
    // u.y > 0 is the near side (lower on screen), u.y < 0 the far side.
    float cr = cos(roll), sr = sin(roll);
    float2 u = float2(cr * o.x + sr * o.y, -sr * o.x + cr * o.y);
    float2 d = float2(u.x, u.y / squash) / shadowR;
    float outer = max(outerR / shadowR, 2.0);
    float sinI = sqrt(max(1.0 - squash * squash, 0.0));
    float dim = 1.0 - 0.55 * veil;
    float4 disk = diskLight(d, time, outer, energy, sinI) * dim;

    float shadow = 1.0 - smoothstep(0.97, 1.0, rs);
    bool near = u.y > 0.0;

    // The direct image: over the sky outside the shadow; inside it only the near side, which
    // passes in front of the hole.
    float3 sky0 = col * (1.0 - shadow);
    float nearCover = near ? disk.a : 0.0;
    col = sky0 * (1.0 - disk.a) + disk.rgb * (near ? 1.0 : (1.0 - shadow));

    // The lensed far side: an arc of disk light bent over the top of the shadow, and a thin one
    // under it. Pixel radius just outside the shadow maps to disk radius from the inner edge out.
    if (rs > 0.98 && rs < 2.2) {
        float topness = smoothstep(0.15, -0.95, u.y / rpx);
        float width = mix(0.11, 0.62, topness);
        float t = (rs - 1.0) / width;
        if (t < 1.5) {
            float rl = R_IN + max(t, 0.0) * 2.4;
            float2 dirL = float2(u.x, -abs(u.y)) / rpx;          // always the far side
            float4 arc = diskLight(dirL * rl, time, outer, energy, sinI) * dim;
            float w = smoothstep(1.5, 0.55, t) * smoothstep(-0.02, 0.06, t) * mix(0.6, 0.95, topness);
            col += arc.rgb * w * (1.0 - nearCover);
        }
    }

    // The photon ring: a hairline of light circling the shadow, brightest on the approaching side.
    float sideScreen = u.x / rpx;
    float rq = (rs - 1.012) / 0.022;
    float rim = exp(-rq * rq) * (0.55 + 0.45 * max(sideScreen, 0.0));
    float3 rimColor = mix(float3(1.0, 0.84, 0.66), float3(0.88, 0.9, 1.0), max(sideScreen, 0.0));
    rimColor = mix(rimColor, halo, clamp(haloStrength * 1.4, 0.0, 0.8));
    col += rimColor * rim * (1.3 + 2.2 * beat) * energy * (1.0 - nearCover * 0.7) * (1.0 - 0.4 * veil);

    // Soft glow of the hot inner disk just outside the shadow.
    float bloom = exp(-max(rs - 1.0, 0.0) * 2.6) * (1.0 - shadow);
    col += float3(1.0, 0.78, 0.55) * 0.08 * bloom * energy * (1.0 - 0.5 * veil);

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
