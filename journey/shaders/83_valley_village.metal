// The village by the river: tiled houses round a white temple, a stone bridge, lanterns after dark, thin smoke in the
// mornings and evenings. Built in ValleyVillage.swift; here it is stood on the ground and lit.
//   valley_stand_cs    how high the ground is under each house, and where the bridge meets the banks (once)
//   valley_brick_*     walls, roofs, windows
//   valley_under_*     the shadow and the lamplight round each house, laid on the ground
//   valley_lamp_*      lanterns: the flame, its light on the ground, its long mirror in the water
//   valley_smoke_*     smoke

struct ValleyStand { float4 at; float4 size; };                    // at: foot of the house, turn; size: length, width, wall, roof. The last one is the bridge: at its middle, turn; size.x its length
struct ValleyBrick { float4 p, n, uv; };                           // p: from the foot, w which house; n: outward, w what it is made of; uv: along and up the wall (m), a number of its own, how open

kernel void valley_stand_cs(texture2d<float> H [[texture(0)]], constant ValleyTown& T [[buffer(0)]], device ValleyStand* O [[buffer(1)]], uint i [[thread_position_in_grid]]) {
  int n = int(T.count.x);
  if (int(i) < n) {
    float4 h = T.home[i][0], z = T.home[i][1]; float low = 1e9; float2 a = float2(cos(h.z), sin(h.z)), b = float2(-a.y, a.x);
    for (int k = 0; k < 4; ++k) low = min(low, valley_drawn(h.xy + a * z.x * (k & 1 ? 0.5 : -0.5) + b * z.y * (k & 2 ? 0.5 : -0.5), H));
    O[i].at = float4(h.x, low + 0.3, h.y, h.z); O[i].size = z;
  } else if (int(i) == n) {                                        // the bridge: from bank to bank
    float d = T.count.z; float2 c = float2(valley_river(d), -d), way = normalize(float2(10.0, valley_river(d + 5.0) - valley_river(d - 5.0))); float lo = 0.0, hi = 0.0;
    for (int k = 0; k < 90; ++k) { float s = float(k); if (valley_lie(c - way * s, 1).water > -1.0) lo = -s; if (valley_lie(c + way * s, 1).water > -1.0) hi = s; }
    float2 m = c + way * (lo + hi) * 0.5;
    O[i].at = float4(m.x, VALLEY_BASE - 3.0, m.y, atan2(way.y, way.x)); O[i].size = float4(hi - lo + 16.0, 5.0, 0.0, 0.0);
  }
}

struct ValleyBrickOut { float4 pos [[position]]; float3 n; float3 uv; float4 air; float2 lit; float kind [[flat]]; };
vertex ValleyBrickOut valley_brick_vs(uint vid [[vertex_id]], const device ValleyBrick* B [[buffer(0)]], constant ValleyU& V [[buffer(1)]], const device ValleyStand* S [[buffer(2)]], constant ValleyAir& A [[buffer(3)]],
                                      texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]]) {
  ValleyBrick b = B[vid]; ValleyStand s = S[int(b.p.w)]; float c = cos(s.at.w), k = sin(s.at.w);
  float3 p = b.p.xyz; if (b.n.w > 7.5) p.x *= s.size.x * 0.5;      // (the bridge is as long as the river is wide)
  float3 w = s.at.xyz + float3(p.x * c - p.z * k, p.y, p.x * k + p.z * c);
  ValleyBrickOut o; o.pos = V.viewProj * float4(w, 1.0);
  o.n = float3(b.n.x * c - b.n.z * k, b.n.y, b.n.x * k + b.n.z * c); o.uv = b.uv.xyz; if (b.n.w > 7.5) o.uv.x *= s.size.x * 0.5;
  o.air = valley_air(w, V, A); o.lit = float2(valley_sunAt(valley_uv(s.at.xz), s.at.xyz, V, was, now, noise), b.uv.w); o.kind = b.n.w;
  return o;
}
// how much of a window (from … to, repeated) a pixel holds
inline float valley_pane(float x, float from, float to, float w) { return saturate((min(x + w, to) - max(x - w, from)) / (2.0 * w)); }
fragment float4 valley_brick_fs(ValleyBrickOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]], texture2d<float> noise [[texture(5)]]) {
  float2 q = in.uv.xy; float own = in.uv.z; int kind = int(in.kind + 0.5); float3 N = normalize(in.n);
  float4 m = noise.sample(valleyN, float2(q.x + own * 90.0, q.y) / 60.0), f = noise.sample(valleyN, float2(q.x + own * 37.0, q.y) / 17.0);
  float3 alb, lamp = 0.0; float2 px = max(fwidth(q), 0.02);
  if (kind == 1) {                                                 // roof tiles, laid in courses, weathered, some mossy
    float3 tile = own < 0.45 ? mix(float3(0.205, 0.088, 0.050), float3(0.255, 0.125, 0.070), fract(own * 9.0)) : own < 0.80 ? float3(0.150, 0.085, 0.062) : float3(0.092, 0.088, 0.088);
    alb = tile * (0.62 + 0.55 * f.b + 0.25 * m.g) * (0.90 + 0.10 * sstep(0.3, 0.7, abs(fract(q.y / 0.9) - 0.5) * 2.0));
    alb = mix(alb, float3(0.062, 0.078, 0.034), 0.45 * sstep(0.56, 0.72, m.b));
  } else if (kind == 0 || kind == 3) {                             // lime-washed walls with windows; the temple's are whiter
    alb = (kind == 3 ? float3(0.60, 0.58, 0.54) : mix(float3(0.42, 0.37, 0.29), float3(0.52, 0.49, 0.43), fract(own * 5.0))) * (0.84 + 0.24 * f.b);
    alb = mix(alb, float3(0.13, 0.115, 0.10), 0.75 * sstep(0.9, 0.5, q.y));                                       // stone foot
    float cell = floor(q.x / 2.9), storey = q.y > 3.4 ? 1.0 : 0.0, r = hash2i(int2(int(cell) + int(own * 991.0), int(storey) * 7 + int(own * 77.0)));
    float pane = valley_pane(q.x - cell * 2.9, 0.85, 2.05, px.x * 0.5) * valley_pane(q.y - storey * 2.9, 1.15, 2.55, px.y * 0.5) * step(0.22, r);
    alb = mix(alb, float3(0.030, 0.034, 0.040), pane);
    float lit = step(mix(0.26, 0.38, sstep(0.75, 1.0, V.sunCol.w)), fract(r * 7.13)) * sstep(0.25, 0.85, V.sun.w + V.sunCol.w + 0.5 * fract(r * 3.1) - 0.25);
    lamp = float3(1.0, 0.52, 0.18) * (1.5 * pane * lit * (0.7 + 0.6 * fract(r * 17.0)));
  } else if (kind == 4) alb = float3(0.42, 0.27, 0.07);            // gilded
  else if (kind == 5) alb = float3(0.075, 0.052, 0.036);           // dark timber
  else alb = float3(0.25, 0.235, 0.205) * (0.70 + 0.50 * f.b + 0.12 * sstep(0.2, 0.5, abs(fract(q.y / 1.1) - 0.5) * 2.0));     // stone
  float snow = 0.6 * V.season.y * sstep(0.35, 0.7, N.y); alb = mix(alb, float3(0.62, 0.66, 0.72), snow * 0.9); alb *= 1.0 - 0.25 * V.weather.x * (1.0 - snow);
  float3 c = valley_lit(alb, N, in.lit.x, in.lit.y, V, S) + lamp;
  return float4(mix(c, in.air.rgb, in.air.a) * U.eye.w, 1.0);
}

// ------------------------------------------------------------------ on the ground
struct ValleyUnderOut { float4 pos [[position]]; float2 p; float3 sun [[flat]]; float4 size [[flat]]; float2 lit [[flat]]; };
vertex ValleyUnderOut valley_under_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device ValleyStand* T [[buffer(2)]], texture2d<float> H [[texture(0)]],
                                      texture2d<float> was [[texture(1)]], texture2d<float> now [[texture(2)]], texture2d<float> noise [[texture(3)]]) {
  ValleyStand s = T[iid]; float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0, a = float2(cos(s.at.w), sin(s.at.w)), b = float2(-a.y, a.x);
  float3 L = V.sun.xyz; L = float3(dot(L.xz, a), max(L.y, 0.16), dot(L.xz, b));          // toward the sun, as the house stands
  float tall = s.size.z + s.size.w; float2 far = -L.xz / L.y * tall, lo = min(-s.size.xy * 0.5, far - s.size.xy * 0.5) - 5.0, hi = max(s.size.xy * 0.5, far + s.size.xy * 0.5) + 5.0;
  float2 q = mix(lo, hi, k * 0.5 + 0.5), p = s.at.xz + a * q.x + b * q.y;
  float3 w = float3(p.x, valley_drawn(p, H) + 0.3, p.y), to = V.eye.xyz - w; w += to * (3.0 / length(to));
  ValleyUnderOut o; o.pos = V.viewProj * float4(w, 1.0); o.p = q; o.sun = L; o.size = s.size;
  float sunny = dot(V.sunCol.rgb, float3(0.3, 0.6, 0.1)) * max(V.sun.y, 0.05);
  o.lit = float2(valley_sunAt(valley_uv(s.at.xz), s.at.xyz, V, was, now, noise) * saturate(sunny * 4.0), sstep(0.45, 0.95, V.sun.w + V.sunCol.w)); return o;
}
fragment float4 valley_under_fs(ValleyUnderOut in [[stage_in]], constant CloudsU& U [[buffer(2)]]) {
  // the way from here to the sun, through the house: walls and the two sides of the roof
  float2 h = in.size.xy * 0.5; float3 L = in.sun; float t0 = 0.0, t1 = 99.0;
  float2 i = 1.0 / select(float2(1e-4), L.xz, abs(L.xz) > 1e-4), n = (-h - in.p) * i, f = (h - in.p) * i;
  t0 = max(t0, max(min(n.x, f.x), min(n.y, f.y))); t1 = min(t1, min(max(n.x, f.x), max(n.y, f.y)));
  float g = in.size.w / h.y, top = in.size.z + in.size.w;
  for (int s = -1; s <= 1; s += 2) { float v = L.y + g * L.z * float(s), e = top - g * in.p.y * float(s); if (v > 1e-4) t1 = min(t1, e / v); }
  float dark = sstep(0.0, 2.2, t1 - t0) * in.lit.x;
  float r = length(max(abs(in.p) - h, 0.0));
  float3 k = mix(float3(1.0), float3(0.40, 0.45, 0.58), dark) * (1.0 - 0.45 * sstep(3.5, 0.0, r));
  float spill = in.lit.y * sstep(5.0, 0.0, r) * sstep(0.0, 1.5, in.p.y - h.y + 1.0);                              // the light of its windows on the ground before it
  return float4(float3(0.060, 0.030, 0.009) * spill * U.eye.w, dot(k, float3(0.3333)));
}

// ------------------------------------------------------------------ lanterns
struct ValleyLamp { float4 at; float4 col; };                      // at: x, height, z, w 0 height over the ground, 1 over the water; col: rgb, w how far it lights
struct ValleyLampOut { float4 pos [[position]]; float2 q; float3 col [[flat]]; int part [[flat]]; };
vertex ValleyLampOut valley_lamp_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device ValleyLamp* T [[buffer(2)]], constant ValleyAir& A [[buffer(3)]],
                                    constant float4& view [[buffer(4)]], texture2d<float> H [[texture(0)]]) {
  ValleyLamp l = T[iid / 3];
  if (l.at.w > 1.5) {                                              // a lamp on a post at the river's edge: feel for the water
    float dir = l.at.w > 2.5 ? 1.0 : -1.0; float2 m = l.at.xz; l.at.x += dir * 66.0;
    for (int k = 0; k < 22; ++k) { float x = m.x + dir * (3.0 * float(k)); if (valley_lie(float2(x, m.y), 1).water < 1.0) { l.at.x = x; break; } }
    l.at.w = 1.0;
  }
  int part = int(iid % 3); float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  float base = l.at.w > 0.5 ? VALLEY_BASE - 3.0 : valley_drawn(l.at.xz, H);
  float3 w = float3(l.at.x, base + l.at.y, l.at.z), to = normalize(V.eye.xyz - w); float dist = length(V.eye.xyz - w), px = dist * view.x;
  float on = l.col.w > 0.0 ? 1.0 : 0.0; ValleyLampOut o; o.q = k; o.part = part;
  float3 side = normalize(cross(float3(0.0, 1.0, 0.0), to)), up = cross(to, side);
  if (part == 0) { float r = max(0.45, 1.9 * px); w += to * 4.0 + (side * k.x + up * k.y) * r * 2.4; on *= 1.15; }
  else if (part == 1) { w = float3(l.at.x + k.x * l.col.w, base + 0.4, l.at.z + k.y * l.col.w) + to * 3.5; on *= 0.16; }
  else {                                                           // its mirror: where the water lies between it and us, drawn out by the waves
    float d = l.at.y * length(V.eye.xz - w.xz) / max(V.eye.y - w.y, 1.0); float2 t2 = normalize(V.eye.xz - w.xz), s2 = float2(-t2.y, t2.x);
    float2 p = l.at.xz + t2 * (d + 14.0 * k.y) + s2 * k.x * max(0.9, 1.8 * px); w = float3(p.x, base + 0.3, p.y) + to * 3.5; on *= l.at.w > 0.5 ? 0.34 : 0.0;
  }
  float4 air = valley_air(w, V, A);
  o.pos = on > 0.0 ? V.viewProj * float4(w, 1.0) : float4(0.0, 0.0, -9.0, 1.0); o.col = l.col.rgb * on * (1.0 - air.a); return o;
}
fragment float4 valley_lamp_fs(ValleyLampOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]]) {
  float r = length(in.q), k = in.part == 0 ? sstep(0.46, 0.26, r) + 0.10 * pow(saturate(1.0 - r), 2.0) : in.part == 1 ? pow(saturate(1.0 - r), 1.6)
    : sstep(1.0, 0.2, abs(in.q.x)) * sstep(1.0, 0.0, abs(in.q.y)) * (0.55 + 0.45 * sin(in.q.y * 11.0 + V.eye.w * 1.3));
  return float4(in.col * k * U.eye.w, 1.0);
}

// ------------------------------------------------------------------ smoke
struct ValleySmokeOut { float4 pos [[position]]; float2 uv; float4 air; float3 light; float2 own [[flat]]; };
vertex ValleySmokeOut valley_smoke_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device ValleyStand* T [[buffer(2)]], constant ValleyAir& A [[buffer(3)]], constant float4& much [[buffer(4)]],
                                      texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]]) {
  // a ribbon of twelve steps: straight up from the chimney, then bent over by the light wind until it lies flat
  ValleyStand s = T[(iid * 7 + 3) % uint(much.y)]; float u = float(vid / 2) / 12.0, k = float(vid & 1) * 2.0 - 1.0, own = hash2i(int2(int(iid), 5));
  float3 foot = s.at.xyz + float3(cos(s.at.w), 0.0, sin(s.at.w)) * s.size.x * 0.28 + float3(0.0, s.size.z + s.size.w, 0.0);
  // (each fire is its own: some send up a tall thread, some a low one that soon lies over the roofs)
  float tall = mix(20.0, 84.0, own * own), lazy = hash2i(int2(int(iid), 11)), t = V.eye.w, turn = 0.55 * (lazy - 0.5) + 0.16 * sin(t * 0.031 + lazy * 6.0), cs = cos(turn), sn = sin(turn);
  float3 w = foot + float3(0.0, tall * (1.0 - pow(1.0 - u, mix(1.5, 2.8, lazy))), 0.0)
    + float3(0.85 * cs - 0.5 * sn, 0.0, -0.5 * cs - 0.85 * sn) * (mix(45.0, 130.0, lazy) * pow(u, mix(1.5, 2.6, own)) + (3.0 + 9.0 * u) * u * sin(u * mix(4.0, 8.0, lazy) - t * 0.23 + own * 9.0));
  float3 to = normalize(V.eye.xyz - w), side = normalize(cross(float3(0.0, 1.0, 0.0), to));
  w += (side * mix(1.0, 0.55, u) + float3(0.0, 1.0, 0.0) * sstep(0.25, 0.9, u)) * k * (1.6 + mix(16.0, 30.0, lazy) * u);
  ValleySmokeOut o; o.pos = V.viewProj * float4(w, 1.0); o.uv = float2(k, u); o.air = valley_air(w, V, A); o.own = float2(own, much.x * step(own, much.x * 1.4));
  o.light = V.sunCol.rgb * 0.14 * valley_sunAt(valley_uv(s.at.xz), s.at.xyz, V, was, now, noise) + A.up.rgb * 0.75 + float3(0.02, 0.012, 0.005) * V.sunCol.w; return o;
}
fragment float4 valley_smoke_fs(ValleySmokeOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], texture2d<float> noise [[texture(5)]]) {
  float u = in.uv.y; float n = noise.sample(valleyN, float2(in.uv.x * 0.05 + in.own.x, u * 0.42 - V.eye.w * 0.0065)).b, m = noise.sample(valleyN, float2(in.uv.x * 0.02 + in.own.x * 3.0, u * 0.18 - V.eye.w * 0.0035)).g;
  float a = sstep(1.0, 0.0, abs(in.uv.x + 0.7 * (m - 0.5)) + 0.25 * n) * sstep(0.0, 0.06, u) * pow(saturate(1.0 - u), 1.4) * (0.25 + 1.1 * n) * mix(0.17, 0.30, fract(in.own.x * 7.3)) * in.own.y;
  return float4(mix(in.light, in.air.rgb, in.air.a) * U.eye.w * a, a);
}
