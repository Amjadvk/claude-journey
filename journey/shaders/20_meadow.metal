// Dusk meadow: sky with sunset clouds, far tree line, terrain and tall backlit grass.
// Cam params: p0 = wind (dir.x, dir.z, strength, gust speed); p1 = rock (xyz, radius);
//             p2 = (fog density, train phase 0..1 or -1, 0, 0)

// Time of day: p3 = (day, night, dawn share of the dusk look, sun elevation); sunDir.w = travel darkness.
// Weather: sunCol.w = overcast 0…1 (a grey, rainy-day sky). The season (buffer 4 of the terrain and grass)
// tints the ground: lush green, sun-dried gold, snow, flowers in the grass.
struct MeadowS { float4 a; float4 b; float4 c; };   // a (lush, dry, snow, overcast), b (blossom, colour rgb), c (bare, haze, 0, 0)

// a flat rainy-day grey made from a colour's brightness
inline float3 meadow_overcast(float3 col, float k) {
  float l = dot(col, float3(0.30, 0.55, 0.15));
  return mix(col, float3(l) * float3(0.93, 0.97, 1.04), k);
}
// The key light (sunDir.xyz / sunCol) is the sun by day and dusk, the moon at night.
constant float3 MEADOW_MOON = float3(-0.118, 0.228, -0.966);

inline float3 meadow_sunDirection(constant Cam& C) {
  float e = C.p3.w;
  float2 az = normalize(float2(0.30, -1.0));
  return normalize(float3(az.x * cos(e), sin(e), az.y * cos(e)));
}

// the colours of the sky for the current hour (dusk = the original look)
struct MeadowPal { float3 horA, horB, mid, zen, glowA, glowB, cloudLit, cloudShade; float cov; };
inline MeadowPal meadow_palette(constant Cam& C) {
  float day = C.p3.x, nt = C.p3.y, dawn = C.p3.z;
  float dusk = saturate(1.0 - day - nt);
  MeadowPal P;
  // dusk (evening) -> dawn variant is cooler and paler
  float3 horA = mix(float3(0.13, 0.08, 0.14), float3(0.15, 0.13, 0.19), dawn);
  float3 horB = mix(float3(0.85, 0.34, 0.15), float3(0.62, 0.42, 0.33), dawn);
  float3 mid = mix(float3(0.11, 0.07, 0.16), float3(0.11, 0.11, 0.19), dawn);
  float3 zen = mix(float3(0.025, 0.04, 0.11), float3(0.035, 0.055, 0.12), dawn);
  float3 gA = mix(float3(1.4, 0.62, 0.24), float3(1.0, 0.72, 0.52), dawn);
  float3 gB = mix(float3(3.0, 1.45, 0.55), float3(1.9, 1.3, 0.85), dawn);
  float3 cl = mix(float3(1.25, 0.5, 0.26), float3(0.95, 0.62, 0.5), dawn);
  float3 cs = mix(float3(0.07, 0.05, 0.10), float3(0.09, 0.08, 0.12), dawn);
  // day: hazy, softly overcast, low contrast
  float3 dHorA = float3(0.30, 0.33, 0.37), dHorB = float3(0.44, 0.44, 0.43);
  float3 dMid = float3(0.20, 0.26, 0.36), dZen = float3(0.09, 0.15, 0.27);
  float3 dGA = float3(0.30, 0.28, 0.24), dGB = float3(0.42, 0.39, 0.33);
  float3 dCl = float3(0.46, 0.47, 0.49), dCs = float3(0.25, 0.27, 0.31);
  // night: moonlit, deep blue
  float3 nHorA = float3(0.016, 0.022, 0.045), nHorB = float3(0.035, 0.045, 0.075);
  float3 nMid = float3(0.010, 0.015, 0.036), nZen = float3(0.004, 0.006, 0.017);
  float3 nCl = float3(0.055, 0.065, 0.095), nCs = float3(0.010, 0.013, 0.024);
  P.horA = horA * dusk + dHorA * day + nHorA * nt;
  P.horB = horB * dusk + dHorB * day + nHorB * nt;
  P.mid = mid * dusk + dMid * day + nMid * nt;
  P.zen = zen * dusk + dZen * day + nZen * nt;
  P.glowA = gA * dusk + dGA * day;
  P.glowB = gB * dusk + dGB * day;
  P.cloudLit = cl * dusk + dCl * day + nCl * nt;
  P.cloudShade = cs * dusk + dCs * day + nCs * nt;
  P.cov = 0.5 - 0.07 * day;
  return P;
}

inline float3 meadowHorizon(float3 d, constant Cam& C, constant AtmosS& A, texture2d<float> SV) {
  float night = C.sunDir.w;
  MeadowPal P = meadow_palette(C);
  float3 sd = meadow_sunDirection(C);
  float2 dh = normalize(d.xz + float2(1e-5, 0.0));
  float2 sh = normalize(sd.xz);
  float az = dot(dh, sh) * 0.5 + 0.5;
  float day = C.p3.x, nt = C.p3.y;
  float dusk = saturate(1.0 - day - nt);
  float3 hor = mix(P.horA, P.horB, pow(az, mix(5.0, 2.0, day)));
  hor += float3(1.1, 0.45, 0.16) * pow(az, 80.0) * dusk * (1.0 - C.p3.z * 0.5);
  // the moon brightens the horizon below it a little
  float2 mh = normalize(MEADOW_MOON.xz);
  hor += float3(0.02, 0.026, 0.04) * pow(dot(dh, mh) * 0.5 + 0.5, 8.0) * nt;
  if (A.sun.w > 0.001) hor = mix(hor, atmos_horizon(d, A, SV), A.sun.w);
  float3 nightHor = float3(0.018, 0.022, 0.05) + float3(0.04, 0.02, 0.02) * pow(az, 6.0);
  float oc = C.sunCol.w;
  hor = meadow_overcast(hor, oc * 0.85) * (1.0 - 0.25 * oc);
  return mix(hor, nightHor, night);
}

// a loose flock: nine small dark birds, wings flapping, drifting right to left across the sky
inline float3 meadow_birds(float3 col, float3 d, float h, constant Cam& C, float3 hor) {
  float pr = C.p2.z;
  float az = atan2(d.x, -d.z);
  float headAz = mix(0.85, -0.75, pr);
  if (az < headAz - 0.08 || az > headAz + 0.2) return col;
  float t = C.camPos.w;
  float px = C.viewport.w;
  float a = 0.0;
  for (int i = 0; i < 9; i++) {
    float fi = float(i);
    float h1 = hash2i(int2(i, 801)), h2 = hash2i(int2(i, 802)), h3 = hash2i(int2(i, 803));
    float bAz = headAz + fi * 0.016 + h1 * 0.03 + 0.006 * sin(t * 0.35 + fi);
    float bEl = 0.16 + (fi - 4.0) * 0.004 * (i % 2 == 0 ? 1.0 : -1.0) + (h2 - 0.5) * 0.05 + 0.004 * sin(t * 0.5 + fi * 1.7);
    float s = 0.0042 + 0.0018 * h3;                       // half wing span in radians
    float2 q = float2((az - bAz) * cos(bEl), h - sin(bEl)) / s;
    if (abs(q.x) > 1.2 || abs(q.y) > 1.2) continue;
    float flap = sin(t * (7.0 + 3.0 * h3) + fi * 2.1);
    float ax = abs(q.x);
    float wy = (0.55 * flap - 0.1) * pow(ax, 0.9) + 0.18 * ax * (1.0 - ax);
    float dist = abs(q.y - wy);
    float w = 0.16 * (1.0 - 0.6 * ax) + 0.04;
    float aa = px / s;
    float m = (1.0 - sstep(w - aa, w + aa, dist)) * (1.0 - sstep(1.0 - aa, 1.0 + aa, ax));
    a = max(a, m);
  }
  float fade = sstep(0.0, 0.08, pr) * (1.0 - sstep(0.92, 1.0, pr));
  return mix(col, hor * 0.22 + float3(0.004, 0.004, 0.006), a * 0.85 * fade);
}

inline float3 meadowSky(float3 d, constant Cam& C, constant AtmosS& A, texture2d<float> SV, float4 vc = float4(0.0, 0.0, 0.0, -1.0)) {
  float t = C.camPos.w;
  float night = C.sunDir.w, dayK = 1.0 - night;
  float day = C.p3.x, nt = C.p3.y;
  float dusk = saturate(1.0 - day - nt);
  MeadowPal P = meadow_palette(C);
  float3 sd = meadow_sunDirection(C);
  float h = d.y;
  float mu = dot(d, sd);
  float3 hor = meadowHorizon(d, C, A, SV);
  float3 mid = mix(P.mid, float3(0.012, 0.016, 0.04), night);
  float3 zen = mix(P.zen, float3(0.003, 0.005, 0.014), night);
  float3 col = mix(hor, mid, sstep(-0.01, 0.17, h));
  col = mix(col, zen, sstep(0.10, 0.62, h));
  // the sun: a low glow at dusk, a broad soft brightness through haze by day (no hard disc)
  col += P.glowA * pow(saturate(mu), mix(22.0, 5.0, day)) * 0.4 * dayK;
  col += P.glowB * pow(saturate(mu), mix(260.0, 40.0, day)) * mix(1.8, 0.7, day) * dayK;
  col += float3(70.0, 38.0, 16.0) * sstep(0.99988, 0.99994, mu) * dayK * dusk * dusk * dusk * (1.0 - 0.55 * C.p3.z);
  // the physical sky (05_atmos): replaces the painted gradient and sun by day and at dusk, the night stays painted
  float pk = A.sun.w * dayK;
  float3 skyUp = float3(0.0), sunP = float3(0.0);
  if (pk > 0.001) {
    float3 phys = atmos_sky(d, A, SV) + atmos_sun(d, A, C.viewport.w, 1.0);
    col = mix(col, phys, pk);
    skyUp = atmos_sky(float3(0.0, 1.0, 0.0), A, SV);
    sunP = atmos_grade(A.sunT.rgb, A);
  }
  // the moon at night: a soft halo now, the disc after the clouds so they can drift across it
  float mm = dot(d, MEADOW_MOON);
  float moonK = nt * dayK;
  if (moonK > 0.001) {
    col += (float3(0.05, 0.065, 0.10) * pow(saturate(mm), 18.0) + float3(0.16, 0.19, 0.26) * pow(saturate(mm), 700.0)) * moonK;
  }
  // stars come out overhead (and everywhere at night)
  float starK = mix(max(night, nt * 0.6), night * night, day);   // no stars in a daylit sky
  float sa = sstep(0.06, 0.45, h) * (0.12 * (1.0 - day) + 0.88 * starK);
  sa = max(sa, sstep(0.02, 0.25, h) * nt * 0.4);
  if (sa > 0.001) {
    col += (starField(d, 95.0, t, 0.3, 6.0, C.viewport.w) + starField(d, 210.0, t, 0.12, 1.6, C.viewport.w)) * sa;
  }

  float cloudA = 0.0;
  if (vc.a >= 0.0) {
    // volumetric clouds (06_vclouds): the pass gives light amounts, coloured here with this sky's palette
    float3 ld = normalize(mix(sd, MEADOW_MOON, nt));
    float toward = pow(saturate(dot(d, ld) * 0.5 + 0.5), 5.0);
    float3 litCol = mix(P.cloudLit, P.cloudLit * float3(0.6, 0.64, 1.6) * (1.0 - day), sstep(0.06, 0.4, h) * dusk);
    litCol *= mix(0.9, 0.7, day + nt * 0.4);
    float3 shadowCol = mix(P.cloudShade, P.cloudShade * float3(1.7, 1.4, 1.0), toward * dusk) * 0.8;
    if (pk > 0.001) {
      float3 horP = atmos_horizon(d, A, SV);
      litCol = mix(litCol, sunP * 0.075, pk);
      shadowCol = mix(shadowCol, skyUp * 0.8 + horP * 0.3, pk);
    }
    litCol *= 1.0 - 0.45 * nt;                       // moonlit clouds stay quiet
    litCol = mix(litCol, zen * 0.4, night);
    shadowCol = mix(shadowCol, zen * 0.7, night);
    col = col * vc.a + litCol * vc.r + shadowCol * vc.g + hor * vc.b;
    cloudA = 1.0 - vc.a;
  } else if (h > 0.004) {
    // painted cloud deck, lit from below by the low sun (soft grey by day, moon-edged at night)
    float2 uv = d.xz / (h + 0.06);
    uv += float2(t * 0.0035, t * 0.001);
    float2 q = uv * float2(0.32, 0.85);
    float n = fbmN(q * 1.25 + 3.0, 6);
    float n2 = fbmN(q * 2.6 + 11.0, 4);
    n = n * 0.75 + n2 * 0.25;
    float cov = P.cov + 0.06 * sin(t * 0.01);
    float dens = sstep(cov, cov + mix(0.22, 0.3, day), n);
    if (dens > 0.0) {
      float3 ld = normalize(mix(sd, MEADOW_MOON, nt));
      float2 sun2 = normalize(ld.xz / (ld.y + 0.06) - d.xz / (h + 0.06) + 1e-4);
      float2 qs = (uv + sun2 * 0.06) * float2(0.32, 0.85);
      float m = fbmN(qs * 1.25 + 3.0, 6) * 0.75 + fbmN(qs * 2.6 + 11.0, 4) * 0.25;
      float lit = saturate((n - m) * 6.0 + 0.35);
      float toward = pow(saturate(dot(d, ld) * 0.5 + 0.5), 5.0);
      float3 litCol = mix(P.cloudLit, P.cloudLit * float3(0.6, 0.64, 1.6) * (1.0 - day), sstep(0.06, 0.4, h) * dusk);
      litCol *= mix(0.35 + 2.6 * toward, 0.8 + 0.5 * toward, day + nt * 0.4);
      float3 shadowCol = mix(P.cloudShade, P.cloudShade * float3(1.7, 1.4, 1.0), toward * dusk);
      if (pk > 0.001) {
        float3 horP = atmos_horizon(d, A, SV);
        float3 litP = sunP * (0.035 + 0.22 * toward) + skyUp * 1.05 + horP * 0.35;
        float3 shP = skyUp * 0.75 + horP * 0.32 + sunP * 0.012;
        litCol = mix(litCol, litP, pk);
        shadowCol = mix(shadowCol, shP, pk);
      }
      float3 cc = mix(shadowCol, litCol, lit * (0.55 + 0.45 * (1.0 - dens)));
      cc = mix(cc, zen * 0.7, night);
      float a = dens * sstep(0.004, 0.07, h) * 0.95;
      col = mix(col, cc, a);
      cloudA = a;
    }
  }
  if (moonK > 0.001) {
    float disc = sstep(0.99993, 0.999955, mm);
    if (disc > 0.0) {
      float3 mu3 = normalize(cross(MEADOW_MOON, float3(0.0, 1.0, 0.0)));
      float2 mp = float2(dot(d, mu3), dot(d, cross(mu3, MEADOW_MOON))) * 160.0;
      float maria = 0.78 + 0.22 * fbmN(mp * 1.3 + 4.0, 3);
      col = mix(col, float3(1.5, 1.55, 1.62) * maria, disc * moonK * (1.0 - 0.75 * cloudA));
    }
  }

  // a rainy day: the cloud deck closes over, the sun and stars are hidden
  float oc = C.sunCol.w;
  if (oc > 0.001) {
    float2 uvo = d.xz / (max(h, 0.0) + 0.08) + float2(t * 0.006, 0.0);
    float n = fbmN(uvo * float2(0.5, 1.1) + 7.0, 4);
    float3 deck = meadow_overcast(mix(hor, mid * 1.6 + 0.01, sstep(0.0, 0.5, h)), 1.0) * (0.75 + 0.35 * n) * (1.0 - 0.3 * oc);
    col = mix(col, deck, oc * 0.92 * sstep(-0.02, 0.02, h));
  }
  // a rare, loose flock of small birds crossing far away (p2.z = progress, < 0 when none)
  if (C.p2.z >= 0.0 && C.p2.z <= 1.0 && h > 0.05 && h < 0.34) col = meadow_birds(col, d, h, C, hor);
  // a meteor shower some night (p2.z - 2 = its progress)
  if (C.p2.z >= 2.0) col += meteorShower(d, C.p2.z - 2.0, C.viewport.w, -3.02, 1.0, 0.08, 0.2) * (1.0 - cloudA) * (1.0 - oc);

  // silhouettes along the horizon: far hills, a tree line, and now and then a distant train
  float az = atan2(d.x, -d.z);
  float3 haze = hor;
  float hillE = 0.012 + 0.032 * fbmN(float2(az * 4.0, 3.1), 4);
  float canopy = sstep(0.32, 0.72, fbmN(float2(az * 7.0, 7.7), 3));
  float treeE = 0.002 + canopy * (0.016 + 0.012 * vnoise(float2(az * 150.0, 1.0))) + 0.0035 * vnoise(float2(az * 620.0, 2.0)) * canopy;
  float tp = C.p2.y;
  if (tp >= 0.0) {
    float head = mix(-0.75, 0.65, tp);
    float rel = (az - head) / 0.11;
    if (rel > -1.0 && rel < 0.0 && h > 0.0012 && h < 0.0062) {
      float car = fract(rel * 6.0);
      float gap = step(0.04, car) * step(car, 0.97);
      float win = step(0.003, h) * step(h, 0.0048) * step(0.25, fract(car * 5.0)) * step(fract(car * 5.0), 0.7);
      float3 body = haze * 0.18;
      float3 lightC = float3(1.1, 0.62, 0.26) * (0.4 + 1.2 * max(night, C.p3.y)) * (1.0 - 0.8 * C.p3.x);
      if (gap > 0.5) return mix(body, lightC, win);
    }
  }
  float px = C.viewport.w;
  float mistK = C.p2.w * 0.55;
  float3 hillC = mix(haze * mix(0.42, 0.8, mistK), haze * mix(0.62, 0.9, mistK), sstep(treeE, hillE, h));
  col = mix(col, hillC, 1.0 - sstep(hillE - px, hillE + px, h));
  col = mix(col, haze * mix(0.16, 0.6, mistK) + float3(0.004, 0.004, 0.006), 1.0 - sstep(treeE - px, treeE + px, h));
  return col;
}

fragment float4 meadow_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]],
                              constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                              texture2d<float> VC [[texture(12)]]) {
  float3 d = viewRay(in.ndc, C);
  float4 vc = VC.get_width() > 1 ? vc_read(VC, ndcToUV(in.ndc)) : float4(0.0, 0.0, 0.0, -1.0);
  return float4(meadowSky(d, C, A, SV, vc), 1.0);
}

inline float3 meadowFog(float3 col, float3 wpos, constant Cam& C, constant AtmosS& A, texture2d<float> SV) {
  float3 v = wpos - C.camPos.xyz;
  float dist = length(v);
  float3 haze = meadowHorizon(v / dist, C, A, SV) * 0.55 * (1.0 - 0.3 * A.sun.w);
  float f = 1.0 - exp(-dist * C.p2.x);
  // morning ground mist: thicker low down and further away
  float ground = wpos.y - (0.10 * sin(wpos.x * 0.21 + 0.7) * sin(wpos.z * 0.17 + 0.3));
  f = max(f, C.p2.w * sstep(1.5, 22.0, dist) * exp(-max(ground, 0.0) * 1.6) * 0.75);
  return mix(col, haze * (1.0 + 0.4 * C.p2.w), f);
}

// ------------------------------------------------------------------ terrain
struct TVert { float4 pos; float4 nrm; };
struct TOut { float4 pos [[position]]; float3 wpos; float3 n; };

vertex TOut terrain_vs(const device TVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  TOut o;
  o.wpos = V[vid].pos.xyz;
  o.n = V[vid].nrm.xyz;
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  return o;
}

fragment float4 terrain_fs(TOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                           constant MeadowS& S [[buffer(4)]],
                           constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  float3 N = normalize(in.n);
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 L = C.sunDir.xyz;
  float dist = distance(C.camPos.xyz, in.wpos);
  float2 xz = in.wpos.xz;
  float patch = vnoise(xz * 0.22) * 0.55 + vnoise(xz * 1.4) * 0.3 + vnoise(xz * 6.0) * 0.15;
  float3 albedo = mix(float3(0.030, 0.045, 0.014), float3(0.085, 0.095, 0.03), patch);
  albedo = mix(albedo, float3(0.13, 0.095, 0.045), sstep(0.58, 0.78, vnoise(xz * 0.07 + 4.0)) * 0.7);
  // the season: fresher green, or dried to straw, or under snow
  albedo = mix(albedo, albedo * float3(0.75, 1.25, 0.8), S.a.x * 0.6);
  albedo = mix(albedo, float3(0.12, 0.10, 0.05) * (0.7 + 0.6 * patch), S.a.y * 0.55);
  albedo = mix(albedo, float3(0.62, 0.66, 0.72) * (0.85 + 0.15 * patch), S.a.z * sstep(0.25, 0.6, patch + 0.35 * S.a.z) * sstep(0.3, 0.8, N.y));
  float farK = sstep(5.0, 28.0, dist);
  float trans = pow(saturate(dot(-V, L)), 10.0);
  float3 lit = albedo * (C.sunCol.rgb * (0.12 * saturate(dot(N, L) + 0.4) + 0.5 * trans) + R.ambTop.rgb * 1.2);
  float3 root = albedo * R.ambTop.rgb * 0.3;
  float3 col = mix(root, lit, farK);
  float3 rp = C.p1.xyz;
  float sh = sstep(0.2, 1.4, distance(in.wpos.xz, rp.xz) / C.p1.w);
  col *= mix(0.25, 1.0, sh);
  return float4(meadowFog(col, in.wpos, C, A, SV), 1.0);
}

// ------------------------------------------------------------------ grass
struct GInst { float4 posH; float4 shape; float4 look; };  // posH xyz + height; shape width, yaw, lean, type; look hue, dryness, phase
struct GOut {
  float4 pos [[position]];
  float3 wpos;
  float3 n;
  float2 uv;
  float type;
  float3 look;
  float dof;
  float3 haze;     // aerial-perspective colour and amount, worked out per vertex
  float fogK;
  float scatter;   // how directly this blade sits between us and the sun
};

vertex GOut grass_vs(const device float2* blade [[buffer(0)]], const device GInst* inst [[buffer(4)]],
                     uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]],
                     constant AtmosS& AS [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  GInst g = inst[iid];
  float2 bv = blade[vid];
  float y = bv.y;
  float t = C.camPos.w;
  float3 base = g.posH.xyz;
  float H = g.posH.w;
  float type = g.shape.w;
  float d = distance(base, C.camPos.xyz);
  float dof = saturate((1.3 - d) / 0.7);

  float w = g.shape.x;
  if (type > 0.5 && type < 1.5) {
    float head = saturate((y - 0.74) / 0.26);
    w *= (y > 0.74) ? (0.5 + 3.4 * sin(head * 3.1416) * (1.0 - head * 0.3)) : 0.38;
  } else {
    w *= 1.0 - pow(y, 1.7) * 0.94;
  }
  w *= 1.0 + dof * 0.7;

  float yaw = g.shape.y;
  float2 fwd = float2(sin(yaw), cos(yaw));
  float2 side = float2(fwd.y, -fwd.x);

  float2 wd = normalize(C.p0.xy);
  float2 gq = base.xz * 0.16 - wd * t * C.p0.w;
  float gust = vnoise(gq) * 0.68 + vnoise(gq * 2.3 + 5.0) * 0.32;
  float wave = sin(dot(base.xz, wd) * 0.8 - t * 1.6) * 0.5 + 0.5;
  float strength = C.p0.z * (0.2 + 0.8 * gust * gust) * (0.65 + 0.35 * wave);
  float flutter = sin(t * (2.6 + g.look.z * 2.4) + g.look.z * 6.28) * (0.04 + 0.06 * gust);
  float2 lean = fwd * g.shape.z;
  float2 bendV = lean + wd * (strength + flutter);
  float A = length(bendV);
  float2 bdir = bendV / max(A, 1e-4);
  A = max(A, 1e-3);
  float hz = H * sin(A * y) / A;
  float off = H * (1.0 - cos(A * y)) / A;
  float3 p = base + float3(side.x, 0.0, side.y) * bv.x * w + float3(bdir.x, 0.0, bdir.y) * off + float3(0.0, hz, 0.0);

  float3 T = normalize(float3(bdir.x * sin(A * y), cos(A * y), bdir.y * sin(A * y)));
  float3 S = float3(side.x, 0.0, side.y);
  float3 n = normalize(cross(S, T));
  n = normalize(n + S * bv.x * 1.4);

  GOut o;
  o.wpos = p;
  o.pos = C.viewProj * float4(p, 1.0);
  o.n = n;
  o.uv = float2(bv.x * 2.0, y);
  o.type = type;
  o.look = g.look.xyz;
  o.dof = dof;
  float3 v = p - C.camPos.xyz;
  float dist = length(v);
  o.haze = meadowHorizon(v / dist, C, AS, SV) * 0.5 * (1.0 - 0.3 * AS.sun.w);
  o.fogK = 1.0 - exp(-dist * C.p2.x);
  o.fogK = max(o.fogK, C.p2.w * sstep(1.5, 22.0, dist) * exp(-max(p.y - base.y, 0.0) * 1.6) * 0.75);
  o.haze *= 1.0 + 0.4 * C.p2.w;
  float vl = saturate(dot(v / dist, C.sunDir.xyz));
  o.scatter = pow(vl, 12.0) * 0.45 + pow(vl, 4.0) * 0.05;
  return o;
}

fragment float4 grass_fs(GOut in [[stage_in]], bool ff [[front_facing]],
                         constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(4)]]) {
  float y = in.uv.y;
  float across = abs(in.uv.x);
  int type = int(in.type + 0.5);
  float alpha = 1.0 - sstep(0.75, 1.0, across);
  bool head = type == 1 && y > 0.74;
  if (head) {
    float fib = vnoise(float2(in.uv.x * 7.0, y * 90.0)) * 0.6 + vnoise(float2(in.uv.x * 19.0, y * 210.0)) * 0.4;
    alpha = saturate((1.0 - across * across) * 1.6 - 0.25) * (0.35 + 0.9 * fib);
  }
  if (in.dof > 0.0) {
    alpha = mix(alpha, exp(-across * across * 2.5) * 0.7, in.dof);
  }


  float3 N = ff ? in.n : -in.n;
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 L = C.sunDir.xyz;
  float hue = in.look.x, dry = in.look.y;

  float3 albedo;
  float3 transTint;
  if (type == 2) {
    albedo = mix(float3(0.075, 0.10, 0.045), float3(0.10, 0.12, 0.055), hue);
    transTint = float3(1.15, 1.35, 0.68);
  } else if (head) {
    albedo = mix(float3(0.13, 0.14, 0.09), float3(0.17, 0.17, 0.11), hue);
    transTint = float3(1.15, 1.3, 0.75);
    // in flower season the seed heads are blossoms (kanikonna gold in Kerala, pink in a temperate spring)
    // only some of the heads, in bright clusters, so it reads as flowers among green, never as dry grass
    float bl = S.b.x * step(hue, 0.32) * sstep(0.35, 0.6, vnoise(float2(in.uv.x * 23.0 + hue * 40.0, y * 37.0)));
    albedo = mix(albedo, S.b.yzw * 0.6, bl);
    transTint = mix(transTint, float3(1.3, 1.1, 0.6), bl);
  } else {
    float3 g0 = mix(float3(0.030, 0.062, 0.025), float3(0.040, 0.075, 0.028), hue);
    float3 g1 = mix(float3(0.085, 0.14, 0.055), float3(0.11, 0.15, 0.06), hue);
    albedo = mix(g0, g1, y);
    albedo = mix(albedo, float3(0.13, 0.13, 0.07), dry * 0.35 * y);
    transTint = float3(1.1, 1.4, 0.72);
  }
  // the season: lush green, sun-dried gold, wintry brown, snow on the blades
  albedo = mix(albedo, albedo * float3(0.8, 1.22, 0.75), S.a.x * 0.55 * (type == 1 ? 0.0 : 1.0));
  albedo = mix(albedo, float3(0.16, 0.13, 0.055) * (0.8 + 0.4 * hue), S.a.y * (0.35 + 0.5 * dry) * y);
  albedo = mix(albedo, float3(0.09, 0.075, 0.05) * (0.8 + 0.4 * hue), S.c.x * 0.6);
  float snowK = S.a.z * (0.45 + 0.55 * sstep(0.2, 0.9, y)) * (0.6 + 0.4 * hue);
  albedo = mix(albedo, float3(0.55, 0.58, 0.64), snowK);
  transTint = mix(transTint, float3(1.0), snowK);

  float shadowY = sstep(0.0, 0.95, y);
  float ndl = saturate(dot(N, L));
  float3 diff = albedo * C.sunCol.rgb * ndl * 0.35 * shadowY;
  // light passing through the blade, strongest along its thin edges
  float edge = 0.85 + 0.3 * sstep(0.35, 0.95, across);
  float3 trans = albedo * transTint * C.sunCol.rgb * in.scatter * (0.1 + 0.9 * shadowY) * edge;
  float3 amb = albedo * mix(R.ambBot.rgb, R.ambTop.rgb, 0.3 + 0.7 * y) * (0.2 + 0.8 * y);
  float3 col = diff + trans + amb;
  if (in.dof > 0.0) col *= mix(1.0, 0.4, in.dof);
  col = mix(col, in.haze, in.fogK);
  return float4(col, alpha);
}

// ------------------------------------------------------------------ the fox (a rare visitor)
// A camera-facing card with a side-view fox drawn as soft shapes; grass in front hides its legs.
struct MeadowFoxU {
  float4 base;    // xyz feet position on the ground, w size scale
  float4 right;   // xyz camera right (flattened), w facing (+1 right, -1 left)
  float4 anim;    // x gait phase, y walking 0..1 (0 = standing), z head up 0..1, w fade
};
struct MeadowFoxOut { float4 pos [[position]]; float2 q; float3 wpos; };

vertex MeadowFoxOut meadow_fox_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant MeadowFoxU& F [[buffer(2)]]) {
  float2 corners[4] = { float2(-0.75, -0.04), float2(0.62, -0.04), float2(-0.75, 0.72), float2(0.62, 0.72) };
  float2 c = corners[vid];
  MeadowFoxOut o;
  float3 w = F.base.xyz + F.right.xyz * c.x * F.right.w * F.base.w + float3(0, c.y * F.base.w, 0);
  o.pos = C.viewProj * float4(w, 1.0);
  o.q = c;
  o.wpos = w;
  return o;
}

inline float meadow_seg(float2 p, float2 a, float2 b) {
  float2 pa = p - a, ba = b - a;
  float h = saturate(dot(pa, ba) / dot(ba, ba));
  return length(pa - ba * h);
}
inline float meadow_smin(float a, float b, float k) {
  float h = saturate(0.5 + 0.5 * (b - a) / k);
  return mix(b, a, h) - k * h * (1.0 - h);
}
inline float meadow_ell(float2 p, float2 c, float2 r) {
  float2 q = (p - c) / r;
  return (length(q) - 1.0) * min(r.x, r.y);
}

fragment float4 meadow_fox_fs(MeadowFoxOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                              constant MeadowFoxU& F [[buffer(2)]],
                              constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  float2 p = in.q;
  float ph = F.anim.x, walk = F.anim.y, up = F.anim.z;
  float bob = 0.012 * sin(ph * 2.0) * walk;
  float2 o = float2(0.0, bob);
  float body = meadow_ell(p, float2(0.0, 0.31) + o, float2(0.25, 0.095));
  float chest = meadow_ell(p, float2(0.2, 0.33) + o, float2(0.1, 0.095));
  float2 hc = float2(0.33, 0.45 + 0.05 * up) + o;
  float neck = meadow_seg(p, float2(0.2, 0.36) + o, hc) - 0.055;
  float head = length(p - hc) - 0.065;
  float snout = meadow_seg(p, hc + float2(0.02, -0.005), hc + float2(0.13, -0.03 + 0.02 * up)) - 0.026;
  float ear1 = meadow_seg(p, hc + float2(-0.02, 0.03), hc + float2(-0.005, 0.12)) - 0.022 * (1.0 - saturate((p.y - hc.y - 0.03) / 0.1)) - 0.004;
  float ear2 = meadow_seg(p, hc + float2(0.025, 0.035), hc + float2(0.035, 0.115)) - 0.018 * (1.0 - saturate((p.y - hc.y - 0.03) / 0.09)) - 0.004;
  float sw = sin(ph * 0.5) * 0.03 + 0.04 * up;
  float2 t0 = float2(-0.22, 0.33) + o, t1 = float2(-0.42, 0.27 + sw) + o, t2 = float2(-0.6, 0.2 + sw * 1.5) + o;
  float tl = min(meadow_seg(p, t0, t1), meadow_seg(p, t1, t2));
  float tailR = 0.045 + 0.03 * saturate((t0.x - p.x) / 0.3) * (1.0 - saturate((t1.x - p.x) / 0.25) * 0.6);
  float tail = tl - tailR;
  float legs = 1e3;
  for (int i = 0; i < 4; i++) {
    float hx = i < 2 ? 0.17 : -0.17;
    float off = (i == 0 || i == 3) ? 0.0 : 3.14159;    // trot: diagonal pairs together
    off += (i % 2 == 1) ? 0.25 : 0.0;
    float s = sin(ph + off) * walk;
    float lift = max(0.0, cos(ph + off)) * 0.05 * walk;
    float2 hip = float2(hx, 0.29) + o;
    float2 foot = float2(hx + s * 0.09, 0.012 + lift);
    float2 knee = mix(hip, foot, 0.5) + float2(hx > 0.0 ? 0.015 : -0.025, 0.0);
    legs = min(legs, min(meadow_seg(p, hip, knee), meadow_seg(p, knee, foot)) - (i % 2 == 1 ? 0.018 : 0.021));
  }
  float d = meadow_smin(body, chest, 0.05);
  d = meadow_smin(d, neck, 0.04);
  d = meadow_smin(d, head, 0.03);
  d = meadow_smin(d, snout, 0.015);
  d = min(d, min(ear1, ear2));
  d = meadow_smin(d, tail, 0.04);
  d = meadow_smin(d, legs, 0.03);

  float px = C.viewport.w * distance(C.camPos.xyz, in.wpos) / F.base.w;
  float a = 1.0 - sstep(-px, px, d);
  if (a <= 0.01) discard_fragment();
  // colour: muted dark amber, darker legs and ear backs, a pale chest and tail tip
  float3 alb = float3(0.10, 0.05, 0.03);
  alb = mix(alb, float3(0.025, 0.018, 0.015), sstep(0.0, -0.01, legs) * sstep(0.2, 0.08, p.y));
  alb = mix(alb, float3(0.03, 0.02, 0.016), sstep(0.0, -0.005, min(ear1, ear2)) * 0.8);
  alb = mix(alb, float3(0.12, 0.105, 0.09), sstep(0.0, -0.01, meadow_ell(p, hc + float2(0.04, -0.06), float2(0.06, 0.05))) * 0.7);
  alb = mix(alb, float3(0.12, 0.11, 0.10), sstep(-0.52, -0.6, p.x) * sstep(0.0, -0.01, tail));
  float rim = exp(d / (px * 3.0 + 0.008));     // light catching the fur along the silhouette
  float3 col = alb * (R.ambTop.rgb * 1.6 + C.sunCol.rgb * 0.18) + C.sunCol.rgb * alb * rim * 0.5;
  col = meadowFog(col, in.wpos, C, A, SV);
  return float4(col, a * F.anim.w);
}

// ------------------------------------------------------------------ a Kerala paper star (Christmas season)
// A five-pointed paper star lantern with a light inside, hung from a bamboo pole, two paper tails
// fluttering below. Drawn on an upright card that turns to face the camera: x -0.5…0.5 m, y 0…3 m.
struct MeadowStarU { float4 base; float4 right; float4 info; };   // base xyz ground point; right xyz; info (glow, wind phase, fade, 0)
struct MeadowStarOut { float4 pos [[position]]; float2 q; float3 wpos; };

vertex MeadowStarOut meadow_star_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant MeadowStarU& U [[buffer(2)]]) {
  const float2 corners[4] = { float2(-0.55, 0.0), float2(0.55, 0.0), float2(-0.55, 3.05), float2(0.55, 3.05) };
  float2 q = corners[vid];
  float3 w = U.base.xyz + U.right.xyz * q.x + float3(0.0, q.y, 0.0);
  MeadowStarOut o;
  o.pos = C.viewProj * float4(w, 1.0);
  o.q = q;
  o.wpos = w;
  return o;
}

inline float meadow_star5(float2 p, float r, float rf) {
  const float2 k1 = float2(0.809016994375, -0.587785252292);
  const float2 k2 = float2(-k1.x, k1.y);
  p.x = abs(p.x);
  p -= 2.0 * max(dot(k1, p), 0.0) * k1;
  p -= 2.0 * max(dot(k2, p), 0.0) * k2;
  p.x = abs(p.x);
  p.y -= r;
  float2 ba = rf * float2(-k1.y, k1.x) - float2(0.0, 1.0);
  float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
  return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

fragment float4 meadow_star_fs(MeadowStarOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                               constant MeadowStarU& U [[buffer(2)]],
                               constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  float2 q = in.q;
  float t = C.camPos.w;
  float glow = U.info.x;
  float sway = 0.03 * sin(t * 0.8 + U.info.y);
  float px = max(fwidth(q.x), 0.004);
  float3 col = float3(0.0);
  float a = 0.0;
  // the bamboo pole and its arm, and the string
  float pole = 1.0 - sstep(0.018 - px, 0.018 + px, abs(q.x - 0.40));
  pole *= step(q.y, 2.98);
  float arm = (1.0 - sstep(0.014 - px, 0.014 + px, abs(q.y - 2.95 + 0.04 * q.x))) * step(-0.02, q.x) * step(q.x, 0.42);
  float3 bamboo = float3(0.10, 0.08, 0.045) * (R.ambTop.rgb * 2.0 + C.sunCol.rgb * 0.15);
  col = mix(col, bamboo, max(pole, arm)); a = max(a, max(pole, arm));
  float2 c = float2(sway * 2.0, 2.36);
  float str = (1.0 - sstep(0.004, 0.004 + px, abs(q.x - mix(0.0, c.x, (2.95 - q.y) / 0.3)))) * step(2.63, q.y) * step(q.y, 2.95);
  col = mix(col, float3(0.02), str); a = max(a, str * 0.8);
  // the paper tails, fluttering in the breeze
  for (int i = 0; i < 2; i++) {
    float sx = c.x + (i == 0 ? -0.11 : 0.11);
    float y0 = 2.18, y1 = 1.40 + 0.05 * float(i);
    float k = saturate((y0 - q.y) / (y0 - y1));
    float x = sx + k * k * (0.10 * sin(t * 1.6 + float(i) * 2.0 + U.info.y) + (i == 0 ? -0.05 : 0.05));
    float wdt = 0.03 * (1.0 - 0.5 * k);
    float tail = (1.0 - sstep(wdt - px, wdt + px, abs(q.x - x))) * step(y1, q.y) * step(q.y, y0);
    float3 paper = mix(float3(0.85, 0.62, 0.10), float3(0.75, 0.10, 0.06), float(i));
    float3 tc = paper * (R.ambTop.rgb * 1.6 + C.sunCol.rgb * 0.25) + paper * glow * 0.5 * (1.0 - k);
    col = mix(col, tc, tail); a = max(a, tail);
  }
  // the star: two-tone paper faces on each arm, lit from inside
  float2 p = (q - c) / 0.31;
  float d = meadow_star5(float2(p.x, -p.y) * float2(1.0, -1.0), 1.0, 0.45);
  float inS = 1.0 - sstep(-px * 4.0, px * 4.0, d);
  if (inS > 0.0) {
    float ang = atan2(p.x, p.y) / 6.2831853 * 5.0;
    float face = fract(ang + 0.5) < 0.5 ? 1.0 : 0.62;
    float rr = length(p);
    float3 paper = mix(float3(0.80, 0.08, 0.05), float3(1.0, 0.55, 0.10), sstep(0.15, 0.0, -d) * 0.0 + sstep(0.55, 0.0, rr) * 0.6);
    float3 lit = paper * face * (R.ambTop.rgb * 2.0 + C.sunCol.rgb * 0.35);
    float3 inner = paper * face * glow * (1.6 + 2.5 * exp(-rr * rr * 3.0));
    // a pale paper rim along the edges
    float rim = sstep(-0.06, -0.01, d);
    float3 sc = lit + inner + float3(1.0, 0.85, 0.6) * rim * 0.25 * (0.2 + glow);
    col = mix(col, sc, inS); a = max(a, inS);
  }
  a *= U.info.z;
  if (a < 0.02) discard_fragment();
  col = meadowFog(col, in.wpos, C, A, SV);
  return float4(col, a);
}
