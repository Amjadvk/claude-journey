// Clawper — the koi pond (see Pond.swift). A Metal port of “Koi Pond in the Rain”, a Claude artifact
// by @tammy: her overhead sky and canopy, ripple-driven water with refraction, absorption and glints,
// lily pads and water lilies, koi with swimming fins, with Clawper's own caustics and pad shadows.

constant float P_WATER_Y = -0.35;
constant float P_SKY_SPAN = 44.0;
constant float P_SIM_S = 9.7;
constant float P_BODY_Y = 0.02;

struct PondU {
  float4 t;        // x time, y light, z gust, w surface wind
  float4 sun;      // xyz toward the sun, w caustic strength
  float4 sunCol;   // rgb direct sun, w daylight amount 0..1
  float4 hemiSky;  // rgb sky half of the hemisphere light, w environment strength
  float4 hemiGnd;  // rgb ground half
  float4 skyTint;  // rgb sky colour for the hour (light included), w seed
  float4 fwd;      // xyz camera forward
  float4 proj;     // x A, y B: view depth = B / (d + A)
  float4 mascot;   // x, z, shelf top
  float4 misc;     // x fade, y pad count, z mask half-span
};
struct PVert { float4 pos, nrm, col, uv; };   // pos.w pad index, nrm.w material
struct KVert { float4 p, n, uv; };            // p.w part: 0 body, 1 tail, 2 dorsal, 3 fan
struct PMVert { float4 pos, nrm; };
struct StoneI { float4 pos, q, col; };
struct KoiU { float4x4 model; float4 wave, fin, mat, finCol; };
struct FinU { float4 a, b, pos; };
struct PSprite { float4 pos, col; };
struct PSeg { float4 a, b, col; };
struct DropI { float4 p, pad; };

constexpr sampler pSkyS(filter::linear, address::mirrored_repeat);
constexpr sampler pRepS(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
constexpr sampler pClampS(filter::linear, address::clamp_to_edge);
constexpr sampler pZeroS(filter::linear, address::clamp_to_zero);
constexpr sampler pNearS(filter::nearest, address::clamp_to_edge);

inline float pfbm(float2 p) { return fbmN(p, 5) * 0.96875; }
/// Her camera finish darkens toward the corners (applied after sRGB in hers, so it is strong).
inline float pond_vig(float2 px, float2 res) {
  float d = length(px / res - 0.5) * 1.414;
  return mix(1.0, 0.55, smoothstep(0.35, 1.05, d));
}
/// Value noise and its gradient.
inline float3 vnoised(float2 p) {
  float2 i = floor(p), f = p - i;
  float2 u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
  int2 ii = int2(i);
  float a = hash2i(ii), b = hash2i(ii + int2(1, 0)), c = hash2i(ii + int2(0, 1)), d = hash2i(ii + int2(1, 1));
  float k1 = b - a, k2 = c - a, k3 = a - b - c + d;
  return float3(a + k1 * u.x + k2 * u.y + k3 * u.x * u.y, du * float2(k1 + k3 * u.y, k2 + k3 * u.x));
}

// ------------------------------------------------------------------ shared lighting
/// Her image-based light: an overcast sky over a dark treeline.
inline float3 pond_env(float3 d) {
  float h = d.y;
  float3 sky = mix(float3(0.75, 0.82, 0.9), float3(1.7, 1.75, 1.8), smoothstep(0.25, 1.0, h));
  float3 c = mix(float3(0.03, 0.05, 0.035), sky, smoothstep(0.2, 0.5, h));
  return h < 0.0 ? float3(0.01, 0.016, 0.012) : c;
}
inline float3 pond_envIrr(float3 n) {
  return mix(float3(0.02, 0.03, 0.025), float3(1.12, 1.18, 1.24), smoothstep(-0.55, 1.0, n.y));
}
struct PMat { float3 albedo; float rough, metal, envI; };
/// A standard (GGX) surface under her sun, hemisphere light and sky; dapD / dapI are the canopy's dapple.
inline float3 pond_lit(PMat m, float3 N, float3 V, float shadow, float dapD, float dapI, constant PondU& U) {
  float3 L = U.sun.xyz;
  float ndl = saturate(dot(N, L));
  float ndv = max(dot(N, V), 1e-3);
  float3 H = normalize(L + V);
  float ndh = saturate(dot(N, H)), vdh = saturate(dot(V, H));
  float a = max(m.rough * m.rough, 0.002), a2 = a * a;
  float dd = ndh * ndh * (a2 - 1.0) + 1.0;
  float D = a2 / (M_PI_F * dd * dd);
  float vis = 0.5 / max(ndl * sqrt(ndv * ndv * (1.0 - a2) + a2) + ndv * sqrt(ndl * ndl * (1.0 - a2) + a2), 1e-4);
  float3 f0 = mix(float3(0.04), m.albedo, m.metal);
  float3 F = f0 + (1.0 - f0) * pow(1.0 - vdh, 5.0);
  float3 diffC = m.albedo * (1.0 - m.metal);
  float3 direct = (diffC / M_PI_F + F * D * vis) * U.sunCol.rgb * ndl * shadow * dapD;
  float3 hemi = mix(U.hemiGnd.rgb, U.hemiSky.rgb, N.y * 0.5 + 0.5);
  float3 indirect = diffC * (hemi / M_PI_F + pond_envIrr(N) * m.envI * U.hemiSky.w) * dapI;
  float3 R = reflect(-V, N);
  float4 r = m.rough * float4(-1.0, -0.0275, -0.572, 0.022) + float4(1.0, 0.0425, 1.04, -0.04);
  float a004 = min(r.x * r.x, exp2(-9.28 * ndv)) * r.x + r.y;
  float2 AB = float2(-1.04, 1.04) * a004 + r.zw;
  float3 envS = mix(pond_env(R), pond_envIrr(R), saturate(m.rough * 1.3)) * m.envI * U.hemiSky.w * (f0 * AB.x + AB.y);
  return direct + indirect + envS;
}
/// 0 under the leaves .. 1 under open sky, softened like a real shadow edge (the sky texture's alpha).
inline float pond_dapple(float2 xz, texture2d<float> sky) {
  float2 uv = xz / P_SKY_SPAN + 0.5;
  float o = 0.012;
  float a = sky.sample(pSkyS, uv + float2(o, o)).a + sky.sample(pSkyS, uv + float2(-o, o)).a
          + sky.sample(pSkyS, uv + float2(o, -o)).a + sky.sample(pSkyS, uv + float2(-o, -o)).a;
  return smoothstep(0.04, 1.0, a);
}
/// Pad (x) and koi (y) shadows falling on a point under the water, from the shadow mask.
inline float2 pond_shade(float3 wp, constant PondU& U, texture2d<float> mask) {
  float2 q = wp.xz + (P_WATER_Y - wp.y) * U.sun.xz / U.sun.y;
  return mask.sample(pClampS, q / (2.0 * U.misc.z) + 0.5).rg;
}
inline float pond_caustic(float2 xz, constant PondU& U) {
  return deep_caustic(xz * 0.95, U.t.x * 1.4) * 1.3 * U.sun.w;
}
/// three.js bump mapping (perturbNormalArb) from three height samples.
inline float3 pond_bumpN(float3 N, float3 wp, float Hll, float Hx, float Hy, bool front) {
  float3 sx = normalize(dfdx(wp)), sy = normalize(dfdy(wp));
  float3 R1 = cross(sy, N), R2 = cross(N, sx);
  float det = dot(sx, R1) * (front ? 1.0 : -1.0);
  float3 grad = sign(det) * ((Hx - Hll) * R1 + (Hy - Hll) * R2);
  return normalize(abs(det) * N - grad);
}
inline float3 pond_bump(float3 N, float3 wp, float2 uv, texture2d<float> b, float scale, bool front) {
  float2 dx = dfdx(uv), dy = dfdy(uv);
  float h0 = b.sample(pRepS, uv).x, hx = b.sample(pRepS, uv + dx).x, hy = b.sample(pRepS, uv + dy).x;
  return pond_bumpN(N, wp, h0 * scale, hx * scale, hy * scale, front);
}
inline float3 qrot(float4 q, float3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

// ------------------------------------------------------------------ overhead sky + canopy (what the water mirrors)
fragment float4 pond_sky_fs(FSOut in [[stage_in]], constant PondU& U [[buffer(0)]]) {
  float2 uv = float2(in.ndc.x, -in.ndc.y) * 0.5 + 0.5;
  float time = U.t.x, light = U.t.y, gust = U.t.z;
  float2 p = uv * P_SKY_SPAN + U.skyTint.w;
  // drifting cloud deck
  float c = pfbm(p * 0.07 + float2(time * 0.012, time * 0.005));
  float3 skyDay = mix(float3(0.50, 0.60, 0.74), float3(1.0, 1.0, 0.98), smoothstep(0.28, 0.7, c)) * 2.4;
  // branches swaying in the breeze
  float g = 0.55 + 1.5 * gust;
  float2 sway = float2(sin(time * 0.9 + p.y * 0.35), cos(time * 0.75 + p.x * 0.3)) * 0.22 * g
              + (float2(vnoise(p * 0.5 + time * 0.45), vnoise(p * 0.5 - time * 0.4)) - 0.5) * 0.7 * g
              + (float2(vnoise(p * 2.2 + time * 1.6), vnoise(p * 2.2 - time * 1.4)) - 0.5) * 0.16 * g;
  float2 q = p + sway;
  float big = pfbm(q * 0.10 + 3.7);
  float leaf = pfbm(q * 0.85 + 9.1);
  float fine = vnoise(q * 3.4 + 2.0);
  float m = smoothstep(0.34, 0.50, big + (leaf - 0.5) * 0.22 + (fine - 0.5) * 0.03);   // a touch more canopy than hers
  float holes = smoothstep(0.60, 0.70, pfbm(q * 1.5 + 30.0)) * 0.7;
  m *= 1.0 - holes;
  float3 leafDay = float3(0.010, 0.020, 0.012) * (0.5 + leaf);
  float dap = dot(mix(skyDay, leafDay, m) * light, float3(0.075, 0.1475, 0.0275));
  float3 col = mix(skyDay * U.skyTint.rgb, leafDay * U.skyTint.rgb, m);
  return float4(col, dap);
}

// ------------------------------------------------------------------ shadow mask: pads and fish, seen down the sun
fragment float4 pond_mask_fs(FSOut in [[stage_in]], constant PondU& U [[buffer(0)]],
                             device const float4* pads [[buffer(1)]], device const float4* koi [[buffer(2)]]) {
  float2 xz = float2(in.ndc.x, -in.ndc.y) * U.misc.z;
  float2 L = U.sun.xz / U.sun.y;
  float pad = 0.0;
  int np = int(U.misc.y);
  for (int i = 0; i < np; i++) {
    float4 p = pads[i];
    pad = max(pad, 1.0 - smoothstep(p.z - 0.18, p.z + 0.14, length(xz - p.xy)));
  }
  float fish = 0.0;
  for (int i = 0; i < 11; i++) {
    float4 k = koi[i * 2];
    float2 c = k.xy + (P_WATER_Y - koi[i * 2 + 1].x) * L;
    float2 d = xz - c;
    float ca = cos(k.z), sa = sin(k.z);
    float along = d.x * ca - d.y * sa, across = d.x * sa + d.y * ca;
    float e = length(float2((along + 0.15 * k.w) / (1.1 * k.w), across / (0.21 * k.w)));
    fish = max(fish, 1.0 - smoothstep(0.5, 1.25, e));
  }
  return float4(pad, fish, 0.0, 1.0);
}

// ------------------------------------------------------------------ under the surface: floor, stones, stems
struct PFOut { float4 pos [[position]]; float3 wp; float3 n; float3 lp; float3 ln; float3 col; };

vertex PFOut pond_floor_vs(uint vid [[vertex_id]], device const PMVert* v [[buffer(0)]], constant Cam& C [[buffer(1)]]) {
  PFOut o;
  o.wp = v[vid].pos.xyz; o.n = v[vid].nrm.xyz; o.lp = o.wp; o.ln = o.n; o.col = float3(1.0);
  o.pos = C.viewProj * float4(o.wp, 1.0);
  return o;
}
fragment float4 pond_floor_fs(PFOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                              texture2d<float> tex [[texture(0)]], texture2d<float> sky [[texture(1)]], texture2d<float> mask [[texture(2)]]) {
  float3 albedo = tex.sample(pRepS, in.wp.xz * (5.0 / 32.0)).rgb;
  // Clawper's sandy shelf: paler, finer grit
  float base = -2.75 + 0.14 * sin(in.wp.x * 0.55 + 1.3) * cos(in.wp.z * 0.47) + 0.07 * sin(in.wp.x * 1.3 + in.wp.z * 1.1);
  float shelf = smoothstep(0.08, 0.5, in.wp.y - base);
  float grit = vnoise(in.wp.xz * 9.0) * 0.5 + vnoise(in.wp.xz * 23.0) * 0.5;
  float3 sand = float3(0.082, 0.066, 0.042) * (0.82 + 0.36 * grit);
  albedo = mix(albedo, sand, shelf * 0.85);
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wp);
  float2 sh = pond_shade(in.wp, U, mask);
  float shadow = (1.0 - sh.x) * (1.0 - 0.8 * sh.y);
  float dap = pond_dapple(in.wp.xz, sky);
  PMat m = { albedo, 1.0, 0.0, 0.2 };
  float3 col = pond_lit(m, N, V, shadow, mix(0.3, 1.0, dap), mix(0.6, 1.0, dap), U);
  col += albedo * pond_caustic(in.wp.xz, U) * 0.5 * dap * (1.0 - sh.x);
  return float4(col, 1.0);
}

vertex PFOut pond_stone_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PMVert* v [[buffer(0)]],
                           constant Cam& C [[buffer(1)]], device const StoneI* st [[buffer(3)]]) {
  StoneI s = st[iid];
  float3 lp = v[vid].pos.xyz, sc = float3(s.pos.w, s.pos.w * 0.55, s.pos.w * 0.8);
  PFOut o;
  o.wp = qrot(s.q, lp * sc) + s.pos.xyz;
  o.n = normalize(qrot(s.q, v[vid].nrm.xyz / sc));
  o.lp = lp; o.ln = v[vid].nrm.xyz; o.col = s.col.rgb;
  o.pos = C.viewProj * float4(o.wp, 1.0);
  return o;
}
fragment float4 pond_stone_fs(PFOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                              texture2d<float> tex [[texture(0)]], texture2d<float> sky [[texture(1)]], texture2d<float> mask [[texture(2)]]) {
  float3 w = pow(abs(normalize(in.ln)), float3(4.0));
  w /= (w.x + w.y + w.z);
  float2 o = in.col.rg * 7.0;   // each stone its own patch of the texture
  float3 t = tex.sample(pRepS, in.lp.zy * 0.5 + o).rgb * w.x + tex.sample(pRepS, in.lp.xz * 0.5 + o).rgb * w.y
           + tex.sample(pRepS, in.lp.xy * 0.5 + o).rgb * w.z;
  float3 albedo = t * in.col;
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wp);
  float2 sh = pond_shade(in.wp, U, mask);
  float shadow = (1.0 - sh.x) * (1.0 - 0.8 * sh.y);
  float dap = pond_dapple(in.wp.xz, sky);
  PMat m = { albedo, 0.9, 0.0, 0.2 };
  float3 col = pond_lit(m, N, V, shadow, mix(0.3, 1.0, dap), mix(0.6, 1.0, dap), U);
  col += albedo * pond_caustic(in.wp.xz, U) * 0.5 * dap * (1.0 - sh.x) * saturate(N.y);
  return float4(col, 1.0);
}
fragment float4 pond_stem_fs(PFOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wp);
  PMat m = { float3(0.033, 0.059, 0.023), 0.9, 0.0, 0.2 };
  return float4(pond_lit(m, N, V, 1.0, 1.0, 1.0, U), 1.0);
}

// ------------------------------------------------------------------ koi
struct PKOut { float4 pos [[position]]; float3 wp; float3 n; float2 uv; uint inst [[flat]]; };

inline float koi_off(float x0, float4 w) {
  float tt = (1.0 - x0) * 0.5;
  return w.x * (0.16 + 0.84 * pow(max(tt, 0.0), 1.7)) * sin(w.y - 5.2 * tt) + w.z * tt * tt;
}
/// Body, tail and dorsal fin, posed every frame: the body wave travels head to tail, the tail fan twists as
/// it sweeps (from above it flickers from sliver to sail), the dorsal fin leans with the bend.
vertex PKOut pond_koi_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const KVert* v [[buffer(0)]],
                         constant Cam& C [[buffer(1)]], device const KoiU* K [[buffer(3)]]) {
  KVert kv = v[vid];
  KoiU k = K[iid];
  float ph = k.wave.y, ampN = k.wave.w, fp = k.fin.x, droop = k.fin.y;
  int part = int(kv.p.w + 0.5);
  float3 p;
  float3 n = kv.n.xyz;
  if (part == 0) {
    p = kv.p.xyz;
    p.z += koi_off(p.x, k.wave);
  } else if (part == 1) {
    float u = kv.p.x, vv = kv.p.y * 2.0 - 1.0;
    float x = -1.0 - 0.66 * u * (0.7 + 0.3 * pow(abs(vv), 1.4));
    float hh = 0.068 + 0.42 * pow(u, 0.75), tt = (1.0 - x) * 0.5;
    float lean = (droop + 0.95 * ampN * cos(ph - 5.2 * tt - 0.7)) * (0.35 + 0.65 * u) + 0.3 * u * sin(fp * 1.4 - u * 3.2 + vv * 1.6);
    float lag = -0.16 * ampN * u * u * (0.5 + 0.5 * vv * vv) * sin(ph - 5.2 * tt - 0.9) + 0.035 * u * sin(fp * 1.9 - u * 5.0 + vv * 2.2);
    p = float3(x, P_BODY_Y + vv * hh * cos(lean), koi_off(x, k.wave) + lag + vv * hh * sin(lean));
  } else {
    float f = kv.p.x, j = kv.p.y;
    float x = 0.3 - 0.74 * f, s = (1.0 - x) * 0.5;
    float hgt = 0.13 * pow(max(sin(M_PI_F * pow(f, 0.55)), 0.0), 0.8) * j;
    float lean = 0.35 * sign(droop) + 0.5 * ampN * cos(ph - 5.2 * s - 0.5) - k.fin.z * 0.12 + 0.45 * sin(fp * 1.6 - f * 7.0);
    p = float3(x - hgt * 0.35, P_BODY_Y + kv.p.z - 0.012 + hgt * cos(lean), koi_off(x, k.wave) + hgt * sin(lean));
  }
  float4 w = k.model * float4(p, 1.0);
  PKOut o;
  o.wp = w.xyz;
  o.n = (k.model * float4(n, 0.0)).xyz;
  o.uv = kv.uv.xy;
  o.inst = iid;
  o.pos = C.viewProj * w;
  return o;
}
/// Paired fins: a fan that opens or closes, with a wave running from the leading ray to the trailing edge.
vertex PKOut pond_fan_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const KVert* v [[buffer(0)]],
                         constant Cam& C [[buffer(1)]], device const KoiU* K [[buffer(3)]], device const FinU* F [[buffer(4)]]) {
  FinU f = F[iid];
  uint ki = uint(f.b.w + 0.5);
  KoiU k = K[ki];
  float u = v[vid].p.x, rr = v[vid].p.y;
  float R = (0.6 + 0.4 * pow(max(cos(u * M_PI_F / 2.0), 0.0), 0.7)) * (0.82 + 0.18 * sin(M_PI_F * min(u * 3.2, 1.0) / 2.0));
  float th = -0.3 + u * 1.3 * f.a.z + f.a.y * rr * (0.35 + 0.65 * u) * sin(f.a.x - u * 2.8 - rr * 1.3);
  float3 lp = float3(-sin(th) * R * rr, -0.06 * rr * rr, cos(th) * R * rr) * float3(f.a.w, f.a.w, f.a.w * f.b.z);
  float cy = cos(f.b.y), sy = sin(f.b.y);
  lp = float3(lp.x * cy + lp.z * sy, lp.y, -lp.x * sy + lp.z * cy);
  float cx = cos(f.b.x), sx = sin(f.b.x);
  lp = float3(lp.x, lp.y * cx - lp.z * sx, lp.y * sx + lp.z * cx);
  lp += f.pos.xyz;
  float4 w = k.model * float4(lp, 1.0);
  PKOut o;
  o.wp = w.xyz; o.n = float3(0.0, 1.0, 0.0); o.uv = float2(u, rr); o.inst = ki;
  o.pos = C.viewProj * w;
  return o;
}
vertex PKOut pond_eye_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PMVert* v [[buffer(0)]],
                         constant Cam& C [[buffer(1)]], device const KoiU* K [[buffer(3)]]) {
  KoiU k = K[iid / 2];
  float side = (iid & 1u) ? -1.0 : 1.0;
  float3 lp = v[vid].pos.xyz + float3(0.8, 0.05, side * 0.138 + k.mat.w);
  float4 w = k.model * float4(lp, 1.0);
  PKOut o;
  o.wp = w.xyz; o.n = (k.model * float4(v[vid].nrm.xyz, 0.0)).xyz; o.uv = float2(0.0); o.inst = iid / 2;
  o.pos = C.viewProj * w;
  return o;
}
fragment float4 pond_koi_fs(PKOut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]],
                            constant PondU& U [[buffer(2)]], device const KoiU* K [[buffer(3)]],
                            texture2d_array<float> skin [[texture(0)]], texture2d_array<float> bump [[texture(1)]],
                            texture2d<float> sky [[texture(2)]], texture2d<float> mask [[texture(3)]]) {
  KoiU k = K[in.inst];
  uint slice = uint(k.fin.w + 0.5);
  float3 albedo = skin.sample(pRepS, in.uv, slice).rgb;
  float3 N = normalize(in.n);
  if (!front) N = -N;
  float2 dx = dfdx(in.uv), dy = dfdy(in.uv);
  float s = 0.45;
  N = pond_bumpN(N, in.wp, bump.sample(pRepS, in.uv, slice).x * s, bump.sample(pRepS, in.uv + dx, slice).x * s,
                 bump.sample(pRepS, in.uv + dy, slice).x * s, front);
  float3 V = normalize(C.camPos.xyz - in.wp);
  float sh = pond_shade(in.wp, U, mask).x;
  float dap = pond_dapple(in.wp.xz, sky);
  PMat m = { albedo, k.mat.y, k.mat.x, k.mat.z };
  float3 col = pond_lit(m, N, V, 1.0 - sh, mix(0.3, 1.0, dap), mix(0.6, 1.0, dap), U);
  col += albedo * pond_caustic(in.wp.xz, U) * 0.09 * dap * (1.0 - sh);
  return float4(col, 1.0);
}
/// Thin membranes: lit from above whichever face is showing.
fragment float4 pond_fin_fs(PKOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                            device const KoiU* K [[buffer(3)]], texture2d<float> fin [[texture(0)]]) {
  float4 t = fin.sample(pRepS, in.uv);
  if (t.a < 0.03) discard_fragment();
  float3 albedo = t.rgb / max(t.a, 1e-3) * K[in.inst].finCol.rgb;
  float3 V = normalize(C.camPos.xyz - in.wp);
  PMat m = { albedo, 0.55, 0.0, 0.4 };
  return float4(pond_lit(m, float3(0.0, 1.0, 0.0), V, 1.0, 1.0, 1.0, U), t.a);
}
fragment float4 pond_eye_fs(PKOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wp);
  PMat m = { float3(0.0015), 0.12, 0.0, 1.5 };
  return float4(pond_lit(m, N, V, 1.0, 1.0, 1.0, U), 1.0);
}

// ------------------------------------------------------------------ sprites (splashes, pollen, bubbles) and line segments (rain, striders)
struct PSOut { float4 pos [[position]]; float2 q; float4 col; };

vertex PSOut pond_sprite_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PSprite* S [[buffer(3)]],
                            constant Cam& C [[buffer(1)]]) {
  PSprite s = S[iid];
  const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
  float2 q = corners[vid];
  float4 c = C.viewProj * float4(s.pos.xyz, 1.0);
  float px = max(s.pos.w * C.viewport.y * 0.5 / max(c.w, 0.05), 1.6);
  c.xy += q * px / C.viewport.xy * c.w;
  PSOut o;
  o.pos = c; o.q = q; o.col = s.col;
  return o;
}
fragment float4 pond_sprite_fs(PSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]]) {
  float a = 1.0 - smoothstep(0.45, 1.0, length(in.q));
  float k = (0.25 + 0.75 * U.sunCol.w) * U.t.y * U.misc.x * pond_vig(in.pos.xy, C.viewport.xy);
  return float4(in.col.rgb * k, in.col.a * a);
}
fragment float4 pond_bubble_fs(PSOut in [[stage_in]], constant PondU& U [[buffer(2)]]) {
  float d = length(in.q);
  float ring = smoothstep(0.5, 0.88, d) * (1.0 - smoothstep(0.88, 1.0, d));
  float hi = 1.0 - smoothstep(0.0, 0.3, length(in.q - float2(-0.35, -0.35)));
  float k = (0.3 + 0.7 * U.sunCol.w) * U.t.y;
  float a = saturate(0.12 * (1.0 - smoothstep(0.85, 1.0, d)) + ring * 0.8 + hi * 0.7) * in.col.a;
  return float4((in.col.rgb * 1.4 + hi * 0.6) * k, a);
}

vertex PSOut pond_seg_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PSeg* S [[buffer(3)]],
                         constant Cam& C [[buffer(1)]]) {
  PSeg s = S[iid];
  const float2 corners[6] = { float2(0, -1), float2(1, -1), float2(0, 1), float2(0, 1), float2(1, -1), float2(1, 1) };
  float2 k = corners[vid];
  float4 ca = C.viewProj * float4(s.a.xyz, 1.0), cb = C.viewProj * float4(s.b.xyz, 1.0);
  // clip to a little in front of the camera (rain falls past it), and fade streaks right at the lens
  const float wn = 1.0;
  float fade = smoothstep(wn, 4.0, min(ca.w, cb.w));
  if (ca.w < wn && cb.w < wn) { PSOut o; o.pos = float4(-9.0, -9.0, 0.0, 1.0); o.q = 0.0; o.col = 0.0; return o; }
  if (ca.w < wn) ca = mix(ca, cb, (wn - ca.w) / (cb.w - ca.w));
  if (cb.w < wn) cb = mix(cb, ca, (wn - cb.w) / (ca.w - cb.w));
  float2 vp = C.viewport.xy;
  float2 sa = ca.xy / ca.w * vp, sb = cb.xy / cb.w * vp;
  float2 d = sb - sa;
  d = length(d) > 1e-4 ? normalize(d) : float2(1.0, 0.0);
  float2 nrm = float2(-d.y, d.x);
  float halfW = max(0.5, vp.y / 3600.0) + 0.25;
  float4 c = k.x > 0.5 ? cb : ca;
  c.xy += nrm * k.y * halfW * 2.0 / vp * c.w;
  PSOut o;
  o.pos = c; o.q = k;
  o.col = float4(s.col.rgb, s.col.a * mix(s.a.w, s.b.w, k.x) * (s.col.a > 0.95 ? 1.0 : fade));
  return o;
}
fragment float4 pond_seg_fs(PSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]]) {
  float k = (in.col.a > 0.95 ? U.misc.x : (0.25 + 0.75 * U.sunCol.w) * U.t.y * U.misc.x) * pond_vig(in.pos.xy, C.viewport.xy);
  return float4(in.col.rgb * k, min(in.col.a, 1.0));
}

// ------------------------------------------------------------------ the surface: water
struct PWOut { float4 pos [[position]]; float3 wp; };

vertex PWOut pond_water_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
  PWOut o;
  o.wp = float3(corners[vid].x * 70.0 + C.camPos.x, P_WATER_Y, corners[vid].y * 70.0 + C.camPos.z);
  o.pos = C.viewProj * float4(o.wp, 1.0);
  return o;
}
/// wind-driven surface: several scales of ripples sliding over one another (the slope of her wave();
/// her finite difference softened the two finest scales a little, so they are scaled down to match)
inline float2 pwaveSlope(float2 p, float t) {
  return 0.50 * 1.1 * vnoised(p * 1.1 + float2(t * 0.28, t * 0.17)).yz
       + 0.26 * 2.9 * vnoised(p * 2.9 + float2(-t * 0.42, t * 0.31)).yz
       + 0.07 * 6.1 * 0.93 * vnoised(p * 6.1 + float2(t * 0.75, -t * 0.58)).yz
       + 0.016 * 13.0 * 0.75 * vnoised(p * 13.0 + float2(-t * 1.25, t * 1.05)).yz;
}
inline float pond_sceneDist(depth2d<float> dep, float2 uv, constant PondU& U) {
  return U.proj.y / (dep.sample(pNearS, uv) + U.proj.x);
}
fragment float4 pond_water_fs(PWOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                              texture2d<float> sim [[texture(0)]], texture2d<float> refr [[texture(1)]],
                              depth2d<float> dep [[texture(2)]], texture2d<float> sky [[texture(3)]]) {
  float time = U.t.x, light = U.t.y, day = U.sunCol.w;
  float2 p = in.wp.xz;
  float2 g = sim.sample(pZeroS, float2(p.x / (2.0 * P_SIM_S) + 0.5, 0.5 - p.y / (2.0 * P_SIM_S))).rg;   // rain ripples
  float2 gw = pwaveSlope(p, time);
  float gust = 0.55 + 0.9 * vnoise(p * 0.16 + float2(time * 0.11, time * 0.07));   // breeze moves across in patches
  g += gw * U.t.w * gust;
  float3 N = normalize(float3(-g.x, 1.0, -g.y));
  float3 V = normalize(C.camPos.xyz - in.wp);
  float ndv = max(dot(N, V), 0.0);
  float F = 0.07 + 0.93 * pow(1.0 - ndv, 5.0);
  float3 R = reflect(-V, N);
  // reflection: sky and canopy far overhead, so small ripples scramble it strongly
  float2 hit = p + R.xz / max(R.y, 0.3) * 4.0;
  float2 suvk = hit / P_SKY_SPAN + 0.5;
  float so = 0.011;
  float3 refl = (sky.sample(pSkyS, suvk + float2(so, 0.0)).rgb + sky.sample(pSkyS, suvk - float2(so, 0.0)).rgb
               + sky.sample(pSkyS, suvk + float2(0.0, so)).rgb + sky.sample(pSkyS, suvk - float2(0.0, so)).rgb) * 0.25;
  // refraction: look through the surface, bent by its slope, more so in deeper water
  float2 res = C.viewport.xy;
  float2 suv = in.pos.xy / res;
  float vz = dot(in.wp - C.camPos.xyz, U.fwd.xyz);
  float th0 = max(pond_sceneDist(dep, suv, U) - vz, 0.0);
  float2 ruv = suv + float2(N.x, N.z) * 0.03 * min(th0, 1.3);
  float th = max(pond_sceneDist(dep, ruv, U) - vz, 0.0);
  float2 px = (0.25 + th * 0.9) * (res.y / 1000.0) / res;          // suspended silt softens what is deeper
  float3 rf = refr.sample(pClampS, ruv).rgb * 0.36
            + (refr.sample(pClampS, ruv + px * float2(1.0, 0.6)).rgb + refr.sample(pClampS, ruv + px * float2(-0.6, 1.0)).rgb
             + refr.sample(pClampS, ruv + px * float2(-1.0, -0.6)).rgb + refr.sample(pClampS, ruv + px * float2(0.6, -1.0)).rgb) * 0.16;
  // water absorbs light with distance travelled and adds a little green murk
  float3 trans = exp(-th * float3(0.78, 0.42, 0.54));
  rf = rf * trans + float3(0.004, 0.012, 0.009) * light * (0.08 + 0.92 * day) * (1.0 - exp(-th * 0.8));
  // glints where a ripple tilts toward the brightest part of the sky
  float3 L = normalize(float3(-0.6, 0.75, -0.42));
  float spec = pow(max(dot(R, L), 0.0), 320.0) * 5.0 * light * day;
  rf = clamp(rf, float3(0.0), float3(24.0));
  float3 col = mix(rf, refl, F) + float3(spec);
  // far across the water (only seen as the camera tilts up) it fades into the dark of the trees
  float far = smoothstep(30.0, 66.0, length(in.wp.xz - C.camPos.xz));
  col = mix(col, float3(0.012, 0.022, 0.014) * light * (0.1 + 0.9 * day), far);
  return float4(col * U.misc.x * pond_vig(in.pos.xy, res), 1.0);
}

// ------------------------------------------------------------------ the surface: lily pads, water lilies, halos, beads of rain, leaves
struct PPOut { float4 pos [[position]]; float3 wp; float3 n; float2 uv; float3 col; float mat [[flat]]; };

vertex PPOut pond_pad_vs(uint vid [[vertex_id]], device const PVert* v [[buffer(0)]], constant Cam& C [[buffer(1)]],
                         device const float4x4* M [[buffer(3)]]) {
  PVert pv = v[vid];
  float4x4 m = M[int(pv.pos.w + 0.5)];
  float4 w = m * float4(pv.pos.xyz, 1.0);
  PPOut o;
  o.wp = w.xyz; o.n = (m * float4(pv.nrm.xyz, 0.0)).xyz; o.uv = pv.uv.xy; o.col = pv.col.rgb; o.mat = pv.nrm.w;
  o.pos = C.viewProj * w;
  return o;
}
fragment float4 pond_pad_fs(PPOut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]],
                            constant PondU& U [[buffer(2)]], texture2d<float> padTex [[texture(0)]], texture2d<float> padBump [[texture(1)]],
                            texture2d<float> petalTex [[texture(2)]], texture2d<float> petalBump [[texture(3)]],
                            texture2d<float> sky [[texture(4)]]) {
  int mat = int(in.mat + 0.5);
  float3 N = normalize(in.n);
  if (!front) N = -N;
  float3 V = normalize(C.camPos.xyz - in.wp);
  float dap = pond_dapple(in.wp.xz, sky);
  float3 col;
  if (mat == 0) {
    // wet, waxy leaf: mirrors the canopy and sky directly overhead
    float3 albedo = padTex.sample(pRepS, in.uv).rgb * in.col;
    N = pond_bump(N, in.wp, in.uv, padBump, 1.6, front);
    PMat m = { albedo, 0.78, 0.0, 0.12 };
    float lit = mix(0.36, 0.95, dap);
    col = pond_lit(m, N, V, 1.0, lit, lit, U);
    col += sky.sample(pSkyS, (in.wp.xz + N.xz * 3.0) / P_SKY_SPAN + 0.5).rgb * 0.006;
  } else if (mat <= 2) {
    float3 albedo = petalTex.sample(pRepS, in.uv).rgb * in.col;
    N = pond_bump(N, in.wp, in.uv, petalBump, 1.4, front);
    PMat m = { albedo, mat == 1 ? 0.85 : 0.8, 0.0, mat == 1 ? 0.15 : 0.2 };
    float litF = mix(0.42, 1.0, dap);
    col = pond_lit(m, N, V, 1.0, litF, litF, U);
    if (mat == 1) col += albedo * 0.12 * U.t.y * (0.25 + 0.75 * U.sunCol.w);   // thin petals let a little light through
  } else if (mat == 3) {
    PMat m = { in.col, 0.7, 0.0, 1.0 };
    col = pond_lit(m, N, V, 1.0, 1.0, 1.0, U) + float3(0.023, 0.010, 0.0) * (0.25 + 0.75 * U.sunCol.w);
  } else {
    PMat m = { in.col, 0.8, 0.0, 1.0 };
    col = pond_lit(m, N, V, 1.0, 1.0, 1.0, U);
  }
  return float4(col * U.misc.x * pond_vig(in.pos.xy, C.viewport.xy), 1.0);
}
fragment float4 pond_halo_fs(PPOut in [[stage_in]]) {
  return float4(0.0003, 0.001, 0.0006, 0.5);
}
vertex PPOut pond_drop_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PMVert* v [[buffer(0)]],
                          constant Cam& C [[buffer(1)]], device const float4x4* M [[buffer(3)]], device const DropI* D [[buffer(4)]]) {
  DropI d = D[iid];
  float4x4 m = M[int(d.pad.x + 0.5)];
  float3 lp = v[vid].pos.xyz * float3(d.p.w, d.p.w * 0.55, d.p.w) + d.p.xyz;
  float4 w = m * float4(lp, 1.0);
  PPOut o;
  o.wp = w.xyz; o.n = (m * float4(v[vid].nrm.xyz, 0.0)).xyz; o.uv = float2(0.0); o.col = float3(1.0); o.mat = 0.0;
  o.pos = C.viewProj * w;
  return o;
}
fragment float4 pond_drop_fs(PPOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wp);
  PMat m = { float3(1.0), 0.12, 0.0, 1.2 };
  return float4(pond_lit(m, N, V, 1.0, 1.0, 1.0, U) * U.misc.x * pond_vig(in.pos.xy, C.viewport.xy), 0.22);
}
vertex PPOut pond_leaf_vs(uint vid [[vertex_id]], uint iid [[instance_id]], device const PMVert* v [[buffer(0)]],
                          constant Cam& C [[buffer(1)]], device const float4* L [[buffer(3)]]) {
  float4 a = L[iid * 3], col = L[iid * 3 + 1], s = L[iid * 3 + 2];
  float3 lp = v[vid].pos.xyz * float3(s.x, 1.0, s.y);
  float c = cos(a.w), sn = sin(a.w);
  lp = float3(lp.x * c + lp.z * sn, lp.y + 0.02 * lp.x * lp.x / max(s.x * s.x, 1e-4), -lp.x * sn + lp.z * c);
  PPOut o;
  o.wp = lp + a.xyz; o.n = float3(0.0, 1.0, 0.0); o.uv = float2(0.0); o.col = col.rgb; o.mat = 0.0;
  o.pos = C.viewProj * float4(o.wp, 1.0);
  return o;
}
fragment float4 pond_leaf_fs(PPOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                             texture2d<float> sky [[texture(0)]]) {
  float3 V = normalize(C.camPos.xyz - in.wp);
  float dap = pond_dapple(in.wp.xz, sky);
  PMat m = { in.col, 0.8, 0.0, 0.3 };
  float lit = mix(0.4, 1.0, dap);
  return float4(pond_lit(m, float3(0.0, 1.0, 0.0), V, 1.0, lit, lit, U) * U.misc.x * pond_vig(in.pos.xy, C.viewport.xy), 1.0);
}

// ------------------------------------------------------------------ beyond the pond (only seen as the camera tilts up to leave)
fragment float4 pond_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant PondU& U [[buffer(2)]],
                           texture2d<float> sky [[texture(0)]]) {
  float4 w = C.invViewProj * float4(in.ndc, 1.0, 1.0);
  float3 dir = normalize(w.xyz / w.w - C.camPos.xyz);
  float k = U.t.y * (0.1 + 0.9 * U.sunCol.w);
  float3 c = float3(0.01, 0.016, 0.012) * k;
  if (dir.y > -0.05) {
    // her overcast cloud deck overhead, above a dark treeline all round the garden
    float2 hit = C.camPos.xz + dir.xz * (16.0 / max(dir.y, 0.05));
    float cl = pfbm(hit * 0.05 + float2(U.t.x * 0.012, U.t.x * 0.005) + U.skyTint.w);
    float3 deck = mix(float3(0.42, 0.55, 0.74), float3(0.95, 0.95, 0.93), smoothstep(0.32, 0.68, cl)) * 0.85 * U.skyTint.rgb;
    float az = atan2(dir.x, -dir.z);   // the wrap-around seam sits behind the camera
    float h = dir.y - 0.22 * fbmN(float2(az * 4.0, 3.1), 3) - 0.05 * vnoise(float2(az * 36.0, 7.7));
    float3 trees = float3(0.012, 0.022, 0.014) * k;
    c = mix(trees, deck, smoothstep(0.08, 0.16, h));
  }
  return float4(c * U.misc.x * pond_vig(in.pos.xy, C.viewport.xy), 1.0);
}
