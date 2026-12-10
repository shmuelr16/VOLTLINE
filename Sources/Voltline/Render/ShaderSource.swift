// Metal shaders are compiled at runtime from source (no offline Metal toolchain needed).
let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct FrameUniforms {
    float4x4 viewProj;
    float4x4 invViewProj;
    float4x4 arenaModel;
    float4x4 invArenaModel;
    float4 cameraPos;      // xyz, w = time
    float4 params;         // x = reflection pass, y = unused, z = arena radius/half, w = isCircle
    float4 fogColor;       // rgb, w = density
    float4 lightDir;
    float4 gridColor;      // rgb, w = intensity
    float4 targetSize;     // xy = pixels, zw = 1/pixels
    float4 arenaInfo;      // x = current half, y = has arena, z = wall warn
    float4 camRight;
    float4 camUp;
    float4 misc;           // x = light count, y = rain alpha, z = speed, w = unused
    float4 lights[8];
    float4 lightColors[8];
};

struct Instance {
    float4x4 model;
    float4 tint;
    float4 params;
};

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float hash11(float n) { return fract(sin(n * 12.9898) * 43758.5453); }

float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fogFactor(float3 wp, constant FrameUniforms& U) {
    float d = distance(wp, U.cameraPos.xyz);
    float f = 1.0 - exp(-d * U.fogColor.w);
    float h = clamp(1.0 - wp.y / 260.0, 0.0, 1.0);
    return clamp(f * mix(0.5, 1.0, h), 0.0, 1.0);
}

float3 applyFog(float3 col, float3 wp, constant FrameUniforms& U) {
    return mix(col, U.fogColor.rgb, fogFactor(wp, U));
}

// ---------------------------------------------------------------- Lit meshes

struct VSIn {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
    float3 color [[attribute(2)]];
    float glow [[attribute(3)]];
};

struct LitOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float3 color;
    float glow;
    float3 localPos;
    float3 scale;
    float4 tint;
    float4 params;
};

vertex LitOut lit_vs(VSIn in [[stage_in]],
                     const device Instance* inst [[buffer(1)]],
                     constant FrameUniforms& U [[buffer(2)]],
                     uint iid [[instance_id]]) {
    Instance I = inst[iid];
    float4 wp = I.model * float4(in.position, 1.0);
    LitOut o;
    o.position = U.viewProj * wp;
    o.worldPos = wp.xyz;
    o.normal = normalize((I.model * float4(in.normal, 0.0)).xyz);
    o.color = in.color;
    o.glow = in.glow;
    o.localPos = in.position;
    o.scale = float3(length(I.model[0].xyz), length(I.model[1].xyz), length(I.model[2].xyz));
    o.tint = I.tint;
    o.params = I.params;
    return o;
}

// Rider poses: params.z = signed lean (right target 0, left target 1), params.w = tuck (target 2, may be negative).
vertex LitOut lit_morph_vs(VSIn in [[stage_in]],
                           const device Instance* inst [[buffer(1)]],
                           constant FrameUniforms& U [[buffer(2)]],
                           const device float* M [[buffer(4)]],
                           constant uint& count [[buffer(5)]],
                           uint vid [[vertex_id]],
                           uint iid [[instance_id]]) {
    Instance I = inst[iid];
    float wr = max(I.params.z, 0.0), wl = max(-I.params.z, 0.0), wt = I.params.w;
    uint a = vid * 6, s = count * 6;
    float3 pR = float3(M[a], M[a + 1], M[a + 2]), nR = float3(M[a + 3], M[a + 4], M[a + 5]);
    float3 pL = float3(M[s + a], M[s + a + 1], M[s + a + 2]), nL = float3(M[s + a + 3], M[s + a + 4], M[s + a + 5]);
    float3 pT = float3(M[2 * s + a], M[2 * s + a + 1], M[2 * s + a + 2]);
    float3 nT = float3(M[2 * s + a + 3], M[2 * s + a + 4], M[2 * s + a + 5]);
    float3 p = in.position + wr * (pR - in.position) + wl * (pL - in.position) + wt * (pT - in.position);
    float3 n = in.normal + wr * (nR - in.normal) + wl * (nL - in.normal) + wt * (nT - in.normal);
    float4 wp = I.model * float4(p, 1.0);
    LitOut o;
    o.position = U.viewProj * wp;
    o.worldPos = wp.xyz;
    o.normal = normalize((I.model * float4(n, 0.0)).xyz);
    o.color = in.color;
    o.glow = in.glow;
    o.localPos = p;
    o.scale = float3(length(I.model[0].xyz), length(I.model[1].xyz), length(I.model[2].xyz));
    o.tint = I.tint;
    o.params = float4(I.params.xy, 0, 0);
    return o;
}

float edgeAmount(float3 lp, float3 scale, float width) {
    float3 d = scale * 0.5 - abs(lp * scale);
    float e = min(min(max(d.x, d.y), max(d.y, d.z)), max(d.x, d.z));
    return smoothstep(width, 0.0, e);
}

fragment float4 lit_fs(LitOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float3 V = normalize(U.cameraPos.xyz - in.worldPos);
    float3 N = normalize(in.normal);
    N = dot(N, V) < 0.0 ? -N : N;   // two-sided: open shells and interiors light correctly
    float3 L = normalize(U.lightDir.xyz);
    float3 H = normalize(L + V);
    float ndl = max(dot(N, L), 0.0);
    float hemi = 0.5 + 0.5 * N.y;
    float3 albedo = in.color;
    float mode = in.params.x;
    float glowI = in.tint.a;
    float gT = saturate(in.glow);           // racer-colored glow
    float gF = max(-in.glow, 0.0);          // fixed-color emitter (headlights, screens)
    float gM = step(0.001, abs(in.glow));   // emissive surfaces skip diffuse light and reflections

    float3 col = albedo * (0.35 * hemi + 0.8 * ndl) * float3(0.75, 0.85, 1.0) * (1.0 - gM);
    float spec = pow(max(dot(N, H), 0.0), 70.0) * 0.45;
    col += spec * float3(0.55, 0.75, 1.0) * (1.0 - gM);
    float fres = pow(1.0 - max(dot(N, V), 0.0), 4.0);
    col += fres * float3(0.04, 0.1, 0.18) * (1.0 - gM);
    // Downward bounce from the glowing floor grid.
    col += max(-N.y, 0.0) * U.gridColor.rgb * 0.05;

    col += gT * glowI * (in.tint.rgb + 0.1) + albedo * gF;

    // Glossy clear-coat: reflect a stylized neon horizon so dark hulls keep a readable silhouette.
    float3 R = reflect(-V, N);
    float horizon = exp(-abs(R.y) * 5.0);
    float3 envC = U.gridColor.rgb * 0.22 * horizon + float3(0.015, 0.025, 0.04) * saturate(R.y)
                + U.gridColor.rgb * 0.12 * saturate(-R.y);
    float F = 0.04 + 0.96 * pow(1.0 - max(dot(N, V), 0.0), 5.0);
    float gloss = (mode < 0.5) ? 1.0 : 0.35;
    col += envC * F * (1.0 - gM) * gloss;
    // Nearby bike glow lights the surfaces around it.
    int lcount = mode < 0.5 ? int(U.misc.x) : 0;   // vehicles and props only; buildings skip it
    for (int i = 0; i < lcount; i++) {
        float3 d = U.lights[i].xyz - in.worldPos;
        float d2 = dot(d, d);
        float ndl2 = max(dot(N, d * rsqrt(d2 + 1e-4)), 0.0);
        col += U.lightColors[i].rgb * U.lights[i].w * ndl2 * (albedo * 2.0 + 0.015) / (1.0 + d2 * 0.6) * (1.0 - gM);
    }
    if (mode < 0.5) {
        // Vehicles: faint rim in their own color.
        col += in.tint.rgb * fres * 0.05 * min(glowI, 5.0) * (1.0 - gM);
    }

    if (mode > 0.5 && mode < 1.5) {
        // Matte black architecture with glowing energy edges and data bands.
        float edge = edgeAmount(in.localPos, in.scale, 0.55);
        col += in.tint.rgb * glowI * edge;
        if (abs(N.y) < 0.5) {
            float level = floor(in.worldPos.y / 7.0);
            float band = fract(in.worldPos.y / 7.0);
            float bandLine = smoothstep(0.05, 0.0, abs(band - 0.5));
            float colId = floor(dot(in.worldPos.xz, float2(0.11, 0.13)));
            float on = step(0.6, hash21(float2(level, colId + in.params.z)));
            float pulse = 0.6 + 0.4 * sin(U.cameraPos.w * 1.5 + level * 0.7 + in.params.z);
            col += in.tint.rgb * bandLine * on * in.params.y * pulse;
        }
    } else if (mode > 1.5 && mode < 2.5) {
        // Arena deck / ramps: grid on top + glowing edges.
        if (N.y > 0.9) {
            float2 g = abs(fract(in.worldPos.xz / 4.0 - 0.5) - 0.5) * 4.0;
            float2 fw = fwidth(in.worldPos.xz) * 1.5 + 0.05;
            float line = 1.0 - min(smoothstep(0.0, fw.x, g.x), smoothstep(0.0, fw.y, g.y));
            col += U.gridColor.rgb * line * 0.8;
        }
        col += in.tint.rgb * glowI * edgeAmount(in.localPos - float3(0, in.params.y, 0), in.scale, 0.35);
    } else if (mode > 2.5 && mode < 3.5) {
        // Energy cell: pulsing core
        col = in.tint.rgb * glowI * (0.6 + 0.6 * fres);
    }
    col = applyFog(col, in.worldPos, U);
    return float4(col, 1.0);
}

// Tinted glass canopy: fresnel reflection of the neon horizon over a smoky transmission.
fragment float4 glass_fs(LitOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float3 N = normalize(in.normal);
    float3 V = normalize(U.cameraPos.xyz - in.worldPos);
    float ndv = abs(dot(N, V));
    float F = 0.05 + 0.95 * pow(1.0 - ndv, 4.0);
    float3 R = reflect(-V, N);
    float horizon = exp(-abs(R.y) * 4.0);
    float3 env = U.gridColor.rgb * 0.55 * horizon + float3(0.05, 0.08, 0.12) * saturate(R.y) + in.tint.rgb * 0.12;
    float a = clamp(0.07 + F * 0.5, 0.0, 0.75);
    float3 c = env * F + in.tint.rgb * 0.015;
    float f = fogFactor(in.worldPos, U);
    c = mix(c, U.fogColor.rgb * a, f);
    return float4(c, a);
}

// Translucent hologram (ghost lap).
fragment float4 holo_fs(LitOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float3 N = normalize(in.normal);
    float3 V = normalize(U.cameraPos.xyz - in.worldPos);
    float fres = pow(1.0 - abs(dot(N, V)), 2.0);
    float scan = 0.55 + 0.45 * sin(in.worldPos.y * 50.0 - U.cameraPos.w * 9.0);
    float3 c = in.tint.rgb * (0.05 + fres * 0.9 + saturate(abs(in.glow)) * 0.9) * scan * in.params.y;
    c *= 1.0 - fogFactor(in.worldPos, U);
    return float4(c, 0.0);
}

// Holographic billboard with an original logo atlas.
fragment float4 sign_fs(LitOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]],
                        texture2d<float> atlas [[texture(0)]], sampler s [[sampler(0)]]) {
    float t = U.cameraPos.w;
    float2 uv = in.color.xy;
    float4 rect = in.params;
    float glitch = step(0.965, hash21(float2(floor(t * 9.0 + in.tint.a), floor(uv.y * 14.0)))) * 0.02;
    float2 auv = rect.xy + clamp(uv + float2(glitch, 0), 0.0, 1.0) * rect.zw;
    float4 tex = atlas.sample(s, auv);
    float scan = 0.7 + 0.3 * sin(uv.y * 260.0 - t * 12.0);
    float flick = 0.8 + 0.2 * step(0.15, hash21(float2(floor(t * 16.0), in.tint.a)));
    float2 e = min(uv, 1.0 - uv);
    float frame = smoothstep(0.03, 0.0, min(e.x, e.y));
    float3 c = tex.rgb * 2.2 * scan * flick + in.tint.rgb * (frame * 1.5 + 0.03);
    c *= 1.0 - fogFactor(in.worldPos, U) * 0.85;
    return float4(c, 0.0);
}

// ---------------------------------------------------------------- Floor

struct FloorOut {
    float4 position [[position]];
    float3 worldPos;
};

vertex FloorOut floor_vs(uint vid [[vertex_id]], constant FrameUniforms& U [[buffer(2)]]) {
    const float2 c[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
    float2 p = c[vid] * 3000.0 + U.cameraPos.xz;
    FloorOut o;
    o.worldPos = float3(p.x, 0.0, p.y);
    o.position = U.viewProj * float4(o.worldPos, 1.0);
    return o;
}

fragment float4 floor_fs(FloorOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]],
                         texture2d<float> refl [[texture(0)]], sampler s [[sampler(0)]]) {
    float3 wp = in.worldPos;
    float t = U.cameraPos.w;
    float2 p = wp.xz;
    float2 q = (U.invArenaModel * float4(wp, 1.0)).xz;
    bool inside;
    if (U.params.w > 0.5) inside = length(q) < U.params.z;
    else inside = abs(q.x) < U.arenaInfo.x && abs(q.y) < U.arenaInfo.x;
    inside = inside && U.arenaInfo.y > 0.5;
    float2 gp = inside ? q : p;

    float2 fw = fwidth(gp);
    float lod = clamp(1.0 - max(fw.x, fw.y) * 0.9, 0.0, 1.0);
    float2 g = abs(fract(gp / 4.0 - 0.5) - 0.5) * 4.0;
    float minor = 1.0 - min(smoothstep(0.04, 0.04 + fw.x * 1.5, g.x), smoothstep(0.04, 0.04 + fw.y * 1.5, g.y));
    float2 g2 = abs(fract(gp / 20.0 - 0.5) - 0.5) * 20.0;
    float major = 1.0 - min(smoothstep(0.09, 0.09 + fw.x * 1.5, g2.x), smoothstep(0.09, 0.09 + fw.y * 1.5, g2.y));
    float dist = distance(wp, U.cameraPos.xyz);
    float fade = exp(-dist * 0.0035);
    float pulse = pow(0.5 + 0.5 * sin((gp.x - gp.y) * 0.04 - t * 1.6), 10.0);
    float3 gc = inside ? U.gridColor.rgb * U.gridColor.w : float3(0.08, 0.2, 0.35) * 0.45;
    float gridI = (minor * 0.3 * lod + major * 0.85 * mix(0.4, 1.0, lod)) * fade;

    float3 col = float3(0.003, 0.004, 0.007);
    col += gc * gridI * (1.0 + pulse * 2.0);

    // Wet floor: puddles reflect more and ripple slightly.
    float n = vnoise(p * 0.06) * 0.6 + vnoise(p * 0.23) * 0.4;
    float wet = smoothstep(0.38, 0.72, n);
    float2 uv = in.position.xy * U.targetSize.zw;
    float2 ripple = (float2(vnoise(p * 1.3 + t * 0.6), vnoise(p * 1.3 + 17.0 - t * 0.5)) - 0.5);
    float2 distort = ripple * mix(0.012, 0.003, wet);
    float3 r = refl.sample(s, uv + distort).rgb * 0.5;
    r += refl.sample(s, uv + distort + float2(0.0025, 0.0)).rgb * 0.25;
    r += refl.sample(s, uv + distort - float2(0.0025, 0.0)).rgb * 0.25;
    float3 V = normalize(U.cameraPos.xyz - wp);
    float fres = 0.04 + 0.96 * pow(1.0 - max(V.y, 0.0), 5.0);
    float reflectivity = mix(0.3, 0.95, wet) * mix(0.55, 1.0, fres);
    col = col * (1.0 - reflectivity * 0.3) + r * reflectivity;

    int lc = int(U.misc.x);
    for (int i = 0; i < lc; i++) {
        float3 lp = U.lights[i].xyz;
        float d2 = distance_squared(wp.xz, lp.xz) + lp.y * lp.y * 0.5;
        col += U.lightColors[i].rgb * U.lights[i].w * 0.32 / (1.0 + d2 * 0.3);
    }
    col = applyFog(col, wp, U);
    return float4(col, 1.0);
}

// ---------------------------------------------------------------- Energy walls (trails, boundaries)

struct TrailVertex {
    float4 pos;     // xyz, w = v (0 bottom .. 1 top)
    float4 color;   // rgb, a = alpha
    float4 extra;   // x = u (meters along), y = face (0 side, 1 cap), z = intensity
};

struct TrailOut {
    float4 position [[position]];
    float3 worldPos;
    float4 color;
    float v;
    float u;
    float face;
    float intensity;
};

vertex TrailOut trail_vs(uint vid [[vertex_id]], const device TrailVertex* verts [[buffer(0)]],
                         constant FrameUniforms& U [[buffer(2)]], constant float4x4& model [[buffer(3)]]) {
    TrailVertex tv = verts[vid];
    float4 wp = model * float4(tv.pos.xyz, 1.0);
    TrailOut o;
    o.position = U.viewProj * wp;
    o.worldPos = wp.xyz;
    o.color = tv.color;
    o.v = tv.pos.w;
    o.u = tv.extra.x;
    o.face = tv.extra.y;
    o.intensity = tv.extra.z;
    return o;
}

fragment float4 trail_fs(TrailOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float t = U.cameraPos.w;
    float v = in.v;
    float top = smoothstep(0.8, 1.0, v);
    float bottom = smoothstep(0.12, 0.0, v);
    float flow = 0.5 + 0.5 * sin(in.u * 1.1 - t * 16.0);
    float crackle = step(0.94, hash21(float2(floor(in.u * 2.5 + t * 37.0), floor(v * 9.0))));
    float scan = 0.85 + 0.15 * sin(v * 38.0 + t * 5.0);
    float intensity = (0.13 + 0.07 * flow) * scan + top * 2.2 + bottom * 1.0 + crackle * 0.8;
    if (in.face > 0.5) intensity = 2.6;
    // Fade walls that are right in front of the lens (e.g. your own trail under the chase camera).
    float camDist = distance(in.worldPos, U.cameraPos.xyz);
    float near = smoothstep(1.2, 7.0, camDist);
    float3 col = in.color.rgb * intensity * in.intensity * near;
    float alpha = in.color.a * clamp(0.38 + top * 0.6 + bottom * 0.3, 0.0, 1.0) * near;
    float f = fogFactor(in.worldPos, U);
    col = mix(col, U.fogColor.rgb * 0.5, f);
    return float4(col * in.color.a, alpha * (1.0 - f * 0.5));
}

// ---------------------------------------------------------------- Particles

struct Particle {
    float4 posSize;   // xyz, w = size
    float4 color;     // rgb, a = intensity
    float4 params;    // x = type (0 glow, 1 streak), yzw = velocity / streak axis
};

struct ParticleOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float type;
    float3 worldPos;
};

vertex ParticleOut particle_vs(uint vid [[vertex_id]], uint iid [[instance_id]],
                               const device Particle* ps [[buffer(1)]],
                               constant FrameUniforms& U [[buffer(2)]]) {
    const float2 c[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    Particle p = ps[iid];
    float2 k = c[vid];
    float3 pos = p.posSize.xyz;
    float3 wp;
    if (p.params.x > 0.5) {
        float3 axis = p.params.yzw;
        float len = length(axis);
        float3 ax = len > 1e-4 ? axis / len : float3(0, 1, 0);
        float3 viewDir = normalize(pos - U.cameraPos.xyz);
        float3 side = normalize(cross(ax, viewDir) + 1e-5);
        wp = pos + ax * (k.y * max(len, p.posSize.w)) + side * (k.x * p.posSize.w);
    } else {
        wp = pos + (U.camRight.xyz * k.x + U.camUp.xyz * k.y) * p.posSize.w;
    }
    ParticleOut o;
    o.position = U.viewProj * float4(wp, 1.0);
    o.uv = k;
    o.color = p.color;
    o.type = p.params.x;
    o.worldPos = wp;
    return o;
}

fragment float4 particle_fs(ParticleOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float a;
    if (in.type > 0.5) {
        a = (1.0 - abs(in.uv.x)) * (1.0 - in.uv.y * in.uv.y);
    } else {
        float d = dot(in.uv, in.uv);
        a = exp(-d * 4.0);
    }
    float3 c = in.color.rgb * in.color.a * a;
    c *= 1.0 - fogFactor(in.worldPos, U) * 0.8;
    return float4(c, 0.0);
}

// Falling data rain, fully generated on the GPU around the camera.
struct RainOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float seed;
};

vertex RainOut rain_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant FrameUniforms& U [[buffer(2)]]) {
    const float2 c[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    float fi = float(iid);
    float h1 = hash11(fi * 1.13 + 0.1), h2 = hash11(fi * 2.71 + 3.3), h3 = hash11(fi * 0.37 + 7.7), h4 = hash11(fi * 5.17 + 1.9);
    float area = 280.0, height = 170.0;
    float t = U.cameraPos.w;
    float3 cam = U.cameraPos.xyz;
    float3 p;
    float bx = h1 * area, bz = h2 * area;
    p.x = cam.x + (fract((bx - cam.x) / area) - 0.5) * area;
    p.z = cam.z + (fract((bz - cam.z) / area) - 0.5) * area;
    float speed = 18.0 + h3 * 45.0;
    p.y = fract(h4 - t * speed / height) * height;
    float len = 0.8 + h3 * 2.8;
    float3 viewDir = normalize(p - cam);
    float3 side = normalize(cross(float3(0, 1, 0), viewDir) + 1e-5);
    float2 k = c[vid];
    float3 wp = p + float3(0, 1, 0) * k.y * len + side * k.x * 0.07;
    RainOut o;
    o.position = U.viewProj * float4(wp, 1.0);
    o.uv = k;
    float bright = h2 > 0.93 ? 2.6 : 0.7;
    float3 col = h1 > 0.8 ? float3(0.75, 0.9, 1.0) : (h1 > 0.12 ? float3(0.1, 0.75, 1.0) : float3(0.9, 0.3, 1.0));
    float d = distance(wp, cam);
    float fade = smoothstep(150.0, 30.0, d) * smoothstep(0.0, 6.0, p.y) * U.misc.y;
    o.color = float4(col * bright, fade);
    o.seed = h3;
    return o;
}

fragment float4 rain_fs(RainOut in [[stage_in]]) {
    float v = in.uv.y * 0.5 + 0.5;
    float dash = step(0.35, fract(v * 4.0 + in.seed * 7.0));
    float head = smoothstep(0.7, 1.0, 1.0 - v) * 1.5;
    float a = (1.0 - abs(in.uv.x)) * (dash * 0.6 + head) * (1.0 - v * 0.5);
    return float4(in.color.rgb * a * in.color.a, 0.0);
}

// ---------------------------------------------------------------- Sky / processor ceiling

struct SkyOut {
    float4 position [[position]];
    float2 ndc;
};

vertex SkyOut sky_vs(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    SkyOut o;
    o.position = float4(p, 1.0, 1.0);
    o.ndc = p;
    return o;
}

fragment float4 sky_fs(SkyOut in [[stage_in]], constant FrameUniforms& U [[buffer(2)]]) {
    float4 w = U.invViewProj * float4(in.ndc, 1.0, 1.0);
    float3 dir = normalize(w.xyz / w.w - U.cameraPos.xyz);
    float t = U.cameraPos.w;
    float up = dir.y;
    float3 horizon = float3(0.025, 0.06, 0.1);
    float3 zenith = float3(0.002, 0.003, 0.01);
    float3 col = mix(horizon, zenith, smoothstep(-0.05, 0.6, up));
    col += float3(0.12, 0.05, 0.22) * exp(-abs(up) * 18.0) * 0.6;
    col += float3(0.0, 0.25, 0.35) * exp(-abs(up) * 50.0) * 0.5;
    if (up > 0.02) {
        // Circuit-trace ceiling of the giant processor, far above the city.
        float h = 900.0 - U.cameraPos.y;
        float k = h / up;
        float2 p = U.cameraPos.xz + dir.xz * k;
        float2 cell = floor(p / 60.0);
        float2 f = fract(p / 60.0);
        float r = hash21(cell);
        float2 fw = fwidth(p / 60.0) * 1.5 + 0.002;
        float lineX = smoothstep(fw.x + 0.01, 0.0, abs(f.x - 0.5)) * step(0.5, r);
        float lineY = smoothstep(fw.y + 0.01, 0.0, abs(f.y - 0.5)) * step(r, 0.65);
        float trace = max(lineX, lineY);
        float pad = smoothstep(0.08, 0.05, length(f - 0.5)) * step(0.7, r);
        float flow = pow(0.5 + 0.5 * sin((p.x + p.y) * 0.01 - t * 1.2 + r * 6.0), 6.0);
        float fade = exp(-k * 0.00045);
        col += float3(0.05, 0.4, 0.6) * (trace * (0.18 + flow * 0.8) + pad * 0.5) * fade;
    }
    if (U.params.x > 0.5) col *= 0.6;
    return float4(col, 1.0);
}

// ---------------------------------------------------------------- Post processing

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

vertex FSOut fs_vs(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

struct PostUniforms {
    float4 texel;      // xy = 1 / source size
    float4 params;     // x = threshold, y = knee, z = bloom intensity, w = exposure
    float4 vp0;        // viewport 0 (uv x, y, w, h)
    float4 vp1;
    float4 blur;       // x = vp0 strength, y = vp1 strength, z = vp count, w = time
    float4 fx;         // x = flash, y = fade to black, z = vignette, w = chroma
};

float3 sampleBox13(texture2d<float> t, sampler s, float2 uv, float2 tx) {
    float3 a = t.sample(s, uv + tx * float2(-2, -2)).rgb;
    float3 b = t.sample(s, uv + tx * float2(0, -2)).rgb;
    float3 c = t.sample(s, uv + tx * float2(2, -2)).rgb;
    float3 d = t.sample(s, uv + tx * float2(-1, -1)).rgb;
    float3 e = t.sample(s, uv + tx * float2(1, -1)).rgb;
    float3 f = t.sample(s, uv + tx * float2(-2, 0)).rgb;
    float3 g = t.sample(s, uv).rgb;
    float3 h = t.sample(s, uv + tx * float2(2, 0)).rgb;
    float3 i = t.sample(s, uv + tx * float2(-1, 1)).rgb;
    float3 j = t.sample(s, uv + tx * float2(1, 1)).rgb;
    float3 k = t.sample(s, uv + tx * float2(-2, 2)).rgb;
    float3 l = t.sample(s, uv + tx * float2(0, 2)).rgb;
    float3 m = t.sample(s, uv + tx * float2(2, 2)).rgb;
    float3 r = (d + e + i + j) * 0.125;
    r += (a + b + g + f) * 0.03125;
    r += (b + c + h + g) * 0.03125;
    r += (f + g + l + k) * 0.03125;
    r += (g + h + m + l) * 0.03125;
    return r;
}

fragment float4 bloom_prefilter_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                                   sampler s [[sampler(0)]], constant PostUniforms& P [[buffer(0)]]) {
    float3 c = sampleBox13(src, s, in.uv, P.texel.xy);
    c = min(c, float3(60.0));
    float br = max(c.r, max(c.g, c.b));
    float th = P.params.x, knee = P.params.y;
    float soft = clamp(br - th + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    float contrib = max(soft, br - th) / max(br, 1e-4);
    return float4(c * contrib, 1.0);
}

fragment float4 bloom_down_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                              sampler s [[sampler(0)]], constant PostUniforms& P [[buffer(0)]]) {
    return float4(sampleBox13(src, s, in.uv, P.texel.xy), 1.0);
}

fragment float4 bloom_up_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                            sampler s [[sampler(0)]], constant PostUniforms& P [[buffer(0)]]) {
    float2 tx = P.texel.xy;
    float3 c = src.sample(s, in.uv).rgb * 4.0;
    c += src.sample(s, in.uv + tx * float2(-1, 0)).rgb * 2.0;
    c += src.sample(s, in.uv + tx * float2(1, 0)).rgb * 2.0;
    c += src.sample(s, in.uv + tx * float2(0, -1)).rgb * 2.0;
    c += src.sample(s, in.uv + tx * float2(0, 1)).rgb * 2.0;
    c += src.sample(s, in.uv + tx * float2(-1, -1)).rgb;
    c += src.sample(s, in.uv + tx * float2(1, -1)).rgb;
    c += src.sample(s, in.uv + tx * float2(-1, 1)).rgb;
    c += src.sample(s, in.uv + tx * float2(1, 1)).rgb;
    return float4(c / 16.0, 1.0);
}

float3 aces(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

fragment float4 composite_fs(FSOut in [[stage_in]], texture2d<float> scene [[texture(0)]],
                             texture2d<float> bloom [[texture(1)]], sampler s [[sampler(0)]],
                             constant PostUniforms& P [[buffer(0)]]) {
    float2 uv = in.uv;
    float4 vp = P.vp0;
    float strength = P.blur.x;
    if (P.blur.z > 1.5 && uv.x >= P.vp1.x && uv.x <= P.vp1.x + P.vp1.z && uv.y >= P.vp1.y && uv.y <= P.vp1.y + P.vp1.w) {
        vp = P.vp1;
        strength = P.blur.y;
    }
    float2 center = vp.xy + vp.zw * float2(0.5, 0.55);
    float2 dir = uv - center;
    float2 lo = vp.xy + 0.001, hi = vp.xy + vp.zw - 0.001;
    float3 col = float3(0.0);
    // Fewer taps when there is little or no speed blur.
    int N = strength > 0.004 ? 8 : 1;
    float ca = P.fx.w * length(dir);
    for (int k = 0; k < N; k++) {
        float f = float(k) / float(N);
        float2 suv = clamp(uv - dir * strength * f, lo, hi);
        float3 c;
        c.r = scene.sample(s, clamp(suv + dir * ca, lo, hi)).r;
        c.g = scene.sample(s, suv).g;
        c.b = scene.sample(s, clamp(suv - dir * ca, lo, hi)).b;
        col += c;
    }
    col /= float(N);
    float3 b = bloom.sample(s, uv).rgb;
    col += b * P.params.z;
    col *= P.params.w;
    col = aces(col);
    // Vignette per viewport
    float2 vuv = (uv - vp.xy) / vp.zw - 0.5;
    float vig = 1.0 - dot(vuv, vuv) * P.fx.z;
    col *= clamp(vig, 0.0, 1.0);
    col = mix(col, float3(1.0), clamp(P.fx.x, 0.0, 1.0) * 0.6);
    col = pow(col, float3(1.0 / 2.2));
    float grain = (hash21(uv * 1000.0 + P.blur.w) - 0.5) * 0.025;
    col += grain;
    col *= 1.0 - P.fx.y;
    return float4(col, 1.0);
}
"""
