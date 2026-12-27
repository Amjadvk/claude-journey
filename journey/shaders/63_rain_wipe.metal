// Rainy window: what a hand or a dragged window leaves on the misted glass. Worked out small, once per picture, from the trail that Stir keeps:
// how clear the glass is, the bead of water pushed up along the edge, and the drops that gather in it.

struct RainRub { float cov, fresh; };         // how much of it was wiped round here, how lately (1 now … 0 long ago)
// `s` in screen heights, `wide` how far round it to look: an old edge is a soft one
inline RainRub rain_rub(float2 s, float wide, texture2d<float> dye, float asp) {
  // nobody wipes along a ruler: the edge wavers
  s += (float2(vnoise(s * 19.0), vnoise(s * 19.0 + 40.0)) - 0.5) * 0.020 + (float2(vnoise(s * 47.0 + 9.0), vnoise(s * 47.0 + 71.0)) - 0.5) * 0.009;
  float cov = 0.0, sum = 1e-4, most = 0.0;
  for (int i = 0; i < 19; i++) {
    float r = i == 0 ? 0.0 : i < 7 ? 0.45 : 1.0, a = float(i) * 1.0471976 * (i < 7 ? 1.0 : 0.5), w = i < 7 ? 1.0 : 0.7;
    float y = stir_trail((s + float2(cos(a), sin(a)) * r * wide) / float2(asp, 1.0), dye).y, b = sstep(0.10, 0.34, y);
    cov += b * w; sum += w; most = max(most, y);
  }
  RainRub o; o.fresh = most; o.cov = cov / sum;
  return o;
}
inline float rain_rubAge(float fresh) { return -log((fresh + 0.133) / 1.133) / 0.03; }        // seconds (how Stir lets it fade)

kernel void rain_wipe(texture2d<float, access::write> out [[texture(0)]], constant Desk& D [[buffer(13)]], texture2d<float> dye [[texture(14)]], uint2 id [[thread_position_in_grid]]) {
  float2 size = float2(out.get_width(), out.get_height()), uv = (float2(id) + 0.5) / size + D.screen.xy, k = float2(D.info.w, 1.0), s = uv * k;
  // (nearly everywhere nothing was wiped)
  float any = 0.0;
  for (int i = 0; i < 9; i++) any = max(any, stir_trail(uv + float2(i % 3 - 1, i / 3 - 1) * 0.034 / k, dye).y);
  if (any < 0.03) { out.write(float4(0.0), id); return; }
  RainRub n = rain_rub(s, 0.0085, dye, k.x), far = rain_rub(s, 0.034, dye, k.x);
  float fresh = max(n.fresh, far.fresh), age = rain_rubAge(fresh), old = sstep(3.0, 17.0, age), cov = mix(n.cov, far.cov, old);
  // it mists over again from the edges inward and in broad soft patches
  float patch = vnoise(s * 13.0 + 5.0) * 0.62 + vnoise(s * 31.0 + 17.0) * 0.38;
  float at = 0.50 + old * 0.24 * (patch - 0.35), soft = mix(0.26, 0.34, old);
  float hand = sstep(at - soft, at + soft, cov) * sstep(-0.13, 0.13, fresh - mix(0.16, 0.44, patch));
  // the water pushed aside: a bead just outside, thick here and thin there, drawn into drops before long
  const float e = 0.0030;
  float2 g = float2(rain_rub(s + float2(e, 0.0), 0.0085, dye, k.x).cov - n.cov, rain_rub(s + float2(0.0, e), 0.0085, dye, k.x).cov - n.cov);
  float2 away = -g / max(length(g), 1e-3);            // (y down)
  float thick = (0.40 + 0.60 * saturate(away.y * 0.7 + 0.5)) * sstep(0.33, 0.66, vnoise(s * 24.0 + 3.0) * 0.6 + vnoise(s * 60.0 + 8.0) * 0.4) * sstep(13.0, 3.0, age) * sstep(0.01, 0.05, length(g));
  float t = clamp((n.cov - 0.28) / 0.30, -1.2, 1.2);
  out.write(float4(hand, sstep(1.0, 0.10, abs(t)) * thick, away * t * thick), id);
}

// where on the pane that is
inline float2 rain_onPane(float2 uv, constant Cam& C, constant Desk& D) {
  float2 ndc = float2((uv.x - D.screen.x) * 2.0 - 1.0, 1.0 - (uv.y - D.screen.y) * 2.0);
  float4 q = C.invViewProj * float4(ndc, 0.5, 1.0); float3 d = q.xyz / q.w - C.camPos.xyz;
  return abs(d.z) < 1e-5 || -C.camPos.z / d.z < 0.0 ? float2(9.0) : C.camPos.xy - d.xy * C.camPos.z / d.z;
}
constant int2 RAIN_RIM = int2(92, 52);        // = in Rain.swift
// Drops along that edge: most and biggest below, where the water runs together. Each looks for the edge nearest to its own place.
kernel void rain_rim(device RainDrop* out [[buffer(0)]], constant Cam& C [[buffer(1)]], constant Desk& D [[buffer(13)]], texture2d<float> dye [[texture(14)]], uint i [[thread_position_in_grid]]) {
  int2 c = int2(int(i) % RAIN_RIM.x, int(i) / RAIN_RIM.x);
  RainDrop o; o.a = float4(9.0, 9.0, 0.0, 0.0); o.b = float4(0.0);
  float h = hash2i(c + int2(3, 90)), h2 = hash2i(c + int2(51, 7)), asp = D.info.w;
  float2 cell = float2(asp, 1.0) / float2(RAIN_RIM), s = (float2(c) + 0.5 + 0.7 * (float2(hash2i(c), hash2i(c + int2(17, 31))) - 0.5)) * cell, s0 = s, g = float2(0.0, 1.0);
  RainRub r = rain_rub(s, 0.0085, dye, asp), far = rain_rub(s, 0.034, dye, asp);
  if (far.cov > 0.02) {
    const float e = 0.0035;
    for (int k = 0; k < 4; k++) {
      g = float2(rain_rub(s + float2(e, 0.0), 0.0085, dye, asp).cov - rain_rub(s - float2(e, 0.0), 0.0085, dye, asp).cov, rain_rub(s + float2(0.0, e), 0.0085, dye, asp).cov - rain_rub(s - float2(0.0, e), 0.0085, dye, asp).cov) / (2.0 * e);
      if (dot(g, g) < 4.0) { g = (far.cov > 0.5 ? -1.0 : 1.0) * float2(0.0, -40.0); s.y += 0.006 * (r.cov > 0.30 ? 1.0 : -1.0); }
      else s -= clamp((r.cov - 0.30) / dot(g, g), -0.0006, 0.0006) * g;
      r = rain_rub(s, 0.0085, dye, asp);
    }
    float down = -g.y / max(length(g), 1e-3), age = rain_rubAge(max(far.fresh, r.fresh)), many = down > 0.0 ? mix(0.20, 0.72, sstep(0.1, 0.8, down)) : 0.14;
    float there = sstep(0.13, 0.05, abs(r.cov - 0.30)) * sstep(0.72, 0.55, length((s - s0) / cell)) * step(h, many) * sstep(0.15, 0.9, age) * sstep(19.0 + 6.0 * h2, 11.0 + 5.0 * h2, age);
    if (there > 0.01) {
      float size = mix(0.0017, 0.0026, h2) + 0.0046 * saturate(down) * h2 * h2;
      s.y += size * 0.8 * saturate(down);
      o.a = float4(rain_onPane(s / float2(asp, 1.0), C, D), size * there, fract(h * 7.7));
      o.b = float4((h2 - 0.5) * 0.12, (h - 0.5) * 0.12, 0.02, 2.0);
    }
  }
  out[i] = o;
}
