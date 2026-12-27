// The meadow's air and sky: its colours at every hour, the soft part of the sky (worked out small, see MeadowAir.swift), and
// the haze over everything.
// Cam: p0 = wind (direction xz, strength, how fast gusts travel); p1 = the boulder's top; p2 = (haze per metre, the moon's phase,
// 2 + a meteor shower's progress or -1, morning mist); p3 = (day, night, dawn's share of the
// dusk look, sun elevation); sunDir.w = the dark of travelling; sunCol.w = overcast 0…1. The season:
struct MeadowS {
  float4 a;      // lush, dry, snow, overcast
  float4 b;      // blossom, its colour rgb
  float4 c;      // bare, haze, autumn, 0
  float4 lamp;   // the paper star: where it hangs, how brightly it glows
  float4 e;      // on the ground: the camera's right (xy) and forward (zw)
  float4 f;      // xy where the fox stands, w how much of it is there; z 1 while the grass still swings from the pointer or a window
};

// a flat rainy-day grey made from a colour's brightness
inline float3 meadow_overcast(float3 col, float k) {
  float l = dot(col, float3(0.30, 0.55, 0.15));
  return mix(col, float3(l) * float3(0.93, 0.97, 1.04), k);
}
// The key light (sunDir.xyz / sunCol) is the sun by day and dusk, the moon at night.
constant float3 MEADOW_MOON = float3(-0.11806, 0.22811, -0.96645);     // (= MeadowStop.moonDir)
constant float MEADOW_MOON_R = 0.0145;         // half its width, radians: larger than life, as one remembers it
// how much of it is lit tonight, 0…1 (p2.y: 0 new, 0.5 full)
inline float meadow_moonlit(constant Cam& C) { return 0.5 - 0.5 * cos(C.p2.y * 2.0 * M_PI_F); }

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

// The horizon's colour for every bearing (0…1 all the way round), made once a frame: distance haze takes its colour from it.
constexpr sampler meadowRound(filter::linear, s_address::repeat, t_address::clamp_to_edge);
kernel void meadow_horizon_cs(texture2d<float, access::write> OUT [[texture(9)]], constant Cam& C [[buffer(1)]],
                              constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], uint2 gid [[thread_position_in_grid]]) {
  float az = ((float(gid.x) + 0.5) / float(OUT.get_width()) - 0.5) * 2.0 * M_PI_F;
  OUT.write(float4(meadowHorizon(float3(sin(az), 0.0, -cos(az)), C, A, SV), 1.0), gid);
}
inline float3 meadow_horizon(float3 v, texture2d<float> HZ) {
  return HZ.sample(meadowRound, float2(atan2(v.x, -v.z) * (0.5 / M_PI_F) + 0.5, 0.5), level(0.0)).rgb;
}

// The soft part of the sky toward d: gradient, glows, clouds, a rainy day's deck. Nothing in it is finer than the clouds, so
// it is worked out at their size (meadow_sky_cs) and read back smoothly. vc = the volumetric clouds there (a < 0: none, paint
// them). Returned a = how much of what is beyond the clouds comes through.
inline float4 meadow_softSky(float3 d, float4 vc, constant Cam& C, constant AtmosS& A, texture2d<float> SV) {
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
  // the physical sky (05_atmos): replaces the painted gradient and sun by day and at dusk, the night stays painted
  float pk = A.sun.w * dayK;
  float3 skyUp = float3(0.0), sunP = float3(0.0);
  if (pk > 0.001) {
    col = mix(col, atmos_sky(d, A, SV), pk);
    skyUp = atmos_sky(float3(0.0, 1.0, 0.0), A, SV);
    sunP = atmos_grade(A.sunT.rgb, A);
  }
  // the moon's soft halo (its disc comes later, so that clouds can drift across it)
  float moonK = nt * dayK;
  if (moonK > 0.001) {
    float mm = saturate(dot(d, MEADOW_MOON));
    col += (float3(0.040, 0.052, 0.080) * pow(mm, 18.0) + float3(0.060, 0.075, 0.105) * pow(mm, 260.0)
            + float3(0.10, 0.12, 0.16) * pow(mm, 2600.0)) * moonK * (0.35 + 0.65 * meadow_moonlit(C));
  }

  float through = 1.0;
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
    through = vc.a;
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
      through = 1.0 - a;
    }
  }

  // a rainy day: the cloud deck closes over, the sun and stars are hidden
  float oc = C.sunCol.w;
  if (oc > 0.001) {
    float2 uvo = d.xz / (max(h, 0.0) + 0.08) + float2(t * 0.006, 0.0);
    float n = fbmN(uvo * float2(0.5, 1.1) + 7.0, 4);
    float3 deck = meadow_overcast(mix(hor, mid * 1.6 + 0.01, sstep(0.0, 0.5, h)), 1.0) * (0.75 + 0.35 * n) * (1.0 - 0.3 * oc);
    float k = oc * 0.92 * sstep(-0.02, 0.02, h);
    col = mix(col, deck, k);
    through *= 1.0 - k;
  }
  return float4(col, through);
}

kernel void meadow_sky_cs(texture2d<float, access::write> OUT [[texture(0)]], texture2d<float> VC [[texture(12)]],
                          constant Cam& C [[buffer(1)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                          uint2 gid [[thread_position_in_grid]]) {
  float2 uv = (float2(gid) + 0.5) / float2(OUT.get_width(), OUT.get_height());
  float3 d = viewRay(float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0), C);
  float4 vc = float4(0.0, 0.0, 0.0, -1.0);
  if (VC.get_width() > 1) {
    // the clouds arrive as smooth round heaps with a faint weave: evened out, and their edges drawn out into wisps
    float2 q = d.xz / (max(d.y, 0.0) + 0.14) + float2(C.camPos.w * 0.002, 0.0), n = 1.0 / float2(VC.get_width(), VC.get_height());
    float2 wisp = float2(vnoise(q * 9.0), vnoise(q * 9.0 + 50.0)) - 0.5;
    wisp = wisp * 13.0 + (float2(vnoise(q * 24.0 + wisp * 3.0), vnoise(q * 24.0 + 70.0)) - 0.5) * 9.0;
    wisp *= float2(1.4, 0.8) / float2(960.0, 540.0);
    vc = float4(0.0);
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++)
      vc += VC.sample(linClamp, uv + wisp + float2(x, y) * n * 1.25, level(0.0)) * float((2 - abs(x)) * (2 - abs(y)));
    vc /= 16.0;
  }
  OUT.write(meadow_softSky(d, vc, C, A, SV), gid);
}

// what shines beyond the clouds and has fine detail: the sun's disc and the stars. open = how much sky the clouds leave there: the
// sun still glows through where a star is long gone
// How much of the stars there is to see toward d: more overhead and everywhere at night, none in a daylit sky
inline float meadow_starlight(float3 d, float open, constant Cam& C) {
  float night = C.sunDir.w, day = C.p3.x, nt = C.p3.y;
  float starK = mix(max(night, nt * 0.6), night * night, day);
  float sa = sstep(0.06, 0.45, d.y) * (0.12 * (1.0 - day) + 0.88 * starK);
  sa = max(sa, sstep(0.02, 0.25, d.y) * nt * 0.4);
  sa *= sstep(0.45, 0.95, open);
  return sa * (1.0 - 0.9 * nt * sstep(0.9965, 0.9996, dot(d, MEADOW_MOON)));     // the moon's light drowns those beside it
}
inline float3 meadow_beyond(float3 d, float open, constant Cam& C, constant AtmosS& A, texture2d<float> band, constant StarU& U) {
  float night = C.sunDir.w, dayK = 1.0 - night;
  float day = C.p3.x, nt = C.p3.y, h = d.y;
  float pk = A.sun.w * dayK;
  float3 col = float3(0.0);
  float dusk = saturate(1.0 - day - nt);
  col += float3(70.0, 38.0, 16.0) * sstep(0.99988, 0.99994, dot(d, meadow_sunDirection(C))) * dayK * dusk * dusk * dusk * (1.0 - 0.55 * C.p3.z) * (1.0 - pk);
  // (a veil of cloud hides the disc and shines itself; without this it came through as a hard white dot)
  if (pk > 0.001 && dot(d, A.sun.xyz) > 0.9999) col += atmos_sun(d, A, C.viewport.w, 1.0) * pk * sstep(0.55, 0.92, open * max(1.0 - 0.92 * C.sunCol.w, 0.08));
  // the Milky Way (the stars themselves are points, see meadow_star_vs)
  float sa = meadow_starlight(d, open, C);
  if (sa > 0.001) col += star_milky(d, band, U) * sa;
  return col;
}

// ---- the air between us and things in the meadow
// the colour it takes toward v
inline float3 meadow_haze(float3 v, texture2d<float> HZ, constant AtmosS& A, constant Cam& C) {
  return meadow_horizon(v, HZ) * (0.62 - 0.12 * A.sun.w) * (1.0 + 0.35 * C.p2.w) * (1.0 - 0.25 * C.sunCol.w);
}
// how much of it there is: thicker with distance; morning mist lies low and pools on the slopes
inline float meadow_fogAmount(float dist, float y, constant Cam& C) {
  float f = 1.0 - exp(-dist * C.p2.x);
  float mist = C.p2.w * sstep(2.0, 24.0, dist) * exp(-max(y + 0.1, 0.0) * 1.5) * 0.8;
  return max(f, mist);
}
inline float3 meadowFog(float3 col, float3 wpos, constant Cam& C, constant AtmosS& A, texture2d<float> HZ) {
  float3 v = wpos - C.camPos.xyz;
  return mix(col, meadow_haze(v, HZ, A, C), meadow_fogAmount(length(v), wpos.y, C));
}
