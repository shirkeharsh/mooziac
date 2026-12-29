import Foundation
import MetalKit
import CoreGraphics
import simd

// Native 120 Hz ProMotion + EDR HDR Metal shader:
//   - True 3D Marvel flipbook tunnel with dynamic camera rig (dolly-zoom FOV, banked Dutch roll, XY chase sway, recoil shake)
//   - Interstellar 70mm film grade + tungsten gold borders + Gargantua horizon ring
//   - Warm-gold EDR HDR shutter flash + anamorphic horizontal tungsten lens flare
//   - SaaS keynote ambient stage on story chapters: drifting radial light, subtle parallax micro-grid,
//     diagonal glass light-sweep on chapter cuts, and depth-drifting bokeh dust motes!
private let marvelShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 xform;      // x=tx, y=ty, z=tz(depth), w=perspective
    float4 rot;        // x=rotY(rad), y=rotZ(rad), z=plateSizePx, w=cornerRadiusPx
    float4 color;      // rgb=primary tint / wash center, a=alpha
    float4 color2;     // rgb=wash mid / grade amount, a=blurAmt
    float4 color3;     // rgb=wash edge / flare tint, a=goldBorderAmt
    float4 info;       // x=mode, y=timeSec, z=washX, w=washY
    float4 vp;         // xy=viewportPx, z=scale, w=bass
    float4 extra;      // x=flashAmt, y=flareAmt, z=gradeStrength, w=aspectScale / flareSpan
    float4 cam;        // x=camOffsetX(px), y=camOffsetY(px), z=camRoll(rad), w=slideProgress(0..1)
    float4 fx;         // x=sweepAmt(0..1), y=cutKick(0..1), z=gridAmt(0..1), w=dirSign(-1..1)
};

struct VOut {
    float4 pos [[position]];
    float2 uv;
    float2 platePx;
    float2 screenUV;
};

vertex VOut vs(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1) * 2.0 - 1.0;
    float mode = u.info.x;
    VOut o;

    if (mode == 0.0) {
        // Real 3D Marvel flipbook plate transform + dynamic camera offset & banked Dutch roll
        float halfS = u.rot.z * 0.5;
        float3 p = float3(corner * halfS, 0.0);

        float cz = cos(u.rot.y), sz = sin(u.rot.y);
        p = float3(cz * p.x - sz * p.y, sz * p.x + cz * p.y, p.z);

        float cy = cos(u.rot.x), sy = sin(u.rot.x);
        p = float3(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z);

        p += u.xform.xyz;

        // Apply camera chase offset before projection
        p.x -= u.cam.x;
        p.y -= u.cam.y;

        // Apply camera banked roll around optical Z axis
        float cr = cos(u.cam.z), sr = sin(u.cam.z);
        p.xy = float2(cr * p.x - sr * p.y, sr * p.x + cr * p.y);

        float persp = max(120.0, u.xform.w);
        float denom = max(60.0, persp - p.z);
        float f = persp / denom;
        float2 projected = p.xy * f;

        float2 ndc = float2(projected.x / (u.vp.x * 0.5), -projected.y / (u.vp.y * 0.5));
        o.pos = float4(ndc, 0.0, 1.0);
        o.uv = corner * 0.5 + 0.5;
        o.platePx = corner * halfS;
        o.screenUV = ndc * float2(0.5, -0.5) + 0.5;
        return o;
    }

    if (mode == 3.0 || mode == 5.0 || mode == 2.0) {
        float2 local = corner * u.rot.zw * 0.5;
        float2 world = u.xform.xy + local;
        o.pos = float4(world.x / u.vp.x * 2.0 - 1.0, 1.0 - world.y / u.vp.y * 2.0, 0.0, 1.0);
        o.uv = corner * 0.5 + 0.5;
        o.platePx = local;
        o.screenUV = world / u.vp.xy;
        return o;
    }

    float2 screenUV = float2(id & 1, id >> 1);
    o.pos = float4(screenUV.x * 2.0 - 1.0, 1.0 - screenUV.y * 2.0, 0.0, 1.0);
    o.uv = screenUV;
    o.platePx = (screenUV - 0.5) * u.vp.xy;
    o.screenUV = screenUV;
    return o;
}

float sdRoundBox(float2 p, float2 halfSize, float r) {
    float2 q = abs(p) - halfSize + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    float2 shift = float2(100.0, 37.0);
    for (int i = 0; i < 4; i++) {
        v += a * valueNoise(p);
        p = p * 2.03 + shift;
        a *= 0.5;
    }
    return v;
}

float3 apply70mmGrade(float3 c, float amt) {
    if (amt <= 0.001) return c;
    float3 g = max((c - 0.5) * 1.08 + 0.5, 0.0);
    float luma = dot(g, float3(0.2126, 0.7152, 0.0722));
    g = mix(float3(luma), g, 0.78) * 0.91;
    float3 sep = float3(
        dot(g, float3(0.393, 0.769, 0.189)),
        dot(g, float3(0.349, 0.686, 0.168)),
        dot(g, float3(0.272, 0.534, 0.131))
    );
    return mix(c, mix(g, sep, 0.09), amt);
}

float sampleCurve(constant float *g, float u) {
    float f = clamp(u, 0.0, 1.0) * 127.0;
    int i1 = clamp(int(floor(f)), 0, 127);
    int i0 = max(0, i1 - 1);
    int i2 = min(127, i1 + 1);
    int i3 = min(127, i1 + 2);
    float t = f - float(i1);
    // Catmull-Rom cubic interpolation for buttery 120fps cinema curve (ZERO stepping!)
    float p0 = g[i0], p1 = g[i1], p2 = g[i2], p3 = g[i3];
    float t2 = t * t, t3 = t2 * t;
    float v = 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0*p0 - 5.0*p1 + 4.0*p2 - p3) * t2 + (-p0 + 3.0*p1 - 3.0*p2 + p3) * t3);
    return clamp(v, 0.0, 1.05);
}

fragment float4 fs(VOut in [[stage_in]],
                   constant Uniforms &u [[buffer(0)]],
                   texture2d<float> tex [[texture(0)]],
                   constant float *wave [[buffer(1)]],
                   constant float *graph [[buffer(2)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
    float mode = u.info.x;

    // ── MODE 0: 3D Marvel Flipbook Plate ──
    if (mode == 0.0) {
        float halfS = u.rot.z * 0.5;
        float radius = u.rot.w;
        float d = sdRoundBox(in.platePx, float2(halfS), radius);
        float edgeAA = max(1.0, fwidth(d));
        float shapeA = 1.0 - smoothstep(-edgeAA * 0.5, edgeAA * 0.65, d);
        if (shapeA <= 0.001) discard_fragment();

        float blurAmt = u.color2.a;
        float3 col = float3(0.0);
        if (blurAmt > 0.002) {
            float2 dir = in.uv - 0.5;
            const int TAPS = 8;
            for (int i = 0; i < TAPS; i++) {
                float k = (float(i) / float(TAPS - 1) - 0.5) * blurAmt;
                col += tex.sample(smp, clamp(in.uv + dir * k, 0.0, 1.0)).rgb;
            }
            col /= float(TAPS);
        } else {
            col = tex.sample(smp, in.uv).rgb;
        }

        col = apply70mmGrade(col, u.extra.z);

        // Subtle moving specular glass highlight across tilting plates
        float specBand = exp(-pow((in.uv.x * 0.8 + in.uv.y * 0.55) - (0.55 + u.rot.x * 0.9), 2.0) * 14.0);
        col += float3(0.95, 0.86, 0.72) * specBand * (u.extra.z * 0.08);

        float borderPx = max(1.2, 2.0 * edgeAA);
        float borderMask = smoothstep(-borderPx * 1.4, -borderPx * 0.15, d);
        col = mix(col, float3(0.91, 0.77, 0.53), borderMask * u.color3.a);
        col = mix(col, float3(0.03, 0.045, 0.075), saturate(u.color2.r));
        float a = shapeA * u.color.a;
        return float4(col * a, a);
    }

    // ── MODE 1: Clean artwork-mesh wash (Slides 2–10) + Dreamy Aesthetic Aurora Mesh (Slide 11 Replay 2026!) ──
    if (mode == 1.0) {
        float aspect = u.vp.x / max(1.0, u.vp.y);
        float t = u.info.y;

        // Slide 11 Replay 2026 (u.fx.z > 1.5): Dark aged oxblood / velvet burgundy vintage liquid-glass backdrop!
        if (u.fx.z > 1.5) {
            float2 uv = in.uv;
            float2 q = (uv - 0.5) * float2(aspect, 1.0);
            float w1 = sin(q.x * 2.8 + t * 0.42) * cos(q.y * 2.2 - t * 0.30);
            float w2 = cos(q.x * 2.0 - t * 0.35 + w1 * 1.15) * sin(q.y * 3.1 + t * 0.34);
            float w3 = sin(length(q * 1.7) * 2.6 - t * 0.48 + w2 * 0.85);

            // Deep aged wine / dark ruby oxblood base (NO neon — old vintage cinema richness!)
            float3 voidWine = float3(0.035, 0.006, 0.010);
            float3 oxblood  = float3(0.28, 0.032, 0.052) * smoothstep(-0.45, 0.90, w1 + 0.35);
            float3 crimson  = float3(0.46, 0.068, 0.088) * pow(saturate(w2 * 0.55 + 0.42), 1.8) * 0.78;
            float3 garnet   = float3(0.18, 0.020, 0.045) * pow(saturate(-w1 * 0.45 + w3 * 0.45 + 0.36), 1.7);
            float3 antiqueGold = float3(0.68, 0.44, 0.22) * pow(saturate(w3 * 0.55 + 0.25), 3.0) * 0.44;

            // Slow liquid silk caustic reflections moving underneath the glass card
            float ribbon1 = exp(-pow(uv.y - (0.30 + sin(uv.x * 3.8 + t * 0.52) * 0.11 + w1 * 0.05), 2.0) * 22.0);
            float ribbon2 = exp(-pow(uv.y - (0.72 + cos(uv.x * 3.2 - t * 0.44) * 0.10 + w2 * 0.05), 2.0) * 26.0);
            float3 c = voidWine + oxblood + crimson + garnet + antiqueGold;
            c += float3(0.86, 0.24, 0.26) * ribbon1 * 0.24;
            c += float3(0.92, 0.66, 0.36) * ribbon2 * 0.16;

            // Subtle aged warm embers floating slowly in the dark wine depth
            float2 eg = uv * float2(18.0, 32.0) + float2(0.0, t * 0.35);
            float2 eid = floor(eg);
            float2 ef = fract(eg) - 0.5;
            float eh = hash21(eid);
            if (eh > 0.92) {
                float tw = 0.40 + 0.60 * sin(t * (1.8 + eh * 2.4) + eh * 32.0);
                float ember = smoothstep(0.15, 0.01, length(ef));
                c += mix(float3(1.0, 0.58, 0.38), float3(0.96, 0.80, 0.52), fract(eh * 7.3)) * ember * tw * 0.38;
            }

            // Deep old cinema vignette framing the liquid glass card
            float vDist = length((uv - 0.5) * float2(1.22, 1.04));
            float edgeDark = smoothstep(0.28, 1.02, vDist) * 0.62;
            c *= (1.0 - edgeDark);
            return float4(c * u.color.a, u.color.a);
        }

        // Pure clean artwork-mesh backdrop (Slides 2–10)
        float2 drift = float2(sin(t * 0.45) * 0.055 + u.cam.x / u.vp.x * 0.35,
                              cos(t * 0.36) * 0.045 + u.cam.y / u.vp.y * 0.35);
        float2 centerUV = float2(u.info.z, u.info.w) + drift;
        float2 p = (in.uv - centerUV) * float2(aspect, 1.0);
        float r = length(p) / 0.96;
        float3 c = mix(u.color.rgb, u.color2.rgb, smoothstep(0.0, 0.56, r));
        c = mix(c, u.color3.rgb, smoothstep(0.45, 1.08, r));

        float scrimTop = smoothstep(0.40, 0.0, in.uv.y) * 0.40;
        float scrimBot = smoothstep(0.55, 1.0, in.uv.y) * 0.32;
        c *= (1.0 - max(scrimTop, scrimBot));

        if (u.fx.y > 0.005) {
            c += u.color.rgb * u.fx.y * 0.14;
        }
        return float4(c * u.color.a, u.color.a);
    }

    // ── MODE 2: Gargantua subtle horizon ring inside Act 1 deep space ──
    if (mode == 2.0) {
        float2 p = in.uv * 2.0 - 1.0;
        float r = length(p);
        float ringWarm = smoothstep(0.40, 0.52, r) * smoothstep(0.76, 0.52, r);
        float ringIce = smoothstep(0.50, 0.64, r) * smoothstep(0.88, 0.64, r);
        float3 col = float3(0.91, 0.74, 0.47) * ringWarm * 0.26
                   + float3(0.43, 0.57, 0.70) * ringIce * 0.12;
        float a = saturate(ringWarm * 0.26 + ringIce * 0.12) * u.color.a;
        return float4(col * u.color.a, a);
    }

    // ── MODE 3: Soft cinema drop shadow / warm gold backlight behind #1 ──
    if (mode == 3.0) {
        float d = sdRoundBox(in.platePx, u.rot.zw * 0.5 - float2(u.rot.w * 2.0), u.rot.w * 0.5);
        float a = (1.0 - smoothstep(-u.rot.w * 0.4, u.rot.w * 2.2, d)) * u.color.a;
        return float4(u.color.rgb * a, a);
    }

    // ── MODE 4: Warm-Gold Radial Shutter Flash + Anamorphic Horizontal Tungsten Lens Flare ──
    if (mode == 4.0) {
        float2 uv = in.screenUV;
        float3 outCol = float3(0.0);
        float outA = 0.0;

        if (u.extra.x > 0.002) {
            float r = length((uv - float2(0.5, 0.44)) * float2(1.0, 1.35));
            float3 fc = mix(u.color3.rgb, float3(0.88, 0.70, 0.43), smoothstep(0.0, 0.55, r));
            fc = mix(fc, float3(0.05, 0.075, 0.13), smoothstep(0.50, 1.15, r));
            float fa = u.extra.x * 0.52;
            outCol += fc * fa;
            outA = max(outA, fa * 0.75);
        }

        if (u.extra.y > 0.002) {
            float dy = abs(uv.y - 0.425);
            float core = exp(-dy * 420.0);
            float halo = exp(-dy * 46.0) * 0.44;
            float dx = abs(uv.x - 0.5) / max(0.12, u.extra.w);
            float horizMask = smoothstep(0.62, 0.0, dx);
            float3 flareCol = mix(float3(1.0, 0.91, 0.76), float3(0.56, 0.70, 0.80), smoothstep(0.08, 0.50, dx));
            float fIntensity = (core * 1.4 + halo) * horizMask * u.extra.y;
            outCol += flareCol * fIntensity;
            outA = max(outA, saturate(fIntensity * 0.65));
        }
        return float4(outCol, saturate(outA));
    }

    // ── MODE 5: Delicate audio-reactive orbital ring behind #1 lock ──
    if (mode == 5.0) {
        float2 p = in.uv * 2.0 - 1.0;
        float r = length(p);
        if (r > 1.0 || r < 0.42) return float4(0.0);
        float ang = atan2(p.y, p.x);
        float idxF = abs(ang) / 3.14159265 * 63.0;
        int i0 = clamp(int(idxF), 0, 63);
        float amp = mix(wave[i0], wave[min(63, i0 + 1)], fract(idxF));

        float baseR = 0.64 + u.vp.w * 0.03;
        float tip = baseR + amp * 0.22;
        float bars = smoothstep(tip + 0.014, tip - 0.010, r) * smoothstep(baseR - 0.010, baseR + 0.008, r);
        float ticks = smoothstep(0.35, 0.75, cos(ang * 44.0));
        float ring = smoothstep(0.008, 0.002, abs(r - baseR)) * (0.28 + u.vp.w * 0.35);
        float3 col = mix(float3(0.91, 0.77, 0.53), float3(0.56, 0.70, 0.80), amp * 0.42);
        float a = (bars * (0.35 + 0.65 * ticks) * 0.62 + ring) * u.color.a;
        return float4(col * a, saturate(a));
    }

    // ── MODE 6: Subtle 70mm celluloid grain + inset matte edge vignette ──
    if (mode == 6.0) {
        float2 uv = in.uv;
        float g = (hash21(in.platePx + fract(u.info.y * 24.0) * 197.0) - 0.5) * u.color.a;
        float vDist = length((uv - 0.5) * float2(1.12, 1.0));
        float vig = smoothstep(0.38, 0.98, vDist) * u.color2.r;
        return float4(float3(g) + float3(0.012, 0.02, 0.035) * (-vig * 0.5), saturate(vig + abs(g) * 0.5));
    }

    // ── MODE 8: Time-of-Day Ambient Sky (Slide 04 clock: 0=Morning, 1=Noon, 2=Evening/Golden Hour, 3=Night) ──
    if (mode == 8.0) {
        float2 uv = in.uv;
        float t = u.info.y;
        float slot = u.info.w; // 0 morning, 1 noon, 2 evening (4-7pm), 3 night
        float aspect = u.vp.x / max(1.0, u.vp.y);
        float2 p = float2((uv.x - 0.5) * aspect, uv.y);

        float3 col = float3(0.0);

        if (slot < 0.5) {
            // ── MORNING / DAYLIGHT (5 AM – 10 AM): Crisp dawn azure + rising sun + soft cirrus clouds ──
            float3 topC = float3(0.09, 0.24, 0.44);
            float3 midC = float3(0.27, 0.54, 0.78);
            float3 botC = float3(0.84, 0.90, 0.95);
            col = mix(topC, midC, smoothstep(0.0, 0.55, uv.y));
            col = mix(col, botC, smoothstep(0.45, 0.98, uv.y));
            col = mix(col, float3(0.98, 0.80, 0.62), smoothstep(0.55, 1.0, uv.y) * smoothstep(0.0, 0.75, uv.x) * 0.45);

            float2 sunPos = float2(0.18 + sin(t * 0.08) * 0.02, 0.64 - sin(t * 0.12) * 0.02);
            float sd = length(p - sunPos);
            float sunCore = exp(-sd * 22.0) * 1.15;
            float sunHalo = exp(-sd * 4.5) * 0.52;
            float ang = atan2(p.y - sunPos.y, p.x - sunPos.x);
            float rays = pow(saturate(0.5 + 0.5 * sin(ang * 9.0 + t * 0.18)), 3.0) * exp(-sd * 2.2) * 0.22;
            col += float3(1.0, 0.92, 0.74) * (sunCore + sunHalo + rays);

            // Drifting airy cirrus wisps
            float c1 = smoothstep(0.48, 0.80, fbm(float2(uv.x * 2.4 - t * 0.025, uv.y * 5.2 + 1.2)));
            float c2 = smoothstep(0.52, 0.84, fbm(float2(uv.x * 3.6 - t * 0.042 + 4.1, uv.y * 6.5)));
            float cloudBand = smoothstep(0.10, 0.48, uv.y) * smoothstep(0.98, 0.55, uv.y);
            col = mix(col, float3(1.0, 0.97, 0.94), (c1 * 0.28 + c2 * 0.20) * cloudBand);

            // Sparkling morning dust motes
            float2 gp = uv * float2(14.0, 26.0) + float2(-t * 0.12, t * 0.18);
            float2 gid = floor(gp), gf = fract(gp) - 0.5;
            float gh = hash21(gid);
            if (gh > 0.91) {
                float tw = 0.35 + 0.65 * sin(t * 2.0 + gh * 40.0);
                col += float3(1.0, 0.96, 0.86) * smoothstep(0.14, 0.01, length(gf)) * tw * 0.32;
            }
            // Subtle readability scrim behind clock & HUD text
            col *= (1.0 - max(smoothstep(0.32, 0.0, uv.y) * 0.42, smoothstep(0.56, 1.0, uv.y) * 0.58));
        } else if (slot < 1.5) {
            // ── NOON / HIGH SUN (11 AM – 3 PM): Radiant cerulean zenith + sunlit clouds + bokeh ──
            float3 topC = float3(0.05, 0.24, 0.50);
            float3 midC = float3(0.15, 0.50, 0.82);
            float3 botC = float3(0.62, 0.82, 0.96);
            col = mix(topC, midC, smoothstep(0.0, 0.50, uv.y));
            col = mix(col, botC, smoothstep(0.42, 0.98, uv.y));

            float2 sunPos = float2(sin(t * 0.09) * 0.05, 0.14);
            float sd = length(p - sunPos);
            float sunCore = exp(-sd * 14.0) * 0.95;
            float sunHalo = exp(-sd * 2.8) * 0.45;
            float ang = atan2(p.y - sunPos.y, p.x - sunPos.x);
            float rays = pow(saturate(0.5 + 0.5 * sin(ang * 12.0 - t * 0.16)), 4.0) * exp(-sd * 1.9) * 0.18;
            col += float3(1.0, 0.98, 0.90) * (sunCore + sunHalo + rays);

            float c1 = smoothstep(0.46, 0.78, fbm(float2(uv.x * 2.2 - t * 0.030, uv.y * 4.4 + 2.7)));
            float c2 = smoothstep(0.50, 0.80, fbm(float2(uv.x * 3.8 - t * 0.050 + 7.2, uv.y * 5.8)));
            float cloudMask = smoothstep(0.12, 0.42, uv.y) * smoothstep(0.95, 0.55, uv.y);
            col = mix(col, float3(0.98, 0.99, 1.0), (c1 * 0.30 + c2 * 0.18) * cloudMask);

            // Airy diagonal sunlit caustic sheen
            float beam = exp(-pow((uv.x * 0.7 + uv.y * 0.45) - (0.55 + sin(t * 0.3) * 0.18), 2.0) * 18.0);
            col += float3(0.92, 0.98, 1.0) * beam * 0.14;
            col *= (1.0 - max(smoothstep(0.32, 0.0, uv.y) * 0.42, smoothstep(0.54, 1.0, uv.y) * 0.62));
        } else if (slot < 2.5) {
            // ── EVENING / GOLDEN HOUR (4 PM – 7 PM — 5 PM peak!): Violet-rose dusk + molten low sun + god rays ──
            float3 zenith  = float3(0.065, 0.055, 0.145);
            float3 plum    = float3(0.29, 0.115, 0.235);
            float3 coral   = float3(0.76, 0.285, 0.210);
            float3 amber   = float3(0.98, 0.610, 0.255);
            col = mix(zenith, plum, smoothstep(0.0, 0.38, uv.y));
            col = mix(col, coral, smoothstep(0.32, 0.62, uv.y));
            col = mix(col, amber, smoothstep(0.54, 0.80, uv.y));
            // Deep warm dark horizon shelf below sunset so text pops cleanly!
            col = mix(col, float3(0.085, 0.032, 0.035), smoothstep(0.70, 0.98, uv.y));

            // Glowing low sinking golden-hour sun breathing gently near the horizon
            float2 sunPos = float2(sin(t * 0.08) * 0.035, 0.665 + sin(t * 0.11) * 0.014);
            float sd = length(p - sunPos);
            float sunDisc = smoothstep(0.115, 0.088, sd);
            float sunGlow = exp(-sd * 4.2) * 0.72 + exp(-sd * 1.8) * 0.36;
            float3 sunTint = mix(float3(1.0, 0.56, 0.24), float3(1.0, 0.92, 0.70), smoothstep(0.11, 0.0, sd));
            col += sunTint * (sunDisc * 0.62 + sunGlow);

            // Diagonal volumetric golden-hour crepuscular shafts sweeping across the dusk sky
            float ang = atan2(p.y - sunPos.y, p.x - sunPos.x);
            float rays = pow(saturate(0.5 + 0.5 * sin(ang * 10.0 + t * 0.14 + fbm(float2(ang * 2.0, t * 0.05)) * 1.2)), 3.2);
            float rayMask = exp(-sd * 1.65) * smoothstep(0.86, 0.50, uv.y);
            col += float3(1.0, 0.76, 0.42) * rays * rayMask * 0.26;

            // Backlit glowing sunset cloud ribbons drifting left -> right
            float cl1 = fbm(float2(uv.x * 2.3 - t * 0.028, uv.y * 6.4 + 0.8));
            float cl2 = fbm(float2(uv.x * 3.8 - t * 0.045 + 5.3, uv.y * 8.2 + 2.1));
            float cloudBand = smoothstep(0.18, 0.56, uv.y) * smoothstep(0.82, 0.58, uv.y);
            float cMask = smoothstep(0.46, 0.78, cl1 * 0.68 + cl2 * 0.32) * cloudBand;
            float rimLight = exp(-length(p - sunPos) * 2.6);
            float3 cloudCol = mix(float3(0.22, 0.09, 0.16), float3(1.0, 0.66, 0.34), saturate(rimLight * 1.15 + 0.12));
            col = mix(col, cloudCol, cMask * 0.62);

            // Subtle first twilight stars emerging high in the violet zenith
            float2 sg = uv * float2(34.0, 60.0);
            float2 sid = floor(sg), sf = fract(sg) - 0.5;
            float sh = hash21(sid);
            if (sh > 0.965 && uv.y < 0.34) {
                float tw = 0.4 + 0.6 * sin(t * (2.2 + sh * 3.0) + sh * 42.0);
                float smask = smoothstep(0.34, 0.06, uv.y);
                col += float3(1.0, 0.94, 0.86) * smoothstep(0.12, 0.01, length(sf)) * tw * smask * 0.68;
            }

            // Floating warm golden embers / evening fireflies
            float2 ep = uv * float2(16.0, 28.0) + float2(-t * 0.08, t * 0.28);
            float2 eid = floor(ep), ef = fract(ep) - 0.5;
            float eh = hash21(eid);
            if (eh > 0.915) {
                float tw = 0.35 + 0.65 * sin(t * 2.4 + eh * 36.0);
                float ember = smoothstep(0.15, 0.01, length(ef));
                col += float3(1.0, 0.78, 0.42) * ember * tw * 0.46;
            }

            // Top/bottom vignette so brass clock & text shine with zero washout
            float vig = max(smoothstep(0.28, 0.0, uv.y) * 0.36, smoothstep(0.68, 1.0, uv.y) * 0.50);
            col *= (1.0 - vig);
        } else {
            // ── NIGHT (8 PM – 4 AM): Velvet midnight indigo + crescent moon + twinkling stars + aurora ──
            float3 topC = float3(0.012, 0.018, 0.055);
            float3 midC = float3(0.032, 0.055, 0.135);
            float3 botC = float3(0.062, 0.088, 0.185);
            col = mix(topC, midC, smoothstep(0.0, 0.58, uv.y));
            col = mix(col, botC, smoothstep(0.50, 1.0, uv.y));

            // Delicate nocturnal aurora curtain drifting softly across upper sky
            float aWave = sin(uv.x * 4.5 + t * 0.22 + fbm(float2(uv.x * 2.0, t * 0.08)) * 2.0);
            float aurora = exp(-pow(uv.y - (0.28 + aWave * 0.07), 2.0) * 28.0) * smoothstep(0.0, 0.3, uv.x) * smoothstep(1.0, 0.7, uv.x);
            col += mix(float3(0.18, 0.58, 0.72), float3(0.42, 0.28, 0.76), uv.x) * aurora * 0.24;

            // Luminous crescent moon + soft silver-blue halo
            float2 mPos = float2(0.14, 0.17);
            float md = length(p - mPos);
            float moonFull = smoothstep(0.066, 0.058, md);
            float moonCut = smoothstep(0.056, 0.064, length(p - (mPos + float2(0.026, -0.018))));
            float moonHalo = exp(-md * 5.2) * 0.34;
            col += float3(0.84, 0.90, 1.0) * (moonFull * moonCut * 0.95 + moonHalo);

            // Crisp multi-layer twinkling starfield
            float2 sg = uv * float2(38.0, 66.0);
            float2 sid = floor(sg), sf = fract(sg) - 0.5;
            float sh = hash21(sid);
            if (sh > 0.935) {
                float2 off = (float2(fract(sh * 13.7), fract(sh * 29.1)) - 0.5) * 0.55;
                float tw = 0.35 + 0.65 * sin(t * (1.8 + sh * 3.5) + sh * 50.0);
                float st = smoothstep(0.14, 0.01, length(sf - off));
                col += mix(float3(0.76, 0.86, 1.0), float3(1.0, 0.92, 0.78), fract(sh * 19.0)) * st * tw * 0.82;
            }

            // Periodic slow diagonal shooting star every ~4.5s
            float shootPhase = fract(t * 0.22);
            if (shootPhase < 0.26) {
                float sp = shootPhase / 0.26;
                float2 head = float2(0.95 - sp * 0.85, 0.08 + sp * 0.30);
                float2 rel = uv - head;
                float2 dir = normalize(float2(-0.85, 0.30));
                float along = dot(rel, -dir);
                float perp = abs(dot(rel, float2(-dir.y, dir.x)));
                if (along > 0.0 && along < 0.16) {
                    float streak = exp(-perp * 360.0) * (1.0 - along / 0.16) * sin(sp * 3.14159);
                    col += float3(0.92, 0.96, 1.0) * streak * 1.1;
                }
            }
            col *= (1.0 - smoothstep(0.72, 1.0, uv.y) * 0.38);
        }

        return float4(col, 1.0);
    }

    // ── MODE 7: FULL-BLEED 120FPS CINEMATIC 3D FLYING GRAPH (Drone Chase -> Peak Explosion -> Hero Pull-Back!) ──
    float2 uv = in.uv;
    float t = u.info.y;
    float drawU = saturate(u.extra.x);     // smooth 0..1 leading spark progress along curve
    float peakU = saturate(u.extra.y);     // exact X location of November 22 (380 plays!)
    float zoom  = max(0.85, u.extra.z);    // 1.72 drone close-up -> 1.0 wide hero shot
    float camU  = u.extra.w;               // horizontal camera target in curve space (0..1)
    float peakHit = u.cam.z;               // 0..1 decaying shockwave right as spark crosses peak!
    float aspect = u.vp.x / max(1.0, u.vp.y);

    // Horizon baseline inside portrait canvas
    float baseY = 0.675;
    float chartH = 0.365;

    // Map screen pixel into flying camera curve coordinates
    float worldX = (uv.x - 0.5) / zoom + camU;
    float worldY = (uv.y - baseY) / zoom + baseY;
    float inSpan = step(0.0, worldX) * step(worldX, 1.0);
    float behindHead = smoothstep(drawU + 0.008, drawU - 0.006, worldX);

    // Sample ultra-smooth Catmull-Rom curve
    float curveVal = sampleCurve(graph, worldX);
    float curveY = baseY - curveVal * chartH;
    float dY = worldY - curveY;

    float3 col = float3(0.0);
    float alpha = 0.0;

    // 1. Receding 3D Perspective Floor Grid scrolling beneath the curve (Blade Runner / Keynote depth!)
    if (worldY > baseY - 0.002) {
        float depth = max(0.015, worldY - baseY);
        float zPersp = 0.14 / depth;
        float floorX = (uv.x - 0.5) * zPersp + camU * 8.5 + t * 0.25;
        float floorZ = zPersp - t * 0.85;
        float gx = abs(fract(floorX) - 0.5);
        float gz = abs(fract(floorZ) - 0.5);
        float lineX = smoothstep(0.032, 0.0, gx);
        float lineZ = smoothstep(0.045, 0.0, gz);
        float gridFade = exp(-depth * 7.5) * smoothstep(0.0, 0.03, depth);
        float3 gCol = mix(float3(0.96, 0.68, 0.32), float3(0.28, 0.72, 0.94), saturate(depth * 4.5));
        col += gCol * max(lineX, lineZ) * gridFade * 0.38;
        alpha = max(alpha, max(lineX, lineZ) * gridFade * 0.42);
    }

    // Horizon laser rail
    float hGlow = exp(-abs(worldY - baseY) * 160.0) * 0.42 + exp(-abs(worldY - baseY) * 24.0) * 0.14;
    col += float3(0.96, 0.74, 0.40) * hGlow;
    alpha = max(alpha, saturate(hGlow));

    // 2. Volumetric translucent energy curtain + fine shimmering vertical ribs beneath curve
    if (dY > 0.0 && worldY <= baseY && inSpan > 0.5 && behindHead > 0.001) {
        float grad = saturate(1.0 - dY / max(0.03, baseY - curveY));
        float rib = 0.55 + 0.45 * smoothstep(0.32, 0.82, sin(worldX * 260.0));
        float wavePulse = 0.82 + 0.18 * sin(worldX * 14.0 - t * 3.8);
        float3 topCol = float3(1.0, 0.64, 0.30);
        float3 botCol = float3(0.10, 0.42, 0.58);
        float3 sheet = mix(botCol, topCol, pow(grad, 1.35)) * (0.14 + 0.42 * pow(grad, 2.2)) * rib * wavePulse;
        col += sheet * behindHead;
        alpha = max(alpha, (0.10 + 0.36 * pow(grad, 1.8)) * behindHead);
    }

    // 3. Multi-layered glowing molten-gold spline (crisp white core + wide HDR bloom!)
    if (inSpan > 0.5 && behindHead > 0.001) {
        // Compute true perpendicular distance to spline using local finite difference
        float eps = 0.006;
        float sL = baseY - sampleCurve(graph, worldX - eps) * chartH;
        float sR = baseY - sampleCurve(graph, worldX + eps) * chartH;
        float slope = (sR - sL) / (2.0 * eps);
        float perpDist = abs(dY) / sqrt(1.0 + slope * slope);

        // Moving energy pulse traveling forward toward the peak!
        float shimmer = 0.85 + 0.35 * exp(-pow(fract(worldX * 1.4 - t * 0.55) - 0.5, 2.0) * 40.0);
        float core = exp(-perpDist * 460.0) * 1.55;
        float glowInner = exp(-perpDist * 88.0) * 0.68;
        float glowWide = exp(-perpDist * 18.0) * 0.24;

        float3 coreCol = float3(1.0, 0.96, 0.86);
        float3 haloCol = mix(float3(1.0, 0.58, 0.28), float3(1.0, 0.82, 0.44), curveVal);
        float3 lineRgb = (coreCol * core + haloCol * (glowInner + glowWide)) * shimmer * behindHead;
        col += lineRgb;
        alpha = max(alpha, saturate((core + glowInner + glowWide) * behindHead));
    }

    // 4. Leading Comet Head Spark + Trail (EDR HDR flare flying across screen!)
    float headY = baseY - sampleCurve(graph, drawU) * chartH;
    float2 dHead = float2((worldX - drawU) * aspect, worldY - headY);
    float distH = length(dHead);
    if (drawU > 0.002 && drawU < 0.999) {
        float spark = exp(-distH * 145.0) * 1.85 + exp(-distH * 28.0) * 0.55;
        col += float3(1.0, 0.88, 0.62) * spark;
        alpha = max(alpha, saturate(spark));
    }

    // 5. Peak Explosion: vertical golden light pillar + expanding shockwave ring on November 22!
    if (drawU >= peakU - 0.005) {
        float peakY = baseY - sampleCurve(graph, peakU) * chartH;
        float2 dPeak = float2((worldX - peakU) * aspect, worldY - peakY);
        float pd = length(dPeak);
        float pillarFade = smoothstep(peakU - 0.005, peakU + 0.04, drawU);

        // Tall laser light column rising from peak into sky
        float beam = exp(-abs(worldX - peakU) * 180.0) * smoothstep(baseY + 0.02, peakY, worldY) * 0.72;
        float beamUp = exp(-abs(worldX - peakU) * 95.0) * smoothstep(peakY - 0.36, peakY, worldY) * smoothstep(peakY + 0.02, peakY - 0.02, worldY) * 0.45;
        float orb = exp(-pd * 52.0) * (1.25 + peakHit * 1.4);
        col += float3(1.0, 0.88, 0.64) * (beam + beamUp + orb) * pillarFade;
        alpha = max(alpha, saturate((beam + beamUp + orb) * pillarFade));

        // Expanding shockwave ring right on summit impact!
        if (peakHit > 0.01) {
            float rad = 0.02 + (1.0 - peakHit) * 0.36;
            float ring = smoothstep(0.014, 0.0, abs(pd - rad)) * peakHit;
            col += float3(1.0, 0.90, 0.68) * ring * 1.3;
            alpha = max(alpha, saturate(ring));
        }
    }

    // 6. Rising cinematic golden embers around the active graph
    float2 ep = float2(worldX * 14.0, uv.y * 18.0 + t * 0.55);
    float2 eid = floor(ep);
    float2 ef = fract(ep) - 0.5;
    float eh = hash21(eid);
    if (eh > 0.88) {
        float2 eo = float2(sin(t * 1.4 + eh * 30.0), cos(t * 1.1 + eh * 20.0)) * 0.25;
        float ember = smoothstep(0.11, 0.01, length(ef - eo));
        col += float3(1.0, 0.78, 0.44) * ember * 0.42 * smoothstep(0.95, 0.25, abs(uv.y - 0.52));
    }

    return float4(col, saturate(alpha));
}
"""

struct MarvelUniforms {
    var xform: SIMD4<Float>
    var rot: SIMD4<Float>
    var color: SIMD4<Float>
    var color2: SIMD4<Float>
    var color3: SIMD4<Float>
    var info: SIMD4<Float>
    var vp: SIMD4<Float>
    var extra: SIMD4<Float>
    var cam: SIMD4<Float>
    var fx: SIMD4<Float>
}

private struct TunnelPlate {
    let texIndex: Int
    let z0: Float
    let tx: Float
    let ty: Float
    let rotYDeg: Float
    let rotZDeg: Float
    let isHeroTrack: Bool
}

final class MetalFlashbackRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let offscreenPipeline: MTLRenderPipelineState
    private var offscreenTex: MTLTexture?
    private var textures: [MTLTexture] = []
    private var tunnelPlates: [TunnelPlate] = []
    private var lastUploadGen: Int = -1
    private var waveBuffer: MTLBuffer!
    private var graphBuffer: MTLBuffer!
    private var graphPeakU: Float = 0.72
    private var peakHour: Int = 17
    private var dummyTexture: MTLTexture!

    private var currentWashCenter = SIMD3<Float>(0.118, 0.133, 0.180)
    private var currentWashMid = SIMD3<Float>(0.027, 0.043, 0.078)
    private var currentWashEdge = SIMD3<Float>(0.016, 0.024, 0.043)
    private var currentWashPos = SIMD2<Float>(0.50, 0.44)

    let script: FlashbackScript
    let audioTelemetry: AudioTelemetry
    var getState: () -> (slideIndex: Int, slideElapsedMs: Double, isLoaded: Bool, showCurtain: Bool, navDir: Float)

    init(device: MTLDevice, script: FlashbackScript, audioTelemetry: AudioTelemetry,
         getState: @escaping () -> (Int, Double, Bool, Bool, Float)) {
        self.device = device
        self.script = script
        self.audioTelemetry = audioTelemetry
        self.getState = getState
        self.queue = device.makeCommandQueue()!

        let lib = try! device.makeLibrary(source: marvelShaderSource, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "vs")
        d.fragmentFunction = lib.makeFunction(name: "fs")
        let ca = d.colorAttachments[0]!
        ca.pixelFormat = .rgba16Float
        ca.isBlendingEnabled = true
        ca.sourceRGBBlendFactor = .one
        ca.sourceAlphaBlendFactor = .one
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.pipeline = try! device.makeRenderPipelineState(descriptor: d)
        ca.pixelFormat = .bgra8Unorm
        self.offscreenPipeline = try! device.makeRenderPipelineState(descriptor: d)
        self.waveBuffer = device.makeBuffer(length: 64 * MemoryLayout<Float>.stride, options: .storageModeShared)!
        self.graphBuffer = device.makeBuffer(length: 128 * MemoryLayout<Float>.stride, options: .storageModeShared)!
        super.init()
        self.dummyTexture = makeSolidTexture()
    }

    func uploadGraph(dayPlays: [String: Int], busiestRaw: String, peakHour: Int = 17) {
        self.peakHour = max(0, min(23, peakHour))
        let gp = graphBuffer.contents().assumingMemoryBound(to: Float.self)
        let sorted = dayPlays.keys.sorted().map { ($0, Float(dayPlays[$0] ?? 0)) }
        guard sorted.count >= 2 else {
            for i in 0..<128 { gp[i] = sin(Float(i) / 127.0 * .pi) * 0.8 }
            graphPeakU = 0.5
            return
        }
        let maxVal = max(1.0, sorted.map(\.1).max() ?? 1.0)
        // Gently resample real daily listening counts into 128 smooth normalized samples (0..1)
        var peakIdx = sorted.firstIndex(where: { $0.0 == busiestRaw }) ?? (sorted.count - 1)
        var rawSamples = [Float](repeating: 0, count: 128)
        for i in 0..<128 {
            let u = Float(i) / 127.0 * Float(sorted.count - 1)
            let a = Int(floor(u))
            let b = min(sorted.count - 1, a + 1)
            let frac = u - Float(a)
            rawSamples[i] = mix(sorted[a].1, sorted[b].1, frac) / maxVal
        }
        // Light 3-tap cinematic smoothing while preserving the sharp peak spike!
        for i in 0..<128 {
            let l = rawSamples[max(0, i - 1)], c = rawSamples[i], r = rawSamples[min(127, i + 1)]
            let blended = (l * 0.22 + c * 0.56 + r * 0.22)
            gp[i] = c > 0.90 ? c : blended
        }
        // Recompute exact peak normalized U
        var bestI = 0
        for i in 1..<128 { if gp[i] > gp[bestI] { bestI = i } }
        if sorted.count > 1 && bestI == 0 { bestI = min(127, Int(Float(peakIdx) / Float(sorted.count - 1) * 127.0)) }
        graphPeakU = Float(bestI) / 127.0
        _ = peakIdx
    }

    func uploadMedia(tracks: [LoadedTrack], extraCovers: [CGImage], generation: Int) {
        guard generation != lastUploadGen else { return }
        lastUploadGen = generation
        var built: [MTLTexture] = tracks.enumerated().map { idx, t in
            makeTexture(from: t.coverImage, size: idx == 0 ? 1024 : 512)
        }
        for img in extraCovers { built.append(makeTexture(from: img, size: 512)) }
        self.textures = built

        let totalTex = max(1, built.count)
        let passEvents = script.passEvents
        var plates: [TunnelPlate] = []
        for i in 0..<18 {
            let side: Float = (i % 2 == 0) ? -1.0 : 1.0
            let pe = passEvents[i % passEvents.count]
            let isRealPass = i < 16 && (i % 2 == 0)
            let texIdx = isRealPass ? (pe.slotIndex % min(8, totalTex)) : ((i + 3) % totalTex)
            plates.append(TunnelPlate(
                texIndex: texIdx,
                z0: -Float(i) * 225.0 - 110.0,
                tx: side * (22.0 + Float(i % 3) * 15.0),
                ty: Float((i % 3) - 1) * 32.0,
                rotYDeg: -side * (9.0 + Float(i % 4) * 3.2),
                rotZDeg: Float((i % 5) - 2) * 1.9,
                isHeroTrack: isRealPass
            ))
        }
        self.tunnelPlates = plates
    }

    private func makeSolidTexture() -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        let t = device.makeTexture(descriptor: d)!
        var px: [UInt8] = [12, 16, 26, 255]
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return t
    }

    private func makeTexture(from img: CGImage, size: Int) -> MTLTexture {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        let k = CGFloat(size) / CGFloat(min(img.width, img.height))
        let w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
        ctx.draw(img, in: CGRect(x: (CGFloat(size) - w) / 2, y: (CGFloat(size) - h) / 2, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true)
        let t = device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: ctx.data!, bytesPerRow: size * 4)
        if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: t); blit.endEncoding(); cmd.commit()
        }
        return t
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let (slideIdx, slideMs, isLoaded, showCurtain, navDir) = getState()
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        let vpW = Float(max(1, view.bounds.width))
        let vpH = Float(max(1, view.bounds.height))
        let scale = Float(view.drawableSize.width / max(1, view.bounds.width))
        let hdr = Float(view.window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)

        encodeScene(enc: enc, pipelineState: pipeline,
                    slideIdx: slideIdx, slideMs: slideMs,
                    isLoaded: isLoaded, showCurtain: showCurtain, navDir: navDir,
                    vpW: vpW, vpH: vpH, scale: scale, hdrHeadroom: hdr, snapWash: false)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    func renderOffscreenBGRA(slideIdx: Int, slideMs: Double, navDir: Float,
                             width: Int, height: Int,
                             into baseAddr: UnsafeMutableRawPointer, bytesPerRow: Int) {
        if offscreenTex == nil || offscreenTex!.width != width || offscreenTex!.height != height {
            let td = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
            )
            td.usage = [.renderTarget, .shaderRead]
            td.storageMode = .shared
            offscreenTex = device.makeTexture(descriptor: td)
        }
        guard let target = offscreenTex, let cmd = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1.0)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        let vpW: Float = 405.0
        let vpH: Float = 720.0
        let scale = Float(width) / vpW
        encodeScene(enc: enc, pipelineState: offscreenPipeline,
                    slideIdx: slideIdx, slideMs: slideMs,
                    isLoaded: !textures.isEmpty, showCurtain: false, navDir: navDir,
                    vpW: vpW, vpH: vpH, scale: scale, hdrHeadroom: 1.0, snapWash: true)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        target.getBytes(baseAddr, bytesPerRow: bytesPerRow,
                        from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }

    private func encodeScene(enc: MTLRenderCommandEncoder,
                             pipelineState: MTLRenderPipelineState,
                             slideIdx: Int, slideMs: Double,
                             isLoaded: Bool, showCurtain: Bool, navDir: Float,
                             vpW: Float, vpH: Float, scale: Float,
                             hdrHeadroom: Float, snapWash: Bool) {
        let vp = SIMD2<Float>(vpW, vpH)
        let mid = vp * 0.5
        let minDim = min(vpW, vpH)
        let unitScale = minDim / 394.0
        let sec = Float(slideMs / 1000.0)

        let snap = audioTelemetry.snapshot()
        let wp = waveBuffer.contents().assumingMemoryBound(to: Float.self)
        for i in 0..<64 { wp[i] = snap.waveform[i] }

        let spec = script.slides[min(max(0, slideIdx), script.slides.count - 1)]
        let slideProg = Float(max(0.0, min(1.0, slideMs / max(1.0, spec.durationMs))))
        if snapWash {
            currentWashCenter = colorFromHex(spec.washCenterHex)
            currentWashMid    = colorFromHex(spec.washMidHex)
            currentWashEdge   = colorFromHex(spec.washEdgeHex)
            currentWashPos    = SIMD2<Float>(spec.washX, spec.washY)
        } else {
            let lerpRate: Float = 0.085
            currentWashCenter += (colorFromHex(spec.washCenterHex) - currentWashCenter) * lerpRate
            currentWashMid    += (colorFromHex(spec.washMidHex)    - currentWashMid)    * lerpRate
            currentWashEdge   += (colorFromHex(spec.washEdgeHex)   - currentWashEdge)   * lerpRate
            currentWashPos    += (SIMD2<Float>(spec.washX, spec.washY) - currentWashPos) * lerpRate
        }

        // Global dynamic camera rig (slow Ken-Burns breathing + subtle chase pan on slide switches!)
        let globalCamX: Float
        let globalCamY: Float
        let globalRoll: Float
        let sweepAmt: Float
        let cutKick: Float
        let gridAmt: Float

        if slideIdx == 0 && !showCurtain {
            let tunnelDur = script.meta.tunnelDurationMs
            let lockMs = script.meta.heroLockTimeMs
            if slideMs < tunnelDur {
                let u = Float(slideMs / tunnelDur)
                let pan = script.passEvents.compactMap { script.evaluatePass($0, atMs: slideMs) }.max(by: { $0.gain < $1.gain })?.pan ?? 0
                globalCamX = (sin(sec * 2.1) * 14.0 + pan * 26.0) * unitScale
                globalCamY = (cos(sec * 1.7) * 11.0 - sin(sec * 3.1) * 5.0) * unitScale
                globalRoll = (sin(sec * 1.8) * 0.036 + pan * 0.042) * (0.45 + 0.55 * u)
                sweepAmt = 0
                cutKick = 0
                gridAmt = 0
            } else {
                let dt = Float(max(0.0, (slideMs - lockMs) / 1000.0))
                let recoil = exp(-dt * 7.5)
                globalCamX = sin(dt * 42.0) * recoil * 8.0 * unitScale + sin(sec * 0.7) * 6.0 * unitScale
                globalCamY = cos(dt * 37.0) * recoil * 7.0 * unitScale + cos(sec * 0.55) * 5.0 * unitScale
                globalRoll = sin(dt * 19.0) * recoil * 0.022 + sin(sec * 0.45) * 0.008
                sweepAmt = max(0, 1.0 - dt / 0.95)
                cutKick = recoil * 0.6
                gridAmt = min(1.0, dt / 0.6) * 0.45
            }
        } else {
            // Story chapter keynote camera whip-in + gentle parallax drift!
            let enterWhip = Float(pow(max(0.0, 1.0 - slideMs / 620.0), 3.0))
            globalCamX = navDir * enterWhip * 46.0 * unitScale + sin(sec * 0.75) * 10.0 * unitScale
            globalCamY = enterWhip * 18.0 * unitScale + cos(sec * 0.52) * 8.0 * unitScale
            globalRoll = 0
            sweepAmt = slideMs < 900 ? Float(1.0 - slideMs / 900.0) : 0
            cutKick = slideMs < 320 ? Float(pow(1.0 - slideMs / 320.0, 2.0)) : 0
            gridAmt = spec.id == "summary" ? 2.0 : (showCurtain ? 0.45 : 0.85)
        }

        let camVec = SIMD4<Float>(globalCamX, globalCamY, globalRoll, slideProg)
        let fxVec = SIMD4<Float>(sweepAmt, cutKick, gridAmt, navDir >= 0 ? 1.0 : -1.0)

        enc.setRenderPipelineState(pipelineState)
        enc.setFragmentBuffer(waveBuffer, offset: 0, index: 1)
        enc.setFragmentBuffer(graphBuffer, offset: 0, index: 2)

        func quad(_ mode: Float,
                  xform: SIMD4<Float> = .zero,
                  rot: SIMD4<Float> = .zero,
                  color: SIMD4<Float> = .init(0, 0, 0, 1),
                  color2: SIMD4<Float> = .zero,
                  color3: SIMD4<Float> = .zero,
                  infoZ: Float = 0.5, infoW: Float = 0.5,
                  extra: SIMD4<Float> = .zero,
                  tex: MTLTexture? = nil) {
            var u = MarvelUniforms(
                xform: xform, rot: rot,
                color: color, color2: color2, color3: color3,
                info: .init(mode, sec, infoZ, infoW),
                vp: .init(vp.x, vp.y, scale, snap.bass),
                extra: extra, cam: camVec, fx: fxVec
            )
            enc.setVertexBytes(&u, length: MemoryLayout<MarvelUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<MarvelUniforms>.stride, index: 0)
            enc.setFragmentTexture(tex ?? dummyTexture, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        // 1. Living radial wash + SaaS parallax micro-grid + bokeh + diagonal glass light-sweep
        quad(1,
             color: .init(currentWashCenter.x, currentWashCenter.y, currentWashCenter.z, 1.0),
             color2: .init(currentWashMid.x, currentWashMid.y, currentWashMid.z, 0.0),
             color3: .init(currentWashEdge.x, currentWashEdge.y, currentWashEdge.z, 0.0),
             infoZ: currentWashPos.x, infoW: currentWashPos.y)

        if slideIdx == 0 && !showCurtain && isLoaded && !textures.isEmpty {
            let tunnelDur = script.meta.tunnelDurationMs
            let lockMs = script.meta.heroLockTimeMs
            if script.isSilenceGap(atMs: slideMs) {
                quad(6, color: .init(0, 0, 0, 0.02), color2: .init(0.90, 0, 0, 0))
                return
            }

            let ringSz = minDim * (0.88 + Float(slideMs / tunnelDur) * 0.14)
            quad(2, xform: .init(vpW * 0.5 - globalCamX * 0.22, vpH * 0.44 - globalCamY * 0.22, 0, 0),
                 rot: .init(0, 0, ringSz, ringSz),
                 color: .init(1, 1, 1, slideMs < tunnelDur ? 0.94 : 0.46))

            if slideMs < tunnelDur {
                let t = Float(max(0.0, min(1.0, slideMs / tunnelDur)))
                let travel = 480.0 * t + 3900.0 * pow(t, 2.85)
                let plateSz = 248.0 * unitScale
                // Dynamic dolly-zoom FOV punch: narrows slightly as tunnel rushes to vertigo!
                let persp = mix(930.0, 720.0, pow(t, 1.6)) * unitScale
                let velNorm = min(1.0, 0.14 + pow(t, 1.9) * 0.86)

                let visible = tunnelPlates.compactMap { p -> (TunnelPlate, Float)? in
                    let z = p.z0 + travel
                    guard z >= -2000 && z <= 690 else { return nil }
                    return (p, z)
                }.sorted { $0.1 < $1.1 }

                for (p, zRaw) in visible {
                    let z = zRaw * unitScale
                    let vis: Float = zRaw < -1250 ? (zRaw + 2000.0) / 750.0 : (zRaw > 280 ? max(0.0, (690.0 - zRaw) / 410.0) : 1.0)
                    let tf = max(0.0, 1.0 - max(0.0, zRaw) / 700.0)
                    let fog = max(0.0, min(0.64, (-zRaw - 520.0) / 1400.0))
                    let blurAmt = velNorm * (p.isHeroTrack ? 0.055 : 0.09) * (zRaw > 80 ? 1.55 : 0.65)
                    quad(0,
                         xform: .init(p.tx * unitScale * tf, p.ty * unitScale * tf, z, persp),
                         rot: .init((p.rotYDeg * .pi / 180.0) * tf, (p.rotZDeg * .pi / 180.0) * tf, plateSz, 12.0 * unitScale),
                         color: .init(0, 0, 0, vis * 0.96),
                         color2: .init(fog, 0, 0, blurAmt),
                         color3: .init(0, 0, 0, p.isHeroTrack ? 0.44 : 0.28),
                         extra: .init(0, 0, 1.0, 1.0),
                         tex: textures[p.texIndex % textures.count])
                }
            } else {
                let dt = max(0.0, (slideMs - lockMs) / 1000.0)
                let snapEase = Float(1.0 - pow(1.0 - min(1.0, dt / 0.82), 4.0))
                let fadeIn = Float(min(1.0, dt / 0.40))
                let alpha = fadeIn * fadeIn * (3.0 - 2.0 * fadeIn)
                let slowDolly = 1.0 + Float(dt) * 0.018 // subtle cinematic slow push-in while holding #1!
                let zoom = mix(1.13, 1.0, snapEase) * slowDolly
                let heroSz = minDim * 0.605 * zoom
                let heroCenter = SIMD2<Float>(vpW * 0.5 - globalCamX * 0.25, vpH * 0.42 - globalCamY * 0.25)

                // NO circular visualizer ring at Slide 1 end — clean warm shadow & gold backlight only!
                quad(3, xform: .init(heroCenter.x, heroCenter.y, 0, 0),
                     rot: .init(0, 0, heroSz * 1.24, 34.0 * unitScale),
                     color: .init(0.91, 0.74, 0.47, alpha * 0.26))

                quad(3, xform: .init(heroCenter.x, heroCenter.y + 18 * unitScale, 0, 0),
                     rot: .init(0, 0, heroSz * 1.06, 26.0 * unitScale),
                     color: .init(0, 0, 0, alpha * 0.90))

                // Subtle 3D floating tilt on hero lock as camera drifts!
                quad(0,
                     xform: .init(0, heroCenter.y - mid.y, 0, 860 * unitScale),
                     rot: .init(sin(sec * 0.85) * 0.045, cos(sec * 0.65) * 0.012, heroSz, 18.0 * unitScale),
                     color: .init(0, 0, 0, alpha),
                     color2: .init(0, 0, 0, 0),
                     color3: .init(0, 0, 0, 0.45),
                     extra: .init(0, 0, 0.0, 1.0),
                     tex: textures[0])

                let flashAmt: Float = dt < 0.18 ? Float(1.0 - dt / 0.18) : 0.0
                let flareAmt: Float = dt < 0.76 ? Float(1.0 - pow(dt / 0.76, 1.5)) : 0.0
                let flareSpan: Float = Float(min(1.12, 0.28 + dt * 2.3))
                if flashAmt > 0.002 || flareAmt > 0.002 {
                    let boost = min(max(hdrHeadroom, 1.0), 1.95)
                    let fTint = colorFromHex(script.palette.flashHex) * boost
                    quad(4, color3: .init(fTint.x, fTint.y, fTint.z, 1.0),
                         extra: .init(flashAmt, flareAmt, 0, flareSpan))
                }
            }
        }

        // Slide 04 ("clock"): Time-of-day ambient sky shader (Morning / Noon / Evening Golden Hour / Night)!
        if spec.id == "clock" && !showCurtain {
            let slot: Float = {
                switch peakHour {
                case 5...10:  return 0.0
                case 11...15: return 1.0
                case 16...19: return 2.0
                default:      return 3.0
                }
            }()
            quad(8, infoZ: Float(peakHour), infoW: slot)
        }

        // Slide 03 ("busiest"): Full-bleed 120fps cinematic 3D drone-chase flying graph right in Metal!
        if spec.id == "busiest" && !showCurtain {
            let rawDraw = Float(max(0.0, min(1.0, (slideMs - 140.0) / 2450.0)))
            let easedDraw = rawDraw * rawDraw * (3.0 - 2.0 * rawDraw)

            // Smooth drone close-up (1.68× chasing the glowing tip!) -> wide hero pull-back (1.0×)!
            let pullRaw = Float(max(0.0, min(1.0, (slideMs - 1650.0) / 1350.0)))
            let pullEase = 1.0 - pow(1.0 - pullRaw, 3.0)
            let zoom = mix(1.68, 1.0, pullEase)
            let chaseTarget = min(max(0.18, easedDraw - 0.03), 0.84)
            let camU = mix(chaseTarget, 0.50, pullEase)

            // Exact frame-locked shockwave the instant the comet spark kisses November 22!
            let peakHit: Float = {
                if easedDraw < graphPeakU { return 0.0 }
                let span = max(0.001, (easedDraw - graphPeakU) / 0.28)
                return span < 1.0 ? (1.0 - span) : 0.0
            }()
            var u7 = MarvelUniforms(
                xform: .zero, rot: .zero,
                color: .init(1, 1, 1, 1), color2: .zero, color3: .zero,
                info: .init(7.0, sec, 0.5, 0.5),
                vp: .init(vp.x, vp.y, scale, snap.bass),
                extra: .init(easedDraw, graphPeakU, zoom, camU),
                cam: .init(globalCamX, globalCamY, peakHit, slideProg),
                fx: fxVec
            )
            enc.setVertexBytes(&u7, length: MemoryLayout<MarvelUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u7, length: MemoryLayout<MarvelUniforms>.stride, index: 0)
            enc.setFragmentTexture(dummyTexture, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        quad(6, color: .init(0, 0, 0, 0.042), color2: .init(0.56, 0, 0, 0))
    }
}
