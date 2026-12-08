//
//  StarchartBodies.metal
//  Sentient OS macOS
//
//  The faces of the Starchart's stars and planets, painted per pixel inside each body's disc by
//  SkyRenderer (GraphicsContext fills with Shading.shader). Each planet is modelled on a real one
//  (StarchartBodies.swift, `RealPlanet.shader`): Jupiter's belts and Great Red Spot, Saturn's
//  rings with the Cassini Division, Uranus on its side with faint rings, Neptune's blue and dark
//  spot, Earth's oceans, continents, ice and clouds, Mars with its polar caps, Venus's clouds,
//  Pluto's bright heart, the lava world 55 Cancri e, the near-black TrES-2b, and more. Surfaces turn
//  with the body's spin and are lit from its star with a soft terminator. Stars are blackbody
//  discs with limb darkening, convection cells sized to their class, and starspots on active ones.
//  Only pixels inside a body are shaded, so the cost is small.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace bodies {

float hash13(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

float noise3(float3 p) {
    float3 i = floor(p), f = fract(p);
    float3 u = f * f * (3.0 - 2.0 * f);
    float a = hash13(i), b = hash13(i + float3(1, 0, 0));
    float c = hash13(i + float3(0, 1, 0)), d = hash13(i + float3(1, 1, 0));
    float e = hash13(i + float3(0, 0, 1)), f1 = hash13(i + float3(1, 0, 1));
    float g = hash13(i + float3(0, 1, 1)), h = hash13(i + float3(1, 1, 1));
    return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y), mix(mix(e, f1, u.x), mix(g, h, u.x), u.y), u.z);
}

float fbm3(float3 p, int octaves) {
    float s = 0.0, a = 0.5, n = 0.0;
    for (int i = 0; i < octaves; i++) {
        s += a * noise3(p);
        n += a;
        p = p * 2.03 + float3(1.7, 9.2, 4.1);
        a *= 0.5;
    }
    return s / n;
}

float2 rotate(float2 p, float a) {
    float c = cos(a), s = sin(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

/// Belts and zones of a gas giant: latitude bands, wavy with turbulence.
float bands(float lat, float3 q, float count, float turbulence) {
    float w = fbm3(q * float3(2.0, 9.0, 2.0), 3) - 0.5;
    return 0.5 + 0.5 * sin((lat + w * turbulence) * count * M_PI_F);
}

/// A spot on the turning surface at latitude `lat0`, longitude `lon0` (radians), size w×h.
float spot(float lat, float lon, float lat0, float lon0, float w, float h) {
    float dl = lon - lon0;
    dl = dl - 2.0 * M_PI_F * floor((dl + M_PI_F) / (2.0 * M_PI_F));
    float2 e = float2(dl / w, (lat - lat0) / h);
    return 1.0 - smoothstep(0.6, 1.0, length(e));
}

struct Surface { float3 albedo; float3 emission; float3 atmosphere; float limb; };

Surface paint(int kind, float3 q, float lat, float lon) {
    Surface s;
    s.emission = float3(0.0);
    s.atmosphere = float3(0.0);
    s.limb = 0.25;
    switch (kind) {
    case 0: {   // Mercury: grey, cratered
        float n = fbm3(q * 5.0, 4);
        float craters = smoothstep(0.62, 0.72, noise3(q * 11.0)) * 0.25;
        s.albedo = float3(0.55, 0.53, 0.50) * (0.75 + 0.45 * n - craters);
        break; }
    case 1: {   // Venus: unbroken sulphuric clouds, faint chevrons
        float n = fbm3(q * float3(2.5, 6.0, 2.5) + float3(0, lat * 2.0, 0), 4);
        s.albedo = mix(float3(0.88, 0.76, 0.52), float3(0.98, 0.92, 0.74), n);
        s.atmosphere = float3(1.0, 0.9, 0.6) * 0.5;
        s.limb = 0.35;
        break; }
    case 2: {   // Earth: oceans, continents, ice caps, clouds
        float land = fbm3(q * 1.9 + 3.0, 5);
        float3 ocean = float3(0.04, 0.14, 0.38);
        float3 ground = mix(float3(0.20, 0.34, 0.14), float3(0.55, 0.45, 0.30), smoothstep(0.55, 0.7, fbm3(q * 4.0, 3)));
        float3 c = mix(ocean, ground, smoothstep(0.52, 0.55, land));
        c = mix(c, float3(0.92, 0.95, 1.0), smoothstep(0.78, 0.86, abs(lat) / (M_PI_F / 2)));
        float cloud = smoothstep(0.52, 0.72, fbm3(q * float3(3.0, 6.0, 3.0) + 11.0, 5));
        s.albedo = mix(c, float3(1.0), cloud * 0.85);
        s.atmosphere = float3(0.35, 0.6, 1.0) * 0.7;
        s.limb = 0.2;
        break; }
    case 3: {   // Mars: rust, dark plains, polar caps
        float n = fbm3(q * 3.0, 5);
        float3 c = mix(float3(0.45, 0.22, 0.13), float3(0.80, 0.42, 0.22), smoothstep(0.35, 0.6, n));
        c = mix(c, float3(0.95, 0.93, 0.9), smoothstep(0.86, 0.92, abs(lat) / (M_PI_F / 2)));
        s.albedo = c;
        s.atmosphere = float3(0.9, 0.6, 0.45) * 0.15;
        break; }
    case 4: {   // Jupiter: belts and zones, the Great Red Spot
        float b = bands(lat, q, 7.0, 0.45);
        float3 c = mix(float3(0.62, 0.42, 0.28), float3(0.93, 0.87, 0.76), b);
        c = mix(c, float3(0.95, 0.92, 0.86), smoothstep(0.7, 0.95, abs(lat) / (M_PI_F / 2)) * 0.3);
        float grs = spot(lat, lon, 0.38, 0.6, 0.42, 0.15);
        s.albedo = mix(c, float3(0.78, 0.36, 0.22), grs);
        s.limb = 0.45;
        break; }
    case 5: {   // Saturn: muted gold bands
        float b = bands(lat, q, 6.0, 0.2);
        s.albedo = mix(float3(0.80, 0.68, 0.45), float3(0.95, 0.88, 0.66), b);
        s.limb = 0.45;
        break; }
    case 6: {   // Uranus: pale cyan haze, almost featureless
        float b = bands(lat, q, 4.0, 0.1);
        s.albedo = mix(float3(0.58, 0.83, 0.88), float3(0.68, 0.90, 0.93), b * 0.6);
        s.atmosphere = float3(0.6, 0.9, 1.0) * 0.4;
        s.limb = 0.5;
        break; }
    case 7: {   // Neptune: deep blue, a dark spot, white streaks
        float b = bands(lat, q, 5.0, 0.3);
        float3 c = mix(float3(0.16, 0.30, 0.78), float3(0.26, 0.44, 0.95), b);
        c = mix(c, float3(0.06, 0.12, 0.40), spot(lat, lon, 0.32, -1.2, 0.35, 0.12));
        float streak = smoothstep(0.7, 0.8, fbm3(q * float3(1.5, 14.0, 1.5), 3));
        s.albedo = mix(c, float3(0.9, 0.95, 1.0), streak * 0.7);
        s.atmosphere = float3(0.4, 0.6, 1.0) * 0.5;
        s.limb = 0.5;
        break; }
    case 8: {   // Pluto: beige and dark red regions, the bright heart (Tombaugh Regio)
        float n = fbm3(q * 3.0, 4);
        float3 c = mix(float3(0.42, 0.24, 0.17), float3(0.82, 0.70, 0.56), smoothstep(0.4, 0.6, n));
        float heart = max(spot(lat, lon, -0.1, 0.25, 0.55, 0.45), spot(lat, lon, 0.15, -0.15, 0.4, 0.35));
        s.albedo = mix(c, float3(0.97, 0.94, 0.9), heart);
        break; }
    case 9: {   // Ceres: dark grey, craters, bright salt spots (Occator)
        float n = fbm3(q * 6.0, 4);
        float3 c = float3(0.38, 0.37, 0.35) * (0.8 + 0.4 * n);
        float salt = spot(lat, lon, 0.35, 1.1, 0.12, 0.08);
        s.albedo = mix(c, float3(0.95), salt);
        break; }
    case 10: {  // Eris: bright frost
        s.albedo = float3(0.90, 0.90, 0.92) * (0.9 + 0.15 * fbm3(q * 4.0, 3));
        break; }
    case 11: {  // Makemake: reddish-brown, mottled
        float n = fbm3(q * 3.5, 4);
        s.albedo = mix(float3(0.62, 0.38, 0.28), float3(0.88, 0.64, 0.50), n);
        break; }
    case 12: {  // HD 189733 b: deep cobalt blue (silicate haze)
        float b = bands(lat, q, 5.0, 0.6);
        s.albedo = mix(float3(0.08, 0.18, 0.62), float3(0.22, 0.40, 0.95), b);
        s.atmosphere = float3(0.3, 0.5, 1.0) * 0.6;
        s.limb = 0.45;
        break; }
    case 13: {  // 55 Cancri e: dark crust over glowing magma
        float n = fbm3(q * 4.0, 5);
        float crack = 1.0 - smoothstep(0.0, 0.05, abs(n - 0.5));
        s.albedo = float3(0.10, 0.07, 0.06);
        s.emission = float3(1.0, 0.38, 0.08) * (crack * 1.3 + 0.12 * smoothstep(0.55, 0.8, n));
        break; }
    case 14: {  // Kepler-7b: bright reflective clouds
        float b = bands(lat, q, 6.0, 0.3);
        s.albedo = mix(float3(0.85, 0.82, 0.74), float3(1.0, 0.98, 0.94), b);
        s.limb = 0.4;
        break; }
    default: {  // TrES-2b: darker than coal, a faint red thermal glow
        float n = fbm3(q * 3.0, 3);
        s.albedo = float3(0.035, 0.03, 0.03);
        s.emission = float3(0.42, 0.07, 0.04) * (0.4 + 0.6 * n);
        s.limb = 0.3;
        break; }
    }
    return s;
}

} // namespace bodies

using namespace bodies;

/// A planet. body: centre (points) and radius (points), w unused · light: unit direction to its
/// star on screen · kind: RealPlanet.shader · spin: rotation angle · tilt: axial tilt on screen
/// (radians) · rings: 0 none, 1 Saturn's, 2 Uranus's faint ones · alpha: overall opacity.
[[ stitchable ]] half4 planetSurface(float2 position, float4 body, float2 light, float kind,
                                     float spin, float tilt, float rings, float alpha) {
    float R = max(body.z, 0.5);
    float2 p = rotate((position - body.xy) / R, -tilt);
    float2 l2 = rotate(light, -tilt);
    float3 L = normalize(float3(l2.x, l2.y, 0.45));
    float r2 = dot(p, p);
    float aa = 1.4 / R;

    // Rings: a thin disk in the equatorial plane, seen opened by 0.3 (front half drawn over the
    // planet, back half hidden behind it).
    float4 ring = float4(0.0);
    if (rings > 0.5) {
        float open = 0.30;
        float rr = length(float2(p.x, p.y / open));
        bool saturn = rings < 1.5;
        float inner = saturn ? 1.24 : 1.55, outerR = saturn ? 2.25 : 2.0;
        if (rr > inner && rr < outerR) {
            float k = (rr - inner) / (outerR - inner);
            float density;
            if (saturn) {
                float grain = 0.75 + 0.25 * sin(rr * 90.0) * sin(rr * 37.0);
                float cassini = smoothstep(0.015, 0.0, abs(k - 0.68) - 0.025);   // the Cassini Division
                float cring = k < 0.18 ? 0.45 : 1.0;                               // the faint C ring
                density = grain * (1.0 - cassini) * cring * smoothstep(0.0, 0.03, k) * smoothstep(1.0, 0.95, k);
            } else {
                density = 0.35 * smoothstep(0.02, 0.0, abs(fract(k * 4.0) - 0.5) - 0.06);
            }
            float lit = 0.55 + 0.45 * max(dot(float3(0, 1, 0), -L), 0.0) + 0.3 * max(L.x * sign(p.x), 0.0);
            float3 c = saturn ? float3(0.90, 0.82, 0.64) : float3(0.75, 0.85, 0.9);
            float a = clamp(density * (saturn ? 0.9 : 0.5), 0.0, 1.0);
            ring = float4(c * lit * a, a);
        }
    }
    bool ringInFront = p.y > 0.0;

    float4 col = float4(0.0);
    if (r2 < (1.0 + aa) * (1.0 + aa)) {
        float z = sqrt(max(1.0 - r2, 0.0));
        float3 n = float3(p, z);
        // Turn the surface: rotate about the polar (screen-vertical) axis.
        float cs = cos(spin), sn = sin(spin);
        float3 q = float3(n.x * cs + n.z * sn, n.y, -n.x * sn + n.z * cs);
        float lat = asin(clamp(-n.y, -1.0, 1.0));
        float lon = atan2(q.x, q.z);
        Surface s = paint(int(kind + 0.5), q, lat, lon);

        float ndl = dot(n, L);
        float day = smoothstep(-0.08, 0.35, ndl) * (0.25 + 0.75 * max(ndl, 0.0));
        float limb = mix(1.0, 0.55 + 0.45 * z, s.limb);
        float3 c = s.albedo * (0.03 + 1.05 * day) * limb + s.emission;
        // Atmosphere: a lit haze around the limb on the day side.
        c += s.atmosphere * pow(1.0 - z, 2.5) * smoothstep(-0.25, 0.4, ndl);
        // Saturn's rings cast a band of shadow across the planet just off the equator.
        if (rings > 0.5 && rings < 1.5) {
            float sh = smoothstep(0.03, 0.0, abs(n.y - 0.14) - 0.04);
            c *= 1.0 - 0.45 * sh * step(0.0, ndl);
        }
        float cover = 1.0 - smoothstep(1.0 - aa, 1.0, sqrt(r2));
        col = float4(min(c, float3(1.2)) * cover, cover);
    }
    // Composite: back ring, planet, front ring.
    float4 outc = col;
    if (ring.a > 0.0) {
        outc = ringInFront ? ring + col * (1.0 - ring.a) : col + ring * (1.0 - col.a);
    }
    return half4(outc * alpha);
}

/// A star's face. body: centre and radius (points) · color: blackbody colour at its temperature ·
/// cells: convection cells across the disc · activity: starspots 0…1 · time: seconds ·
/// seed: per-star offset · alpha: opacity.
[[ stitchable ]] half4 starSurface(float2 position, float4 body, float3 color, float cells,
                                   float activity, float time, float seed, float alpha) {
    float R = max(body.z, 0.5);
    float2 p = (position - body.xy) / R;
    float r2 = dot(p, p);
    float aa = 1.4 / R;
    if (r2 > (1.0 + aa) * (1.0 + aa)) return half4(0.0h);
    float mu = sqrt(max(1.0 - r2, 0.0));
    float3 n = float3(p, mu);
    float spin = time * 0.04 + seed;
    float cs = cos(spin), sn = sin(spin);
    float3 q = float3(n.x * cs + n.z * sn, n.y, -n.x * sn + n.z * cs);

    // Limb darkening (quadratic law) — the edge is cooler and dimmer, and redder.
    float u = 1.0 - mu;
    float I = 1.0 - 0.55 * u - 0.2 * u * u;
    float3 c = color * float3(1.0, 0.9 + 0.1 * mu, 0.78 + 0.22 * mu);

    // Convection: granules on Sun-like stars, a few giant cells on red supergiants.
    float g = noise3(q * cells * 1.6 + float3(0, 0, time * 0.06 + seed));
    float g2 = noise3(q * cells * 4.1 + float3(seed, time * 0.09, 0));
    float contrast = cells < 5.0 ? 0.4 : (cells > 12.0 ? 0.05 : 0.12);
    I *= 1.0 - contrast * 0.5 + contrast * (0.7 * g + 0.3 * g2);

    // Starspots on cool, active stars.
    if (activity > 0.0) {
        // Small dark umbrae in the active latitudes (a band either side of the equator).
        float field = noise3(q * 13.0 + seed * 3.0) * noise3(q * 4.0 - seed);
        float sp = smoothstep(0.56 - 0.1 * activity, 0.62 - 0.1 * activity, field);
        float band = smoothstep(0.05, 0.2, abs(n.y)) * smoothstep(0.6, 0.4, abs(n.y));
        I *= 1.0 - 0.65 * sp * band * min(activity * 1.4, 1.0);
        c = mix(c, c * float3(1.0, 0.7, 0.5), sp * band * 0.5);   // umbrae are cooler, so redder
    }

    float cover = 1.0 - smoothstep(1.0 - aa, 1.0, sqrt(r2));
    // Self-luminous: the centre of the disc runs hot toward white.
    float3 hot = mix(c, float3(1.0), 0.35 * mu * mu);
    float3 lightc = min(hot * I * 1.3, float3(1.0));
    return half4(half3(lightc * cover * alpha), half(cover * alpha));
}
