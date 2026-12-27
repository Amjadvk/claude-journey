// The paper hat of New Year's Eve (PartyHat.swift). lpos: in the hat's own measure, its axis up, 0 at its edge
vertex MOut hat_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]]) {
  MVert m = V[vid];
  MOut o;
  float4 w = U.model * float4(m.pos.xyz, 1.0);
  o.pos = C.viewProj * w;
  o.wpos = w.xyz;
  o.wn = (U.model * float4(m.nrm.xyz, 0.0)).xyz;
  o.lpos = m.pos.xyz;
  o.ln = float3(m.nrm.w, m.nrm.y, 0.0);       // x: the way round it
  o.part = m.pos.w;
  return o;
}
fragment float4 hat_fs(MOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]], constant Rig& R [[buffer(3)]]) {
  float3 V = normalize(C.camPos.xyz - in.wpos), Ng = normalize(in.wn), p = in.lpos;
  bool inside = dot(Ng, V) < 0.0;
  if (inside) Ng = -Ng;
  float3 N = Ng, alb;
  float ao = 1.0, wrap = 0.40, a = in.ln.x, h = p.y / 0.30;
  const float3 teal = float3(0.022, 0.165, 0.185), cream = float3(0.80, 0.70, 0.52), gold = float3(0.80, 0.42, 0.075);
  if (in.part < 0.5) {
    // printed paper, rolled up: stripes that wind round it, a fine gold line at each edge, and the seam where it is glued
    float s = a / 6.2831853 * 5.0 + h * 1.35, f = abs(fract(s) - 0.5) * 2.0, aa = clamp(fwidth(s) * 2.0, 0.002, 0.5);
    float band = sstep(0.5 - aa, 0.5 + aa, f), line = sstep(0.075 + aa, 0.075, abs(f - 0.5)) * sstep(0.9, 0.3, aa);
    alb = mix(cream, teal, band);
    alb = mix(alb, gold, line * 0.85);
    float seam = a - 4.0;
    ao *= 1.0 - 0.35 * sstep(0.05, 0.0, seam) * step(0.0, seam);
    alb *= 0.93 + 0.14 * vnoise3(p * 160.0);
    if (inside) { alb = cream * 0.6; ao *= 0.35; }
    ao *= mix(0.55, 1.0, sstep(0.10, 0.20, h)) * mix(1.0, 0.72, sstep(0.86, 0.97, h));      // above the ruffle, below the pompom
  } else if (in.part < 1.5) {
    // crepe paper: fine wrinkles along the folds, and light comes through it
    float fold = 0.5 + 0.5 * cos(a * 26.0);
    alb = cream * float3(1.04, 1.02, 0.98) * (0.90 + 0.16 * vnoise(float2(a * 150.0, p.y * 60.0)));
    ao *= mix(0.50, 1.0, fold) * mix(0.60, 1.0, sstep(-0.012, 0.022, p.y));
    wrap = 0.75;
  } else {
    // wool
    float3 q = p * 330.0;
    float n = vnoise3(q), m = vnoise3(p * 120.0);
    N = normalize(Ng + (float3(n, vnoise3(q + 17.0), vnoise3(q + 41.0)) - 0.5) * 0.9);
    alb = gold * float3(1.10, 1.22, 1.6) * (0.55 + 0.75 * m);
    ao *= 0.55 + 0.6 * n;
    wrap = 0.65;
  }
  float3 col = litSurface(alb, N, Ng, V, R, ao, wrap);
  float nv = saturate(dot(Ng, V));
  if (in.part > 1.5) col += (R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz) + 0.35) + R.rimCol.rgb * 0.6) * pow(1.0 - nv, 2.5) * float3(1.0, 0.80, 0.50) * 0.22;
  else if (in.part < 0.5 && !inside) {        // a faint gloss on the paper
    float3 H = normalize(R.keyDir.xyz + V);
    col += R.keyCol.rgb * (0.07 * pow(saturate(dot(N, H)), 24.0));
  }
  if (U.extra.y > 0.0) col += alb * (deep_caustic(in.wpos.xz * 1.1, C.camPos.w * 1.4) * saturate(N.y * 0.7 + 0.3) * U.extra.y);
  col = applyFog(col, in.wpos, C, R) * U.extra.x;
  return float4(col, 1.0);
}
