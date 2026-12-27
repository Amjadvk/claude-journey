// Clawper — the small guests of single places (SettleSmall.swift): a hermit crab at the shore, a frog at the pond, a brass
// beetle in the clockwork, a paper crane. The first three are carved (16_settle_carve.metal), the crane is folded.

// ------------------------------------------------------------------ the hermit crab
// rods: 0-13 the shell, a tube wound from the mouth to the tip; 14-21 four legs of two; 22-24 the big claw (arm, palm, finger); 25-27
// the small one; 28-29 eye stalks; 30-31 feelers. The axes of `body` are the shell's own: x toward its mouth, y up through its tip.
struct SettleHermit {
  constant SettleCarve* U; constant float4* R; uint near_;
  bool near(float2 q) { near_ = settle_rods_near(q, R, int(U->size.x), 3.0); return near_ != 0u; }
  float shell(float3 p) const {
    float m = 1e3;
    for (uint u = near_ & 16383u; u != 0u; u &= u - 1u) { uint i = ctz(u); m = settle_smin(m, settle_rod(p, R[i * 2], R[i * 2 + 1]), 0.25); }
    // the mouth: hollow, with a lip
    float3 q = settle_own(p, *U);
    float hole = settle_egg(q - U->a.xyz, float3(4.4, 4.4, 4.6));
    return settle_smax(m, -hole * 0.7, 0.6);
  }
  float d(float3 p) const {
    float m = shell(p);
    for (uint u = near_ & ~16383u; u != 0u; u &= u - 1u) {
      uint i = ctz(u);
      float r = settle_rod(p, R[i * 2], R[i * 2 + 1]);
      if (i == 28u || i == 29u) r = min(r, length(p - R[i * 2 + 1].xyz) - 1.25);
      m = min(m, r);
    }
    return m;
  }
  SettleSkin skin(float3 p) const {
    float m = shell(p); int part = -1;
    for (uint u = near_ & ~16383u; u != 0u; u &= u - 1u) { uint i = ctz(u); float r = settle_rod(p, R[i * 2], R[i * 2 + 1]); if (r < m) { m = r; part = int(i); } }
    SettleSkin s; s.metal = 0.0; s.gloss = 0.35; s.thin = 0.10;
    float3 cream = float3(0.72, 0.60, 0.46), rust = float3(0.40, 0.195, 0.115), plum = float3(0.20, 0.10, 0.10);
    if (part < 0) {
      // bands of growth across the tube, and a darker line where one turn lies on the next
      float3 q = settle_own(p, *U);
      float r = 9.0, along = 0.0, high = 0.0;
      for (int i = 0; i < 14; i++) {
        float3 a = R[i * 2].xyz, d = R[i * 2 + 1].xyz - a; float t = saturate(dot(p - a, d) / max(dot(d, d), 1e-4)), wide = mix(R[i * 2].w, R[i * 2 + 1].w, t);
        float3 o = p - a - d * t; float e = length(o) - wide;
        if (e < r) { r = e; along = float(i) + t; high = dot(o, U->ay.xyz) / wide; }
      }
      // flames of rust running across, cords that follow the turn, and a dark seam where it lies on the next
      float flame = vnoise(float2(along * 2.6 + 0.5 * high, 3.0 + high * 0.5)), cord = 0.5 + 0.5 * cos(high * 15.0), fine = 0.5 + 0.5 * sin(along * 23.0);
      s.albedo = mix(cream, rust, sstep(0.44, 0.62, flame) * 0.85);
      s.albedo = mix(s.albedo, plum, sstep(0.62, 0.86, vnoise(float2(along * 1.9 + 9.0, high * 1.6))) * 0.4);
      s.albedo *= (0.74 + 0.26 * cord) * (0.90 + 0.10 * fine) * mix(0.42, 1.0, sstep(-0.95, -0.45, high));
      s.albedo = mix(s.albedo, float3(0.80, 0.62, 0.52), sstep(5.6, 4.6, length((q - U->a.xyz) * float3(1.0, 1.05, 0.95))) * 0.8);      // the pearly lip
      s.gloss = 0.5;
    } else {
      float3 a = R[part * 2].xyz, b = R[part * 2 + 1].xyz; float t = saturate(dot(p - a, b - a) / max(dot(b - a, b - a), 1e-4));
      float3 red = float3(0.47, 0.155, 0.095), pale = float3(0.72, 0.50, 0.36);
      if (part < 22) { s.albedo = (part & 1) == 0 ? red : mix(red, pale, sstep(0.25, 0.35, t) * sstep(0.62, 0.52, t)) * mix(1.0, 0.6, t); }
      else if (part < 28) s.albedo = mix(red * 1.1, pale, ((part - 22) % 3 == 2) ? sstep(0.2, 0.9, t) : 0.25 * t);
      else if (part < 30) { bool ball = length(p - b) < 1.42; s.albedo = ball ? float3(0.012) : pale * 0.8; if (ball) s.gloss = 1.0; }
      else s.albedo = red * 1.2;
    }
    return s;
  }
};
fragment float4 settle_hermit_fs(SettleCarveOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                                 constant SettleCarve& U [[buffer(3)]], constant float4* R [[buffer(4)]]) {
  SettleHermit b; b.U = &U; b.R = R; b.near_ = 0u;
  return settle_carve(b, in.q, U, F, L);
}

// ------------------------------------------------------------------ the frog
// rods: 0 its back, 1 head, 2-3 thighs, 4-5 shanks, 6-7 feet, 8-13 toes, 14-15 upper arms, 16-17 forearms, 18-21 fingers
struct SettleFrog {
  constant SettleCarve* U; constant float4* R; uint near_;
  bool near(float2 q) { near_ = settle_rods_near(q, R, int(U->size.x), 3.2); return near_ != 0u; }
  float d(float3 p) const {
    float m = 1e3;
    if (near_ & 3u) {
      m = settle_smin(settle_rod(p, R[0], R[1]), settle_rod(p, R[2], R[3]), 3.0);
      float3 q = settle_own(p, *U);
      m = settle_smin(m, settle_egg(q - float3(5.2, 7.2 - 0.3 * U->a.x, 0.0), float3(3.6, 2.4 + 1.3 * U->a.x, 3.4 + 0.7 * U->a.x)), 1.6);      // its throat
      float2 e = float2(length(q - U->b.xyz), length(q - U->b.xyz * float3(1.0, 1.0, -1.0)));
      m = settle_smin(m, min(e.x, e.y) - U->b.w, 0.9);
    }
    for (uint u = near_ & ~3u; u != 0u; u &= u - 1u) {
      uint i = ctz(u);
      float r = settle_rod(p, R[i * 2], R[i * 2 + 1]);
      if (i >= 8u && (i < 14u || i > 17u)) r = min(r, length(p - R[i * 2 + 1].xyz) - R[i * 2 + 1].w * 1.45);      // round pads
      m = settle_smin(m, r, i < 4u || i == 14u || i == 15u ? 1.3 : 0.5);
    }
    return m;
  }
  SettleSkin skin(float3 p) const {
    float3 q = settle_own(p, *U);
    SettleSkin s; s.metal = 0.0; s.gloss = 0.62; s.thin = 0.16;
    float3 leaf = float3(0.185, 0.36, 0.060), moss = float3(0.085, 0.205, 0.040), cream = float3(0.72, 0.70, 0.48), amber = float3(0.62, 0.33, 0.10);
    float m = 1e3; int part = 0;
    for (uint u = near_; u != 0u; u &= u - 1u) { uint i = ctz(u); float r = settle_rod(p, R[i * 2], R[i * 2 + 1]); if (r < m) { m = r; part = int(i); } }
    float mottle = vnoise(q.xz * 0.45 + 9.0) * 0.6 + vnoise(q.xy * 0.9) * 0.4;
    s.albedo = mix(leaf, moss, sstep(0.45, 0.75, mottle) * 0.7);
    if (part < 2) {
      // pale below, with a dark line from its nose past the eye along the side
      float line = q.y - (8.9 - 0.10 * max(-q.x, 0.0) * 1.8 + 0.06 * (q.x - 5.0));
      s.albedo = mix(cream, s.albedo, sstep(-0.9, 0.3, line));
      s.albedo = mix(s.albedo, float3(0.090, 0.052, 0.026), sstep(0.75, 0.35, abs(line - 0.35)) * sstep(-7.0, -2.0, q.x) * 0.8);
      float3 e = q.z > 0.0 ? U->b.xyz : U->b.xyz * float3(1.0, 1.0, -1.0), o = q - e;
      if (length(o) < U->b.w + 0.28 && U->a.y > 0.12) {
        // a golden eye with a flat black slit; the lid comes up from below
        float3 n = normalize(o); float side = q.z > 0.0 ? 1.0 : -1.0;
        float3 look = normalize(float3(0.42, 0.10, 0.90 * side)), across = normalize(cross(look, float3(0.0, 1.0, 0.0)));
        float f = dot(n, look), x = dot(n, across), y = n.y - look.y;
        if (f > 0.30) {
          s.albedo = mix(float3(0.62, 0.40, 0.07), float3(0.30, 0.13, 0.02), sstep(0.5, 0.95, length(float2(x, y)) ));
          s.albedo = mix(s.albedo, float3(0.008), sstep(1.12, 0.88, length(float2(x / 0.62, y / 0.36))));
          s.gloss = 1.0; s.thin = 0.0;
          if (y < 0.9 - 1.8 * U->a.y) s.albedo = cream * 0.55;
        }
      }
    } else {
      float under = sstep(0.4, -0.8, p.y - mix(R[part * 2].y, R[part * 2 + 1].y, 0.5));
      s.albedo = mix(s.albedo, mix(cream, amber, 0.35), under * (part < 8 ? 0.5 : 0.9));
      if (part >= 8 && (part < 14 || part > 17)) s.albedo = mix(leaf, amber, 0.75);
    }
    return s;
  }
};
fragment float4 settle_frog_fs(SettleCarveOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                               constant SettleCarve& U [[buffer(3)]], constant float4* R [[buffer(4)]]) {
  SettleFrog b; b.U = &U; b.R = R; b.near_ = 0u;
  return settle_carve(b, in.q, U, F, L);
}

// ------------------------------------------------------------------ the brass beetle
// rods: 0-11 six legs of two, 12-13 feelers, 14 the key's stem
struct SettleBeetle {
  constant SettleCarve* U; constant float4* R; uint near_; bool body;
  bool near(float2 q) {
    near_ = settle_rods_near(q, R, int(U->size.x), 3.0);
    body = length((q - float2(U->ax.w, U->ay.w)) * float2(0.8, 1.0)) < 14.0;
    return near_ != 0u || body;
  }
  // x the wing cases, y the plate behind the head, z the head, w the key
  float4 parts(float3 q) const {
    float back = settle_egg(q - float3(-2.6, 0.0, 0.0), float3(10.0, 6.2, 7.4));
    // two cases with a seam between them
    back = settle_smax(back, -(abs(q.z) - 0.30), 0.35);
    back = min(back, settle_egg(q - float3(-2.6, -0.5, 0.0), float3(9.5, 5.5, 6.9)));
    back = settle_smax(back, -(q.y + 1.9), 0.5);
    float plate = settle_smax(settle_egg(q - float3(6.6, -0.4, 0.0), float3(3.9, 4.6, 5.6)), -(q.y + 2.2), 0.5);
    float head = settle_egg(q - float3(10.6, -1.0, 0.0), float3(2.7, 2.6, 3.3));
    // the key: two flat rings on a stem, turning about it
    float c = cos(U->a.x), s = sin(U->a.x);
    float3 k = q - float3(-3.4, 10.4, 0.0); k = float3(k.x * c + k.z * s, k.y, k.z * c - k.x * s);
    float2 ring = float2(length(float2(abs(k.x) - 2.35, k.y)) - 1.65, k.z);
    float key = length(ring) - 0.72;
    return float4(back, plate, head, key);
  }
  float d(float3 p) const {
    float m = 1e3;
    if (body) { float4 k = parts(settle_own(p, *U)); m = min(min(k.x, k.y), min(k.z, k.w)); }
    for (uint u = near_; u != 0u; u &= u - 1u) {
      uint i = ctz(u); m = min(m, settle_rod(p, R[i * 2], R[i * 2 + 1]));
      if (i == 12u || i == 13u) m = min(m, length(p - R[i * 2 + 1].xyz) - 0.8);
      else if (i < 12u && (i & 1u) == 0u) m = min(m, length(p - R[i * 2 + 1].xyz) - 1.15);      // a joint: a small screw
    }
    return m;
  }
  SettleSkin skin(float3 p) const {
    SettleSkin s; s.gloss = 0.5; s.thin = 0.0; s.metal = 1.0;
    float3 brass = float3(0.86, 0.58, 0.24), gold = float3(0.98, 0.76, 0.40), steel = float3(0.10, 0.17, 0.46);
    s.albedo = steel; s.gloss = 0.7;
    float m = 1e3;
    for (uint u = near_; u != 0u; u &= u - 1u) { uint i = ctz(u); float r = settle_rod(p, R[i * 2], R[i * 2 + 1]); if (r < m) { m = r; if (i == 14u) s.albedo = gold; } }
    if (!body) return s;
    float3 q = settle_own(p, *U); float4 k = parts(q);
    float b = min(min(k.x, k.y), min(k.z, k.w));
    if (b > m) return s;
    s.gloss = 0.35;
    if (b == k.x) {
      // a fan of fine grooves from the shoulder
      float a = atan2(q.z, q.x + 13.0);
      s.albedo = brass * (0.90 + 0.10 * sin(a * 26.0));
      s.albedo = mix(s.albedo, gold, sstep(-1.0, -1.35, q.y));
      s.albedo *= mix(0.45, 1.0, sstep(0.15, 0.75, abs(q.z)));
    } else if (b == k.y) { s.albedo = mix(brass, float3(0.52, 0.27, 0.15), 0.75); }
    else if (b == k.z) {
      s.albedo = mix(brass, float3(0.52, 0.27, 0.15), 0.35);
      if (length(q - float3(11.6, -0.3, q.z > 0.0 ? 2.4 : -2.4)) < 1.35) { s.albedo = float3(0.50, 0.015, 0.045); s.metal = 0.15; s.gloss = 1.0; s.thin = 0.8; }      // ruby eyes, as the bearings of the watch
    } else s.albedo = gold;
    return s;
  }
};
fragment float4 settle_beetle_fs(SettleCarveOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                                 constant SettleCarve& U [[buffer(3)]], constant float4* R [[buffer(4)]]) {
  SettleBeetle b; b.U = &U; b.R = R; b.near_ = 0u; b.body = false;
  return settle_carve(b, in.q, U, F, L);
}

// ------------------------------------------------------------------ the paper crane
// Flat pieces between creases, moved about their hinges by the processor.
struct SettleFold { float4 at, n; };      // at: xyz a corner (points), w how far it is from the paper's gilded edge; n: xyz which way the piece faces (its coloured side), w how deep between other layers
struct SettleFoldOut { float4 pos [[position]]; float3 n; float edge, up, deep; };
vertex SettleFoldOut settle_crane_vs(const device SettleFold* P [[buffer(0)]], uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant float4& U [[buffer(3)]]) {
  SettleFoldOut o;
  o.pos = settle_clip(P[vid].at.xyz, F);
  o.n = P[vid].n.xyz; o.edge = P[vid].at.w; o.deep = P[vid].n.w; o.up = P[vid].at.y - U.x;
  return o;
}
fragment float4 settle_crane_fs(SettleFoldOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]], constant float4& U [[buffer(3)]]) {
  float3 N = normalize(in.n); bool inside = N.z < 0.0; if (inside) N = -N;
  float3 red = float3(0.52, 0.060, 0.062), cream = float3(0.80, 0.74, 0.62), gold = float3(0.80, 0.56, 0.24);
  float3 a = inside ? cream : red;
  float w = max(fwidth(in.edge), 1e-4);
  a = mix(a, gold, sstep(0.55 + w, 0.55 - w, in.edge) * 0.75);
  float3 c = settle_thin(a, (inside ? red : a) * 0.8, N, in.up, U.y, L) * (1.0 - 0.55 * in.deep);
  return float4(c, 1.0) * F.more.x;
}
