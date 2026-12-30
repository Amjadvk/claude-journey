// The ice of the rings (RingsIce.swift): stones and boulders packed from smaller lumps, old ice with frost on it. A compute pass puts every piece
// where it is now and hands out the shapes; the sun's map gives their shadows, and how much ice the light has come through.

struct RingsVert { float4 pos, nrm, more; };       // pos.w how thin the ice is there (0…1), nrm.w how open to the light, more.x whether it broke off there, y a number for each piece of the pile
struct RingsPiece { float4 home; float4 spin; float4 more; };      // home.w radius; spin: about what, how fast; more: shape, a number of its own, tone, how freely it moves
struct RingsPush { float4 off; float4 turn; };      // where the pointer has pushed it, and how it is turned
struct RingsPlaced { float4 x, y, z; float4 more; float4 dust; };  // rows of its matrix; more: tone, a number of its own, radius, half of how far it stands out of the dust; dust: rgb its lane's colour, w how high the dust stands (-99: there is none)
struct RingsArgs { uint indexCount; atomic_uint instanceCount; uint indexStart; int baseVertex; uint baseInstance; };
struct RingsArgsStart { uint indexCount, instanceCount, indexStart; int baseVertex; uint baseInstance; };
struct RingsGather { float4 info; float4 eye; float4 caps[2]; float4x4 view; float4 size[8]; };   // info: pieces, shapes, time, pixels per radian; caps: room for each kind; eye.w pushed ones; size: how far each shape reaches along its axes

inline float3 rings_turned(float4 q, float3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

kernel void rings_reset_cs(const device RingsArgsStart* from [[buffer(0)]], device RingsArgsStart* to [[buffer(1)]], uint i [[thread_position_in_grid]]) { to[i] = from[i]; }

kernel void rings_gather_cs(const device RingsPiece* P [[buffer(0)]], device RingsArgs* A [[buffer(1)]], device RingsPlaced* O [[buffer(2)]],
                            constant RingsGather& G [[buffer(3)]], constant RingsU& U [[buffer(4)]], const device RingsPush* D [[buffer(5)]],
                            const device RingsArgsStart* S [[buffer(6)]], texture2d<float> lanes [[texture(0)]], uint i [[thread_position_in_grid]]) {
  RingsPiece p = P[i];
  float t = G.info.z, r = p.home.w, seed = p.more.y;
  float3 at = p.home.xyz;
  // They circle the planet together. Beside each other they only breathe a little, neighbours almost alike; and they ride the ripples.
  float a = at.x * 0.13 + at.z * 0.11 + seed * 1.3;
  at += float3(sin(t * 0.043 + a), 0.6 * sin(t * 0.061 + a * 1.4 + 1.0), cos(t * 0.037 + a)) * p.more.w;
  float off = rings_off(p.home.xz, U, G.eye.xz);
  // Where dust lies, a stone ends at its surface: what is further down can't be seen, nor its outline. In a gap it hangs free.
  bool dust = rings_lane(rings_off(at.xz, U, G.eye.xz), 0.8, U, lanes).a > 0.22;
  at.y += rings_wave(off, U).x * (dust ? 0.35 : 1.0) + rings_swells(at.xz, U).x;       // (the dust itself is drawn flat)
  float an = seed * 6.2831853 + t * p.spin.w;
  float4 q = float4(p.spin.xyz * sin(an * 0.5), cos(an * 0.5));
  if (float(i) < G.eye.w) {
    at += D[i].off.xyz;
    float4 b = D[i].turn;
    q = float4(b.w * q.xyz + q.w * b.xyz + cross(b.xyz, q.xyz), b.w * q.w - dot(b.xyz, q.xyz));
  }
  RingsPlaced o;
  float3 X = rings_turned(q, float3(r, 0, 0)), Y = rings_turned(q, float3(0, r, 0)), Z = rings_turned(q, float3(0, 0, r));
  o.x = float4(X.x, Y.x, Z.x, at.x); o.y = float4(X.y, Y.y, Z.y, at.y); o.z = float4(X.z, Y.z, Z.z, at.z);
  o.more = float4(p.more.z, seed, r, 0.0);
  float4 lane = rings_lane(off, 0.3, U, lanes);
  o.dust = float4(mix(float3(1.0), lane.rgb / 0.39, 0.40), dust ? 0.0 : -99.0);
  uint shapes = uint(G.info.y), shape = uint(p.more.x);
  float stands = at.y + 0.92 * length(o.y.xyz * G.size[shape].xyz);
  if (dust && stands < 0.004) return;                    // quite covered
  o.more.w = max(stands * 0.5, 0.002);
  // seen?
  float4 c = G.view * float4(at, 1.0);
  float R = r * 1.25;
  float3 rx = float3(G.view[0][0], G.view[1][0], G.view[2][0]), ry = float3(G.view[0][1], G.view[1][1], G.view[2][1]), rw = float3(G.view[0][3], G.view[1][3], G.view[2][3]);
  if (c.w > -R && abs(c.x) < c.w + R * length(abs(rx) + abs(rw)) && abs(c.y) < c.w + R * length(abs(ry) + abs(rw))) {
    float px = r * G.info.w / max(distance(at, G.eye.xyz), 0.1);
    uint kind = px > 85.0 ? 0 : px > 24.0 ? 1 : px > 7.0 ? 2 : 3, k = kind * shapes + shape;
    uint n = atomic_fetch_add_explicit(&A[k].instanceCount, 1, memory_order_relaxed);
    if (n < uint(G.caps[0][kind])) O[S[k].baseInstance + n] = o; else atomic_fetch_sub_explicit(&A[k].instanceCount, 1, memory_order_relaxed);
  }
  // does it throw a shadow where shadows are drawn?
  if (U.map.z > 0.0 && r > 0.035) {
    float4 s = U.toSun * float4(at, 1.0);
    float m = R / U.map.z;
    if (all(abs(s.xy) < 1.0 + m)) {
      uint kind = r > 0.28 ? 4 : 5, k = kind * shapes + shape;
      uint n = atomic_fetch_add_explicit(&A[k].instanceCount, 1, memory_order_relaxed);
      if (n < uint(G.caps[1][kind - 4])) O[S[k].baseInstance + n] = o; else atomic_fetch_sub_explicit(&A[k].instanceCount, 1, memory_order_relaxed);
    }
  }
}

// ------------------------------------------------------------------ painted once
inline float rings_pn(float2 p, int period, int salt) {      // noise that repeats
  float2 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f);
  int2 a = int2(i) + period * 64, b = (a + 1) % period; a = a % period;
  int2 o = int2(salt * 131, salt * 57);
  return mix(mix(hash2i(a + o), hash2i(int2(b.x, a.y) + o), u.x), mix(hash2i(int2(a.x, b.y) + o), hash2i(b + o), u.x), u.y);
}
inline float rings_pfbm(float2 uv, int period, int oct, int salt) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { s += a * rings_pn(uv * float(period), period, salt + i); n += a; period *= 2; a *= 0.55; }
  return s / n;
}
// round lumps lying together: x their height, y a number of the one on top
inline float2 rings_lumps(float2 uv, int n, float fill, int salt) {
  float2 p = uv * float(n), i = floor(p);
  float best = 0.0, id = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 c = int2(i) + int2(x, y), w = (c + n * 4) % n;
    float h = hash2i(w + salt * 17);
    if (h > fill) continue;
    float2 at = float2(c) + 0.5 + 0.8 * (float2(hash2i(w + salt * 31 + 7), hash2i(w + salt * 43 + 11)) - 0.5);
    float r = 0.30 + 0.42 * hash2i(w + salt * 5 + 3), sq = 0.75 + 0.5 * hash2i(w + salt * 3 + 1), a = 6.28 * h * 7.0;
    float2 d = p - at;
    d = float2(d.x * cos(a) - d.y * sin(a), (d.x * sin(a) + d.y * cos(a)) * sq);
    float z = 1.0 - dot(d, d) / (r * r);
    if (z > 0.0) { z = sqrt(z) * r + 0.12 * h; if (z > best) { best = z; id = fract(h * 57.3); } }
  }
  return float2(best, id);
}
// hollows side by side with sharp ridges between them, as old ice melts and as it chips: x their height (in cells), y how near the ridge
inline float2 rings_scallops(float2 uv, int n, int salt) {
  float2 p = uv * float(n), i = floor(p);
  float a = 9.0, b = 9.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 c = int2(i) + int2(x, y), w = (c + n * 4) % n;
    float2 at = float2(c) + 0.5 + 0.9 * (float2(hash2i(w + salt * 31 + 7), hash2i(w + salt * 43 + 11)) - 0.5), d = p - at;
    float z = dot(d, d) * 0.42 + 0.30 * hash2i(w + salt * 17);
    if (z < a) { b = a; a = z; } else b = min(b, z);
  }
  return float2(a, sstep(0.16, 0.0, b - a));
}
// short cracks, each with two ends, bent and thinning out: x how deep (0…1)
inline float rings_cracks(float2 uv, int n, float fill, float wide, int salt) {
  float2 p = uv * float(n) + 0.22 * (float2(rings_pfbm(uv, n * 2, 3, salt + 5), rings_pfbm(uv, n * 2, 3, salt + 15)) - 0.5), i = floor(p);
  float deep = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 c = int2(i) + int2(x, y), w = (c + n * 4) % n;
    if (hash2i(w + salt * 17) > fill) continue;
    float a = 6.2832 * hash2i(w + salt * 5 + 3), l = 0.30 + 0.45 * hash2i(w + salt * 3 + 1);
    float2 d = p - float2(c) - 0.5, way = float2(cos(a), sin(a));
    float at = dot(d, way) / l, off = abs(dot(d, float2(-way.y, way.x)));
    if (abs(at) < 1.0) deep = max(deep, saturate(1.0 - off / (wide * (1.0 - at * at) + 1e-4)) * (1.0 - at * at));
  }
  return deep;
}
// Layer 0: old ice, broken in layers, chipped and pitted, with white hair cracks. Layer 1: frost, blown into soft drifts, with pits in it and crumbs that
// have gathered in the hollows. x height (in widths of the picture), y how it stands out (0.5: as most of it), z tone.
inline float3 rings_iceHeight(float2 uv, int layer) {
  if (layer == 0) {
    float a = uv.y * 7.0 + 1.5 * rings_pfbm(uv, 3, 2, 1) + 0.25 * rings_pfbm(uv, 12, 3, 5), runs = sstep(0.40, 0.60, rings_pfbm(uv, 3, 3, 29));
    float2 big = rings_scallops(uv + 0.020 * (float2(rings_pfbm(uv, 12, 3, 40), rings_pfbm(uv, 12, 3, 47)) - 0.5), 15, 61), small = rings_scallops(uv + 0.006 * rings_pfbm(uv, 30, 2, 43), 52, 67);
    float where = sstep(0.38, 0.62, rings_pfbm(uv, 5, 3, 33)), holes = sstep(0.55, 0.75, rings_pfbm(uv, 7, 3, 37));
    float2 bent = uv + 0.0060 * (float2(rings_pfbm(uv, 80, 2, 141), rings_pfbm(uv, 80, 2, 149)) - 0.5);
    float pit = max(rings_lumps(bent, 58, 0.045 * holes, 71).x, 0.5 * rings_lumps(bent, 120, 0.01 + 0.12 * holes, 73).x), crack = max(rings_cracks(uv, 5, 0.45, 0.012, 83), 0.7 * rings_cracks(uv, 13, 0.30, 0.020, 97));
    float veil = rings_pfbm(uv, 4, 6, 91), grain = rings_pfbm(uv, 150, 2, 3), step = sstep(0.62, 1.0, fract(a));
    float h = 0.024 * runs * (step - fract(a)) + (0.30 + 0.35 * runs) * big.x / 15.0 + (0.20 + 0.70 * where) * 0.80 * small.x / 52.0 - 0.42 * pit / 58.0 - 0.0016 * crack + 0.0022 * grain;
    float out = 0.30 + 0.62 * (big.x - 0.28) + 0.40 * where * (small.x - 0.28) + 0.5 * (veil - 0.5) + 0.14 * small.y * where - 0.5 * pit + 0.10 * (grain - 0.5);
    return float3(h, out, 0.10 + 0.80 * veil + 0.16 * big.y + 0.16 * small.y * where + 0.55 * crack - 0.35 * pit + 0.30 * (grain - 0.5));
  }
  float drift = rings_pfbm(uv + float2(0.0, 0.03 * rings_pfbm(uv, 6, 2, 61)), 5, 4, 81), low = sstep(0.62, 0.36, drift);
  float2 bent = uv + 0.0055 * (float2(rings_pfbm(uv, 90, 2, 141), rings_pfbm(uv, 90, 2, 149)) - 0.5);
  float crumbs = rings_lumps(bent, 46, 0.004 + 0.055 * low, 121).x / 46.0, bits = rings_lumps(bent, 104, 0.02 + 0.20 * low, 127).x / 104.0, dots = rings_lumps(uv, 190, 0.10 + 0.25 * low, 131).x / 190.0;
  float pit = rings_lumps(bent, 66, 0.020, 137).x, grain = rings_pfbm(uv, 180, 2, 71), rough = rings_pfbm(uv, 36, 3, 77);
  float up = max(max(crumbs, bits), 0.8 * dots);
  return float3(0.050 * drift + 0.0090 * rough + 0.65 * up + 0.0030 * grain - 0.55 * pit / 66.0,
                0.35 + 0.55 * (drift - 0.5) + 0.30 * (rough - 0.5) + 22.0 * up - 0.6 * pit + 0.2 * (grain - 0.5),
                0.36 + 0.30 * (drift - 0.5) + 0.45 * (rough - 0.5) + 26.0 * up - 0.7 * pit + 0.45 * (grain - 0.5));
}
kernel void rings_frost_cs(texture2d_array<float, access::write> to [[texture(0)]], constant uint3& from [[buffer(9)]], uint3 id [[thread_position_in_grid]]) {
  uint3 p = id + from;
  float n = float(to.get_width()), e = 1.0 / n;
  float2 uv = (float2(p.xy) + 0.5) / n;
  int k = int(p.z);
  float3 h = rings_iceHeight(uv, k);
  float2 slope = float2(h.x - rings_iceHeight(uv + float2(e, 0.0), k).x, h.x - rings_iceHeight(uv + float2(0.0, e), k).x) * n;
  to.write(float4(saturate(slope * 0.5 + 0.5), saturate(h.z), saturate(h.y)), p.xy, p.z);
}
// the sheet of dust seen from above: r its grain, b long soft streaks
kernel void rings_gravel_cs(texture2d<float, access::write> to [[texture(0)]], constant uint3& from [[buffer(9)]], uint3 id [[thread_position_in_grid]]) {
  uint3 p = id + from;
  float n = float(to.get_width());
  float2 uv = (float2(p.xy) + 0.5) / n, bits = rings_lumps(uv, 90, 0.10, 200), few = rings_lumps(uv, 34, 0.05, 209);
  float grain = 0.55 * rings_pfbm(uv, 6, 4, 220) + 0.45 * rings_pfbm(uv, 90, 3, 230);
  grain = saturate(0.5 + (grain - 0.5) * 1.5 + 0.35 * max(bits.x, few.x));
  float2 q = uv + float2(0.0, 0.02 * rings_pfbm(uv, 3, 3, 311));
  float streak = 0.0, a = 0.5;
  for (int k = 0; k < 4; k++) { int n = 6 << k; float2 v = q * float2(float(2 << k), float(n)), i = floor(v), f = v - i, w = f * f * (3.0 - 2.0 * f);
    int2 at = int2(i), m = int2(2 << k, n);
    #define ringsAt(x, y) hash2i((at + int2(x, y)) % m + 900 + k * 71)
    streak += a * mix(mix(ringsAt(0, 0), ringsAt(1, 0), w.x), mix(ringsAt(0, 1), ringsAt(1, 1), w.x), w.y);
    #undef ringsAt
    a *= 0.5; }
  to.write(float4(grain, 0.0, saturate((streak / 0.9375 - 0.5) * 1.5 + 0.5), 1.0), p.xy);
}

// ------------------------------------------------------------------ drawing
struct RingsOut {
  float4 pos [[position]];
  float3 wpos, n, lp;
  float4 made;                  // how thin, how open, broken off, a number of its own
  uint which [[flat]];          // whose it is
};
inline RingsOut rings_piece(RingsVert v, RingsPlaced p, float4x4 view) {
  RingsOut o;
  float4 q = float4(v.pos.xyz, 1.0);
  o.wpos = float3(dot(p.x, q), dot(p.y, q), dot(p.z, q));
  // What lies below the dust is drawn in under the part that stands out, so that no rim of it shows.
  float deep = p.dust.w - o.wpos.y;
  if (deep > 0.0) o.wpos = mix(o.wpos, float3(p.x.w, p.dust.w + p.more.w, p.z.w), deep / (deep + p.more.w));
  o.n = float3(dot(p.x.xyz, v.nrm.xyz), dot(p.y.xyz, v.nrm.xyz), dot(p.z.xyz, v.nrm.xyz));
  o.lp = v.pos.xyz * p.more.z;
  o.made = float4(v.pos.w, v.nrm.w, v.more.xy);
  o.pos = view * float4(o.wpos, 1.0);
  return o;
}
vertex RingsOut rings_ice_vs(const device RingsVert* V [[buffer(0)]], constant Cam& C [[buffer(1)]], const device RingsPlaced* P [[buffer(2)]],
                             uint vid [[vertex_id]], uint iid [[instance_id]]) {
  RingsOut o = rings_piece(V[vid], P[iid], C.viewProj);
  o.which = iid;
  return o;
}
struct RingsShadeOut { float4 pos [[position]]; };
vertex RingsShadeOut rings_shade_vs(const device RingsVert* V [[buffer(0)]], constant RingsU& U [[buffer(1)]], const device RingsPlaced* P [[buffer(2)]],
                                    uint vid [[vertex_id]], uint iid [[instance_id]]) {
  RingsShadeOut o;
  o.pos = rings_piece(V[vid], P[iid], U.toSun).pos;
  return o;
}

// The sun at a spot: x how much of it gets there, y how much ice (m) lies in its way.
inline float2 rings_shade(float3 p, float3 n, constant RingsU& U, depth2d<float> M) {
  float4 s = U.toSun * float4(p + n * 0.018, 1.0);
  float2 uv = float2(s.x * 0.5 + 0.5, 0.5 - s.y * 0.5);
  float edge = max(abs(s.x), abs(s.y));
  if (edge > 0.99 || U.map.z <= 0.0) return float2(1.0, 0.4);
  float e = U.map.x * 1.25, z = s.z - 0.0004, lit = 0.0;
  lit += M.sample_compare(ringsCmp, uv, z) * 0.28;
  lit += M.sample_compare(ringsCmp, uv + float2(e, e * 0.4), z) * 0.18;
  lit += M.sample_compare(ringsCmp, uv + float2(-e * 0.4, e), z) * 0.18;
  lit += M.sample_compare(ringsCmp, uv + float2(-e, -e * 0.4), z) * 0.18;
  lit += M.sample_compare(ringsCmp, uv + float2(e * 0.4, -e), z) * 0.18;
  float ice = max((s.z - M.sample(linClamp, uv)) * U.map.y, 0.0);
  float k = sstep(0.99, 0.88, edge);
  return float2(mix(1.0, lit, k), mix(0.4, ice, k));
}

struct RingsStone { float3 alb; float3 n; float ao, clear; };
// what it is made of, looked at closely: old blue ice, and frost lying on it wherever it can hold
inline RingsStone rings_stone(float3 ln, float3 lp, float up, float4 made, float4 more, float detail, texture2d_array<float> T) {
  RingsStone s;
  more.x = saturate(more.x + (made.w > 0.0 ? (fract(made.w * 7.7) - 0.5) * 0.6 : 0.0)); more.y = fract(more.y + made.w);
  // frost: thick on what faces up, thin elsewhere, and none where a piece broke off lately
  float lies = 0.10 + up * 0.62 + (more.x - 0.5) * 0.35 - made.z * (0.62 - 0.45 * sstep(0.45, 0.85, up)), frost = sstep(-0.10, 0.55, lies);
  float3 bump = float3(0.0);
  float2 a = float2(0.45, 0.5), b = float2(0.5, 0.5);
  if (detail > 0.01) {
    float3 P = lp * 0.62 + more.y * 7.3, k = ln * ln, Px = dfdx(P), Py = dfdy(P);
    k *= k * k;
    k /= k.x + k.y + k.z;
    a = b = float2(0.0);
    float3 ba = float3(0.0), bb = float3(0.0);
    float sum = 0.0;
    for (int i = 0; i < 3; i++) {
      if (k[i] < 0.12) continue;
      float2 q = i == 0 ? P.zy : i == 1 ? P.xz : P.xy, gx = i == 0 ? Px.zy : i == 1 ? Px.xz : Px.xy, gy = i == 0 ? Py.zy : i == 1 ? Py.xz : Py.xy;
      float4 u = T.sample(ringsTile, q, 0, gradient2d(gx, gy)), v = T.sample(ringsTile, q * 1.7 + 0.31, 1, gradient2d(gx * 1.7, gy * 1.7));
      float2 du = u.xy * 2.0 - 1.0, dv = v.xy * 2.0 - 1.0;
      ba += k[i] * (i == 0 ? float3(0.0, du.y, du.x) : i == 1 ? float3(du.x, 0.0, du.y) : float3(du.x, du.y, 0.0));
      bb += k[i] * (i == 0 ? float3(0.0, dv.y, dv.x) : i == 1 ? float3(dv.x, 0.0, dv.y) : float3(dv.x, dv.y, 0.0));
      a += k[i] * u.zw; b += k[i] * v.zw; sum += k[i];
    }
    a /= sum; b /= sum;
    frost = mix(frost, sstep(0.08, 0.16, lies + (0.35 - a.y) * 0.60 + (b.y - 0.40) * 0.45), detail);
    bump = mix(ba, bb, frost) * detail;
  }
  float tone = saturate(a.x + (more.x - 0.5) * 0.35);
  float3 old = mix(float3(0.085, 0.140, 0.180), float3(0.330, 0.420, 0.460), tone);
  old = mix(old, float3(0.270, 0.235, 0.195) * (0.6 + 0.8 * tone), sstep(0.62, 0.90, fract(more.y * 3.7)) * 0.65);          // some are full of dust
  float3 snow = mix(float3(0.375, 0.367, 0.350), float3(0.565, 0.556, 0.541), b.x);
  s.alb = mix(old, snow, frost);
  s.clear = 1.0 - frost;
  s.n = bump;
  s.ao = made.y * mix(1.0, min(0.52 + 1.05 * mix(a.y, b.y, frost), 1.15), detail);
  return s;
}

inline float3 rings_ice(RingsOut in, RingsPlaced own, float3 Ng, float4 made, float3 V, float px, float shut, constant RingsU& U,
                        texture2d_array<float> T, depth2d<float> M) {
  float dist = length(V); V /= dist;
  float3 L = U.sun.xyz, p = in.wpos;
  float4 more = own.more;
  float detail = sstep(0.05, 0.012, px * dist) * sstep(9.0, 30.0, more.z / (px * dist));
  // (what it is made of lies in its own axes, not in those of the world)
  float3 ax = own.x.xyz / more.z, ay = own.y.xyz / more.z, az = own.z.xyz / more.z;
  RingsStone s = rings_stone(ax * Ng.x + ay * Ng.y + az * Ng.z, in.lp, Ng.y, made, more, detail, T);
  s.n = float3(dot(ax, s.n), dot(ay, s.n), dot(az, s.n));
  float3 tilt = s.n - Ng * dot(s.n, Ng);
  float faces = dot(Ng, L);
  float3 N = normalize(Ng + tilt * 1.1), Ns = normalize(Ng + tilt * mix(0.40, 0.90, sstep(0.0, 0.6, faces)));
  float2 shade = rings_shade(p, Ng, U, M);
  float3 sun = U.light.rgb * rings_sunlight(p, U);
  // beyond the map the shadows lie as they do on average: the lower the sun, the more of a piece its neighbours keep dark
  float far = U.map.z > 0.0 ? sstep(0.88, 0.99, max(abs((U.toSun * float4(p, 1.0)).x), abs((U.toSun * float4(p, 1.0)).y))) : 1.0;
  float clear = mix(1.0, sstep(-0.35, 0.45, p.y + 0.10 + (L.y - 0.25) * 0.9), far);
  float lit = shade.x * clear * shut;
  // (light spreads inside the ice: blue goes furthest, so the light ends softly and bluish)
  float nl = dot(Ns, L);
  float3 falls = float3(sstep(-0.02, 1.0, nl), sstep(-0.05, 1.0, nl), sstep(-0.09, 1.0, nl));
  lit *= sstep(0.0, 0.30, faces);
  float3 col = s.alb * sun * falls * (lit * mix(1.0, s.ao, 0.35));
  // light that has come through the ice, blue where it is thin
  float fwd = saturate(-dot(V, L)), way = max(shade.y, mix(0.30, 0.02, made.x) * min(more.z * 2.0, 1.0));
  way = mix(way, more.z * 1.3, 0.92 * sstep(0.70, 0.18, more.z)) / (0.45 + 0.75 * more.z);      // (small ones glow all through)
  // (open: nothing else stands between it and the sun. Asked from a point outside it, for a small one once for all of it)
  float open = rings_shade(mix(float3(own.x.w, own.y.w, own.z.w), p, sstep(0.15, 0.40, more.z)) + L * (2.2 * more.z), float3(0.0), U, M).x;
  float3 through = exp(-way * float3(4.9, 4.3, 3.3)) * (0.06 + 1.35 * pow(fwd, 3.0)) * clear * shut * open;
  col += sun * through * (0.25 + 1.45 * s.alb) * s.ao * float3(0.52, 0.540, 0.60) * (0.45 + 0.55 * made.x) * (0.60 + 0.40 * s.clear) * mix(0.50, 1.0, sstep(0.05, 0.5, more.z));
  // an old face shines a little, broadly
  float3 H = normalize(L + V);
  col += sun * lit * pow(saturate(dot(Ns, H)), 26.0) * (0.02 + 0.20 * s.clear) * s.ao;
  // the planet's light, the light from the rest of the rings all round, and what the sunlit neighbours throw back
  float deep = mix(0.30, 1.0, sstep(-0.55, 0.30, p.y));
  float3 to = normalize(U.planet.xyz + float3(0.0, U.planet.w * 0.45, 0.0) - p);
  float pl = saturate(dot(N, to) * 0.65 + 0.35), under = saturate(0.5 - 0.5 * dot(N, normalize(float3(-L.x * 0.6, 1.0, -L.z * 0.6))));      // (under: how far it looks down on the sunlit dust)
  float around = 0.55 + 0.45 * (1.0 - abs(N.y));
  float3 depth = mix(float3(1.0), float3(0.62, 1.04, 1.16), 0.25 + 0.55 * s.clear);
  float3 soft = U.shine.rgb * (1.45 * pl * pl) + U.fill.rgb * depth * around * 1.35 + U.light.rgb * (1.0 - U.light.w) * float3(0.066, 0.072, 0.074) * (0.24 + 2.50 * under * under);
  if (U.side.w > 0.0) { float g = saturate(dot(N, U.side.xyz) * 0.75 + 0.25); soft += U.fill.rgb * (g * g * 3.2 * U.side.w); }
  // (toward its foot the dust keeps the light off, and in another's shadow no sunlit dust is near)
  float foot = mix(0.40, 1.0, sstep(-0.1, 0.9, (p.y - own.dust.w) / more.w));
  col += s.alb * soft * s.ao * deep * foot * mix(0.60, 1.0, open);
  return rings_dust(col, p, -V, dist, U);
}
// The dust lies against a stone in a thin uneven bank.
inline float3 rings_bank(float3 col, float3 p, float water, constant Cam& C, constant RingsU& U, texture2d<float> lanes, texture2d<float> gravel, depth2d<float> M) {
  float3 d = p - C.camPos.xyz;
  float dist = length(d), high = p.y - water;
  if (high > 0.06) return col;
  float bank = sstep(0.012 + 0.045 * gravel.sample(ringsTile, p.xz * 0.9).b + dist * C.viewport.w, 0.0, high);
  if (bank <= 0.0) return col;
  RingsSheet f = rings_sheet(p, d / dist, dist, C.viewport.w, C.camPos.xyz, U, lanes, gravel, M);
  return mix(col, f.col * mix(f.cover, 1.0, 0.3), bank);
}
fragment float4 rings_ice_fs(RingsOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RingsU& U [[buffer(2)]], const device RingsPlaced* P [[buffer(3)]],
                             texture2d_array<float> T [[texture(0)]], depth2d<float> M [[texture(1)]], texture2d<float> lanes [[texture(2)]], texture2d<float> gravel [[texture(3)]]) {
  RingsPlaced own = P[in.which];
  float3 N = normalize(in.n);
  float3 col = rings_ice(in, own, N, in.made, C.camPos.xyz - in.wpos, C.viewport.w, 1.0, U, T, M);
  col *= own.dust.rgb;          // (each lane has its own colour)
  return float4(rings_bank(col, in.wpos, own.dust.w, C, U, lanes, gravel, M) * U.sun.w, 1.0);
}

// ------------------------------------------------------------------ the boulder with the one who sits on it
fragment float4 rings_rock_fs(RingsOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RingsU& U [[buffer(2)]], const device RingsPlaced* P [[buffer(3)]],
                              texture2d_array<float> T [[texture(0)]], depth2d<float> M [[texture(1)]], texture2d<float> lanes [[texture(2)]], texture2d<float> gravel [[texture(3)]]) {
  RingsPlaced own = P[0];
  float3 N = normalize(in.n), p = in.wpos;
  // little light gets in where it sits: under the body, along the legs, and tight round each foot
  float shut = 1.0, ao = 1.0;
  float3 q = p - U.seat.xyz;
  if (U.seat.w > 0.0 && dot(q, q) < 1.8) {
    float2 b = float2(q.x * U.pose.x - q.z * U.pose.y, q.z * U.pose.x + q.x * U.pose.y);
    float k = U.pose.z, close = sstep(-0.30 * k, -0.04, q.y);
    float2 e = max(abs(b) - float2(0.46, 0.20) * k, 0.0);
    float d2 = dot(e, e);
    float body = exp(-d2 / (0.0030 * k * k)) * 0.94, round = exp(-d2 / (0.085 * k * k)) * 0.55, legs = 0.0;
    for (int i = 0; i < 4; i++) {
      float3 a = p - U.hips[i].xyz, ba = U.feet[i].xyz - U.hips[i].xyz;
      float d = max(length(a - ba * saturate(dot(a, ba) / dot(ba, ba))) - U.feet[i].w, 0.0);
      legs = max(legs, max(0.82 * exp(-d / 0.010), 0.45 * exp(-d / 0.045)));
    }
    ao = 1.0 - U.seat.w * close * saturate(1.0 - (1.0 - body) * (1.0 - round) * (1.0 - legs));
    shut = mix(1.0, ao, 0.5);
  }
  float3 col = rings_ice(in, own, N, float4(in.made.x, in.made.y * ao, in.made.zw), C.camPos.xyz - p, C.viewport.w, shut, U, T, M);
  return float4(rings_bank(col, in.wpos, own.dust.w, C, U, lanes, gravel, M) * U.sun.w, 1.0);
}
