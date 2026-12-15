// Night train: a compartment window seat with a moonlit valley sliding past, a tunnel on arrival
// and rain on the glass when leaving.
// Cam: p0 = lamp position xyz, w lamp level; p1 = (train z, tunnel mouth rel z, rain, blur);
//      p2 = (moon level, tunnel-lamp level, tunnel-lamp rel z, town lights); p3 = mascot base xyz, w scale;
//      sunDir.xyz = toward the moon (w = mascot yaw), sunCol = moonlight.
// Fragment buffer 2 (train_X): tod = (day, dawn, night, 0) from the real clock;
//      ev = (station platform rel z or 1e5, passing train front rel z or 1e5, passing-train cover 0…1, 0).
// sea = (lush, dry, extra mist, moon phase 0…1 with 0 = always full); flags = (on the roof, 0, 0, 0)
struct train_X { float4 tod; float4 ev; float4 sea; float4 flags; };

// one colour for each look: the night (also the evening look), a cool misty dawn, a muted overcast day
inline float3 train_tod(float3 nightC, float3 dawnC, float3 dayC, constant train_X& X) {
  return mix(mix(nightC * (1.0 - 0.15 * X.tod.z), dawnC, X.tod.y), dayC, X.tod.x);
}

constant float TRAIN_WALLX = -0.75;
constant float TRAIN_ENDZ = -1.12;
constant float TRAIN_WZ0 = -0.25;
constant float TRAIN_WPER = 1.9;
constant float2 TRAIN_WHALF = float2(0.68, 0.40);
constant float TRAIN_WYC = 1.04;
constant float TRAIN_WR = 0.12;
constant float TRAIN_GROUND = -1.15;
constant float3 TRAIN_LAMPC = float3(1.0, 0.74, 0.50);

// signed distance to the nearest window opening, in the wall's (z, y) plane
inline float train_winSDF(float2 zy) {
  float k = round((zy.x - TRAIN_WZ0) / TRAIN_WPER);
  float2 q = float2(zy.x - (TRAIN_WZ0 + k * TRAIN_WPER), zy.y - TRAIN_WYC);
  float2 a = abs(q) - (TRAIN_WHALF - TRAIN_WR);
  return length(max(a, 0.0)) + min(max(a.x, a.y), 0.0) - TRAIN_WR;
}

// how much light travelling toward P along -D came in through a window (D points from P to the light)
inline float train_winMask(float3 P, float3 D) {
  if (D.x > -1e-3) return 0.0;
  float s = (TRAIN_WALLX - P.x) / D.x;
  if (s < 0.0) return 0.0;
  float2 h = P.zy + D.zy * s;
  if (h.x < TRAIN_ENDZ) return 0.0;
  return 1.0 - sstep(-0.03, 0.03, train_winSDF(h));
}

// soft occlusion of a ray P + D*t (t < maxT) by the mascot's body (an ellipsoid around it)
inline float train_mascotOcc(float3 P, float3 D, float maxT, constant Cam& C) {
  float s = C.p3.w;
  float3 c = C.p3.xyz + float3(0.0, 0.33 * s, 0.0);
  float3 h = float3(0.55, 0.37, 0.36) * s;
  float3 o = (P - c) / h, d = D / h;
  float tc = -dot(o, d) / dot(d, d);
  if (tc < 0.0 || tc > maxT) return 1.0;
  return mix(0.12, 1.0, sstep(0.75, 1.35, length(o + d * tc)));
}

// light arriving at a room surface: returns diffuse irradiance, spec in `spec`
inline float3 train_light(float3 P, float3 N, float3 V, float gloss, constant Cam& C, constant train_X& X, thread float3& spec) {
  float3 E = float3(0.0);
  spec = float3(0.0);
  // the sill lamp
  float3 Lv = C.p0.xyz - P;
  float d2 = dot(Lv, Lv);
  float3 L = Lv * rsqrt(d2);
  float occ = train_mascotOcc(P, L, sqrt(d2), C);
  float3 lamp = TRAIN_LAMPC * C.p0.w * 0.65 / (d2 + 0.04) * occ;
  E += lamp * saturate(dot(N, L) * 0.9 + 0.1);
  float3 H = normalize(L + V);
  spec += lamp * pow(saturate(dot(N, H)), gloss) * saturate(dot(N, L) * 4.0);
  // moonlight through the window
  float3 M = C.sunDir.xyz;
  float mm = train_winMask(P, M) * C.p2.x;
  if (mm > 0.0) E += C.sunCol.rgb * mm * saturate(dot(N, M)) * train_mascotOcc(P, M, 4.0, C) * 1.3;
  // a tunnel lamp sweeping past outside
  if (C.p2.y > 0.002) {
    float3 lp = float3(TRAIN_WALLX - 1.7, 1.9, C.p2.z);
    float3 D = lp - P;
    float dd = length(D);
    D /= dd;
    E += float3(1.0, 0.80, 0.58) * C.p2.y * 1.6 * train_winMask(P, D) * saturate(dot(N, D)) / (1.0 + dd * dd * 0.2);
  }
  // the dim blue night light in the ceiling
  float3 Nv = float3(0.05, 2.12, -0.15) - P;
  float nd2 = dot(Nv, Nv);
  E += float3(0.26, 0.36, 0.62) * 0.55 * saturate(C.p0.w * 1.3) / (nd2 + 0.25) * saturate(dot(N, Nv * rsqrt(nd2)) * 0.7 + 0.3);
  // daylight from the nearest window: soft and overcast, cool at dawn
  float dl = X.tod.x + X.tod.y * 0.35;
  if (dl > 0.001) {
    float wz = TRAIN_WZ0 + round((P.z - TRAIN_WZ0) / TRAIN_WPER) * TRAIN_WPER;
    float3 Wv = float3(TRAIN_WALLX - 0.3, TRAIN_WYC, wz) - P;
    float wd2 = dot(Wv, Wv);
    float3 Wd = Wv * rsqrt(wd2);
    float3 dc = mix(float3(0.16, 0.20, 0.30), float3(0.30, 0.31, 0.32), X.tod.x / max(dl, 1e-3));
    E += dc * dl * 2.6 * saturate(dot(N, Wd) * 0.75 + 0.25) / (1.0 + wd2 * 0.5);
    E += dc * dl * 0.32 * (0.6 + 0.4 * N.y);
  }
  // soft bounce: warm from the lamp-lit room, cool from the window
  E += (float3(0.060, 0.046, 0.036) * C.p0.w + float3(0.006, 0.010, 0.020) * (0.25 + C.p2.x)) * (0.65 + 0.35 * N.y);
  return E;
}

// ------------------------------------------------------------------ outside: the valley at night
inline float3 train_sky(float3 rd, constant Cam& C, constant train_X& X, float blur) {
  float t = C.camPos.w;
  float3 M = C.sunDir.xyz;
  float h = rd.y;
  float mu = dot(rd, M);
  float moonI = C.p2.x;
  float hk = sstep(-0.02, 0.32, h);
  float3 col = train_tod(mix(float3(0.026, 0.040, 0.078), float3(0.006, 0.010, 0.026), hk),
                         mix(float3(0.10, 0.13, 0.20), float3(0.035, 0.055, 0.11), hk),
                         mix(float3(0.24, 0.255, 0.27), float3(0.16, 0.18, 0.21), hk), X);
  col += float3(0.045, 0.060, 0.095) * pow(saturate(mu), 10.0) * 0.7 * moonI;
  col += float3(0.10, 0.12, 0.16) * pow(saturate(mu), 220.0) * (0.5 + blur) * moonI;
  // thin clouds, silvered near the moon
  if (h > -0.03) {
    float2 uv = rd.xz / (h + 0.11);
    uv.x += t * 0.004;
    float n = fbmN(uv * float2(0.9, 2.6) + 4.0, 5);
    float c = sstep(0.50, 0.78, n) * sstep(-0.03, 0.06, h);
    float3 cc = mix(float3(0.012, 0.016, 0.028), float3(0.09, 0.10, 0.13), pow(saturate(mu), 18.0) * moonI);
    cc = train_tod(cc, float3(0.07, 0.09, 0.15), float3(0.20, 0.21, 0.225) * (0.9 + 0.2 * n), X);
    col = mix(col, cc, c * mix(0.85, 0.6, X.tod.x));
  }
  // stars
  float sa = sstep(0.0, 0.1, h) * (1.0 - blur) * (1.0 - pow(saturate(mu), 30.0)) * (1.0 - X.tod.x) * (1.0 - 0.8 * X.tod.y);
  if (sa > 0.01) col += starField(rd, 150.0, t, 0.30, 5.0, C.viewport.w) * sa;
  // the moon, with soft maria
  float ang = 2.0 * asin(min(0.5 * length(rd - M), 1.0));
  float mr = 0.021;
  float edge = max(C.viewport.w * 1.5, blur * 0.015);
  float disc = 1.0 - sstep(mr - edge, mr + edge, ang);
  if (disc > 0.0) {
    float3 mu1 = normalize(cross(M, float3(0.0, 1.0, 0.0)));
    float3 mv1 = cross(mu1, M);
    float2 mp = float2(dot(rd - M, mu1), dot(rd - M, mv1)) / mr;
    float maria = fbmN(mp * 2.2 + 3.0, 4);
    float3 mc = float3(0.95, 0.97, 1.0) * (1.25 - 0.35 * sstep(0.45, 0.7, maria)) * (0.85 + 0.15 * sqrt(saturate(1.0 - dot(mp, mp))));
    // the real phase of the moon: a soft terminator, the dark side faintly lit by earthshine
    if (X.sea.w > 0.0) {
      float f = X.sea.w;
      float k = cos(6.2831853 * f);
      float sy = sqrt(saturate(1.0 - mp.y * mp.y));
      float s = f < 0.5 ? (mp.x - k * sy) : (-k * sy - mp.x);
      mc *= mix(0.035, 1.0, sstep(-0.08, 0.08, s));
    }
    col = mix(col, mc * 1.8 * moonI + col * (1.0 - moonI), disc);
  }
  return col;
}

inline float train_mountain(float z) {
  float r = fbmN(float2(z * 0.0006, 3.3), 5);
  float ridge = 1.0 - abs(fbmN(float2(z * 0.0013, 8.1), 4) * 2.0 - 1.0);
  return TRAIN_GROUND + 140.0 + 520.0 * r + 260.0 * ridge * ridge;
}
inline float train_hill(float z) {
  return TRAIN_GROUND + 6.0 + 26.0 * fbmN(float2(z * 0.0035, 7.1), 4) + 3.0 * fbmN(float2(z * 0.09, 1.3), 3);
}

// a field of small lights on a plane at distance D: cell size cs, chance per cell p
__attribute__((noinline)) float3 train_lights(float zw, float y, float s, float cs, float p, float hmax, float pxA, float blur, float bk, int salt) {
  float3 acc = float3(0.0);
  float cell = floor(zw / cs);
  float sigma0 = pxA * 1.4;
  float sigma = max(sigma0, blur * bk);
  float reach = max(sigma * 1.05, sigma0 * 3.0) * s;
  if (y < TRAIN_GROUND + 0.8 - reach || y > TRAIN_GROUND + 0.8 + hmax + reach) return acc;
  float energy = max(min(1.0, (sigma0 * sigma0) / (sigma * sigma)), 0.008) * 22.0;
  for (int c = -1; c <= 1; c++) {
    int ci = int(cell) + c;
    float lo = float(ci) * cs;
    if (zw < lo + 0.15 * cs - reach || zw > lo + 0.85 * cs + reach) continue;
    if (hash2i(int2(ci, salt)) > p) continue;
    int nl = 1 + int(hash2i(int2(ci, salt + 1)) * 5.0);
    for (int i = 0; i < nl; i++) {
      int2 k = int2(ci * 7 + i, salt + 2);
      float lz = lo + (0.15 + 0.7 * hash2i(k)) * cs;
      if (abs(zw - lz) > reach) continue;
      float ly = TRAIN_GROUND + 0.8 + hmax * hash2i(k + int2(0, 1));
      float a = length(float2(zw - lz, y - ly)) / s;
      if (a > sigma * 1.05 && a > sigma0 * 3.0) continue;
      float warm = hash2i(k + int2(0, 2));
      float3 lc = mix(float3(1.0, 0.70, 0.42), float3(0.85, 0.85, 0.80), sstep(0.7, 0.9, warm));
      float shape = blur > 0.05 ? (1.0 - sstep(sigma * 0.82, sigma, a)) * (0.8 + 0.2 * sstep(0.5, 1.0, a / sigma))
                                : exp(-a * a / (sigma * sigma));
      acc += lc * shape * energy;
    }
  }
  return acc;
}

inline float3 train_outside(float3 ro, float3 rd, constant Cam& C, constant train_X& X, float blur) {
  float t = C.camPos.w;
  float trainZ = C.p1.x;
  float pxA = C.viewport.w;
  float moonI = C.p2.x;
  float3 M = C.sunDir.xyz;
  float3 moonC = C.sunCol.rgb * moonI;
  rd.x = min(rd.x, -0.03);
  float3 hor = mix(float3(0.026, 0.040, 0.078), float3(0.05, 0.065, 0.10), pow(saturate(dot(normalize(float3(rd.x, 0.0, rd.z)), M)), 4.0) * moonI);
  hor = train_tod(hor, float3(0.10, 0.13, 0.20), float3(0.22, 0.235, 0.25), X);
  float dayK = X.tod.x, lit = 1.0 - dayK;   // lights in windows matter less by day

  float3 col = train_sky(rd, C, X, blur);

  // far mountains: so distant they are drawn by bearing and only drift slowly; moonlit snow on the faces
  // turned toward the moon
  float el = rd.y / length(rd.xz);
  if (el > -0.002 && el < 0.11) {
    float az = atan2(rd.z, -rd.x) + t * 0.0009;
    float base = fbmN(float2(az * 2.2, 3.3), 5);
    float ridge = 1.0 - abs(fbmN(float2(az * 4.5, 8.1), 4) * 2.0 - 1.0);
    float pm = -0.004 + 0.07 * base + 0.035 * ridge * ridge;
    float w = max(pxA * 1.2, blur * 0.01);
    float cov = 1.0 - sstep(pm - w, pm + w, el);
    if (cov > 0.0) {
      float slope = (fbmN(float2((az + 0.01) * 2.2, 3.3), 3) - fbmN(float2((az - 0.01) * 2.2, 3.3), 3)) * 0.07 / 0.02;
      float lit = saturate(-slope * 3.0 * sign(M.z + 1e-4) * 0.5 + 0.35);
      float strata = fbmN(float2(az * 60.0, el * 140.0), 4);
      float below = (pm - el) / 0.04;
      float snow = (1.0 - sstep(0.15, 0.9, below + 0.5 * (strata - 0.5))) * sstep(0.04, 0.07, pm);
      float3 alb = mix(float3(0.035, 0.042, 0.058) * (0.7 + 0.6 * strata), float3(0.30, 0.33, 0.40), snow * (0.4 + 0.6 * lit));
      float3 mcol = alb * (moonC * (0.35 + lit) + float3(0.010, 0.014, 0.026));
      mcol = train_tod(mcol, alb * float3(0.35, 0.42, 0.6), alb * 0.55 + float3(0.06, 0.07, 0.08), X);
      mcol = mix(mcol, hor, 0.35 + 0.35 * sstep(0.0, 0.05, below) + 0.2 * (dayK + X.tod.y));
      col = mix(col, mcol, cov);
    }
  }

  float dg = 1e9;
  float zg = 0.0;
  if (rd.y < 0.0) {
    float sg = (TRAIN_GROUND - ro.y) / rd.y;
    dg = sg * -rd.x;
    zg = ro.z + rd.z * sg + trainZ;
  }

  // forested hills with a few village lights
  {
    float D = 260.0;
    float s = D / -rd.x;
    float zw = ro.z + rd.z * s + trainZ;
    float y = ro.y + rd.y * s;
    float ph = y < TRAIN_GROUND + 36.0 ? train_hill(zw) : -1e4;
    float w = s * max(pxA * 1.2, blur * 0.012);
    float cov = 1.0 - sstep(ph - w, ph + w, y);
    if (cov > 0.0) {
      float3 hc = float3(0.006, 0.010, 0.013) * (0.8 + 0.4 * fbmN(float2(zw * 0.05, y * 0.08), 3));
      hc += moonC * 0.05 * exp(-(ph - y) / 2.5);          // silvered tree tops
      float tn = 0.8 + 0.4 * fbmN(float2(zw * 0.05, y * 0.08), 3);
      float trees = 0.75 + 0.5 * fbmN(float2(zw * 0.6, y * 0.9), 3);
      hc = train_tod(hc, float3(0.018, 0.026, 0.036) * tn, float3(0.072, 0.086, 0.070) * tn * trees, X);
      hc = mix(hc, hor, dayK * 0.35 * sstep(-6.0, 0.0, y - ph));
      hc = mix(hc, hor, 0.32 + 0.18 * (dayK + X.tod.y));
      hc += train_lights(zw, y, s, 55.0, 0.5, 8.0, pxA, blur, 0.014, 11) * lit;
      col = mix(col, hc, cov);
    }
  }

  // valley floor between the hills and us: dark meadows, a lake now and then, low mist
  if (dg < 260.0) {
    float lake = sstep(0.50, 0.58, fbmN(float2(zg * 0.0022, 1.7), 3)) * sstep(30.0, 60.0, dg);
    float3 field = float3(0.008, 0.012, 0.012) * (0.7 + 0.6 * fbmN(float2(zg * 0.02, dg * 0.05), 3));
    field += moonC * 0.02;
    // low mist lying over the fields, catching the moonlight
    float mist = sstep(25.0 - 15.0 * X.sea.z, 120.0, dg) * (0.6 + 0.4 * fbmN(float2(zg * 0.01 + t * 0.02, dg * 0.02), 3));
    mist = min(1.0, mist * (1.0 + 1.2 * X.sea.z));
    field = mix(field, hor * 1.25 + moonC * 0.02, mist * 0.55);
    float3 rr = float3(rd.x, -rd.y, rd.z);
    float3 refl = mix(float3(0.026, 0.040, 0.078), float3(0.05, 0.065, 0.10), pow(saturate(dot(normalize(float3(rr.x, 0.0, rr.z)), M)), 4.0) * moonI) * 0.45;
    float mr = dot(rr, M);
    float ripple = fbmN(float2(zg * 0.35, dg * 0.6 + t * 0.4), 3);
    refl += moonC * 2.0 * pow(saturate(mr), 400.0 * (0.5 + ripple)) * (0.6 + 0.8 * ripple) * (1.0 - blur * 0.6);
    float fn = 0.7 + 0.6 * fbmN(float2(zg * 0.02, dg * 0.05), 3);
    float3 dayField = mix(float3(0.075, 0.092, 0.062) * fn, hor * 1.05, mist * 0.45);
    float3 dawnField = mix(float3(0.022, 0.03, 0.04) * fn, hor * 1.1, mist * 0.75);
    field = train_tod(field, dawnField, dayField, X);
    field *= mix(float3(1.0), float3(0.85, 1.15, 0.8), X.sea.x * 0.5);
    field = mix(field, field * float3(1.35, 1.1, 0.7), X.sea.y * 0.6);
    refl = train_tod(refl, hor * 0.8, hor * 0.85, X);
    float3 gc = mix(field, refl, lake);
    gc = mix(gc, hor * 0.9, sstep(40.0, 240.0, dg) * 0.5);
    col = gc;
  }

  // copses of trees in the middle distance
  {
    float D = 34.0;
    float s = D / -rd.x;
    float zw = ro.z + rd.z * s + trainZ;
    float y = ro.y + rd.y * s;
    float cl = sstep(0.42, 0.62, fbmN(float2(zw * 0.011, 5.5), 3));
    float pt = TRAIN_GROUND + cl * (5.0 + 7.0 * fbmN(float2(zw * 0.16, 2.2), 3));
    float w = max(s * pxA * 1.2, 0.35 + blur * 3.0);
    float cov = (1.0 - sstep(pt - w, pt + w, y)) * sstep(0.02, 0.1, cl);
    if (cov > 0.0) {
      float3 tc = float3(0.003, 0.005, 0.006) + moonC * 0.03 * exp(-(pt - y) / 0.8);
      tc = train_tod(tc, float3(0.012, 0.018, 0.024), float3(0.040, 0.052, 0.042), X);
      tc = mix(tc, hor, 0.12 + 0.12 * (dayK + X.tod.y));
      col = mix(col, tc, cov);
    }
  }

  // the embankment right beside the track, streaked by speed, faintly lit by our windows
  if (dg < 34.0) {
    float xg = dg;
    float n = fbmN(float2(zg * 0.18, xg * 4.0), 3);
    float3 gc = float3(0.007, 0.010, 0.010) * (0.5 + 1.0 * n) + moonC * 0.035 * n * n;
    gc += TRAIN_LAMPC * C.p0.w * 0.02 * exp(-xg * 0.5) * (0.4 + 0.6 * n) * lit;
    gc = train_tod(gc, float3(0.014, 0.019, 0.024) * (0.5 + n), float3(0.058, 0.068, 0.050) * (0.5 + 1.0 * n), X);
    gc = mix(gc, hor, sstep(6.0, 34.0, xg) * 0.35);
    col = gc;
  }

  // telegraph poles flicking past (box-filtered over the shutter so they blur instead of strobing);
  // none seen from the roof, where they would flick right past the camera
  if (X.flags.x < 0.5) {
    float s = 3.4 / -rd.x;
    float zw = ro.z + rd.z * s + trainZ;
    float y = ro.y + rd.y * s;
    float dz = zw - (round((zw - 10.0) / 45.0) * 45.0 + 10.0);
    float hw = 0.11, hs = 0.22 + blur * 0.6;
    float cover = max(0.0, min(dz + hw, hs) - max(dz - hw, -hs)) / (2.0 * hs);
    cover *= 1.0 - sstep(6.5, 6.7, y);
    if (abs(zw - trainZ - X.ev.x) < 75.0) cover = 0.0;        // no poles along the station platform
    if (cover > 0.0) {
      float3 pc = train_tod(float3(0.006, 0.006, 0.007) + TRAIN_LAMPC * C.p0.w * 0.02, float3(0.01, 0.013, 0.018), float3(0.03, 0.032, 0.033), X);
      col = mix(col, pc, cover * 0.9);
    }
  }

  // town lights coming up as we leave (they blur into bokeh with the rain)
  if (C.p2.w > 0.01) {
    float s = 90.0 / -rd.x;
    float zw = ro.z + rd.z * s + trainZ;
    float y = ro.y + rd.y * s;
    col += train_lights(zw, y, s, 17.0, 0.95 * C.p2.w, 18.0, pxA, blur, 0.03, 41) * C.p2.w * (1.0 - 0.6 * dayK);
    // and the lamps of a station platform close by
    float s2 = 30.0 / -rd.x;
    col += train_lights(ro.z + rd.z * s2 + trainZ, ro.y + rd.y * s2, s2, 9.0, 0.6 * C.p2.w, 5.0, pxA, blur, 0.05, 57) * C.p2.w * 0.8 * (1.0 - 0.6 * dayK);
  }

  // a small station platform streaking past (rare moment): platform top, a lit back wall with a sign, lamps on posts
  float stRel = X.ev.x;
  if (abs(stRel) < 500.0) {
    const float halfL = 60.0;
    float3 lampW = float3(1.0, 0.80, 0.58);
    // the back wall and canopy, 7 m out
    float sw = 7.0 / -rd.x;
    float zb = ro.z + rd.z * sw - stRel;
    float yb = ro.y + rd.y * sw;
    if (abs(zb) < halfL && yb > -0.2 && yb < 3.4) {
      float3 wc = train_tod(float3(0.030, 0.027, 0.025), float3(0.04, 0.045, 0.06), float3(0.13, 0.13, 0.125), X);
      float lampsK = (0.6 + 0.4 * cos(zb * 6.2831 / 15.0)) * lit;
      wc += lampW * 0.09 * lampsK * sstep(3.0, 1.2, yb);
      float hsb = 0.35 + blur;
      // the station building's lit windows and doors, smeared by our speed
      float wz = zb - (round(zb / 8.0) * 8.0);
      float wcov = max(0.0, min(wz + 1.1, hsb) - max(wz - 1.1, -hsb)) / (2.0 * hsb);
      float wy = sstep(0.55, 0.62, yb) * (1.0 - sstep(1.55, 1.62, yb));
      wc = mix(wc, train_tod(float3(0.32, 0.22, 0.13) * 0.55, float3(0.10, 0.10, 0.11), float3(0.07, 0.075, 0.08), X), wcov * wy * 0.9);
      // pillars holding the canopy
      float pz = zb - (round((zb - 2.5) / 5.0) * 5.0 + 2.5);
      float pcov = max(0.0, min(pz + 0.12, hsb) - max(pz - 0.12, -hsb)) / (2.0 * hsb);
      wc = mix(wc, wc * 0.35, pcov);
      // wall lanterns between the windows, smeared into short warm streaks
      float lz = zb - (round((zb - 4.0) / 8.0) * 8.0 + 4.0);
      float lcov = max(0.0, min(lz + 0.14, hsb) - max(lz - 0.14, -hsb)) / (2.0 * hsb);
      wc += lampW * lcov * exp(-pow((yb - 1.25) / 0.07, 2.0)) * 2.0 * mix(1.0, 0.3, dayK);
      wc += lampW * 0.07 * exp(-lz * lz / 2.0 - pow((yb - 1.25) / 0.5, 2.0)) * lit;
      if (yb > 2.9) wc = train_tod(float3(0.006, 0.006, 0.007), float3(0.012, 0.015, 0.02), float3(0.05, 0.05, 0.052), X);
      // the station name board: a dark blue panel with a pale streak of lettering
      if (abs(zb + 6.0) < 2.4 && abs(yb - 1.9) < 0.28) {
        wc = float3(0.018, 0.026, 0.045) * (1.0 + 2.0 * dayK);
        if (abs(yb - 1.9) < 0.07 && abs(zb + 6.0) < 1.9) wc = mix(wc, float3(0.28, 0.28, 0.26) * (0.5 + 0.5 * dayK), 0.55);
      }
      col = wc;
    }
    // the platform top, from its edge 1.1 m out to the wall
    if (rd.y < 0.0) {
      float sp = (-0.12 - ro.y) / rd.y;
      float dx = sp * -rd.x;
      float zp = ro.z + rd.z * sp - stRel;
      if (dx > 1.1 && dx < 7.0 && abs(zp) < halfL) {
        float3 pc = train_tod(float3(0.020, 0.019, 0.018), float3(0.03, 0.035, 0.045), float3(0.11, 0.11, 0.105), X);
        float pool = (0.55 + 0.45 * cos((zp - 4.0) * 6.2831 / 8.0)) * exp(-pow((dx - 6.2) / 2.4, 2.0));
        pc += lampW * 0.10 * pool * lit;
        pc = mix(pc, pc * 1.6 + 0.01, sstep(1.35, 1.25, dx));       // pale safety edge
        col = pc;
      }
    }
    // lamp heads on posts every 15 m, smeared by our speed
    {
      float sl = 3.0 / -rd.x;
      float zl = ro.z + rd.z * sl - stRel;
      float yl = ro.y + rd.y * sl;
      if (abs(zl) < halfL + 2.0) {
        float dz = zl - (round(zl / 15.0) * 15.0);
        float hs = 0.45 + blur;
        float postW = 0.05;
        float post = max(0.0, min(dz + postW, hs) - max(dz - postW, -hs)) / (2.0 * hs) * step(yl, 2.0) * step(-0.12, yl);
        col = mix(col, train_tod(float3(0.008, 0.008, 0.009), float3(0.012, 0.015, 0.02), float3(0.035, 0.036, 0.037), X), post);
        float head = max(0.0, min(dz + 0.18, hs) - max(dz - 0.18, -hs)) / (2.0 * hs);
        col += lampW * head * exp(-pow((yl - 2.05) / 0.06, 2.0)) * 2.4 * mix(1.0, 0.25, dayK);
      }
    }
  }

  // another train rushing past on the next track (rare moment): a blur of lit windows, then gone
  float pf = X.ev.y;
  if (pf < 1e4) {
    float sx = 2.3 / -rd.x;
    float zr = ro.z + rd.z * sx;
    float yr = ro.y + rd.y * sx;
    float u = zr - pf;
    if (u > 0.0 && u < 200.0 && yr > -0.75 && yr < 2.5) {
      float hs = 1.1 + blur;                        // smear from the combined speed
      float3 body = train_tod(float3(0.010, 0.011, 0.013), float3(0.02, 0.025, 0.035), float3(0.07, 0.075, 0.08), X);
      // carriage gaps every 20 m, box-filtered so they flicker instead of strobing
      float g = u - (floor(u / 20.0) * 20.0 + 19.4);
      float gap = max(0.0, min(g + 0.6, hs) - max(g - 0.6, -hs)) / (2.0 * hs);
      float win = sstep(0.62, 0.70, yr) * (1.0 - sstep(1.38, 1.46, yr));
      float car = floor(u / 20.0);
      float occ = 0.55 + 0.45 * hash2i(int2(int(car), 77));
      float3 wl = float3(1.0, 0.64, 0.36) * mix(0.34, 0.08, dayK) * occ;
      // windows 1.6 m wide every 2.5 m, box-filtered over the smear so a soft flutter survives
      float wz = u - (floor(u / 2.5) * 2.5 + 1.25);
      float wcov = max(0.0, min(wz + 0.8, hs) - max(wz - 0.8, -hs)) / (2.0 * hs);
      float seat = mix(0.55, 1.0, sstep(0.82, 0.95, yr));             // seat backs darken the lower panes
      float3 c2 = body + wl * win * wcov * seat;
      c2 += float3(0.6, 0.62, 0.65) * 0.012 * sstep(2.3, 2.45, yr) * (1.0 + dayK * 2.0);   // a pale roof edge
      c2 *= 1.0 - gap * 0.7;
      float edge = sstep(0.0, 1.5, u) * (1.0 - sstep(198.5, 200.0, u));
      col = mix(col, c2, edge);
    }
  }

  // tunnel: the wall rushing past, a lamp every 30 m
  float portal = C.p1.y;
  if (portal > -1e4) {
    float s = 1.7 / -rd.x;
    float zr = ro.z + rd.z * s;
    float tun = 1.0 - sstep(portal - 0.4, portal + 0.4, zr);
    if (tun > 0.0) {
      float zw = zr + trainZ;
      float y = ro.y + rd.y * s;
      float n = fbmN(float2(zw * 0.15, y * 2.2), 3);
      float dz = zw - round(zw / 30.0) * 30.0;
      float glow = 1.0 / (1.0 + (dz * dz + (y - 1.9) * (y - 1.9) * 2.0) * 0.35);
      float3 wc = float3(0.010, 0.010, 0.011) * (0.6 + 0.6 * n) + float3(1.0, 0.8, 0.58) * glow * 0.10;
      float cable = exp(-pow((y - 1.35) / 0.025, 2.0)) + exp(-pow((y - 1.45) / 0.02, 2.0));
      wc *= 1.0 - cable * 0.6;
      float lampHit = sstep(0.06, 0.03, abs(y - 1.9)) * max(0.0, min(dz + 0.3, 0.25) - max(dz - 0.3, -0.25)) / 0.5;
      wc += float3(1.0, 0.86, 0.66) * lampHit * 5.0;
      col = mix(col, wc, tun);
    }
  }
  return col;
}

// ------------------------------------------------------------------ rain on the glass
// returns (refraction offset xy, drop mask, dark rim)
inline float4 train_rain(float2 g, float t, float amt) {
  float4 r = float4(0.0);
  if (amt <= 0.001) return r;
  // running drops: one per column, sliding down a wobbly path and clearing a trail
  float cw = 0.032;
  float colI = floor(g.x / cw);
  float hc = hash2i(int2(int(colI), 77));
  bool trail = false;
  if (hc < amt * 0.6) {
    float speed = 0.035 + 0.06 * hash2i(int2(int(colI), 78));
    float yhead = TRAIN_WYC + 0.5 - fract(t * speed + hash2i(int2(int(colI), 79))) * 1.2;
    float xc = (colI + 0.5) * cw + 0.006 * sin(g.y * 31.0 + hc * 40.0) + 0.004 * sin(g.y * 73.0 + hc * 9.0);
    float2 v = float2(g.x - xc, g.y - yhead);
    float rr = 0.0032;
    float2 vh = v / float2(rr, rr * 1.3);
    float dh = length(vh);
    if (dh < 1.0) return float4(vh * 1.2, 1.0, sstep(0.5, 1.0, dh));
    if (v.y > 0.0 && v.y < 0.15) {
      trail = abs(v.x) < 0.006;
      float tw = rr * 0.3 * (1.0 - v.y / 0.15);
      if (abs(v.x) < tw) return float4(float2(v.x / max(tw, 1e-5), 0.0) * 0.4, 0.6, 0.0);
    }
  }
  if (trail) return r;
  // beads resting on the glass, two sizes, appearing as the rain picks up
  for (int L = 0; L < 2; L++) {
    float cs = L == 0 ? 0.009 : 0.021;
    float2 q = g / cs;
    float2 id = floor(q);
    int2 ii = int2(id) + int2(L * 7919, L * 31);
    float h1 = hash2i(ii), h2 = hash2i(ii + int2(31, 17)), h3 = hash2i(ii + int2(3, 91)), h4 = hash2i(ii + int2(57, 5));
    float appear = sstep(h1, h1 + 0.12, amt * (L == 0 ? 0.6 : 0.5));
    float rad = (0.08 + 0.26 * h4 * h4) * appear;
    if (rad <= 0.0) continue;
    float2 c = id + 0.5 + (0.5 - rad) * (2.0 * float2(h2, h3) - 1.0);
    float2 v = q - c;
    v.y *= 1.0 + 0.3 * h2;
    float dl = length(v) / rad;
    if (dl < 1.0) r = float4(v / rad, 1.0, sstep(0.55, 1.0, dl));
  }
  return r;
}

// ------------------------------------------------------------------ the window wall
struct train_WOut { float4 pos [[position]]; float3 wpos; };

vertex train_WOut train_wall_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  float z = (vid & 1) ? 4.2 : TRAIN_ENDZ - 0.02;
  float y = (vid & 2) ? 2.25 : -0.02;
  train_WOut o;
  o.wpos = float3(TRAIN_WALLX, y, z);
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  return o;
}

fragment float4 train_wall_fs(train_WOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant train_X& X [[buffer(2)]]) {
  float3 P = in.wpos;
  float t = C.camPos.w;
  float3 V = normalize(C.camPos.xyz - P);
  float3 rd = -V;
  float dist = distance(C.camPos.xyz, P);
  float px = C.viewport.w * dist / max(abs(V.x), 0.2);
  float d = train_winSDF(P.zy);
  float3 N0 = float3(1.0, 0.0, 0.0);
  float3 col = float3(0.0);

  float glassA = 1.0 - sstep(-px, px, d);
  if (glassA > 0.0) {
    float rain = C.p1.z, blur = C.p1.w;
    float4 rn = train_rain(P.zy, t, rain);
    float3 rdo = rd;
    if (rn.z > 0.0) rdo = normalize(rd + float3(0.0, -rn.y, -rn.x) * 0.035 * rn.z);
    // a drop is a little lens: the blurred scene behind it, shifted, a dark lower rim and a warm glint up top
    float3 o = train_outside(P, rdo, C, X, blur);
    float lower = sstep(-0.1, 0.7, -rn.y);
    o = o * (1.0 + 0.15 * rn.z) * (1.0 - rn.w * 0.1 * lower);
    o += TRAIN_LAMPC * C.p0.w * 0.035 * rn.w * sstep(0.2, 0.8, rn.y) * rn.z;
    // wet, slightly misted glass
    o = mix(o, o * 0.7 + float3(0.012, 0.015, 0.022), rain * 0.35);
    o *= 1.0 - 0.25 * rain * X.tod.x;      // by day the wet glass stays moderate, to meet the rainy window
    o += TRAIN_LAMPC * C.p0.w * 0.05 * rain * exp(-distance(P, C.p0.xyz) * 4.0);
    // the recess shadow just inside the frame
    o *= mix(0.55, 1.0, sstep(-0.05, -0.005, d));
    // faint reflection of the warm room
    float F = 0.035 + 0.6 * pow(1.0 - abs(rd.x), 5.0);
    float3 R = float3(-rd.x, rd.y, rd.z);
    float3 Ld = normalize(C.p0.xyz - P);
    float ca = dot(R, Ld);
    float3 refl = TRAIN_LAMPC * C.p0.w * (pow(saturate(ca), 1500.0) * 6.0 + pow(saturate(ca), 40.0) * 0.12 + 0.02);
    // the mascot's warm silhouette, very faint
    float3 mc = C.p3.xyz + float3(0.0, 0.2, 0.0);
    float3 Md = normalize(mc - P);
    refl += float3(0.05, 0.016, 0.01) * C.p0.w * sstep(0.985, 0.995, dot(R, Md));
    col = o + refl * F * (1.0 + rn.z);
  }

  if (glassA < 1.0) {
    // frame: a rubber gasket, then a rounded walnut frame; painted panels above, wood below
    float e = 0.002;
    float2 grad = normalize(float2(train_winSDF(P.zy + float2(e, 0.0)) - d, train_winSDF(P.zy + float2(0.0, e)) - d) + 1e-6);
    float3 N = N0;
    float3 alb;
    float gloss = 30.0, specK = 0.1;
    float fw = 0.065;
    if (d < 0.012) {
      alb = float3(0.012, 0.011, 0.011);
      N = normalize(N0 - float3(0.0, grad.y, grad.x) * 0.8);
    } else if (d < fw) {
      float u = (d - 0.012) / (fw - 0.012);
      float bev = (u - 0.5) * 2.0;
      N = normalize(N0 + float3(0.0, grad.y, grad.x) * bev * 0.9);
      float grain = fbmN(float2(dot(P.zy, float2(-grad.y, grad.x)) * 3.0, d * 300.0), 3);
      alb = float3(0.085, 0.048, 0.026) * (0.75 + 0.5 * grain);
      gloss = 60.0; specK = 0.35;
    } else if (P.y < 0.60) {
      float grain = fbmN(float2(P.z * 1.5, P.y * 40.0), 3);
      float panel = sstep(0.0, 0.01, abs(fract(P.z / 0.95 + 0.25) - 0.5) - 0.47);
      alb = float3(0.075, 0.042, 0.022) * (0.75 + 0.5 * grain) * (1.0 - panel * 0.5);
      gloss = 50.0; specK = 0.25;
    } else {
      float pad = fbmN(P.zy * 9.0, 3);
      alb = float3(0.20, 0.175, 0.145) * (0.92 + 0.12 * pad);
      // a thin brass picture rail above the windows
      alb = mix(alb, float3(0.30, 0.22, 0.11), sstep(0.006, 0.0, abs(P.y - 1.62)));
    }
    float3 sp;
    float3 E = train_light(P + N * 0.002, N, V, gloss, C, X, sp);
    float3 wc = alb * E + sp * specK;
    col = mix(wc, col, glassA);
  }
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ the compartment
struct train_ROut { float4 pos [[position]]; float3 wpos; float3 n; float mat; };

vertex train_ROut train_room_vs(const device MVert* Vb [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  MVert v = Vb[vid];
  float3 p = v.pos.xyz, n = v.nrm.xyz;
  float mat = v.pos.w;
  if (mat < 0.5 && n.y > 0.3 && p.y < 0.6) {
    // the cushion gives a little under the mascot
    float s = C.p3.w;
    float2 rel = (p.xz - C.p3.xz) / (float2(0.5, 0.3) * s * 1.1);
    float q = length(rel);
    p.y -= 0.016 * (1.0 - sstep(0.55, 1.35, q));
    float ring = sstep(0.55, 0.95, q) * (1.0 - sstep(0.95, 1.35, q));
    float2 gdir = rel / max(q, 1e-3);
    n = normalize(n + float3(gdir.x, 0.0, gdir.y) * ring * 0.22);
  }
  if (mat > 4.5 && mat < 5.5) {
    // taper the lamp shade: wide at the bottom, narrow at the top
    float3 rel = p - C.p0.xyz;
    float k = mix(1.22, 0.72, saturate((rel.y + 0.052) / 0.104));
    p.xz = C.p0.xz + rel.xz * k;
    n = normalize(float3(n.x, n.y + 0.25 * length(n.xz), n.z));
  }
  train_ROut o;
  o.wpos = p;
  o.n = n;
  o.mat = mat;
  o.pos = C.viewProj * float4(p, 1.0);
  return o;
}

fragment float4 train_room_fs(train_ROut in [[stage_in]], constant Cam& C [[buffer(1)]], constant train_X& X [[buffer(2)]]) {
  float3 P = in.wpos;
  float3 N = normalize(in.n);
  float3 V = normalize(C.camPos.xyz - P);
  int mat = int(in.mat + 0.5);
  float3 alb = float3(0.1);
  float gloss = 20.0, specK = 0.0, sheen = 0.0, ao = 1.0;
  float3 emit = float3(0.0);

  if (mat == 0 || mat == 1) {
    // deep blue velvet
    float nap = fbmN(P.xz * 22.0 + P.y * 17.0, 3);
    alb = float3(0.055, 0.075, 0.135) * (0.88 + 0.24 * nap);
    sheen = 1.0;
    if (mat == 1 && N.z > 0.5) {
      // button tufting on the backrest
      float2 u = float2(P.x + 0.265, P.y - 0.5) / 0.13;
      float a = u.x + u.y, b = u.x - u.y;
      float da = abs(fract(a) - 0.5), db = abs(fract(b) - 0.5);
      float crease = min(da, db);
      float puff = sstep(0.0, 0.5, crease);
      alb *= 0.62 + 0.38 * puff;
      float button = 1.0 - sstep(0.04, 0.07, length(float2(da - 0.5, db - 0.5)) * 1.0 + 0.0);
      float2 bc = float2(abs(fract(a + 0.5) - 0.5), abs(fract(b + 0.5) - 0.5));
      button = 1.0 - sstep(0.05, 0.08, length(bc));
      alb = mix(alb, float3(0.015, 0.02, 0.04), button);
      float2 gnorm = float2(fract(a) - 0.5, fract(b) - 0.5);
      N = normalize(N + float3((gnorm.x + gnorm.y), (gnorm.x - gnorm.y), 0.0) * 0.18 * (1.0 - puff));
    }
    if (mat == 0 && P.y < 0.6 && N.y > 0.3) {
      // the back of the seat cushion tucks into the backrest; the mascot presses into it
      ao *= mix(0.45, 1.0, sstep(-0.95, -0.86, P.z));
      float s = C.p3.w;
      float q = length((P.xz - C.p3.xz) / (float2(0.5, 0.3) * s));
      ao *= mix(0.25, 1.0, sstep(0.8, 1.45, q));
    }
    if (P.y < 0.6 && N.y < 0.3 && N.z > 0.3) ao *= mix(0.5, 1.0, sstep(0.36, 0.47, P.y));   // cushion front
  } else if (mat == 2) {
    float along = abs(N.x) > 0.5 ? P.z : P.x;
    float grain = fbmN(float2(along * 2.0, (P.y + P.z * 0.3) * 55.0), 4);
    alb = float3(0.080, 0.045, 0.024) * (0.7 + 0.6 * grain);
    gloss = 70.0; specK = 0.3;
    if (P.y < 0.4 && P.z < -0.5 && P.z > -1.0) ao *= mix(0.35, 1.0, sstep(-0.03, 0.03, N.y));
  } else if (mat == 3) {
    float pat = sstep(0.4, 0.6, fbmN(P.xz * 3.0, 3));
    alb = mix(float3(0.030, 0.022, 0.028), float3(0.040, 0.030, 0.034), pat);
    float under = (1.0 - sstep(0.15, 0.3, P.x)) * (1.0 - sstep(-0.62, -0.5, P.z));
    ao *= mix(1.0, 0.25, under);
    ao *= mix(0.6, 1.0, sstep(-0.75, -0.6, P.x));
  } else if (mat == 4) {
    alb = float3(0.20, 0.175, 0.145) * (0.93 + 0.1 * fbmN(P.xy * 8.0, 3));
    // a small framed print of mountains above the seat
    float2 q = float2(P.x - 0.12, P.y - 1.66);
    float2 hf = float2(0.26, 0.17);
    float inF = step(abs(q.x), hf.x) * step(abs(q.y), hf.y);
    float inP = step(abs(q.x), hf.x - 0.03) * step(abs(q.y), hf.y - 0.03);
    if (inF > 0.5 && P.z > -1.12) {
      if (inP > 0.5) {
        float2 uv = (q + hf) / (2.0 * hf);
        float ridge = 0.35 + 0.18 * fbmN(float2(uv.x * 3.0, 1.0), 4);
        float3 sky = mix(float3(0.16, 0.17, 0.17), float3(0.10, 0.13, 0.15), uv.y);
        float3 mnt = mix(float3(0.07, 0.08, 0.09), float3(0.12, 0.11, 0.09), uv.y * 2.0);
        alb = mix(mnt, sky, sstep(ridge - 0.01, ridge + 0.01, uv.y));
        specK = 0.15; gloss = 120.0;
      } else {
        alb = float3(0.06, 0.035, 0.02);
        specK = 0.3; gloss = 60.0;
      }
    }
    ao *= mix(0.5, 1.0, sstep(0.0, 0.25, P.x + 0.75));
  } else if (mat == 5) {
    float3 rel = P - C.p0.xyz;
    float lower = sstep(0.02, -0.04, rel.y);
    float weave = 0.9 + 0.1 * fbmN(float2(atan2(rel.z, rel.x) * 8.0, rel.y * 60.0), 2);
    emit = float3(1.0, 0.64, 0.36) * C.p0.w * (0.45 + 0.9 * lower) * weave;
    alb = float3(0.0);
  } else if (mat == 6) {
    alb = float3(0.36, 0.26, 0.13);
    gloss = 45.0; specK = 1.2;
  } else if (mat == 7) {
    alb = float3(0.17, 0.155, 0.13);
  } else if (mat == 8) {
    alb = float3(0.30, 0.29, 0.27);
    gloss = 80.0; specK = 0.5;
  } else {
    alb = float3(0.15, 0.13, 0.11);
  }

  float3 sp;
  float3 E = train_light(P + N * 0.002, N, V, gloss, C, X, sp);
  float3 col = alb * E * ao + sp * specK * ao + emit;
  if (sheen > 0.0) {
    float nv = saturate(dot(N, V));
    col += E * float3(0.05, 0.065, 0.11) * pow(1.0 - nv, 2.5) * ao;
  }
  return float4(col, 1.0);
}
