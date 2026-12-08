// Native adaptation of UImaxxing™ — © 2026 Yogi Suria. All rights reserved.
// See UImaxxing-LICENSE.txt. provenance-mark: uim1-1ea983e5.58b08b0e
#include <metal_stdlib>
using namespace metal;

namespace palmi_launch {
constant int MAX_RIPPLES = 6;

struct Vertex { float3 position; float3 normal; };
struct Frame {
    float4 rotation;       // unit quaternion (xyz, w)
    float4 layout;         // clip-space scale XY and vertical offset, elapsed seconds
    float4 expression;     // eye opening, gaze XY
    float4 touch;          // location in screen radii, pressure, primary wave progress
    float4 mood;           // x = smile, y = eye bandage (0..1), z = dizzy, w = mouth bandage (0..1)
    float4 light;          // view-space light direction and active ripple envelope
    float4 halfway;
    float4 tone;
    float4 finish;
    float4 pattern;        // scale, drift speed, microdot intensity, surface style index
    float4 base;           // base RGB, custom flag
    float4 accent;         // accent RGB, color mode index
    float4 face;
    float4 smile;
    float4 feature;        // rgb = eye/mouth color, w = key light angle (radians)
    float4 lightTint;      // rgb = key light tint, w = key light intensity
    float4 ripples[MAX_RIPPLES]; // xy = center, z = progress (0..1), w = envelope gate
};
struct Surface {
    float4 clip [[position]];
    float3 model;
    float3 normal;
    float3 objectNormal;
    float2 screenPoint;
};
float3 rotate(float3 v, float4 q) {
    return v + 2.0f * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

float3 hash33(float3 p) {
    p = fract(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

float3 spectrumRainbow(float phase) {
    return saturate(0.52 + 0.48 * cos(6.2831853 * (phase + float3(0.0, 0.33, 0.67))));
}

float3 sampleMultiColor(int colorMode, float phase, float detail, float viewZ, float time) {
    if (colorMode == 1) {
        // PC-case ARGB full-spectrum continuous rainbow
        float3 c1 = spectrumRainbow(phase);
        float3 c2 = spectrumRainbow(phase + 0.16);
        float3 mixed = mix(c1, c2, detail * 0.45);
        float luma = dot(mixed, float3(0.299, 0.587, 0.114));
        return saturate(mix(float3(luma), mixed, 1.18) + detail * 0.12);
    }
    if (colorMode == 2) {
        // Multi-stop Aurora (deep indigo -> electric cyan -> mint -> ultraviolet)
        const float3 stops[4] = {
            float3(0.09, 0.13, 0.38),
            float3(0.02, 0.78, 0.74),
            float3(0.28, 0.96, 0.64),
            float3(0.64, 0.30, 0.96)
        };
        float u = fract(phase) * 4.0;
        int i = int(u) & 3;
        float3 c = mix(stops[i], stops[(i + 1) & 3], smoothstep(0.0, 1.0, fract(u)));
        return saturate(c + float3(0.18, 0.42, 0.36) * detail * 0.55);
    }
    if (colorMode == 3) {
        // Thin-film Iridescent Pearl (angle-dependent spectral interference)
        float fresnel = pow(1.0 - saturate(viewZ), 1.45);
        float film = phase * 0.85 + fresnel * 1.15 + time * 0.05;
        float3 pearl = 0.74 + 0.26 * cos(6.2831853 * (film + float3(0.04, 0.36, 0.68)));
        float3 sheen = 0.62 + 0.38 * cos(6.2831853 * (film * 1.6 + 0.25 + float3(0.1, 0.42, 0.74)));
        return saturate(mix(pearl, sheen, saturate(detail * 0.65 + fresnel * 0.45)));
    }
    if (colorMode == 4) {
        // Cyber Neon (obsidian base + multi-hue electric energy veins)
        float3 baseDark = float3(0.06, 0.05, 0.15) + 0.05 * spectrumRainbow(phase * 0.5);
        float3 cyan = float3(0.0, 0.95, 1.0);
        float3 magenta = float3(1.0, 0.16, 0.74);
        float3 violet = float3(0.58, 0.28, 1.0);
        float u = fract(phase) * 3.0;
        float3 neon = u < 1.0 ? mix(cyan, magenta, smoothstep(0.0, 1.0, u))
                    : (u < 2.0 ? mix(magenta, violet, smoothstep(0.0, 1.0, u - 1.0))
                               : mix(violet, cyan, smoothstep(0.0, 1.0, u - 2.0)));
        float vein = smoothstep(0.28, 0.88, detail);
        return saturate(mix(baseDark, neon, vein * 0.92) + neon * pow(vein, 2.5) * 0.32);
    }
    // Sunset / Molten Gold (ruby -> tangerine -> gold -> twilight violet)
    const float3 stops[4] = {
        float3(0.62, 0.14, 0.26),
        float3(0.99, 0.42, 0.20),
        float3(1.00, 0.83, 0.42),
        float3(0.56, 0.27, 0.76)
    };
    float u = fract(phase) * 4.0;
    int i = int(u) & 3;
    float3 c = mix(stops[i], stops[(i + 1) & 3], smoothstep(0.0, 1.0, fract(u)));
    return saturate(c + float3(0.28, 0.20, 0.08) * detail * 0.45);
}

} // namespace palmi_launch
using namespace palmi_launch;

vertex Surface launchFaceVertex(uint id [[vertex_id]], constant Vertex *mesh [[buffer(0)]],
                                constant Frame &frame [[buffer(1)]]) {
    Vertex v = mesh[id];
    float3 rotated = rotate(v.position, frame.rotation);
    // Orthographic projection keeps the front view on the icon's design grid.
    return {float4(rotated.xy * frame.layout.xy + float2(0, frame.layout.z),
                   0.5 - rotated.z * 0.32, 1),
            v.position, rotate(v.normal, frame.rotation), v.normal, rotated.xy * float2(1,-1)};
}

constexpr sampler latticeSampler(coord::normalized, address::repeat, filter::linear);
float noiseAt(texture3d<float> lattice, float3 p) {
    float3 f = fract(p);
    float3 smoothF = f * f * (3.0 - 2.0 * f);
    return lattice.sample(latticeSampler, (floor(p) + smoothF + 0.5) / 32.0, level(0)).r;
}

// Evaluates one of the 5 surface pattern operators:
// 0 = fluid (domain-warped nebula), 1 = prism (ARGB sweeping beams),
// 2 = aurora (curtain ribbons), 3 = caustics (interfering wave filaments),
// 4 = mosaic (faceted crystal cells).
float3 evaluateSurface(texture3d<float> lattice, float3 p, float3 viewNormal,
                       float time, float stir, constant Frame &frame, thread float3 &normalPerturb) {
    normalPerturb = float3(0.0);
    int style = int(round(frame.pattern.w));
    int colorMode = int(round(frame.accent.w));
    float scale = frame.pattern.x;
    float speed = frame.pattern.y;
    float t = time * (speed * 0.07);

    float3 q = p * scale;
    if (stir > 0.002) {
        float3 flow = q * 1.6 + time * 0.5;
        q += (float3(noiseAt(lattice, flow), noiseAt(lattice, flow + 4.1), noiseAt(lattice, flow + 8.3)) - 0.5) * 0.5 * stir;
    }

    // Classic fluid glaze path: preserve exact original appearance for duo + fluid.
    if (style == 0) {
        float3 w = q * 0.6 + float3(0, t, 0);
        float3 fold = float3(noiseAt(lattice, w), noiseAt(lattice, w + 5.2), noiseAt(lattice, w + 9.1)) - 0.5;
        float3 field = q * float3(0.3, 0.55, 0.3) + fold * 0.9 + float3(t, 0, -t);
        float f = noiseAt(lattice, field) * 0.5;
        field = field * 2.02 + 11.3;
        f += noiseAt(lattice, field) * 0.25 + noiseAt(lattice, field * 2.02 + 11.3) * 0.125;

        float3 gaps = q * float3(0.36, 0.6, 0.36) - fold + 3.7 + float3(0, -t, t);
        float g = (noiseAt(lattice, gaps) * 0.5 + noiseAt(lattice, gaps * 2.02 + 11.3) * 0.25) / 0.857;
        float gapMask = smoothstep(0.46, 0.80, g);

        if (colorMode == 0) {
            const float3 ramp[] = {
                float3(0.87,0.98,1), float3(0.36,0.81,0.98), float3(0.22,0.53,0.97),
                float3(0.72,0.93,1), float3(0.92,0.98,1), float3(0.56,0.75,1), float3(0.36,0.81,0.98)
            };
            float x = clamp((f - 0.3) * 15.0, 0.0, 5.999);
            int i = int(x);
            float3 c = mix(ramp[i], ramp[i + 1], smoothstep(0.0, 1.0, fract(x)));
            if (frame.base.w > 0.5) {
                const float weights[] = {0.86, 0.40, 0.0, 0.72, 1.0, 0.30, 0.40};
                float blend = mix(weights[i], weights[i + 1], smoothstep(0.0, 1.0, fract(x)));
                c = mix(frame.base.rgb, frame.accent.rgb, blend);
            }
            return mix(c, frame.base.w > 0.5 ? frame.accent.rgb : float3(0.92, 0.98, 1.0),
                       gapMask * 0.24 * (1.0 - 0.7 * stir));
        }

        float phase = fract(f * 2.4 + t * 0.85 + dot(fold, float3(0.35)));
        return sampleMultiColor(colorMode, phase, gapMask, viewNormal.z, time);
    }

    float phase = 0.0;
    float detail = 0.0;

    if (style == 1) {
        // Prism: seamless rotary + radial energy sweep (integer angular wrap, no atan2 seam or center pinch)
        float spin = time * speed * 0.26;
        float radius = length(q.xy);
        float angle = atan2(q.y, q.x) / 6.2831853; // wraps by exact 1.0 across -X axis
        float warp = (noiseAt(lattice, q * 0.85 + float3(0, 0, t * 1.4)) - 0.5) * 0.22;
        float centerMask = smoothstep(0.0, 0.38, radius);
        // Smooth rotating directional wave near center + seamless integer-harmonic sweep outward
        float2 rotDir = float2(cos(spin * 2.2), sin(spin * 2.2));
        float linearSweep = dot(q.xy, rotDir) * 0.42 - spin * 0.35 + q.z * 0.24 + warp;
        float angularSweep = angle - spin * 0.35 + radius * 0.38 + q.z * 0.22 + warp;
        // Blend smoothly in complex/circular phase space to avoid any discontinuity
        float2 pLin = float2(cos(6.2831853 * linearSweep), sin(6.2831853 * linearSweep));
        float2 pAng = float2(cos(6.2831853 * angularSweep), sin(6.2831853 * angularSweep));
        float2 pMix = mix(pLin, pAng, centerMask);
        phase = fract(atan2(pMix.y, pMix.x) / 6.2831853);

        float beamA = 0.5 + 0.5 * sin(6.2831853 * (angle * 2.0 - spin * 0.6 + radius * 0.55));
        float beamB = 0.5 + 0.5 * sin(6.2831853 * (radius * 1.6 - spin * 0.85 + warp * 2.0));
        detail = saturate(pow(beamA, 2.0) * 0.58 * centerMask + pow(beamB, 2.2) * 0.52);
        normalPerturb = float3(cos(6.2831853 * (angle * 2.0 - spin * 0.6)), sin(6.2831853 * (angle * 2.0 - spin * 0.6)), 0.0) * 0.03 * centerMask;
    } else if (style == 2) {
        // Aurora curtains: sweeping silk-like vertical/diagonal interference ribbons
        float drift = time * speed * 0.22;
        float n1 = noiseAt(lattice, float3(q.x * 0.7 + drift * 0.35, q.y * 0.25, q.z * 0.5 + drift * 0.2));
        float n2 = noiseAt(lattice, float3(q.x * 1.5 - drift * 0.45, q.y * 0.45 + 3.1, q.z * 0.7));
        float curtain = sin(q.x * 3.2 + n1 * 4.2 - drift * 1.4 + q.y * 0.9);
        float ribbon = exp(-abs(curtain) * 2.8);
        float subCurtain = sin(q.x * 5.8 - n2 * 3.6 + drift * 1.1 - q.y * 0.6);
        float subRibbon = exp(-abs(subCurtain) * 3.6);
        phase = fract(q.x * 0.28 + n1 * 0.55 - drift * 0.18 + q.y * 0.16);
        detail = saturate(ribbon * 0.78 + subRibbon * 0.45);
        normalPerturb = float3(curtain * 0.04, subCurtain * 0.02, 0.0);
    } else if (style == 3) {
        // Caustics: interfering 3-source concentric liquid-light filaments
        float wt = time * speed * 0.55;
        float2 c1 = float2(sin(wt * 0.41) * 0.65, cos(wt * 0.37) * 0.55);
        float2 c2 = float2(cos(wt * 0.33 + 2.1) * 0.70, sin(wt * 0.47 + 1.2) * 0.60);
        float2 c3 = float2(sin(wt * 0.29 + 4.2) * 0.55, cos(wt * 0.51 + 3.1) * 0.65);
        float w1 = sin(length(q.xy - c1) * 8.5 - wt * 1.7 + q.z * 2.0);
        float w2 = sin(length(q.xy - c2) * 7.8 - wt * 1.45 - q.z * 1.5);
        float w3 = sin(length(q.xy - c3) * 9.2 - wt * 1.9 + q.z * 1.2);
        float interference = (w1 + w2 + w3) / 3.0;
        float filament = pow(saturate(1.0 - abs(interference) * 1.85), 2.2);
        phase = fract(0.5 + interference * 0.42 + wt * 0.08 + length(q.xy) * 0.18);
        detail = saturate(filament * 1.15);
        normalPerturb = float3(w1 - w2, w2 - w3, 0.0) * 0.032;
    } else {
        // Mosaic: faceted Voronoi crystal prism tiles
        float3 cellPos = q * 2.45 + float3(t * 0.9, -t * 0.6, t * 0.5);
        float3 cellBase = floor(cellPos);
        float3 cellFrac = fract(cellPos);
        float minD1 = 8.0;
        float minD2 = 8.0;
        float3 bestID = float3(0.0);
        float3 bestOffset = float3(0.0);
        for (int z = -1; z <= 1; ++z) {
            for (int y = -1; y <= 1; ++y) {
                for (int x = -1; x <= 1; ++x) {
                    float3 neighbor = float3(float(x), float(y), float(z));
                    float3 id = cellBase + neighbor;
                    float3 rnd = hash33(id);
                    float3 pt = neighbor + 0.5 + 0.36 * sin(time * speed * 0.35 + 6.2831853 * rnd) - cellFrac;
                    float d = dot(pt, pt);
                    if (d < minD1) {
                        minD2 = minD1;
                        minD1 = d;
                        bestID = rnd;
                        bestOffset = pt;
                    } else if (d < minD2) {
                        minD2 = d;
                    }
                }
            }
        }
        float edge = 1.0 - smoothstep(0.02, 0.22, sqrt(minD2) - sqrt(minD1));
        phase = fract(bestID.x + bestID.y * 0.37 + time * speed * 0.06);
        detail = saturate(edge * 0.95 + (1.0 - saturate(sqrt(minD1))) * 0.25);
        normalPerturb = float3(bestOffset.xy, 0.0) * 0.14;
    }

    if (colorMode == 0) {
        float3 baseRGB = frame.base.w > 0.5 ? frame.base.rgb : float3(0.22, 0.53, 0.97);
        float3 accentRGB = frame.base.w > 0.5 ? frame.accent.rgb : float3(0.87, 0.98, 1.0);
        float blend = 0.5 + 0.5 * sin(6.2831853 * phase);
        float3 c = mix(baseRGB, accentRGB, smoothstep(0.08, 0.92, blend));
        return saturate(mix(c, accentRGB * 1.12, detail * 0.42 * (1.0 - 0.5 * stir)));
    }

    return sampleMultiColor(colorMode, phase, detail, viewNormal.z, time);
}

float capsule(float2 p, float2 halfSize) {
    float r = min(halfSize.x,halfSize.y);
    float2 q = abs(p) - halfSize + r;
    return length(max(q,0.0)) + min(max(q.x,q.y),0.0) - r;
}
float inkAt(float distance) {
    float aa = max(fwidth(distance), 0.55);
    return 1.0 - smoothstep(-aa, aa, distance);
}

// Evaluates a soft, 3D-surface-integrated plaster strip in Palmi's 1024-unit face grid.
// Returns (alpha, shadow) and writes lit plaster color + subtle bevel normal offset.
float2 evaluateBandage(float2 p, float2 center, float2 halfSize, float angle, float opacity,
                       float3 surfaceNormal, float3 lightDir, float3 lightTint, float lightBrightness,
                       thread float3 &plasterColor) {
    if (opacity <= 0.001) return float2(0.0);
    float c = cos(angle);
    float s = sin(angle);
    float2 rel = p - center;
    float2 q = float2(c * rel.x - s * rel.y, s * rel.x + c * rel.y);

    // Slight pop-in scale as opacity rises
    float scale = mix(1.08, 1.0, smoothstep(0.0, 0.85, opacity));
    q /= scale;

    float d = capsule(q, halfSize);
    float aa = max(fwidth(d), 0.75);
    float mask = (1.0 - smoothstep(-aa, aa, d)) * opacity;

    // Soft contact shadow cast onto Palmi's glossy skin just outside the plaster edge
    float shadow = (1.0 - smoothstep(0.0, 14.0, max(d, 0.0))) * (1.0 - smoothstep(-aa, aa, -d)) * 0.28 * opacity;
    if (mask <= 0.001) return float2(0.0, shadow);

    // Subtle raised bevel shading near the perimeter
    float edgeBevel = smoothstep(-10.0, 0.0, d);
    float2 grad = normalize(q / max(halfSize, float2(1.0)) + float2(1e-4));
    float2 worldGrad = float2(c * grad.x + s * grad.y, -s * grad.x + c * grad.y);
    float3 bn = normalize(surfaceNormal + float3(worldGrad.x, -worldGrad.y, 0.0) * edgeBevel * 0.22);

    // Warm matte plaster base with fine woven fabric micro-grain
    float weave = (sin(q.x * 0.75) * sin(q.y * 0.75)) * 0.012;
    float3 basePlaster = float3(0.955, 0.902, 0.825) + weave;

    // Soft center gauze pad (recessed border + slightly brighter matte cloth)
    float2 padHalf = float2(halfSize.x * 0.31, halfSize.y * 0.74);
    float padDist = capsule(q, padHalf);
    float padMask = 1.0 - smoothstep(-aa, aa, padDist);
    float padSeam = exp(-abs(padDist) * 0.45) * 0.085;
    float3 padColor = float3(0.992, 0.976, 0.948) + weave * 0.6;
    float3 albedo = mix(basePlaster, padColor, padMask) - padSeam;

    // Delicate perforated breathable dimples on left & right wings
    float wingX = abs(q.x) - halfSize.x * 0.54;
    float wingSpan = halfSize.x * 0.22;
    float holeMask = 0.0;
    if (wingX > -wingSpan * 0.3 && wingX < wingSpan * 1.45 && abs(q.y) < halfSize.y * 0.65) {
        float2 cell = float2(wingX / max(wingSpan * 0.55, 1.0), q.y / max(halfSize.y * 0.44, 1.0));
        float2 gridIdx = round(cell);
        if (gridIdx.x >= 0.0 && gridIdx.x <= 1.0 && abs(gridIdx.y) <= 0.55) {
            float2 holeCenter = float2(gridIdx.x * wingSpan * 0.55, (q.y >= 0.0 ? 1.0 : -1.0) * halfSize.y * 0.34);
            float hd = length(float2(wingX, q.y) - holeCenter) - max(2.2, halfSize.y * 0.085);
            holeMask = 1.0 - smoothstep(-aa, aa, hd);
        }
    }
    albedo = mix(albedo, float3(0.68, 0.57, 0.46), holeMask * 0.55);

    // Match Palmi's studio lighting (soft matte cloth response, slight warm diffuse + gentle rim)
    float inc = saturate(dot(bn, lightDir));
    float amb = mix(0.36, 0.78, clamp((lightBrightness - 0.2) / 0.8, 0.0, 1.0));
    float diff = 0.24 * lightBrightness;
    float3 lit = albedo * (amb + diff * inc) * mix(float3(1.0), lightTint, 0.32);
    // Subtle edge highlight so the plaster sits cleanly against any neon/rainbow skin
    lit -= edgeBevel * 0.06;
    plasterColor = saturate(lit);
    return float2(mask, shadow);
}

constant bool neutralFeatureShapes [[function_constant(0)]];

fragment half4 launchFaceFragment(Surface in [[stage_in]], constant Frame &frame [[buffer(1)]],
                                 texture3d<float> lattice [[texture(0)]]) {
    float3 n = normalize(in.normal);
    if (n.z <= 0.0) discard_fragment();
    float3 light = frame.light.xyz;
    float3 h = frame.halfway.xyz;
    float t = frame.layout.w;
    int colorMode = int(round(frame.accent.w));

    // Additive multi-ripple tap waves (new taps layer on top instead of resetting).
    float wave = 0.0;
    float stir = 0.0;
    float2 slope = 0.0;
    float3 rippleTint = float3(0.0);
    if (frame.light.w > 0.0) {
        for (int r = 0; r < MAX_RIPPLES; ++r) {
            float4 rp = frame.ripples[r];
            if (rp.w <= 0.001) continue;
            float2 fromTouch = in.screenPoint - rp.xy;
            float distanceToFinger = length(fromTouch);
            float frontDistance = distanceToFinger - (rp.z * 3.2 - 0.3);
            float waveDistance = frontDistance / 0.17;
            float stirDistance = (frontDistance + 0.2) / 0.3;
            float w = exp(-waveDistance * waveDistance) * rp.w;
            float s = exp(-stirDistance * stirDistance) * rp.w;
            wave += w;
            stir += s;
            slope += fromTouch / max(distanceToFinger, 0.001) * w * 0.11;
            if (colorMode > 0) {
                float3 chroma = spectrumRainbow(rp.z * 0.85 + float(r) * 0.19 + t * 0.12);
                rippleTint += w * mix(float3(0.17, 0.22, 0.24), chroma * 0.36, 0.65);
            } else {
                rippleTint += w * float3(0.17, 0.22, 0.24);
            }
        }
        stir = saturate(stir);
        slope = clamp(slope, float2(-0.26), float2(0.26));
        n = normalize(n + float3(-slope.x, slope.y, 0));
    }

    float3 stylePerturb = float3(0.0);
    float3 color = evaluateSurface(lattice, in.model - float3(slope, 0), n, t, stir, frame, stylePerturb);
    n = normalize(n + stylePerturb);

    if (colorMode == 0 && frame.base.w < 0.5 && (frame.tone.y != 0.0 || frame.tone.x != 1.0 || frame.tone.z != 1.0)) {
        const float3 axis = float3(0.57735027);
        color = color * frame.tone.x + cross(axis, color) * frame.tone.y
              + axis * dot(axis, color) * (1.0 - frame.tone.x);
        color = saturate(mix(float3(dot(color, float3(0.299,0.587,0.114))), color, frame.tone.z));
    }
    if (frame.tone.w >= 0) color = mix(color, float3(1), frame.tone.w / 2.0);
    else color *= 1.0 + frame.tone.w * 0.45;
    color += frame.finish.w * min(rippleTint, float3(0.55));
    float3 lightTint = frame.lightTint.rgb;
    float lightBrightness = frame.lightTint.w;
    float incidence = saturate(dot(n, light));
    // Leave headroom under the clear coat; specular stripes disappear on
    // a near-white diffuse base if both are simply added and clipped.
    float ambient = mix(0.28, 0.73, clamp((lightBrightness - 0.2) / 0.8, 0.0, 1.0));
    float diffuseGain = 0.27 * lightBrightness;
    float3 diffuseTint = mix(float3(1.0), lightTint, 0.38);
    color = mix(color, color * color, 0.30) * (ambient + diffuseGain * incidence) * diffuseTint;
    // Microdots mapped on the model, fading before the projected grid aliases.
    float3 a = abs(in.objectNormal);
    float2 dotUV = a.z >= max(a.x,a.y) ? in.model.xy :
                   (a.x > a.y ? in.model.zy : in.model.xz);
    float2 grid = dotUV * 46.0;
    float fw = max(length(fwidth(grid)),0.01);
    float dotMask = (1.0 - smoothstep(0.10,0.14+fw,length(fract(grid)-0.5)))
                    * (1.0-smoothstep(0.22,0.50,fw));
    if (dotMask > 0.0) {
        float2 cell = fract(grid)-0.5;
        float3 microNormal = normalize(n + float3(cell.x,-cell.y,0)*1.8);
        float3 iridescence = 0.5 + 0.5*cos(6.2832*(dot(n,light)*1.3 + in.model.x*0.4 + float3(0,0.33,0.67)));
        color += dotMask * frame.pattern.z * ((dot(microNormal,light)-dot(n,light))*0.12
                 + pow(saturate(dot(microNormal,h)),20.0)*mix(float3(1),iridescence,0.6)*0.2-0.006);
    }
    // Feature coordinates are in the unscaled 1024-unit Icon Composer grid.
    float2 p = in.model.xy * float2(310,-310) + float2(512,510);
    p -= frame.expression.yz;
    float2 eye = p - float2(p.x < 512 ? 402 : 622, 500);
    float opening = frame.expression.x;
    float smile = max(frame.mood.x * (1.0 - saturate(dot(frame.face, float4(1)))), frame.smile.x);
    float side = p.x < 512 ? -1.0 : 1.0;
    opening *= 1.0 - frame.face.y * 0.74 - frame.face.w * 0.42;
    eye.y += frame.face.x * side * 10.0 + frame.face.w * side * eye.x * 0.42;
    eye.x += frame.face.x * 6.0;
    // Bend the existing eye shape continuously as the cheeks lift.
    eye.y -= smile * (0.014 * eye.x * eye.x - 4.5);
    float relaxedEye = capsule(eye,float2(26, mix(44.0, 10.0, smile) * opening));
    float eyeDistance = relaxedEye;
    if (!neutralFeatureShapes) {
        float2 tilted = float2(eye.x+eye.y, eye.x-eye.y)*0.7071;
        float dizzyEye = min(capsule(tilted,float2(23,6)), capsule(tilted.yx,float2(23,6)));
        eyeDistance = mix(relaxedEye,dizzyEye,frame.mood.z);
    }
    float eyeInk = inkAt(eyeDistance);
    float glint = inkAt(length(eye-float2(-11,-23*opening))-6) * eyeInk * opening;
    // M473 610 Q512 619 551 610, with round 15-unit stroke.
    float pucker = frame.touch.z;
    float halfWidth = mix(39.0 + 5.0*smile, 13.0, pucker);
    float x = clamp(p.x-512.0,-halfWidth,halfWidth);
    float bow = mix(4.5 + 10.0*smile - 14.0*frame.face.w, 2.0, pucker);
    float smileY = 610.0 + bow*(1.0-x*x/(halfWidth*halfWidth));
    float mouthDistance = length(p-float2(x+512.0,smileY))-7.5;
    float2 lips = (p-float2(512,613))/float2(16,12);
    float mouth = inkAt(mix(mouthDistance,(length(lips)-1.0)*12,smoothstep(0.35,1.0,pucker)));
    if (!neutralFeatureShapes) {
        mouth = mix(mouth, inkAt(length((p-float2(512,616))/float2(15,21))*15.0-15.0), frame.face.z);
    }
    float front = smoothstep(0.02,0.20,in.objectNormal.z);
    color = mix(color, frame.feature.rgb, front * max(eyeInk * 0.94, mouth * 0.78));
    color = mix(color,float3(0.98,1,1),glint*front*0.82);

    // 3D-surface-integrated eye & mouth bandages (follow rotation, curvature, and lighting).
    float bandageAlpha = 0.0;
    if (front > 0.001 && (frame.mood.y > 0.001 || frame.mood.w > 0.001)) {
        if (frame.mood.y > 0.001) {
            float3 eyePlaster = float3(0.0);
            float2 eb = evaluateBandage(p, float2(512.0, 500.0), float2(178.0, 54.0), -0.09, frame.mood.y,
                                        n, light, lightTint, lightBrightness, eyePlaster);
            color *= (1.0 - eb.y * front);
            color = mix(color, eyePlaster, eb.x * front);
            bandageAlpha = max(bandageAlpha, eb.x * front);
        }
        if (frame.mood.w > 0.001) {
            float3 mouthPlaster = float3(0.0);
            float2 mb = evaluateBandage(p, float2(512.0, 612.0), float2(106.0, 36.0), 0.09, frame.mood.w,
                                        n, light, lightTint, lightBrightness, mouthPlaster);
            color *= (1.0 - mb.y * front);
            color = mix(color, mouthPlaster, mb.x * front);
            bandageAlpha = max(bandageAlpha, mb.x * front);
        }
    }

    float rim = pow(1.0-saturate(n.z),3.0);
    // A reflected rectangular softbox has a distinct crescent above the
    // broad coat. Evaluate in view space, so it slides across the turning skin.
    float3 reflected = reflect(float3(0,0,-1), n);
    float2 window = (reflected.xy-light.xy*0.85)*float2(0.86,1.9);
    float edge = 0.07 + (0.7 - frame.finish.y) * 0.13;
    float softbox = (1-smoothstep(0.33-edge,0.33+edge,length(window))) * smoothstep(-0.16,0.4,reflected.z);
    float2 ribbonUV = reflected.xy - light.xy*0.32;
    float ribbonAxis = ribbonUV.y - 0.54 + 0.28*ribbonUV.x*ribbonUV.x - 0.19*ribbonUV.x;
    float ribbon = exp(-abs(ribbonAxis)*30.0) * exp(-2.6*powr(abs(ribbonUV.x+0.16),2.0))
                 * smoothstep(-0.15,0.4,reflected.z);
    float crown = smoothstep(0.48,0.78,n.y) * (1-smoothstep(0.85,0.99,n.y))
                  * smoothstep(-0.12,0.55,dot(n.xy,light.xy));
    float3 rimColor = colorMode > 0
        ? mix(lightTint, spectrumRainbow(atan2(n.y, n.x) / 6.2831853 - t * 0.22), 0.38)
        : lightTint;
    float specScale = clamp(lightBrightness, 0.2, 1.8) * (1.0 - bandageAlpha * 0.78);
    float coat = saturate(((softbox*0.38 + ribbon*0.72 + pow(saturate(dot(n,h)),16.0)*0.19)*frame.finish.x + crown*0.44*frame.finish.w) * specScale);
    color = mix(color, lightTint, coat);
    color = mix(color, rimColor, saturate(rim * 0.46 * frame.finish.z * clamp(lightBrightness, 0.35, 1.5)));
    return half4(half3(color), 1.0h);
}
