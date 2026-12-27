// The finished scene of Aurora Lake: everything behind and around the boat.

// How the lights shine on things at a bearing: the part of the sky above them, blurred
// `side`: which way the brighter half lies, -1 left … 1 right
inline float3 aurora_shine(float az, texture2d<float> lights, constant aurora_U& U, thread float& side) {
  float3 s = float3(0.0), at[3];
  for (int i = -1; i <= 1; i++) {
    float a = az + 0.34 * float(i);
    float2 uv = aurora_lightsUV(float3(sin(a) * 0.965, 0.262, -cos(a) * 0.965), U);
    at[i + 1] = lights.sample(auroraSoft, clamp(uv, 0.06, 0.94), level(6.5)).rgb;
    s += at[i + 1] * (i == 0 ? 0.44 : 0.28);
  }
  side = (at[2].g - at[0].g) / (at[2].g + at[0].g + 0.02);
  s *= mix(float3(1.0), float3(1.25, 0.42, 0.60), U.tone.z);          // under the corona the red of its heights, which stand out of the picture, tells more than its green feet
  return (U.light.rgb * 0.40 + s * float3(0.62, 0.86, 0.66)) * U.tone.y;           // (snow answers the green more than the violet)
}
inline float3 aurora_shine(float az, texture2d<float> lights, constant aurora_U& U) { float side; return aurora_shine(az, lights, U, side); }
inline float3 aurora_lightsAt(float3 d, float lod, float2 push, texture2d<float> lights, constant aurora_U& U) {
  float2 uv = aurora_lightsUV(d, U) + push;
  if (uv.x < -5.0) return float3(0.0);
  float2 q = min(uv, 1.0 - uv);
  return lights.sample(auroraSoft, uv, level(lod)).rgb * (sstep(-0.01, 0.03, min(q.x, q.y)) * U.tone.y);
}
// the bare night: deep blue-black, a little lighter low down
inline float3 aurora_night(float el, float3 shine, constant aurora_U& U) {
  float e = max(el, 0.0);
  float3 c = mix(float3(0.0052, 0.0095, 0.0200), float3(0.0016, 0.0027, 0.0092), sstep(0.0, 0.50, e));
  return c + shine * 0.30 * exp(-e * 6.0) + U.moonLight.rgb * (0.012 + 0.022 * exp(-e * 5.0));
}
inline float3 aurora_mistCol(float3 shine, constant aurora_U& U) {
  return float3(0.0060, 0.0100, 0.0185) + mix(shine, float3(dot(shine, float3(0.25, 0.60, 0.15))), 0.16) * 1.40 + U.moonLight.rgb * 0.14;
}

// Mist: a few torn banks that lie on the far water and drift past the woods. 0…1
inline float aurora_mist(float az, float el, texture2d<float> vapour, constant aurora_U& U) {
  float bank = sstep(0.43, 0.56, vapour.sample(auroraRound, float2(az * 0.62 + U.air.x, 0.21), level(2.0)).r);
  if (bank <= 0.0 || el > 0.05) return 0.0;
  float a = vapour.sample(auroraRound, float2(az * 1.9 + U.air.x * 3.0, el * 7.0 + U.air.y)).r, b = vapour.sample(auroraRound, float2(az * 5.3 + U.air.x * 5.0, el * 21.0 - U.air.y)).r;
  float n = a * 0.65 + b * 0.35, tall = 0.0035 + 0.025 * bank * sstep(0.25, 0.65, a);
  float up = el > 0.0 ? el / tall : -el / 0.010;                     // it thins out over the nearer water
  return U.air.z * bank * exp(-up * up * 1.3) * sstep(0.24, 0.52, n);
}

// The land at a bearing and height, lit by the lights above it, the moon and the stars. rgb times cover, a cover
inline float4 aurora_land(float az, float el, float lod, float3 shine, float side, texture2d<float> stuff, texture2d<float> facing, constant aurora_U& U, float own = 1.0) {
  if (el > AURORA_TALL.y || el < AURORA_TALL.x) return float4(0.0);
  float2 uv = aurora_landUV(az, el);
  float4 b = facing.sample(auroraSoft, uv, level(lod));
  float wood = b.a > 0.0 || b.b > 0.0 ? sstep(1400.0, 900.0, 60.0 * exp2(8.7 * b.b)) : 0.0;
  float4 a = stuff.sample(auroraSoft, uv, level(lod + 0.6 * wood));            // the woods a little softer: twigs in the dark are no lace
  if (a.a < 0.004) return float4(0.0);
  a.rgb /= a.a; b /= a.a;
  float up = a.g * 2.0 - 1.0, far = 60.0 * exp2(8.7 * b.b);
  float2 to = float2(-sin(az), cos(az)), h = float2(-to.y, to.x) * (b.r * 2.0 - 1.0) + to * (b.g * 2.0 - 1.0);
  float3 N = float3(h.x, up, h.y);
  float u = up * 0.5 + 0.5;
  // slopes toward the bright part of the lights take their colour, those turned away keep the blue of the night
  float lean = 0.5 + 0.5 * tanh(3.0 * (b.r * 2.0 - 1.0) * side + 1.6 * (up - 0.90));
  float3 e = shine * mix(0.14 + 3.1 * lean * lean, 0.14 + 1.85 * u * u * u, wood) * a.b + float3(0.0042, 0.0078, 0.0190) * (0.35 + 0.65 * u) * a.b;
  e += U.moonLight.rgb * (saturate(dot(N, U.moon.xyz) * 0.85 + 0.15) * a.b);
  float3 col = a.r * float3(0.86, 0.93, 1.0) * e;
  // each row further back lies deeper in the blue air: over the lake within a few hundred metres, thickest low down
  float3 haze = float3(0.0042, 0.0082, 0.0200) + shine * 0.24 + U.moonLight.rgb * 0.05;
  col = mix(col, haze, 0.70 * (1.0 - exp(-far / 15000.0)));
  col = mix(col, haze * 1.15, wood * 0.36 * (1.0 - exp(-max(0.0, far - 130.0) / 170.0)) * (0.55 + 0.45 * exp(-el / 0.020)));
  col += float3(1.0, 0.55, 0.21) * ((b.a > 0.5 ? 1.9 * b.a : 0.30 * b.a) * own);
  return float4(col, 1.0) * a.a;
}

// ---- the moon: right phase, right way round
inline float3 aurora_moon(float3 d, constant aurora_U& U) {
  if (U.moon.w <= 0.0) return float3(0.0);
  float3 M = U.moon.xyz;
  float c = dot(d, M);
  if (c < 0.6) return float3(0.0);
  float a = acos(min(c, 1.0)), R = U.moonSun.w;
  float3 glow = float3(0.60, 0.72, 1.0) * (0.055 * exp(-a / 0.020) + 0.016 * exp(-a / 0.085)) * U.moon.w;
  if (a > R * 1.05) return glow;
  float3 x = normalize(cross(M, float3(0, 1, 0))), y = cross(x, M);
  float2 q = float2(dot(d, x), dot(d, y)) / R;
  float z = sqrt(max(0.0, 1.0 - dot(q, q)));
  float3 n = x * q.x + y * q.y - M * z;
  float lit = sstep(-0.02, 0.22, dot(n, U.moonSun.xyz));
  float seas = sstep(0.42, 0.62, fbmN(q * 1.7 + float2(3.1, 7.7), 4)) * 0.34 + 0.12 * fbmN(q * 6.0, 3);
  float edge = sstep(1.02, 0.96, length(q));
  return glow + edge * (lit * (1.0 - seas) * float3(1.55, 1.50, 1.36) + float3(0.006, 0.008, 0.012));
}

// the pointer moves the lights like a hand a curtain: they give way and swing back
inline float2 aurora_push(float2 ndc, constant Desk& D, texture2d<float> flow) {
  if (D.info.z < 0.5) return float2(0.0);
  float2 w = stir_wind(desk_uv(ndc, D), flow);
  return float2(-w.x / D.info.w, w.y) * (0.11 / (1.0 + 0.7 * length(w)));
}

// ---- the lake
// Waves where the pointer or the edge of a window met the water, and those of the rocking boat. Q[0].x how many; then two for each: xy one end of
// what touched it (m), z age (s), w force; xy the other end. They run through one another, as waves do.
inline float2 aurora_rings(float2 p, float t, constant float4* Q, constant aurora_U& U) {
  float2 g = float2(0.0), wake = g;
  float2 q = p - U.boat.xz;
  float r = length(q * float2(1.0, 1.15));
  if (r < 7.0) g += q / max(r, 0.1) * (0.016 * exp(-(r - 0.8) * 0.62) * sstep(0.55, 1.2, r) * cos(r * 8.5 - t * 1.5) * (0.65 + 0.35 * sin(t * 0.37)));
  int n = int(Q[0].x);
  for (int i = 1; i <= n; i++) {
    float4 q = Q[2 * i - 1];
    float2 e = Q[2 * i].xy - q.xy, v = p - q.xy;
    v -= e * saturate(dot(v, e) / max(dot(e, e), 1e-6));
    bool edge = dot(e, e) > 0.01;                                    // (a window's: longer waves than a finger's, and never quite straight)
    float l = length(v), age = q.z, s = (0.35 + 0.11 * length(q.xy)) * (edge ? 1.5 : 1.0);        // larger further out, so they stay as clear
    float x = l - age * 0.75 * s, wide = (0.22 + 0.16 * age) * s;
    if (abs(x) > wide * 2.4 + 0.2) continue;
    if (edge) x += 0.36 * (vnoise(p * float2(0.7, 1.3)) - 0.5);
    float env = exp(-x * x / (wide * wide)) * exp(-age * 0.62) * sstep(0.0, 0.12, age) * q.w;
    float2 one = v / max(l, 1e-3) * (0.13 * env * cos(x * 21.0 / s));
    if (edge) wake += one; else g += one;
  }
  return g + wake / (1.0 + 7.0 * dot(wake, wake) / (0.02 + length(wake)));       // where many of a window's meet they do not pile up into walls
}
// xy the slope of the water, z how rough it is where the ripples are too small to see. `calm`: where it was wiped smooth
inline float3 aurora_water(float2 p, float far, texture2d<float> ripple, texture2d<float> vapour, constant aurora_U& U, float lod, float calm = 0.0) {
  // breaths of wind roughen it in long patches; between them it lies like glass
  float gust = vapour.sample(auroraRound, p * float2(0.0085, 0.021) + U.air.xy, level(lod)).r;
  float k = mix(0.0035, 0.022, sstep(0.47, 0.66, gust)) * (1.0 - 0.88 * calm), close = sstep(7.0, 2.2, far);
  float2 a = ripple.sample(auroraTile, p * 0.31 + U.drift.xy, bias(lod)).xy, b = ripple.sample(auroraTile, float2(p.y, -p.x) * 1.37 + U.drift.zw, bias(lod)).xy;
  float2 g = (a * (1.0 - 0.72 * close) + float2(-b.y, b.x) * 0.80) * k;
  if (close > 0.0) {      // close to us the long waves would melt the picture into blobs: fine ones carry the roughness there
    float2 f = ripple.sample(auroraRound, float2(p.x + p.y * 0.3, p.y - p.x * 0.3) * 3.3 - U.drift.yx * 2.0, level(max(0.0, 2.0 * log2(max(far, 0.5)) - 0.8) + lod)).xy;
    g += f * (k * 0.75 * close);
  }
  return float3(g, k * (0.25 + 0.75 * sstep(6.0, 70.0, far)));
}

fragment float4 aurora_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant float4* Q [[buffer(2)]],
                             constant StarU& S [[buffer(3)]], constant aurora_U& U [[buffer(4)]],
                             texture2d<float> band [[texture(0)]], texture2d<float> lights [[texture(1)]],
                             texture2d<float> stuff [[texture(2)]], texture2d<float> facing [[texture(3)]],
                             texture2d<float> ripple [[texture(4)]], texture2d<float> vapour [[texture(5)]],
                             texture2d<float> mirror [[texture(6)]],
                             constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]], texture2d<float> dye [[texture(14)]]) {
  float3 d = viewRay(in.ndc, C), eye = C.camPos.xyz;
  float az = atan2(d.x, -d.z), el = asin(clamp(d.y, -1.0, 1.0));
  float t = C.camPos.w, landLod = max(0.0, log2(C.viewport.w * float(stuff.get_width()) / (2.0 * AURORA_WIDE)));
  float side;
  float3 shine = aurora_shine(az, lights, U, side), mist = aurora_mistCol(shine, U);
  float far = -eye.y / min(d.y, -0.0012);
  float2 p = eye.xz + d.xz * far;
  float fog = aurora_mist(az, el, vapour, U);
  float3 col;
  if (d.y >= 0.0) {
    float3 li = aurora_lightsAt(d, 0.0, aurora_push(in.ndc, D, flow) * (1.0 - U.tone.w), lights, U);        // (tone.w: fireworks, which no hand moves)
    col = aurora_night(el, shine, U) + aurora_moon(d, U);
    col += star_milky(d, band, S) * (sstep(0.01, 0.22, el) / (1.0 + dot(li, float3(9.0))));
    col += li;
    float4 land = aurora_land(az, el, landLod, shine, side, stuff, facing, U);
    col = col * (1.0 - land.a) + land.rgb;
  } else {
    // a window or the pointer drawn across the lake leaves a lane as smooth as glass, in which everything stands clear; the ripples come back slowly
    // (its edge frays: ripples run in over it)
    float2 on = desk_uv(in.ndc, D), fray = (vapour.sample(auroraRound, p * float2(0.05, 0.11) + U.air.xy).rg - 0.5) * float2(0.18, 0.17);
    float calm = 0.0;
    for (int i = 0; i < 3; i++) calm += stir_trail(on + fray * (0.4 + 0.5 * float(i)) + float2(float(i - 1) * 0.012, 0.0), dye).y / 3.0;
    calm = sstep(0.10, 0.95, calm);
    float3 w = aurora_water(p, far, ripple, vapour, U, 0.0, calm);
    float2 g = w.xy + aurora_rings(p, t, Q, U);
    float3 n = normalize(float3(-g.x, 1.0, -g.y)), r = reflect(d, n);
    r.y = max(r.y, 0.0006); r = normalize(r);
    float smear = 0.004 + min(2.2 * w.z, mix(0.050, 0.013, sstep(25.0, 160.0, far)));      // far out the shore's own picture stays readable
    float raz = atan2(r.x, -r.z), rel = asin(min(r.y, 1.0));
    float3 rs = shine;
    // what it mirrors, drawn out along the line of sight by the ripples too small to see
    float3 acc = float3(0.0);
    const float at[8] = { -1.2, -0.55, 0.0, 0.6, 1.35, -0.95, 0.0, 1.05 }, wt[8] = { 0.13, 0.23, 0.28, 0.23, 0.13, 0.28, 0.44, 0.28 };
    int first = far > 30.0 ? 5 : 0, last = far > 30.0 ? 8 : 5;            // far out it is drawn out so little that three looks are enough
    float lod = clamp(log2(smear * 900.0), 0.6, 4.0);
    float2 push = float2(0.0);
    if (D.info.z > 0.5) {
      float4 up = C.viewProj * float4(eye + r * 100.0, 1.0);
      if (up.w > 0.0) push = aurora_push(up.xy / up.w, D, flow) * (1.0 - U.tone.w);
    }
    for (int i = first; i < last; i++) {
      float e = abs(rel + at[i] * smear);
      float3 q = float3(sin(raz) * cos(e), sin(e), -cos(raz) * cos(e));
      float3 c = aurora_night(e, rs, U) + aurora_lightsAt(q, lod, push, lights, U);
      float4 land = aurora_land(raz, e, landLod + (far > 30.0 ? 2.3 : 1.6), rs, side, stuff, facing, U, 0.0);
      acc += (c * (1.0 - land.a) + land.rgb * 0.60) * wt[i];         // (snow gives the water less than the sky does: the far lake is the darker of the two)
    }
    // boulders and ice in the middle of the lake lie below the horizon: their mirror image starts at their own foot (reckoned for 100 m)
    if (rel < 0.034 && far < 120.0) {
      float e = rel - 0.017;
      float4 b = facing.sample(auroraSoft, aurora_landUV(raz, e), level(landLod + 2.0));
      if (b.b > 0.0 && b.b < 0.22) {
        float4 land = aurora_land(raz, e, landLod + 2.0, rs, side, stuff, facing, U, 0.0) * (0.8 * sstep(0.22, 0.17, b.b));
        acc = acc * (1.0 - land.a) + land.rgb;
      }
    }
    acc += star_milky(r, band, S) * (sstep(0.02, 0.25, rel) * 0.8 / (1.0 + dot(acc, float3(9.0))));
    if (U.moon.w > 0.0) {      // the moon's path
      float mel = asin(U.moon.y), daz = raz - atan2(U.moon.x, -U.moon.z), wide = U.moonSun.w * 0.9 + 0.25 * smear, tall = U.moonSun.w + 1.3 * smear;
      acc += float3(1.4, 1.36, 1.25) * (U.moon.w * exp(-aurora_sq(daz / wide) - aurora_sq((rel - mel) / tall)) * U.moonSun.w / tall);
      acc += float3(0.60, 0.72, 1.0) * (0.03 * U.moon.w * exp(-length(float2(daz, (rel - mel) * 0.5)) / 0.05));
    }
    { // the cabin's window: one soft streak that the ripples bend and break
      float wide = 0.0030 + 0.12 * smear, tall = 0.0035 + 1.1 * smear;
      acc += float3(1.0, 0.55, 0.21) * (1.5 * 0.0040 / tall * exp(-aurora_sq((raz - U.smoke.z) / wide) - aurora_sq((rel - U.smoke.w) / tall)));
    }
    // the boat, Claude and the lantern, upside down and trembling
    float2 uv = ndcToUV(in.ndc);
    float3 right = normalize(cross(d, float3(0, 1, 0)));
    float2 off = float2(dot(g, right.xz) * 0.40, dot(g, normalize(d.xz)) * 1.0);
    uv += off * float2(C.viewport.y / C.viewport.x, 1.0);
    float2 run = float2(0.0, 0.0016 + 0.10 * w.z);
    float4 bt = mirror.sample(auroraSoft, uv - run) * 0.28 + mirror.sample(auroraSoft, uv) * 0.44 + mirror.sample(auroraSoft, uv + run) * 0.28;
    acc = acc * (1.0 - bt.a) + bt.rgb * float3(0.86, 0.96, 1.0);
    acc *= mix(0.62, 1.0, sstep(-0.40, -0.22, d.y));        // looking steeply down we see into the dark water
    float ci = saturate(-d.y), F = 0.09 + 0.91 * pow(1.0 - ci, 4.2);
    col = acc * (F * mix(1.0, 0.62, sstep(20.0, 110.0, far))) + (float3(0.0007, 0.0018, 0.0030) + rs * 0.030 + U.moonLight.rgb * 0.01) * (1.0 - F);
    // the lantern on the ripples around the boat
    float3 L = U.lamp.xyz - float3(p.x, 0.0, p.y);
    float dd = dot(L, L);
    float gl = saturate(dot(r, L / sqrt(dd)));
    col += float3(1.0, 0.52, 0.22) * (U.lamp.w * F * (pow(gl, 900.0) * 0.8 + pow(gl, 90.0) * 0.055 / (0.4 + dd)));
    col += float3(1.0, 0.50, 0.20) * (U.lamp.w * 0.020 * exp(-dd * 1.5) * (0.6 + 14.0 * saturate(g.y + 0.02)));      // and a soft warm pool on them
    // the shore itself reaches down a little below the horizon: points, boulders, thin ice
    if (el > AURORA_TALL.x) {
      float4 land = aurora_land(az, el, landLod, shine, side, stuff, facing, U);
      col = col * (1.0 - land.a) + land.rgb;
    }
  }
  col = mix(col, mist * (1.0 + 5.0 * max(el, 0.0)), fog);
  return float4(col * U.tone.x, 1.0);
}

// ---- the real stars, behind the hills, paler where the lights are bright; the second copy is their mirror image, trembling with the water
vertex StarOut aurora_star_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device StarP* P [[buffer(0)]],
                              constant Cam& C [[buffer(1)]], constant StarU& S [[buffer(2)]], constant float4* Q [[buffer(3)]],
                              constant aurora_U& U [[buffer(4)]], texture2d<float> lights [[texture(1)]], texture2d<float> stuff [[texture(2)]],
                              texture2d<float> ripple [[texture(4)]], texture2d<float> vapour [[texture(5)]],
                              texture2d<float> mirror [[texture(6)]]) {
  StarP s = P[vid];
  float3 w = star_turn(s.dir.xyz, S);
  float4 up = C.viewProj * float4(C.camPos.xyz + w * 100.0, 1.0);
  if (w.y < 0.004 || up.w < 1.0 || abs(up.x) > up.w * 1.1 || (iid == 1 && s.dir.w > 5.4)) return star_none();
  float az = atan2(w.x, -w.z), el = asin(min(w.y, 1.0));
  float land = el < AURORA_TALL.y ? stuff.sample(auroraSoft, aurora_landUV(az, el), level(0.0)).a : 0.0;
  float3 li = aurora_lightsAt(w, 1.0, float2(0.0), lights, U);
  float see = (1.0 - land) * U.tone.x / (1.0 + dot(li, float3(3.2)));
  if (U.moon.w > 0.0) see *= sstep(U.moonSun.w, U.moonSun.w * 1.5, acos(min(dot(w, U.moon.xyz), 1.0)));
  float t = C.camPos.w;
  if (iid == 0) return star_point(w, s, see * exp(-0.014 / max(w.y, 0.02)), t, C, S);
  float3 v = float3(w.x, -w.y, w.z);
  float rough = 0.0;
  for (int i = 0; i < 2; i++) {
    float far = -C.camPos.y / min(v.y, -0.004);
    float2 p = (C.camPos.xyz + v * far).xz;
    float3 g = aurora_water(p, far, ripple, vapour, U, clamp(log2(far * 0.8), 0.0, 7.0));
    g.xy += aurora_rings(p, t, Q, U);
    rough = g.z;
    v = float3(w.x + 2.0 * w.y * g.x, min(-w.y + 2.0 * dot(w.xz, g.xy), -0.004), w.z + 2.0 * w.y * g.y);
  }
  v = normalize(v);
  float F = 0.09 + 0.91 * pow(1.0 + v.y, 4.2);
  float4 at = C.viewProj * float4(C.camPos.xyz + v * 100.0, 1.0);        // the boat's mirror image hides them
  if (at.w > 0.0) see *= 1.0 - mirror.sample(auroraSoft, float2(at.x, -at.y) / at.w * 0.5 + 0.5, level(0.0)).a;
  return star_point(v, s, see * F * 0.9 / (1.0 + rough * 160.0) * exp(-0.012 / max(w.y, 0.02)), t, C, S, el);
}

// ---- shooting stars: a fine quick streak and its fading trail, and the same in the water
struct aurora_Meteor { float4 from; float4 to; float4 look; };          // xyz directions; look: x head (0…1 along), y tail, z brightness, w afterglow
struct aurora_MOut { float4 pos [[position]]; float2 q; float2 span [[flat]]; float3 look [[flat]]; float wet [[flat]]; };
vertex aurora_MOut aurora_meteor_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant aurora_Meteor* M [[buffer(0)]],
                                    constant Cam& C [[buffer(1)]], constant aurora_U& U [[buffer(4)]]) {
  aurora_Meteor m = M[iid >> 1];
  bool wet = iid & 1;
  float3 a = m.from.xyz, b = m.to.xyz;
  if (wet) { a.y = -a.y; b.y = -b.y; }
  float4 ca = C.viewProj * float4(C.camPos.xyz + a * 100.0, 1.0), cb = C.viewProj * float4(C.camPos.xyz + b * 100.0, 1.0);
  aurora_MOut o;
  float2 px = float2(C.viewport.xy) * 0.5, pa = ca.xy / ca.w * px, pb = cb.xy / cb.w * px;
  float len = length(pb - pa);
  float2 T = (pb - pa) / max(len, 1.0), N = float2(-T.y, T.x);
  float wide = max(2.6, C.viewport.y / 2160.0 * 5.0) * (wet ? 3.0 : 1.0), u = float(vid >> 1), v = float(vid & 1) * 2.0 - 1.0;
  float2 at = mix(pa, pb, u) + N * v * wide + T * (u * 2.0 - 1.0) * wide;
  o.pos = (ca.w < 1.0 || cb.w < 1.0) ? float4(9, 9, 9, 1) : float4(at / px, 0.999999, 1.0);
  o.q = float2(u, v * wide);
  o.span = m.look.xy;
  o.look = float3(m.look.z * (wet ? 0.85 : 1.0) * U.tone.x, m.look.w * (wet ? 0.75 : 1.0) * U.tone.x, C.viewport.y / 2160.0);
  o.wet = wet;
  return o;
}
fragment float4 aurora_meteor_fs(aurora_MOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> mirror [[texture(6)]]) {
  float u = in.q.x, head = in.span.x, tail = in.span.y;
  float s = saturate((u - tail) / max(head - tail, 1e-3)) * sstep(head + 0.012, head, u);          // 0 at the end of the tail, 1 at the head
  float w = max(0.70, in.look.z * (0.50 + 0.38 * s));
  float y = in.q.y;
  float seen = 1.0;
  if (in.wet > 0.5) {          // the ripples bend its mirror image, spread it and break it into short dashes
    float row = in.pos.y / in.look.z;
    y += in.look.z * (2.4 * sin(row * 0.057) + 1.9 * sin(row * 0.131 + 1.0) + 1.3 * sin(row * 0.37 + 2.0));
    w *= 2.6;
    seen = 0.07 * (0.25 + 0.75 * sstep(-0.5, 0.9, sin(row * 0.29) + 0.6 * sin(row * 0.117 + 2.0)));
  }
  float line = exp(-y * y / (w * w)) * seen;
  float3 c = mix(float3(0.30, 0.75, 0.62), float3(1.0, 0.96, 0.88), s) * (in.look.x * s * s * 1.3);
  c += float3(0.35, 0.60, 0.62) * (in.look.y * sstep(0.02, 0.35, u) * sstep(1.0, 0.65, u) * 0.30 * step(u, head));      // the trail that stays a moment
  if (in.wet > 0.5) c *= 1.0 - mirror.sample(auroraSoft, in.pos.xy / C.viewport.xy).a;
  return float4(c * line, 0.0);
}

// ---- smoke from the cabin's chimney: rises, leans with the air and thins out
struct aurora_SOut { float4 pos [[position]]; float2 q; };
vertex aurora_SOut aurora_smoke_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant aurora_U& U [[buffer(4)]]) {
  float2 q = float2(vid & 1, vid >> 1);
  float az = U.smoke.x + (q.x - 0.22) * 0.075, el = U.smoke.y + q.y * 0.075 - 0.0006;
  float3 d = float3(sin(az) * cos(el), sin(el), -cos(az) * cos(el));
  aurora_SOut o;
  o.pos = C.viewProj * float4(C.camPos.xyz + d * 100.0, 1.0);
  o.pos.z = o.pos.w * 0.99999;
  o.q = q;
  return o;
}
fragment float4 aurora_smoke_fs(aurora_SOut in [[stage_in]], constant aurora_U& U [[buffer(4)]], texture2d<float> vapour [[texture(5)]],
                                texture2d<float> lights [[texture(1)]]) {
  float y = in.q.y;
  float curl = vapour.sample(auroraRound, float2(0.31, y * 0.60 - U.air.w)).r - 0.5, sway = vapour.sample(auroraRound, float2(0.77, y * 1.5 - U.air.w * 2.0)).r - 0.5;
  float bend = 0.22 + 0.36 * y * y + sstep(0.0, 0.5, y) * (0.62 * curl + 0.26 * sway);          // it winds as it climbs
  float wide = 0.010 + 0.085 * y;
  float n = vapour.sample(auroraRound, float2((in.q.x - bend) * 0.9 + 0.5, y * 0.55 - U.air.w)).r;
  float a = exp(-aurora_sq((in.q.x - bend + 0.10 * y * (n - 0.5)) / wide)) * sstep(0.0, 0.02, y) * sstep(1.0, 0.25, y);
  a *= 0.52 * sstep(0.22, 0.72, n + 0.25 * (1.0 - y)) / (1.0 + 2.5 * y);
  float3 c = aurora_mistCol(aurora_shine(U.smoke.x, lights, U), U) * 1.7 + float3(0.05, 0.022, 0.008) * exp(-y * 22.0);
  return float4(c * U.tone.x, 1.0) * a;
}
