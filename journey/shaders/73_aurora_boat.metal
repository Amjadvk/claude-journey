// The rowboat and what lies in it. It is drawn twice: into the scene, and upside down into a picture of its own, which the
// water shows trembling (74).
struct aurora_Vert { float4 pos; float4 nrm; float4 uv; };        // pos.w stuff, nrm.w how open it lies, uv along / across / which piece / hangs (1)
struct aurora_BoatU { float4x4 model; float4x4 hang; float4 info; };   // info: x mirror
struct aurora_BOut { float4 pos [[position]]; float3 wpos; float3 wn [[centroid_perspective]]; float3 lpos; float4 uv; float ao; float mat [[flat]]; };

vertex aurora_BOut aurora_boat_vs(const device aurora_Vert* V [[buffer(0)]], uint vid [[vertex_id]],
                                  constant Cam& C [[buffer(1)]], constant aurora_BoatU& B [[buffer(2)]]) {
  aurora_Vert v = V[vid];
  float4 p = float4(v.pos.xyz, 1.0);
  float3 n = v.nrm.xyz;
  if (v.uv.w > 0.5) { p = B.hang * p; n = (B.hang * float4(n, 0.0)).xyz; }
  float4 w = B.model * p;
  n = (B.model * float4(n, 0.0)).xyz;
  aurora_BOut o;
  o.wpos = w.xyz; o.wn = n;
  if (B.info.x > 0.5) w.y = -w.y;
  o.pos = C.viewProj * w;
  o.lpos = v.pos.xyz; o.uv = v.uv; o.ao = v.nrm.w; o.mat = v.pos.w;
  return o;
}

fragment float4 aurora_boat_fs(aurora_BOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant aurora_BoatU& B [[buffer(2)]],
                               constant aurora_U& U [[buffer(3)]], texture2d<float> vapour [[texture(0)]]) {
  float3 p = in.wpos;
  if (p.y < -0.002) discard_fragment();
  bool mirror = B.info.x > 0.5;
  float3 eye = C.camPos.xyz;
  if (mirror) eye.y = -eye.y;
  float3 V = normalize(eye - p), N = normalize(in.wn);
  // a sheet seen from behind; or only the last sliver of something round, which must not turn over and catch the light from above
  float turned = dot(N, V);
  if (turned < -0.35) N = -N; else if (turned < 0.0) N = normalize(N - V * turned);
  int m = int(in.mat + 0.5);
  float along = in.uv.x, across = in.uv.y, piece = in.uv.z;
  // grain: long streaks along each board, a tone of its own for every board
  float tone = hash2i(int2(int(piece), m + 3));
  float2 gq = float2(along * 0.7 + tone * 7.0, across * 3.1 + tone * 3.0);
  float grain = vapour.sample(auroraRound, float2(gq.x * 0.35, gq.y * 2.6)).g, fine = vapour.sample(auroraRound, float2(gq.x * 1.1, gq.y * 9.0)).g;
  float wear = vapour.sample(auroraRound, in.lpos.xy * 0.9 + in.lpos.z * 0.6).r;
  float3 alb = float3(0.05);
  float shine = 0.0, frost = 0.0;
  if (m == 0) {          // the hull outside: old blue-grey paint, thin along the edges of the planks, bare wood here and there
    float3 paint = float3(0.29, 0.50, 0.63) * (0.80 + 0.30 * tone);
    float3 bare = float3(0.30, 0.205, 0.13) * (0.6 + 0.8 * grain);
    float off = sstep(0.56, 0.70, wear * 0.55 + fine * 0.45 + 0.10 * sstep(0.75, 1.0, across) + 0.10 * sstep(0.2, 0.0, across));
    alb = mix(paint * (0.80 + 0.40 * fine), bare, off * 0.85);
    alb *= mix(0.55, 1.0, sstep(0.0, 0.10, across));               // the shadow under each lap
    if (piece > 5.5) alb = float3(0.60, 0.57, 0.50) * (0.75 + 0.5 * fine) * mix(0.6, 1.0, sstep(0.0, 0.10, across));    // the top plank is cream
    shine = 0.25;
  } else if (m == 1) {   // rails: dark oiled wood
    alb = float3(0.20, 0.115, 0.062) * (0.55 + 0.9 * grain) * (0.85 + 0.3 * fine); shine = 0.5; frost = 0.8;
  } else if (m == 2) {   // inside: bare boards
    alb = float3(0.33, 0.215, 0.125) * (0.62 + 0.55 * grain) * (0.75 + 0.5 * tone) * (0.85 + 0.3 * fine); shine = 0.12; frost = 0.35;
  } else if (m == 3) {   // oars
    alb = float3(0.46, 0.32, 0.19) * (0.70 + 0.5 * grain); shine = 0.4;
  } else if (m == 4) {   // iron
    alb = float3(0.030, 0.029, 0.030) * (0.7 + 0.6 * fine); shine = 0.6;
  } else if (m == 6) {   // the wool blanket: cream with broad bands
    float b = across * 9.0;
    float3 wool = float3(0.56, 0.49, 0.39);
    float band = sstep(0.42, 0.40, abs(fract(b * 0.5) - 0.5)) * sstep(2.0, 2.2, b) * sstep(7.8, 7.6, b) * step(piece, 1.5);      // (the fringe is plain)
    if (piece > 0.5) b += 2.0;                                       // on the seat the other way round: his feet stand out against the blue-green
    wool = mix(wool, float3(0.095, 0.20, 0.215), band * step(1.0, fmod(floor(b * 0.5), 2.0)));
    wool = mix(wool, float3(0.42, 0.115, 0.050), band * step(fmod(floor(b * 0.5), 2.0), 0.5));
    alb = wool * (0.72 + 0.5 * vapour.sample(auroraRound, float2(along, across) * 5.0).g);
  } else if (m == 7) {   // rope
    alb = float3(0.40, 0.32, 0.215) * (0.45 + 0.55 * aurora_sq(sin((along * 260.0 + across * 6.2831853) * 0.5)) + 0.2 * fine);
  }
  frost *= sstep(0.55, 0.95, N.y) * sstep(0.44, 0.62, wear * 0.6 + fine * 0.4);
  alb = mix(alb, float3(0.70, 0.76, 0.82), frost * 0.75);

  float3 warm = float3(1.0, 0.56, 0.24);
  float3 L = U.lamp.xyz - p;
  float dd = dot(L, L);
  L /= sqrt(max(dd, 1e-6));
  float ndl = saturate((dot(N, L) + 0.18) / 1.18);
  float ao = in.ao, under = 1.0;
  if (U.sit.w > 0.0 && (m == 2 || m == 6 || m == 1)) {      // little light gets in under him and round his legs
    float2 q = (p.xz - U.sit.xy) / 0.52;
    float cs = cos(U.sit.z), sn = sin(U.sit.z);
    q = float2(q.x * cs - q.y * sn, q.x * sn + q.y * cs);      // x to his left, y in front of him (body widths)
    float body = length(max(abs(q) - float2(0.42, 0.22), 0.0)) - 0.06, legs = 9.0;
    for (int i = 0; i < 4; i++) legs = min(legs, length(float2(q.x - LEGX[i], max(q.y - 0.40, 0.0))));
    if (q.y < 0.0) legs = 9.0;
    float dark = max(sstep(0.17, 0.0, body), 0.85 * sstep(0.115, 0.045, legs));
    under = 1.0 - 0.84 * U.sit.w * dark;
    ao *= under;
  }
  float3 col = alb * warm * (U.lamp.w * ndl * ndl * 1.25 / (0.06 + dd * 3.2)) * mix(1.0, ao, m == 6 ? 1.0 : 0.6);
  float up = N.y * 0.5 + 0.5;
  // outside, the lantern reaches the planks by way of the rail, the snow-bright paint and the water: warm at the bow, gone by the stern
  if (m == 0 || m == 1 || m == 6) col += alb * warm * (U.lamp.w * 0.17 * exp(-dd * 3.4) / (0.12 + dd * 1.6) * (0.7 + 0.3 * up) * under);
  // the edge of each plank catches the sky
  if (m == 0) col += (U.light.rgb * 0.55 + U.moonLight.rgb * 0.10 + float3(0.004, 0.006, 0.010)) * (sstep(0.88, 0.97, across) * (0.7 + 0.6 * fine));
  col += alb * (U.light.rgb * (0.18 + 0.95 * up * up) * 1.25 + float3(0.012, 0.018, 0.031)) * ao;
  // the rest of the sky, behind us, and what the water throws back
  col += alb * U.light.rgb * ((1.15 * saturate(N.z * 0.65 + 0.35) + 0.45 * (1.0 - up)) * under);
  col += alb * U.moonLight.rgb * saturate(dot(N, U.moon.xyz)) * ao;
  // the sky and the lantern on what is wet or polished
  float nv = saturate(dot(N, V)), F = 0.04 + 0.96 * pow(1.0 - nv, 5.0);
  float3 R = reflect(-V, N);
  col += U.light.rgb * (shine * F * 1.6 * sstep(-0.1, 0.6, R.y) * ao);
  col += warm * (U.lamp.w * shine * 0.35 * pow(saturate(dot(R, L)), 24.0) / (0.10 + dd * 3.0));
  if (m == 0 || m == 1) {      // wet and dark at the waterline
    float wet = 1.0 - sstep(0.0, 0.045, p.y);
    col = mix(col, col * 0.45 + U.light.rgb * 0.05 * F, wet);
  }
  if (m == 5) {                // the flame behind the lantern's glass
    float2 q = float2(length(in.lpos.xz - float2(in.uv.x, in.uv.y)), in.lpos.y - in.uv.z);
    float core = exp(-aurora_sq(q.y / 0.026));
    col = float3(1.0, 0.50, 0.16) * (0.75 + 1.1 * nv * nv) + float3(1.0, 0.74, 0.40) * (3.6 * core * nv * nv);
    col *= U.lamp.w;
  }
  return float4(col * U.tone.x, 1.0);
}

// ------------------------------------------------------------------ the lantern's glow in the cold air (instance 1: in the water)
struct aurora_GOut { float4 pos [[position]]; float2 q; float3 col; };
vertex aurora_GOut aurora_glow_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant aurora_U& U [[buffer(3)]]) {
  float2 c = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  float3 p = U.lamp.xyz;
  p += normalize(C.camPos.xyz - p) * 0.14;
  float4 clip = C.viewProj * float4(p, 1.0);
  clip.xy += c * 0.85 * C.viewport.z * float2(C.viewport.y / C.viewport.x, 1.0);
  aurora_GOut o;
  o.pos = clip; o.q = c;
  o.col = float3(1.0, 0.52, 0.22) * (U.lamp.w * U.tone.x);
  return o;
}
fragment float4 aurora_glow_fs(aurora_GOut in [[stage_in]]) {
  float r = length(in.q), e = saturate(1.0 - r);
  float a = 0.010 / (0.010 + r * r) * 0.16 + 0.045 * exp(-r * 3.4);
  return float4(in.col * (a * e * e), 0.0);
}

// ------------------------------------------------------------------ Claude, sitting: the shared mascot, but with its legs long enough to lie out in front of it
// (a leg pitched well forward is one of someone who sits; hanging or running they are as they always were)
vertex MOut aurora_mascot_vs(const device MVert* M [[buffer(0)]], uint vid [[vertex_id]],
                             constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]]) {
  MVert m = M[vid];
  float3 p = m.pos.xyz, n = m.nrm.xyz;
  int part = int(m.pos.w + 0.5);
  if (part >= 1 && part <= 4) {
    int i = part - 1;
    float a = U.legPitch[i], b = U.legSwing[i], ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b);
    p.y *= mix(1.0, 1.77, sstep(0.75, 1.15, a));
    p = float3(p.x, p.y * ca + p.z * sa, -p.y * sa + p.z * ca);
    n = float3(n.x, n.y * ca + n.z * sa, -n.y * sa + n.z * ca);
    p = float3(p.x * cb - p.z * sb * sa, p.y, p.z * mix(1.0, cb, sa) + p.x * sb * sa) + float3(LEGX[i], 0.07, 0.0);      // the feet fall a little apart
  } else if (part >= 5) {      // the arms, as in mascot_vs
    float side = part == 5 ? -1.0 : 1.0, a = part == 5 ? U.extra.z : U.extra.w;
    if (a > 0.001) {
      float s = sin(a * 1.5708), th = side * a * 1.15, ct = cos(th), st = sin(th);
      float3 sh = float3(side * 0.44, 0.31, 0.0), q = p - sh;
      q.x *= 1.0 + 0.75 * s;
      p = sh + float3(q.x * ct - q.y * st, q.x * st + q.y * ct + 0.09 * s, q.z);
      n = float3(n.x * ct - n.y * st, n.x * st + n.y * ct, n.z);
    }
  }
  MOut o;
  float4 w = U.model * float4(p, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.wn = (U.model * float4(n, 0.0)).xyz;
  o.lpos = p; o.ln = n; o.part = float(part);
  if (part >= 1 && part <= 4) o.lpos.y = min(p.y, 0.30 - p.z);      // dark close under the body, light again out in front of it
  return o;
}
