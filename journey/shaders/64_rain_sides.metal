// Rainy window: the room beside it, for whoever has more screens (RainSides.swift). First its light, traced once like the window seat's (61);
// then the plaster and the things: teak, clay, brass, leaves, oiled cotton, wool.

struct SidesU { float4 sway, time; };      // = in RainSides.swift. sway: how far the pothos (xy) and the fern (zw) are blown aside; time: x seconds

constant float SIDES_WALL = -2.3, SIDES_BENCH = -0.50, SIDES_BENCHDEEP = 0.46;
constant float3 SIDES_ROOMLAMP = float3(-0.2, 0.9, 2.4);          // the lamp in the room behind us
// The light maps, two layers of 448 x 400: rows 0 to 335 a wall (0 the left one, 1 the right), below them the bench and the seat.
constant float SIDES_ROWS = 336.0 / 400.0;
constant float4 SIDES_LEFT = float4(0.46, 2.90, 1.30, 2.40);      // along the wall from, how far; its height from, down how far
constant float4 SIDES_RIGHT = float4(0.95, 0.65, 0.90, 0.90);

// ------------------------------------------------------------------ the light, traced once
// (c.w = 9: the box round the next c.x things, which are skipped if the ray misses it)
inline float sides_hit(float3 o, float3 d, float self, float far, constant RainPrim* P, int n, int ray, thread float3& col) {
  float best = far;
  for (int i = 0; i < n; i++) {
    if (P[i].c.w > 8.0) { if (rain_hitBox(o - P[i].a.xyz, d + 1e-6, P[i].b.xyz) >= best) i += int(P[i].c.x); continue; }
    if (P[i].b.w > 99.0 && (i + ray) % (o.x < 0.0 ? 2 : 3) != 0) continue;    // (leaves let light by, and a fern is mostly air)
    if (self > 0.0 && abs(P[i].b.w - self) < 0.1) continue;
    float t = rain_hitPrim(o, d, P[i]);
    if (t > 1.5e-4 && t < best) { best = t; col = P[i].c.rgb; }               // (nearer: we stand in it, at a rounded corner)
  }
  return best;
}
inline bool sides_free(float3 o, float3 q, float self, constant RainPrim* P, int n, int ray) { float3 c, d = q - o; float l = length(d); return sides_hit(o, d / l, self, l - 0.004, P, n, ray, c) >= l - 0.0041; }
// what falls on a small surface. x the paper lamp, y the window, z the dim room; w: to the left the lamp of the room, to the right the low sun
inline float4 sides_gather(float3 p, float3 N, float self, constant RainPrim* P, int n, int fine, float turn, constant RainBake& B) {
  float3 T = normalize(cross(abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), N)), U = cross(N, T), o = p + N * 0.0014, col;
  bool left = p.x < -1.2; float4 sum = float4(0.0); int many = B.n.y;
  // the window: points all over it (much of what it gives comes back from the walls once more: hence more to the left)
  int wide = 6 + 5 * fine, small = 3 + 4 * fine;
  for (int i = 0; i < wide; i++) {
    float3 q = float3((fract(float(i) * 0.7548777 + 0.31 + turn) * 2.0 - 1.0) * 0.93, 0.05 + 1.35 * (float(i) + 0.5) / float(wide), 0.0), d = q - o; float d2 = dot(d, d), l = sqrt(d2); d /= l;
    float k = saturate(dot(N, d)) * saturate(-d.z); if (k <= 0.0) continue;
    if (sides_free(o, q, self, P, n, i)) sum.y += k / d2 * (d.y > 0.0 ? 0.80 + 0.35 * d.y : max(0.80 + 1.6 * d.y, 0.22));
  }
  sum.y *= 2.53 / (3.14159 * float(wide)) * (left ? 12.0 : 1.0);
  // the paper lamp
  float3 foot = B.lamp.xyz - float3(0.0, B.shade.w, 0.0);
  for (int i = 0; i < small; i++) {
    float u = (float(i) + 0.5) / float(small), a = float(i) * 2.399963 + turn * 6.2832, r = mix(B.shade.x, B.shade.y, u);
    float3 q = foot + float3(cos(a) * r, u * B.shade.z, sin(a) * r), d = q - o; float d2 = dot(d, d), k = saturate(dot(N, d * rsqrt(d2))) * saturate(dot(-d * rsqrt(d2), float3(cos(a), 0.2, sin(a))));
    if (k > 0.0 && sides_free(o, q, self, P, n, i)) sum.x += k / (d2 + 0.002) * 6.2832 * r * B.shade.z / float(small);
  }
  sum.x *= left ? 5.0 : 1.0;
  // the lamp behind us, a soft ball of light
  for (int i = 0; i < small; i++) {
    float a = float(i) * 2.399963 + turn * 6.2832, z = (float(i) + 0.5) * 2.0 / float(small) - 1.0, r = sqrt(1.0 - z * z);
    float3 q = SIDES_ROOMLAMP + float3(cos(a) * r, z, sin(a) * r) * 0.12, d = q - o; float d2 = dot(d, d), k = saturate(dot(N, d * rsqrt(d2)));
    if (k <= 0.0 || !sides_free(o, q, self, P, n, i)) continue;
    if (left) sum.w += k * 0.60 * min(pow(5.3 / d2, 1.6), 2.0) / float(small); else sum.z += k * 0.60 / float(small);
  }
  // the low sun, not quite a point
  if (!left) for (int i = 0; i < 12; i++) {
    float a = float(i) * 2.399963, r = sqrt((float(i) + 0.5) / 12.0) * 0.030; float3 d = normalize(B.sun.xyz + float3(cos(a) * r, sin(a) * r, 0.0));
    float k = saturate(dot(N, d)); if (k <= 0.0) continue;
    float t = -o.z / d.z; float3 h = o + d * t; if (abs(h.x) > RAIN_WX || h.y < 0.0 || h.y > RAIN_WY) continue;
    if (sides_free(o, h, self, P, n, i)) sum.w += k / 12.0;
  }
  // all round: the dim room, darker into its depth, and what comes back from the things nearby
  float deep = left ? mix(1.10, 0.62, sstep(0.7, 3.1, p.z)) : 1.0;
  for (int i = 0; i < many; i++) {
    float u = (float(i) + 0.5) / float(many), a = 6.2831853 * (rain_radical(uint(i)) + turn), r = sqrt(u), w = 1.0 / float(many);
    float3 d = normalize(T * (cos(a) * r) + U * (sin(a) * r) + N * sqrt(1.0 - u));
    float wall = left && d.x < 0.0 ? (SIDES_WALL - o.x) / d.x : 1e9, t = sides_hit(o, d, self, min(wall, 60.0), P, n, i, col);
    if (t < 59.0) {
      float g = t >= wall ? 0.45 : dot(col, float3(0.6, 0.3, 0.1)); float3 h = o + d * t, v = float3(clamp(h.x, -0.8, 0.8), 0.6, 0.0) - h;
      sum.z += w * g * 0.24 * deep; sum.y += w * g * 0.32 / (1.0 + dot(v, v) * 2.0);
    } else sum.z += w * 0.50 * deep;
  }
  return sum;
}
kernel void sides_light_corners(const device RainV* V [[buffer(0)]], device half4* out [[buffer(1)]], constant RainPrim* P [[buffer(2)]], constant RainBake& B [[buffer(3)]],
                                constant uint3& from [[buffer(9)]], uint at [[thread_position_in_grid]]) {
  uint id = at + from.x;
  out[id] = half4(sides_gather(V[id].pos.xyz, normalize(V[id].nrm.xyz), V[id].nrm.w, P, B.n.x, 1, 0.0, B));
}
kernel void sides_light_map(texture2d_array<float, access::write> out [[texture(0)]], constant RainPrim* P [[buffer(2)]], constant RainBake& B [[buffer(3)]],
                            constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy; float u = (float(id.x) + 0.5) / 448.0, v = (float(id.y) + 0.5) / 336.0, w = (float(id.y) - 335.5) / 64.0; bool top = id.y >= 336;
  float turn = fract(52.9829 * fract(0.06711 * float(id.x) + 0.00584 * float(id.y)));          // (the rays of neighbours differ, or soft shadows show steps)
  float4 l;
  if (from.z == 0) {
    float z = SIDES_LEFT.x + SIDES_LEFT.y * u;
    l = top ? sides_gather(float3(SIDES_WALL + SIDES_BENCHDEEP * w, SIDES_BENCH, z), float3(0, 1, 0), -1.0, P, B.n.x, 2, turn, B)
            : sides_gather(float3(SIDES_WALL, SIDES_LEFT.z - SIDES_LEFT.w * v, z), float3(1, 0, 0), -1.0, P, B.n.x, 2, turn, B);
  } else {
    float x = SIDES_RIGHT.x + SIDES_RIGHT.y * u;
    if (top) {          // the seat is the main screen's: here only how much of its light these things leave it
      float3 p = float3(x, 0.0, RAIN_DEEP + 0.20 * w); float4 a = sides_gather(p, float3(0, 1, 0), -1.0, P, B.n.x, 2, turn, B), b = sides_gather(p, float3(0, 1, 0), -1.0, P, B.n.z, 2, turn, B);
      l = a / max(b, 1e-4);
    } else l = sides_gather(float3(x, SIDES_RIGHT.z - SIDES_RIGHT.w * v, RAIN_DEEP), float3(0, 0, 1), -1.0, P, B.n.x, 2, turn, B);
  }
  out.write(l, id, from.z);
}
// (four looks each: that evens out what neighbours have traced differently)
inline float4 sides_even(float2 at, float low, float high, uint layer, texture2d_array<float> map) {
  const float2 e = float2(0.75 / 448.0, 0.75 / 400.0); float4 s = float4(0.0);
  for (int i = 0; i < 4; i++) { float2 q = at + e * (float2(i & 1, i >> 1) * 2.0 - 1.0); s += map.sample(linClamp, float2(q.x, clamp(q.y, low, high)), layer); }
  return s * 0.25;
}
inline float4 sides_onWall(float along, float down, uint layer, texture2d_array<float> map) { return sides_even(float2(along, down * SIDES_ROWS), 0.5 / 400.0, 335.5 / 400.0, layer, map); }
inline float4 sides_onTop(float along, float out, uint layer, texture2d_array<float> map) { return sides_even(float2(along, mix(336.0, 400.0, out) / 400.0), 336.5 / 400.0, 399.5 / 400.0, layer, map); }

// ------------------------------------------------------------------ drawn
// Water still drips from the coat and from the umbrella: where it falls from, and how it goes (x 0…1 a drop gathers, y how far it has fallen,
// z seconds since it struck the bench). It takes 5 to 9 seconds each time.
constant float3 SIDES_DRIP[2] = { float3(-2.202, -0.058, 2.402), float3(-2.248, -0.323, 2.210) };
inline float3 sides_drip(int k, float t) {
  float P = k == 0 ? 8.7 : 5.9, u = fract(t / P + 0.37 * float(k)) * P, high = SIDES_DRIP[k].y - SIDES_BENCH, all = sqrt(2.0 * high / 9.81), f = u - (P - 1.0);
  return float3(sstep(P * 0.25, P - 1.0, u), f > 0.0 ? min(4.905 * f * f, high) : 0.0, f > all ? f - all : (f > 0.0 ? 99.0 : u + 1.0 - all));
}
struct SidesOut { float4 pos [[position]]; float3 w; float3 n; float4 uv; float4 light; float mat [[flat]]; float id [[flat]]; };
vertex SidesOut sides_vs(const device RainV* V [[buffer(0)]], const device half4* light [[buffer(3)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant SidesU& S [[buffer(4)]]) {
  RainV v = V[vid]; SidesOut o; float3 p = v.pos.xyz;
  if (v.pos.w == 6.0 || v.pos.w == 7.0) {        // plants: the draught, and whoever stirs the air
    float l = v.uv.z, t = S.time.x, k = v.uv.w * 6.0; bool left = p.x < 0.0;
    float2 s = (left ? S.sway.xy : S.sway.zw) + float2(sin(t * 0.63 + p.y * 2.0) + 0.6 * sin(t * 1.07 + k), 0.7 * sin(t * 0.81 + k)) * 0.0045;
    float3 across = left ? float3(0, 0, -1) : float3(1, 0, 0), toUs = left ? float3(1, 0, 0) : float3(0, 0, 1);
    p += across * (s.x * l) + toUs * ((s.y * 0.7 + abs(s.x) * 0.3) * l) + float3(0.0, 1.0, 0.0) * (dot(s, s) * 1.2 * l);
  }
  if (v.pos.w == 18.0) {                         // a drop: it swells, lets go, and is gone
    int k = int(v.uv.w + 0.5); float3 a = SIDES_DRIP[k], g = sides_drip(k, S.time.x), d = p - a; float s = g.y > 0.0 ? 0.8 : 0.2 + 0.6 * g.x;
    d.y *= 1.0 + (g.y > 0.0 ? 0.35 : 0.5 * g.x) * (d.y > 0.0 ? 1.6 : 0.4);
    p = a + d * (g.z < 1.0 && g.y > 0.0 ? 0.0 : s) - float3(0.0, g.y, 0.0);
  }
  o.w = p; o.n = v.nrm.xyz; o.uv = v.uv; o.light = float4(light[vid]); o.mat = v.pos.w; o.id = v.nrm.w; o.pos = C.viewProj * float4(p, 1.0);
  return o;
}
// the four lights of this hour. rain: how the water on the pane lets the daylight through just now
inline float3 sides_light(float4 l, float3 p, float rain, constant RainU& U) {
  float3 s = RAIN_LAMPC * (U.lamp.w * 1.55 * l.x) + U.sky.rgb * (l.y * rain) + U.room.rgb * (1.7 * l.z);
  if (p.x < -1.2) s += U.room.rgb * float3(1.06, 1.0, 0.90) * (1.7 * l.w * mix(0.24, 1.75, U.lamp.w));
  else s += (U.sky.rgb * (U.sunDir.z * 1.7) + U.sun.rgb * U.sun.w) * l.w;
  return s + float3(1.0, 0.58, 0.28) * (U.visit.w * U.lamp.w * 0.030 * (0.3 + 0.7 * l.z));
}
// daylight that has come through running water: broad soft bands, slowly sinking
inline float sides_rain(float3 p, float t, constant RainU& U) {
  float2 q = p.x < -1.2 ? p.zy : p.xy; float a = vnoise(float2(q.x * 3.1 + q.y * 0.4, q.y * 1.3 + t * 0.11)) + vnoise(float2(q.x * 6.7 - q.y * 0.5 + 9.0, q.y * 2.1 + t * 0.19)) - 1.0;
  return 1.0 + 0.16 * a * min(U.rain.x, 1.0);
}
fragment float4 sides_wall_fs(SidesOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]], texture2d_array<float> map [[texture(0)]], texture2d<float> teak [[texture(1)]], texture2d<float> plaster [[texture(2)]]) {
  float3 p = in.w, N = normalize(in.n); float4 l = in.light; float3 alb;
  bool left = p.x < -1.2; float2 k = float2(0.0);
  if (in.mat > 16.5) { float4 t = teak.sample(rainTile, in.uv.xy / float2(2.4, 0.72)); alb = t.rgb * t.rgb; }
  else {               // plaster, limewashed many times: the trowel's long soft waves, and the brush
    float2 q = abs(N.x) > 0.6 ? p.zy : abs(N.y) > 0.6 ? p.xz : p.xy;
    float4 t = plaster.sample(rainTile, q / 0.8), b = plaster.sample(rainTile, float2(q.x * 0.31 + q.y * 0.12, q.y * 0.33 - q.x * 0.10) + 0.37);
    alb = float3(0.52, 0.44, 0.345) * (0.80 + 0.40 * t.z);
    // (the right one stands beside the main screen's: just as patchy)
    alb = mix(alb, float3(0.34, 0.30, 0.25), left ? sstep(0.50, 0.80, b.z) * 0.30 : sstep(0.52, 0.72, vnoise(q * 5.0 + 3.0) * 0.6 + t.z * 0.5) * 0.35);
    k = (t.xy - 0.5) * 0.55; if (left) k += (b.xy - 0.5) * 0.30;
  }
  if (left && N.x > 0.95 && p.x < SIDES_WALL + 0.01) l = sides_onWall((p.z - SIDES_LEFT.x) / SIDES_LEFT.y, (SIDES_LEFT.z - p.y) / SIDES_LEFT.w, 0, map);
  if (!left && N.z > 0.90 && p.z < RAIN_DEEP + 0.01) l = mix(l, sides_onWall((p.x - SIDES_RIGHT.x) / SIDES_RIGHT.y, (SIDES_RIGHT.z - p.y) / SIDES_RIGHT.w, 1, map), sstep(1.60, 1.52, p.x) * sstep(0.89, 0.80, p.y) * sstep(0.90, 0.9995, N.z));
  // its relief: every light seen a little more or less than by a smooth wall
  float3 bend = abs(N.x) > 0.6 ? float3(0, k.y, k.x) : abs(N.y) > 0.6 ? float3(k.x, 0, k.y) : float3(k, 0);
  float3 toWin = normalize(float3(clamp(p.x + 0.25, -0.8, 0.8), 0.55, 0.0) - p), toRoom = normalize(SIDES_ROOMLAMP - p);
  l.xy *= max(1.0 + dot(bend, toWin) * 1.2, 0.2); l.zw *= max(1.0 + dot(bend, toRoom), 0.2);
  float3 light = sides_light(l, p, left ? sides_rain(p, C.camPos.w, U) : 1.0, U);
  if (!left && N.x < -0.5) { float a = max(p.z, 0.0) / 0.20; light *= mix(1.0, 0.80 + 0.50 * exp(-a * a), U.sunDir.z); }
  return float4(alb * light, 1.0);
}

// what a polished thing sees: the walls, the darker wood below, the window, the lamps
inline float3 sides_around(float3 p, float3 r, float rough, constant RainU& U, texture2d<float> soft, float3 eye) {
  float3 s = U.room.rgb * mix(float3(0.20, 0.12, 0.07), float3(0.62, 0.52, 0.41), sstep(-0.35, 0.10 + rough, r.y)) * (0.75 + 0.35 * r.z);
  if (r.z < -0.01) {
    float t = -p.z / r.z, b = 0.02 + rough * 0.55 * t; float2 h = p.xy + r.xy * t;
    float in = sstep(-b, b, RAIN_WX - abs(h.x)) * sstep(-b, b, h.y - 0.05) * sstep(-b, b, RAIN_WY - h.y);
    if (p.z > RAIN_DEEP) { float x = p.x + r.x * (RAIN_DEEP - p.z) / r.z; in *= sstep(-b, b, RAIN_WX - abs(x)); }          // (past the thick wall)
    if (in > 0.0) s = mix(s, soft.sample(linClamp, rain_softUV(rain_tangent(normalize(float3(h, 0.0) - eye)))).rgb * 1.15, in);
  }
  float3 a = normalize(SIDES_ROOMLAMP - p), b = normalize(U.lamp.xyz - p); float e = 2.0 / (rough * rough * rough * rough + 0.002);
  s += U.room.rgb * float3(1.1, 1.0, 0.85) * (U.lamp.w * (0.6 + 0.020 * e) * exp((dot(r, a) - 1.0) * e));
  s += RAIN_LAMPC * (U.lamp.w * (p.x < -1.2 ? 0.0 : 1.0) * (0.3 + 0.010 * e) * exp((dot(r, b) - 1.0) * e));
  return s;
}
inline float3 sides_books(float h) {
  return h < 11.5 ? float3(0.185, 0.055, 0.040) : h < 12.5 ? float3(0.075, 0.105, 0.075) : h < 13.5 ? float3(0.060, 0.085, 0.120) : h < 14.5 ? float3(0.33, 0.20, 0.075)
       : h < 15.5 ? float3(0.34, 0.285, 0.205) : h < 16.5 ? float3(0.105, 0.055, 0.065) : h < 17.5 ? float3(0.085, 0.125, 0.125) : float3(0.24, 0.105, 0.050);
}
fragment float4 sides_fs(SidesOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]],
                         texture2d_array<float> map [[texture(0)]], texture2d<float> teak [[texture(1)]], texture2d<float> plaster [[texture(2)]], texture2d<float> soft [[texture(3)]]) {
  float3 p = in.w, V = normalize(C.camPos.xyz - p), N = normalize(in.n), alb = float3(0.3); int m = int(in.mat + 0.5);
  float4 l = in.light; float2 uv = in.uv.xy; float hollow = in.uv.z, own = in.uv.w, ao = 1.0 - hollow, rough = 0.45, gloss = 0.0, thin = 0.0;
  bool left = p.x < -1.2; float3 metal = float3(0.0);
  if (m == 0) {                    // teak, oiled
    float2 q = uv; if (in.id > 49.0) q *= float2(1.7, 1.0);
    float4 t = teak.sample(rainTile, q / float2(2.4, 0.72));
    alb = t.rgb * t.rgb; rough = 0.60 - 0.30 * t.a; gloss = 0.8;
    if (N.y > 0.95 && in.id > 29.5 && in.id < 30.5) {
      // two small puddles, and the rings when a drop strikes them
      for (int k = 0; k < 2; k++) {
        float2 d = p.xz - SIDES_DRIP[k].xz; float r = length(d); if (r > 0.10) continue;
        float w = sstep(0.004, -0.004, r - (k == 0 ? 0.030 : 0.038) * (0.75 + 0.5 * vnoise(d * 45.0 + 7.0 * float(k)))), age = sides_drip(k, C.camPos.w).z, x = r - 0.055 * age;
        alb *= 1.0 - 0.55 * w; rough = mix(rough, 0.08, w); gloss = mix(gloss, 3.6, w);
        if (age < 2.0) N = normalize(N + float3(d.x, 0.0, d.y) / max(r, 1e-3) * (w * 0.30 * exp(-age * 2.4) * sin(x * 900.0) * exp(-x * x * 9000.0)));
      }
      l = sides_onTop((p.z - SIDES_LEFT.x) / SIDES_LEFT.y, (p.x - SIDES_WALL) / SIDES_BENCHDEEP, 0, map);
    }
  } else if (m == 2) {             // book cloth
    float h = in.id; alb = sides_books(h);
    float weave = 0.90 + 0.10 * sin(uv.x * 5200.0) * sin(uv.y * 5200.0) * sstep(0.0006, 0.0002, length(fwidth(uv)));
    alb *= weave * (0.88 + 0.14 * vnoise3(p * 85.0 + h * 7.0) + 0.12 * vnoise3(p * 520.0)); rough = 0.55; gloss = 0.35;
    alb = mix(alb, alb * 1.35 + 0.015, sstep(0.50, 0.85, vnoise3(p * 24.0 + h)) * 0.25);          // (faded here and there)
    if (uv.x > 5.0) {              // pressed gold lines across the back
      float y = uv.y, w = fwidth(y), g = max(max(sstep(0.010 + w, 0.004, abs(y - 0.12)), sstep(0.006 + w, 0.002, abs(y - 0.145))), max(sstep(0.010 + w, 0.004, abs(y - 0.86)), sstep(0.006 + w, 0.002, abs(y - 0.835))));
      if (fract(h * 0.37) > 0.5) g = max(g, max(sstep(0.006 + w, 0.002, abs(y - 0.64)), sstep(0.006 + w, 0.002, abs(y - 0.76))));
      alb = mix(alb, float3(0.52, 0.35, 0.15), g * 0.7); rough = mix(rough, 0.32, g);
    }
  } else if (m == 3) {             // the edges of pages
    alb = float3(0.52, 0.445, 0.33) * (0.80 + 0.20 * vnoise(float2(uv.y * 1500.0, uv.x * 6.0)) * sstep(0.0030, 0.0006, fwidth(uv.y)));
  } else if (m == 4) {             // burnt clay: rings from the wheel, clouds from the fire, a pale bloom of salts where water has come through
    float a = uv.x * 20.0, y = uv.y; float c = vnoise3(p * 17.0 + 3.0) * 0.65 + vnoise3(p * 43.0) * 0.35, f = vnoise3(p * 190.0), ring = vnoise(float2(y * 420.0, 0.5 + 0.15 * sin(a)));
    alb = mix(float3(0.265, 0.095, 0.050), float3(0.400, 0.185, 0.100), c) * (0.86 + 0.22 * f);
    alb = mix(alb, float3(0.085, 0.050, 0.038), sstep(0.60, 0.80, vnoise3(p * 11.0 + 11.0)) * 0.55);
    alb = mix(alb, float3(0.46, 0.36, 0.28), sstep(0.58, 0.85, vnoise3(p * float3(23.0, 31.0, 23.0) + 5.0)) * 0.28);
    N = normalize(N + float3(0.0, (ring - 0.5) * 0.16, 0.0) + (vnoise3(p * 260.0) - 0.5) * 0.10); rough = 0.62; gloss = 0.35;
  } else if (m == 5) {             // old brass: rubbed bright on its bulges, brown in its hollows
    float worn = vnoise3(p * 60.0) * 0.55 + vnoise3(p * 210.0) * 0.45, dark = sstep(0.42, 0.75, vnoise3(p * 27.0 + 4.0)) * 0.45;
    N = normalize(N + float3(0.0, (vnoise(float2(uv.y * 900.0, 2.0)) - 0.5) * 0.05, 0.0)); rough = 0.24 + 0.14 * worn + 0.12 * dark;
    metal = mix(float3(0.80, 0.50, 0.185), float3(0.42, 0.235, 0.100), saturate(dark + 0.35 * worn)); alb = float3(0.10, 0.057, 0.021);
  } else if (m == 6) {             // leaves
    if (dot(N, V) < 0.0) N = -N;
    float x = uv.x, y = uv.y, rib = exp(-x * x * 420.0);
    if (own < 1.5) {               // a pothos: thick, waxy, splashed with yellow along its side veins
      float s = vnoise(float2(abs(x) * 5.0 + own * 40.0, (y - abs(x) * 0.42) * 15.0 + own * 90.0 + (x < 0.0 ? 37.0 : 0.0))) * 0.7 + vnoise(float2(x * 9.0 + own * 11.0, y * 9.0)) * 0.3;
      alb = mix(float3(0.040, 0.092, 0.028), float3(0.088, 0.150, 0.040), own); alb = mix(alb, float3(0.300, 0.325, 0.085), sstep(0.64, 0.80, s) * (0.25 + 0.55 * fract(own * 7.3)));
      alb = mix(alb, float3(0.22, 0.28, 0.10), rib * 0.55); rough = 0.34; gloss = 1.5; thin = 0.25;
      float vein = sin((y - abs(x) * 0.42) * 46.0); N = normalize(N + float3(0.0, vein * 0.035, 0.0));
    } else { alb = mix(float3(0.048, 0.094, 0.028), float3(0.110, 0.160, 0.046), own - 2.0); alb = mix(alb, alb * 1.4, rib * 0.5); rough = 0.50; gloss = 0.45; thin = 0.35; }
    ao = 1.0;
  } else if (m == 7) { alb = left ? float3(0.150, 0.200, 0.065) : float3(0.130, 0.105, 0.045); rough = 0.5; gloss = 0.4; ao = 1.0; }
  else if (m == 8) {               // oiled cotton
    float c = vnoise3(p * 38.0) * 0.6 + vnoise3(p * 95.0) * 0.4; float3 g = float3(vnoise3(p * 70.0 + 3.0), vnoise3(p * 70.0 + 17.0), vnoise3(p * 70.0 + 29.0)) - 0.5;
    alb = float3(0.520, 0.300, 0.034) * (0.92 + 0.14 * c); N = normalize(N + g * 0.12); rough = 0.42; gloss = 1.1;
    if (own > 0.5) alb *= 0.96;
  } else if (m == 9) {             // the umbrella's cloth
    alb = float3(0.030, 0.062, 0.052) * (0.85 + 0.3 * vnoise3(p * 130.0)); rough = 0.50; gloss = 0.7;
  } else if (m == 10) {            // cane, horn
    alb = mix(float3(0.300, 0.150, 0.060), float3(0.150, 0.070, 0.030), vnoise3(p * float3(60.0, 40.0, 60.0))); rough = 0.32; gloss = 1.0;
  } else if (m == 11) {            // wool, woven: broad stripes, a twill in it, down on its edge
    float x = uv.x / 0.205, a = abs(x), w = fwidth(x) + 0.004;
    float oat = sstep(0.045 + w, 0.045 - w, abs(a - 0.60)) + sstep(0.012 + w, 0.012 - w, abs(a - 0.72)) + sstep(0.012 + w, 0.012 - w, abs(a - 0.48)), red = sstep(0.075 + w, 0.075 - w, a);
    alb = mix(float3(0.076, 0.105, 0.128), float3(0.400, 0.325, 0.220), saturate(oat)); alb = mix(alb, float3(0.240, 0.072, 0.045), red);
    float2 q = uv * 330.0; float fine = sstep(1.1, 0.35, max(fwidth(q.x), fwidth(q.y))), tw = 0.5 + 0.5 * sin((q.x + q.y) * 3.14159), fuzz = vnoise(uv * 700.0) * 0.5 + vnoise(uv * 230.0) * 0.5;
    alb *= 0.80 + 0.40 * fuzz; ao *= 1.0 - 0.28 * fine * tw; alb *= 1.0 + 0.7 * pow(1.0 - saturate(dot(N, V)), 2.5);
  } else if (m == 12) { alb = float3(0.040, 0.026, 0.017) * (0.5 + vnoise3(p * 420.0)); }
  else if (m == 13) {              // old paper, set back in its frame
    float2 e = float2(0.0525, 0.0725) - abs(uv); float d = min(e.x, e.y), f = vnoise(uv * 260.0) * 0.5 + vnoise(uv * 60.0) * 0.5;
    alb = float3(0.420, 0.345, 0.235) * (0.88 + 0.20 * f); alb = mix(alb, float3(0.30, 0.20, 0.11), 0.45 * exp(-max(d, 0.0) / 0.012));
    ao = mix(0.42, 1.0, sstep(0.0, uv.y > 0.0 && e.y < e.x ? 0.013 : 0.007, d));
  } else if (m == 14) {            // the pressed fern: brown, still a little green
    if (dot(N, V) < 0.0) N = -N;
    alb = mix(float3(0.120, 0.085, 0.036), float3(0.105, 0.110, 0.042), own) * (0.80 + 0.40 * vnoise(p.xy * 900.0)); alb = mix(alb, alb * 0.65, exp(-uv.x * uv.x * 60.0) * 0.8);
  } else if (m == 15) { alb = float3(0.300, 0.215, 0.120) * (0.62 + 0.38 * sstep(-0.4, 0.6, sin(uv.x * 2600.0 + uv.y * 6.2832))); }
  else if (m == 18) { rough = 0.08; gloss = 2.0; ao = 1.0; }
  else if (m == 16) { alb = float3(0.260, 0.155, 0.035); ao = max(ao, 0.30); }
  float3 light = sides_light(l, p, 1.0, U) * ao;
  float3 col = alb * light;
  // leaves let through what falls on their other side
  if (thin > 0.0) col += alb * float3(1.25, 1.35, 0.55) * (U.sky.rgb * (left ? 0.10 : 0.22) + U.room.rgb * 0.32) * thin;
  float3 r = reflect(-V, N); float nv = saturate(dot(N, V));
  if (m == 18) col = sides_around(p, refract(-V, N, 0.75), 0.05, U, soft, C.camPos.xyz) * 0.9;          // the room, upside down
  if (dot(metal, metal) > 0.0) col += sides_around(p, r, rough, U, soft, C.camPos.xyz) * (metal + (1.0 - metal) * pow(1.0 - nv, 5.0)) * (0.55 + 0.95 * saturate(l.z * 2.2)) * ao;
  else if (gloss > 0.0) col += sides_around(p, r, rough, U, soft, C.camPos.xyz) * (gloss * (1.0 - rough * 0.8) * (0.04 + 0.60 * pow(1.0 - nv, 5.0))) * saturate(l.z * 2.4) * ao;
  return float4(col, 1.0);
}

// ---- the shadow of the right-hand things on the seat, which the main screen's shaders paint
struct SidesShade { float4 pos [[position]]; float2 uv; };
vertex SidesShade sides_shade_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  float2 q = float2(vid & 1, vid >> 1); SidesShade o; o.uv = q;
  o.pos = C.viewProj * float4(SIDES_RIGHT.x + 0.045 + (SIDES_RIGHT.y - 0.045) * q.x, 0.0004, RAIN_DEEP + (0.199 - 0.012) * q.y, 1.0);
  return o;
}
fragment float4 sides_shade_fs(SidesShade in [[stage_in]], constant RainU& U [[buffer(2)]], texture2d_array<float> map [[texture(0)]]) {
  float along = (0.045 + (SIDES_RIGHT.y - 0.045) * in.uv.x) / SIDES_RIGHT.y; float4 s = saturate(sides_onTop(along, in.uv.y * 0.94, 1, map));
  float sky = dot(U.sky.rgb, float3(0.33)) * 0.4, room = dot(U.room.rgb, float3(0.33)) * 0.8, lamp = U.lamp.w * 0.05, k = (s.y * sky + s.z * room + s.x * lamp) / (sky + room + lamp);
  return float4(float3(mix(1.0, k, sstep(1.0, 0.85, in.uv.x) * sstep(0.0, 0.06, in.uv.x))), 1.0);
}
