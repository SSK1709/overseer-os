//
//  StarchartSpace.metal
//  Sentient OS macOS
//
//  The Starchart's backdrop, rendered per pixel: deep space with faint nebulae and a procedural
//  starfield, and at its centre a star: a granulated, limb-darkened photosphere, chromosphere,
//  corona with streamers, coronal loops and prominences, flares of every size at random moments,
//  and now and then a coronal mass ejection (see "The star" below). Every note in the Starchart
//  lives in the system's plane round it, lit faintly by its dust (NightSkyModel projects its world
//  plane with the same tilt, so the nodes and the dust share one geometry). Overseer: the star
//  replaced Sentient's black hole.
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

// MARK: The star
//
// Units are the star's radius R. A G-type main-sequence star like the Sun, seen as it would be
// from space with nothing in the way:
// - Photosphere: a ~5800 K blackbody with quadratic limb darkening (the centre brighter and whiter,
//   the edge dimmer and redder), convective granulation (bright cells, dark lanes, evolving), faint
//   mesogranular mottling, and bright facular network that shows near the limb. No sunspots.
// - Chromosphere: a thin rose-red (H-alpha) rim with spicules.
// - Corona: pearly white, falling off steeply with height, with helmet streamers and fine radial
//   plumes; the presence tints its base.
// - Active regions: coronal loops anchored at the limb (hot, golden) and quiescent prominences
//   (rose, cloudy hedgerows), each growing and fading over minutes.
// - Flares: sudden brightenings at random times and places, very different in strength (most
//   small, a few large): an impulsive rise, bright kernels and two ribbons, a slower decay; at the
//   limb a post-flare arcade of loops; the whole star brightens with the big ones. Microflares
//   flicker more often and much more faintly.
// - Coronal mass ejections, now and then: a three-part cloud (bright looped front, dark cavity,
//   bright knotted core) leaving the limb and expanding outward as it fades, launched by a flare.
// Events are scheduled from the clock (`time`, which runs faster while Sidekick works, so the star
// is livelier then): each slot of time is hashed into whether something happens, when, where, and
// how strongly, so nothing needs state on the Swift side.

constant float T_SURFACE = 5800.0;    // the photosphere's effective temperature (K)

float3 blackbody(float kelvin) {
    float t = clamp(kelvin, 1000.0, 40000.0) / 100.0;
    float r = t <= 66.0 ? 1.0 : clamp(1.29293618606 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
    float g = t <= 66.0 ? clamp(0.39008157876 * log(t) - 0.63184144378, 0.0, 1.0)
                        : clamp(1.12989086089 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
    float b = t >= 66.0 ? 1.0
            : (t <= 19.0 ? 0.0 : clamp(0.54320678911 * log(t - 10.0) - 1.19625408914, 0.0, 1.0));
    return float3(r, g, b);
}

float sq(float x) { return x * x; }

float hash11(float x) { return fract(sin(x * 127.1 + 311.7) * 43758.5453); }

/// Cellular noise for granulation: x = distance to the nearest cell centre, y = gap to the
/// second nearest (small on the dark intergranular lanes). Cells drift as `t` advances.
float2 worley(float2 p, float t) {
    float2 i = floor(p), f = fract(p);
    float f1 = 8.0, f2 = 8.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y);
            float2 h = hash22(i + g);
            float2 pt = g + 0.5 + 0.42 * sin(t + 6.2831 * h) - f;
            float d = dot(pt, pt);
            if (d < f1) { f2 = f1; f1 = d; } else if (d < f2) { f2 = d; }
        }
    }
    float a = sqrt(f1);
    return float2(a, sqrt(f2) - a);
}

/// Angle difference wrapped to −π…π.
float wrapAngle(float a) { return a - 2.0 * M_PI_F * floor((a + M_PI_F) / (2.0 * M_PI_F)); }

/// The photosphere at disk point q (|q| ≤ 1). `cells`: granules per radian (kept a few pixels wide).
float3 photosphere(float2 q, float time, float cells) {
    float mu = sqrt(max(1.0 - dot(q, q), 0.0));                 // cos of the angle to the line of sight
    float lat = asin(clamp(q.y, -1.0, 1.0));
    float lon = atan2(q.x, max(mu, 1e-3)) + time * 0.0035;      // it turns, slowly
    float2 sp = float2(lon * cos(lat), lat);
    float2 w = worley(sp * cells, time * 0.35);
    float gran = smoothstep(0.0, 0.16, w.y) * (1.0 - 0.35 * w.x);   // bright cells, soft dark lanes
    float meso = fbm(sp * cells * 0.18 + float2(time * 0.006, 0.0), 3);
    float contrast = 0.11 * pow(mu, 0.7);                        // granules fade toward the limb
    float limb = pow(max(1.0 - 0.56 * (1.0 - mu) - 0.2 * (1.0 - mu) * (1.0 - mu), 0.0), 1.6);
    float I = limb * (1.0 + contrast * (gran - 0.55) + 0.06 * (meso - 0.5));
    float fac = smoothstep(0.6, 0.82, fbm(sp * 13.0 + 3.1, 3)) * pow(1.0 - mu, 1.4);
    I += 0.32 * fac * limb;
    // Warm white at the centre, deepening to gold and orange at the limb.
    float3 c = blackbody(T_SURFACE * (0.68 + 0.32 * sqrt(mu))) * float3(1.0, 0.82, 0.52);
    return c * I;
}

/// One glowing arc rising off the limb: half-span `w` (radians ≈ R), height `h`, thickness `th`.
/// `dth`: the pixel's angle from the arc's centre, `y`: height above the surface (R).
/// Returns brightness, with plasma knots flowing along it.
float loopArc(float dth, float y, float w, float h, float th, float time, float seed) {
    if (y < -0.01 || abs(dth) > w * 1.6 || y > h * 1.6) return 0.0;
    float2 e = float2(dth / w, y / h);
    float l = length(e);
    float dist = abs(l - 1.0) * min(w, h);
    float along = atan2(e.y, e.x);                               // 0 at one foot, π at the other
    float knots = 0.55 + 0.45 * vnoise(float2(along * 3.0 - time * 0.4, seed * 17.0));
    float t = th * (0.8 + 0.5 * knots);
    float core = exp(-(dist * dist) / (t * t));
    float feet = smoothstep(-0.01, 0.02, y);
    return core * knots * feet;
}

/// A flare at disk point `c` (R): two ribbons along the limb's tangent, bright kernels, and glow.
float flareShape(float2 q, float2 c, float size) {
    float2 radial = normalize(c + float2(1e-4, 0.0));
    float2 tangent = float2(-radial.y, radial.x);
    float2 v = q - c;
    float along = dot(v, tangent), across = dot(v, radial);
    float s = size;
    float r1 = exp(-sq((across - 0.014 * s) / (0.006 * s)) - sq(along / (0.05 * s)));
    float r2 = exp(-sq((across + 0.014 * s) / (0.006 * s)) - sq((along - 0.01 * s) / (0.045 * s)));
    float knot = exp(-dot(v, v) / (0.0006 * s * s));
    float glow = exp(-length(v) / (0.11 * s));
    float bloom = exp(-length(v) / (0.07 * s));                  // its light spilling round it
    return 1.6 * (r1 + r2) + 3.0 * knot + 0.5 * glow + 0.8 * bloom;
}

struct Activity {
    float3 light;      // flare light (to add, in star units)
    float boost;       // how much the whole star brightens with flares now
};

/// Flares of one class: slots of `slot` seconds, a `chance` of one per slot, peak brightness
/// spread from `low` to `high` (skewed low: most are modest, a few are strong).
void flares(thread Activity &act, float2 q, float time, float slot, float chance, float low, float high,
            float size, float salt) {
    float n = floor(time / slot);
    for (int k = 0; k < 3; k++) {
        float s = n - float(k);
        float2 key = float2(s, salt);
        if (hash12(key) > chance) continue;
        float start = (s + 0.8 * hash12(key + 1.3)) * slot;
        float age = time - start;
        float rise = (0.25 + 0.7 * hash12(key + 2.1)) * size;
        float decay = (2.0 + 5.0 * hash12(key + 3.7)) * size;
        if (age < 0.0 || age > rise + decay * 3.0) continue;
        float peak = low + (high - low) * pow(hash12(key + 4.9), 2.6);
        float env = age < rise ? smoothstep(0.0, 1.0, age / rise) : exp(-(age - rise) / decay);
        // A small, quick shimmer while it is at its height.
        env *= 1.0 + 0.25 * sin(age * 19.0 + s) * exp(-age / max(rise * 2.0, 0.3));
        float th = 2.0 * M_PI_F * hash12(key + 5.3);
        float rr = 0.7 + 0.3 * sqrt(hash12(key + 6.1));            // active latitudes, mostly toward the limb
        float2 c = rr * float2(cos(th), sin(th));
        // Drawn a few times real size, so even a modest one reads at the Starchart's scale.
        act.light += float3(1.0, 0.97, 0.93) * peak * env * flareShape(q, c, size * 2.8);
        act.boost += peak * env * 0.14 * size;
        // At the limb, a post-flare arcade of loops rises over it as it fades.
        if (rr > 0.9 && age > rise) {
            float r = length(q);
            float dth = wrapAngle(atan2(q.y, q.x) - th);
            float grow = min(1.0, (age - rise) / (decay * 1.5));
            float arcade = 0.0;
            for (int j = 0; j < 3; j++) {
                float fj = float(j);
                arcade += loopArc(dth + (fj - 1.0) * 0.05 * size, r - 1.0, (0.07 + 0.025 * fj) * size,
                                  (0.05 + 0.12 * grow) * size * (1.0 - 0.15 * fj), 0.011, time, s + fj);
            }
            act.light += float3(1.0, 0.86, 0.62) * arcade * peak * exp(-(age - rise) / (decay * 2.0)) * step(1.0, r);
        }
    }
}

/// Coronal mass ejections: rare clouds leaving the limb. Returns light to add and how much of the
/// corona its dark cavity clears (0…1).
float4 cme(float2 q, float time, thread Activity &act) {
    const float slot = 38.0;
    float n = floor(time / slot);
    float r = length(q);
    float ang = atan2(q.y, q.x);
    float3 light = float3(0.0);
    float cavity = 0.0;
    for (int k = 0; k < 2; k++) {
        float s = n - float(k);
        float2 key = float2(s, 91.7);
        if (hash12(key) > 0.5) continue;
        float start = (s + 0.6 * hash12(key + 0.7)) * slot;
        float age = time - start;
        const float dur = 16.0;
        if (age < 0.0 || age > dur) continue;
        float th = 2.0 * M_PI_F * hash12(key + 1.9);
        float u = age / dur;
        float front = 1.05 + 5.0 * pow(u, 0.75);
        float width = (0.28 + 0.22 * hash12(key + 2.7)) * (0.85 + 0.4 * u);
        float strength = (0.5 + 0.7 * hash12(key + 3.3)) * pow(1.0 - u, 1.3) * smoothstep(0.0, 0.08, u);
        // The flare that launches it, at its foot on the limb.
        float2 foot = 0.985 * float2(cos(th), sin(th));
        float launch = exp(-age / 2.2) * smoothstep(0.0, 0.15, age);
        act.light += float3(1.0, 0.95, 0.9) * (0.6 + 0.8 * hash12(key + 4.1)) * launch * flareShape(q, foot, 3.2);
        act.boost += 0.05 * launch;
        if (r < 1.0) continue;
        float dth = wrapAngle(ang - th) / width;
        if (abs(dth) > 1.4) continue;
        float side = exp(-sq(sq(dth)));                         // flat-topped across its width
        float shell = front * (1.0 - 0.3 * dth * dth);            // the front bulges outward
        float thick = 0.07 * front;
        float wisp = fbm(float2(dth * 3.0, r * 1.6 - age * 0.3) + s, 4);
        float fr = exp(-sq((r - shell) / thick)) * (0.6 + 0.8 * wisp);
        float coreR = 0.5 * shell;
        float core = exp(-sq((r - coreR) / (0.12 * front)) - sq(dth / 0.45)) * (0.5 + wisp);
        float inside = smoothstep(1.1, 1.3, r) * smoothstep(shell * 0.95, shell * 0.75, r) * side;
        light += float3(0.95, 0.96, 1.0) * strength * (side * fr * 1.1 + core * 0.9) / max(r * 0.6, 0.6);
        cavity = max(cavity, inside * strength * 0.8);
    }
    return float4(light, cavity);
}

/// Loops and prominences of the active regions round the limb, each living a few minutes.
float3 limbStructures(float2 q, float time) {
    float r = length(q);
    if (r < 1.0 || r > 1.75) return float3(0.0);
    float y = r - 1.0;
    float ang = atan2(q.y, q.x);
    float3 c = float3(0.0);
    for (int k = 0; k < 7; k++) {
        float fk = float(k);
        float life = 0.5 + 0.5 * sin(time * (0.012 + 0.006 * hash11(fk + 2.0)) + 6.28 * hash11(fk));
        float amp = smoothstep(0.25, 0.8, life);
        if (amp <= 0.0) continue;
        float th = 6.2831 * hash11(fk + 9.0) + time * 0.002;
        float dth = wrapAngle(ang - th);
        if (abs(dth) > 0.5) continue;
        if (hash11(fk + 4.0) < 0.62) {
            // A family of hot coronal loops, nested, glowing gold-white.
            float span = 0.1 + 0.12 * hash11(fk + 5.0);
            float loops = 0.0;
            for (int j = 0; j < 4; j++) {
                float fj = float(j);
                float w = span * (0.55 + 0.18 * fj);
                float h = w * (0.9 + 0.8 * hash11(fk * 3.0 + fj)) * (0.8 + 0.25 * life);
                loops += loopArc(dth + (fj - 1.5) * 0.014, y, w, h, 0.009 + 0.004 * hash11(fk + fj), time, fk * 4.0 + fj)
                         * (0.6 + 0.4 * hash11(fk + fj * 7.0));
            }
            c += float3(1.0, 0.8, 0.55) * loops * amp * 1.2;
        } else {
            // A quiescent prominence: a cloud of cool rose plasma hanging over the limb.
            float w = 0.1 + 0.12 * hash11(fk + 6.0);
            float h = 0.16 + 0.22 * hash11(fk + 8.0);
            float shape = smoothstep(w, w * 0.4, abs(dth)) * smoothstep(h * 1.1, h * 0.3, y) * smoothstep(-0.005, 0.01, y);
            float body = fbm(float2(dth * 12.0, y * 13.0 - time * 0.05) + fk * 5.3, 4);
            float threads = vnoise(float2(dth * 55.0, y * 7.0 + fk));
            float dens = smoothstep(0.45, 0.85, body) * (0.65 + 0.35 * threads) * shape;
            c += float3(1.0, 0.36, 0.42) * dens * amp * 1.6;
        }
    }
    return c;
}

/// The corona at r > 1: K-corona falling steeply, helmet streamers, fine radial plumes.
float corona(float2 q, float time) {
    float r = max(length(q), 1.0);
    float turn = atan2(q.y, q.x) / (2.0 * M_PI_F) + 0.5;
    float lr = log(r);
    float streamer = pfbm(float2(turn, lr * 0.7 - time * 0.002), 6.0, 3);
    streamer = pow(smoothstep(0.38, 0.85, streamer), 1.4);
    float plumes = pnoise(float2(turn * 140.0, lr * 1.5 + time * 0.01), 140.0);
    float base = pow(r, -4.5);
    float reach = pow(r, -2.3);
    return (0.32 * base + 0.42 * streamer * reach) * (0.82 + 0.36 * plumes);
}

} // namespace starchart

using namespace starchart;

/// Bakes the nebula: pixel `position` of the bake covers point `origin + position * scale`.
[[ stitchable ]] half4 starchartNebula(float2 position, half4 color, float2 origin, float scale) {
    return half4(half3(clamp(nebula(origin + position * scale) * 4.0, 0.0, 1.0)), 1.0h);
}

/// position: this pixel (points) · time: the star's clock (seconds, faster while Sidekick works) ·
/// hole: the star's centre (points) · shadowR: its radius (points) · outerR: the system's outer
/// radius in its own plane (points) · pan: camera pan (points, for parallax) · roll: the plane's
/// on-screen tilt (rad) · squash: minor/major axis ratio of the plane's ellipse · energy, halo,
/// haloStrength: the presence signal (Overseer/OverseerPresence.swift) · veil: 0…1 dims the corona
/// while a solar system is open, so its planets stay readable · beat: 0…1, the star's heartbeat
/// while Sidekick waits for the user · waves: two rings of light travelling out from the star
/// (radius in star radii, strength; radius < 0 = off) in waveColor (finish, fail, waiting) ·
/// nebulaTex, nebulaRect: the baked nebula and the points it covers (origin xy, size zw).
[[ stitchable ]] half4 starchartSpace(float2 position, half4 color, float time, float2 hole,
                                      float shadowR, float outerR, float2 pan, float roll, float squash,
                                      float energy, float3 halo, float haloStrength, float veil,
                                      float beat, float4 waves, float3 waveColor,
                                      texture2d<half> nebulaTex, float4 nebulaRect) {
    energy *= 1.0 + 0.35 * beat;
    float R = max(shadowR, 1.0);
    float2 o = position - hole;
    float rpx = max(length(o), 1e-3);
    float2 q = o / R;
    float r = rpx / R;
    float aa = 1.2 / R;                                          // about a pixel, for the limb's edge
    float disc = 1.0 - smoothstep(1.0 - aa, 1.0, r);             // 1 on the star, 0 off it
    float dim = 1.0 - 0.55 * veil;

    float3 col = disc < 1.0 ? sky(position, pan, nebulaTex, nebulaRect) * (1.0 - disc) : float3(0.0);

    // The system's plane: faint dust lit by the star (zodiacal light), so its notes sit in it.
    float cr = cos(roll), sr = sin(roll);
    float2 u = float2(cr * o.x + sr * o.y, -sr * o.x + cr * o.y);
    float2 d = float2(u.x, u.y / squash) / R;
    float rn = length(d);
    float outer = max(outerR / R, 2.0);
    if (rn > 1.0 && rn < outer * 1.1) {
        float edge = 1.0 - smoothstep(0.7, 1.05, rn / outer);
        float lane = fbm(d * 0.6 + float2(time * 0.01, 0.0), 3);
        col += float3(1.0, 0.86, 0.7) * 0.05 * pow(rn, -0.9) * edge * (0.6 + 0.6 * lane) * energy * dim * (1.0 - disc);
    }

    // Activity this moment: flares (rare and strong to frequent and faint), and CMEs.
    Activity act = { float3(0.0), 0.0 };
    flares(act, q, time, 11.0, 0.42, 0.25, 2.6, 1.0, 3.1);     // flares: every half minute or so
    flares(act, q, time, 2.7, 0.55, 0.04, 0.35, 0.55, 8.7);    // microflares: small, often
    float4 ejecta = cme(q, time, act);

    // The photosphere, brightening with flares and with Sidekick's heartbeat.
    float cells = clamp(R * 0.38, 10.0, 160.0);                 // granules a few points across
    float glowUp = 1.0 + act.boost + 0.12 * beat;
    // The surface is exposed on its own (below), so its limb darkening and granulation survive.
    float3 surface = float3(0.0);
    if (disc > 0.0) {
        float2 qd = q / max(r, 1.0);
        surface = photosphere(qd, time, cells) * 2.0 * glowUp * (0.94 + 0.06 * energy);
    }

    if (r > 1.0 - aa) {
        float out = smoothstep(1.0 - aa, 1.0, r);
        float ang = atan2(q.y, q.x);
        // Chromosphere: a thin rose rim, ragged with spicules.
        float spic = 0.012 + 0.022 * pnoise(float2((ang / 6.2831 + 0.5) * 260.0, time * 0.25), 260.0);
        float chromo = exp(-max(r - 1.0, 0.0) / spic) * out;
        col += float3(1.0, 0.33, 0.4) * chromo * 0.9 * glowUp;
        // Corona, with the presence tinting its base; a CME's cavity clears it.
        float k = corona(q, time) * (1.0 - ejecta.a);
        float3 pearl = float3(1.0, 0.95, 0.88);
        float3 tint = haloStrength > 0.001 ? mix(pearl, halo, clamp(haloStrength * 1.3, 0.0, 0.7) * exp(-(r - 1.0) * 1.8)) : pearl;
        col += tint * k * 1.4 * energy * glowUp * dim * out;
        // Loops and prominences off the limb, and the CME clouds.
        col += limbStructures(q, time) * glowUp * dim * out;
        col += ejecta.rgb * energy * dim * out;
    }
    // Flares: on the face they join the surface; off it, the sky.
    surface += act.light * float3(0.85, 0.95, 1.25) * 1.2 * disc;   // flares burn bluish-white on the gold
    col += act.light * 1.4 * (1.0 - disc) * (0.6 + 0.4 * dim);

    // The glare round the star: its light scattered, warm, broad and soft.
    float glare = exp(-max(r - 1.0, 0.0) * 4.0) * 0.12 + exp(-max(r - 1.0, 0.0) * 0.7) * 0.025;
    col += float3(1.0, 0.88, 0.72) * glare * glowUp * energy * (1.0 - disc) * (1.0 - 0.4 * veil);

    // The presence halo: a ring of coloured light just off the limb.
    float outside = smoothstep(0.98, 1.08, r);
    float hq = (r - 1.3) / 0.5;
    float haloRing = exp(-hq * hq);
    float haloWide = exp(-max(r - 1.0, 0.0) / 1.6);
    if (haloStrength > 0.001) {
        col += halo * haloStrength * outside * (0.6 * haloRing + 0.1 * haloWide);
    }

    // Filmic exposure on luminance (keeps the colour instead of clipping it to white).
    float lum = max(dot(col, float3(0.2126, 0.7152, 0.0722)), 1e-5);
    float mapped = 1.0 - exp(-lum * 1.5);
    col = col * (mapped / lum);
    col = mix(col, float3(mapped), smoothstep(0.75, 1.0, mapped) * 0.5);
    col = min(col, float3(1.0));
    // The surface, exposed on its own, laid over its disc.
    if (disc > 0.0) {
        // On luminance, so the gold keeps its saturation instead of washing to cream.
        float sl = max(dot(surface, float3(0.2126, 0.7152, 0.0722)), 1e-5);
        float3 s = min(surface * ((1.0 - exp(-sl * 1.3)) / sl), float3(1.0));
        col = mix(col, max(col, s), disc);
        // A flare's kernel burns past the surface's exposure: a white-hot flash on the gold.
        float3 hot = 1.0 - exp(-act.light * float3(1.6, 1.8, 2.2));
        col = mix(col, max(col, float3(1.0, 0.99, 0.97)), clamp(dot(hot, float3(0.33)), 0.0, 1.0) * disc);
    }

    // The halo also recolours the bright inner corona after exposure: near the limb it's close to
    // white, so added light alone would not show the state's colour there.
    if (haloStrength > 0.001) {
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        float hl = max(dot(halo, float3(0.2126, 0.7152, 0.0722)), 0.05);
        float3 tinted = min(halo * (l / hl) * 1.05, float3(1.0));
        float amount = clamp(haloStrength * 1.6 * outside * (0.75 * haloRing + 0.35 * haloWide), 0.0, 0.75);
        col = mix(col, tinted, amount);
    }

    // Rings of light going out from the star across the system's plane (so they follow its tilt).
    for (int k = 0; k < 2; k++) {
        float wr = k == 0 ? waves.x : waves.z;
        float ws = k == 0 ? waves.y : waves.w;
        if (wr < 0.0 || ws <= 0.001) continue;
        float width = 0.16 + 0.07 * wr;
        float wq = (rn - wr) / width;
        float ring = exp(-wq * wq);
        float trail = smoothstep(wr, wr * 0.55, rn) * step(1.0, rn) * 0.18;
        float k2 = clamp(ws * (ring + trail), 0.0, 0.92) * (1.0 - disc);
        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = mix(col, min(waveColor * (0.55 + 0.7 * l), float3(1.0)), k2);
        col += waveColor * 0.25 * k2;
    }
    col = min(col, float3(1.0));
    return half4(half3(col), 1.0h);
}
