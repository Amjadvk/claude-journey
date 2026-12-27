// Rainy window: the light in the room. Traced once with real shadows (what the paper lamp, the window, the room behind us and the low sun
// each give), kept in the corners of the meshes and in two maps; every hour is a new mixture of the four. Then the materials.

struct RainPrim { float4 a, b, c; };      // = RainPrim in RainRoom.swift. a: xyz where, w turned; b: half sizes (or radii and height), w which thing; c: its colour, w kind

inline float rain_hitBox(float3 o, float3 d, float3 h) {
  float3 m = 1.0 / d, n = m * o, k = abs(m) * h, t1 = -n - k, t2 = -n + k;
  float a = max(max(t1.x, t1.y), t1.z), b = min(min(t2.x, t2.y), t2.z);
  return a < b && b > 1e-4 ? (a > 1e-4 ? a : 1e-4) : 1e9;
}
inline float rain_hitPrim(float3 o, float3 d, RainPrim q) {
  int kind = int(q.c.w + 0.5);
  float3 p = o - q.a.xyz;
  if (kind == 0) {
    float c = cos(q.a.w), s = sin(q.a.w);
    return rain_hitBox(float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c), float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c) + 1e-6, q.b.xyz);
  }
  if (kind == 3) {        // a pillow
    float3 u = p / q.b.xyz, v = d / q.b.xyz;
    float A = dot(v, v), B = dot(u, v), C = dot(u, u) - 1.0, D = B * B - A * C;
    if (D < 0.0) return 1e9;
    float t = (-B - sqrt(D)) / A;
    return t > 1e-4 ? t : 1e9;
  }
  // upright cone: 1 solid, 2 an open shell
  float k = (q.b.y - q.b.x) / q.b.z, r = q.b.x + k * p.y;
  float A = d.x * d.x + d.z * d.z - k * k * d.y * d.y, B = p.x * d.x + p.z * d.z - k * r * d.y, C = p.x * p.x + p.z * p.z - r * r, D = B * B - A * C;
  float best = 1e9;
  if (D > 0.0 && abs(A) > 1e-7) {
    float s = sqrt(D);
    for (int i = 0; i < 2; i++) { float t = (-B + (i == 0 ? -s : s)) / A, y = p.y + d.y * t; if (t > 1e-4 && y > 0.0 && y < q.b.z) best = min(best, t); }
  }
  if (kind == 1 && abs(d.y) > 1e-6) {
    for (int i = 0; i < 2; i++) { float t = ((i == 0 ? 0.0 : q.b.z) - p.y) / d.y; float2 e = p.xz + d.xz * t; float R = i == 0 ? q.b.x : q.b.y; if (t > 1e-4 && dot(e, e) < R * R) best = min(best, t); }
  }
  return best;
}
// the nearest thing along a ray (not `self`); the walls and the seat are planes. what: -1 out through the window, -2 away into the room
inline float rain_trace(float3 o, float3 d, float self, float also, constant RainPrim* P, int n, thread int& what, thread float3& col) {
  float best = 1e9; what = -2; col = float3(0.0);
  if (d.z < 0.0) { float t = -o.z / d.z; float3 h = o + d * t; best = t; what = abs(h.x) < RAIN_WX && h.y > 0.0 && h.y < RAIN_WY ? -1 : 1000; }
  float3 plaster = float3(0.50, 0.43, 0.35), wood = float3(0.22, 0.12, 0.06);
  if (d.y < 0.0) { float t = -o.y / d.y; float3 h = o + d * t; if (t > 1e-4 && t < best && h.z < RAIN_SEATZ) { best = t; what = 1001; col = wood; } }
  if (d.y > 0.0) { float t = (RAIN_WY - o.y) / d.y; float3 h = o + d * t; if (t > 1e-4 && t < best && h.z < RAIN_DEEP) { best = t; what = 1002; col = plaster; } }
  for (int s = 0; s < 2; s++) {
    float w = s == 0 ? -RAIN_WX : RAIN_WX;
    if ((s == 0) == (d.x < 0.0)) { float t = (w - o.x) / d.x; float3 h = o + d * t; if (t > 1e-4 && t < best && h.z < RAIN_DEEP) { best = t; what = 1003; col = plaster; } }
  }
  for (int i = 0; i < n; i++) {
    if (abs(P[i].b.w - self) < 0.1 || abs(P[i].b.w - also) < 0.1) continue;
    float t = rain_hitPrim(o, d, P[i]);
    if (t < best) { best = t; what = i; col = P[i].c.rgb; }
  }
  return best;
}
inline float rain_radical(uint i) { i = reverse_bits(i); return float(i) * 2.3283064365386963e-10; }

struct RainBake { float4 lamp, shade, sun, room; int4 n; };   // = in RainRoom.swift. lamp: the bulb, w its strength; shade: radii low and high, height, how far the bulb is above its lower edge

// what falls on a small surface: lamp, window, room, sun
inline float4 rain_gather(float3 p, float3 N, float self, constant RainPrim* P, constant RainBake& B) {
  float3 T = normalize(cross(abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), N)), U = cross(N, T), o = p + N * 0.0012;
  float4 sum = float4(0.0);
  int what; float3 col;
  int n = B.n.x, many = B.n.y;
  float3 foot = B.lamp.xyz - float3(0.0, B.shade.w, 0.0);
  // the glowing paper
  for (int i = 0; i < 24; i++) {
    float u = (float(i) + 0.5) / 24.0, a = float(i) * 2.399963, r = mix(B.shade.x, B.shade.y, u);
    float3 q = foot + float3(cos(a) * r, u * B.shade.z, sin(a) * r), e = float3(cos(a), 0.2, sin(a)), d = q - o;
    float d2 = dot(d, d), l = sqrt(d2); d /= l;
    float k = saturate(dot(N, d)) * saturate(dot(-d, e));
    if (k <= 0.0 || self == 9.0) continue;
    float t = rain_trace(o, d, 8.0, self, P, n, what, col);
    if (t > l - 0.004) sum.x += k / (d2 + 0.002) * 6.2832 * r * B.shade.z / 24.0;
  }
  // the bulb itself, where it looks out below and above the paper
  for (int i = 0; i < 12; i++) {
    float a = float(i) * 2.399963, z = (float(i) + 0.5) / 6.0 - 1.0, r = sqrt(1.0 - z * z);
    float3 d = B.lamp.xyz + float3(cos(a) * r, z, sin(a) * r) * 0.016 - o;
    float d2 = dot(d, d), l = sqrt(d2); d /= l;
    float k = saturate(dot(N, d));
    if (k > 0.0 && rain_trace(o, d, 9.0, self == 8.0 ? -1.0 : self, P, n, what, col) > l) sum.x += k / (d2 + 0.004) * B.lamp.w / 12.0;
  }
  // the low sun, not quite a point
  for (int i = 0; i < 12; i++) {
    float a = float(i) * 2.399963, r = sqrt((float(i) + 0.5) / 12.0) * 0.030;
    float3 d = normalize(B.sun.xyz + float3(cos(a) * r, sin(a) * r, 0.0));
    float k = saturate(dot(N, d));
    if (k > 0.0) { rain_trace(o, d, self, -1.0, P, n, what, col); if (what == -1) sum.w += k / 12.0; }
  }
  // all round: the sky through the window, the dim room, and what comes back from the things nearby
  float3 room = normalize(B.room.xyz - p);
  for (int i = 0; i < many; i++) {
    float u = (float(i) + 0.5) / float(many), a = 6.2831853 * rain_radical(uint(i)), r = sqrt(u);
    float3 d = normalize(T * (cos(a) * r) + U * (sin(a) * r) + N * sqrt(1.0 - u));
    float t = rain_trace(o, d, self, -1.0, P, n, what, col), w = 1.0 / float(many);
    if (what == -1) sum.y += w * (d.y > 0.0 ? 0.80 + 0.35 * d.y : max(0.80 + 1.6 * d.y, 0.22));
    else if (what == -2) sum.z += w * 0.50;
    else {
      float3 h = o + d * t, q = B.lamp.xyz - h; float d2 = dot(q, q), g = dot(col, float3(0.6, 0.3, 0.1));
      sum.x += w * g * 0.45 * B.lamp.w * 1.6 / (d2 + 0.02);
      float3 v = float3(clamp(h.x, -0.8, 0.8), 0.6, 0.0) - h; sum.y += w * g * 0.32 / (1.0 + dot(v, v) * 2.0);
      sum.z += w * g * 0.15;
    }
  }
  float k = saturate(dot(N, room));
  if (k > 0.0) { rain_trace(o, room, self, -1.0, P, n, what, col); if (what == -2) sum.z += k * 0.60; }
  return sum;
}
kernel void rain_light_corners(const device RainV* V [[buffer(0)]], device half4* out [[buffer(1)]], constant RainPrim* P [[buffer(2)]], constant RainBake& B [[buffer(3)]],
                               constant uint3& from [[buffer(9)]], uint at [[thread_position_in_grid]]) {
  uint id = at + from.x;
  // (far back in the room nothing is traced: it is as light there as a step in front of the window)
  float3 p = V[id].pos.xyz; p.z = min(p.z, 1.6);
  out[id] = half4(rain_gather(p, normalize(V[id].nrm.xyz), V[id].nrm.w, P, B));
}
// slice 0: the top of the seat, slice 1: the left side of the window
kernel void rain_light_map(texture2d_array<float, access::write> out [[texture(0)]], constant RainPrim* P [[buffer(2)]], constant RainBake& B [[buffer(3)]],
                           constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  float2 uv = (float2(id) + 0.5) / float2(out.get_width(), out.get_height());
  float3 p = from.z == 0 ? float3(-1.0 + 2.0 * uv.x, 0.0, uv.y * 0.66) : float3(-RAIN_WX, uv.y * RAIN_WY * 0.6, uv.x * RAIN_DEEP);
  out.write(rain_gather(p, from.z == 0 ? float3(0, 1, 0) : float3(1, 0, 0), -1.0, P, B), id, from.z);
}

// ------------------------------------------------------------------ the mascot's own shadow, made anew for every picture (it turns)
// the top of the cushion at rest (= RainRoom.cushionTop in Swift)
constant float2 RAIN_PILLOW = float2(-0.370, 0.278), RAIN_PILLOWR = float2(0.255, 0.222);
inline float rain_cushionTop(float2 xz) {
  float2 q = (xz - RAIN_PILLOW) / RAIN_PILLOWR, s = q * q, f = s * s * abs(q);
  float out = f.x + f.y, y = 0.0072 + 0.0016 * sin(q.x * 5.1 + 1.0) * sin(q.y * 4.3 + 0.4);
  if (out >= 1.0) return y;
  float r = length((xz - float2(-0.385, 0.265)) / float2(0.175, 0.155));
  return y + 0.110 * pow((1.0 - out) * (0.40 + 0.60 * (1.0 - s.x) * (1.0 - s.y)), 0.40) - 0.044 * (1.0 - sstep(0.30, 1.15, r)) * min(1.0, (1.0 - out) * 3.0);
}
inline float rain_smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
// where that is for the mascot (metres, x to its left, z ahead of it), and how far from its body, seen from above
inline float2 rain_forMascot(float2 xz, constant RainU& U) { float2 w = xz - U.seat.xz; float c = cos(U.turn.x), s = sin(U.turn.x); return float2(w.x * c - w.y * s, w.x * s + w.y * c); }
inline float rain_fromBody(float2 l, float k) { float2 q = abs(l) - float2(0.40, 0.20) * k; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.10 * k; }
// The wool now: pressed in under the mascot, up round its lower edge in a soft roll, with a hollow under every leg.
inline float rain_wool(float2 xz, constant RainU& U) {
  float h = rain_cushionTop(xz);
  if (U.seat.w < 0.01) return h;
  float k = U.turn.w, h0 = h; float2 l = rain_forMascot(xz, U);
  float d = rain_fromBody(l, k), r = 0.10 * k;
  if (d > 0.09) return h;
  h += 0.0115 * exp(-(d - 0.013) * (d - 0.013) / 0.00022) * sstep(0.02, 0.05, h);
  float u = clamp((r + d) / r, 0.0, 1.0), under = d < 0.0 ? U.seat.y - 0.0015 + r * (1.0 - sqrt(max(1.0 - u * u, 0.0))) : U.seat.y + r + d * 9.0;
  h = rain_smin(h, under, 0.007);
  // the legs lie on it
  float z = l.y / k, x = l.x / k;
  if (z > 0.15 && z < 0.60) {
    float leg = abs(x) < 0.25 ? 0.13 : 0.37, dx = (abs(x) - leg) * k, R = 0.066 * k, tip = max(z - 0.36, 0.0) * k;
    float y = U.seat.y + (0.070 + 0.18 * (z - 0.05)) * k - sqrt(max(R * R - dx * dx - tip * tip, 0.0)) + max(length(float2(dx, tip)) - R, 0.0) * 4.0;
    h = rain_smin(h, max(y, h - 0.012), 0.006);
  }
  return mix(h0, h, U.seat.w);
}
inline bool rain_hitsMascot(float3 o, float3 d) {      // in its own widths
  if (rain_hitBox(o - float3(0.0, 0.35, 0.0), d, float3(0.45, 0.29, 0.255)) < 1e8) return true;
  return rain_hitBox(o - float3(0.0, 0.115, 0.315), d, float3(0.43, 0.050, 0.105)) < 1e8 || rain_hitBox(o - float3(0.0, 0.27, 0.0), d, float3(0.60, 0.07, 0.07)) < 1e8;
}
constant float2 RAIN_SHADE0 = float2(-0.86, 0.0), RAIN_SHADE1 = float2(0.10, 0.64);
kernel void rain_shade(texture2d<float, access::write> out [[texture(0)]], constant RainU& U [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
  float2 xz = mix(RAIN_SHADE0, RAIN_SHADE1, (float2(id) + 0.5) / float2(out.get_width(), out.get_height()));
  float2 q = abs((xz - RAIN_PILLOW) / RAIN_PILLOWR); bool on_it = pow(q.x, 5.0) + pow(q.y, 5.0) < 1.0;
  float e = 0.004, h = on_it ? rain_wool(xz, U) : 0.0;
  float3 N = on_it ? normalize(float3(rain_wool(xz - float2(e, 0), U) - rain_wool(xz + float2(e, 0), U), 2.0 * e, rain_wool(xz - float2(0, e), U) - rain_wool(xz + float2(0, e), U))) : float3(0.0, 1.0, 0.0);
  float c = cos(U.turn.x), s = sin(U.turn.x), k = 1.0 / U.turn.w;
  float3 w = float3(xz.x, h, xz.y) + N * 0.003 - U.seat.xyz, o = float3(w.x * c - w.z * s, w.y, w.x * s + w.z * c) * k;
  float lit = 0.0, all = 1e-4;
  for (int i = 0; i < 20; i++) {          // the lamp: the paper all round, and the bulb
    float a = float(i) * 2.399963, y = (float(i) + 0.5) / 20.0;
    float3 q = U.lamp.xyz + (i < 14 ? float3(cos(a) * 0.066, (y - 0.4) * 0.15, sin(a) * 0.066) : float3(cos(a) * 0.014, 0.0, sin(a) * 0.014)) - float3(xz.x, h, xz.y);
    float g = saturate(dot(normalize(q), N) + 0.05); all += g;
    if (g > 0.0 && !rain_hitsMascot(o, float3(q.x * c - q.z * s, q.y, q.x * s + q.z * c) + 1e-5)) lit += g;
  }
  float3 T = normalize(cross(float3(0, 0, 1), N)), B = cross(N, T);
  float sky = 0.0, skyAll = 1e-4, room = 0.0, roomAll = 1e-4, hit = 0.0;
  for (int i = 0; i < 40; i++) {
    float u = (float(i) + 0.5) / 40.0, a = 6.2831853 * rain_radical(uint(i) + 7u), r = sqrt(u);
    float3 d = normalize(T * (cos(a) * r) + B * (sin(a) * r) + N * sqrt(1.0 - u));
    bool no = rain_hitsMascot(o, float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c) + 1e-5);
    float g = d.z < 0.0 ? 1.0 : 0.0;
    skyAll += g; roomAll += 1.0 - g; if (!no) { sky += g; room += 1.0 - g; } else hit += 1.0 / 40.0;
  }
  float on = U.seat.w;
  // (never quite black: the wool and the plush pass some light on)
  sky = max(sky, 0.16 * skyAll); room = max(room, 0.16 * roomAll);
  out.write(float4(mix(1.0, lit / all, on), mix(1.0, sky / skyAll, on), mix(1.0, room / roomAll, on), hit * on), id);
}
inline float4 rain_mascotShade(float3 p, texture2d<float> shade) {
  float2 uv = (p.xz - RAIN_SHADE0) / (RAIN_SHADE1 - RAIN_SHADE0);
  if (any(uv < 0.0) || any(uv > 1.0)) return float4(1.0, 1.0, 1.0, 0.0);
  float edge = sstep(0.0, 0.06, min(min(uv.x, 1.0 - uv.x), 1.0 - uv.y));
  float4 s = shade.sample(linClamp, uv);
  return mix(float4(1.0, 1.0, 1.0, 0.0), s, edge);
}
// the low sun is behind the mascot too: one soft ray
inline float rain_sunShade(float3 p, constant RainU& U, float3 L) {
  float c = cos(U.turn.x), s = sin(U.turn.x), k = 1.0 / U.turn.w;
  float3 w = p - U.seat.xyz, o = float3(w.x * c - w.z * s, w.y, w.x * s + w.z * c) * k, d = float3(L.x * c - L.z * s, L.y, L.x * s + L.z * c);
  float3 q = o - float3(0.0, 0.33, 0.0); float along = max(-dot(q, d), 0.0);
  float3 n = abs(q + d * along) - float3(0.44, 0.29, 0.25);
  return mix(1.0, sstep(0.0, 0.05 + 0.05 * along, length(max(n, 0.0)) + min(max(n.x, max(n.y, n.z)), 0.0)), U.seat.w * step(0.001, along));
}

// ------------------------------------------------------------------ painted once: old teak, plaster, knitting
fragment float4 rain_teak_fs(FSOut in [[stage_in]]) {        // rgb as its root, a: how smooth the varnish still is. 2 m along, 0.7 m across: four boards
  float2 uv = ndcToUV(in.ndc), p = float2(uv.x * 2.4, uv.y * 0.72);
  float board = floor(p.y / 0.18), v = fract(p.y / 0.18), h = hash2i(int2(int(board), 4));
  float2 q = float2(p.x * 1.1 + h * 9.0, p.y * 9.0 + h * 31.0);
  float warp = fbmN(q * float2(0.9, 0.8), 3), a = fbmN(float2(p.x * 1.6 + h * 5.0, p.y * 60.0 + warp * 9.0), 4), rings = 0.5 + 0.5 * sin((p.y * 105.0 + warp * 26.0 + h * 40.0));
  float pores = fbmN(float2(p.x * 22.0, p.y * 900.0), 2), t = saturate(0.55 * a + 0.35 * rings * (0.5 + warp) + 0.1 * h);
  float3 c = mix(float3(0.145, 0.066, 0.030), float3(0.36, 0.195, 0.095), t);
  c = mix(c, float3(0.085, 0.038, 0.020), sstep(0.55, 0.80, pores) * 0.55);
  c *= 0.86 + 0.24 * h;
  c *= mix(0.30, 1.0, sstep(0.002, 0.012, min(v, 1.0 - v)));                      // the joints
  float worn = fbmN(p * float2(2.0, 7.0) + 5.0, 4);
  c = mix(c, c * 1.18 + 0.012, sstep(0.45, 0.7, worn) * 0.7);
  // a few rings left by wet cups
  for (int i = 0; i < 3; i++) { float2 o = float2(1.30 + 0.33 * float(i) - 0.2 * float(i * i), 0.47 - 0.10 * float(i)); float d = length(p - o) - 0.040; c *= 1.0 - 0.10 * exp(-d * d * 250000.0) * sstep(0.25, 0.5, vnoise((p - o) * 40.0 + 3.0)); }
  return float4(sqrt(c), saturate(0.62 - 0.35 * sstep(0.45, 0.75, worn) - 0.25 * sstep(0.55, 0.8, pores)));
}
inline float rain_tiled(float2 uv, int n, int k) {           // value noise that repeats after one tile
  float2 p = uv * float(n), i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f); int2 a = int2(i);
  float q[4];
  for (int j = 0; j < 4; j++) { int2 c = a + int2(j & 1, j >> 1); q[j] = hash3i(int3((c.x + n) % n, (c.y + n) % n, k), 91u); }
  return mix(mix(q[0], q[1], u.x), mix(q[2], q[3], u.x), u.y);
}
fragment float4 rain_plaster_fs(FSOut in [[stage_in]]) {     // xy: which way it leans, z: how light, w: hollows. A tile of 0.8 m
  float2 uv = ndcToUV(in.ndc);
  float3 h; const float e = 1.0 / 768.0;
  for (int i = 0; i < 3; i++) {
    float2 u = uv + float2(i == 1 ? e : 0.0, i == 2 ? e : 0.0);
    h[i] = rain_tiled(u, 4, 1) * 0.42 + rain_tiled(u, 9, 2) * 0.26 + rain_tiled(u, 21, 3) * 0.14 + rain_tiled(u, 47, 4) * 0.08 + rain_tiled(u, 130, 5) * 0.06 + rain_tiled(u, 260, 6) * 0.04;
  }
  return float4(saturate(float2(h.x - h.y, h.x - h.z) * 14.0 + 0.5), h.x, h.x);
}
// Stocking stitch: columns of V, each leg a plump twisted strand. (q: in stitches.) A leg leans outward and lies on the one below it, so that the
// border between two rows is a zigzag: x which row, y how far across the strand, z how far along it.
constant float2 RAIN_STITCH = float2(0.0176, 0.0142); constant float RAIN_LEAN = 0.95;
inline float3 rain_leg(float2 q) { float z = abs(fract(q.x) - 0.5) * 2.0, b = q.y - RAIN_LEAN * z; return float3(floor(b), b - floor(b), z); }
inline float2 rain_strand(float2 q) {        // height, and how light the wool is there
  float3 l = rain_leg(q);
  float along = 1.0 - pow(abs(l.z * 2.0 - 1.0), 3.0), across = (l.y * 2.0 - 1.0) / (0.80 + 0.20 * along);
  float round = sqrt(max(1.0 - across * across, 0.0)), h = round * (0.42 + 0.58 * sqrt(max(along, 0.0)));
  // two and a half turns of a three-ply yarn along it
  float ply = 0.5 + 0.5 * cos(6.2831853 * (l.z * 3.0 + across * 0.42));
  return float2(h * (0.90 + 0.10 * sqrt(ply)), ply);
}
fragment float4 rain_knit_fs(FSOut in [[stage_in]]) {        // xy: which way it leans, z: hollows, w: how light the wool. A tile of 8 x 8 stitches
  float2 uv = ndcToUV(in.ndc); const float e = 1.0 / 1024.0; float3 h; float2 s0 = float2(0.0);
  for (int i = 0; i < 3; i++) {
    float2 u = uv + float2(i == 1 ? e : 0.0, i == 2 ? e : 0.0);
    // (no two stitches quite alike)
    float2 q = u * 8.0 + (float2(rain_tiled(u, 16, 11), rain_tiled(u, 16, 12)) - 0.5) * float2(0.05, 0.14);
    float2 s = rain_strand(q); if (i == 0) s0 = s;
    h[i] = s.x + 0.05 * rain_tiled(u, 256, 13) + 0.03 * rain_tiled(u, 128, 14);
  }
  float2 slope = float2(h.x - h.y, h.x - h.z) * 0.0042 / (RAIN_STITCH * 8.0 * e);
  return float4(saturate(clamp(slope, -1.5, 1.5) / 3.0 + 0.5), saturate(h.x), saturate(0.45 + 0.35 * s0.y + 0.20 * rain_tiled(uv, 200, 15)));
}

// ------------------------------------------------------------------ the things in the room
inline float rain_dots(float2 p) {          // specks of iron in the glaze
  float2 i = floor(p), f = p - i; int2 c = int2(i); float h = hash2i(c + 31); if (h > 0.55) return 0.0;
  float2 o = f - 0.3 - 0.4 * float2(hash2i(c + int2(7, 90)), hash2i(c + int2(40, 3))); float r = 0.05 + 0.60 * h * h;
  return sstep(r + 0.06, r - 0.06, length(o * float2(1.0, 0.8 + h)));
}
struct RainROut { float4 pos [[position]]; float3 w; float3 n; float3 rest; float2 uv; float4 light; float mat [[flat]]; float id [[flat]]; };
vertex RainROut rain_room_vs(const device RainV* V [[buffer(0)]], const device half4* light [[buffer(3)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]]) {
  RainV v = V[vid];
  RainROut o;
  o.w = v.pos.xyz; o.n = v.nrm.xyz; o.rest = o.n;
  if (v.pos.w == 3.0 && U.seat.w > 0.01 && o.n.y > 0.3) {          // the cushion gives way
    const float e = 0.0025; float2 p = o.w.xz; float h = rain_wool(p, U);
    if (abs(h - o.w.y) > 1e-5) { o.w.y = h; o.n = normalize(float3(rain_wool(p - float2(e, 0), U) - rain_wool(p + float2(e, 0), U), 2.0 * e, rain_wool(p - float2(0, e), U) - rain_wool(p + float2(0, e), U))); }
  }
  o.uv = v.uv.xy; o.mat = v.pos.w; o.id = v.nrm.w; o.light = float4(light[vid]);
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
inline float3 rain_gloss(float3 N, float3 V, float3 p, float3 eye, float rough, constant RainU& U, float4 light, texture2d<float> soft) {       // the lamp and the window mirrored in varnish and glaze
  float3 L = U.lamp.xyz - p; float d2 = dot(L, L); L *= rsqrt(d2);
  float3 s = RAIN_LAMPC * U.lamp.w * rain_ggx0(N, V, L, max(rough, 0.16)) * 0.055 / (d2 + 0.03) * saturate(light.x * 2.5);
  float3 r = reflect(-V, N); float f = min(0.04 + 0.96 * pow(1.0 - saturate(dot(N, V)), 5.0), 0.35);          // (nothing here is polished enough for more)
  if (r.z < 0.0) {
    // where that ray meets the pane, softly
    float t = -p.z / r.z; float2 h = p.xy + r.xy * t; float b = 0.02 + rough * 0.6 * t;
    float in = sstep(-b, b, RAIN_WX - abs(h.x)) * sstep(-b, b, h.y - 0.05) * sstep(-b, b, RAIN_WY - h.y);
    // (the misted pane itself shines, with all its discs)
    s += soft.sample(linClamp, rain_softUV(rain_tangent(normalize(float3(h, 0.0) - eye)))).rgb * in * f * (1.0 - rough) * 3.2;
  }
  return s;
}
inline float rain_band(float row) { float r = row < 0.0 ? -row - 1.0 : row; return (r > 5.5 && r < 8.5) || (r > 10.5 && r < 11.5) ? 1.0 : 0.0; }
inline float rain_fromLegs(float2 l) { float x = abs(l.x) < 0.25 ? 0.13 : 0.37; float2 q = float2(abs(l.x) - x, l.y - clamp(l.y, 0.2, 0.38)); return length(q) - 0.055; }
fragment float4 rain_room_fs(RainROut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]],
                             texture2d_array<float> map [[texture(0)]], texture2d<float> teak [[texture(1)]], texture2d<float> plaster [[texture(2)]],
                             texture2d<float> knit [[texture(3)]], texture2d<float> shade [[texture(4)]], texture2d<float> soft [[texture(5)]]) {
  float3 p = in.w, V = normalize(C.camPos.xyz - p), N = normalize(in.n), B = N, rest = N;
  int m = int(in.mat + 0.5);
  float4 l = in.light;
  float3 alb = float3(0.3), extra = float3(0.0), L = normalize(U.lamp.xyz - p);
  float ao = 1.0, gloss = 0.0, rough = 0.4, touch = 0.0;
  if (m == 0) {                    // teak: the seat and the window frame
    float2 q = in.uv / float2(2.4, 0.72);
    float4 t = teak.sample(rainTile, q);
    alb = t.rgb * t.rgb; rough = 0.62 - 0.36 * t.a; gloss = 1.0;
    if (N.y > 0.95 && p.y > -0.004 && p.y < 0.004) l = map.sample(linClamp, float2((p.x + 1.0) * 0.5, p.z / 0.66), 0);
    // paler where hands and sleeves have rubbed the edge
    float edge = sstep(0.025, 0.0, abs(p.z - RAIN_SEATZ)) * sstep(-0.03, 0.0, p.y);
    alb = mix(alb, float3(0.42, 0.26, 0.14), edge * (0.25 + 0.5 * t.a));
    if (N.y > 0.5) {               // the cushion lies on it: a dark line under the cord, then its soft shadow
      float2 q = (p.xz - RAIN_PILLOW) / RAIN_PILLOWR, f = q * q * q * q * abs(q); float d = (pow(f.x + f.y, 0.2) - 1.0) * length(p.xz - RAIN_PILLOW) / max(length(q), 0.2) * length(q);
      ao *= mix(0.16, 1.0, sstep(0.001, 0.013, d)) * mix(0.62, 1.0, sstep(0.0, 0.050, d));
    }
    float dx = t.a - 0.5; B = normalize(N + float3(0.0, 0.0, dx * 0.05));
  } else if (m == 1) {             // plaster, limewashed many times
    float2 q = abs(N.x) > 0.6 ? p.zy : abs(N.y) > 0.6 ? p.xz : p.xy;
    float4 t = plaster.sample(rainTile, q / 0.8);
    alb = float3(0.52, 0.44, 0.345) * (0.80 + 0.40 * t.z);
    alb = mix(alb, float3(0.34, 0.30, 0.25), sstep(0.52, 0.72, vnoise(q * 5.0 + 3.0) * 0.6 + t.z * 0.5) * 0.35);
    if (N.x > 0.95 && p.z < RAIN_DEEP - 0.03 && p.y < RAIN_WY * 0.6) l = map.sample(linClamp, float2(p.z / RAIN_DEEP, p.y / (RAIN_WY * 0.6)), 1);
    float2 k = (t.xy - 0.5) * 0.55; B = normalize(N + (abs(N.x) > 0.6 ? float3(0, k.y, k.x) : abs(N.y) > 0.6 ? float3(k.x, 0, k.y) : float3(k, 0)));
  } else if (m == 3) {             // the cushion: thick wool, knitted by hand
    float2 q = in.uv / RAIN_STITCH;
    float4 t = knit.sample(rainTile, q / 8.0);
    float3 T = normalize(float3(1.0, 0.0, 0.0) - N * N.x), S = cross(T, N);
    float2 k = (t.xy - 0.5) * 3.0;
    B = normalize(N + (T * k.x - S * k.y) * 0.62); rest = normalize(in.rest);
    ao = 0.56 + 0.44 * sstep(0.06, 0.85, t.z);
    // undyed wool with two bands of moss green: the colour changes from one stitch to the next, never within one
    float3 l = rain_leg(q); float w = fwidth(q.y) + 2.0 * RAIN_LEAN * fwidth(q.x) + 1e-4, side = l.y < 0.5 ? -1.0 : 1.0, own = saturate(0.5 + (l.y < 0.5 ? l.y : 1.0 - l.y) / w);
    float band = mix(rain_band(l.x + side), rain_band(l.x), own);
    float tone = hash2i(int2(int(floor(q.x * 2.0)), int(l.x)) + 64);
    alb = mix(float3(0.58, 0.485, 0.355), float3(0.120, 0.215, 0.175), band) * (0.80 + 0.26 * t.w) * (0.92 + 0.16 * mix(0.5, tone, sstep(0.5, 0.2, w)));
    float f = pow(1.0 - saturate(dot(N, V)), 2.0); alb *= 1.0 + 0.6 * f;
    // dark where the mascot presses into it, gone a few centimetres on
    float d = rain_fromBody(rain_forMascot(p.xz, U), U.turn.w), leg = rain_fromLegs(rain_forMascot(p.xz, U) / U.turn.w) * U.turn.w;
    // (not where it hangs clear above the wool)
    d += max(U.seat.y - 0.004 - p.y, 0.0) * 1.5; leg += max(U.seat.y + 0.045 * U.turn.w - p.y, 0.0) * 1.5;
    touch = U.seat.w * (0.72 * exp(-max(d, 0.0) / 0.0085) + 0.28 * exp(-max(d, 0.0) / 0.030)); touch = max(touch, U.seat.w * 0.8 * exp(-max(leg, 0.0) / 0.006));
  } else if (m == 2) {             // the cord along its edge, two strands twisted
    float w = fract(in.uv.x / 0.0105 + in.uv.y) - 0.5; alb = float3(0.115, 0.20, 0.17) * 1.15 * (0.85 + 0.3 * vnoise(in.uv * float2(900.0, 40.0))); ao = (0.55 + 0.45 * sstep(0.5, 0.20, abs(w))) * mix(0.35, 1.0, sstep(0.0, 0.010, p.y));
    B = normalize(N + float3(0.5, 0.0, 0.5) * (w * w * w) * 4.0);
  } else if (m == 10) {            // its underside
    alb = float3(0.10, 0.085, 0.06); ao = 0.2;
  } else if (m == 4) {             // book cloth
    float h = in.id;
    alb = h < 11.5 ? float3(0.215, 0.050, 0.040) : h < 12.5 ? float3(0.075, 0.105, 0.075) : h < 13.5 ? float3(0.060, 0.085, 0.135) : h < 14.5 ? float3(0.40, 0.235, 0.075)
        : h < 15.5 ? float3(0.42, 0.36, 0.27) : h < 16.5 ? float3(0.12, 0.060, 0.075) : h < 17.5 ? float3(0.10, 0.145, 0.15) : float3(0.27, 0.115, 0.055);
    float weave = 0.90 + 0.10 * sin(in.uv.x * 5200.0) * sin(in.uv.y * 5200.0) * sstep(0.0006, 0.0002, length(fwidth(in.uv)));
    alb *= weave * (0.86 + 0.28 * vnoise(in.uv * 90.0 + h * 7.0));
    alb = mix(alb, alb * 1.7 + 0.03, sstep(0.55, 0.85, vnoise(in.uv * 30.0 + h)) * 0.25);
    rough = 0.55; gloss = 0.35;
    // pressed gold lines across the spine (in.uv.y: up the book, 0…1 from uv.x > 5)
    if (in.uv.x > 5.0) {
      float y = in.uv.y, g = 0.0;
      g = max(max(sstep(0.010, 0.004, abs(y - 0.12)), sstep(0.006, 0.002, abs(y - 0.145))), max(sstep(0.010, 0.004, abs(y - 0.86)), sstep(0.006, 0.002, abs(y - 0.835))));
      if (fract(h * 0.37) > 0.5) g = max(g, sstep(0.055, 0.050, abs(y - 0.70)) * 0.0 + max(sstep(0.006, 0.002, abs(y - 0.64)), sstep(0.006, 0.002, abs(y - 0.76))));
      alb = mix(alb, float3(0.62, 0.42, 0.17), g * 0.75); rough = mix(rough, 0.30, g);
    }
  } else if (m == 5) {             // the edges of their pages
    float y = in.uv.y; alb = float3(0.60, 0.52, 0.39) * (0.86 + 0.14 * vnoise(float2(y * 1800.0, in.uv.x * 6.0)) - 0.12 * vnoise(float2(y * 400.0, 3.0)));
  } else if (m == 6) {             // the mug: cream glaze over dark clay, thrown on a wheel
    float2 q = in.uv; float a = vnoise(float2(q.y * 520.0, 1.0)), run = 0.0225 + 0.006 * vnoise(float2(q.x * 16.0, 3.0)) + 0.003 * vnoise(float2(q.x * 47.0, 9.0));
    float g = sstep(run - 0.0006, run + 0.0006, q.y), speck = rain_dots(q * 210.0);
    alb = mix(float3(0.17, 0.085, 0.050) * (0.8 + 0.3 * a), mix(float3(0.62, 0.55, 0.43), float3(0.30, 0.17, 0.08), speck * 0.7), g);
    alb = mix(alb, float3(0.35, 0.42, 0.40), sstep(0.080, 0.092, q.y) * 0.55 * g);
    B = normalize(N + float3(0.0, (a - 0.5) * 0.10, 0.0)); rough = mix(0.7, 0.20, g); gloss = mix(0.2, 1.4, g);
  } else if (m == 7) {             // tea with milk
    alb = float3(0.42, 0.23, 0.11); rough = 0.12; gloss = 1.2;
  } else if (m == 8) {             // the paper shade, lit from inside: brightest near the bulb, with its folds and fibres
    float y = in.uv.y, a = in.uv.x, fold = cos(a * 28.0), fib = fbmN(float2(a * 9.0, y * 30.0) + 7.0, 3), rim = max(sstep(0.045, 0.030, y), sstep(0.955, 0.970, y));
    float face = saturate(dot(N, V)), g = exp(-pow((y - 0.40) * 1.65, 2.0)) * (0.50 + 0.50 * face);
    float3 paper = mix(float3(1.0, 0.47, 0.17), float3(1.0, 0.72, 0.42), g);
    float3 glow = paper * (0.20 + 1.05 * g) * (0.90 + 0.10 * fold) * (0.80 + 0.35 * fib) * (1.0 - 0.72 * rim) * U.lamp.w;
    if (!front) glow = float3(1.0, 0.74, 0.44) * 1.7 * U.lamp.w;
    alb = float3(0.66, 0.60, 0.50) * (0.92 + 0.08 * fold); extra = glow * 0.78;
  } else if (m == 9) {             // turned dark wood and a brass ring
    bool brass = in.uv.y > 0.5; float worn = vnoise3(p * 140.0) * 0.6 + vnoise3(p * 420.0) * 0.4;       // (old brass, brighter where hands have been)
    alb = brass ? float3(0.36, 0.215, 0.070) * (0.62 + 0.55 * worn) : float3(0.105, 0.052, 0.028); rough = brass ? 0.42 - 0.12 * worn : 0.36; gloss = brass ? 0.55 : 1.0;
  }
  float4 s = m <= 3 || m == 10 ? rain_mascotShade(p, shade) : float4(1.0, 1.0, 1.0, 0.0);
  if (m == 1) s = float4(1.0, 1.0, 1.0, 0.0);
  if (m == 0 && p.y < -0.004) s = float4(1.0, 1.0, 1.0, 0.0);
  // fine relief: each light seen a little more or less than by the smooth surface
  float3 toWin = normalize(float3(clamp(p.x + 0.25, -0.8, 0.8), 0.55, 0.0) - p), toRoom = normalize(float3(-0.2, 0.9, 2.4) - p);
  float3 bend = float3(dot(B - rest, L), dot(B - rest, toWin), dot(B - rest, toRoom));
  float3 k = max(1.0 + bend * float3(1.5, 1.1, 1.0), 0.15);
  float3 light = RAIN_LAMPC * (U.lamp.w * 1.55 * l.x * s.x * k.x) + U.sky.rgb * (l.y * s.y * k.y) + U.room.rgb * (1.7 * l.z * s.z * k.z);
  if (U.sunDir.z > 0.0) light += U.sky.rgb * (U.sunDir.z * 1.7 * l.w * rain_sunShade(p, U, U.beam.xyz) * max(1.0 + dot(B - rest, float3(0.6, 0.3, -0.7)) * 1.2, 0.0));
  // (on the wall beside the window too: a clear patch that is soon gone to the left)
  if (m == 1 && N.x > 0.5) { float a = max(p.z, 0.0) / 0.20; light *= mix(1.0, 0.72 + 0.95 * exp(-a * a) * sstep(0.0, 0.16, p.y), U.sunDir.z); }
  if (U.sun.w > 0.0) light += U.sun.rgb * (U.sun.w * l.w * rain_sunShade(p, U, U.beam.xyz) * max(1.0 + dot(B - N, float3(0.6, 0.3, -0.7)) * 1.2, 0.0));
  light += float3(1.0, 0.58, 0.28) * (U.visit.w * U.lamp.w * 0.030 * (0.3 + 0.7 * l.z) * s.z);        // (with the power out the paper lamp warms the whole corner by way of the wall)
  light += float3(0.30, 0.085, 0.030) * min(s.w, 0.5) * (U.lamp.w * 0.05 + dot(U.sky.rgb, float3(0.33)) * 0.22 + U.room.r * 0.4);              // a little of its orange comes down
  if (touch > 0.0) { light = light * (1.0 - 0.80 * touch) + float3(0.34, 0.085, 0.030) * dot(light, float3(0.5, 0.35, 0.15)) * touch * (1.0 - touch) * 2.2; }      // (and its orange on the wool beside it)
  float3 col = alb * light * ao + extra;
  if (gloss > 0.0) col += rain_gloss(B, V, p, C.camPos.xyz, rough, U, l, soft) * gloss * mix(0.3, 1.0, min(s.x, s.y)) * (m == 0 && p.y > 0.02 ? mix(0.22, 1.0, sstep(0.25, 1.0, abs(N.z))) : 1.0);
  return float4(col, 1.0);
}

// ---- the down on the wool: a few thin layers just above it, seen where it curves away from us
struct RainFOut { float4 pos [[position]]; float3 w; float3 n; float2 uv; float4 light; float up [[flat]]; };
constant int RAIN_DOWN = 4;                 // = in Rain.swift
vertex RainFOut rain_down_vs(const device RainV* V [[buffer(0)]], const device half4* light [[buffer(3)]], uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]]) {
  RainV v = V[vid]; RainFOut o; float3 p = v.pos.xyz, n = v.nrm.xyz; const float e = 0.0025;
  // (far from where somebody sits its shape is the one at rest)
  if (U.seat.w > 0.01 && n.y > 0.3 && rain_fromBody(rain_forMascot(p.xz, U), U.turn.w) < 0.10) { p.y = rain_wool(p.xz, U); n = normalize(float3(rain_wool(p.xz - float2(e, 0), U) - rain_wool(p.xz + float2(e, 0), U), 2.0 * e, rain_wool(p.xz - float2(0, e), U) - rain_wool(p.xz + float2(0, e), U))); }
  o.up = (float(k) + 1.0) / float(RAIN_DOWN);
  o.w = p + n * (o.up * 0.0034); o.n = n; o.uv = v.uv.xy; o.light = float4(light[vid]); o.pos = C.viewProj * float4(o.w, 1.0);
  if (dot(n, normalize(C.camPos.xyz - o.w)) > 0.54) o.pos.z = 2.0 * o.pos.w;          // (facing us there is nothing to see of it: cut away)
  return o;
}
fragment float4 rain_down_fs(RainFOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]], texture2d<float> shade [[texture(4)]]) {
  float3 V = normalize(C.camPos.xyz - in.w), N = normalize(in.n);
  float edge = sstep(0.48, 0.10, dot(N, V)); if (edge < 0.01) return float4(0.0);
  float2 q = in.uv * 1500.0 + in.up * float2(0.7, 0.4); float hair = vnoise(q) * 0.65 + vnoise(q * 0.43 + 7.0) * 0.35;
  float a = sstep(0.22 + 0.48 * in.up, 0.50 + 0.48 * in.up, hair) * edge * (0.62 - 0.40 * in.up);
  float4 l = in.light, s = rain_mascotShade(in.w, shade);
  float3 light = RAIN_LAMPC * (U.lamp.w * 1.55 * l.x * s.x) + U.sky.rgb * (l.y * s.y + 0.10) + U.room.rgb * (1.7 * l.z * s.z) + U.sun.rgb * (U.sun.w * (l.w * 0.8 + 0.12));
  float band = rain_band(rain_leg(in.uv / RAIN_STITCH).x);
  return float4(mix(float3(0.62, 0.52, 0.39), float3(0.15, 0.25, 0.20), band) * light * 1.15 * a, a);
}

// ------------------------------------------------------------------ the mascot, lit from both sides: the lamp behind it, the window in front, the room beside us
fragment float4 rain_mascot_fs(MOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant MascotU& M [[buffer(2)]], constant Rig& R [[buffer(3)]], constant RainU& U [[buffer(4)]]) {
  float3 Ng = normalize(in.wn), V = normalize(C.camPos.xyz - in.wpos), lp = in.lpos;
  int part = int(in.part + 0.5);
  float3 a = lp * 260.0, b = lp * 38.0;
  float3 pert = float3(vnoise3(a), vnoise3(a + 31.7), vnoise3(a + 71.3)) - 0.5, pert2 = float3(vnoise3(b + 5.1), vnoise3(b + 9.4), vnoise3(b + 2.2)) - 0.5;
  float3 N = normalize(Ng + normalize((M.model * float4(pert * 0.6 + pert2 * 0.4, 0.0)).xyz + 1e-5) * 0.16);
  float mott = vnoise3(lp * 6.0) * 0.6 + vnoise3(lp * 24.0) * 0.4, fleck = vnoise3(lp * 280.0);
  float3 alb = float3(0.72, 0.20, 0.11) * (0.92 + 0.14 * mott) * (0.95 + 0.08 * fleck);
  float ao = 1.0, up = in.wpos.y - rain_wool(in.wpos.xz + Ng.xz * 0.013, U);          // (above the roll of wool round it)
  float close = mix(1.0, mix(0.26, 1.0, sstep(-0.006, 0.011, up)) * mix(0.46, 1.0, sstep(-0.004, 0.042, up)), U.seat.w);
  if (part == 0) {
    ao *= mix(0.70, 1.0, sstep(0.05, 0.30, lp.y)) * close * mascot_hatShade(lp, M);
    float seam = abs(lp.z) < 0.29 ? exp(-pow((lp.y - 0.33) * 120.0, 2.0)) : 0.0, stitch = step(0.5, fract(lp.x * 28.0 + lp.z * 28.0)) * seam;
    ao *= 1.0 - seam * 0.35; alb = mix(alb, alb * 1.25 + 0.02, stitch * 0.5);
  } else if (part <= 4) { alb *= 0.86; ao *= mix(0.32, 1.0, sstep(0.05, -0.1, min(lp.y, 0.30 - lp.z))) * mix(close, 1.0, 0.25); }
  else ao *= 0.88;
  // lamp: large and close, so it reaches round; window: a wide soft light; room: the dim lamp behind us
  float3 L = U.lamp.xyz - in.wpos; float d2 = dot(L, L); L *= rsqrt(d2);
  float n1 = saturate((dot(N, L) + 0.35) / 1.35), n2 = saturate((dot(N, normalize(float3(0.35, 0.40, -1.0))) + 0.55) / 1.55), n3 = saturate((dot(N, R.keyDir.xyz) + 0.45) / 1.45);
  float3 light = float3(1.0, 0.92, 0.62) * U.lamp.w * 0.155 * n1 * n1 / (d2 + 0.03) + U.sky.rgb * (0.95 * n2 * n2 + 0.10) + U.room.rgb * float3(1.0, 1.25, 1.4) * ((2.5 + 1.1 * U.room.w) * n3 * n3 + 0.24 + 0.10 * N.y);
  // after dark the whole lit town shines in at it, cool and soft
  float town = U.lights.x * saturate(U.lights.z) * sstep(0.5, 0.1, U.sky.g);
  light += float3(0.225, 0.235, 0.235) * town * n2 * n2;
  light = mix(float3(dot(light, float3(0.33))), light, 0.72);        // (all that has been round the room once is paler: else orange in lamp light turns red)
  float3 col = alb * light * ao;
  if (U.sun.w > 0.0) { float3 S = U.beam.xyz; col += alb * U.sun.rgb * U.sun.w * saturate((dot(normalize(Ng + (N - Ng) * 0.35), S) + 0.15) / 1.15) * 0.9 * ao; }
  col += float3(0.0030, 0.0055, 0.0100) * town * n2 * ao;
  // the fuzz of the felt catches the light at its edge
  float nv = saturate(dot(Ng, V)), rim = pow(1.0 - nv, 2.6);
  col += (RAIN_LAMPC * U.lamp.w * 0.10 * saturate(dot(Ng, L) + 0.35) / (d2 + 0.05) + U.sky.rgb * 0.75 * saturate(-Ng.z * 0.8 + 0.35) + U.sun.rgb * U.sun.w * 0.5 * saturate(-Ng.z + 0.3)) * rim * float3(1.0, 0.62, 0.48) * 0.62 * ao;
  if (part == 0 && in.ln.z > 0.5) {
    float open = M.eye.x, eye = 0.0, shine = 0.0;
    for (int k = 0; k < 2; k++) {
      float2 c = float2(k == 0 ? -0.2 : 0.2, 0.40) + M.eye.yz * float2(0.035, 0.03), hs = float2(0.042 * (1.0 + 0.35 * max(open - 1.0, 0.0)), max(0.09 * open, 0.007));
      float r = min(0.03, hs.y); float2 q = abs(lp.xy - c) - hs + r;
      float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
      if (M.eye.w > 0.001) { float2 s = lp.xy - c + float2(0.0, 0.022); d = mix(d, s.y > 0.0 ? abs(length(s) - 0.052) - 0.0125 : length(float2(abs(s.x) - 0.052, s.y)) - 0.0125, M.eye.w); }
      float aa = fwidth(d) * 1.2 + 1e-4, e = 1.0 - sstep(-aa, aa, d);
      eye = max(eye, e);
      // the window in its eyes: a small upright pane of light
      float2 g = lp.xy - c - float2(0.012, 0.036 * open); g = abs(g) - float2(0.005, 0.012);
      shine = max(shine, sstep(0.010, -0.002, length(max(g, 0.0))) * e * step(0.5, open) * (1.0 - M.eye.w));
    }
    col = mix(col, float3(0.010, 0.007, 0.006) * (light + 0.1) + shine * (U.sky.rgb * 0.7 + U.room.rgb * 0.6 + 0.06), eye);
  }
  return float4(col * M.extra.x, 1.0);
}
