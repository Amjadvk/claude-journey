// Clawper — alternative space looks (see SpaceAlt.swift). Uses sphere(), shootingStars() from 30_space.

inline float2 spx_lonlatUV(float3 d) {
  return float2(atan2(d.x, -d.z) / 6.2831853 + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / 3.1415927);
}
inline float3 spx_uvDir(float2 uv) {
  float lon = (uv.x - 0.5) * 6.2831853;
  float lat = (0.5 - uv.y) * 3.1415927;
  return float3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat));
}

// A quiet Milky Way: a soft band of unresolved stars with dark dust lanes, very little colour.
inline float3 spx_milkyway(float3 d, float3 bandN, float gain) {
  float3 p = d * 2.4;
  float3 q = float3(fbm3(p + 3.1, 4), fbm3(p + 7.4, 4), 0.0);
  float bd = dot(d, bandN);
  float band = exp(-bd * bd * 14.0);
  float wide = exp(-bd * bd * 3.0);
  float n = fbm3(p * 2.2 + float3(q.xy, 0.0) * 1.6, 6);
  float3 col = float3(0.075, 0.07, 0.085) * band * (0.4 + 1.2 * n) + float3(0.012, 0.014, 0.022) * wide;
  float dust = sstep(0.46, 0.72, fbm3(p * 4.5 + float3(q.xy, 0.0) * 2.4 + 5.0, 5)) * band;
  col *= 1.0 - dust * 0.8;
  col += float3(0.10, 0.06, 0.04) * pow(saturate(n - 0.5) * 2.0, 3.0) * band;   // warm star clouds
  return col * gain;
}

inline float3 spx_stars(float3 d, float t, float px, float k) {
  float3 c = starField(d, 120.0, t, 0.22, 10.0, px);
  c += starField(d, 280.0, t, 0.07, 2.2, px);
  c += starField(d, 560.0, t, 0.035, 0.7, px) * 0.6;
  return c * k;
}

// ============================================================================ A: planetrise
// p0 = planet centre xyz, w radius; p1.x = cloud drift angle. Planet radius 60 ~ Earth, so 1 unit ~ 106 km.

constant float3 SPA_BR = float3(0.615, 1.43, 3.51);   // Rayleigh per unit
constant float  SPA_BM = 0.8;                           // Mie per unit
constant float  SPA_HR = 0.0755, SPA_HM = 0.0113, SPA_TOP = 0.62;

fragment float4 spx_a_bake_fs(FSOut in [[stage_in]]) {
  float3 d = spx_uvDir(ndcToUV(in.ndc));
  return float4(spx_milkyway(d, normalize(float3(0.25, 0.9, 0.36)), 0.55), 1.0);
}

inline float2 spa_density(float3 x, float3 P, float R) {
  float h = max(length(x - P) - R, 0.0);
  return float2(exp(-h / SPA_HR), exp(-h / SPA_HM));
}

// optical depth from x toward the sun (x inside the atmosphere); huge if the planet is in the way
inline float2 spa_lightDepth(float3 x, float3 L, float3 P, float R) {
  float2 hp = sphere(x, L, P, R);
  if (hp.x > 0.0) return float2(1e4);
  float2 ha = sphere(x, L, P, R + SPA_TOP);
  float len = max(ha.y, 0.0);
  float ds = len / 6.0;
  float2 od = float2(0.0);
  for (int i = 0; i < 6; i++) od += spa_density(x + L * (ds * (float(i) + 0.5)), P, R) * ds;
  return od;
}

inline float3 spa_trans(float2 od) { return exp(-(SPA_BR * od.x + SPA_BM * 1.1 * od.y)); }

fragment float4 spx_a_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> sky [[texture(0)]]) {
  float t = C.camPos.w;
  float3 ro = C.camPos.xyz;
  float3 d = viewRay(in.ndc, C);
  float3 L = C.sunDir.xyz;
  float3 P = C.p0.xyz;
  float R = C.p0.w;
  float px = C.viewport.w;
  float3 sunI = float3(22.0, 21.0, 19.5);

  float2 hp = sphere(ro, d, P, R);
  float2 ha = sphere(ro, d, P, R + SPA_TOP);
  bool hitP = hp.x > 0.0;

  float3 col;
  if (!hitP) {
    col = sky.sample(linWrap, spx_lonlatUV(d)).rgb + spx_stars(d, t, px, 1.0);
    col += shootingStars(in.ndc, t, C.viewport) * 0.6;
    float mu = dot(d, L);
    col += float3(2.4, 2.1, 1.7) * pow(saturate(mu), 60000.0) * 80.0;
  } else {
    float3 x = ro + d * hp.x;
    float3 n = normalize(x - P);
    float a = C.p1.x;
    float3 nr = float3(n.x * cos(a) - n.z * sin(a), n.y, n.x * sin(a) + n.z * cos(a));
    float3 q = nr * 34.0;
    float3 w = float3(fbm3(q * 0.5 + 1.3, 4), fbm3(q * 0.5 + 8.1, 4), fbm3(q * 0.5 + 4.7, 4));
    float cl = fbm3(q + w * 3.0, 7);
    float cover = sstep(0.47, 0.72, cl) * (0.55 + 0.45 * sstep(0.3, 0.7, w.y));
    float thin = sstep(0.40, 0.55, fbm3(q * 2.6 + w * 2.0 + 3.0, 5)) * 0.25;
    cover = saturate(cover + thin * (1.0 - cover));
    float land = sstep(0.60, 0.64, fbm3(nr * 7.0 + 11.0, 6));
    float3 ocean = float3(0.006, 0.018, 0.04);
    float3 ground = mix(float3(0.06, 0.05, 0.035), float3(0.03, 0.045, 0.02), fbm3(nr * 30.0, 4));
    float3 alb = mix(mix(ocean, ground, land), float3(0.72, 0.74, 0.78), cover);
    float ndl = dot(n, L);
    float3 Tsun = spa_trans(spa_lightDepth(x + n * 0.002, L, P, R));
    float3 surf = alb * saturate(ndl) * Tsun * sunI * 0.32;
    float3 h = normalize(L - d);
    float glint = pow(saturate(dot(n, h)), 600.0) * (1.0 - land) * (1.0 - cover) * sstep(0.0, 0.1, ndl);
    surf += Tsun * sunI * glint * 0.35;
    // night side: faint airglow-lit cloud tops and the odd lightning flash
    float night = 1.0 - sstep(-0.12, 0.05, ndl);
    surf += alb * float3(0.16, 0.2, 0.3) * night;
    float cell = hash3i(int3(floor(nr * 220.0)), uint(t * 3.0) & 0xffffu);
    float3 fc = fract(nr * 220.0) - 0.5;
    float flash = step(0.9997, cell) * exp(-dot(fc, fc) * 18.0) * cover * night;
    surf += float3(0.5, 0.55, 0.75) * flash * 0.6;
    col = surf;
  }

  // single scattering through the atmosphere shell
  if (ha.y > 0.0) {
    float t0 = max(ha.x, 0.0);
    float t1 = hitP ? hp.x : ha.y;
    float ds = (t1 - t0) / 16.0;
    float2 od = float2(0.0);
    float3 sR = float3(0.0), sM = float3(0.0);
    float3 glow = float3(0.0);
    for (int i = 0; i < 16; i++) {
      float3 x = ro + d * (t0 + ds * (float(i) + 0.5));
      float2 dn = spa_density(x, P, R) * ds;
      od += dn;
      float3 T = spa_trans(od + spa_lightDepth(x, L, P, R));
      sR += dn.x * T;
      sM += dn.y * T;
      // the thin green airglow layer at ~95 km, seen edge-on above the night limb
      float hh = length(x - P) - R;
      glow += float3(0.10, 0.32, 0.14) * exp(-pow((hh - 0.9) / 0.05, 2.0)) * ds;
    }
    float mu = dot(d, L);
    float pR = 0.0597 * (1.0 + mu * mu);
    float g = 0.76;
    float pM = 0.1193 * ((1.0 - g * g) * (1.0 + mu * mu)) / ((2.0 + g * g) * pow(1.0 + g * g - 2.0 * g * mu, 1.5));
    float3 Tv = spa_trans(od);
    col = col * Tv + sunI * (sR * SPA_BR * pR + sM * SPA_BM * pM) + glow * 0.5;
  }
  return float4(col, 1.0);
}

// ============================================================================ B: inside a nebula
// The volume is baked once: rgb = light reaching us, a = how much of the far starlight gets through.

constant float3 SPB_STAR = float3(42.0, 30.0, -110.0);   // the young cluster lighting everything

inline float spb_density(float3 p, int oct) {
  float3 warp = float3(fbm3(p * 0.025 + 2.0, 3), fbm3(p * 0.025 + 7.0, 3), fbm3(p * 0.025 + 4.0, 3)) - 0.5;
  float3 pw = p + warp * 18.0;
  float ero = fbm3(p * 0.22 + 5.0, oct);                 // ragged, eroded edges
  // three tapering dust pillars rising out of a cloud bank, left of the cluster
  const float4 pil[3] = { float4(-46.0, -125.0, 11.0, 30.0), float4(-20.0, -140.0, 7.0, 8.0), float4(2.0, -118.0, 4.5, -10.0) };
  float dsum = 0.0;
  for (int i = 0; i < 3; i++) {
    float2 c = pil[i].xy + float2((pw.y + 60.0) * 0.12 * (i == 1 ? -1.0 : 1.0), 0.0);
    float top = pil[i].w;
    float hgt = saturate((pw.y + 60.0) / (top + 60.0));
    float r = pil[i].z * (1.35 - 0.75 * hgt * hgt);
    float sd = length(pw.xz - c) - r + (ero - 0.5) * r * 1.6;
    float cap = pw.y - top + (ero - 0.5) * pil[i].z * 2.6;
    dsum += sstep(1.5, -1.5, max(sd, cap));
  }
  float bank = sstep(-24.0, -46.0, pw.y + (fbm3(p * 0.02, 3) - 0.5) * 40.0) * sstep(-70.0, -95.0, pw.z);
  float wall = sstep(-130.0, -160.0, pw.z + (fbm3(p * 0.01 + 9.0, 4) - 0.5) * 80.0);
  float detail = fbm3(pw * 0.06, oct);
  float dens = dsum * 3.5 * saturate(0.5 + 2.0 * (detail - 0.4)) + bank * saturate(2.4 * (detail - 0.42)) + wall * 0.8 * saturate(2.6 * (detail - 0.45));
  // the cluster has blown a cavity clear around itself
  return dens * sstep(26.0, 50.0, length(p - SPB_STAR));
}

inline float4 spb_march(float3 d, float jitter) {
  float3 T = float3(1.0);
  float3 acc = float3(0.0);
  float tt = 40.0;
  for (int i = 0; i < 100 && tt < 300.0; i++) {
    float ds = 1.0 + tt * 0.02;
    float3 p = d * (tt + ds * jitter);
    float dn = spb_density(p, 5);
    if (dn > 0.003) {
      float3 toS = SPB_STAR - p;
      float distS = length(toS);
      float3 ls = toS / distS;
      float od = 0.0;
      for (int k = 0; k < 6; k++) od += spb_density(p + ls * (1.5 + float(k) * 4.5), 3) * 4.5;
      float3 Tl = exp(-od * float3(0.20, 0.24, 0.30));
      float fall = 7000.0 / (distS * distS + 600.0);
      float mu = dot(d, ls);
      float g = 0.5;
      float ph = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5) * 0.0796;
      float3 scat = float3(0.85, 0.62, 0.42) * ph * 0.25;
      // gas the cluster's light reaches glows: teal oxygen close in, muted rose and amber further out
      float ion = sstep(120.0, 40.0, distS);
      float3 em = mix(float3(0.55, 0.20, 0.13), float3(0.12, 0.36, 0.46), ion) * 0.16;
      float3 S = Tl * fall * (scat + em);
      float3 sigma = float3(0.15, 0.17, 0.20) * dn;
      float3 Ts = exp(-sigma * ds);
      acc += T * S * (1.0 - Ts) / max(sigma, float3(1e-4)) * dn;
      T *= Ts;
      if (max(T.r, max(T.g, T.b)) < 0.005) break;
    }
    tt += ds;
  }
  float3 sd = normalize(SPB_STAR);
  acc += T * float3(0.08, 0.16, 0.18) * pow(saturate(dot(d, sd)), 14.0);
  return float4(acc, dot(T, float3(0.333)));
}

fragment float4 spx_b_bake_fs(FSOut in [[stage_in]]) {
  float3 d = spx_uvDir(ndcToUV(in.ndc));
  float j = fract(52.9829189 * fract(dot(in.pos.xy, float2(0.06711056, 0.00583715))));
  return spb_march(d, j);
}

fragment float4 spx_b_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> sky [[texture(0)]]) {
  float t = C.camPos.w;
  float3 d = viewRay(in.ndc, C);
  float px = C.viewport.w;
  float4 neb = sky.sample(linWrap, spx_lonlatUV(d));
  float3 col = neb.rgb + spx_stars(d, t, px, 0.8) * neb.a;
  // the cluster itself: a few dozen hot young stars with faint diffraction spikes
  float3 sd = normalize(SPB_STAR);
  float3 su = normalize(cross(sd, float3(0.0, 1.0, 0.0)));
  float3 sv = cross(su, sd);
  float2 sp = float2(dot(d, su), dot(d, sv));
  if (dot(d, sd) > 0.97) {
    for (int k = 0; k < 36; k++) {
      float h1 = hash2i(int2(k, 901)), h2 = hash2i(int2(k, 902)), h3 = hash2i(int2(k, 903));
      float rr = 0.035 * pow(h1, 1.4);
      float ang = h2 * 6.2831853;
      float2 c = float2(cos(ang), sin(ang)) * rr;
      float2 v = (sp - c) / px;
      float b = pow(h3, 4.0) * 10.0 + 0.6;
      float tw = 0.85 + 0.15 * sin(t * (0.6 + h3) + h1 * 40.0);
      float core = exp(-dot(v, v) / 1.6);
      float sl = 3.0 + b * 1.8;
      float spike = (exp(-abs(v.y) * 1.5) * exp(-abs(v.x) / sl) + exp(-abs(v.x) * 1.5) * exp(-abs(v.y) / sl)) * 0.04 * step(5.0, b);
      float3 tint = mix(float3(0.75, 0.85, 1.05), float3(1.0, 0.92, 0.82), h2);
      col += tint * b * (core + spike * b * 0.3) * tw * 0.5;
    }
  }
  return float4(col, 1.0);
}

// ============================================================================ C: rings
// p0 = planet centre xyz, w radius; p1 = ring-plane normal xyz, w band spin; p2 = (ring inner, ring outer, time)

fragment float4 spx_c_bake_fs(FSOut in [[stage_in]]) {
  float3 d = spx_uvDir(ndcToUV(in.ndc));
  return float4(spx_milkyway(d, normalize(float3(-0.4, 0.8, 0.45)), 0.8), 1.0);
}

inline float spc_ringDensity(float rr, float az) {
  float b = fbmN(float2(rr * 38.0, 0.5), 5);
  float fine = vnoise(float2(rr * 420.0, 3.0));
  float d = 0.1 + 1.2 * pow(b, 1.6) * (0.55 + 0.45 * fine);
  d *= sstep(1.25, 1.31, rr) * (1.0 - sstep(2.25, 2.35, rr));
  d *= 1.0 - 0.92 * sstep(1.68, 1.70, rr) * (1.0 - sstep(1.76, 1.78, rr));   // a wide clear gap
  d *= 1.0 - 0.6 * sstep(2.05, 2.06, rr) * (1.0 - sstep(2.075, 2.085, rr));   // and a narrow one
  d *= 0.85 + 0.3 * vnoise(float2(rr * 900.0, az * 40.0));
  return saturate(d);
}

fragment float4 spx_c_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> sky [[texture(0)]]) {
  float t = C.camPos.w;
  float3 ro = C.camPos.xyz;
  float3 d = viewRay(in.ndc, C);
  float3 L = C.sunDir.xyz;
  float px = C.viewport.w;
  float3 P = C.p0.xyz;
  float R = C.p0.w;
  float3 A = normalize(C.p1.xyz);
  float3 sunI = C.sunCol.rgb;

  float3 col = sky.sample(linWrap, spx_lonlatUV(d)).rgb + spx_stars(d, t, px, 0.9);
  col += shootingStars(in.ndc, t, C.viewport) * 0.5;
  float mu = dot(d, L);
  col += float3(2.4, 2.1, 1.7) * pow(saturate(mu), 2400.0) * 60.0 + float3(0.5, 0.42, 0.34) * pow(saturate(mu), 60.0) * 0.25;

  float2 hs = sphere(ro, d, P, R);
  float tPlanet = hs.x > 0.0 ? hs.x : 1e9;
  if (hs.x > 0.0) {
    float3 hp = ro + d * hs.x;
    float3 n = normalize(hp - P);
    float lat = dot(n, A);
    float sp = C.p1.w;
    float3 nr = float3(n.x * cos(sp) - n.z * sin(sp), n.y, n.x * sin(sp) + n.z * cos(sp));
    float turb = fbm3(nr * 4.0 + float3(0.0, lat * 5.0, 0.0), 6);
    float bands = sin(lat * 26.0 + turb * 2.2) * 0.5 + 0.5;
    bands = mix(bands, sin(lat * 71.0 + turb * 4.0) * 0.5 + 0.5, 0.35);
    float3 alb = mix(float3(0.42, 0.36, 0.27), float3(0.62, 0.55, 0.43), bands);
    alb = mix(alb, float3(0.33, 0.30, 0.30), sstep(0.6, 0.85, abs(lat)) * 0.7);   // greyer poles
    alb *= 0.9 + 0.2 * vnoise(float2(lat * 300.0 + turb * 10.0, 0.0));
    float ndl = dot(n, L);
    float3 pc = alb * sunI * pow(saturate(ndl), 1.1) * 0.42;
    // shadow of the rings on the cloud tops
    float dl = dot(L, A);
    if (abs(dl) > 1e-4) {
      float ts = dot(P - hp, A) / dl;
      if (ts > 0.0) {
        float3 sp3 = hp + L * ts - P;
        float rr = length(sp3) / R;
        pc *= 1.0 - 0.8 * spc_ringDensity(rr, atan2(sp3.z, sp3.x));
      }
    }
    // ring-shine on the night side, and a soft limb
    pc += alb * float3(0.018, 0.016, 0.013) * (1.0 - sstep(-0.1, 0.1, ndl));
    pc *= mix(0.45, 1.0, pow(saturate(dot(n, -d)), 0.45));
    float fres = pow(1.0 - saturate(dot(n, -d)), 3.0);
    pc += float3(0.35, 0.3, 0.22) * fres * sstep(-0.05, 0.3, ndl) * 0.25;
    col = pc;
  }

  // the ring plane, from the grains under us out to the horizon
  float denom = dot(d, A);
  float tr = abs(denom) > 1e-6 ? dot(P - ro, A) / denom : -1.0;
  if (tr > 0.0 && tr < tPlanet) {
    float3 hp = ro + d * tr;
    float3 rv = hp - P;
    float rr = length(rv) / R;
    float az = atan2(rv.z, rv.x);
    float dens = spc_ringDensity(rr, az + C.p1.w * 0.0);
    // shadow of the planet across the rings
    float2 sh = sphere(hp, L, P, R);
    float lit = sh.x > 0.0 ? 0.03 : 1.0;
    float side = sign(dot(L, A)) == sign(dot(-d, A)) ? 1.0 : 0.35;    // lit face or seen through
    float graze = 1.0 - abs(denom);
    float3 rc = mix(float3(0.62, 0.58, 0.54), float3(0.86, 0.74, 0.58), fbmN(float2(rr * 22.0, 4.0), 3)) * (0.85 + 0.3 * vnoise(float2(rr * 600.0, 1.0)));
    float3 ringC = rc * sunI * (0.15 + 0.45 * abs(dot(A, L))) * lit * side * 0.9;
    // close in, the sheet thins out into streaks of grains we can see through
    float near = 1.0 - sstep(6.0, 60.0, tr);
    float fw = max(px * tr / R * 1200.0, 1e-3);
    float streak = vnoise(float2(rr * 1200.0, az * 6.0));
    streak = mix(streak, 0.5, saturate(fw));
    float clump = vnoise(float2(rr * 3000.0, az * 2400.0));
    clump = mix(clump, 0.5, saturate(fw * 4.0));
    float a = saturate(dens * (0.5 + 0.5 * graze)) * mix(1.0, 0.25 + 0.6 * streak * clump, near);
    ringC *= 0.8 + 0.4 * streak;
    col = mix(col, ringC, a);
  }
  return float4(col, 1.0);
}

// separable 9-tap gaussian over the baked panorama (wraps horizontally)
fragment float4 spx_blur_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]], constant float2& dir [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 px = dir / float2(src.get_width(), src.get_height());
  const float w[5] = { 0.2270, 0.1945, 0.1216, 0.0541, 0.0162 };
  float4 c = src.sample(linWrap, uv) * w[0];
  for (int i = 1; i < 5; i++) {
    c += src.sample(linWrap, uv + px * (float(i) * 1.1)) * w[i];
    c += src.sample(linWrap, uv - px * (float(i) * 1.1)) * w[i];
  }
  return c;
}
