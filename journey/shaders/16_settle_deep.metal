// Clawper — guests on your windows in The Deep (SettleDeep.swift): bubbles under the lower edge, a crab, a starfish, anemones.

// Under water the finished picture is bent where the pointer or a window has stirred it (composite_bend_fs), but the windows
// are not: a guest would be lifted off its edge. So it is drawn just as far the other way. How far, in points, at `p`:
inline float2 settle_deep_still(float2 p, constant SettleFrame& F, texture2d<float> lens) {
  float2 l = lens.sample(stirZero, float2(p.x / F.size.x, 1.0 - p.y / F.size.y), level(0)).xy;
  return float2(l.x, -l.y) * F.size.xy;
}
// a carved creature's rectangle: moved along with the spot it stands on, and a little wider
vertex SettleCarveOut settle_deep_carve_vs(uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant SettleCarve& U [[buffer(3)]], texture2d<float> lens [[texture(15)]]) {
  float2 l = settle_deep_still(U.at.xy, F, lens), more = min(abs(l) * 0.6 + abs(l.yx) * 0.2, 8.0);
  float2 p = float2((vid & 1) ? U.box.z + more.x : U.box.x - more.x, (vid & 2) ? U.box.w + more.y : U.box.y - more.y) + l;
  SettleCarveOut o;
  o.pos = settle_clip(float3(p, 0.0), F);
  o.q = (p - U.at.xy) / U.at.z;
  return o;
}
// (and each pixel looks up what will be seen there)
inline float2 settle_deep_unbend(float2 q, constant SettleCarve& U, constant SettleFrame& F, texture2d<float> lens) {
  float2 p = q * U.at.z + U.at.xy, l = settle_deep_still(p, F, lens);
  l = settle_deep_still(p - l, F, lens);
  return q - l / U.at.z;
}

// Light under water: the lamp in the dome is some way off, and what little red there is goes first.
inline SettleLight settle_deep_light(constant SettleLight& L) {
  SettleLight l; l.keyDir = L.keyDir; l.keyCol = L.keyCol * float4(0.62, 0.78, 0.92, 1.0) + L.ambTop * 1.8; l.rimDir = L.rimDir; l.rimCol = L.rimCol * float4(0.60, 0.90, 1.0, 1.0);
  l.ambTop = L.ambTop * 1.7; l.ambBot = L.ambBot * 1.3; l.below = L.below * float4(0.5, 0.75, 0.85, 1.0);
  return l;
}
// ------------------------------------------------------------------ bubbles
struct SettleBubble { float4 at, look; };      // at: xy where, z its radius, w squeezed flat (0…1); look: x wobble, y how much of it is there, z 1 right under a window
struct SettleBubbleOut { float4 pos [[position]]; float2 q; float3 look [[flat]]; float px [[flat]]; };
vertex SettleBubbleOut settle_bubble_vs(const device SettleBubble* B [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]], constant SettleFrame& F [[buffer(1)]], texture2d<float> lens [[texture(15)]]) {
  SettleBubble b = B[iid];
  float2 q = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
  float2 shape = float2(1.0 + 0.16 * b.at.w + b.look.x, 1.0 - 0.20 * b.at.w - b.look.x);
  float px = max(b.at.z * F.size.z, 0.4), grow = (px + 1.0) / px;
  SettleBubbleOut o;
  o.q = q * grow; o.px = px;
  // (one too small to show properly fades instead)
  o.look = float3(b.look.y * F.more.x * saturate(px / 1.3), b.look.z, 0.0);
  o.pos = settle_clip(float3(b.at.xy + settle_deep_still(b.at.xy, F, lens) + q * grow * max(b.at.z, 0.4 / F.size.z) * shape, 0.0), F);
  return o;
}
fragment float4 settle_bubble_fs(SettleBubbleOut in [[stage_in]], constant SettleLight& L [[buffer(2)]]) {
  float r = length(in.q), k = saturate((1.0 - r) * in.px + 0.5) * in.look.x;
  if (k < 0.004) discard_fragment();
  float3 N = float3(in.q, sqrt(max(1.0 - r * r, 0.0)));
  // Air in water is a mirror along its rim (light cannot get in at a slant) and a window in its middle, which shows what is
  // behind it upside down: bright from above on the lower half.
  float3 above = L.ambTop.rgb * 3.4 + L.keyCol.rgb * 0.12 + L.rimCol.rgb * 0.22 + float3(0.018, 0.034, 0.044), under = L.ambBot.rgb * 0.8;
  float3 roof = mix(above, above * 0.75 + L.below.rgb * float3(0.50, 0.75, 0.85), in.look.y);
  float ring = smoothstep(0.62, 0.93, r), up = N.y * 0.5 + 0.5;
  float3 mirror = mix(under, roof, smoothstep(0.25, 0.95, up)) + above * 0.35 * smoothstep(0.35, 0.02, up);
  float3 inside = mix(above * 0.55, under, smoothstep(-0.7, 0.3, in.q.y));
  float2 s = normalize(L.keyDir.xy + float2(0.0, 0.9)) * 0.52, d = in.q - s;
  float spot = smoothstep(0.24, 0.10, length(float2(dot(d, normalize(s)) * 1.7, dot(d, float2(-s.y, s.x) / length(s)))));
  float a = mix(0.13, 0.66, ring);
  float3 c = mix(inside, mirror, ring) * a + (above * 1.1 + 0.03) * spot * 0.8;
  return float4(c * k, a * k);
}

// ------------------------------------------------------------------ a tiny crab
// rods: 0-15 eight legs (upper, lower), 16-17 arms, 18-20 the left claw (palm, fixed finger, moving finger), 21-23 the right, 24-25 eye stalks
struct SettleCrab {
  constant SettleCarve* U; constant float4* R; uint near_; bool body;
  bool near(float2 q) {
    near_ = settle_rods_near(q, R, int(U->size.x), 3.0);
    float2 o = q - float2(U->ax.w, U->ay.w);
    body = length(o * float2(0.62, 1.0)) < 11.0;
    return near_ != 0u || body;
  }
  float shell(float3 p) const {
    float3 q = settle_own(p, *U);
    // wide in front of the eyes, narrow toward the legs, a flat sharp-edged roof over a soft belly
    float w = 1.0 + 0.055 * q.y;
    float roof = settle_egg(q - float3(0.0, 0.2, 0.0), float3(10.2 * w, 4.7, 7.2)), belly = settle_egg(q - float3(0.0, -1.3, 0.2), float3(8.2, 3.9, 6.3));
    return settle_smin(roof, belly, 1.2);
  }
  float d(float3 p) const {
    float m = body ? shell(p) : 1e3;
    for (uint u = near_; u != 0u; u &= u - 1u) {
      uint i = ctz(u);
      float r = settle_rod(p, R[i * 2], R[i * 2 + 1]);
      if (i >= 24u) r = min(settle_smin(r, m, 0.9), length(p - R[i * 2 + 1].xyz) - 1.55);
      m = i < 18u ? settle_smin(m, r, 0.9) : i < 24u ? settle_smin(m, r, 0.6) : min(m, r);
    }
    return m;
  }
  SettleSkin skin(float3 p) const {
    float3 q = settle_own(p, *U);
    float m = body ? shell(p) : 1e3; int part = -1;
    for (uint u = near_; u != 0u; u &= u - 1u) { uint i = ctz(u); float r = settle_rod(p, R[i * 2], R[i * 2 + 1]); if (r < m) { m = r; part = int(i); } }
    SettleSkin s; s.metal = 0.0; s.gloss = 0.35; s.thin = 0.12;
    float3 red = float3(0.62, 0.185, 0.120), deep = float3(0.34, 0.090, 0.080), pale = float3(0.80, 0.62, 0.46);
    if (part < 0) {
      float spots = sstep(0.55, 0.72, vnoise(q.xz * 0.55 + 3.0)) * sstep(0.0, 2.5, q.y);
      s.albedo = mix(pale, mix(red, deep, 0.5 * sstep(2.0, 5.0, q.y)), sstep(-1.6, 0.6, q.y));
      s.albedo = mix(s.albedo, pale * 0.9, spots * 0.35);
      // a mouth: a small dark hollow under the eyes
      s.albedo *= mix(0.45, 1.0, sstep(0.7, 1.9, length((q - float3(0.0, -1.3, 6.2)) * float3(0.55, 1.0, 0.6))));
    } else if (part < 16) {
      float3 a = R[part * 2].xyz, b = R[part * 2 + 1].xyz; float t = saturate(dot(p - a, b - a) / dot(b - a, b - a));
      s.albedo = (part & 1) == 0 ? mix(red * 0.85, red, t) : mix(pale * 0.75, deep, sstep(0.10, 0.75, t));
    } else if (part < 18) s.albedo = red;
    else if (part < 24) {
      int f = (part - 18) % 3;
      float3 a = R[part * 2].xyz, b = R[part * 2 + 1].xyz; float t = saturate(dot(p - a, b - a) / dot(b - a, b - a));
      s.albedo = f == 0 ? mix(red, red * 1.25 + 0.03, t) : mix(red * 1.2, pale, sstep(0.15, 0.7, t));
    } else {
      float ball = length(p - R[part * 2 + 1].xyz);
      s.albedo = ball < 1.7 ? float3(0.012, 0.012, 0.016) : red; s.gloss = ball < 1.7 ? 1.0 : 0.3;
    }
    return s;
  }
};
fragment float4 settle_crab_fs(SettleCarveOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                               constant SettleCarve& U [[buffer(3)]], constant float4* R [[buffer(4)]], texture2d<float> lens [[texture(15)]]) {
  SettleCrab b; b.U = &U; b.R = R; b.near_ = 0u; b.body = false;
  return settle_carve(b, settle_deep_unbend(in.q, U, F, lens), U, F, settle_deep_light(L));
}

// ------------------------------------------------------------------ a starfish
// rods: five arms of two, from the middle outward
struct SettleStar {
  constant SettleCarve* U; constant float4* R; uint near_;
  bool near(float2 q) { near_ = settle_rods_near(q, R, 10, 3.5); return near_ != 0u; }
  float d(float3 p) const {
    float m = 1e3;
    p.z *= 1.45;      // (flatter than it is wide)
    for (uint u = near_; u != 0u; u &= u - 1u) { uint i = ctz(u); m = settle_smin(m, settle_rod(p, R[i * 2], R[i * 2 + 1]), 2.6); }
    float2 g = p.xy * 1.15;
    return (m - 0.22 * sin(g.x + g.y * 0.4) * sin(g.y - g.x * 0.4)) * 0.72;
  }
  SettleSkin skin(float3 p) const {
    float m = 1e3, along = 0.0, side = 0.0, far = 0.0;
    float3 q = float3(p.xy, p.z * 1.45);
    for (uint u = near_; u != 0u; u &= u - 1u) {
      uint i = ctz(u); float r = settle_rod(q, R[i * 2], R[i * 2 + 1]);
      if (r < m) {
        m = r;
        float2 a = R[i * 2].xy, d = R[i * 2 + 1].xy - a; float l = length(d); d /= l;
        far = dot(p.xy - a, d) + ((i & 1u) ? 10.7 : 0.0);
        along = saturate(dot(p.xy - a, d) / l) * 0.5 + ((i & 1u) ? 0.5 : 0.0); side = dot(p.xy - a, float2(-d.y, d.x));
      }
    }
    SettleSkin s; s.metal = 0.0; s.gloss = 0.22; s.thin = 0.18;
    float3 rose = float3(0.74, 0.35, 0.27), dusk = float3(0.52, 0.200, 0.215), cream = float3(0.74, 0.60, 0.44);
    s.albedo = mix(rose, dusk, sstep(0.9, 2.8, abs(side)));
    s.albedo = mix(s.albedo, cream, sstep(0.72, 1.0, along) * 0.45);
    // a row of pale knobs down the middle of each arm, smaller ones beside it
    float2 k = float2(far * 0.36, side * 0.36);
    float mid = length(float2(fract(k.x) - 0.5, k.y)), by = length(float2(fract(k.x + 0.5) - 0.5, abs(k.y) - 0.72));
    s.albedo = mix(s.albedo, cream, sstep(0.36, 0.20, mid) * 0.75 + sstep(0.27, 0.12, by) * 0.45);
    return s;
  }
};
fragment float4 settle_star_fs(SettleCarveOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                               constant SettleCarve& U [[buffer(3)]], constant float4* R [[buffer(4)]], texture2d<float> lens [[texture(15)]]) {
  SettleStar b; b.U = &U; b.R = R; b.near_ = 0u;
  return settle_carve(b, settle_deep_unbend(in.q, U, F, lens), U, F, settle_deep_light(L));
}

// ------------------------------------------------------------------ anemones
// Everything of it is a round tube along a bent line: the tentacles, from the back of the ring to the front, and the stalk
// between the two halves of the ring.
struct SettleAnemone {
  float4 at;        // xy the middle of its foot, z its size (points), w how much of it is there
  float4 pose;      // x how far open, y seed, z which colours, w turned (radians; while it drifts)
  float4 bend;      // x how far the crown leans, y the tips' lean behind it, z the edge's height, w how many tentacles
};
struct SettleAnemoneOut { float4 pos [[position]]; float3 n; float2 uv; float up; float4 look [[flat]]; float k; };      // look: x -1 stalk, else a number of its own; y colours, z size, w open
constant int SETTLE_ANEMONE_ROWS = 15;
constant float3 SETTLE_ANEMONE_COL[9] = {      // tentacle, tip, stalk
  float3(0.56, 0.50, 0.40), float3(0.46, 0.25, 0.42), float3(0.30, 0.19, 0.15),
  float3(0.54, 0.31, 0.33), float3(0.66, 0.54, 0.48), float3(0.32, 0.13, 0.14),
  float3(0.33, 0.44, 0.36), float3(0.50, 0.42, 0.52), float3(0.22, 0.20, 0.15) };
vertex SettleAnemoneOut settle_anemone_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant SettleFrame& F [[buffer(1)]], constant SettleAnemone& A [[buffer(3)]], texture2d<float> lens [[texture(15)]]) {
  int n = int(A.bend.w), half_ = n / 2, i = int(iid);
  bool stalk = i == half_;
  float open = A.pose.x, seed = A.pose.y, time = F.size.w, S = A.at.z;
  int row = int(vid) / 2; float t = 1.0 - pow(1.0 - float(row) / float(SETTLE_ANEMONE_ROWS), 1.35), side = (vid & 1) ? 1.0 : -1.0;
  // the stalk: slim and high when it is open, a round button when it is shut
  float high = mix(0.40, 0.62, open), lean = A.bend.x;
  float3 p0, p1, p2; float r; float own = 0.0;
  float3 top = float3(lean * high * 0.55, high, 0.0);
  if (stalk) {
    p0 = float3(0.0, -0.03, 0.0); p1 = float3(0.0, high * 0.5, 0.0); p2 = top;
    float shut = sqrt(max(1.0 - pow(max(t * 1.02 - 0.02, 0.0), 2.6), 0.0)) * 0.34;
    // (adrift it is a round bud)
    if (fract(A.bend.w) > 0.2) shut = sqrt(max(1.0 - pow(abs(t * 2.0 - 1.0), 2.2), 0.0)) * 0.24;
    r = mix(shut, mix(0.185, 0.225, smoothstep(0.3, 1.0, t)) + 0.09 * exp(-t * 9.0) - 0.05 * smoothstep(0.92, 1.0, t), smoothstep(0.05, 0.7, open));
  } else {
    int k = i < half_ ? i : i - 1;                                  // 0 at the very back … n - 2 in front
    float h = hash2i(int2(k, int(seed))), h2 = hash2i(int2(k + 40, int(seed))); own = h;
    // (left and right in turn, from the back to the front)
    float f = (float(k) + 0.5) / float(n - 1), a = -1.5708 + 3.14159 * f * ((k & 1) ? 1.0 : -1.0) + (h - 0.5) * 0.35;
    if (k & 1) a = -1.5708 + 3.14159 * f + (h - 0.5) * 0.35; else a = -1.5708 - 3.14159 * f + (h - 0.5) * 0.35;
    float outer = float(k % 3 != 0), ring = mix(0.12, 0.20, outer);
    float3 o = float3(cos(a), 0.0, sin(a));
    float rise = mix(1.30, 0.50, outer) + 0.55 * (h2 - 0.5), wide = smoothstep(0.0, 1.0, open);
    float3 dir = normalize(o * mix(0.25, 1.0, wide) + float3(0.0, mix(2.0, rise, wide), 0.0));
    float len = (0.60 + 0.42 * h) * mix(0.10, 1.0, open) * mix(0.88, 1.0, outer);
    // every tentacle has a slow life of its own; the water moves them all, the tips last
    float w1 = sin(time * (0.55 + 0.35 * h) + h2 * 6.28), w2 = sin(time * (0.42 + 0.3 * h2) + h * 6.28), pass = sin(time * 0.9 - a * 1.3 + seed);
    float3 wave = float3(w1 * 0.16 + pass * 0.08, w2 * 0.10, w2 * 0.12) * wide;
    p0 = top + o * ring * mix(0.5, 1.0, wide) + float3(0.0, -0.03 - 0.10 * (1.0 - wide) + 0.05 * o.z * -1.0, 0.0);
    p1 = p0 + (dir * 0.50 + float3(lean * 0.12, 0.24, 0.0)) * len + wave * 0.45 * len;
    p2 = p0 + (dir * float3(0.92, 0.80, 0.92) + float3(lean * 0.45 + A.bend.y * 0.55, (-0.30 * outer - 0.05) * wide * (0.6 + 0.8 * h2) - 0.12 * abs(A.bend.y), 0.0)) * len + wave * len * 1.7;
    r = mix(0.052, 0.021, t) * sqrt(saturate((1.0 - t) * 6.0)) * mix(0.75, 1.0, wide);
  }
  float3 c = mix(mix(p0, p1, t), mix(p1, p2, t), t), d = mix(p1 - p0, p2 - p1, t);
  float2 dir2 = normalize(d.xy + float2(0.0, 1e-4)), across = float2(-dir2.y, dir2.x);
  // seen from a little above
  c.y += -c.z * 0.22;
  float px = S * F.size.z, thin = min(1.0, max(r * px, 0.05) / 0.8); r = r > 0.001 ? max(r, 0.8 / px) : r;
  float2 q = c.xy + across * side * r;
  float ct = cos(A.pose.w), st = sin(A.pose.w); float2x2 turn = float2x2(ct, st, -st, ct);
  SettleAnemoneOut o;
  float3 at = float3(A.at.xy + turn * q * S, c.z * S);
  o.pos = settle_clip(at + float3(settle_deep_still(at.xy, F, lens), 0.0), F);
  o.n = float3(turn * (across * side), 0.0); o.uv = float2(side, t); o.up = at.y - A.bend.z;
  o.look = float4(stalk ? -1.0 : own, A.pose.z, S, open); o.k = A.at.w * F.more.x * (stalk ? 1.0 : thin * smoothstep(0.02, 0.25, open));
  return o;
}
fragment float4 settle_anemone_fs(SettleAnemoneOut in [[stage_in]], constant SettleLight& L [[buffer(2)]]) {
  int c = clamp(int(in.look.y + 0.5), 0, 2) * 3;
  float s = in.uv.x; bool stalk = in.look.x < 0.0;
  SettleLight W = settle_deep_light(L);
  float3 N = normalize(float3(in.n.xy, sqrt(max(1.0 - s * s, 0.02)) ));
  float3 col;
  if (stalk) {
    float3 a = SETTLE_ANEMONE_COL[c + 2];
    float ribs = 0.5 + 0.5 * cos(asin(clamp(s, -0.99, 0.99)) * 9.0);
    a *= (0.72 + 0.36 * ribs) * mix(1.5, 1.0, in.look.w);
    a = mix(a, SETTLE_ANEMONE_COL[c] * 0.8, smoothstep(0.55, 1.0, in.uv.y) * 0.5);
    col = settle_lit(a, normalize(N + float3(0.0, 0.25 * in.uv.y, 0.0)), in.up, in.look.z * 0.8, L);
  } else {
    float3 a = mix(SETTLE_ANEMONE_COL[c], SETTLE_ANEMONE_COL[c + 1], smoothstep(0.55, 0.92, in.uv.y));
    a *= (0.80 + 0.35 * in.look.x) * mix(0.42, 1.0, smoothstep(0.0, 0.45, in.uv.y));      // (dark between them, where they stand close)
    col = settle_thin(a, a * 0.9, N, in.up, in.look.z, L) + a * (L.ambTop.rgb + W.rimCol.rgb * 0.2) * s * s * 0.5;
  }
  col *= float3(0.58, 0.80, 0.94);      // (the same water as in settle_deep_light)
  return float4(col * in.k, in.k);
}
