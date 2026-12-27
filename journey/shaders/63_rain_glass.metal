// Rainy window: the pane. The misted glass with the soft town behind it, the tracks of drops that ran down, the part a hand or a window has
// wiped clear, and the drops: each one a small bent card of its own with the town upside down in it.

struct RainDrop { float4 a; float4 b; };      // = in Rain.swift. a: xy where on the pane, z its radius, w a number of its own; b: how it is bent, w: 0 stays, 1 comes and goes with the rain
struct RainRun { float4 a; float4 b; };       // a: how far down it is, its column, its size, where it let go; b: a number of its own, its speed, how strong (0: none), how it stretches

inline float rain_line(float x) { float i = floor(x), f = x - i; return mix(hash2i(int2(int(i), 71)), hash2i(int2(int(i) + 1, 71)), f * f * (3.0 - 2.0 * f)); }
// where across the pane a running drop is at this height
inline float rain_way(float y, constant RainRun& R) {
  return R.a.y + (rain_line(y * 5.5 + R.b.x) - 0.5) * 0.050 + (rain_line(y * 19.0 + R.b.x * 1.7) - 0.5) * 0.0075;
}

// ---- the tracks, once per picture: x how clean the glass still is there, y how wet
struct RainWOut { float4 pos [[position]]; float s; float2 k; };
constant int RAIN_STEPS = 72;
vertex RainWOut rain_track_vs(uint vid [[vertex_id]], uint i [[instance_id]], constant RainRun* runs [[buffer(0)]]) {
  constant RainRun& R = runs[i];
  RainWOut o; o.s = float(vid & 1) * 2.0 - 1.0; o.k = float2(0.0);
  if (R.b.z <= 0.0) { o.pos = float4(3.0, 3.0, 0.0, 1.0); return o; }
  float t = float(vid >> 1) / float(RAIN_STEPS), low = max(R.a.x, -0.02), y = mix(low, R.a.w, t);
  float age = (y - R.a.x) / R.b.y, w = R.a.z * mix(0.98, 0.55, saturate(age / 7.0)) * (0.86 + 0.28 * rain_line(y * 60.0 + R.b.x)) * sstep(0.0, 0.02, R.a.w - y + 0.006);
  float2 p = float2(rain_way(y, R) + o.s * (w + 0.0012), y);
  o.k = float2(1.0 - sstep(10.0, 24.0, age + 6.0 * (rain_line(y * 30.0 + R.b.x * 3.0) - 0.5)), exp(-age * 0.30));
  o.pos = float4(p.x / RAIN_WX, p.y / RAIN_WY * 2.0 - 1.0, 0.0, 1.0);
  return o;
}
fragment float2 rain_track_fs(RainWOut in [[stage_in]]) {
  float e = 1.0 - in.s * in.s;
  return float2(sstep(0.05, 0.55, e) * in.k.x, sstep(0.0, 0.8, e) * in.k.y);
}

// ---- painted once: a film of water (xy how it leans), how the pane mists up, falling rain (z), and the finest beads
fragment float4 rain_film_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc); float a = uv.x * 6.2831853, b = uv.y * 6.2831853;
  float4 q = float4(cos(a), sin(a), cos(b), sin(b));
  float f1 = fbm3(q.xyz * 1.5 + q.w * 1.3, 3), f2 = fbm3(q.xyz * 1.5 + q.w * 1.3 + 9.0, 3), m = fbm3(q.xyz * 0.9 + q.w * 1.1 + 21.0, 5);
  float r = 0.0;                          // streaks, drawn long: the tile is stretched when it is read
  for (int i = 0; i < 3; i++) {
    float2 g = uv * float2(26.0 + 14.0 * float(i), 3.0 + float(i)); int2 c = int2(floor(g)), n = int2(26 + 14 * i, 3 + i); float col = float(c.x);
    float off = hash2i(int2(c.x, 50 + i)); float y = g.y + off; int row = int(floor(y)) % n.y; float h = hash3i(int3(int(col), row, i), 77u), h2 = hash3i(int3(int(col), row, i), 78u);
    float x = fract(g.x) - 0.2 - 0.6 * h2, v = fract(y);
    if (h < 0.34) r += exp(-x * x * 420.0) * sstep(0.05, 0.40, v) * sstep(0.80, 0.42, v) * (0.5 + 0.5 * h2);
  }
  return float4(f1, f2, saturate(r), m);
}
fragment float4 rain_beads_fs(FSOut in [[stage_in]]) {       // xy: how it bends, w: a bead. A tile of 0.13 m
  float2 uv = ndcToUV(in.ndc); float4 o = float4(0.5, 0.5, 0.0, 0.0);
  for (int k = 0; k < 3; k++) {
    int n = k == 0 ? 44 : k == 1 ? 74 : 110; float2 g = uv * float(n); int2 c = int2(floor(g));
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
      int2 d = c + int2(i, j), w = int2((d.x + n) % n, (d.y + n) % n);
      float h = hash3i(int3(w, 5 + k), 21u); if (h > 0.62) continue;
      float2 at = float2(d) + float2(hash3i(int3(w, 1 + k), 22u), hash3i(int3(w, 2 + k), 23u)); float r = 0.16 + 0.26 * h * hash3i(int3(w, 3 + k), 24u);
      float2 q = (g - at) / r; float l = length(q);
      if (l < 1.0) { float a = sstep(1.0, 0.72, l); if (a > o.w) o = float4(q * 0.5 + 0.5, 0.0, a); }
    }
  }
  return o;
}

// ---- the pane
struct RainGOut { float4 pos [[position]]; float3 w; };
vertex RainGOut rain_pane_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  float2 k = float2(float(vid & 1), float(vid >> 1));
  RainGOut o; o.w = float3(mix(-RAIN_WX, RAIN_WX, k.x), k.y * RAIN_WY, 0.0);
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
// the dim room in the dark glass: the lamp behind us, the paper lamp once more, a hint of the mascot
inline float3 rain_mirror(float3 p, float3 d, constant RainU& U) {
  float3 r = float3(d.x, d.y, -d.z), c = float3(0.0);
  float f = 0.035 + 0.6 * pow(1.0 - saturate(r.z), 5.0);
  float3 q = float3(-0.62, 0.90, 2.35) - p; q -= r * dot(q, r);
  float w = length(q * float3(1.0, 1.3, 1.0)) / 0.115;
  c += float3(1.0, 0.62, 0.32) * (exp(-w * w * 1.6) * 2.4 + exp(-w * w * 0.16) * 0.16) * U.room.w;
  q = U.lamp.xyz - p; q -= r * dot(q, r); w = length(q * float3(1.0, 0.95, 1.0)) / 0.082;
  c += RAIN_LAMPC * (exp(-w * w * 1.3) * 0.9 + exp(-w * w * 0.25) * 0.10) * U.lamp.w;
  if (U.seat.w > 0.01) {
    float a = cos(U.turn.x), s = sin(U.turn.x); float3 o = p - U.seat.xyz - float3(0.0, 0.33 * U.turn.w, 0.0);
    float3 l = float3(o.x * a - o.z * s, o.y, o.x * s + o.z * a) / U.turn.w, v = float3(r.x * a - r.z * s, r.y, r.x * s + r.z * a);
    float t = max(-dot(l, v), 0.0); float3 n = abs(l + v * t) - float3(0.40, 0.25, 0.22);
    float in = sstep(0.16, -0.05, length(max(n, 0.0)) + min(max(n.x, max(n.y, n.z)), 0.0));
    c = mix(c, float3(0.72, 0.17, 0.075) * (U.sky.rgb * 0.8 + RAIN_LAMPC * U.lamp.w * 0.22 + U.room.rgb * 0.3), in * 0.9 * U.seat.w);
  }
  return c * f;
}
fragment float4 rain_pane_fs(RainGOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]], texture2d<float> soft [[texture(0)]],
                             texture2d<float> day [[texture(1)]], texture2d<float> lamp [[texture(2)]], texture2d<float> tracks [[texture(3)]], texture2d<float> film [[texture(4)]],
                             texture2d<float> beads [[texture(5)]], texture2d<float> leaf [[texture(6)]], texture2d<float> wipe [[texture(7)]], texture2d<float> half_ [[texture(8)]],
                             texture2d<float> carA [[texture(9)]], texture2d<float> carB [[texture(10)]], texture2d<float> dist [[texture(11)]], constant RainCar* cars [[buffer(5)]]) {
  float3 p = in.w, d = normalize(p - C.camPos.xyz);
  float2 g = p.xy, c = rain_tangent(d);
  float t = C.camPos.w;
  float2 track = tracks.sample(linClamp, float2(0.5 + 0.5 * g.x / RAIN_WX, 1.0 - g.y / RAIN_WY)).xy;
  float4 f0 = film.sample(rainTile, float2(g.x * 1.9, g.y * 1.1 + t * 0.018)), f1 = film.sample(rainTile, g * float2(0.62, 0.48) + 0.3);
  float4 bd = beads.sample(rainTile, g / 0.13);
  float4 rub = wipe.sample(linClamp, in.pos.xy / C.viewport.xy); float hand = max(rub.x, U.cat2.w);      // (63_rain_wipe.metal)
  // how misted it is: in broad patches, most along the frame and low down
  float edge = min(min(RAIN_WX - abs(g.x), g.y * 1.1), RAIN_WY - g.y), rim = sstep(0.34, 0.0, edge);
  float fog = U.skyHi.w * saturate(0.25 + 0.62 * sstep(0.36, 0.64, f1.w + 0.16 * rim) + 0.35 * rim);
  float clean = max(track.x * 0.72, hand), open = sstep(0.45, 1.0, hand);
  fog *= 1.0 - clean;
  float2 sway = (f0.xy - 0.5) * 0.011 * U.rain.x + float2(0.010, 0.0) * track.y * (f0.y - 0.35);
  float2 look = c + sway;
  float3 col = soft.sample(linClamp, rain_softUV(look)).rgb;
  // (someone on the roof over there: through the mist only a shape that moves)
  if (U.cat.w > 0.0 && hand < 0.99) col *= 1.0 - 0.62 * rain_catMask(look, U, 0.0045);
  // the finest beads scatter it
  float cat = 0.0;
  if (U.near.w > 0.0 && open < 1.0) { float4 k = rain_nearCat(p, normalize(d + float3(sway * 0.6, 0.0)), 0.0080, U, t); cat = k.a; col = mix(col, k.rgb, cat * 0.94); }
  float grain = bd.w * (1.0 - 0.96 * clean) * (0.45 + 0.55 * fog) * U.rain.y * (1.0 - 0.7 * cat);
  if (grain > 0.01) col = mix(col, soft.sample(linClamp, rain_softUV(look - (bd.xy - 0.5) * float2(0.30, 0.24))).rgb * 1.06, grain * 0.75);
  // the rain itself, close outside and out of focus
  float falls = film.sample(rainMist, float2(c.x * 1.3 + c.y * 0.13, c.y * 0.60 + t * 1.3), level(3.0)).z; col += rain_skyAt(0.15, U) * falls * 0.30 * U.visit.z * U.visit.z * U.rain.x * (1.0 - open);
  // milky where it is misted: it takes the light of the sky, and a little of the lamp's
  float3 L = U.lamp.xyz - p; float near = 1.0 / (dot(L, L) + 0.10);
  col = mix(col, col * 0.80 + rain_skyAt(0.05, U) * 0.17 + RAIN_LAMPC * U.lamp.w * near * 0.0048 + U.room.rgb * 0.018, fog * (0.85 - 0.40 * cat));
  // half clear: half blurred
  if (hand > 0.002) col = mix(col, half_.sample(linClamp, rain_softUV(look)).rgb, sstep(0.0, 0.55, hand));
  if (open > 0.002) {
    // wiped clear: the town itself, sharp, rain falling between us and it
    float2 q = c + (f0.xy - 0.5) * 0.0045 * U.rain.x;
    float3 clear = rain_town(q, 3.8 * (1.0 - open), day, lamp, U);
    if (cars[0].at.w + cars[1].at.w > 0.0) {
      // what drives there (its own picture), the light of its lamps on the town, and their glow in the rain
      float lod = 3.8 * (1.0 - open);
      float3 beam = rain_beams(q, rain_near(q, 0.5 + lod, dist), cars);
      if (beam.r > 0.001) { float3 a = day.sample(rainTown, rain_townUV(q), level(lod)).rgb; clear += a * a * beam; }
      for (int i = 0; i < 2; i++) {
        constant RainCar& R = cars[i]; if (R.at.w <= 0.0) continue;
        float2 k = (q - R.view.xy) / R.view.zw;
        if (all(abs(k) < 1.0)) { float2 uv = float2(k.x, -k.y) * 0.5 + 0.5; float4 s = i == 0 ? carA.sample(linClamp, uv, level(lod)) : carB.sample(linClamp, uv, level(lod)); clear = clear * (1.0 - s.a) + s.rgb; }
        clear += rain_carGlow(q, R, f0.x, dist);
      }
    }
    float far = rain_catMask(q, U, max(length(fwidth(c)), 0.0004));
    clear = mix(clear, U.amb.rgb * 0.035 + 0.0015, far);
    float fall = film.sample(rainTile, float2(c.x * 2.1 + c.y * 0.16, c.y * 1.0 + t * 2.1)).z * 0.45 + film.sample(rainTile, float2(c.x * 4.1 + c.y * 0.34 + 0.37, c.y * 1.9 + t * 3.1)).z * 0.35;
    clear += (rain_skyAt(0.1, U) * 0.16 + col * 0.30) * fall * U.rain.x * (0.45 + 0.55 * saturate(U.lights.x));
    if (U.near.w > 0.0) { float4 k = rain_nearCat(p, normalize(d + float3((f0.xy - 0.5) * 0.0045 * U.rain.x, 0.0)), max(length(fwidth(p.xy)), 0.0010) + 0.006 * (1.0 - open), U, t); clear = mix(clear, k.rgb, k.a); }
    float4 lf = leaf.sample(linClamp, rain_softUV(q)); clear = clear * (1.0 - lf.a) + lf.rgb;
    col = mix(col, clear, open);
  }
  if (rub.y > 0.004) {
    // the water that was pushed aside stands along the edge: a long low drop, which bends the view as the others do
    float2 v = float2(rub.z, -rub.w) / max(rub.y, 0.25);
    float3 b = half_.sample(linClamp, rain_softUV(c * 0.8 - v * float2(0.12, 0.09))).rgb * (0.90 - 0.34 * dot(v, v) * (0.4 + 0.6 * saturate(v.y + 0.5))) + rain_skyAt(0.25, U) * 0.34 * saturate(-v.y - 0.1);
    col = mix(col, b, sstep(0.0, 0.55, rub.y) * 0.80);
  }
  if (U.skyLo.w > 0.0 && c.y > -0.1) {     // clearing: by night the stars come out as we tilt up to them, by day it is the blue behind the rain
    float k = U.skyLo.w, day = U.clear.x, dusk = U.clear.y, night = U.clear.z, up = 1.0 - exp(-max(d.y, 0.0) * 2.6);
    float3 sky = float3(0.0014, 0.0026, 0.0070) * night + mix(float3(0.17, 0.33, 0.60), float3(0.040, 0.115, 0.34), up) * day + mix(float3(0.42, 0.27, 0.27), float3(0.045, 0.075, 0.22), up) * dusk;
    col = mix(col, sky, k * sstep(-0.05, 0.40, c.y));
    if (night > 0.02) col += (starField(d, 70.0, t, 0.2, 6.0, C.viewport.w) * 0.8 + starField(d, 170.0, t, 0.05, 1.8, C.viewport.w) * 0.7) * k * night * night * sstep(0.10, 0.5, c.y);
  }
  col += rain_mirror(p, d, U);
  return float4(col, 1.0);
}

// ---- the drops
struct RainPOut { float4 pos [[position]]; float2 q; float3 w; float4 k [[flat]]; float size [[flat]]; float tall [[flat]]; float show [[flat]]; };
vertex RainPOut rain_drop_vs(uint vid [[vertex_id]], uint i [[instance_id]], constant RainDrop* drops [[buffer(0)]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]],
                             texture2d<float> tracks [[texture(3)]], texture2d<float> wipe [[texture(7)]]) {
  RainDrop n = drops[i];
  RainPOut o; o.pos = float4(0.0, 0.0, -2.0, 1.0); o.q = float2(0.0); o.w = float3(0.0); o.k = n.b; o.size = 0.0; o.tall = 0.0; o.show = 1.0;
  float h = n.a.w, r = n.a.z, t = C.camPos.w;
  if (n.b.w < 1.5) {
    // another part of the pattern every time; a drizzle leaves many fine drops, a downpour the heavy ones
    n.a.x = fract((n.a.x / RAIN_WX) * 0.5 + 0.5 + U.visit.x) * 2.0 * RAIN_WX - RAIN_WX; n.a.y = fract(n.a.y / RAIN_WY + U.visit.y) * RAIN_WY;
    float many = r > 0.0046 ? mix(0.06, 1.0, U.visit.z) : r > 0.0026 ? mix(0.25, 1.0, U.visit.z) : r > 0.0014 ? mix(0.80, 1.0, U.visit.z) : mix(1.0, 0.70, U.visit.z);
    if (h > many * U.rain.y) return o;
    r *= mix(0.88, 1.10, U.visit.z);
  } else if (h > U.rain.y) return o;
  float4 mid = C.viewProj * float4(n.a.xy, 0.001, 1.0);
  if (mid.w < 0.01 || any(abs(mid.xy) > mid.w * 1.1)) return o;
  // decided for the whole drop: swallowed by one that ran past, wiped away, and slowly back again
  float h2 = fract(h * 57.31), clean = tracks.sample(linClamp, float2(0.5 + 0.5 * n.a.x / RAIN_WX, 1.0 - n.a.y / RAIN_WY), level(0)).x;
  if (r < 0.0011 && h2 < 0.30) clean *= 0.55;                  // (small beads stay behind in the track)
  float hand = n.b.w > 1.5 ? 0.0 : wipe.sample(linClamp, ndcToUV(mid.xy / mid.w), level(0)).x;
  if (n.b.w > 1.5) clean = 0.0;                                // (those that gather along the edge of what was wiped)
  float s = min(sstep(0.10 + 0.55 * h2 + 0.25, 0.10 + 0.55 * h2, clean), sstep(0.10 + 0.40 * h2 + 0.16, 0.10 + 0.40 * h2, hand));
  if (n.b.w > 1.5) s = 1.0;
  else if (n.b.w > 0.5) { float P = 7.0 + 16.0 * h2, u = fract(t / P + h * 91.0) * P; s *= sstep(0.0, 0.10, u) * (1.0 + 0.35 * exp(-u * 9.0)) * sstep(P, P * 0.72, u); }
  else s *= 0.93 + 0.07 * sin(t * 0.11 + h * 80.0);
  r *= s;
  float px = r / max(mid.w * C.viewport.w, 1e-6);
  if (px < 0.55) return o;
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0) * (1.10 / (1.0 - 0.06 - abs(n.b.x) - abs(n.b.y) - abs(n.b.z)));
  o.q = q; o.size = px; o.show = saturate((px - 0.55) / 0.8);
  o.w = float3(n.a.xy + q * r, 0.001);
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
// the ones that run
vertex RainPOut rain_run_vs(uint vid [[vertex_id]], uint i [[instance_id]], constant RainRun* runs [[buffer(0)]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]]) {
  constant RainRun& R = runs[i];
  RainPOut o; o.pos = float4(0.0, 0.0, -2.0, 1.0); o.q = float2(0.0); o.w = float3(0.0); o.k = float4(0.05, -0.06, 0.04, 0.0); o.size = 0.0; o.tall = 0.0; o.show = 1.0;
  if (R.b.z <= 0.0 || R.a.x < -0.03) return o;
  float2 at = float2(rain_way(R.a.x, R), R.a.x);
  float4 mid = C.viewProj * float4(at, 0.001, 1.0);
  if (mid.w < 0.01) return o;
  float r = R.a.z * R.b.z;
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1)) * float2(1.22, 1.0);
  q.y = q.y > 0.5 ? 1.30 * (1.0 + 1.7 * R.b.w) : -1.30;
  o.q = q; o.tall = R.b.w; o.size = r / (mid.w * C.viewport.w);
  float2 w = at + q * r;
  if (vid > 1) w.x += rain_way(R.a.x + q.y * r, R) - at.x;
  o.w = float3(w, 0.0015);
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
fragment float4 rain_drop_fs(RainPOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]], texture2d<float> soft [[texture(0)]], texture2d<float> day [[texture(1)]],
                             texture2d<float> lamp [[texture(2)]]) {
  float2 q = in.q;
  // no drop is round: a little lopsided, heavier below; a running one drawn out behind
  if (in.tall > 0.0 && q.y > 0.0) { q.y /= 1.0 + 1.7 * in.tall; q.x *= 1.0 + 0.16 * in.tall * q.y; }
  float l = length(q) + 1e-4; float2 u = q / l;
  float bent = 1.0 + in.k.x * (u.x * u.x - u.y * u.y) + in.k.y * 2.0 * u.x * u.y + in.k.z * u.x * (4.0 * u.x * u.x - 3.0) - 0.06 * u.y;
  float d = l * bent, aa = 0.9 / in.size;
  float a = sstep(1.0 + aa * 0.5, 1.0 - aa, d) * in.show;
  // a fat little lens: flat in the middle, steep at its edge, the whole town upside down in it
  float3 V = normalize(in.w - C.camPos.xyz); float2 c = rain_tangent(V);
  q *= bent; float steep = 0.55 + 0.45 * d * d;
  float2 look = c * 0.45 + float2(0.06, 0.005) - q * steep * float2(0.80, 0.50);
  float lod = clamp(log2(3000.0 / in.size), 0.0, 7.4);
  float past = sstep(0.30, 0.44, look.y);              // (above the painted town there is only sky)
  look.y = min(look.y, 0.44);
  float3 col = mix(rain_town(look, lod, day, lamp, U), rain_skyAt(0.4, U) * mix(1.0, 0.62, saturate(u.y * 0.5 + 0.5)), past) * 0.66 + soft.sample(linClamp, rain_softUV(look * 0.6 + c * 0.4)).rgb * 0.60;
  // tilted up to the sky: nothing but sky in it, a shade darker above and lighter below than the sky behind it
  float up = max(sstep(0.24, 0.52, c.y), U.skyLo.w);
  if (up > 0.0) { float3 back = soft.sample(linClamp, rain_softUV(float2(c.x, min(c.y, 0.42)))).rgb * (1.0 - 0.96 * U.skyLo.w); col = mix(col, back * (0.80 - 0.42 * u.y * d * d + 0.10 * q.x), up); }
  col *= 1.18 + 0.75 * U.lights.x * saturate(U.lights.z);          // (after dark a drop is what gathers the lights)
  float big = sstep(2.0, 7.0, in.size), edge = sstep(0.62, 1.0, d);
  // dark where it bends the most, except below, where the bright sky is gathered
  col *= 1.0 - edge * mix(0.24, 0.56, big) * (0.55 + 0.45 * saturate(u.y + 0.4));
  col += rain_skyAt(0.25, U) * mix(0.42, 0.10, up) * (1.0 - 0.96 * U.skyLo.w) * sstep(0.35, 0.95, d) * saturate(-u.y - 0.15) * (1.0 - 0.5 * edge);
  // the lamps of the room on its skin
  float3 L = U.lamp.xyz - in.w; float n = 1.0 / (dot(L, L) + 0.06); float2 s = q - normalize(L.xy + float2(1e-4, 0.0)) * 0.58;
  col += RAIN_LAMPC * U.lamp.w * n * (0.085 * (1.0 + 2.2 * U.visit.w) * exp(-dot(s, s) * 34.0) * big + 0.006 * edge);
  s = q - float2(0.10, 0.52); col += U.room.rgb * U.room.w * 0.9 * exp(-dot(s, s) * 60.0) * big;
  // the sun caught in every one of them
  if (U.sun.w > 0.0) { float2 e = look - U.sunDir.xy; float r = dot(e, e); col += U.sun.rgb * float3(1.0, 0.80, 0.55) * U.sun.w * (4.5 * exp(-r * 120.0) + 0.55 * exp(-r * 12.0)) * mix(0.55, 1.0, big); }

  return float4(col * a, a);
}

// ------------------------------------------------------------------ steam from the mug
struct RainSOut { float4 pos [[position]]; float2 uv; float3 w; };
vertex RainSOut rain_steam_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant float4& mug [[buffer(3)]]) {
  float2 k = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1));
  float3 base = mug.xyz, to = normalize(float3(C.camPos.x - base.x, 0.0, C.camPos.z - base.z)), right = float3(to.z, 0.0, -to.x);
  RainSOut o; o.w = base + right * k.x * 0.085 + float3(0.0, k.y * 0.25, 0.0);
  o.pos = C.viewProj * float4(o.w, 1.0); o.uv = k;
  return o;
}
fragment float4 rain_steam_fs(RainSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainU& U [[buffer(2)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  float t = C.camPos.w, y = in.uv.y;
  float2 ndc = float2(in.pos.x / C.viewport.x * 2.0 - 1.0, 1.0 - in.pos.y / C.viewport.y * 2.0), air = stir_wind(desk_uv(ndc, D), flow);
  // it rises in a few soft threads that sway, curl and spread, and is gone long before the edge of its card
  float x = in.uv.x - (vnoise(float2(y * 1.6 - t * 0.22, 3.0)) - 0.5) * 0.95 * y - clamp(air.x, -1.2, 1.2) * 0.5 * y;
  float2 q = float2(x * 2.1, y * 2.3 - t * 0.30);
  float w = vnoise(q * 1.2 + float2(7.0, t * 0.06)), n = fbmN(q * float2(1.5, 0.9) + float2(w * 1.9, 0.0), 3);
  float wide = 0.20 + 0.36 * y, body = exp(-x * x / (wide * wide)), a = sstep(0.40, 0.80, n) * body * sstep(0.0, 0.10, y) * pow(saturate(1.0 - y), 1.4) * sstep(1.0, 0.72, abs(in.uv.x));
  float3 L = U.lamp.xyz - in.w;
  float3 c = RAIN_LAMPC * U.lamp.w * 0.060 / (dot(L, L) + 0.10) + U.sky.rgb * 0.40 + U.room.rgb * 0.30 + U.sun.rgb * U.sun.w * 0.35;
  return float4(c * a * 0.60, 0.0);
}
