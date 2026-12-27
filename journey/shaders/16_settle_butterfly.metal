// Clawper — butterflies on your windows (SettleButterfly.swift). The wings are painted once into textures, their outline as a
// distance, so an edge is as clean at 60 pixels across as it is close up; the shader bends them, lights them from the side
// they are seen from and lets the sun through.

// ------------------------------------------------------------------ painting the wings (once)
struct SettleFlyPaint {
  float4 box;       // the piece of the wing's plane in the texture: x outward, y ahead (half a span = 1); zw its size
  float4 look;      // x species, y 1 hind wing, z 1 underside, w how many points the outline has
  float4 cell;      // xy the end of the cell in the middle of the wing, z how many veins
  float4 rim[96];   // the outline: xy, z 1 where it is the outer margin
  float4 vein[10];  // where each vein ends on the margin (xy) and the point that bends it (zw)
};
constant float SETTLE_FLY_EDGE = 0.22;      // the distance the outline's channel reaches, both ways

inline float settle_fly_seg(float2 p, float2 a, float2 b) {
  float2 d = b - a, q = p - a;
  return length(q - d * saturate(dot(q, d) / max(dot(d, d), 1e-9)));
}
inline float settle_fly_dot(float2 p, float2 c, float2 r, float soft) { return sstep(1.0 + soft, 1.0 - soft, length((p - c) / r)); }

kernel void settle_fly_paint(texture2d_array<float, access::write> out [[texture(0)]], constant SettleFlyPaint& W [[buffer(0)]],
                             constant uint3& from [[buffer(9)]], uint2 gid [[thread_position_in_grid]]) {
  uint2 id = gid + from.xy;
  float2 p = W.box.xy + (float2(id) + 0.5) / float2(out.get_width(), out.get_height()) * W.box.zw;
  int species = int(W.look.x), n = int(W.look.w), veins = int(W.cell.z);
  bool hind = W.look.y > 0.5, under = W.look.z > 0.5;
  // how far in from the outline, and from the outer margin alone
  float d = 9.0, m = 9.0; bool in = false;
  for (int i = 0, j = n - 1; i < n; j = i++) {
    float2 a = W.rim[j].xy, b = W.rim[i].xy;
    float s = settle_fly_seg(p, a, b);
    d = min(d, s);
    if (W.rim[i].z > 0.5 && W.rim[j].z > 0.5) m = min(m, s);
    if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) in = !in;
  }
  float inside = in ? d : -d;
  // veins leave the root in two bundles, spread, and end at the margin; mid: 1 on one, 0 halfway to the next
  float r0 = 9.0, r1 = 9.0;
  for (int i = 0; i < veins; i++) {
    float2 e = W.vein[i].xy, b = W.vein[i].zw, was = float2(0.02, 0.0);
    float s = 9.0;
    for (int k = 1; k <= 8; k++) {
      float t = float(k) / 8.0;
      float2 q = mix(mix(float2(0.02, 0.0), b, t), mix(b, e, t), t);
      s = min(s, settle_fly_seg(p, was, q)); was = q;
    }
    r1 = min(max(s, r0), r1); r0 = min(s, r0);
  }
  float2 cell = W.cell.xy;
  float v = r0 + 0.02 * sstep(0.34, 0.10, length(p));      // (near the root they are too close together to tell apart)
  float mid = (r1 - r0) / max(r1 + r0, 1e-4);         // 1 on a vein, 0 halfway between two
  float grain = fbmN(p * float2(60.0, 42.0) + 7.0, 3), cloud = fbmN(p * 6.0 + 3.0 * float(species), 3);
  float root = length(p);
  float3 c = float3(0.5), black = float3(0.018, 0.013, 0.012), white = float3(0.86, 0.83, 0.76);

  if (species == 0) {
    // a plain tiger: warm orange, a black tip with a band of white, white dots in the dark border
    c = mix(float3(0.70, 0.215, 0.032), float3(0.50, 0.115, 0.020), sstep(0.75, 0.05, root) * 0.8);
    if (hind) c = mix(c, float3(0.84, 0.34, 0.06), 0.6);
    if (under) c = mix(c, hind ? float3(0.78, 0.50, 0.20) : float3(0.76, 0.33, 0.08), 0.65);
    float dark = sstep(0.115, 0.075, m + 0.016 * mid);
    if (!hind) {
      float tip = dot(p - float2(0.60, 0.50), normalize(float2(0.80, 0.42)));            // the black of the tip begins on a slant
      dark = max(dark, sstep(0.00, 0.05, tip + 0.03 * (cloud - 0.5)));
      dark = max(dark, sstep(0.055, 0.02, d) * sstep(0.02, 0.10, p.y) * sstep(0.1, 0.3, p.x));    // the leading edge
    } else for (int i = 0; i < 3; i++) dark = max(dark, settle_fly_dot(p, cell + float2(0.045, 0.075 * float(1 - i)) * float2(i == 1 ? 1.4 : 1.0, 1.0), float2(0.030, 0.024), 0.3));
    dark = max(dark, sstep(0.011, 0.004, v) * (under ? 0.75 : 0.55));
    c = mix(c, black, dark);
    if (!hind) {
      float2 q = p - float2(0.735, 0.545), ax = normalize(float2(0.55, -0.80));
      float al = dot(q, ax), ac = dot(q, float2(-ax.y, ax.x));
      float band = sstep(0.050, 0.030, abs(ac)) * sstep(0.155, 0.125, abs(al)) * (0.35 + 0.65 * sstep(0.95, 0.70, mid));
      c = mix(c, white, band);
    }
    float dots = sstep(0.016, 0.008, abs(m - 0.045)) * sstep(0.42, 0.22, mid);
    c = mix(c, white, dots * 0.95);
  } else if (species == 1) {
    // a blue one: light caught in the scales, a black border, two small white marks near the tip
    float3 blue = mix(float3(0.020, 0.085, 0.36), float3(0.055, 0.19, 0.46), sstep(0.15, 0.80, root) * 0.8);
    c = mix(blue, float3(0.02, 0.05, 0.16), sstep(0.30, 0.02, root) * 0.75);
    float border = sstep(hind ? 0.13 : 0.17, hind ? 0.05 : 0.07, m - 0.02 * mid + 0.03 * (cloud - 0.5));
    if (!hind) border = max(border, max(sstep(0.62, 0.92, p.x + 0.30 * (p.y - 0.4)), sstep(0.055, 0.015, d) * sstep(0.05, 0.2, p.x)));
    else border = max(border, sstep(0.10, 0.02, p.x) * 0.8);
    c = mix(c, black, saturate(border + sstep(0.009, 0.003, v) * 0.45));
    if (!hind) c = mix(c, white, max(settle_fly_dot(p, float2(0.80, 0.58), float2(0.035, 0.026), 0.35), settle_fly_dot(p, float2(0.86, 0.45), float2(0.022, 0.020), 0.35)));
    c = mix(c, white * 0.9, sstep(0.014, 0.004, abs(m - 0.030)) * sstep(0.35, 0.15, mid) * 0.8);
    if (under) {
      // brown and grey like bark, with rows of eyes
      c = mix(float3(0.21, 0.135, 0.078), float3(0.115, 0.070, 0.042), sstep(0.35, 0.65, cloud));
      float wave = sin(m * 42.0 + 1.6 * cloud);
      c = mix(c, float3(0.42, 0.33, 0.22), sstep(0.55, 0.95, wave) * 0.55);
      c = mix(c, float3(0.50, 0.42, 0.31), sstep(0.03, 0.0, abs(m - 0.045)) * 0.6);
      for (int i = 1; i < veins; i++) {
        if (hind ? (i == 3 || i == 6) : (i != 2 && i != 5)) continue;
        float2 e = mix(mix(W.vein[i - 1].xy, W.vein[i].xy, 0.5), cell, 0.34);
        float r = hind ? 0.062 + 0.018 * sin(float(i) * 2.3) : 0.058, q = length(p - e) / r;
        c = mix(c, float3(0.66, 0.47, 0.16), sstep(1.12, 0.98, q));
        c = mix(c, black, sstep(0.80, 0.68, q));
        c = mix(c, float3(0.70, 0.76, 0.86), sstep(0.30, 0.16, length((p - e) / r + float2(0.12, -0.12))));
      }
    }
  } else {
    // a swallowtail: pale yellow and black, a blue haze over the hind wing's band and a red eye at its corner
    c = mix(float3(0.78, 0.62, 0.20), float3(0.82, 0.70, 0.34), cloud);
    if (under) c = mix(c, float3(0.88, 0.80, 0.50), 0.6);
    float dark = sstep(0.016, 0.006, v) * (hind ? 0.7 : 0.9);
    if (!hind) {
      dark = max(dark, sstep(0.36, 0.28, root + 0.18 * p.y) * (under ? 0.35 : 1.0));                                  // the root
      dark = max(dark, settle_fly_dot(p, cell * 0.98, float2(0.040, 0.085), 0.25));
      dark = max(dark, settle_fly_dot(p, cell * 0.72, float2(0.036, 0.075), 0.25));
      dark = max(dark, sstep(0.165, 0.145, m));
      dark = max(dark, sstep(0.045, 0.02, d) * sstep(0.1, 0.3, p.x) * sstep(0.0, 0.1, p.y));
    } else {
      dark = max(dark, sstep(0.21, 0.185, m) );
      dark = max(dark, sstep(0.13, 0.05, p.x) * 0.9);
      dark = max(dark, sstep(-0.74, -0.80, p.y));                                                          // the tail
    }
    c = mix(c, black, saturate(dark));
    // yellow moons along the border
    float moon = sstep(0.030, 0.020, abs(m - (hind ? 0.055 : 0.060))) * sstep(0.62, 0.42, mid);
    c = mix(c, float3(0.88, 0.74, 0.28), moon * sstep(-0.70, -0.62, hind ? p.y : 0.0));
    if (hind) {
      c = mix(c, float3(0.10, 0.22, 0.56), sstep(0.040, 0.012, abs(m - 0.135)) * sstep(0.75, 0.35, mid) * 0.85);
      float2 e = float2(0.155, -0.585);
      c = mix(c, black, settle_fly_dot(p, e, float2(0.085), 0.15));
      c = mix(c, float3(0.70, 0.085, 0.03), settle_fly_dot(p, e, float2(0.062), 0.2));
    }
  }
  // dusted with scales, a little darker along the folds
  c *= (0.86 + 0.28 * grain) * (0.93 + 0.07 * sstep(0.0, 0.02, v));
  // the fringe
  c = mix(c, mix(black * 2.0, white, sstep(0.45, 0.2, mid)) * 0.8, sstep(0.012, 0.004, m) * 0.5);
  out.write(float4(sqrt(max(c, 0.0)), saturate(0.5 + 0.5 * inside / SETTLE_FLY_EDGE)), id, uint(species * 4 + (hind ? 2 : 0) + (under ? 1 : 0)));
}

// ------------------------------------------------------------------ one butterfly
struct SettleFly {
  float4 at;        // xyz the middle of its chest, w half its wing span (points)
  float4 right;     // its own axes on the screen; w species
  float4 up;        // w the height of the edge it stands on (points)
  float4 ahead;     // w how much of it is there
  float4 wing;      // x left and y right wing's angle (0 flat, up positive), z how much the tips trail behind, w how far the fore wings are swept back
  float4 hind;      // the same for the hind wings
};
struct SettleFlyPart { float4 a; };   // x side (-1 left, 1 right), y 1 hind wing, z turned on by (blur), w its share
struct SettleFlyWingOut { float4 pos [[position]]; float2 uv; float3 n; float up; float3 q; float4 look [[flat]]; };

constant float4 SETTLE_FLY_BOX[2] = { float4(-0.03, -0.32, 1.09, 1.27), float4(-0.03, -1.06, 1.00, 1.34) };      // (the same in SettleButterfly.swift)
constexpr sampler settleWing(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));

inline float3 settle_fly_bend(float2 q, float a, float trail, float camber) {
  float x = max(q.x, 0.0), b = a + trail * x * 0.6, s = q.y - 0.2 * x;
  return float3(q.x * cos(b), x * sin(b) + camber * x * (0.16 - s * s), q.y);
}
vertex SettleFlyWingOut settle_fly_wing_vs(uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant SettleFly& U [[buffer(3)]],
                                           constant SettleFlyPart& P [[buffer(4)]]) {
  bool hind = P.a.y > 0.5;
  float2 uv = float2(float(vid % 13), float(vid / 13)) / 12.0;
  float4 box = SETTLE_FLY_BOX[hind ? 1 : 0];
  float2 q = box.xy + uv * box.zw;
  float4 w = hind ? U.hind : U.wing;
  float a = (P.a.x < 0.0 ? w.x : w.y) + P.a.z, sw = w.w;
  float cs = cos(sw), sn = sin(sw);
  float2x2 turn = float2x2(cs, -sn, sn, cs);                    // swept back: the tip goes toward the tail
  const float e = 0.02;
  float3 p0 = settle_fly_bend(turn * q, a, w.z, 0.35), px = settle_fly_bend(turn * (q + float2(e, 0.0)), a, w.z, 0.35), py = settle_fly_bend(turn * (q + float2(0.0, e)), a, w.z, 0.35);
  float3 n = normalize(cross(py - p0, px - p0));                  // out of the back
  // the wings are hinged a little off the middle of the chest
  float3 hinge = float3(0.045, 0.035, hind ? -0.055 : 0.03);
  p0 += hinge;
  p0.x *= P.a.x; n.x *= P.a.x;
  SettleFlyWingOut o;
  float3 at = U.at.xyz + (U.right.xyz * p0.x + U.up.xyz * p0.y + U.ahead.xyz * p0.z) * U.at.w;
  o.pos = settle_clip(at, F);
  o.uv = uv;
  o.n = U.right.xyz * n.x + U.up.xyz * n.y + U.ahead.xyz * n.z;
  o.up = at.y - U.up.w;
  o.q = float3(q, U.at.w);
  o.look = float4(U.right.w * 4.0 + (hind ? 2.0 : 0.0), U.ahead.w * P.a.w * F.more.x, U.right.w, a);
  return o;
}
fragment float4 settle_fly_wing_fs(SettleFlyWingOut in [[stage_in]], texture2d_array<float> T [[texture(0)]], constant SettleLight& L [[buffer(2)]]) {
  float3 N = normalize(in.n);
  bool under = N.z < 0.0;
  if (under) N = -N;
  uint layer = uint(in.look.x + 0.5);
  float4 A = T.sample(settleWing, in.uv, layer + (under ? 1 : 0)), B = T.sample(settleWing, in.uv, layer + (under ? 0 : 1));
  float d = (A.a - 0.5) * 2.0 * SETTLE_FLY_EDGE;
  float k = settle_cover(d) * in.look.y;
  if (k < 0.004) discard_fragment();
  float3 a = A.rgb * A.rgb, b = B.rgb * B.rgb;
  // scales lie a little uneven: a soft change of slope along the wing
  N = normalize(N + 0.10 * float3(sin(in.q.y * 9.0 + in.q.x * 3.0), cos(in.q.x * 7.0), 0.0));
  float3 col = settle_thin(a, sqrt(a * b) * 0.9, N, in.up, in.q.z * 0.45, L);
  // where the wing meets the body, and between closed wings, less light gets in
  float root = length(in.q.xy);
  col *= mix(0.5, 1.0, sstep(0.02, 0.30, root)) * (under ? 1.0 : mix(1.0, 0.62, sstep(0.9, 1.45, in.look.w)));
  // the blue is no pigment but the light itself, caught in the scales: brighter when it comes back the way it came
  if (in.look.z == 1.0 && !under) {
    float3 H = normalize(L.keyDir.xyz + float3(0.0, 0.0, 1.0)), S = normalize(L.rimDir.xyz + float3(0.0, 0.0, 1.2));
    float blue = saturate((a.b - a.r) * 2.0), h = pow(saturate(dot(N, H)), 5.0), s = pow(saturate(dot(N, S)), 7.0);
    col += blue * (a * 0.9 + float3(0.0, 0.03, 0.05)) * (L.keyCol.rgb * h * 0.32 + L.rimCol.rgb * s * 0.55);
  }
  return float4(col * k, k);
}

// ------------------------------------------------------------------ its body: a furry chest, a slim tail, a small head
struct SettleFlyBodyOut { float4 pos [[position]]; float3 n; float up; float2 q; float4 look [[flat]]; float size [[flat]]; };
constant int SETTLE_FLY_RINGS = 17;
//                                       along (half spans), how thick, how far up
constant float3 SETTLE_FLY_BODY[17] = { float3(-0.500, 0.004, -0.050), float3(-0.470, 0.026, -0.048), float3(-0.400, 0.040, -0.040), float3(-0.300, 0.050, -0.028), float3(-0.200, 0.052, -0.018),
  float3(-0.120, 0.042, -0.008), float3(-0.085, 0.052, 0.000), float3(-0.030, 0.080, 0.004), float3(0.040, 0.088, 0.006), float3(0.110, 0.078, 0.004), float3(0.160, 0.052, 0.000),
  float3(0.185, 0.044, -0.002), float3(0.205, 0.058, -0.004), float3(0.240, 0.066, -0.006), float3(0.275, 0.058, -0.010), float3(0.300, 0.036, -0.014), float3(0.312, 0.003, -0.016) };
vertex SettleFlyBodyOut settle_fly_body_vs(uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant SettleFly& U [[buffer(3)]]) {
  int i = int(vid / 13), j = int(vid % 13);
  float3 r = SETTLE_FLY_BODY[i], b = SETTLE_FLY_BODY[max(i - 1, 0)], f = SETTLE_FLY_BODY[min(i + 1, 16)];
  float a = float(j) / 12.0 * 6.2831853, s = -(f.y - b.y) / max(f.x - b.x, 1e-3);
  float3 n = normalize(float3(cos(a), sin(a), s)), p = float3(cos(a) * r.y, sin(a) * r.y + r.z, r.x);
  SettleFlyBodyOut o;
  float3 at = U.at.xyz + (U.right.xyz * p.x + U.up.xyz * p.y + U.ahead.xyz * p.z) * U.at.w;
  o.pos = settle_clip(at, F);
  o.n = U.right.xyz * n.x + U.up.xyz * n.y + U.ahead.xyz * n.z;
  o.up = at.y - U.up.w;
  o.q = float2(p.z, sin(a));
  o.look = float4(U.right.w, U.ahead.w * F.more.x, 0.0, 0.0); o.size = U.at.w;
  return o;
}
fragment float4 settle_fly_body_fs(SettleFlyBodyOut in [[stage_in]], constant SettleLight& L [[buffer(2)]]) {
  float3 N = normalize(in.n);
  float z = in.q.x, back = in.q.y;
  int kind = int(in.look.x + 0.5);
  float3 dark = float3(0.030, 0.022, 0.018);
  float3 fur = kind == 0 ? float3(0.070, 0.045, 0.030) : kind == 1 ? float3(0.075, 0.085, 0.120) : float3(0.055, 0.045, 0.030);
  float3 tail = kind == 0 ? float3(0.46, 0.19, 0.055) : kind == 1 ? float3(0.13, 0.11, 0.10) : float3(0.62, 0.52, 0.20);
  float rings = 0.5 + 0.5 * cos(z * 120.0), w = fwidth(z) * 120.0;
  float3 c = mix(tail * mix(0.62, 1.0, mix(rings, 0.5, sstep(1.5, 5.0, w))), dark, sstep(0.15, 0.75, back) * (kind == 2 ? 0.95 : 0.55));
  c = mix(c, fur, sstep(-0.115, -0.085, z));
  c = mix(c, dark, sstep(0.17, 0.195, z));
  c = mix(c, float3(0.75, 0.72, 0.66), kind == 0 ? sstep(0.16, 0.05, abs(z - 0.19) * 8.0) * 0.5 : 0.0);
  float3 col = settle_lit(c, N, in.up, in.size * 0.3, L);
  // hairs along its outline catch the light
  col += (fur + 0.03) * pow(1.0 - saturate(N.z), 2.0) * (L.ambTop.rgb + L.rimCol.rgb * 0.25) * 0.5;
  float k = in.look.y;
  return float4(col * k, k);
}

// ------------------------------------------------------------------ feelers and legs
struct SettleFlyHair { float4 a, b; };      // from, to: xyz in points, w how thick there
struct SettleFlyHairOut { float4 pos [[position]]; float3 q; float2 ends [[flat]]; float3 col [[flat]]; float k; };
vertex SettleFlyHairOut settle_fly_hair_vs(const device SettleFlyHair* H [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                           constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]], constant SettleFly& U [[buffer(3)]]) {
  SettleFlyHair h = H[iid];
  bool end = (vid & 2) != 0;
  float side = (vid & 1) ? 1.0 : -1.0, half_;
  float4 p = end ? h.b : h.a;
  float2 d = h.b.xy - h.a.xy;
  float len = length(d); d = len > 1e-4 ? d / len : float2(1.0, 0.0);
  float k = settle_line(p.w, F, half_);
  float wide = (half_ + 1.0) / F.size.z;
  SettleFlyHairOut o;
  // (in pixels; the ends are round)
  float px = F.size.z, past = end ? len * px + half_ + 1.0 : -half_ - 1.0;
  o.pos = settle_clip(float3(h.a.xy + d * past / px + float2(-d.y, d.x) * side * wide, p.z), F);
  o.q = float3(side * (half_ + 1.0), past, half_);
  o.ends = float2(0.0, len * px);
  float3 N = normalize(float3(-d.y, abs(d.x), 0.8));
  o.col = settle_lit(float3(0.040, 0.028, 0.022), N, p.y - U.up.w, 6.0, L);
  o.k = k * U.ahead.w * F.more.x;
  return o;
}
fragment float4 settle_fly_hair_fs(SettleFlyHairOut in [[stage_in]]) {
  float k = saturate(in.q.z - length(float2(in.q.x, in.q.y - clamp(in.q.y, in.ends.x, in.ends.y))) + 0.5) * in.k;
  return float4(in.col * k, k);
}
