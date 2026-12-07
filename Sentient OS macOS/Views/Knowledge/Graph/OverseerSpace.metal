//
//  OverseerSpace.metal
//  Sentient OS macOS
//
//  Overseer OS: the Constellation View's backdrop, rendered per pixel instead of drawn.
//  • Deep space: domain-warped emission/reflection nebulae with dark dust lanes, and a
//    procedural starfield (Gaussian point-spread, blackbody colour, power-law brightness).
//  • The singularity (root README): a Schwarzschild black hole. Rays near it are integrated
//    through curved spacetime (photon-orbit equation, units of the Schwarzschild radius), so the
//    shadow, photon ring, lensed far side of the disk and the Einstein-ring distortion of the
//    stars behind it all come from the physics. Far rays use the weak-field deflection 2/b.
//  • The accretion disk: thin disk, Novikov–Thorne temperature profile, blackbody colour,
//    relativistic Doppler beaming + gravitational redshift, Keplerian shear in its turbulence.
//
//  Used from NightSkyView as a SwiftUI .colorEffect (ShaderLibrary.overseerSpace).
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace overseer {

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

/// Blackbody colour (Tanner Helland's fit), normalised so the brightest channel is ~1.
float3 blackbody(float kelvin) {
    float t = clamp(kelvin, 1000.0, 40000.0) / 100.0;
    float r = t <= 66.0 ? 1.0 : clamp(1.29293618606 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
    float g = t <= 66.0 ? clamp(0.39008157876 * log(t) - 0.63184144378, 0.0, 1.0)
                        : clamp(1.12989086089 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
    float b = t >= 66.0 ? 1.0
            : (t <= 19.0 ? 0.0 : clamp(0.54320678911 * log(t - 10.0) - 1.19625408914, 0.0, 1.0));
    return float3(r, g, b);
}

// MARK: Deep space

float3 nebula(float2 p, thread float &dust) {
    float2 q = p * 0.0016;
    float2 w = float2(fbm(q, 3), fbm(q + float2(5.2, 1.3), 3));
    float n1 = fbm(q + 1.8 * w, 4);
    float n2 = fbm(q * 1.7 + 2.3 * w + 9.1, 3);
    dust = smoothstep(0.45, 0.75, fbm(q * 2.6 + 1.3 * w + 3.3, 4));
    float a = smoothstep(0.38, 0.85, n1);
    float b = smoothstep(0.45, 0.90, n2);
    float3 hAlpha = float3(0.62, 0.10, 0.20);
    float3 oxygen = float3(0.08, 0.42, 0.48);
    float3 reflection = float3(0.12, 0.20, 0.55);
    float3 c = hAlpha * a * a * 0.55 + oxygen * b * b * 0.40 + reflection * a * b * 0.35;
    return c * (1.0 - 0.85 * dust) * 0.5;      // faint, so the graph stays readable
}

float3 starLayer(float2 p, float cell, float density, float bright, float sigmaMin, float sigmaMax) {
    float2 id = floor(p / cell);
    float3 col = float3(0.0);
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 cid = id + float2(x, y);
            if (hash12(cid + 7.31) > density) continue;
            float2 sp = (cid + 0.15 + 0.7 * hash22(cid)) * cell;
            float d = length(p - sp);
            float m = hash12(cid + 3.7);
            float lum = bright * (pow(m, 6.0) + 0.06);     // a few bright, most faint
            float sigma = mix(sigmaMin, sigmaMax, m * m);
            float psf = exp(-d * d / (2.0 * sigma * sigma)) + 0.015 * exp(-d / (sigma * 5.0));
            col += blackbody(mix(3200.0, 11000.0, hash12(cid + 1.9))) * lum * psf;
        }
    }
    return col;
}

float3 sky(float2 p, float2 pan) {
    float dust;
    float3 c = nebula(p + pan * 0.05, dust);
    float extinction = 1.0 - 0.7 * dust;
    c += extinction * starLayer(p + pan * 0.03, 9.0, 0.30, 0.55, 0.35, 0.60);
    c += extinction * starLayer(p + pan * 0.07, 23.0, 0.45, 0.90, 0.45, 0.90);
    c += (1.0 - 0.4 * dust) * starLayer(p + pan * 0.14, 70.0, 0.55, 2.20, 0.55, 1.20);
    return c + float3(0.004, 0.004, 0.009);
}

// MARK: Accretion disk

constant float kDiskIn = 3.0;     // innermost stable circular orbit (3 Rs)
constant float kDiskOut = 9.0;

float diskTexture(float rc, float ang) {
    float2 q = rc * float2(cos(ang), sin(ang));
    float coarse = fbm(q * 0.9, 4);
    float fine = fbm(q * 3.2 + 4.0 * coarse, 3);
    float lanes = 0.5 + 0.5 * sin(rc * 5.0 + 6.0 * coarse);      // irregular, not ruled lines
    return 0.25 + 1.1 * coarse * (0.55 + 0.45 * fine) * (0.8 + 0.2 * lanes);
}

/// Premultiplied emission + coverage where a ray crosses the disk plane.
float4 diskSample(float3 hit, float3 dir, float time, float energy) {
    float rc = length(hit.xz);
    if (rc < kDiskIn * 0.92 || rc > kDiskOut) return float4(0.0);

    float x = kDiskIn / rc;
    float flux = pow(x, 3.0) * max(1.0 - sqrt(x), 0.0) / 0.0567;   // peak-normalised
    float temp = 4300.0 * pow(flux, 0.25);

    float v = min(sqrt(0.5 / (rc - 1.0)), 0.7);
    float3 orbit = normalize(float3(-hit.z, 0.0, hit.x)) * v;
    float gamma = rsqrt(1.0 - v * v);
    float g = sqrt(1.0 - 1.0 / rc) / (gamma * (1.0 + dot(orbit, dir)));

    // Turbulence carried round at the local Keplerian rate; two phases cross-fade so the
    // shear never winds up into aliasing.
    // Visible spin: the inner edge turns in ~5 s, the outer edge more slowly (softened from
    // Keplerian so the cross-fade window never shears the gas into hairlines).
    const float window = 8.0;
    float omega = 1.25 * pow(kDiskIn / rc, 0.75);
    float ang = atan2(hit.z, hit.x);
    float p1 = fract(time / window), p2 = fract(time / window + 0.5);
    // The whole disk turns continuously at the outer rate; only the faster inner shear goes
    // through the cross-fade, so the pattern never visibly resets.
    const float rigid = 0.55;
    float base = ang - rigid * time;
    float shear = omega - rigid;
    float tex = mix(diskTexture(rc, base - shear * p1 * window),
                    diskTexture(rc, base - shear * p2 * window + 1.7),
                    abs(2.0 * p1 - 1.0));

    float edge = smoothstep(kDiskIn * 0.92, kDiskIn * 1.06, rc) * (1.0 - smoothstep(kDiskOut * 0.55, kDiskOut, rc));
    float alpha = clamp(edge * (0.35 + 0.6 * tex), 0.0, 0.97);
    float3 emission = blackbody(temp * g) * flux * pow(g, 4.0) * tex * 1.4 * energy;
    return float4(emission * alpha, alpha);
}

} // namespace overseer

using namespace overseer;

/// position: this pixel (points) · time: seconds · hole: singularity centre (points) ·
/// shadowR: shadow radius (points) · pan: camera pan (points, for parallax) · roll: disk tilt (rad)
/// The presence signal (Overseer/OverseerPresence.swift): energy scales the disk's light (1 = rest),
/// halo/haloStrength add a coloured ring of light just outside the shadow (0 = none). `time` is the
/// disk's own clock, which runs faster while Sidekick works.
[[ stitchable ]] half4 overseerSpace(float2 position, half4 color, float time, float2 hole,
                                     float shadowR, float2 pan, float roll,
                                     float energy, float3 halo, float haloStrength) {
    float2 o = position - hole;
    float rpx = max(length(o), 1e-3);
    float ppu = shadowR / 2.598;          // points per Schwarzschild radius (shadow = 3√3/2 Rs)
    const float D = 40.0;                 // camera distance (Rs)
    const float R = 12.0;                 // full ray integration inside this impact parameter
    float scale = ppu * D;                // points per radian of view angle
    float b = rpx / ppu;

    float3 col;
    if (b > R) {
        // Weak field: the image sits farther out than the source by α = 2/b + 15π/(16b²)
        // (Schwarzschild to second order), b being the true 3D impact parameter. Matching the
        // integrator here keeps the two regions seamless.
        float theta = atan(rpx / scale);
        float bt = D * sin(theta);
        float alpha = 2.0 / bt + 2.9452 / (bt * bt);
        float srcR = tan(max(theta - alpha, 0.0)) * scale;
        col = sky(hole + o / rpx * srcR, pan);
    } else {
        float cr = cos(roll), sr = sin(roll);
        float2 u = float2(cr * o.x + sr * o.y, -sr * o.x + cr * o.y) / scale;
        const float e = 0.17;             // camera ~10° above the disk plane
        const float3 fwd = float3(0.0, -sin(e), cos(e));
        const float3 right = float3(1.0, 0.0, 0.0);
        const float3 up = float3(0.0, cos(e), sin(e));
        float3 cam = -fwd * D;
        float3 dir = normalize(fwd + right * u.x - up * u.y);

        // Enter the integration sphere along the straight ray, pre-bent by the deflection the
        // far field would already have applied.
        float tca = dot(-cam, dir);
        float3 closest = cam + dir * tca;
        float bimp = max(length(closest), 0.05);
        float L = sqrt(max(R * R - bimp * bimp, 0.0));
        // Same force law the integrator uses (1.5·h²/r⁴), integrated from the sphere to infinity.
        float bend = (1.0 - L * (2.0 * L * L + 3.0 * bimp * bimp) / (2.0 * R * R * R)) / bimp;
        float3 pos = cam + dir * (tca - L);
        float3 v = normalize(dir - closest / bimp * bend);

        float h2 = length_squared(cross(pos, v));
        float4 disk = float4(0.0);
        bool captured = false;
        for (int i = 0; i < 260; i++) {
            float r2 = dot(pos, pos);
            float r = sqrt(r2);
            if (r < 1.0) { captured = true; break; }
            if (r > R + 0.05 && dot(pos, v) > 0.0) break;
            float dt = clamp(0.07 * r * (r - 0.9), 0.015, 0.5);
            float3 nv = v - 1.5 * h2 * pos / (r2 * r2 * r) * dt;
            float3 npos = pos + nv * dt;
            if (pos.y * npos.y < 0.0) {
                float k = pos.y / (pos.y - npos.y);
                float4 d = diskSample(mix(pos, npos, k), normalize(nv), time, energy);
                disk.rgb += (1.0 - disk.a) * d.rgb;
                disk.a += (1.0 - disk.a) * d.a;
                if (disk.a > 0.98) break;
            }
            pos = npos;
            v = nv;
        }

        float3 bg = float3(0.0);
        if (!captured) {
            float3 vn = normalize(v);
            float3 perp = pos - vn * dot(pos, vn);           // exit: the far field bends it again
            float pl = length(perp);
            if (pl > 1e-3) vn = normalize(vn - perp / pl * bend);
            float fz = max(dot(vn, fwd), 0.05);
            float2 su = float2(dot(vn, right), -dot(vn, up)) / fz;
            float2 so = float2(cr * su.x - sr * su.y, sr * su.x + cr * su.y) * scale;
            // Rays bent past ~70° sample sky far from the hole; fade them so the thin photon
            // ring doesn't sparkle with unrelated stars.
            bg = sky(hole + so, pan) * smoothstep(0.05, 0.35, dot(normalize(v), fwd));
        }
        col = bg * (1.0 - disk.a) + disk.rgb;
    }

    // Lens bloom from the disk's light (what a camera would record), kept out of the shadow.
    float bloom = exp(-max(rpx - shadowR * 1.5, 0.0) / (shadowR * 2.2));
    col += float3(1.0, 0.62, 0.32) * 0.012 * bloom * smoothstep(shadowR * 0.95, shadowR * 1.6, rpx);

    // The presence halo: a soft ring hugging the photon ring plus a faint wide glow, never inside
    // the shadow, so the hole stays black and the state reads as light around it.
    if (haloStrength > 0.001) {
        float outside = smoothstep(shadowR * 0.92, shadowR * 1.08, rpx);
        float ring = exp(-pow((rpx - shadowR * 1.18) / (shadowR * 0.42), 2.0));
        float wide = exp(-max(rpx - shadowR, 0.0) / (shadowR * 2.0));
        col += halo * haloStrength * outside * (0.6 * ring + 0.1 * wide);
    }

    // Filmic exposure on luminance (keeps the disk's colour instead of clipping it to white),
    // with only the hottest highlights rolling off toward white.
    float lum = max(dot(col, float3(0.2126, 0.7152, 0.0722)), 1e-5);
    float mapped = 1.0 - exp(-lum * 1.35);
    col = col * (mapped / lum);
    col = mix(col, float3(mapped), smoothstep(0.75, 1.0, mapped) * 0.6);
    col = min(col, float3(1.0));
    return half4(half3(col), 1.0h);
}
