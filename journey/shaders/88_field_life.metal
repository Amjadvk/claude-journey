// The Forgotten Field: egret, frog, buffalo, butterflies and dragonflies (FieldLife.swift), the fireflies, and the beam of the car's old lamp in the mist.
struct FieldLifeV { float4 at, n, col; };
// (centroid: at the edge of something thin the colour must not run on beyond it)
struct FieldLifeO { float4 pos [[position]]; float3 w [[centroid_perspective]]; float3 n [[centroid_perspective]]; float4 col [[centroid_perspective]]; float solid [[centroid_perspective]]; };
vertex FieldLifeO field_life_vs(uint i [[vertex_id]], const device FieldLifeV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], constant float4x4* M [[buffer(4)]]) {
  FieldLifeV v = V[i]; int part = int(v.at.w + 0.5);
  FieldLifeO o; o.col = v.col; o.solid = v.n.w;
  if (part < 100) { o.w = (M[part] * float4(v.at.xyz, 1.0)).xyz; o.n = (M[part] * float4(v.n.xyz, 0.0)).xyz; }
  else {
    // a tube along four points; what lies level across the animal lies level across the tube
    float4x4 m = M[part - 100]; float s = v.at.z, r = 1.0 - s;
    float4 p = m[0] * (r * r * r) + m[1] * (3.0 * r * r * s) + m[2] * (3.0 * r * s * s) + m[3] * (s * s * s);
    float3 t = normalize(((m[1] - m[0]) * (r * r) + (m[2] - m[1]) * (2.0 * r * s) + (m[3] - m[2]) * (s * s)).xyz + float3(1e-6, 0.0, 0.0)), across = normalize(M[0][0].xyz + 0.31 * M[0][2].xyz + 1e-6);
    float3 x = normalize(across - t * dot(across, t)), y = cross(t, x);
    o.n = x * v.n.x + y * v.n.y; o.w = p.xyz + (x * v.at.x + y * v.at.y) * max(p.w, 0.62 * C.viewport.w * distance(p.xyz, C.camPos.xyz));      // (a thin leg far off keeps its pixel)
  }
  o.pos = C.viewProj * float4(o.w, 1.0); if (v.col.w < 0.0) o.pos.z -= 0.00012 * o.pos.w;             // (its shade lies on whatever is there)
  return o;
}
fragment float4 field_life_fs(FieldLifeO in [[stage_in]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], depth2d<float> shade [[texture(5)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  if (in.col.w < 0.0) return float4(0.0, 0.0, 0.0, abs(in.solid));               // (its shade)
  float3 N = normalize(in.n + 1e-6), e = normalize(in.w - C.camPos.xyz); if (in.solid < 0.0 && dot(N, e) > 0.0) N = -N;
  float cover = abs(in.solid), gloss = in.col.w, nl = dot(N, F.sun.xyz), sun = field_sunlit(in.w + N * 0.02, F, shade), l = dot(in.col.rgb, float3(0.30, 0.50, 0.20));
  float3 base = mix(in.col.rgb, l * float3(0.86, 1.01, 1.06), 0.75 * F.sun.w) * mix(1.0, 0.82, F.up.w * (1.0 - F.down.w));
  // the green closes over what stands in it: there only what comes through the leaves
  float open = mix(0.30, 1.0, sstep(0.05, 0.55, in.w.y));
  float3 light = (mix(F.down.rgb * 1.6, F.up.rgb, sstep(-0.95, 0.75, N.y)) + field_low(N, F)) * open + F.sunCol.rgb * sun * open * (saturate(nl * 0.85 + 0.15) + (in.solid < 0.0 ? 0.45 * saturate(-nl) : 0.0)) + (in.solid < 0.0 ? 0.30 * F.up.rgb * saturate(0.4 - N.y) : float3(0.0)) + field_lamp(in.w, N, F);
  float f = pow(1.0 - saturate(-dot(N, e)), 4.0), shine = pow(saturate(dot(N, normalize(F.sun.xyz - e))), mix(8.0, 90.0, gloss)) * gloss * gloss;
  float3 c = base * light + (F.sunCol.rgb * sun * shine * 0.35 + F.up.rgb * f * 0.30 * gloss * saturate(N.y + 0.4)) * open;
  return float4(field_air(c, in.w, C, F, A, SV), cover);
}

// ---- fireflies: each sails slowly over the rice, dark most of the time, and flashes once or twice
struct FieldFlyO { float4 pos [[position]]; float2 uv; float lit; };
vertex FieldFlyO field_fly_vs(uint v [[vertex_id]], uint i [[instance_id]], constant float& much [[buffer(0)]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]]) {
  float t = C.camPos.w; int n = int(i); float4 h = float4(hash3i(int3(n, 1, 0), 401u), hash3i(int3(n, 2, 0), 401u), hash3i(int3(n, 3, 0), 401u), hash3i(int3(n, 4, 0), 401u));
  float b = (h.x * 2.0 - 1.0) * 1.35, d = 2.6 + 24.0 * h.y * h.y, a = t * (0.16 + 0.16 * h.z) + h.w * 60.0;
  float3 w = float3(sin(b) * d, 0.66 + 0.60 * h.z, 6.15 - cos(b) * d) + float3(sin(a) + 0.4 * sin(a * 2.7), 0.22 * sin(a * 1.7 + 1.0), cos(a * 0.8) + 0.4 * cos(a * 2.3)) * (0.5 + 0.04 * d);
  // the flash: up at once, down slowly; every second one gives two
  float beat = t / mix(3.6, 7.0, h.w) + h.z * 9.0, s = fract(beat) * mix(3.6, 7.0, h.w), again = h.x > 0.5 ? 0.55 : 90.0;
  float lit = sstep(0.0, 0.07, s) * exp(-max(s - 0.07, 0.0) * 5.5) + sstep(again, again + 0.07, s) * exp(-max(s - again - 0.07, 0.0) * 5.5) * 0.8;
  FieldFlyO o; o.uv = float2(v & 1, v >> 1) * 2.0 - 1.0; o.lit = lit * step(h.y * 0.999, much) * exp(-d * F.air.x * 0.02);
  float4 p = C.viewProj * float4(w, 1.0); float r = max(0.0125, 3.2 * C.viewport.w * p.w);
  if (o.lit < 0.004) { o.pos = float4(0.0, 0.0, -1.0, 0.0); return o; }
  p.xy += o.uv * r * float2(length(float3(C.viewProj[0][0], C.viewProj[1][0], C.viewProj[2][0])), length(float3(C.viewProj[0][1], C.viewProj[1][1], C.viewProj[2][1]))); o.pos = p;
  return o;
}
fragment float4 field_fly_fs(FieldFlyO in [[stage_in]]) {
  float r = length(in.uv); if (r > 1.0) discard_fragment();
  return float4(float3(0.62, 0.80, 0.16) * in.lit * (0.95 * sstep(0.42, 0.12, r) + 0.10 * (1.0 - r) * (1.0 - r)), 0.0);
}

// ---- the old lamp: its weak beam hangs in the mist
struct FieldLitO { float4 pos [[position]]; float2 ndc; };
vertex FieldLitO field_lit_vs(uint v [[vertex_id]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]]) {
  // a box round the lamp and round the end of its beam
  float3 far = F.lamp.yzw + field_lampWay(F) * 2.7; float4 a = C.viewProj * float4(F.lamp.yzw, 1.0), b = C.viewProj * float4(far, 1.0); float2 scale = float2(length(float3(C.viewProj[0][0], C.viewProj[1][0], C.viewProj[2][0])), length(float3(C.viewProj[0][1], C.viewProj[1][1], C.viewProj[2][1])));
  float wa = max(a.w, 0.4), wb = max(b.w, 0.4); float2 lo = min(a.xy / wa - scale * 0.32 / wa, b.xy / wb - scale * 1.25 / wb), hi = max(a.xy / wa + scale * 0.32 / wa, b.xy / wb + scale * 1.25 / wb);
  FieldLitO o; o.ndc = mix(clamp(lo, -1.0, 1.0), clamp(hi, -1.0, 1.0), float2(v & 1, v >> 1)); o.pos = float4(o.ndc, 0.0, 1.0); return o;
}
fragment float4 field_lit_fs(FieldLitO in [[stage_in]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], texture2d<float> V [[texture(7)]]) {
  float4 end = C.invViewProj * float4(in.ndc, 1.0, 1.0); float3 d = normalize(end.xyz / end.w - C.camPos.xyz), L = F.lamp.yzw;
  // along the ray, where it passes the lamp, down to the leaves
  float mid = dot(L - C.camPos.xyz, d), from = max(0.6, mid - 3.2), to = mid + 0.9; if (d.y < -0.01) to = min(to, (0.34 - C.camPos.y) / d.y);
  if (to <= from) return float4(0.0);
  const int n = 20; float step_ = (to - from) / float(n), sum = 0.0, dither = fract(52.9829189 * fract(dot(in.pos.xy, float2(0.06711056, 0.00583715))));
  for (int i = 0; i < n; i++) {
    float3 p = C.camPos.xyz + d * (from + (float(i) + dither) * step_);
    float thick = V.sample(fieldTile, p.xz * 0.21 + float2(C.camPos.w * 0.006, p.y * 0.3)).x;
    // (only the beam itself, and no further than the mist carries it: it is gone before the box ends, on every screen alike)
    float3 q = p - L; float l = length(q) + 1e-4; if (l > 2.7) continue;
    sum += F.lamp.x * F.calm.z * 1.6 * sstep(0.88, 0.99, dot(q, field_lampWay(F)) / l) * sstep(2.7, 0.9, l) / (l * l + 0.13) * exp(-max(p.y - 0.2, 0.0) * 1.1) * (0.35 + 1.3 * thick * thick);
  }
  return float4(float3(1.0, 0.68, 0.29) * sum * step_ * 0.095 * saturate(F.air.x * 1.4), 0.0);
}
