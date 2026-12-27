// Koi Pond: the sky, the surface of the water, the mist on it and the small lights.

// ------------------------------------------------------------------ the sky, painted once a frame on a small panorama all other parts read
constant float LOTUS_PANO = 4.4;                                                    // radians across, straight ahead in the middle
inline float2 lotus_panoUV(float3 d) { return float2(atan2(d.x, -d.z) / LOTUS_PANO + 0.5, sqrt(saturate(asin(clamp(d.y, 0.0, 1.0)) / 1.5708))); }
kernel void lotus_sky_cs(texture2d<float, access::write> out [[texture(0)]], texture2d<float> noise [[texture(1)]], constant LotusU& L [[buffer(2)]],
                         constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(out.get_width(), out.get_height());
  float az = (uv.x - 0.5) * LOTUS_PANO, el = uv.y * uv.y * 1.5708;
  float3 d = float3(sin(az) * cos(el), sin(el), -cos(az) * cos(el));
  float night = L.hours.w;
  float3 col = atmos_sky(d, A, SV) * (1.0 - night);
  col = mix(col, float3(dot(col, float3(0.25, 0.60, 0.15))) * float3(1.05, 1.0, 0.95), (0.45 * L.hours.y + 0.25 * L.hours.z) * (1.0 - L.glow.w));
  // the afterglow, and what comes before the sun
  col += (L.hours.y + L.hours.z) * mix(mix(float3(0.34, 0.20, 0.15), float3(0.36, 0.17, 0.11), L.hours.z), float3(0.085, 0.090, 0.175), sstep(0.02, 0.55, el)) * (1.0 - L.glow.w);
  // the golden hour: honey low down all round, most of it toward the sun, a soft blue left above
  float toward = 0.5 + 0.5 * dot(normalize(d.xz), normalize(L.sun.xz));
  col = mix(col, mix(float3(0.86, 0.55, 0.29) * (0.72 + 0.72 * toward), float3(0.20, 0.27, 0.36), sstep(0.02, 0.62, el - 0.10 * toward)), 0.78 * L.glow.w);
  float3 dark = mix(float3(0.034, 0.050, 0.086), float3(0.010, 0.017, 0.040), sstep(0.0, 0.75, el));
  col += dark * night;
  float s = saturate(dot(d, L.sun.xyz));
  // a few soft clouds, lit through
  float2 p = d.xz / (d.y + 0.16) * 0.105 + float2(L.air.w * 0.0009, 0.0);
  float2 w = noise.sample(lotusTile, p * 0.6, level(0)).rg - 0.5;
  float n = noise.sample(lotusTile, p + w * 0.22, level(0)).r * 0.62 + noise.sample(lotusTile, p * 2.3 - w * 0.2 + 0.4, level(0)).r * 0.26 + noise.sample(lotusTile, p * 0.9 + 0.2, level(0)).b * 0.12;
  float cover = L.refr.w, m = sstep(0.70 - 0.42 * cover, 0.95 - 0.36 * cover, n) * sstep(0.0, 0.16, el);
  float thick = sstep(0.60 - 0.30 * cover, 1.05 - 0.3 * cover, n);
  float3 lit = L.amb.rgb * 1.25 + L.sunCol.rgb * mix(0.17, 0.050, thick) * (1.0 + 2.6 * pow(s, 6.0));
  if (night > 0.0) lit = mix(lit, float3(0.020, 0.026, 0.040) + L.sunCol.rgb * 0.10 * (0.4 + pow(s, 8.0)), night);
  col = mix(col, lit, m * 0.82);
  col += L.glow.rgb * (0.16 * pow(s, 5.0) + 0.55 * pow(s, 60.0)) * (1.0 - 0.5 * m);
  // it goes down into the mist of the morning
  col = mix(col, L.mist.rgb + L.glow.rgb * 0.45 * pow(s, 8.0), exp(-el / (0.05 + 0.10 * L.mist.w)) * saturate(0.25 + L.mist.w * 1.6));
  out.write(float4(col, m), id);
}
// (glare: how much brighter the moon is than we may show it; its image in the water has that to lose)
inline float3 lotus_sky(float3 d, constant LotusU& L, texture2d<float> pano, float px, float glare = 1.0) {
  float4 s = pano.sample(linClamp, lotus_panoUV(d), level(0));
  float3 col = s.rgb;
  float c = dot(d, L.moon.xyz);
  if (L.hours.w > 0.01 && c > 0.99) {
    // tonight's moon
    float R = 0.021; float3 x = normalize(cross(L.moon.xyz, float3(0.0, 1.0, 0.0))), y = cross(x, L.moon.xyz);
    float2 q = float2(dot(d, x), dot(d, y)) / R; float r = length(q);
    float ph = L.moon.w * 6.2831853, z = sqrt(max(1.0 - r * r, 0.0)), lit = dot(float3(q.x, q.y, z), float3(sin(ph), 0.0, -cos(ph)));
    float seas = 0.72 + 0.28 * sstep(0.35, 0.65, vnoise(q * 2.3 + 4.0) * 0.6 + vnoise(q * 5.0) * 0.4);
    col = mix(col, float3(1.10, 1.06, 0.95) * glare * seas * (0.025 + 0.95 * sstep(-0.05, 0.22, lit)), sstep(1.0 + px / R, 1.0 - px / R, r) * L.hours.w * (1.0 - 0.7 * s.a));
    col += float3(0.10, 0.11, 0.12) * exp(-max(r - 1.0, 0.0) * 0.75) * L.hours.w * (0.2 + 0.8 * abs(sin(ph * 0.5)));
  } else if (L.hours.w > 0.01) col += float3(0.10, 0.11, 0.12) * exp(-max(acos(clamp(c, -1.0, 1.0)) / 0.021 - 1.0, 0.0) * 0.75) * L.hours.w * (0.2 + 0.8 * abs(sin(L.moon.w * 3.14159)));
  return col;
}
// The trees beyond: two ranks of crowns with the mist between them. w: how much they cover.
inline float4 lotus_grove(float3 dir, constant Cam& C, constant LotusU& L, texture2d<float> noise, float px) {
  float az = atan2(dir.x, -dir.z), el = asin(clamp(dir.y, 0.0, 1.0));
  float4 sum = 0.0;
  if (el > 0.24) return sum;
  for (int i = 0; i < 2; i++) {
    float k = float(i), x = az + k * 3.1;
    float a = noise.sample(lotusTile, float2(x * 0.42, 0.13 + k * 0.4), level(0)).r, b = noise.sample(lotusTile, float2(x * 1.6, 0.57 + k * 0.3), level(0)).g, c = noise.sample(lotusTile, float2(x * 1.4, el * 1.4 + k * 0.5), level(1)).b;
    float top = (i == 0 ? 0.055 : 0.028) + (i == 0 ? 0.125 : 0.115) * a * a * 1.6 + 0.030 * b + 0.030 * (c - 0.5);
    float soft = 0.004 + 0.006 * (1.0 - k) + px, m = sstep(top + soft, top - soft, el);
    // rounds of leaves, light on their upper sides
    float2 q = float2(x * 1.25, el * 1.6 + k * 0.23), e = float2(0.0, 0.010);
    float r = noise.sample(lotusTile, q, level(1.5)).r, lit = saturate(0.5 + 7.0 * (r - noise.sample(lotusTile, q + e, level(1.5)).r)), fine = noise.sample(lotusTile, q * 3.7, level(1.0)).b;
    float3 col = mix(float3(0.026, 0.056, 0.018), float3(0.120, 0.165, 0.042), lit * (0.55 + 0.9 * (fine - 0.2))) * (0.55 + 0.45 * sstep(top - 0.10, top, el));
    col *= L.sunCol.rgb * (0.30 + 0.35 * saturate(-L.sun.z + 0.4)) + L.amb.rgb * 1.15;
    // further away than anything that stands on the bank, and so never clearer
    float air = 1.0 - exp(-(L.air.y * (i == 0 ? 130.0 : 44.0) + L.mist.w * 5.0 * exp(-el / 0.12)));
    col = mix(col, lotus_haze(dir, C, L), air);
    sum = mix(sum, float4(col, 1.0), m);                    // (times how much it covers, already)
  }
  return sum;
}
// the stars, behind the trees and the clouds
vertex StarOut lotus_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]], constant LotusU& L [[buffer(4)]],
                             texture2d<float> noise [[texture(0)]], texture2d<float> pano [[texture(5)]]) {
  StarP s = S[vid];
  float3 w = star_turn(s.dir.xyz, U);
  float4 c = C.viewProj * float4(C.camPos.xyz + w * 100.0, 1.0);
  if (w.y < 0.01 || c.w < 1.0 || abs(c.x) > c.w * 1.05 || abs(c.y) > c.w * 1.05) { StarOut o; o.pos = float4(9.0, 9.0, 9.0, 1.0); o.size = 1.0; o.col = float3(0.0); o.shape = float4(1.0); return o; }
  float see = 1.0 - lotus_grove(w, C, L, noise, C.viewport.w).a;
  return star_point(w, s, see * (1.0 - 0.9 * pano.sample(linClamp, lotus_panoUV(w), level(0)).a), C.camPos.w, C, U);
}
fragment float4 lotus_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant AtmosS& A [[buffer(10)]],
                             texture2d<float> noise [[texture(0)]], texture2d<float> pano [[texture(5)]], texture2d<float> milky [[texture(6)]]) {
  float3 d = viewRay(in.ndc, C);
  if (L.pass.x > 0.5) d.y = max(d.y, 0.0005);
  float3 col = lotus_sky(d, L, pano, C.viewport.w, L.pass.x > 0.5 ? 0.9 : 1.0);
  if (L.pass.x < 0.5) col += atmos_sun(d, A, C.viewport.w, 2.2) * (1.0 - 0.8 * pano.sample(linClamp, lotus_panoUV(d), level(0)).a);
  {
    float4 g = lotus_grove(d, C, L, noise, C.viewport.w);
    col = col * (1.0 - g.a) + g.rgb;
  }
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ the water
struct LotusWaterOut { float4 pos [[position]]; float3 w; float4 clip; };
vertex LotusWaterOut lotus_water_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  const float2 q[4] = { float2(LOTUS_LEFT - 0.3, 16.0), float2(LOTUS_RIGHT + 0.3, 16.0), float2(LOTUS_LEFT - 0.3, LOTUS_BANK - 0.3), float2(LOTUS_RIGHT + 0.3, LOTUS_BANK - 0.3) };
  LotusWaterOut o;
  o.w = float3(q[vid].x, 0.0, q[vid].y);
  o.pos = o.clip = C.viewProj * float4(o.w, 1.0);
  return o;
}
// distance on the water to what stands in it: the big leaf's rim, the mascot's feet
inline float lotus_nearLeaf(float2 xz, constant LotusU& L) { return length(xz - L.leaf.xz) - L.leaf.w * 0.985; }

fragment float4 lotus_water_fs(LotusWaterOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                               texture2d<float> noise [[texture(0)]], texture2d<float> waves [[texture(1)]], texture2d<float> ripple [[texture(2)]],
                               texture2d<float> bed [[texture(3)]], texture2d<float> mirror [[texture(4)]], texture2d<float> rings [[texture(6)]]) {
  float2 xz = in.w.xz;
  float3 E = C.camPos.xyz, v = in.w - E; float dist = length(v); v /= dist;
  float px = dist * C.viewport.w, foot = px / max(-v.y, 0.03);                      // a pixel on the water: across, and along the view
  // ---- how the surface leans here
  float2 uvS = lotus_simUV(xz), q = min(uvS, 1.0 - uvS);
  float inside = sstep(0.0, 0.06, min(q.x, q.y));
  float4 s0 = dist < 4.2 ? lotus_soft(waves, uvS) : waves.sample(lotusEdge, uvS);
  float2 s = s0.xy * inside; s /= sqrt(1.0 + dot(s, s) * 9.0);                       // (no wave here is steeper than about one in three)
  float var = max(s0.w - dot(s0.xy, s0.xy), 0.0) * inside;
  float breeze = lotus_breeze(xz, L, noise);
  float shelter = sstep(-0.05, 0.9, lotus_nearLeaf(xz, L));
  float amp = L.refr.y * breeze * (0.45 + 0.55 * shelter) * (0.32 + 0.68 * sstep(1.2, 5.0, dist)) * (1.0 - 0.40 * sstep(4.5, 9.0, dist));
  float2x2 R = lotus_rot(0.9);
  float4 r1 = ripple.sample(lotusTileFast, xz / 2.6), r2 = ripple.sample(lotusTileFast, R * xz / 3.7 + 0.31);
  s += (r1.xy + transpose(R) * r2.xy) * amp;
  var += (max(r1.z + r1.w - dot(r1.xy, r1.xy), 0.0) + max(r2.z + r2.w - dot(r2.xy, r2.xy), 0.0)) * amp * amp;
  // The mirror follows only the longer waves: what is short beside the way its light has come would curl it into loops. The short ones draw it out up and down instead.
  float coarse = mix(2.5, 4.6, sstep(1.8, 6.0, dist));
  float2 m1 = ripple.sample(lotusTileFast, xz / 2.6, level(coarse)).xy, m2 = ripple.sample(lotusTileFast, R * xz / 3.7 + 0.31, level(coarse)).xy;
  float2 sm = (dist < 3.4 ? s0.xy : waves.sample(lotusEdge, uvS, bias(1.2)).xy) * inside + (m1 + transpose(R) * m2) * amp * 0.85;
  float lost = max((r1.z + r1.w - dot(m1, m1)) + (r2.z + r2.w - dot(m2, m2)), 0.0) * amp * amp + var;
  float close = L.amb.w * (1.0 - sstep(2.6, 6.0, dist)); float2 round = 0.0;
  if (L.amb.w > 0.02) {
    float4 a = rings.sample(lotusTileFast, xz / 2.0), b = rings.sample(lotusTileFast, R * xz / 2.7 + 0.37);
    float k = 0.14 * L.amb.w * (1.0 + 0.5 * close); float2 ring = (a.xy + transpose(R) * b.xy) * k; round = ring + s0.xy * inside;
    s += ring; sm += ring * 0.22;
    float fine = max(a.z + b.z - dot(a.xy, a.xy) - dot(b.xy, b.xy), 0.0) * k * k; var += fine; lost += fine + 0.0004 * L.amb.w;
  }
  // it climbs a little where it touches the leaf
  float2 open = s;                                           // (the climbing edge bends the light, but not so far that it shows a foot beside the foot)
  float rim = lotus_nearLeaf(xz, L);
  if (rim < 0.05) { float2 o = (xz - L.leaf.xz) / max(length(xz - L.leaf.xz), 1e-3); o *= 0.55 * exp(-max(rim, 0.0) / 0.008); s -= o; sm -= o * 0.3; }

  // and round Clawper's feet
  float toe = 9.0; float2 about = 0.0;
  if (L.seat.w > 0.5 && dot(xz - L.seat.xy, xz - L.seat.xy) < 0.6) {
    float2 away = 0.0;
    for (int i = 0; i < 4; i++) {
      // across it a leg is a square with round corners, cut at a slant: longer along the way it points
      float2 o = xz - L.toes[i].xy, f = L.toes[i].zw; float k = max(length(f), 1e-3), r = L.toeR[i]; f /= k;
      if (r <= 0.0) continue;
      float2 q = float2(dot(o, float2(-f.y, f.x)), dot(o, f) * k), b = abs(q) - r * 0.45;
      float d = length(max(b, 0.0)) + min(max(b.x, b.y), 0.0) - r * 0.55;
      if (d < toe) { toe = d; away = o / max(length(o), 1e-3); }
    }
    about = away;
    s -= away * 0.50 * exp(-max(toe, 0.0) / 0.006);
    // small rings run out from it, as it is never quite still
    float2 run = away * 0.030 * cos(toe * 150.0 - L.air.w * 5.2) * exp(-max(toe, 0.0) / 0.055) * sstep(0.0, 0.012, toe);
    s += run; sm += run * 0.5;
  }

  float3 N = normalize(float3(-s.x, 1.0, -s.y));
  float nv = max(dot(N, -v), 0.02);
  float rough = var * 0.5;
  float F = 0.02 + 0.98 * pow(1.0 - nv, 5.0) / (1.0 + 14.0 * sqrt(rough));

  // ---- through it: the picture of the bed, moved as far as the bent surface moves it
  float2 ndc = in.clip.xy / in.clip.w, uv = ndcToUV(ndc);
  // (by the depth of what is seen there; if that lies less deep than the bed before it, by its depth: else a foot or a back would show beside itself)
  float2 bent = -mix(open, s, 0.12) * (0.30 + 0.16 * close + 1.1 * exp(-max(toe, 0.0) / 0.04));      // (a foot so near the surface would hardly move: it is told a little larger)
  float deep = max(bed.sample(linClamp, uv, level(0)).a, 0.0);
  float2 off = bent * deep;
  float4 cb = in.clip + C.viewProj[0] * off.x + C.viewProj[2] * off.y;
  float seen = bed.sample(linClamp, ndcToUV(cb.xy / cb.w), level(0)).a;
  if (seen < deep - 0.03) { off = bent * max(seen, 0.0); cb = in.clip + C.viewProj[0] * off.x + C.viewProj[2] * off.y; }
  float3 below = bed.sample(linClamp, ndcToUV(cb.xy / cb.w), level(0)).rgb;

  // ---- in it: the picture of the world upside down
  sm /= 1.0 + 5.0 * length(sm);
  float3 r = reflect(v, normalize(float3(-sm.x * 0.7, 1.0, -sm.y))); r.y = max(r.y, 0.006);
  float reach = mix(2.2, 9.0, sstep(1.5, 7.0, dist));
  // (what stands in the water right here is met at once: its image touches it and does not tear)
  reach = min(reach, 0.05 + 1.8 * max(min(rim, toe), 0.0));
  float3 P = in.w + r * reach;                                                      // about where that ray meets something; seen by the camera under the water
  float4 cm = C.viewProj * float4(P.x, -P.y, P.z, 1.0);
  float2 um = ndcToUV(cm.xy / max(cm.w, 0.05)); um.y = 1.0 - um.y;
  float spread = sqrt(lost * 0.5) * C.viewport.z * 0.5 * saturate(reach / 2.0), steep = sstep(0.28, 0.62, -v.y);      // slopes too fine to see one by one smear it, most of all up and down
  float2 g = float2(spread * 0.50 * max(-v.y, 0.1) + 0.0004 + 0.010 * steep, spread * 1.8 + 0.0006 + 0.014 * steep);
  g *= 1.0 + 0.6 * L.glow.w;                                // low sun: the bank in the mirror is all light and dark
  float3 above = mirror.sample(lotusEdge, um, gradient2d(float2(g.x, 0.0), float2(0.0, g.y))).rgb;
  // looking steeply down the water gives back very little: a pale sheen, no colours to stain the stones
  // (only what is as bright as a flame keeps its own)
  float lum = dot(above, float3(0.25, 0.60, 0.15)), light = sstep(0.8, 2.4, lum);
  above = mix(float3(lum), above, max(0.30 + 0.70 * sstep(0.03, 0.12, F), light)); above /= 1.0 + 0.5 * steep * (1.0 - light) * above;
  float3 col = mix(below, above, F);
  // Raindrops near by: each ring has a side that shows us the bright sky and one that shows the dark bank
  if (close > 0.01) { float side = dot(round, normalize(v.xz)); side /= 0.10 + abs(side); col += L.amb.rgb * (0.115 * close * max(side, 0.0)); col *= 1.0 - 0.34 * close * max(-side, 0.0); }

  // ---- the sun (or the moon) on the ripples
  float3 H = normalize(L.sun.xyz - v);
  float a2 = 0.00035 + rough * 1.6 + 0.10 * foot * foot, tn = (1.0 - H.y * H.y) / max(H.y * H.y, 1e-3);
  float2 hs = -H.xz / H.y - s;
  float lobe = exp(-dot(hs, hs) / a2) / (3.14159 * a2) / pow(H.y, 4.0) * (tn < 4.0 ? 1.0 : 0.0);
  float glint = min(lobe * F * 0.25 / max(-v.y, 0.12) * 0.0028, 2.2);
  if (glint > 0.004) {                                         // not where the leaf, or Clawper, stands before the light
    float3 to = L.sun.xyz, c = float3(L.seat.x, 0.27, L.seat.y) - in.w; float along = dot(c, to);
    glint *= mix(1.0, sstep(0.20, 0.36, length(c - to * along)), (along > 0.0 ? 1.0 : 0.0) * L.seat.w);
    glint *= sstep(-0.03, 0.04, length(xz + to.xz / max(to.y, 0.05) * 0.06 - L.leaf.xz) - L.leaf.w);
  }
  col += L.sunCol.rgb * glint * (1.0 - 0.9 * L.hours.w * 0.4) * (1.0 - L.amb.w);
  // where it meets the leaf: a thin dark line, as the surface turns up
  col *= 1.0 - 0.45 * exp(-max(rim, 0.0) / (0.006 + px)) - 0.34 * exp(-max(toe - 0.0035, 0.0) / (0.003 + px)) * sstep(-0.002, 0.002, toe);
  // round a leg first a bright line, the light in the edge of the water that climbs it
  // (bright where it leans toward the light, elsewhere hardly there, and never the same all the way round)
  if (toe < 0.02) {
    float w = 0.0022 + 0.6 * px, d = (toe - 0.0026) / w, side = saturate(0.5 + 0.5 * dot(about, normalize(L.sun.xz + float2(0.35, -0.2))));
    float some = noise.sample(lotusTile, xz * 1.3 + float2(L.air.w * 0.03, 0.0), level(1)).b;
    col += (L.amb.rgb * 0.11 + L.sunCol.rgb * 0.022) * exp(-d * d) * (0.10 + 0.90 * side) * sstep(0.20, 0.75, some);
  }
  float4 air = lotus_air(in.w, C, L, noise);
  return float4(col * air.w + air.rgb, 1.0);
}

// ------------------------------------------------------------------ what lies in the air
struct LotusMistOut { float4 pos [[position]]; float2 q; float3 w; float seed [[flat]]; };
struct LotusWisp { float4 at; float4 size; };          // xyz where, w a number of its own; xy half its width and height, z how thick, w how warm
vertex LotusMistOut lotus_mist_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusWisp* I [[buffer(3)]]) {
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  LotusWisp I0 = I[k];
  LotusMistOut o;
  o.q = q; o.seed = I0.at.w;
  float2 to = normalize(I0.at.xz - C.camPos.xz);
  o.w = I0.at.xyz + float3(-to.y * q.x * I0.size.x, (q.y * 0.5 + 0.5) * I0.size.y, to.x * q.x * I0.size.x);
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
fragment float4 lotus_mist_fs(LotusMistOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusWisp* I [[buffer(3)]],
                              texture2d<float> noise [[texture(0)]]) {
  float t = L.air.w;
  float2 p = float2(in.w.x - in.w.z, in.w.y) * float2(0.11, 0.26) + in.seed * float2(3.7, 1.9);
  float a = noise.sample(lotusTile, p + float2(t * 0.007, t * 0.002)).r, b = noise.sample(lotusTile, p * 2.1 + float2(-t * 0.010, t * 0.004) + a * 0.12).g;
  float h = in.q.y * 0.5 + 0.5;
  float body = sstep(0.30, 0.95, a * 0.6 + b * 0.5 + 0.16 - h * 0.45) * (1.0 - sstep(0.5, 1.0, abs(in.q.x))) * exp(-h * 1.7) * sstep(1.0, 0.7, h) * sstep(0.0, 0.34, h);
  float dens = saturate(body * L.mist.w * 1.25);
  float3 v = normalize(in.w - C.camPos.xyz);
  float s = saturate(dot(v, L.sun.xyz));
  float3 col = L.mist.rgb * 1.08 + L.glow.rgb * (0.35 * s * s * s + 0.6 * pow(s, 16.0));
  return float4(col * dens, dens);
}
// long soft shafts where the low sun comes through the tree
vertex LotusMistOut lotus_shaft_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]]) {
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1));
  float h = hash2i(int2(int(k), 3)), h2 = hash2i(int2(int(k), 4));
  float3 from = float3(-5.6 + 4.8 * h, 5.2, -9.4 + 1.2 * h2), dir = -normalize(float3(L.sun.x * 1.2 - 0.25, max(L.sun.y, 0.30) + 0.15, L.sun.z * 0.75));
  float len = 5.4 / max(-dir.y, 0.15); 
  float3 c = from + dir * len * q.y, x = normalize(cross(dir, c - C.camPos.xyz));
  LotusMistOut o;
  o.w = c + x * q.x * (0.16 + 0.35 * h2) * (1.0 + 0.9 * q.y);
  o.q = q; o.seed = h * 17.0;
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
fragment float4 lotus_shaft_fs(LotusMistOut in [[stage_in]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  float e = 1.0 - in.q.x * in.q.x;
  float n = noise.sample(lotusTile, float2(in.q.x * 0.05 + in.seed, in.q.y * 0.10 - L.air.w * 0.006)).r;
  float w = noise.sample(lotusTile, float2(in.seed * 0.37 + L.air.w * 0.004, 0.5), level(0)).g;
  float a = e * e * sin(3.14159 * saturate(in.q.y)) * n * sstep(0.35, 0.75, w) * sstep(0.02, 0.25, in.w.y);
  return float4(L.glow.rgb * a * 0.34 * saturate(L.mist.w * 1.4), 0.0);
}

// ---- small flames, and the light they spread in the damp air
struct LotusFlameOut { float4 pos [[position]]; float2 q; float seed [[flat]]; float k [[flat]]; float big [[flat]]; };
vertex LotusFlameOut lotus_flame_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusLamps& M [[buffer(5)]]) {
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  uint i = k >> 1; bool halo = (k & 1) == 1;
  float4 a = M.at[i];
  float3 to = C.camPos.xyz - a.xyz, x = normalize(float3(to.z, 0.0, -to.x));
  float dist = length(to);
  float s = halo ? 0.20 : max(0.052, dist * C.viewport.w * 4.5);
  LotusFlameOut o;
  o.q = q; o.seed = float(i) * 3.71; o.k = a.w * L.pass.z; o.big = halo ? 1.0 : 0.0;
  float3 p = a.xyz + x * q.x * s * (halo ? 1.0 : 0.62) + float3(0.0, q.y * s + (halo ? 0.0 : 0.012), 0.0) + to / dist * 0.03;
  o.pos = C.viewProj * float4(p, 1.0);
  if (a.w <= 0.001) o.pos = float4(0.0, 0.0, -1.0, 1.0);
  return o;
}
fragment float4 lotus_flame_fs(LotusFlameOut in [[stage_in]], constant LotusU& L [[buffer(2)]]) {
  float2 q = in.q;
  if (in.big > 0.5) { float r = length(q); float g = saturate(1.0 - r); return float4(float3(1.0, 0.46, 0.13) * in.k * g * g * g * 0.075 * (1.0 + L.mist.w), 0.0); }
  // a drop of fire that leans and stretches with the air
  float t = L.air.w + in.seed;
  float sway = 0.16 * sin(t * 1.9) + 0.10 * sin(t * 4.3 + 1.0), tall = 0.80 + 0.10 * sin(t * 3.1 + in.seed) + 0.05 * sin(t * 7.7);
  float y = (q.y + 0.86) / (1.65 * tall);
  float x = q.x - sway * y * y * 0.55;
  float w = 0.34 * pow(saturate(y * 1.25 + 0.02), 0.55) * pow(saturate(1.0 - y), 0.75) * 1.7;
  float d = abs(x) / max(w, 1e-3);
  float a = sstep(1.12, 0.45, d) * sstep(-0.02, 0.06, y) * sstep(1.0, 0.85, y);
  float3 c = mix(float3(2.6, 0.95, 0.20), float3(3.6, 2.35, 0.95), sstep(0.9, 0.15, d) * sstep(0.95, 0.25, y));
  c = mix(c, float3(0.35, 0.40, 0.95), sstep(0.16, 0.0, y) * 0.7);
  return float4(c * a * in.k, 0.0);
}

// ---- what ripples make of a light in the mirror: a long broken track up and down from its image. Drawn into the mirror picture, where the waves of the water bend it once more.
struct LotusTrackOut { float4 pos [[position]]; float2 q; float2 at; float3 col; float seed [[flat]]; };
vertex LotusTrackOut lotus_track_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusLamps& M [[buffer(5)]]) {
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  LotusTrackOut o;
  float3 eye = C.camPos.xyz;                                 // (under the water, looking up at it)
  bool moon = k == 0;
  float3 a = moon ? eye + L.moon.xyz * 60.0 : M.at[k - 1].xyz;
  float w = moon ? L.hours.w * (0.10 + 0.90 * sin(L.moon.w * 3.14159) * sin(L.moon.w * 3.14159)) * (1.0 - L.refr.w * 0.6) * (1.0 - L.amb.w) : M.at[k - 1].w * L.pass.z;
  float3 to = a - eye; float dist = length(to), si = abs(to.y) / dist;
  float F = 0.02 + 0.98 * pow(1.0 - si, 5.0);                // what the water gives back of it: close by hardly anything, and a flame is bright enough to be seen all the same
  float rough = 0.6 + 14.0 * L.refr.y * (0.5 + 0.5 * L.air.z) + 0.5 * L.amb.w;
  float tall = (moon ? 0.135 : 0.085) * dist * rough, wide = max(moon ? 0.022 * dist : 0.030, dist * C.viewport.w * 2.2);
  if (!moon) tall = min(tall, 0.62) * (1.0 - 0.25 * sstep(3.5, 2.0, dist));
  float3 x = normalize(float3(to.z, 0.0, -to.x));
  float up = q.y > 0.0 ? tall : -0.45 * tall;                // longer toward us
  o.pos = C.viewProj * float4(a + x * q.x * wide * 1.6 + float3(0.0, up, 0.0), 1.0);
  o.q = float2(q.x * 1.6, q.y > 0.0 ? 1.0 : -0.45); o.at = float2(q.x, up / dist * 26.0); o.seed = float(k) * 0.373;
  o.col = (moon ? float3(0.92, 0.95, 0.98) * 3.6 : float3(1.0, 0.50, 0.15) * clamp(0.42 / F, 1.6, 9.0)) * w * (1.0 - 0.45 * L.amb.w);
  if (w <= 0.004) o.pos = float4(0.0, 0.0, -1.0, 1.0);
  return o;
}
fragment float4 lotus_track_fs(LotusTrackOut in [[stage_in]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  // whole near the light, further off only the crests that happen to face it
  float far = abs(in.q.y), t = L.air.w;
  float n = noise.sample(lotusTile, float2(in.seed + in.at.x * 0.012, in.at.y * 0.16 - t * 0.055), level(0)).b * 0.6 + noise.sample(lotusTile, float2(in.seed * 1.7 + 0.3 + in.at.x * 0.02, in.at.y * 0.37 + t * 0.075), level(0)).a * 0.4;
  bool moon = in.seed < 0.1;
  float from = moon ? 0.37 + 0.30 * far : 0.18 + 0.50 * far, on = sstep(from, from + (moon ? 0.07 : 0.18), n);
  float x = in.q.x * (1.0 + 0.5 * far) + 0.35 * (n - 0.5) * far;
  float a = (moon ? sstep(1.05, 0.70, abs(x)) : exp(-x * x * 3.2)) * exp(-far * far * 2.6) * sstep(1.0, 0.85, in.q.y) * on;
  return float4(in.col * a, 0.0);
}

// ---- Clawper on its leaf, its feet under the water, and Clawper in the mirror: the same body as mascot_vs, kept to its side of the surface; its legs (a mesh of
// their own, LotusStop.legs) lie out over the leaf and bend down into the water at their ends
constant float LOTUS_LEG = 0.350, LOTUS_KNEE = 0.100, LOTUS_HIP = 0.102;      // how far a leg goes straight out, how tightly it bends, how high it leaves the body (body widths; as in Lotus.swift)
struct LotusBodyOut { float4 pos [[position]]; float3 wpos; float3 wn; float3 lpos; float3 ln; float part; float side [[clip_distance]] [1]; };
// a point of a leg: p.x across, p.y how far along (below 0), p.z up from its middle; G: x how far it is spread to the side, y how far it bends at its end, z turned down as a whole
inline void lotus_leg(thread float3& p, thread float3& n, int part, float4 G) {
  float s = -p.y - LOTUS_LEG, bend = clamp(s / LOTUS_KNEE, 0.0, G.y), rest = max(s - G.y * LOTUS_KNEE, 0.0);
  float2 at = float2(-LOTUS_KNEE * (1.0 - cos(bend)) - rest * sin(bend), min(-p.y, LOTUS_LEG) + LOTUS_KNEE * sin(bend) + rest * cos(bend));     // (up, out)
  float a = bend + G.z, ca = cos(a), sa = sin(a), cg = cos(G.z), sg = sin(G.z);
  at = float2(at.x * cg - at.y * sg, at.x * sg + at.y * cg);
  p = float3(LEGX[part - 1] + p.x + G.x * at.y, LOTUS_HIP + at.x + p.z * ca, at.y + p.z * sa);
  n = float3(n.x, -n.y * -sa + n.z * ca, -n.y * ca + n.z * sa);
}
// how high the water stands against a leg: a little above the still level, where it climbs the felt, and up and down with the waves
inline float lotus_stand(float2 xz, texture2d<float> waves) { return max(0.0035 + 0.9 * waves.sample(linClamp, lotus_simUV(xz), level(1)).b, 0.0); }
vertex LotusBodyOut lotus_body_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]], constant LotusU& L [[buffer(4)]],
                                  texture2d<float> waves [[texture(1)]]) {
  float3 p = V[vid].pos.xyz, n = V[vid].nrm.xyz;
  int part = int(V[vid].pos.w + 0.5);
  bool leg = part >= 1 && part <= 4;
  LotusBodyOut o;
  o.lpos = p;
  if (leg) {
    o.lpos = float3(p.x, 0.24 + p.y, p.z);                       // (the felt is painted on the straight leg; dark where it comes out from under the body)
    lotus_leg(p, n, part, U.ground[part - 1]);
  } else if (part >= 5) {
    float side = part == 5 ? -1.0 : 1.0, a = part == 5 ? U.extra.z : U.extra.w;
    float s = sin(a * 1.5708), th = side * a * 1.15, ct = cos(th), st = sin(th);
    float3 sh = float3(side * 0.44, 0.31, 0.0), q = p - sh;
    q.x *= 1.0 + 0.75 * s;
    p = sh + float3(q.x * ct - q.y * st, q.x * st + q.y * ct + 0.09 * s, q.z); n = float3(n.x * ct - n.y * st, n.x * st + n.y * ct, n.z);
    o.lpos = p;
  }
  o.wpos = (U.model * float4(p, 1.0)).xyz; o.wn = (U.model * float4(n, 0.0)).xyz;
  o.ln = n; o.part = float(part);
  float3 seen = o.wpos;
  if (leg && L.pass.x > 1.5) {
    // the moving surface bends what is under it a little to one side and the other, more the deeper it hangs
    float down = max(-seen.y, 0.0), t = L.air.w, k = float(part) * 1.9; float2 side = normalize((U.model * float4(1.0, 0.0, 0.0, 0.0)).xz);
    float2 slope = waves.sample(linClamp, lotus_simUV(seen.xz), level(2)).xy;
    seen.xz += side * ((0.0023 * sin(down * 50.0 - t * 1.7 + k) + 0.0010 * sin(down * 105.0 + t * 2.3 + k * 2.0) + 0.0012) * sstep(0.0, 0.020, down)) + slope * down * 0.9;
  }
  o.pos = lotus_place(seen, C, L);
  // (a leg ends where the water stands; the picture from below shows a little more of it, so that nothing opens between the two)
  o.side[0] = !leg ? lotus_side(o.wpos.y, L) : L.pass.x > 1.5 ? 0.030 - o.wpos.y : o.wpos.y - (L.pass.x > 0.5 ? 0.0 : lotus_stand(o.wpos.xz, waves));
  return o;
}
struct LotusLegIn { float3 wpos; float3 wn; float3 lpos; float3 ln; float part; };
// The felt of a leg, as mascot_fs paints it, and what the water does to it: soaked it is darker and shines a little, less and less up the leg. y: how wet.
inline float3 lotus_felt(LotusLegIn in, constant Cam& C, constant MascotU& U, constant Rig& R, constant LotusU& L, texture2d<float> noise, float3 V) {
  float3 Ng = normalize(in.wn), lp = in.lpos, fp = lp * 260.0, fp2 = lp * 38.0;
  float3 pert = float3(vnoise3(fp), vnoise3(fp + 31.7), vnoise3(fp + 71.3)) - 0.5, pert2 = float3(vnoise3(fp2 + 5.1), vnoise3(fp2 + 9.4), vnoise3(fp2 + 2.2)) - 0.5;
  float drawn = noise.sample(lotusTile, float2(lp.x + in.part * 0.31, lp.z) * 1.6, level(0)).b - 0.5;
  float soak = sstep(0.034, 0.002, in.wpos.y + 0.022 * drawn + 0.006 * pert2.x);
  float3 wp = (U.model * float4(pert * 0.6 + pert2 * 0.4, 0.0)).xyz, N = normalize(Ng + normalize(wp + 1e-5) * 0.16);
  float mott = vnoise3(lp * 6.0) * 0.6 + vnoise3(lp * 24.0) * 0.4, fleck = vnoise3(lp * 280.0);
  float3 albedo = float3(0.72, 0.20, 0.11) * (0.92 + 0.14 * mott) * (0.95 + 0.08 * fleck) * 0.8;
  albedo *= mix(float3(1.0), float3(0.52, 0.42, 0.40), soak); N = normalize(mix(N, Ng, 0.7 * soak));
  float ao = mix(0.3, 1.0, sstep(0.05, -0.1, min(lp.y, 0.30 - lp.z)));
  float3 col = litSurface(albedo, N, Ng, V, R, ao, 0.55);
  float fres = pow(1.0 - saturate(dot(Ng, V)), 3.0);
  col += (R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz) + 0.35) + R.rimCol.rgb * 0.6) * fres * float3(1.0, 0.7, 0.58) * 0.3 * ao * (1.0 - 0.7 * soak);
  float up = saturate(in.wpos.y / 0.004);
  col += (L.amb.rgb * (0.02 + 0.5 * fres) + R.keyCol.rgb * 0.035 * pow(saturate(dot(N, normalize(R.keyDir.xyz + V))), 14.0)) * soak * up;
  return col;
}
fragment float4 lotus_leg_fs(LotusLegIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]], constant Rig& R [[buffer(3)]], constant LotusU& L [[buffer(4)]], texture2d<float> noise [[texture(0)]]) {
  return float4(applyFog(lotus_felt(in, C, U, R, L, noise, normalize(C.camPos.xyz - in.wpos)), in.wpos, C, R), 1.0);
}
// under the water: the nets run over it, the water takes its red the deeper it goes
fragment float4 lotus_leg_under_fs(LotusLegIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]], constant Rig& R [[buffer(3)]], constant LotusU& L [[buffer(4)]],
                                   texture2d<float> noise [[texture(0)]], texture2d<float> net [[texture(2)]], texture2d<float> shade [[texture(3)]]) {
  float3 col = lotus_felt(in, C, U, R, L, noise, normalize(C.camPos.xyz - in.wpos));
  float down = max(-in.wpos.y, 0.0), n = lotus_light(in.wpos, net, shade, L, 1.2, 1.6, true).x;
  col *= mix(1.0, mix(0.50, 1.40, n), 0.9 * saturate(down / 0.015) * (0.45 + 0.55 * saturate(in.wn.y + 0.5)));
  // (more of the water's own green and gold than so little water has, or it would look dry)
  col = lotus_clear(col, 1.1 + 15.0 * down, L) * (0.86 - 0.34 * sstep(0.0, 0.07, down));
  // the sky on the water over it, a breath of it, broken by the ripples
  col += L.amb.rgb * 0.030 * (0.5 + n);
  return float4(col, max(down, 0.002));
}
// its shadow on the stones
vertex LotusShadeOut lotus_leg_shade_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], constant MascotU& U [[buffer(2)]], constant LotusU& L [[buffer(4)]]) {
  float3 p = V[vid].pos.xyz, n = V[vid].nrm.xyz; int part = int(V[vid].pos.w + 0.5);
  lotus_leg(p, n, part, U.ground[part - 1]);
  LotusShadeOut o; o.pos = lotus_shadeAt((U.model * float4(p, 1.0)).xyz, L); o.up = 0.36;
  return o;
}

// ---- drops, petals and leaves lying on the water, fireflies: small bodies placed one by one
struct LotusBit { float4 at; float4 turn; float4 col; };       // xyz, w size; x turned by, y tilt, z kind, w a number of its own (a flying drop: xy and w its speed); rgb, w fade
struct LotusBitOut { float4 pos [[position]]; float3 w; float2 q; float4 col; float kind [[flat]]; float seed [[flat]]; float3 x; float3 y; };
vertex LotusBitOut lotus_bit_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusBit* I [[buffer(3)]]) {
  LotusBit b = I[k];
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  LotusBitOut o;
  o.kind = b.turn.z; o.seed = b.turn.w; o.q = q; o.col = b.col;
  float s = b.at.w;
  if (b.turn.z < 0.5 || b.turn.z > 2.5) {                      // facing us: a drop, a firefly
    float3 f = normalize(C.camPos.xyz - b.at.xyz); o.x = normalize(cross(float3(0.0, 1.0, 0.0), f)); o.y = cross(f, o.x);
    float3 v = b.turn.xyw; float fast = length(v);
    if (b.turn.z < 0.5 && fast > 0.05) {                       // thrown water is drawn out along its way
      v -= f * dot(v, f); float side = length(v);
      o.y = v / max(side, 1e-3); o.x = cross(o.y, f); o.y *= 1.0 + min(side * 0.55, 1.5);
    }
    if (b.turn.z > 2.5) s = max(s, length(C.camPos.xyz - b.at.xyz) * C.viewport.w * 3.0);
  } else {                                                     // lying on the water or falling through the air
    float c = cos(b.turn.x), n = sin(b.turn.x), ct = cos(b.turn.y), st = sin(b.turn.y);
    o.x = float3(c * ct, st, n * ct); o.y = float3(-n, 0.0, c);
  }
  o.w = b.at.xyz + (o.x * q.x + o.y * q.y) * s;
  o.pos = C.viewProj * float4(o.w, 1.0);
  return o;
}
fragment float4 lotus_bit_fs(LotusBitOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]], texture2d<float> pano [[texture(5)]]) {
  float2 q = in.q; float r = length(q), aa = fwidth(r) + 1e-4;
  float3 V = normalize(C.camPos.xyz - in.w);
  if (in.kind > 2.5) { float g = saturate(1.0 - r); return float4(float3(0.85, 1.0, 0.30) * in.col.w * (g * g * 0.25 + 2.2 * pow(g, 6.0)), 0.0); }
  if (in.kind < 0.5 && in.col.w < 0.0) {
    // a drop falling: clear, so mostly what is behind it; a soft light along its middle from the sky and from the lamps round it, never darker than that
    float a = sstep(1.0, 0.2, r);
    float3 way = float3(-V.x, 0.35, -V.z), c = lotus_sky(normalize(way), L, pano, 0.01) * 0.35 + L.amb.rgb * 0.45 + L.sunCol.rgb * 0.04 + float3(1.0, 0.52, 0.18) * 0.10 * L.pass.z;
    return float4(c * a * 0.55, a * 0.12);
  }
  if (in.kind < 0.5) {
    // a bead of water: the sky in it upside down, a bright foot where the light gathers, one small window of light
    float a = sstep(1.0, 1.0 - 2.0 * aa, r) * in.col.w; if (a <= 0.0) discard_fragment();
    float3 N = normalize(in.x * q.x + normalize(in.y) * q.y + V * sqrt(max(1.0 - r * r, 0.0)));
    float3 R = reflect(-V, N); float fr = 0.03 + 0.97 * pow(1.0 - saturate(dot(N, V)), 4.0);
    float3 c = in.col.rgb * (0.45 + 0.9 * saturate(0.5 - 0.6 * q.y)) + lotus_sky(normalize(float3(R.x, abs(R.y) + 0.05, -abs(R.z))), L, pano, 0.01) * (fr * 0.9 + 0.05);
    float3 H = normalize(L.sun.xyz + V); c += (L.sunCol.rgb + L.amb.rgb) * 1.1 * pow(saturate(dot(N, H)), 90.0);
    return float4(c * a, a * 0.80);      // (a little of the leaf shows through it: it is never a black dot)
  }
  // a petal of the frangipani (1) or a leaf (2)
  float w = in.kind < 1.5 ? 0.62 * pow(saturate(1.0 - pow(abs(q.x), 2.2)), 0.6) * (0.75 + 0.25 * q.x) : 0.42 * (1.0 - q.x * q.x);
  float d = abs(q.y) - w, a = sstep(fwidth(d), -fwidth(d), d) * in.col.w; if (a <= 0.0) discard_fragment();
  float3 N = normalize(cross(in.x, in.y)); if (dot(N, V) < 0.0) N = -N;
  float3 col = in.col.rgb;
  if (in.kind < 1.5) col = mix(float3(0.85, 0.52, 0.06), col, sstep(-0.95, -0.15, q.x + 0.3 * abs(q.y)));
  else col *= 0.75 + 0.5 * sstep(0.0, 0.10, abs(q.y));
  col *= L.sunCol.rgb * (0.30 + 0.55 * abs(dot(N, L.sun.xyz))) + L.amb.rgb * 0.95;
  float4 air = lotus_air(in.w, C, L, noise);
  return float4((col * air.w + air.rgb) * a, a);
}

// ---- rain in the air: thin, slanting, soft
struct LotusRainOut { float4 pos [[position]]; float2 q; float fade; };
vertex LotusRainOut lotus_rain_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]]) {
  float2 q = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1));
  float h = hash2i(int2(int(k), 1)), h2 = hash2i(int2(int(k), 2)), h3 = hash2i(int2(int(k), 3));
  float z = -1.2 - 9.0 * h * h, wide = 1.6 - z * 1.15, fall = 7.5 + 2.0 * h3;
  float y = 4.6 * (1.0 - fract(L.air.w * fall / 4.6 + h3 * 7.0)) - 0.2;
  float3 p = float3((h2 * 2.0 - 1.0) * wide + (y - 2.0) * 0.10 * L.air.z, y, z);
  p.xz = lotus_rot(L.more.x) * p.xz;
  LotusRainOut o;
  float3 fallen = float3(0.012 * L.air.z, 0.16, 0.0), off = p - C.camPos.xyz;
  float px = length(off) * C.viewport.w, w = max(0.0014, px * 1.25);
  p += fallen * q.y + normalize(cross(fallen, off)) * (q.x * w);      // (its face to us, on the screens at the sides too)
  o.q = q; o.fade = saturate(0.0011 / px * 1.3) * sstep(0.0, 0.15, y);
  // (none falls between us and Clawper's face)
  float2 way = normalize(L.seat.xy - C.camPos.xz), at = p.xz - C.camPos.xz; float along = dot(at, way);
  if (along < length(L.seat.xy - C.camPos.xz) + 0.1) o.fade *= mix(1.0, sstep(0.24, 0.34, abs(at.x * way.y - at.y * way.x) * length(L.seat.xy - C.camPos.xz) / max(along, 0.1)), L.seat.w);
  o.pos = C.viewProj * float4(p, 1.0);
  return o;
}
fragment float4 lotus_rain_fs(LotusRainOut in [[stage_in]], constant LotusU& L [[buffer(2)]]) {
  float a = max(1.0 - in.q.x * in.q.x, 0.0) * max(in.q.y * (1.0 - in.q.y), 0.0) * 4.0 * in.fade * L.amb.w;
  return float4((L.amb.rgb * 0.9 + L.sunCol.rgb * 0.1) * a * 0.13, a * 0.06);
}
// The sky we leave into: that of the hour, clear and without clouds. K: how far it has come; first high up, and over the trees last.
vertex FSOut lotus_clearing_vs(uint vid [[vertex_id]]) { FSOut o; float2 p = float2(float((vid << 1) & 2), float(vid & 2)); o.ndc = p * 2.0 - 1.0; o.pos = float4(o.ndc, 0.5, 1.0); return o; }
fragment float4 lotus_clearing_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant float& K [[buffer(3)]]) {
  float3 d = viewRay(in.ndc, C);
  float up = 1.0 - exp(-max(d.y, 0.0) * 2.6), a = K * sstep(-0.05, 0.40, d.y);
  float3 sky = mix(float3(0.17, 0.33, 0.60), float3(0.040, 0.115, 0.34), up) * L.hours.x + mix(float3(0.42, 0.27, 0.27), float3(0.045, 0.075, 0.22), up) * (L.hours.y + L.hours.z) + float3(0.0065, 0.0085, 0.018) * L.hours.w;
  return float4(sky * a, a);
}
