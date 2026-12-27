// The fireworks between the years (Fireworks.swift). Every star is a ribbon along its own way through the air, as long as what glows behind it.
struct fire_Shell { float4 at, from, one, two, air, look; };      // the same as FireworkShell
struct fire_Smoke { float4 at, light, more; };
struct fire_Scene { float4 wind, flip; };

inline float4 fire_place(float3 p, constant Cam& C, constant fire_Scene& S) {
  if (S.flip.x < 0.0) p.y = 2.0 * S.flip.y - p.y;
  // drawn as much smaller as it is nearer, which looks the same, and lies before the end of the picture's depth
  float4 c = C.viewProj * float4(C.camPos.xyz + (p - C.camPos.xyz) * S.wind.w, 1.0);
  c.z = c.w * 0.99995;
  return c;
}
inline float fire_px(float4 c, constant Cam& C, constant fire_Scene& S) { return C.viewport.z * C.viewport.y * 0.5 * S.wind.w / max(c.w, 1e-3); }   // pixels a metre has there

// which way star i of the shell is thrown, and how fast compared with the others
inline float3 fire_way(int i, constant fire_Shell& F) {
  int id = int(F.look.y * 10.0);
  float n = F.look.x, h = hash2i(int2(i, id + 3)), g = hash2i(int2(i, id + 5)), a = hash2i(int2(id, 7)) * 6.2831853;
  float3 d;
  if (F.look.w > 1.5) {                                            // a palm: a few thick ones, up and out
    float w = (float(i) + 0.35 * h) / n * 6.2831853 + a, up = 0.15 + 0.75 * hash2i(int2(i, id + 9));
    d = normalize(float3(cos(w), up, sin(w))) * (0.80 + 0.25 * g);
  } else if (F.look.w > 0.5) {                                     // a ring, tilted
    float w = (float(i) + 0.5 * h) / n * 6.2831853, tilt = 0.5 + 0.7 * hash2i(int2(id, 8));
    float3 q = float3(cos(w), sin(w) * cos(tilt), sin(w) * sin(tilt));
    d = float3(q.x * cos(a * 0.25) - q.y * sin(a * 0.25), q.x * sin(a * 0.25) + q.y * cos(a * 0.25), q.z) * (0.95 + 0.09 * g);
  } else {                                                         // all round, evenly, as they were packed
    float y = 1.0 - 2.0 * (float(i) + 0.5) / n, r = sqrt(max(0.0, 1.0 - y * y)), w = float(i) * 2.3999632 + a;
    d = float3(cos(w) * r, y, sin(w) * r) + 0.10 * (float3(h, g, hash2i(int2(i, id + 11))) - 0.5);
    float c = cos(a), s = sin(a);
    d.xy = float2(d.x * c - d.y * s, d.x * s + d.y * c);
    d *= F.air.w > 0.3 ? 0.80 + 0.25 * sqrt(g) : 0.94 + 0.10 * g;      // (those with long trails are packed less evenly)
  }
  return d;
}
// where it is t seconds after the shell opened: the air stops it, then it sinks and goes with the wind
inline float3 fire_star(float3 way, float t, constant fire_Shell& F, constant fire_Scene& S) {
  float k = F.air.x, gone = 1.0 - exp(-k * t), late = t - gone / k;
  return F.at.xyz + way * (F.two.w * gone) + S.wind.xyz * late - float3(0.0, F.air.y * late, 0.0);
}
inline float3 fire_rocket(float t, constant fire_Shell& F) {       // t from -(its time) to 0
  float u = saturate(1.0 + t / F.from.w), h = 1.0 - (1.0 - u) * (1.0 - u);
  float3 p = mix(F.from.xyz, F.at.xyz, float3(u, h, u));
  p.x += 0.9 * sin(u * 9.0 + F.look.y) * u * (1.0 - u);
  return p;
}

// q: across it, and past its round head; trail: when this part of it was left (s after opening), how long ago, how long embers glow, which one it is
struct fire_SOut { float4 pos [[position]]; float2 q; float3 col; float2 ndc; float4 trail; };
constant int FIRE_STEPS = 13;
vertex fire_SOut fire_spark_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]],
                               constant fire_Shell& F [[buffer(20)]], constant fire_Scene& S [[buffer(21)]]) {
  fire_SOut o;
  o.pos = float4(9.0, 9.0, 9.0, 1.0); o.q = float2(0.0); o.col = float3(0.0); o.ndc = float2(0.0); o.trail = float4(0.0);
  int i = int(iid), j = max(int(vid >> 1) - 1, 0);                 // (the first pair is the round end before the head)
  bool cap = vid < 2;
  float side = float(vid & 1) * 2.0 - 1.0, u = float(j) / float(FIRE_STEPS), age = F.at.w;
  bool up = age < 0.0;
  float glow = up ? 0.30 : F.air.w, back = glow * 2.4;             // how far behind it there is still something to see (s)
  float t = age - back * u * u, dt = 0.012 + 0.03 * glow;           // (denser near its head)
  float h = hash2i(int2(i, int(F.look.y * 10.0) + 13));
  float3 way = up ? float3(0.0) : fire_way(i, F), drift = S.wind.xyz * 0.9 - float3(0.0, 1.6, 0.0);
  float3 p, q;
  if (up) {
    float lo = -F.from.w;
    p = fire_rocket(max(t, lo), F) + drift * (age - t); q = fire_rocket(max(t - dt, lo), F) + drift * (age - t + dt);
  } else {
    float a = max(t, 0.0), b = max(t - dt, 0.0);
    p = fire_star(way, a, F, S) + drift * (age - a); q = fire_star(way, b, F, S) + drift * (age - b);
    if (t <= 0.0) q = p - way;
  }
  float4 c = fire_place(p, C, S), e = fire_place(q, C, S);
  if (c.w < 0.1 || e.w < 0.1) return o;
  float2 half_ = C.viewport.xy * 0.5, a = c.xy / c.w * half_, T = a - e.xy / e.w * half_;
  float len = length(T);
  T = len > 1e-4 ? T / len : float2(0.0, 1.0);
  float2 N = float2(-T.y, T.x);
  // how it burns: it lights at once, holds its colour, turns to the second one, goes out; each at its own moment
  float life = F.air.z * (0.84 + 0.22 * h), t0 = max(t, 0.0);
  float burns = up ? 0.20 * sstep(0.0, 0.25, 1.0 + t / F.from.w) * (1.0 - 0.75 * sstep(-0.5, 0.0, t)) : (1.0 - sstep(life * 0.86, life, t0)) * (0.45 + 0.55 * exp(-t0 * 1.1)) * (t < 0.0 ? 0.0 : 1.0);
  bool long_ = up || glow > 0.3;
  float cool = long_ ? 0.42 + 1.5 * exp(-(age - t) / 0.035) : exp(-(age - t) / glow);       // (how the embers of a long trail go out, each for itself: fire_spark)
  float3 star = mix(F.one.rgb, F.two.rgb, up ? 0.0 : sstep(0.42, 0.60, t0 / life));
  float3 coal = mix(float3(1.0, 0.50, 0.16), float3(1.0, 0.22, 0.045), sstep(0.2, 1.7, (age - t) / glow));
  float3 ember = mix(star, coal, up ? 1.0 : (long_ ? 0.72 * sstep(0.0, 0.30, u) : 0.0));      // what is left hanging is glowing charcoal
  // white-hot at the first moment
  float hot = up ? 0.0 : exp(-t0 * 7.0);
  star = mix(ember, float3(1.0, 0.90, 0.78), 0.65 * hot);
  float inner = up ? 1.0 : 0.16 + 0.84 * sstep(0.02, 0.30, t0);            // (they all start from one point: there it would be too much)
  float px = fire_px(c, C, S), wide = max(F.look.z * px * (up ? 0.8 : 1.0) * (long_ ? mix(1.0, 1.9, sqrt(u)) : mix(1.15, 0.40, u)), 1e-3), least = S.flip.w;
  float thin = min(1.0, wide / least), w = max(wide, least);
  o.col = star * (burns * cool * inner * thin * F.one.w * S.flip.z * (up ? 3.4 : 2.0 + 2.8 * h * h));
  a += N * side * w * 2.2 + T * (cap ? 2.2 * w : 0.0);
  o.pos = float4(a / half_ * c.w, c.z, c.w);
  o.ndc = a / half_;
  o.q = float2(side * 2.2, cap ? 2.2 : 0.0);
  o.trail = float4(up ? t + 20.0 : t0, age - t, long_ ? glow : 0.0, float(i) * 7.31 + F.look.y);
  return o;
}
inline float3 fire_spark(fire_SOut in) {
  float round_ = exp(-dot(in.q, in.q));
  // (at the edge of a very thin piece the values may run beyond its ends)
  in.col = max(in.col, 0.0); in.trail.y = max(in.trail.y, 0.0);
  if (in.trail.z <= 0.0) return in.col * round_;
  // a trail is made of embers. They hang where they were left and go out one by one, the big ones last
  float2 at = float2(in.trail.x * 46.0, in.q.x * 0.9 + in.trail.w * 5.0);
  float fine = sstep(1.1, 0.35, fwidth(at.x));                     // (where they are too close together to be told apart: the mean of them)
  float n = mix(0.5, vnoise(at) * 0.65 + vnoise(at * float2(2.3, 1.9) + 31.0) * 0.35, fine), old = in.trail.y / in.trail.z;
  float glow = exp(-old / (0.22 + 1.9 * n * n)) * mix(1.0, 0.25 + 3.0 * n * n, fine * sstep(0.0, 0.10, old));
  return in.col * (round_ * glow);
}

// ---- the light round one: a white moment as it opens, then a soft glow in the air, as wide as itself
vertex fire_SOut fire_glow_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant fire_Shell& F [[buffer(20)]], constant fire_Scene& S [[buffer(21)]]) {
  fire_SOut o;
  float2 q = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  float age = F.at.w, late = age - (1.0 - exp(-F.air.x * age)) / F.air.x;
  float4 c = fire_place(F.at.xyz + S.wind.xyz * late - float3(0.0, F.air.y * late, 0.0), C, S);
  float r = F.two.w * 1.9 * fire_px(c, C, S);
  float2 half_ = C.viewport.xy * 0.5, a = c.xy / c.w * half_ + q * r;
  o.pos = float4(a / half_ * c.w, c.z, c.w);
  o.ndc = a / half_;
  o.q = q;
  float body = (1.0 - sstep(F.air.z * 0.6, F.air.z, age)) * exp(-age * 0.8);
  o.col = (mix(F.one.rgb, float3(1.0, 0.86, 0.70), exp(-age / 0.10)) * (0.075 * body + 0.10 * exp(-age / 0.09))) * F.one.w * S.flip.z;
  return o;
}
inline float3 fire_glow(fire_SOut in) {
  float r = dot(in.q, in.q);
  return in.col * (exp(-r * 5.0) + 2.0 * exp(-r * 60.0)) * sstep(1.0, 0.6, r);
}

// ---- smoke: four soft puffs where each shell was, that spread and drift; seen only by the light of the next ones
struct fire_MOut { float4 pos [[position]]; float2 q; float3 col; float2 ndc; float2 tex; };
vertex fire_MOut fire_smoke_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant fire_Smoke* M [[buffer(20)]],
                               constant fire_Scene& S [[buffer(21)]]) {
  fire_Smoke m = M[iid >> 2];
  fire_MOut o;
  int k = int(iid & 3);
  float2 q = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  float z = m.light.w, age = m.at.w, seed = fract(m.more.x * 0.137) * 90.0 + float(k) * 17.0;
  float a = float(k) * 1.571 + seed, out = 1.0 - exp(-age * 1.3);
  float3 p = m.at.xyz + float3(cos(a), sin(a) * 0.8, 0.0) * (34.0 * z * out);
  float4 c = fire_place(p, C, S);
  float r = (22.0 + 30.0 * out + 3.0 * age) * z * fire_px(c, C, S);
  float2 half_ = C.viewport.xy * 0.5, at = c.xy / c.w * half_ + q * r;
  o.pos = float4(at / half_ * c.w, c.z, c.w);
  o.ndc = at / half_;
  o.q = q; o.tex = q * 1.3 + seed;
  o.col = m.light.rgb * (0.050 * sstep(0.1, 1.2, age) * exp(-age / 4.5) * S.flip.z);
  return o;
}
inline float3 fire_smoke(fire_MOut in) {
  float r = dot(in.q, in.q);
  if (r > 1.0) return float3(0.0);
  float n = vnoise(in.tex * 1.7) * 0.55 + vnoise(in.tex * 4.1 + 9.0) * 0.30 + vnoise(in.tex * 9.3 + 3.0) * 0.15;
  return in.col * (sstep(1.0, 0.1, r) * sstep(0.25, 0.75, n));
}

// ------------------------------------------------------------------ nothing before them (the picture of the northern lights, the shore's mirror)
fragment float4 fire_spark_fs(fire_SOut in [[stage_in]]) { return float4(fire_spark(in), 0.0); }
fragment float4 fire_glow_fs(fire_SOut in [[stage_in]]) { return float4(fire_glow(in), 0.0); }
fragment float4 fire_smoke_fs(fire_MOut in [[stage_in]]) { return float4(fire_smoke(in), 0.0); }

// ------------------------------------------------------------------ over Aurora Lake: behind its painted hills and woods
inline float fire_lakeSees(float2 ndc, constant Cam& C, texture2d<float> stuff) {
  float3 d = viewRay(ndc, C);
  float el = asin(clamp(d.y, -1.0, 1.0));
  if (el <= 0.0) return 0.0;
  return el < AURORA_TALL.y ? 1.0 - stuff.sample(auroraSoft, aurora_landUV(atan2(d.x, -d.z), el), level(0.0)).a : 1.0;
}
fragment float4 fire_sparkLake_fs(fire_SOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> stuff [[texture(2)]]) {
  return float4(fire_spark(in) * fire_lakeSees(in.ndc, C, stuff), 0.0);
}
fragment float4 fire_glowLake_fs(fire_SOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> stuff [[texture(2)]]) {
  return float4(fire_glow(in) * fire_lakeSees(in.ndc, C, stuff), 0.0);
}
fragment float4 fire_smokeLake_fs(fire_MOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> stuff [[texture(2)]]) {
  return float4(fire_smoke(in) * fire_lakeSees(in.ndc, C, stuff), 0.0);
}

// ------------------------------------------------------------------ over the village beyond the meadow: behind its hills and woods
inline float fire_meadowSees(float2 ndc, constant Cam& C, texture2d<float> LA) {
  float3 d = viewRay(ndc, C);
  float el = asin(clamp(d.y, -1.0, 1.0)), az = atan2(d.x, -d.z);
  if (el >= MEADOW_EL1) return 1.0;
  float2 at = float2((az + MEADOW_AZ) / (2.0 * MEADOW_AZ), 1.0 - (el - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0));
  return 1.0 - LA.sample(meadowLandS, at, level(max(0.0, log2(C.viewport.w * 8192.0 / (2.0 * MEADOW_AZ))))).a;
}
fragment float4 fire_sparkMeadow_fs(fire_SOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> LA [[texture(4)]]) {
  return float4(fire_spark(in) * fire_meadowSees(in.ndc, C, LA), 0.0);
}
fragment float4 fire_glowMeadow_fs(fire_SOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> LA [[texture(4)]]) {
  return float4(fire_glow(in) * fire_meadowSees(in.ndc, C, LA), 0.0);
}
fragment float4 fire_smokeMeadow_fs(fire_MOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> LA [[texture(4)]]) {
  return float4(fire_smoke(in) * fire_meadowSees(in.ndc, C, LA), 0.0);
}
