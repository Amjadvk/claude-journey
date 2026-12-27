// Clawper — snow and icicles on your windows (SettleSnow.swift).
//
// A body of snow is one rectangle: its fragments look up how high the snow lies there and take their distance to its surface.
// From that they know how it bulges toward you, and with it which way the snow faces: a soft round body, not a flat strip.

struct SettleDrift {
  float4 at;     // xy where its origin is (a cap: the window's top left corner; a piece: its middle), zw cosine and sine of its turn
  float4 box;    // x0 x1 y0 y1 of its rectangle, from the left end of its row of heights and the edge it lay on
  float4 data;   // first height, how many, points between them, how wide
  float4 look;   // x its place in the endless pattern, y 0 a cap 1 a piece, z how worn a piece is
  float4 more;   // x y whether it has the round ends of a window's corners, zw where a piece's middle is
};
struct SettleBit { float4 at; float4 look; };   // xy where, z radius, w kind; cosine, sine, seed, how much of it
struct SettleIce { float4 at; float4 look; };   // xy root (or middle, once it falls), z length, w half width; seed, cosine, sine, 1 hanging 2 falling

// ------------------------------------------------------------------ a cap, or a piece of one
struct SettleSnowOut { float4 pos [[position]]; float2 q; uint id [[flat]]; float2 lean [[flat]]; };
vertex SettleSnowOut settle_snow_vs(const device SettleDrift* S [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                    constant SettleFrame& F [[buffer(1)]]) {
  const device SettleDrift& s = S[iid];
  SettleSnowOut o;
  o.q = float2((vid & 1) ? s.box.y : s.box.x, (vid & 2) ? s.box.w : s.box.z);
  o.id = iid;
  o.lean = float2(vnoise(float2(s.look.x * 0.7, 61.0)), vnoise(float2((s.look.x + s.data.w) * 0.7, 67.0))) - 0.5;
  float2 p = o.q - s.more.zw * s.look.y;
  p = float2(p.x * s.at.z - p.y * s.at.w, p.x * s.at.w + p.y * s.at.z) + s.at.xy;
  o.pos = settle_clip(float3(p, 0.0), F);
  return o;
}
// the height at x (points from the left end), smooth, and its slope
inline float2 settle_snow_high(float x, const device float* H, float4 data) {
  float u = clamp(x / data.z, 0.0, data.y - 1.001);
  int i = int(u), n = int(data.y) - 1; float f = u - float(i);
  const device float* h = H + int(data.x);
  float a = h[max(i - 1, 0)], b = h[i], c = h[min(i + 1, n)], d = h[min(i + 2, n)];
  float m = (c - a) * 0.5, k = (d - b) * 0.5, e = c - b, f2 = f * f, f3 = f2 * f;
  return float2(b + m * f + (3.0 * e - 2.0 * m - k) * f2 + (m + k - 2.0 * e) * f3,
                (m + 2.0 * (3.0 * e - 2.0 * m - k) * f + 3.0 * (m + k - 2.0 * e) * f2) / data.z);
}
// Round the corner of a window: snow lies on its shoulder and bulges a little over the side. `x` from that end.
inline float settle_snow_shoulder(float x, float y, float high) {
  float f = saturate(high / 12.0);
  float y0 = mix(-13.0, -5.0, f);
  float2 r = float2(16.5 + 3.6 * f * f, y > y0 ? high - y0 : 4.0 + 7.0 * f);
  float2 q = float2(x - 16.0, y - y0) / r;
  float e = length(q);
  return (1.0 - e) / max(length(q / r) / max(e, 0.05), 0.01);
}
// How a broken piece is torn there: how far its left and right end are eaten in, and its underside. (Once for a pixel, not once more for
// each side of its slope: a drag breaks forty pieces at a time.)
inline float3 settle_snow_torn(float2 p, const device SettleDrift& s, float2 lean) {
  float worn = s.look.z;
  float2 rough = float2(vnoise(float2(p.y * 0.26, s.look.x + 31.0)), vnoise(float2(p.y * 0.26, s.look.x + s.data.w + 41.0))) - 0.5;
  return float3(rough * (3.0 + 5.0 * worn) + lean * (p.y - 4.0) * 1.7, (2.0 + 5.0 * vnoise(float2((p.x + s.look.x) * 0.11, 47.0))) * worn);
}
// vnoise with its slope: value, along x, along y (one look instead of three, for whatever needs to know which way it faces)
inline float3 settle_snow_noise(float2 p) {
  float2 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f), w = 6.0 * f * (1.0 - f);
  int2 n = int2(i);
  float a = hash2i(n), b = hash2i(n + int2(1, 0)) - a, c = hash2i(n + int2(0, 1)) - a, d = hash2i(n + int2(1, 1)) - a - b - c;
  return float3(a + b * u.x + c * u.y + d * u.x * u.y, w * (float2(b, c) + d * u.yx));
}
// It is made of flakes, nowhere quite even: how much more or less there is at p, and how that changes along x and y.
inline float3 settle_snow_loose(float2 p, const device SettleDrift& s) {
  float2 q = float2(p.x + s.look.x, p.y);
  float3 a = settle_snow_noise(q * 0.42), b = settle_snow_noise(q * 0.17 + float2(9.0, 0.0));
  return (1.0 + 3.0 * s.look.y * s.look.z) * float3(0.55 * (a.x - 0.5) + 0.5 * (b.x - 0.5), 0.231 * a.yz + 0.085 * b.yz);
}
// How deep below its surface a point of the picture lies.
inline float settle_snow_in(float2 p, const device float* H, const device SettleDrift& s, float3 torn, float loose) {
  float w = s.data.w;
  float2 h = settle_snow_high(p.x, H, s.data);
  float d = (h.x - p.y) / sqrt(1.0 + h.y * h.y);
  if (s.more.x > 0.5 && p.x < 16.0) d = settle_snow_shoulder(p.x, p.y, settle_snow_high(16.0, H, s.data).x);
  if (s.more.y > 0.5 && p.x > w - 16.0) d = settle_snow_shoulder(w - p.x, p.y, settle_snow_high(w - 16.0, H, s.data).x);
  d += loose;
  if (s.look.y > 0.5) {
    // broken edges: each one slants its own way, and gets rounder the longer the piece falls
    float worn = s.look.z, k = 1.5 + 6.5 * worn;
    float2 rough = torn.xy;
    float low = p.y + 0.8 - torn.z;
    float side = min(s.more.x > 0.5 ? 99.0 : p.x + rough.x + 0.8, s.more.y > 0.5 ? 99.0 : w - p.x + rough.y + 0.8);
    side *= mix(2.6, 1.0, saturate(worn * 1.6));                 // (a fresh crack is a dark line, not a round end)
    // at a window's corner its underside keeps the round of the shoulder it lay on
    float in_ = min(s.more.x > 0.5 ? p.x : 99.0, s.more.y > 0.5 ? w - p.x : 99.0);
    if (in_ < 16.0) low = low - p.y + length(float2(in_ - 16.0, max(p.y + 16.0, 0.0))) - 16.0;
    float a = min(side, low), b = a - d, m = saturate(0.5 + 0.5 * b / k);
    d = mix(a, d, m) - k * m * (1.0 - m);
  }
  return d;
}
// how far it bulges toward you there
inline float settle_snow_bulge(float d) { float t = 1.0 - saturate(d / 8.5); return 7.5 * sqrt(max(1.0 - t * t, 0.0)); }
// The light where the windows are: K.x how much of the place's lamp reaches them, K.y the light from above, K.z how much of the far
// light in the sky is spread over all of it (an aurora), K.w brightness of it all.
inline SettleLight settle_snow_sky(constant SettleLight& L, constant float4& K) {
  SettleLight l = L;
  float3 far = mix(L.rimCol.rgb, float3(dot(L.rimCol.rgb, float3(0.3, 0.6, 0.1))), 0.45) * K.z;
  l.keyDir = mix(float4(normalize(float3(-0.35, 0.80, 0.50)), 0.0), L.keyDir, K.x);
  l.keyCol = (L.keyCol * K.x + float4(far, 0.0)) * K.w;
  l.ambTop = (L.ambTop * K.y + float4(far, 0.0) * 0.30) * K.w;
  l.ambBot = (L.ambBot + float4(far, 0.0) * 0.14) * K.w;
  // snow is white: even a blue night leaves it paler than its light
  l.keyCol.rgb = mix(l.keyCol.rgb, float3(dot(l.keyCol.rgb, float3(0.3, 0.6, 0.1))), 0.28); l.ambTop.rgb = mix(l.ambTop.rgb, float3(dot(l.ambTop.rgb, float3(0.3, 0.6, 0.1))), 0.28);
  l.rimCol = L.rimCol * K.w;
  return l;
}
// Snow in the light of the place: bright and soft, light wanders about inside it. `d` depth below the surface, `up` above what it lies on.
inline float3 settle_snow_light(float3 N, float d, float up, thread const SettleLight& L) {
  float key = saturate((dot(N, L.keyDir.xyz) + 0.55) / 1.55), sun = saturate((dot(N, L.rimDir.xyz) + 0.35) / 1.35);
  float3 amb = mix(L.ambBot.rgb, L.ambTop.rgb, saturate(N.y * 0.62 + 0.42));
  float shut = mix(0.50, 1.0, sstep(-1.0, 6.5, up)) * mix(0.72, 1.0, saturate(N.y * 0.8 + 0.45));
  float3 c = L.keyCol.rgb * key * key * 0.80 + amb * 1.15 + L.rimCol.rgb * sun * sun * 0.62;
  c = c * shut + L.below.rgb * exp(-max(up, 0.0) * 0.30) * 0.30 * saturate(0.8 - N.y);
  // light from behind comes through where it is thin
  c += L.rimCol.rgb * exp(-max(d, 0.0) * 0.55) * saturate(-L.rimDir.z * 0.8 + 0.2) * 0.34;
  return c * mix(float3(0.80, 0.89, 1.02), float3(0.93, 0.95, 0.97), saturate(N.y * 0.6 + 0.4));
}
fragment half4 settle_snow_fs(SettleSnowOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& place [[buffer(2)]], constant float4& K [[buffer(5)]],
                              const device float* H [[buffer(3)]], const device SettleDrift* S [[buffer(4)]]) {
  SettleLight L = settle_snow_sky(place, K);
  const device SettleDrift& s = S[in.id];
  float2 p = in.q;
  float px = 1.0 / F.size.z;
  if (p.y > settle_snow_high(p.x, H, s.data).x + 4.0) discard_fragment();
  float3 torn = s.look.y > 0.5 ? settle_snow_torn(p, s, in.lean) : float3(0.0);
  float3 loose = settle_snow_loose(p, s);
  float d = settle_snow_in(p, H, s, torn, loose.x);
  if (d < -px * 1.5) discard_fragment();
  float a = saturate(d / (1.5 * px) + 0.5);
  // which way it faces: the round of its edge, and wide soft unevenness on it
  float e = 0.8, z = settle_snow_bulge(d);
  float2 u = float2(p.x + s.look.x, p.y);
  float2 g = z - float2(settle_snow_bulge(settle_snow_in(p + float2(e, 0.0), H, s, torn, loose.x + loose.y * e)), settle_snow_bulge(settle_snow_in(p + float2(0.0, e), H, s, torn, loose.x + loose.z * e)));
  g = g / e - 3.0 * float2(0.045, 0.05) * settle_snow_noise(u * float2(0.045, 0.05) + float2(0.0, 3.0)).yz - 0.8 * float2(0.13, 0.15) * settle_snow_noise(u * float2(0.13, 0.15) + float2(0.0, 8.0)).yz;
  g = clamp(g, -4.0, 4.0);
  if (s.look.y > 0.5) g = float2(g.x * s.at.z - g.y * s.at.w, g.x * s.at.w + g.y * s.at.z);
  float3 N = normalize(float3(g, 1.0));
  float up = s.look.y > 0.5 ? 8.0 : p.y;
  float3 c = settle_snow_light(N, d, up, L);
  return half4(half3(c * a), half(a)) * half(F.more.x);
}

// ------------------------------------------------------------------ clumps, grains, powder, flakes
struct SettleBitOut { float4 pos [[position]]; float2 q; float4 look [[flat]]; float2 turn [[flat]]; half3 col; };
vertex SettleBitOut settle_snow_bit_vs(const device SettleBit* B [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                       constant SettleFrame& F [[buffer(1)]], constant SettleLight& place [[buffer(2)]], constant float4& K [[buffer(5)]]) {
  SettleBit b = B[iid];
  SettleBitOut o;
  // never smaller than the picture can show: paler instead
  float r = max(b.at.z, 0.85 / F.size.z), k = b.at.z / r;
  o.q = float2((vid & 1) ? 1.3 : -1.3, (vid & 2) ? 1.3 : -1.3);
  o.look = float4(b.at.w, b.look.z, b.look.w * k * k, r);
  o.turn = b.look.xy;
  o.col = half3(0.0h);
  if (b.at.w > 1.5) {
    // powder and flakes: their light changes so little across them that their corners are enough (there can be hundreds)
    if (b.at.w < 2.5) o.q *= 0.9;
    SettleLight L = settle_snow_sky(place, K);
    o.col = half3(settle_snow_light(normalize(float3(o.q.x * 0.4, 0.55 + o.q.y * 0.3, 0.7)), 1.5, 9.0, L) * F.more.x);
  }
  o.pos = settle_clip(float3(b.at.xy + o.q * r, 2.0), F);
  return o;
}
fragment half4 settle_snow_bit_fs(SettleBitOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& place [[buffer(2)]], constant float4& K [[buffer(5)]]) {
  float2 q = in.q, o = float2(q.x * in.turn.x + q.y * in.turn.y, q.y * in.turn.x - q.x * in.turn.y);
  float r = length(q), seed = in.look.y;
  if (r > 1.17 && in.look.x > 1.5) discard_fragment();
  if (in.look.x > 1.5) {
    // powder and flakes: soft all through
    bool flake = in.look.x > 2.5;
    float a = flake ? sstep(1.05, 0.15, r) : exp(-r * r * 2.0) * sstep(1.17, 0.45, r) * (0.25 + 1.5 * vnoise(o * 1.5 + seed) * (0.4 + 1.2 * vnoise(o * 3.6 + seed)));
    a = saturate(a) * in.look.z;
    return half4(in.col, half(F.more.x)) * half(a);
  }
  SettleLight L = settle_snow_sky(place, K);
  // a clump: a rough little ball
  float lump = in.look.x > 0.5 ? 0.0 : 0.95 * (vnoise(o * 1.25 + seed) - 0.55) + 0.45 * (vnoise(o * 3.1 + seed) - 0.5);
  float d = 0.96 + lump - r;
  float a = saturate(d * in.look.w * F.size.z / 1.5 + 0.5) * in.look.z;
  float2 g = q * 0.75 + 1.3 * float2(vnoise(o * 2.2 + seed + 4.0) - 0.5, vnoise(o * 2.2 + seed + 9.0) - 0.5);
  float3 N = normalize(float3(g, sqrt(max(1.0 - dot(q, q), 0.06))));
  float3 c = settle_snow_light(N, d * in.look.w, 8.0, L);
  return half4(half3(c * a), half(a)) * half(F.more.x);
}

// ------------------------------------------------------------------ icicles
struct SettleIceOut { float4 pos [[position]]; float2 q; float4 look [[flat]]; };
vertex SettleIceOut settle_snow_ice_vs(const device SettleIce* I [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                       constant SettleFrame& F [[buffer(1)]]) {
  SettleIce i = I[iid];
  bool falls = i.look.w > 1.5;
  float2 q = float2(((vid & 1) ? 1.0 : -1.0) * (i.at.w * 2.4 + 2.0), (vid & 2) ? 2.0 : -i.at.z - 2.0);      // from its root, y up
  SettleIceOut o;
  o.q = q; o.look = float4(i.at.zw, i.look.x, falls ? 1.0 : 0.0);
  float2 p = falls ? q + float2(0.0, i.at.z * 0.5) : q;
  p = float2(p.x * i.look.y - p.y * i.look.z, p.x * i.look.z + p.y * i.look.y);
  o.pos = settle_clip(float3(i.at.xy + p, -20.0), F);
  return o;
}
fragment half4 settle_snow_ice_fs(SettleIceOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& place [[buffer(2)]], constant float4& K [[buffer(5)]]) {
  SettleLight L = settle_snow_sky(place, K);
  float len = in.look.x, half_ = in.look.y, seed = in.look.z, px = 1.0 / F.size.z;
  float t = -in.q.y / len;                                        // 0 at the root, 1 at the tip
  if (t > 1.0 + px / len) discard_fragment();
  float v = saturate(t);
  // it froze drop by drop: a slender cone with soft rings, never quite straight
  float w = half_ * (pow(1.0 - v, 0.72) * (1.0 + 0.11 * sin(v * len * 0.9 + seed)) + 0.10);
  if (in.look.w < 0.5) w += half_ * 1.3 * exp(-v * len * 0.85);
  else w *= sstep(-0.02, 0.05, t);
  float x = in.q.x - 0.5 * (vnoise(float2(v * len * 0.12, seed)) - 0.5) * v * half_;
  float line = min(1.0, w / (0.8 * px)); w = max(w, 0.8 * px);
  float a = saturate((w - abs(x)) / px + 0.5) * line * saturate((1.0 - t) * len / px + 0.5);
  float u = clamp(x / w, -1.0, 1.0), nz = sqrt(max(1.0 - u * u, 0.0));
  float3 N = normalize(float3(u, 0.12 + 0.35 * cos(v * len * 0.9 + seed) * 0.35, nz + 0.05));
  // what is behind shows through the middle turned about; the sides gather light
  float side = 1.0 - nz;
  float key = pow(saturate(dot(N, normalize(L.keyDir.xyz + float3(0.0, 0.0, 1.0)))), 24.0), sun = pow(saturate(dot(N, normalize(L.rimDir.xyz + float3(0.0, 0.0, 0.6)))), 10.0);
  float3 amb = mix(L.ambTop.rgb, L.ambBot.rgb, saturate(0.5 + 0.5 * u));
  float3 c = float3(0.72, 0.90, 1.0) * (amb * (0.35 + 1.1 * side) + L.keyCol.rgb * 0.10 + L.below.rgb * 0.30 * exp(-v * len * 0.2)) + L.keyCol.rgb * key * 0.55 + L.rimCol.rgb * (sun * 0.45 + 0.10 * side);
  float k = a * (0.42 + 0.40 * side + 0.25 * v * v);
  return half4(half3(c * a), half(min(k, 1.0))) * half(F.more.x);
}
