// Clawper — fireflies on your windows (SettleFirefly.swift): small dull beetles, brown and ochre, with a lamp in the tail that breathes. The
// lamp lights the beetle itself, its legs, whoever sits next to it and the bit of edge it stands on, and hardly anything else.
//
// A beetle's own measures are points at its usual size: x ahead, y up from its feet, z to its right.

struct SettleGlow {
  float4 at;        // xyz where its feet are (points), w how large
  float4 way;       // x which way it looks (0 at us, a quarter turn to the right), y nose up, z how far the wing cases are open, w how much of it is there
  float4 light;     // x its lamp now, y what comes from the others on its left, z on its right, w the height of the edge
  float4 more;      // x 1 out in the night, 0 near its place
};
constant float3 SETTLE_GLOW_LAMP = float3(0.80, 0.80, 0.20);       // honey and green
constant float2 SETTLE_GLOW_TAIL = float2(-5.0, 2.7);

struct SettleGlowOut { float4 pos [[position]]; float2 q; uint i [[flat]]; };
vertex SettleGlowOut settle_glow_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant SettleFrame& F [[buffer(1)]], constant SettleGlow* G [[buffer(3)]]) {
  float2 s = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
  SettleGlowOut o;
  o.q = float2(0.0, 5.0) + s * 24.0;
  o.pos = settle_clip(G[iid].at.xyz + float3(o.q * G[iid].at.w, 0.0), F);
  o.i = iid;
  return o;
}
// Straight through a rounded body: how much of the pixel it covers, and its surface there. o, d: the line of sight in the beetle's own axes.
struct SettleGlowHit { float k; float3 p, n; };
inline SettleGlowHit settle_glow_hit(float3 o, float3 d, float3 c, float3 r) {
  float3 a = (o - c) / r, b = d / r;
  float bb = dot(b, b), t = -dot(a, b) / bb, h = max(dot(a, a) - t * t * bb, 0.0), e = sqrt(h);
  SettleGlowHit H;
  H.k = saturate((1.0 - e) / max(fwidth(e), 1e-4) + 0.5);
  float3 s = a + b * (t - sqrt(max(1.0 - h, 0.0) / bb));
  H.p = s * r + c; H.n = normalize(s / r);
  return H;
}
fragment float4 settle_glow_fs(SettleGlowOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]], constant SettleGlow* G [[buffer(3)]]) {
  SettleGlow g = G[in.i];
  float cy = cos(g.way.x), sy = sin(g.way.x), cp = cos(g.way.y), sp = sin(g.way.y), open = g.way.z, size = g.at.w;
  // its axes on the screen
  float3 ahead = float3(sy * cp, sp, cy * cp), up = float3(-sy * sp, cp, -cy * sp), side = cross(ahead, up);
  float3 mid = float3(0.0, 3.0, 0.0), v = float3(in.q, 0.0) - mid;             // (it turns about its middle)
  float3 o = float3(dot(v, ahead), dot(v, up), dot(v, side)) + mid, d = float3(-ahead.z, -up.z, -side.z);
  float level = g.light.x;
  float3 glow = SETTLE_GLOW_LAMP * level;
  float4 out = float4(0.0);

  // wings in flight: a blur on both sides
  if (open > 0.05) for (int i = 0; i < 2; i++) {
    float s = i == 0 ? -1.0 : 1.0;
    SettleGlowHit w = settle_glow_hit(o, d, float3(-0.6, 5.8 + 1.4 * open, s * 4.8), float3(2.3, 2.6, 4.4));
    float a = w.k * 0.13 * open;
    out = float4(out.rgb * (1.0 - a) + (L.ambTop.rgb * 0.5 + L.rimCol.rgb * 0.2 + glow * 0.16) * a, out.a * (1.0 - a) + a);
  }
  // from the back to the front: belly with the lamp at its end, head, the shield behind it, the two wing cases
  for (int i = 0; i < 6; i++) {
    float3 c, r, col = float3(0.045, 0.030, 0.022);
    float own = 0.0, s = i == 4 ? sign(d.z) : -sign(d.z);
    if (s == 0.0) s = 1.0;
    if (i == 0) { c = float3(-2.1, 2.9, 0.0); r = float3(4.6, 2.0, 2.2); }
    else if (i == 1) { c = float3(5.7, 2.9, 0.0); r = float3(1.25, 1.10, 1.45); }
    else if (i == 2) { c = float3(4.0, 3.6, 0.0); r = float3(2.1, 1.65, 2.25); }
    else if (i == 3) { if (open > 0.02) continue; c = float3(-0.5, 3.85, 0.0); r = float3(4.4, 2.05, 2.5); }
    else { if (open <= 0.02) continue; c = float3(-0.5 + 0.9 * open, 3.85 + 2.2 * open, s * (0.8 + 2.4 * open)); r = float3(4.4 - 1.4 * open, 2.05, 1.9 - 0.6 * open); }
    SettleGlowHit h = settle_glow_hit(o, d, c, r);
    if (h.k <= 0.0) continue;
    if (i == 0) {
      own = sstep(-2.9, -3.8, h.p.x);                              // the lamp: two pale rings of the belly
      col = mix(float3(0.070, 0.045, 0.032), float3(0.34, 0.30, 0.17) * (0.85 + 0.15 * sstep(0.10, 0.30, abs(h.p.x + 4.9))), own);
    } else if (i == 2) col = mix(float3(0.33, 0.185, 0.085), float3(0.060, 0.036, 0.026), sstep(1.0, 0.5, length((h.p.xz - float2(4.2, 0.0)) / float2(1.5, 0.95))));
    else if (i >= 3) {
      // matt cases with a pale rim and a seam down the middle
      float z = i == 3 ? abs(h.p.z) / r.z : abs(h.p.z - c.z) / r.z;
      col = mix(float3(0.075, 0.052, 0.040), float3(0.25, 0.185, 0.105), max(sstep(0.70, 0.95, z), i == 3 ? 0.6 * sstep(0.10, 0.02, z) : 0.0));
      col *= 0.9 + 0.2 * vnoise(h.p.xz * float2(0.9, 3.0) + float(in.i) * 7.0);
    }
    float3 N = normalize(ahead * h.n.x + up * h.n.y + side * h.n.z);
    float3 lit = settle_lit(col, N, g.at.y + in.q.y * size - g.light.w, 6.0 * size, L);
    // its own lamp from behind and below, and what the others send over
    float3 to = float3(SETTLE_GLOW_TAIL, 0.0) - h.p;
    float far = dot(to, to), near = saturate(dot(h.n, to) / sqrt(max(far, 0.01)) * 0.6 + 0.4);
    lit += col * glow * 3.4 * near * near / (1.0 + far * 0.16) * (1.0 - own);
    lit += col * SETTLE_GLOW_LAMP * (g.light.y * saturate(-N.x * 0.7 + 0.3) + g.light.z * saturate(N.x * 0.7 + 0.3));
    // light from inside: strongest in the middle of the rings, not a white hole
    lit += glow * own * (0.22 + 0.86 * pow(saturate(N.z), 1.5));
    out = float4(lit * h.k + out.rgb * (1.0 - h.k), h.k + out.a * (1.0 - h.k));
  }
  // out in the night there is little more to see of it than its lamp
  float far_ = g.more.x;
  out *= 1.0 - 0.72 * far_;
  // the little it lights around it: the air close to the lamp, and the edge it stands on
  float3 tail = mid + ahead * (SETTLE_GLOW_TAIL.x) + up * (SETTLE_GLOW_TAIL.y - mid.y);
  float2 q = in.q - tail.xy;
  float r = length(q), end = sstep(23.0, 8.0, length(in.q - float2(0.0, 5.0)));
  float3 air = SETTLE_GLOW_LAMP * float3(0.95, 1.0, 0.8) * level * (0.13 * exp(-r * r / 20.0) + 0.034 * exp(-r / 4.8) + far_ * (1.5 * exp(-r * r / 5.0) + 0.12 * exp(-r / 3.6))) * end;
  float above = g.at.y + in.q.y * size - g.light.w;
  float ledge = sstep(2.4, 0.2, above) * exp(-q.x * q.x / 60.0) * sstep(9.0, 2.0, tail.y + (g.at.y - g.light.w)) * end;
  air += float3(0.62, 0.62, 0.42) * SETTLE_GLOW_LAMP * level * 0.30 * ledge;
  out.rgb += air * (1.0 - out.a * 0.8);
  return out * g.way.w * F.more.x;
}

// ------------------------------------------------------------------ legs and feelers
struct SettleGlowHair { float4 a, b; };      // from, to: xy in points, z the lamp's light there, w how thick
struct SettleGlowHairOut { float4 pos [[position]]; float3 q; float len [[flat]]; float3 col; float k; };
vertex SettleGlowHairOut settle_glow_hair_vs(const device SettleGlowHair* H [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                             constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]]) {
  SettleGlowHair h = H[iid];
  bool end = (vid & 2) != 0;
  float s = (vid & 1) ? 1.0 : -1.0, half_, px = F.size.z;
  float4 p = end ? h.b : h.a;
  float2 d = h.b.xy - h.a.xy;
  float len = length(d); d = len > 1e-4 ? d / len : float2(1.0, 0.0);
  float k = settle_line(p.w, F, half_), past = end ? len * px + half_ + 1.0 : -half_ - 1.0;
  SettleGlowHairOut o;
  o.pos = settle_clip(float3(h.a.xy + d * past / px + float2(-d.y, d.x) * s * (half_ + 1.0) / px, 0.0), F);
  o.q = float3(s * (half_ + 1.0), past, half_); o.len = len * px;
  float3 c = float3(0.050, 0.034, 0.026);
  o.col = settle_lit(c, normalize(float3(-d.y, abs(d.x), 0.8)), 2.0, 6.0, L) + c * SETTLE_GLOW_LAMP * p.z * 1.6;
  o.k = k * F.more.x;
  return o;
}
fragment float4 settle_glow_hair_fs(SettleGlowHairOut in [[stage_in]]) {
  float k = saturate(in.q.z - length(float2(in.q.x, in.q.y - clamp(in.q.y, 0.0, in.len))) + 0.5) * in.k;
  return float4(in.col * k, k);
}
