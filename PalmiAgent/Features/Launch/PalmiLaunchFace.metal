// Native adaptation of UImaxxing™ — © 2026 Yogi Suria. All rights reserved.
// See UImaxxing-LICENSE.txt. provenance-mark: uim1-1ea983e5.58b08b0e
#include <metal_stdlib>
using namespace metal;

namespace palmi_launch {
struct Vertex { float3 position; float3 normal; };
struct Frame {
    float4 rotation;       // unit quaternion (xyz, w)
    float4 layout;         // clip-space scale XY and vertical offset, elapsed seconds
    float4 expression;     // eye opening, gaze XY
    float4 touch;          // location in screen radii, pressure, wave progress
    float4 mood;           // smile and dizzy weights in x and z
    float4 light;          // view-space light direction and touch-wave envelope
    float4 halfway;
    float4 tone;
    float4 finish;
    float4 pattern;
    float4 base, accent, face, smile;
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

// The original's domain-warped, three-octave nebula. The lattice is shared
// between samples and trilinearly interpolated by the texture unit.
float3 glaze(texture3d<float> lattice, float3 p, float time, float stir, constant Frame &frame) {
    p *= frame.pattern.x;
    float t = time * (frame.pattern.y * 0.07);
    if (stir > 0.002) {
        float3 flow = p * 1.6 + time * 0.5;
        p += (float3(noiseAt(lattice,flow),noiseAt(lattice,flow+4.1),noiseAt(lattice,flow+8.3))-0.5) * 0.5 * stir;
    }
    float3 w = p * 0.6 + float3(0,t,0);
    float3 fold = float3(noiseAt(lattice,w), noiseAt(lattice,w+5.2), noiseAt(lattice,w+9.1)) - 0.5;
    float3 field = p * float3(0.3,0.55,0.3) + fold * 0.9 + float3(t,0,-t);
    float f = noiseAt(lattice,field) * 0.5;
    field = field * 2.02 + 11.3;
    f += noiseAt(lattice,field) * 0.25 + noiseAt(lattice,field * 2.02 + 11.3) * 0.125;
    const float3 ramp[] = {
        float3(0.87,0.98,1), float3(0.36,0.81,0.98), float3(0.22,0.53,0.97),
        float3(0.72,0.93,1), float3(0.92,0.98,1), float3(0.56,0.75,1), float3(0.36,0.81,0.98)
    };
    float x = clamp((f - 0.3) * 15.0, 0.0, 5.999);
    int i = int(x);
    float3 c = mix(ramp[i], ramp[i+1], smoothstep(0.0,1.0,fract(x)));
    if (frame.base.w > 0.5) {
        const float weights[] = {0.86,0.40,0.0,0.72,1.0,0.30,0.40};
        float blend = mix(weights[i], weights[i+1], smoothstep(0.0,1.0,fract(x)));
        c = mix(frame.base.rgb, frame.accent.rgb, blend);
    }
    float3 gaps = p * float3(0.36,0.6,0.36) - fold + 3.7 + float3(0,-t,t);
    float g = (noiseAt(lattice,gaps)*0.5 + noiseAt(lattice,gaps*2.02+11.3)*0.25) / 0.857;
    return mix(c, frame.base.w > 0.5 ? frame.accent.rgb : float3(0.92,0.98,1.0), smoothstep(0.46,0.80,g)*0.24*(1.0-0.7*stir));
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

constant bool neutralFeatureShapes [[function_constant(0)]];

fragment half4 launchFaceFragment(Surface in [[stage_in]], constant Frame &frame [[buffer(1)]],
                                 texture3d<float> lattice [[texture(0)]]) {
    float3 n = normalize(in.normal);
    if (n.z <= 0.0) discard_fragment();
    float3 light = frame.light.xyz;
    float3 h = frame.halfway.xyz;
    float t = frame.layout.w;
    float wave = 0.0;
    float stir = 0.0;
    float2 slope = 0.0;
    if (frame.light.w > 0.0) {
        float2 fromTouch = in.screenPoint - frame.touch.xy;
        float distanceToFinger = length(fromTouch);
        float frontDistance = distanceToFinger - (frame.touch.w * 3.2 - 0.3);
        float waveDistance = frontDistance / 0.17;
        float stirDistance = (frontDistance + 0.2) / 0.3;
        wave = exp(-waveDistance * waveDistance) * frame.light.w;
        stir = exp(-stirDistance * stirDistance) * frame.light.w;
        slope = fromTouch / max(distanceToFinger, 0.001) * wave * 0.12;
        n = normalize(n + float3(-slope.x, slope.y, 0));
    }
    float3 color = glaze(lattice, in.model - float3(slope,0), t, stir, frame);
    if (frame.base.w < 0.5 && (frame.tone.y != 0.0 || frame.tone.x != 1.0 || frame.tone.z != 1.0)) {
        const float3 axis = float3(0.57735027);
        color = color * frame.tone.x + cross(axis, color) * frame.tone.y
              + axis * dot(axis, color) * (1.0 - frame.tone.x);
        color = saturate(mix(float3(dot(color, float3(0.299,0.587,0.114))), color, frame.tone.z));
    }
    if (frame.tone.w >= 0) color = mix(color, float3(1), frame.tone.w / 2.0);
    else color *= 1.0 + frame.tone.w * 0.45;
    color += frame.finish.w * wave * float3(0.17,0.22,0.24);
    float incidence = saturate(dot(n,light));
    // Leave headroom under the clear coat; specular stripes disappear on
    // a near-white diffuse base if both are simply added and clipped.
    color = mix(color, color * color, 0.30) * (0.73 + 0.27*incidence);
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
    color = mix(color,float3(0.071,0.125,0.165),front*max(eyeInk*0.92,mouth*0.72));
    color = mix(color,float3(0.98,1,1),glint*front*0.82);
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
    float coat = saturate((softbox*0.38 + ribbon*0.72 + pow(saturate(dot(n,h)),16.0)*0.19)*frame.finish.x + crown*0.44*frame.finish.w + rim*0.46*frame.finish.z);
    color = mix(color,float3(0.96,0.98,1),coat);
    return half4(half3(color), 1.0h);
}
