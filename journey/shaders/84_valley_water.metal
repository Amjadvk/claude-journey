// Water in the air and on the way down: waterfalls from the hanging valleys, their spray, and the morning mist over river and lake.
//   valley_fall_cs     the way down the cliff, straight down as we see it (once)
//   valley_fall_*      the falling water; valley_spray_* the breath of mist at its foot and over its ledges
//   valley_mist_*      low banks of mist along the river, in sheets, so that tree tops and roofs stand out of them

constant int VALLEY_FALL = 80;                                     // points on the way, 9 m apart (mirrored in ValleyWater.swift)
struct ValleyBrook { float4 lip, way; };                           // x, z, how wide (m), a number of its own; how far it falls, its ledges (m from the lip)
kernel void valley_fall_cs(texture2d<float> H [[texture(0)]], constant ValleyBrook* brook [[buffer(0)]], device float4* O [[buffer(1)]], uint f [[thread_position_in_grid]]) {
  // water in the air knows only one way, down; so each step comes a little nearer to us and never goes to the side
  float2 p = brook[f].lip.xy, d = -normalize(p); float y = valley_drawn(p, H), vy = 0.0; const float e = 14.0;
  for (int i = 0; i < VALLEY_FALL; ++i) {
    float slope = max((valley_drawn(p - d * e, H) - valley_drawn(p + d * e, H)) / (2.0 * e), 0.0);
    O[f * uint(VALLEY_FALL) + uint(i)] = float4(p.x, y, p.y, slope);
    float h = 9.0 / sqrt(1.0 + slope * slope), dt = h / 9.0; p += d * h; float ground = valley_drawn(p, H); vy -= 9.8 * dt;
    float air = y + vy * dt; if (air < ground) { vy = max((ground - y) / dt, -14.0); y = min(ground, y); } else y = air;      // (it leaps where the rock falls away faster than it does)
  }
}
// x how far it has fallen since the lip or the last ledge (m), y how close to a ledge (1 on it), z which drop this is
inline float3 valley_ledge(float s, constant ValleyBrook& b) {
  float3 l = float3(s, 0.0, 0.0);
  for (int i = 1; i < 4; ++i) if (b.way[i] > 0.0) { float o = s - b.way[i]; if (o > 0.0) { l.x = o; l.z = float(i); } o /= o > 0.0 ? 34.0 : 9.0; l.y = max(l.y, exp(-o * o)); }
  return l;
}
// lit as the cliff beside it is
inline float3 valley_whiteWater(float3 p, float white, constant ValleyU& V, constant ValleyAir& A, texture2d<float> facing, texture2d<float> was, texture2d<float> now, texture2d<float> noise) {
  float2 uv = valley_uv(p.xz); float4 f = facing.sample(valleyS, uv, level(2.0)); float3 N; N.xz = f.xy * 2.0 - 1.0; N.y = sqrt(saturate(1.0 - dot(N.xz, N.xz)));
  return valley_lit(float3(0.93, 0.98, 1.0) * white, normalize(N + float3(0.0, 0.25, 0.0)), valley_sunAt(uv, p, V, was, now, noise), f.z, V, A);
}
struct ValleyFallOut { float4 pos [[position]]; float2 at; float4 air; float3 lit; float2 much; uint id [[flat]]; };      // at: m to the side, m down; much: how much water (m), how much there is of it at all
vertex ValleyFallOut valley_fall_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device float4* P [[buffer(2)]], constant ValleyAir& A [[buffer(3)]], constant ValleyBrook* brook [[buffer(4)]],
                                    texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]], texture2d<float> facing [[texture(3)]]) {
  int i = int(vid / 2); float k = float(vid & 1) * 2.0 - 1.0; float3 c = P[iid * uint(VALLEY_FALL) + uint(i)].xyz, to = normalize(V.eye.xyz - c), side = normalize(cross(float3(0.0, 1.0, 0.0), to));
  float s = float(i) * 9.0, much = brook[iid].lip.z * (1.0 + 0.7 * V.weather.x), x = k * much * 3.2;
  float3 w = c + side * x + to * 22.0;                             // (clear of the rock, whose triangles are coarse)
  ValleyFallOut o; o.pos = V.viewProj * float4(w, 1.0); o.at = float2(x, s); o.air = valley_air(w, V, A); o.lit = valley_whiteWater(c, 0.46, V, A, facing, was, now, noise);
  float l = brook[iid].way.x; o.much = float2(much, sstep(0.0, 30.0, s) * sstep(l, l * 0.62, s)); o.id = iid; return o;
}
fragment float4 valley_fall_fs(ValleyFallOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyBrook* brook [[buffer(6)]], texture2d<float> noise [[texture(5)]]) {
  if (in.much.y <= 0.0) return float4(0.0);
  constant ValleyBrook& b = brook[in.id]; float much = in.much.x, x = in.at.x / much, s = in.at.y, t = V.eye.w, own = b.lip.w;
  // strands, each straight down from where it left the rock, thinner and softer the further it has fallen: one or two at the lip,
  // more of them after every ledge, and none strikes a ledge at quite the same height as its neighbour
  float body = 0.0; int o = int(own * 97.0);
  for (int i = 0; i < 4; ++i) {
    float3 l = valley_ledge(s + 26.0 * (hash2i(int2(o + i, 91)) - 0.5), b); float fell = saturate(l.x / 230.0), spread = 0.30 + 0.26 * l.z; int2 k = int2(o + i * 7, int(l.z) + 3);
    float h = hash2i(k), g = hash2i(k + int2(0, 40)), much_ = i == 0 ? 1.0 : sstep(0.30, 0.75, g + 0.10 * l.z) * 0.75; if (much_ <= 0.0) continue;
    float at = (i == 0 ? (h - 0.5) * 0.9 : (h * 2.0 - 1.0) * 2.1) * spread + 0.16 * (noise.sample(valleyN, float2(own + float(i) * 0.23, s / 700.0)).b - 0.5), wide = (i == 0 ? 0.26 : 0.13 + 0.10 * g) * (1.0 + 0.8 * fell + 0.5 * l.y);
    // the water comes in pulses that fall with it, slower than the eye expects, as everything so large and far away does
    float2 q = float2(own * 3.0 + float(i) * 0.31 + x * 0.05, s / 300.0 - t * 0.066); float pulse = noise.sample(valleyN, q).g, fine = noise.sample(valleyN, q * float2(1.9, 2.7) + 0.37).b;
    float d = (x - at) / wide; body += exp(-d * d) * much_ * (0.16 + 1.15 * sstep(0.25, 0.80, 0.55 * pulse + 0.45 * fine)) * mix(1.0, 0.45, fell);
  }
  // spray hangs beside it and drifts a little with the wind; where it strikes a ledge it is white and spreads
  float3 l = valley_ledge(s, b); float fell = saturate(l.x / 230.0), drift = noise.sample(valleyN, float2(own + x * 0.05, s / 420.0 - t * 0.010)).r;
  float veil = exp(-pow((x - 0.35 * fell) / (0.55 + 0.95 * fell + 0.6 * l.y), 2.0) * 1.4) * (0.02 + 0.26 * fell * drift * (1.0 - l.y) + 0.20 * l.y * drift);
  float cover = saturate(1.0 - exp(-1.5 * body) + veil) * in.much.y * sstep(3.2, 2.2, abs(x)), wet = 0.30 * exp(-x * x * 0.55) * in.much.y * (1.0 - in.air.a);
  float3 c = mix(in.lit * (0.86 + 0.24 * l.y), in.air.rgb, in.air.a) * U.eye.w;
  return float4(c * cover, 1.0 - (1.0 - cover) * (1.0 - wet));      // (beside and behind it the rock is dark with wet)
}

struct ValleySprayOut { float4 pos [[position]]; float2 q; float3 col; float2 own [[flat]]; };
vertex ValleySprayOut valley_spray_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device float4* P [[buffer(2)]], constant ValleyAir& A [[buffer(3)]], constant ValleyBrook* brook [[buffer(4)]],
                                      texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]], texture2d<float> facing [[texture(3)]]) {
  ValleySprayOut o; o.pos = float4(2.0, 2.0, 2.0, 1.0); o.q = 0.0; o.col = 0.0; o.own = 0.0;
  // three breaths at the foot, one over each ledge
  uint f = iid / 6; int n = int(iid % 6); constant ValleyBrook& b = brook[f]; float s = n < 3 ? b.way.x * 0.90 : b.way[n - 2]; if (s <= 0.0 || (n < 3 && f == 2)) return o;      // (the thinnest is blown away before it reaches the ground)
  float own = hash2i(int2(int(iid), 31)), t = V.eye.w, much = b.lip.z * (1.0 + 0.7 * V.weather.x), size = much * (n < 3 ? 4.6 : 2.4) * (0.8 + 0.4 * own);
  // it rises and drifts off slowly, and is gone before it is anywhere
  float age = fract(t * 0.017 + own + float(n) / 3.0), breath = sin(age * 3.14159265); float3 c = P[f * uint(VALLEY_FALL) + uint(s / 9.0)].xyz, lit = valley_whiteWater(c, 0.42, V, A, facing, was, now, noise);
  float3 to = normalize(V.eye.xyz - c), side = normalize(cross(float3(0.0, 1.0, 0.0), to)), up = cross(to, side); c += side * size * (0.55 * age + 0.5 * (own - 0.5)) + float3(0.0, size * (0.05 + 0.55 * age), 0.0);
  float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0; float3 w = c + (side * k.x * 1.35 + up * k.y * 0.85) * size * (0.75 + 0.5 * age) + to * 40.0;
  float4 air = valley_air(w, V, A); o.pos = V.viewProj * float4(w, 1.0); o.q = k; o.own = float2(own, breath * (n < 3 ? 0.40 : 0.24)); o.col = mix(lit, air.rgb, air.a); return o;
}
fragment float4 valley_spray_fs(ValleySprayOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], texture2d<float> noise [[texture(5)]]) {
  float r = dot(in.q, in.q), n = noise.sample(valleyN, in.q * 0.10 + in.own.x * 7.0 + float2(0.0, V.eye.w * 0.0040)).b;
  float a = pow(saturate(1.0 - r), 1.5) * (0.45 + 1.1 * n) * in.own.y;
  return float4(in.col * U.eye.w * a, a);
}

// ------------------------------------------------------------------ morning mist
// It lies in low soft banks: one field says how high the mist stands at each place, and six sheets one above the other cut through it.
constant float VALLEY_MIST = 11.0;                                 // from sheet to sheet (m)
struct ValleyMistOut { float4 pos [[position]]; float3 p; float4 air; float high [[flat]]; };
vertex ValleyMistOut valley_mist_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], constant ValleyAir& A [[buffer(3)]]) {
  // a strip that follows the river up to the end of the lake
  float d = 700.0 + 7400.0 * pow(float(vid / 2) / 48.0, 1.6), x = valley_river(d) + (float(vid & 1) * 2.0 - 1.0) * (520.0 + 520.0 * sstep(3200.0, 4600.0, d));
  float high = VALLEY_MIST * (float(iid) + 0.5);
  float3 w = float3(x, VALLEY_BASE + high, -d); ValleyMistOut o; o.pos = V.viewProj * float4(w, 1.0); o.p = w; o.air = valley_air(w, V, A); o.high = high; return o;
}
// how high the mist stands (m). We look along the valley at a low angle, which presses everything together in depth: so its heaps
// are laid out three times as deep as they are wide, or they would look like scratches
inline float valley_mistTop(float2 p, float near, float t, texture2d<float> noise) {
  float2 q = float2(p.x, p.y - 0.9 * t);
  float bank = noise.sample(valleyN, q / float2(1700.0, 5600.0) + 0.21, level(0.0)).r, heap = noise.sample(valleyN, q / float2(1500.0, 4300.0) + float2(t * 0.00012, 0.0), level(1.0)).g, puff = noise.sample(valleyN, q / float2(2300.0, 6100.0) + float2(0.4, t * 0.0002), level(2.0)).b;
  return near * (10.0 + 74.0 * sstep(0.24, 0.80, 0.50 * bank + 0.34 * heap + 0.16 * puff)) - 9.0;
}
fragment float4 valley_mist_fs(ValleyMistOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]], constant Desk& D [[buffer(13)]],
                               texture2d<float> was [[texture(2)]], texture2d<float> now [[texture(3)]], texture2d<float> noise [[texture(5)]], texture2d<float> H [[texture(7)]], texture2d<float> flow [[texture(13)]]) {
  float2 p = in.p.xz; float d = -p.y, t = V.eye.w, x = p.x - valley_river(d), lake = sstep(1.25, 0.5, length(float2((x - 60.0) / 640.0, (d - 4700.0) / 1500.0)));
  float near = sstep(460.0, 40.0, abs(x) * mix(1.0, 0.45, lake)) * mix(0.72, 1.0, lake) * sstep(720.0, 1500.0, d) * sstep(8000.0, 6300.0, d);
  if (near < 0.02) return float4(0.0);                             // (never any beyond: most of the sheet)
  float top = valley_mistTop(p, near, t, noise) * (0.45 + 0.55 * V.day.y), a = sstep(-4.0, 30.0, top - in.high);
  if (a < 0.004) return float4(0.0);
  float3 v = normalize(in.p - V.eye.xyz); a *= sstep(0.0, 9.0, in.p.y - valley_ground(p, H));             // no hard line where it meets the ground
  a = 1.0 - exp(-a * V.day.y * 0.0042 * VALLEY_MIST / max(abs(v.y), 0.075));
  // a movement of the pointer or a window parts it
  if (D.info.z > 0.5) { float4 c = V.viewProj * float4(in.p, 1.0); float2 g = stir_wind(desk_uv(c.xy / c.w, D), flow); a *= 1.0 - 0.75 * sstep(0.01, 0.20, length(g)); }
  // the heaps are paler on top, and on the side the light comes from
  float2 to = normalize(V.sun.xz + 1e-5); float turned = clamp((top - valley_mistTop(p + to * 110.0, near, t, noise) * (0.45 + 0.55 * V.day.y)) / 16.0, -1.0, 1.0), up = saturate(in.high / max(top, 12.0));
  float lit = valley_sunAt(valley_uv(p), in.p, V, was, now, noise), ahead = pow(saturate(dot(v, V.sun.xyz) * 0.5 + 0.5), 5.0);
  float3 c = V.sunCol.rgb * mix(lit, 1.0, 0.5 * V.sunCol.w) * (0.045 + 0.13 * ahead) * (1.0 + 0.5 * turned) + S.up.rgb * (mix(0.36, 0.66, up) * (1.0 + 0.22 * turned));
  return float4(mix(c, in.air.rgb, in.air.a) * U.eye.w * a, a);
}
