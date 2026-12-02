// Claude Meadow — native Metal shaders (port of src/main.js GLSL).
#include <metal_stdlib>
using namespace metal;

struct Frame {
  float4x4 viewProj;
  float4x4 view;
  float4x4 invViewProj;
  float4x4 reflViewProj;
  float4 camPos;      // xyz, w = time
  float4 fog;         // rgb, w = density
  float4 skyTop, skyMid, skyHorizon, horizonGlow, moonColor;
  float4 moonDir, glowDir;
  float4 shootA;      // xyz, w = shootT
  float4 shootB;
  float4 lanternPos;  // xyz, w = intensity
  float4 lanternColor;
  float4 wind;        // xy wind dir, zw mascot xz
  float4 ground, tipA, tipB, gust;
  float4 viewport;    // x w, y h, z pointScale, w waterY
  float4 flags;       // x = reflection pass, y = has reflection texture
};

// ------------------------------------------------------------------ helpers
inline float sstep(float e0, float e1, float x) {
  float t = saturate((x - e0) / (e1 - e0));
  return t * t * (3.0 - 2.0 * t);
}
inline uint hmix(uint h) {
  h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16; return h;
}
inline float hash2i(int2 i) {
  uint h = hmix(uint(i.x) * 0x8da6b343u + 0x68e31da4u);
  h = hmix(h ^ (uint(i.y) * 0xd8163841u));
  return float(h) * (1.0 / 4294967296.0);
}
inline float hash3i(int3 i, uint salt) {
  uint h = hmix(uint(i.x) * 0x8da6b343u ^ salt);
  h = hmix(h ^ (uint(i.y) * 0xd8163841u));
  h = hmix(h ^ (uint(i.z) * 0xcb1ab31fu));
  return float(h) * (1.0 / 4294967296.0);
}
inline float vnoise(float2 p) {
  float2 i = floor(p);
  float2 f = p - i;
  float2 u = f * f * (3.0 - 2.0 * f);
  int2 ii = int2(i);
  float a = hash2i(ii), b = hash2i(ii + int2(1, 0)), c = hash2i(ii + int2(0, 1)), d = hash2i(ii + int2(1, 1));
  return a + (b - a) * u.x + (c - a) * u.y + (a - b - c + d) * u.x * u.y;
}
inline float fbmN(float2 p, int oct) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < oct; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
  return s;
}
inline float fbm(float2 p) { return fbmN(p, 5); }

inline float3 applyFog(float3 col, float depth, constant Frame& F) {
  float d = F.fog.w;
  float f = 1.0 - exp(-d * d * depth * depth);
  return mix(col, F.fog.rgb, saturate(f));
}
// screen-space dither to kill gradient banding on large displays
inline float3 dither(float3 col, float2 px) {
  float n = hash2i(int2(px)) + hash2i(int2(px) + int2(913, 71)) - 1.0;
  return col + n * (1.5 / 255.0) * (0.25 + sqrt(max(col, 0.0)));
}

// ------------------------------------------------------------------ sky
float3 skyColor(float3 d, float starAmt, constant Frame& F) {
  float t = F.camPos.w;
  float y = d.y;
  float3 col = mix(F.skyHorizon.rgb, F.skyMid.rgb, sstep(-0.02, 0.28, y));
  col = mix(col, F.skyTop.rgb, sstep(0.22, 0.85, y));
  float3 dh = normalize(float3(d.x, 0.0, d.z) + 1e-5);
  float g = pow(max(dot(dh, F.glowDir.xyz), 0.0), 3.0) * exp(-max(y, 0.0) * 7.0);
  col += F.horizonGlow.rgb * g * 0.55;

  if (y > 0.0) {
    float2 cuv = d.xz / (y + 0.12);
    float c = fbm(cuv * 0.9 + float2(t * 0.006, t * 0.002));
    float c2 = fbmN(cuv * 2.3 - float2(t * 0.01, 0.0), 4);
    float cov = sstep(0.52, 0.85, c * 0.75 + c2 * 0.35) * sstep(0.02, 0.18, y) * (1.0 - sstep(0.45, 0.8, y));
    float lit = pow(max(dot(d, F.moonDir.xyz), 0.0), 6.0);
    float3 cloudCol = mix(F.skyMid.rgb * 1.15, F.moonColor.rgb * 0.75, lit * 0.8);
    col = mix(col, cloudCol, cov * 0.45);
    starAmt *= 1.0 - cov;
  }

  if (starAmt > 0.0 && y > 0.0) {
    float3 p = d * 260.0;
    float3 cellf = floor(p);
    int3 cell = int3(cellf);
    float h = hash3i(cell, 0x1234567u);
    if (h > 0.972) {
      float3 jit = float3(hash3i(cell, 0xabcdu), hash3i(cell, 0x7777u), hash3i(cell, 0x5151u)) - 0.5;
      float3 sp = cellf + 0.5 + jit * 0.6;
      float dist = length(p - sp);
      float tw = 0.65 + 0.35 * sin(t * (1.0 + h * 3.0) + h * 80.0);
      float s = sstep(0.32, 0.0, dist) * tw * (h - 0.972) / 0.028;
      col += float3(0.85, 0.92, 1.0) * s * starAmt * sstep(0.05, 0.45, y) * 1.4;
    }
  }

  float md = dot(d, F.moonDir.xyz);
  float mdp = max(md, 0.0);
  col += F.moonColor.rgb * (pow(mdp, 900.0) * 0.5 + pow(mdp, 60.0) * 0.12 + pow(mdp, 8.0) * 0.05);
  float disc = sstep(0.99962, 0.99972, md);
  if (disc > 0.0) {
    float3 tang = normalize(cross(F.moonDir.xyz, float3(0, 1, 0)));
    float2 mp = float2(dot(d, tang), dot(d, cross(tang, F.moonDir.xyz))) * 90.0;
    float crater = fbm(mp * 1.7 + 3.0);
    col = mix(col, F.moonColor.rgb * (0.86 + 0.14 * crater), disc);
  }

  float st = F.shootA.w;
  if (st > 0.0 && st < 1.0) {
    float3 head = normalize(mix(F.shootA.xyz, F.shootB.xyz, st));
    float3 tail = normalize(mix(F.shootA.xyz, F.shootB.xyz, max(st - 0.22, 0.0)));
    float3 ab = head - tail;
    float k = saturate(dot(d - tail, ab) / max(dot(ab, ab), 1e-7));
    float dist = length(d - (tail + ab * k));
    float fade = sin(st * 3.14159);
    col += float3(0.85, 0.95, 1.0) * sstep(0.0016, 0.0, dist) * k * k * fade * 1.6 * starAmt;
  }
  return col;
}

struct SkyOut { float4 pos [[position]]; float2 ndc; };
vertex SkyOut sky_vs(uint vid [[vertex_id]]) {
  float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
  SkyOut o; o.pos = float4(p, 1.0, 1.0); o.ndc = p; return o;
}
fragment float4 sky_fs(SkyOut in [[stage_in]], constant Frame& F [[buffer(0)]]) {
  float4 w = F.invViewProj * float4(in.ndc, 1.0, 1.0);
  float3 d = normalize(w.xyz / w.w - F.camPos.xyz);
  float3 col = skyColor(d, F.flags.x > 0.5 ? 0.45 : 1.0, F);
  return float4(dither(col, in.pos.xy), 1.0);
}

// ------------------------------------------------------------------ ridges
struct RidgeV { float4 pos; float4 top; float4 bottom; }; // pos.w base, top.w mist
struct RidgeOut { float4 pos [[position]]; float3 w; float3 top; float3 bottom; float base; float mist; };
vertex RidgeOut ridge_vs(uint vid [[vertex_id]], const device RidgeV* v [[buffer(0)]], constant Frame& F [[buffer(1)]]) {
  RidgeV r = v[vid];
  RidgeOut o;
  o.w = r.pos.xyz; o.top = r.top.xyz; o.bottom = r.bottom.xyz; o.base = r.pos.w; o.mist = r.top.w;
  o.pos = (F.flags.x > 0.5 ? F.reflViewProj : F.viewProj) * float4(r.pos.xyz, 1.0);
  return o;
}
fragment float4 ridge_fs(RidgeOut in [[stage_in]], constant Frame& F [[buffer(0)]]) {
  float t = F.camPos.w;
  float h = in.w.y - in.base;
  float3 col = mix(in.bottom, in.top, sstep(-2.0, 30.0, h));
  float m = 1.0 - sstep(-4.0, 9.0 + 3.0 * sin(in.w.x * 0.02 + t * 0.05), h + fbmN(float2(in.w.x * 0.03 + t * 0.01, 0.0), 4) * 6.0);
  col = mix(col, F.skyHorizon.rgb, m * in.mist);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ terrain
struct TerrV { float4 pos; float4 nrm; };
struct TerrOut { float4 pos [[position]]; float3 w; float3 n; float depth; };
vertex TerrOut terrain_vs(uint vid [[vertex_id]], const device TerrV* v [[buffer(0)]], constant Frame& F [[buffer(1)]]) {
  TerrOut o;
  o.w = v[vid].pos.xyz; o.n = v[vid].nrm.xyz;
  o.pos = F.viewProj * float4(o.w, 1.0);
  o.depth = -(F.view * float4(o.w, 1.0)).z;
  return o;
}
fragment float4 terrain_fs(TerrOut in [[stage_in]], constant Frame& F [[buffer(0)]]) {
  float n = fbmN(in.w.xz * 0.25, 4);
  float far = sstep(-9.0, -16.0, in.w.z);
  float3 col = mix(mix(F.ground.rgb, F.tipA.rgb, 0.22), mix(F.ground.rgb, F.tipA.rgb, 0.42), far) * (0.8 + 0.4 * n);
  float wy = F.viewport.w;
  col = mix(col * 0.55, col, sstep(wy, wy + 0.35, in.w.y));
  float diff = max(dot(normalize(in.n), F.moonDir.xyz), 0.0);
  col *= 0.75 + 0.45 * diff;
  float ld = length(in.w - F.lanternPos.xyz);
  col += F.lanternColor.rgb * F.lanternPos.w * 0.35 / (1.0 + ld * ld * 7.0);
  col = applyFog(col, in.depth, F);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ water
struct WaterOut { float4 pos [[position]]; float3 w; float depth; float4 rc; };
vertex WaterOut water_vs(uint vid [[vertex_id]], const device float4* v [[buffer(0)]], constant Frame& F [[buffer(1)]]) {
  WaterOut o;
  o.w = v[vid].xyz;
  o.pos = F.viewProj * float4(o.w, 1.0);
  o.depth = -(F.view * float4(o.w, 1.0)).z;
  o.rc = F.reflViewProj * float4(o.w, 1.0);
  return o;
}
fragment float4 water_fs(WaterOut in [[stage_in]], constant Frame& F [[buffer(0)]],
                         texture2d<float> refl [[texture(0)]]) {
  constexpr sampler smp(filter::linear, address::clamp_to_edge);
  float t = F.camPos.w;
  float2 q = in.w.xz;
  // two cheap scrolling ripple layers, stretched along the view (calm lake)
  float2 s = float2(0.35, 1.4);
  float2 o1 = float2(t * 0.08, t * 0.03), o2 = float2(-t * 0.05, t * 0.045);
  float e = 0.15;
  float h0 = fbmN(q * s + o1, 3) + 0.5 * vnoise(q * s * 2.7 + o2);
  float hx = fbmN((q + float2(e, 0)) * s + o1, 3) + 0.5 * vnoise((q + float2(e, 0)) * s * 2.7 + o2);
  float hz = fbmN((q + float2(0, e)) * s + o1, 3) + 0.5 * vnoise((q + float2(0, e)) * s * 2.7 + o2);
  float3 n = normalize(float3((h0 - hx) * 0.9, 1.0, (h0 - hz) * 0.35));
  float3 v = normalize(in.w - F.camPos.xyz);
  float3 col;
  float3 reflCol;
  if (F.flags.y > 0.5) {
    float2 uv = in.rc.xy / in.rc.w * float2(0.5, -0.5) + 0.5;
    uv += n.xz * float2(0.05, 0.12);
    reflCol = refl.sample(smp, uv).rgb;
  } else {
    float3 r = reflect(v, n); r.y = abs(r.y);
    reflCol = skyColor(normalize(r), 0.35, F);
  }
  float fres = 0.25 + 0.75 * pow(1.0 - max(dot(-v, n), 0.0), 4.0);
  float3 deep = F.skyTop.rgb * 0.6;
  col = mix(deep, reflCol * 0.92, fres);
  // crisp moon glitter on the ripples
  float3 rv = reflect(v, normalize(n * float3(2.2, 1.0, 2.2)));
  float g = pow(saturate(dot(rv, F.moonDir.xyz)), 260.0);
  col += F.moonColor.rgb * g * 1.6;
  col = applyFog(col, in.depth, F);
  return float4(dither(col, in.pos.xy), 1.0);
}

// ------------------------------------------------------------------ grass
struct GrassI { float4 offset; float4 params; };
struct GrassOut { float4 pos [[position]]; float h; float rnd; float gust; float3 w; float depth; float side; float patchTint; };
vertex GrassOut grass_vs(uint vid [[vertex_id]], uint iid [[instance_id]],
                         const device float4* blade [[buffer(0)]], const device GrassI* inst [[buffer(1)]],
                         constant Frame& F [[buffer(2)]]) {
  float3 bp = blade[vid].xyz;
  GrassI I = inst[iid];
  float h = bp.y;
  float height = I.params.x, width = I.params.y, ang = I.params.z, rnd = I.params.w;
  float3 p = float3(bp.x * width, h * height, 0.0);
  float c = cos(ang), s = sin(ang);
  p.xz = float2(c * p.x - s * p.z, s * p.x + c * p.z);
  float2 wp = I.offset.xz;
  float t = F.camPos.w;
  float2 wd = F.wind.xy;
  float large = vnoise(wp * 0.09 - wd * t * 0.32);
  float front = sin(dot(wp, wd) * 0.32 - t * 0.95 + large * 2.5);
  float gust = sstep(0.25, 1.0, front) * (0.45 + 0.55 * vnoise(wp * 0.12 + float2(t * 0.07, 0.0)));
  float flutter = sin(t * 2.1 + rnd * 40.0 + wp.x * 0.8) * 0.05 + sin(t * 3.6 + rnd * 13.0 + wp.y) * 0.025;
  float bend = 0.10 + large * 0.22 + gust * 0.5 + flutter;
  float2 lean = float2(cos(ang * 1.7), sin(ang * 1.7)) * (rnd - 0.5) * 0.35;
  float2 off = (wd + lean) * bend;
  float2 away = wp - F.wind.zw;
  float d = length(away);
  off += (away / max(d, 1e-3)) * (1.0 - sstep(0.35, 0.9, d)) * 0.5;
  float hh = h * h;
  p.xz += off * hh * height;
  p.y -= dot(off, off) * 0.4 * hh * height;
  float3 w = I.offset.xyz + p;
  GrassOut o;
  o.h = h; o.rnd = rnd; o.gust = gust; o.w = w; o.side = c;
  o.patchTint = vnoise(wp * 0.07 + 31.0);
  o.depth = -(F.view * float4(w, 1.0)).z;
  o.pos = F.viewProj * float4(w, 1.0);
  return o;
}
fragment float4 grass_fs(GrassOut in [[stage_in]], constant Frame& F [[buffer(0)]]) {
  // large-scale hue drift: some patches lean blue-teal, some lean sage
  float3 tipA = mix(F.tipA.rgb, F.tipA.rgb * float3(0.85, 1.0, 1.12), in.patchTint);
  float3 tipB = mix(F.tipB.rgb, F.tipB.rgb * float3(1.12, 1.05, 0.85), 1.0 - in.patchTint);
  float3 tip = mix(tipA, tipB, in.rnd);
  float3 col = mix(F.ground.rgb, tip, sstep(0.0, 1.0, in.h));
  col *= 0.72 + 0.4 * in.rnd + 0.08 * in.side;
  col *= mix(0.4, 1.0, sstep(0.0, 0.65, in.h));          // self-shadowing near the roots
  col += F.gust.rgb * in.gust * in.h * in.h * 0.32;
  // moonlight: soft sheen on the tips + translucency when looking toward the moon
  float3 v = normalize(in.w - F.camPos.xyz);
  float toward = pow(saturate(dot(v, F.moonDir.xyz)), 3.0);
  col += F.moonColor.rgb * in.h * in.h * (0.035 + 0.12 * toward + 0.06 * in.gust);
  float ld = length(in.w - F.lanternPos.xyz);
  col += F.lanternColor.rgb * F.lanternPos.w * (0.25 + 0.75 * in.h) * 0.75 / (1.0 + ld * ld * 5.0);
  col = applyFog(col, in.depth, F);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ lit objects (mascot, rock, lantern)
struct LitV { float4 pos; float4 nrm; float4 col; }; // pos.w part id, nrm.w emissive, col.w unlit
struct Obj { float4x4 model; float4 legs; float4 eye; float4 legX; float4 hip; };
struct Lights {
  float4 hemiSky, hemiGround;   // rgb * intensity
  float4 d0Dir, d0Col, d1Dir, d1Col, d2Dir, d2Col;
  float4 pointCol;              // rgb * intensity, w = cutoff distance
  float4 pointParams;           // x = decay
};
struct LitOut { float4 pos [[position]]; float3 w; float3 n; float3 col; float emissive; float unlit; float depth; float part; };

inline float3 rotX(float3 v, float a) { float c = cos(a), s = sin(a); return float3(v.x, v.y * c - v.z * s, v.y * s + v.z * c); }

vertex LitOut lit_vs(uint vid [[vertex_id]], const device LitV* v [[buffer(0)]], constant Frame& F [[buffer(1)]], constant Obj& O [[buffer(2)]]) {
  LitV L = v[vid];
  float3 p = L.pos.xyz;
  float3 n = L.nrm.xyz;
  int part = int(L.pos.w + 0.5);
  if (part >= 3 && part <= 6) {
    int li = part - 3;
    float3 pivot = float3(O.legX[li], O.hip.x, O.hip.y);
    p = pivot + rotX(p - pivot, O.legs[li]);
    n = rotX(n, O.legs[li]);
  } else if (part == 7 || part == 8) {
    p.y = O.eye.z + (p.y - O.eye.z) * O.eye.x;
    p.x += O.eye.y;
  }
  float4 w = O.model * float4(p, 1.0);
  LitOut o;
  o.w = w.xyz;
  o.n = normalize((O.model * float4(n, 0.0)).xyz);
  o.col = L.col.rgb; o.emissive = L.nrm.w; o.unlit = L.col.w; o.part = L.pos.w;
  o.depth = -(F.view * w).z;
  o.pos = F.viewProj * w;
  return o;
}
fragment float4 lit_fs(LitOut in [[stage_in]], constant Frame& F [[buffer(0)]], constant Lights& Lg [[buffer(1)]]) {
  float3 n = normalize(in.n);
  float3 albedo = in.col;
  float3 col;
  if (in.unlit > 0.5) {
    col = albedo;
  } else {
    float3 irr = mix(Lg.hemiGround.rgb, Lg.hemiSky.rgb, 0.5 * n.y + 0.5);
    irr += Lg.d0Col.rgb * max(dot(n, Lg.d0Dir.xyz), 0.0);
    irr += Lg.d1Col.rgb * max(dot(n, Lg.d1Dir.xyz), 0.0);
    irr += Lg.d2Col.rgb * max(dot(n, Lg.d2Dir.xyz), 0.0);
    float3 lv = F.lanternPos.xyz + float3(0, 0.15, 0) - in.w;
    float ld = length(lv);
    float fall = 1.0 / max(pow(ld, Lg.pointParams.x), 0.01);
    float cut = saturate(1.0 - pow(ld / Lg.pointCol.w, 4.0));
    fall *= cut * cut;
    irr += Lg.pointCol.rgb * F.lanternPos.w * fall * max(dot(n, lv / max(ld, 1e-4)), 0.0);
    col = albedo * irr * (1.0 / 3.14159265) + albedo * in.emissive;
    if (in.part > 8.5) {
      float d = length(in.w.xz - F.wind.zw);
      col *= mix(0.45, 1.0, sstep(0.18, 0.62, d));
    }
    // soft cool rim so the silhouette separates from the dusk
    float3 vdir = normalize(F.camPos.xyz - in.w);
    float rim = pow(1.0 - saturate(dot(n, vdir)), 3.0);
    col += F.skyHorizon.rgb * rim * 0.12;
  }
  col = applyFog(col, in.depth, F);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ particles
struct PtUni { float4 color; float4 p; }; // p: size, speed, mode
struct PtOut { float4 pos [[position]]; float size [[point_size]]; float a; };
vertex PtOut pt_vs(uint vid [[vertex_id]], const device float4* pts [[buffer(0)]], constant Frame& F [[buffer(1)]], constant PtUni& U [[buffer(2)]]) {
  float4 b = pts[vid];
  float3 p = b.xyz;
  float seed = b.w;
  float T = F.camPos.w;
  float t = T * U.p.y + seed * 100.0;
  float a;
  if (U.p.z > 1.5) {
    a = U.color.w;
  } else if (U.p.z < 0.5) {
    p.x += sin(t * 0.9) * 0.6 + sin(t * 0.37) * 0.4;
    p.y += sin(t * 1.3 + 1.0) * 0.18;
    p.z += cos(t * 0.7) * 0.5;
    float blink = sin(T * (0.8 + seed) + seed * 30.0);
    a = sstep(0.1, 0.9, blink) * 0.95;
  } else {
    float2 drift = F.wind.xy * T * (0.35 + seed * 0.3);
    p.x = fmod(fmod(p.x + drift.x + 15.0, 30.0) + 30.0, 30.0) - 15.0;
    p.z = fmod(fmod(p.z + drift.y - 6.0, 20.0) + 20.0, 20.0) - 14.0;
    p.y += sin(t * 0.5) * 0.25;
    a = 0.22 + 0.18 * sin(t * 1.7);
  }
  float4 mv = F.view * float4(p, 1.0);
  PtOut o;
  o.pos = F.viewProj * float4(p, 1.0);
  o.size = clamp(U.p.x * F.viewport.z * (U.p.z > 1.5 ? 1.0 : (0.6 + 0.8 * seed)) / max(-mv.z, 0.5), 1.0, 511.0);
  o.a = a;
  return o;
}
fragment float4 pt_fs(PtOut in [[stage_in]], float2 pc [[point_coord]], constant PtUni& U [[buffer(0)]]) {
  float d = length(pc - 0.5);
  float core = sstep(0.5, 0.0, d);
  float a = (U.p.z > 1.5 ? pow(core, 2.2) : core * core) * in.a;
  return float4(U.color.rgb * a, a);
}

// ------------------------------------------------------------------ lake mist
struct MistOut { float4 pos [[position]]; float3 w; float depth; };
vertex MistOut mist_vs(uint vid [[vertex_id]], const device float4* v [[buffer(0)]], constant Frame& F [[buffer(1)]]) {
  MistOut o;
  o.w = v[vid].xyz;
  o.pos = F.viewProj * float4(o.w, 1.0);
  o.depth = -(F.view * float4(o.w, 1.0)).z;
  return o;
}
fragment float4 mist_fs(MistOut in [[stage_in]], constant Frame& F [[buffer(0)]]) {
  float t = F.camPos.w;
  float2 q = in.w.xz * float2(0.06, 0.16);
  float m = fbmN(q + float2(t * 0.012, t * 0.004), 4);
  m = sstep(0.38, 0.8, m + 0.25 * vnoise(q * 3.0 - float2(t * 0.02, 0.0)));
  // fade near the shores and with distance band
  float zfade = sstep(-12.0, -18.0, in.w.z) * (1.0 - sstep(-34.0, -46.0, in.w.z));
  float a = m * zfade * 0.2;
  float3 col = mix(F.skyHorizon.rgb, F.moonColor.rgb, 0.18);
  col = applyFog(col, in.depth, F);
  return float4(col * a, a);
}
