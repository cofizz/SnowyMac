// Metal shader source, compiled at launch with `makeLibrary(source:)`.
// Kept in Swift so the SwiftPM build needs no separate metallib step.

let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 viewSize;     // points
    float2 origin;       // global point at the view's bottom-left
    float  time;
    float  alpha;        // overall overlay opacity × fade
    float  pxPerPt;
    float  flakeFade;    // falling-snow envelope
    float2 firePos;      // warm light from the fireplace
    float  fireRadius;
    float  fireIntensity;
    float  golden;       // golden-flurry gift, 0…1
    float  pad0, pad1, pad2;
};

static float hash1(float2 p) {
    p = fract(p * float2(443.897, 441.423));
    p += dot(p, p.yx + 19.19);
    return fract((p.x + p.y) * p.x);
}

static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 s = f * f * (3.0 - 2.0 * f);
    float a = hash1(i), b = hash1(i + float2(1, 0)), c = hash1(i + float2(0, 1)), d = hash1(i + float2(1, 1));
    return mix(mix(a, b, s.x), mix(c, d, s.x), s.y);
}

static float fbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.03 + float2(17.1, 9.3); a *= 0.5; }
    return v;
}

static float3 fireLight(constant Uniforms& u, float2 world) {
    if (u.fireIntensity <= 0.001) return float3(0);
    float d = distance(world, u.firePos);
    float k = 1.0 - smoothstep(0.0, u.fireRadius, d);
    return float3(0.30, 0.13, 0.03) * k * k * u.fireIntensity;
}

// ---------- Particles: flakes, clumps, powder, embers, smoke, glows, confetti, snowballs, sparkles, shadows ----------

struct FlakeInstance {
    float2 pos;
    float  size;
    float  rot;
    float  alpha;
    float  depth;      // snowballs: squash
    float  kind;
    float  seed;
    float4 color;      // FX colour (straight alpha)
};

struct FlakeOut {
    float4 position [[position]];
    float2 uv;
    float2 world;
    float  alpha;
    float  depth;
    float  kind;
    float  seed;
    float  sizePx;
    float  rot;
    float4 color;
};

constant float kExtent = 1.5;   // quad half-size relative to particle radius (room for halo / bokeh)

vertex FlakeOut flakeVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device FlakeInstance* inst [[buffer(0)]],
                            constant Uniforms& u [[buffer(1)]]) {
    const float2 corners[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };
    FlakeInstance f = inst[iid];
    float2 c = corners[vid];
    int kind = int(f.kind + 0.5);
    float2 r;
    if (kind == 8) {
        // Snowball: the quad does not rotate (rolling shows in the surface texture); squash keeps the base planted.
        float sq = f.depth;
        float ext = f.size * 1.12;
        r = float2(c.x * ext * (1.0 + sq * 0.55), (c.y * ext) * (1.0 - sq) - f.size * sq * 0.82);
    } else if (kind == 10) {
        r = float2(c.x * f.size * 1.6, c.y * f.size * 0.45);
    } else {
        float s = sin(f.rot), co = cos(f.rot);
        float ext = f.size * kExtent;
        r = float2(c.x * co - c.y * s, c.x * s + c.y * co) * ext;
    }
    float2 p = f.pos + r - u.origin;
    FlakeOut o;
    o.position = float4(p / u.viewSize * 2.0 - 1.0, 0, 1);
    o.uv = c;
    o.world = f.pos + r;
    o.alpha = f.alpha;
    o.depth = f.depth;
    o.kind = f.kind;
    o.seed = f.seed;
    o.sizePx = f.size * u.pxPerPt;
    o.rot = f.rot;
    o.color = f.color;
    return o;
}

fragment float4 flakeFragment(FlakeOut in [[stage_in]], constant Uniforms& u [[buffer(1)]]) {
    int kind = int(in.kind + 0.5);
    float r = length(in.uv) * kExtent;           // 1.0 == particle radius
    float ang = atan2(in.uv.y, in.uv.x);
    float px = 1.0 / max(in.sizePx, 0.5);
    float3 col;
    float a;
    float halo = 0;

    if (kind == 4) {
        // Ember: white-hot core, coloured glow; mostly additive.
        float core = 1.0 - smoothstep(0.0, 0.55, r);
        float glow = 1.0 - smoothstep(0.0, 1.5, r);
        float k = in.color.a * u.alpha;
        return float4((in.color.rgb * glow * 0.8 + float3(1.0, 0.95, 0.8) * core * 0.6) * k, core * 0.35 * k);
    }
    if (kind == 5) {
        // Smoke: a soft, slightly lumpy puff.
        float lump = vnoise(in.uv * 2.2 + in.seed * 31.0) * 0.35;
        float m = (1.0 - smoothstep(0.15, 1.45, r + lump)) * in.color.a * u.alpha;
        return float4(in.color.rgb * m, m);
    }
    if (kind == 6) {
        // Glow: pure additive light (alpha 0 with premultiplied blending == additive).
        float g = 1.0 - smoothstep(0.0, 1.5, r);
        g = g * g;
        return float4(in.color.rgb * g * in.color.a * u.alpha, 0.0);
    }
    if (kind == 7) {
        // Confetti: tumbling rectangle (foreshortened as it flips).
        float flip = abs(cos(u.time * (3.0 + in.seed * 5.0) + in.seed * 20.0));
        float2 q = in.uv * kExtent;
        float m = (1.0 - smoothstep(0.85, 0.85 + px * 2.0, abs(q.x)))
                * (1.0 - smoothstep(0.45 * flip + 0.08, 0.45 * flip + 0.08 + px * 2.0, abs(q.y)));
        float k = m * in.color.a * u.alpha;
        return float4(in.color.rgb * (0.75 + 0.25 * flip) * k, k);
    }
    if (kind == 9) {
        // Sparkle: four-point star with a bright core, mostly additive.
        float2 q = in.uv * kExtent;
        float star = max(1.0 - smoothstep(0.0, 0.12, abs(q.x)), 1.0 - smoothstep(0.0, 0.12, abs(q.y)));
        star *= 1.0 - smoothstep(0.2, 1.4, r);
        float core = 1.0 - smoothstep(0.0, 0.4, r);
        float tw = 0.75 + 0.25 * sin(u.time * 14.0 + in.seed * 50.0);
        float k = (star * 0.9 + core) * tw * in.color.a * u.alpha;
        return float4(in.color.rgb * k, k * 0.25);
    }
    if (kind == 10) {
        // Soft contact shadow under objects.
        float m = (1.0 - smoothstep(0.2, 1.0, length(in.uv))) * in.color.a * u.alpha;
        return float4(0.0, 0.0, 0.0, m * 0.5);
    }
    if (kind == 8) {
        // Snowball: lit sphere of packed snow; its texture rolls with it.
        float2 q = in.uv * 1.12;
        float wob = 1.0 + 0.025 * sin(6.0 * ang + in.seed * 40.0) + 0.02 * sin(11.0 * ang + in.seed * 9.0);
        float rr = length(q) / wob;
        float edge = 1.0 - smoothstep(1.0 - px * 1.6, 1.0 + px * 1.2, rr);
        if (edge <= 0.001) discard_fragment();
        float z = sqrt(max(0.0, 1.0 - rr * rr));
        float3 n = normalize(float3(q / wob, z));
        float3 L = normalize(float3(-0.35, 0.65, 0.68));
        float diff = clamp(dot(n, L), 0.0, 1.0);
        float s = sin(in.rot), co = cos(in.rot);
        float2 tq = float2(q.x * co - q.y * s, q.x * s + q.y * co);
        float grain = vnoise(tq * 7.0 + in.seed * 13.0) * 0.6 + vnoise(tq * 15.0 - in.seed * 7.0) * 0.4;
        float clumps = smoothstep(0.62, 0.78, vnoise(tq * 3.2 + in.seed * 5.0));
        float ao = smoothstep(-1.0, -0.35, q.y);
        col = mix(float3(0.68, 0.74, 0.86), float3(1.0), 0.30 + 0.70 * diff);
        col *= 0.94 + 0.08 * grain;
        col = mix(col, col * float3(0.9, 0.93, 0.98), clumps * 0.5);
        col *= mix(0.78, 1.0, ao);
        col += pow(1.0 - z, 3.0) * float3(0.08, 0.1, 0.14);
        col += fireLight(u, in.world) * (0.5 + 0.5 * diff);
        float g = step(0.985, hash1(floor(tq * 9.0) + floor(u.time * 0.8)));
        col = mix(col, float3(1.0), g * diff * 0.7);
        float k = edge * in.alpha * u.alpha;
        return float4(col * k, k);
    }

    if (kind == 1) {
        // Clump: irregular lump lit from above.
        float wob = 1.0 + 0.13 * sin(5.0 * ang + in.seed * 40.0) + 0.08 * sin(3.0 * ang + in.seed * 17.0);
        float rr = r / wob;
        a = 1.0 - smoothstep(1.0 - px * 1.5, 1.0 + px * 1.5, rr);
        float3 n = normalize(float3(in.uv * kExtent / wob, sqrt(max(0.0, 1.0 - rr * rr))));
        float lit = clamp(dot(n, normalize(float3(-0.25, 0.75, 0.6))), 0.0, 1.0);
        float under = smoothstep(0.1, -0.8, in.uv.y * kExtent / wob);
        col = mix(float3(0.62, 0.68, 0.80), float3(1.0), 0.25 + 0.75 * lit);
        col = mix(col, float3(0.58, 0.64, 0.76), under * 0.35);
        halo = max(0.0, (1.0 - smoothstep(0.95, 1.45, rr)) - a) * 1.6;
    } else if (kind == 2) {
        // Powder / ice shavings: very soft puff (tinted when a colour is given).
        a = (1.0 - smoothstep(0.0, 1.0, r)) * 0.8;
        col = float3(0.97, 0.98, 1.0);
        if (in.color.a > 0.0) { col = in.color.rgb; a *= in.color.a; }
    } else {
        bool bokeh = in.depth > 0.955 && in.alpha < 0.5;
        if (bokeh) {
            float disc = 1.0 - smoothstep(0.55, 1.0, r);
            float rim = smoothstep(0.6, 0.85, r) * (1.0 - smoothstep(0.85, 1.0, r));
            a = disc * 0.75 + rim * 0.3;
            col = float3(0.96, 0.98, 1.0);
        } else {
            float soft = mix(0.55, 0.22, in.depth) + px;
            float disc = 1.0 - smoothstep(0.86 - soft * 0.5, 0.86 + soft * 0.5, r);
            float arms = pow(abs(cos(3.0 * (ang + in.seed * 3.0))), 18.0);
            float branch = pow(abs(cos(3.0 * (ang + in.seed * 3.0))), 6.0) * step(0.45, r) * (1.0 - step(0.75, r));
            float crystal = max(arms * (1.0 - smoothstep(0.75, 1.02, r)), branch * 0.6);
            crystal = max(crystal, 1.0 - smoothstep(0.26, 0.4, r));
            float detail = smoothstep(5.0, 9.0, in.sizePx) * step(0.45, in.seed);
            a = mix(disc, max(disc * 0.35, crystal), detail);
            col = mix(float3(0.86, 0.90, 0.97), float3(1.0), smoothstep(0.0, 0.7, in.depth));
            halo = (1.0 - smoothstep(0.86, 1.42, r)) * smoothstep(0.35, 0.9, in.depth);
            halo = max(0.0, halo - a);
        }
        if (u.golden > 0.001) {
            float tw = 0.65 + 0.35 * sin(u.time * 7.0 + in.seed * 60.0);
            col = mix(col, float3(1.0, 0.83, 0.45) * (0.8 + 0.4 * tw), u.golden);
            halo *= 1.0 - u.golden;
        }
    }
    col += fireLight(u, in.world);
    float alpha = in.alpha * u.alpha;
    if (kind == 0) alpha *= u.flakeFade;
    float3 haloCol = float3(0.16, 0.20, 0.30);
    float ha = halo * 0.20;
    float outA = clamp(a + ha, 0.0, 1.0) * alpha;
    float3 outRGB = (col * a + haloCol * ha) * alpha;   // premultiplied
    return float4(outRGB, outA);
}

// ---------- Sprites (artwork atlas) and flames ----------

struct SpriteInstance {
    float2 pivot;
    float2 offset;     // from pivot to sprite centre, before rotation
    float2 size;       // negative x mirrors
    float  rot;
    float  alpha;
    float4 uv;         // u0 v0 u1 v1 (v0 = top)
    float4 tint;
};

struct SpriteOut {
    float4 position [[position]];
    float2 uv;
    float2 local;      // 0…1 across the quad (flames)
    float2 world;
    float4 tint;
    float  alpha;
};

vertex SpriteOut spriteVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              const device SpriteInstance* inst [[buffer(0)]],
                              constant Uniforms& u [[buffer(1)]]) {
    const float2 corners[4] = { float2(0,0), float2(1,0), float2(0,1), float2(1,1) };
    SpriteInstance s = inst[iid];
    float2 c = corners[vid];
    float2 local = (c - 0.5) * s.size + s.offset;
    float sn = sin(s.rot), cs = cos(s.rot);
    float2 world = s.pivot + float2(local.x * cs - local.y * sn, local.x * sn + local.y * cs);
    SpriteOut o;
    o.position = float4((world - u.origin) / u.viewSize * 2.0 - 1.0, 0, 1);
    o.uv = float2(mix(s.uv.x, s.uv.z, c.x), mix(s.uv.w, s.uv.y, c.y));
    o.local = c;
    o.world = world;
    o.tint = s.tint;
    o.alpha = s.alpha;
    return o;
}

fragment float4 spriteFragment(SpriteOut in [[stage_in]], constant Uniforms& u [[buffer(1)]],
                               texture2d<float> atlas [[texture(0)]], sampler smp [[sampler(0)]]) {
    float4 t = atlas.sample(smp, in.uv);          // premultiplied
    float k = in.tint.a * in.alpha * u.alpha;
    float3 rgb = t.rgb * in.tint.rgb + fireLight(u, in.world) * t.a * 0.8;
    return float4(rgb * k, t.a * k);
}

/// Procedural flames inside the firebox. tint.x = intensity (ignition × flicker), tint.y = seed.
fragment float4 flameFragment(SpriteOut in [[stage_in]], constant Uniforms& u [[buffer(1)]]) {
    float2 uv = in.local;
    float level = in.tint.x;
    if (level <= 0.01) discard_fragment();
    // Firebox arch mask (matches the stonework opening).
    float ax = (uv.x - 0.5) / 0.5;
    float archTop = 0.70 + 0.30 * sqrt(max(0.0, 1.0 - ax * ax));
    float mask = (1.0 - smoothstep(archTop - 0.03, archTop, uv.y)) * smoothstep(0.0, 0.03, uv.x) * (1.0 - smoothstep(0.97, 1.0, uv.x));
    float t = u.time + in.tint.y * 10.0;
    float2 q = float2((uv.x - 0.5) * 2.0, uv.y - 0.17);
    // Rising turbulence at two scales; the sway grows with height.
    float n1 = fbm(float2(q.x * 2.2, q.y * 2.0 - t * 1.6));
    float n2 = fbm(float2(q.x * 5.5 + 3.0, q.y * 4.6 - t * 3.2));
    float n3 = vnoise(float2(q.x * 11.0, q.y * 9.0 - t * 5.0));
    // Five tongues, each with its own breathing height and drift.
    float tongues = 0.0;
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float hk = (0.42 + 0.30 * vnoise(float2(t * 0.9 + fi * 3.7, fi))) * (1.0 - abs(fi - 2.0) * 0.16);
        float hn = q.y / (hk * (0.75 * level + 0.25));
        float cx = (fi - 2.0) * 0.21 + 0.05 * sin(t * (0.6 + 0.17 * fi) + fi * 2.3);
        float sway = (n1 - 0.5) * 0.7 * clamp(hn, 0.0, 1.4);
        float w = (0.20 + 0.05 * (2.0 - abs(fi - 2.0))) * pow(clamp(1.0 - hn, 0.0, 1.0), 0.8);
        float d = abs(q.x - cx + sway + (n2 - 0.5) * 0.12 * hn);
        tongues = max(tongues, smoothstep(w, w * 0.05, d) * smoothstep(1.05, 0.55, hn));
    }
    float flame = tongues * smoothstep(-0.05, 0.03, q.y);
    flame *= 0.6 + 0.55 * n2;
    flame = clamp(flame + (n3 - 0.5) * 0.25 * flame, 0.0, 1.0);
    // Wisps that break off the tips and vanish.
    float wisp = smoothstep(0.72, 0.9, fbm(float2(q.x * 3.0, q.y * 2.5 - t * 2.6))) * smoothstep(0.25, 0.45, q.y) * (1.0 - smoothstep(0.55, 0.75, q.y));
    flame = max(flame, wisp * 0.45 * level);
    // A glowing bed along the logs.
    float bed = (1.0 - smoothstep(0.0, 0.12, abs(uv.y - 0.2))) * smoothstep(0.15, 0.3, uv.x) * (1.0 - smoothstep(0.7, 0.85, uv.x));
    bed *= 0.35 + 0.25 * vnoise(float2(uv.x * 14.0, t * 2.0));
    float heat = clamp(flame * 1.2 + bed * 0.5, 0.0, 1.0) * level;
    // Temperature ramp: deep red → orange → yellow → near white.
    float3 c = mix(float3(0.45, 0.05, 0.02), float3(0.95, 0.32, 0.06), smoothstep(0.05, 0.35, heat));
    c = mix(c, float3(1.0, 0.70, 0.22), smoothstep(0.35, 0.65, heat));
    c = mix(c, float3(1.0, 0.95, 0.78), smoothstep(0.72, 0.98, heat));
    float alpha = smoothstep(0.03, 0.35, heat) * mask;
    // Emissive: colour stronger than coverage, so flames glow against the dark firebox.
    return float4(c * alpha * 1.15 * u.alpha, alpha * 0.85 * u.alpha);
}

// ---------- Snow piles ----------

struct PileVertex {
    float2 pos;
    float  topY;
    float  baseY;
    float  u;
    float  pad;
};

struct PileOut {
    float4 position [[position]];
    float2 world;
    float  topY;
    float  baseY;
    float  u;
};

vertex PileOut pileVertex(uint vid [[vertex_id]], const device PileVertex* v [[buffer(0)]],
                          constant Uniforms& u [[buffer(1)]]) {
    PileVertex p = v[vid];
    PileOut o;
    o.position = float4((p.pos - u.origin) / u.viewSize * 2.0 - 1.0, 0, 1);
    o.world = p.pos;
    o.topY = p.topY;
    o.baseY = p.baseY;
    o.u = p.u;
    return o;
}

fragment float4 pileFragment(PileOut in [[stage_in]], constant Uniforms& u [[buffer(1)]]) {
    float dTop = in.topY - in.world.y;
    float dBase = in.world.y - in.baseY;
    float h = max(in.topY - in.baseY, 0.001);
    float aaw = max(fwidth(dTop), 0.35);
    float a = smoothstep(-aaw * 0.5, aaw * 0.9, dTop);
    a *= smoothstep(0.15, 1.4, h);

    float3 lit = float3(0.99, 0.995, 1.0);
    float3 shade = float3(0.78, 0.83, 0.92);
    float depthShade = smoothstep(0.6, max(2.5, h), dTop) * 0.55;
    float contact = (1.0 - smoothstep(0.0, 1.6, dBase)) * 0.35;
    float grain = (vnoise(float2(in.u * 0.45, dTop * 0.6)) - 0.5) * 0.06;
    float3 col = mix(lit, shade, clamp(depthShade + contact, 0.0, 1.0)) + grain;
    col += (1.0 - smoothstep(0.0, 0.9, dTop)) * 0.03;
    float2 cell = floor(float2(in.u * 0.9, dTop * 1.1));
    float g = hash1(cell + floor(u.time * 0.7 + hash1(cell) * 7.0));
    float glint = step(0.993, g) * (1.0 - smoothstep(0.0, 3.0, dTop));
    col = mix(col, float3(1.0), glint * 0.8);
    col += fireLight(u, in.world);

    float alpha = a * u.alpha;
    return float4(col * alpha, alpha);
}

// ---------- Frost ----------

struct FrostUniforms {
    float2 origin;
    float2 size;
    float  growth;
    float  thaw;
    float  time;
    float  alpha;
};

struct FrostOut {
    float4 position [[position]];
    float2 world;
};

vertex FrostOut frostVertex(uint vid [[vertex_id]], constant FrostUniforms& f [[buffer(0)]]) {
    const float2 corners[4] = { float2(0,0), float2(1,0), float2(0,1), float2(1,1) };
    float2 c = corners[vid];
    FrostOut o;
    o.position = float4(c * 2.0 - 1.0, 0, 1);
    o.world = f.origin + c * f.size;
    return o;
}

/// Voronoi distance to the nearest cell border (F2 − F1), 3×3 search.
static float voronoiEdge(float2 p) {
    float2 i = floor(p), fr = fract(p);
    float f1 = 8.0, f2 = 8.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 g = float2(x, y);
        float2 o = float2(hash1(i + g), hash1(i + g + 31.7));
        float d = length(g + o - fr);
        if (d < f1) { f2 = f1; f1 = d; } else if (d < f2) { f2 = d; }
    }
    return f2 - f1;
}

fragment float4 frostFragment(FrostOut in [[stage_in]], constant FrostUniforms& f [[buffer(0)]],
                              texture2d<float> cleared [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 p = in.world;
    float2 rel = p - f.origin;
    float edge = min(min(rel.x, f.size.x - rel.x), min(rel.y, f.size.y - rel.y));
    float maxEdge = min(f.size.x, f.size.y) * 0.5;
    float n = fbm(p * 0.0055);
    // Growth front creeps in from the edges, irregularly.
    float front = f.growth * (maxEdge + 140.0);
    float cover = 1.0 - smoothstep(front - 90.0, front, edge + (n - 0.5) * 170.0);
    if (cover <= 0.001) discard_fragment();
    float nearEdge = 1.0 - smoothstep(0.0, maxEdge * 0.9, edge);

    // Ice crystals: domain-warped Voronoi borders at two scales.
    float2 w = float2(fbm(p * 0.012 + 3.1), fbm(p * 0.012 - 7.4)) * 2.4;
    float e1 = 1.0 - smoothstep(0.0, 0.07, voronoiEdge(p * 0.03 + w));
    float e2 = 1.0 - smoothstep(0.0, 0.05, voronoiEdge(p * 0.085 + w * 1.7));
    // Feathery ferns that grow inward from the nearest edges.
    float2 dir = normalize(float2(rel.x < f.size.x - rel.x ? 1.0 : -1.0, rel.y < f.size.y - rel.y ? 1.0 : -1.0));
    float along = dot(p, dir), across = dot(p, float2(-dir.y, dir.x));
    float vein = fbm(float2(across * 0.02, along * 0.004)) * 6.0;
    float feather = pow(abs(sin(across * 0.35 + vein + along * 0.18)), 14.0) * smoothstep(0.35, 0.75, fbm(p * 0.02 + 5.0));
    float grain = vnoise(p * 0.7);

    float density = mix(0.5, 1.0, nearEdge);
    float frost = (0.16 + 0.42 * e1 + 0.22 * e2 + 0.38 * feather + 0.06 * grain) * density * cover;
    frost += 0.07 * cover * (0.6 + 0.4 * n);   // a soft breath of haze

    // Scraped areas: rough-edged clear patches with a crusty rim.
    float cl = cleared.sample(smp, rel / f.size).r;
    float ragged = (vnoise(p * 0.35) - 0.5) * 0.35;
    float clear = smoothstep(0.30, 0.70, cl + ragged);
    float rim = smoothstep(0.08, 0.32, cl + ragged) * (1.0 - clear);
    frost = frost * (1.0 - clear) + rim * 0.28 * cover;

    // Thaw: melts from the middle outwards, irregularly, and thins as it goes.
    if (f.thaw > 0.0) {
        float centre = 1.0 - edge / maxEdge;                 // 1 at the middle, 0 at the edges
        float m = smoothstep(f.thaw * 1.3 - 0.25, f.thaw * 1.3, 1.0 - centre + (n - 0.5) * 0.4);
        frost *= m * (1.0 - f.thaw * 0.35);
    }

    float3 col = mix(float3(0.80, 0.88, 0.97), float3(0.98, 0.99, 1.0), clamp(e1 * 0.7 + feather, 0.0, 1.0));
    float glint = step(0.996, hash1(floor(p * 0.5) + floor(f.time * 0.5))) * e1;
    col = mix(col, float3(1.0), glint);
    float a = clamp(frost, 0.0, 0.92) * f.alpha;
    return float4(col * a, a);
}
"""#
