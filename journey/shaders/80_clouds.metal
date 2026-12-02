// Above the Clouds: a little hot-air balloon drifting over an endless sea of cloud tops, distant
// peaks poking through, lit by the real time of day.
// Cam: sunDir xyz = light (sun or moon), w night; sunCol rgb light colour, w altitude darkening (travel);
//      p0 rgb zenith, w drift clock; p1 rgb horizon, w sun-disc level;
//      p2 rgb cloud shade colour, w birds progress (<0 = none); p3 xyz sun direction, w moon level.

constant float CLOUDS_TILE = 150.0;      // metres per repeat of the cumulus detail
constant float CLOUDS_MACRO = 1180.0;    // metres per repeat of the slow rolling swell
constant float CLOUDS_BASE = -42.0;
constant float CLOUDS_AMPM = 20.0;
constant float CLOUDS_AMPD = 16.0;
constant float3 CLOUDS_MOON = float3(0.3326, 0.2010, -0.9214);
constexpr sampler clouds_smp(filter::linear, mip_filter::linear, address::repeat);

// ------------------------------------------------------------------ bake: tiling cumulus heightfield
inline float clouds_th(int2 c, int P, uint salt) {
  int2 w = ((c % P) + P) % P;
  return hash3i(int3(w.x, w.y, 0), salt);
}
inline float clouds_tnoise(float2 p, int P, uint salt) {
  float2 i = floor(p);
  float2 f = p - i;
  float2 u = f * f * (3.0 - 2.0 * f);
  int2 c = int2(i);
  float a = clouds_th(c, P, salt), b = clouds_th(c + int2(1, 0), P, salt);
  float d = clouds_th(c + int2(0, 1), P, salt), e = clouds_th(c + int2(1, 1), P, salt);
  return mix(mix(a, b, u.x), mix(d, e, u.x), u.y);
}
// round cumulus domes: the highest of the caps around each point (creases where they meet)
inline float clouds_domes(float2 p, int P, uint salt) {
  float2 i = floor(p);
  float2 f = p - i;
  float best = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      int2 c = int2(i) + int2(x, y);
      float2 o = float2(clouds_th(c, P, salt), clouds_th(c, P, salt + 7u)) * 0.8 + 0.1;
      float r = 0.6 + 0.5 * clouds_th(c, P, salt + 13u);
      float2 d = float2(x, y) + o - f;
      float q = saturate(1.0 - dot(d, d) / (r * r));
      float v = sqrt(q) * r;
      float k = 0.12, hh = max(k - abs(best - v), 0.0) / k;
      best = max(best, v) + hh * hh * k * 0.25;     // smooth max: soft creases between domes
    }
  }
  return best;
}
fragment float4 clouds_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float d = 0.50 * clouds_domes(uv * 4.0, 4, 101u) + 0.30 * clouds_domes(uv * 9.0, 9, 151u)
          + 0.10 * clouds_domes(uv * 21.0, 21, 211u) + 0.04 * clouds_tnoise(uv * 50.0, 50, 307u)
          + 0.03 * clouds_tnoise(uv * 120.0, 120, 331u);
  d = saturate(d / 1.1);
  float m = 0.55 * clouds_tnoise(uv * 3.0, 3, 401u) + 0.30 * clouds_tnoise(uv * 7.0, 7, 503u)
          + 0.15 * clouds_tnoise(uv * 15.0, 15, 601u);
  return float4(d, saturate(m), 0.0, 1.0);
}

// ------------------------------------------------------------------ sky
constant float4 CLOUDS_PEAKS[6] = { float4(-0.50, 0.046, 0.22, 1.0), float4(-0.30, 0.024, 0.12, 2.0),
                                    float4(0.10, 0.016, 0.13, 3.0), float4(0.47, 0.030, 0.19, 4.0),
                                    float4(-1.55, 0.045, 0.30, 5.0), float4(1.60, 0.032, 0.26, 6.0) };
// elevation of the far mountain silhouette; `smooth` = the same without the craggy detail (for lighting)
inline float clouds_ridge(float az, bool smooth) {
  float e = -0.01;
  for (int k = 0; k < 6; k++) {
    float4 P = CLOUDS_PEAKS[k];
    float x = abs(az - P.x) / P.z;
    if (x < 1.0) {
      float s = pow(1.0 - x, 1.6);
      float n = smooth ? 0.5 : vnoise(float2(az * 30.0, P.w * 7.0)) * 0.75 + vnoise(float2(az * 110.0, P.w * 3.0)) * 0.25;
      e = max(e, P.y * s * (0.82 + 0.36 * n) - 0.006);
    }
  }
  return e;
}

// colour along the horizon (also used as the haze far out over the cloud sea)
inline float3 clouds_horizon(float3 d, constant Cam& C) {
  float3 S = C.p3.xyz;
  float mu = saturate(dot(normalize(float3(d.x, 0.0, d.z) + 1e-5), normalize(float3(S.x, 0.0, S.z) + 1e-5)));
  float3 col = C.p1.rgb;
  col += C.sunCol.rgb * (0.10 * pow(mu, 3.0) + 0.22 * pow(mu, 18.0)) * C.p1.w * sstep(-0.35, 0.05, S.y);
  float mm = saturate(dot(normalize(float3(d.x, 0.0, d.z) + 1e-5), normalize(float3(CLOUDS_MOON.x, 0.0, CLOUDS_MOON.z))));
  col += float3(0.020, 0.028, 0.045) * pow(mm, 6.0) * C.p3.w;
  return col;
}

inline float3 clouds_sky(float3 d, constant Cam& C) {
  float t = C.camPos.w;
  float h = d.y;
  float night = C.sunDir.w, alt = C.sunCol.w;
  float3 hor = clouds_horizon(d, C);
  float3 col = mix(hor, C.p0.rgb, pow(sstep(-0.01, 0.55, h), 0.55));
  float3 S = C.p3.xyz;
  float mu = dot(d, S);
  float sunV = C.p1.w;
  col += C.sunCol.rgb * (0.06 * pow(saturate(mu), 5.0) + 0.30 * pow(saturate(mu), 60.0)) * sunV;
  col += C.sunCol.rgb * float3(4.0, 3.4, 3.0) * sstep(0.99990, 0.99995, mu) * sunV;
  float mm = dot(d, CLOUDS_MOON);
  float mv = C.p3.w;
  col += float3(0.10, 0.13, 0.20) * (0.25 * pow(saturate(mm), 24.0) + pow(saturate(mm), 400.0)) * mv;
  col += float3(1.1, 1.12, 1.2) * sstep(0.99990, 0.99994, mm) * mv;

  // distant peaks poking up out of the cloud sea
  float az = atan2(d.x, -d.z);
  float px = C.viewport.w;
  if (h > -0.03 && h < 0.06) {
    float e = clouds_ridge(az, false);
    if (h < e + 2.0 * px) {
      float de = clouds_ridge(az + 0.01, true) - clouds_ridge(az - 0.01, true);
      float sAz = atan2(S.x, -S.z);
      // the face turned toward the light's side catches it; a soft blend across the ridge line
      float lit = saturate(0.5 - de / 0.004 * sign(sAz - az + 1e-4) * 0.5);
      float snow = sstep(0.35, 0.9, h / max(e, 1e-3));
      float3 shadeC = C.p2.rgb * 0.7;
      float3 litC = C.sunCol.rgb * mix(0.08, 0.22, snow) + C.p2.rgb * 0.6;
      float3 m = mix(shadeC, litC, lit * (1.0 - 0.5 * night));
      m = mix(m, hor, 0.38 + 0.3 * (1.0 - sstep(0.0, 0.02, h)));
      col = mix(col, m, 1.0 - sstep(e - px, e + px, h));
    }
  }

  // a skein of birds now and then
  float bp = C.p2.w;
  if (bp >= 0.0) {
    float2 head = float2(mix(-0.12, 0.52, bp), 0.10 + 0.025 * sin(bp * 2.5));
    if (az > head.x - 0.09 && az < head.x + 0.012 && abs(h - head.y) < 0.045) {
      float a = 0.0;
      float sz = 0.0056;
      for (int i = 0; i < 9; i++) {
        float k = float((i + 1) / 2);
        float side = (i % 2 == 0) ? 1.0 : -1.0;
        float fi = float(i);
        float2 b = head + float2(-k * 0.0092, side * k * 0.0052)
                 + float2(sin(t * 0.7 + fi * 1.7), sin(t * 0.9 + fi * 2.3)) * 0.0005;
        float2 q = (float2(az, h) - b) / sz;
        if (abs(q.x) < 1.1 && abs(q.y) < 1.0) {
          float flap = sin(t * 5.5 + fi * 1.3);
          float wy = (0.45 * flap + 0.15) * abs(q.x) - 0.2 * q.x * q.x * (1.0 - flap);
          float th = mix(0.16, 0.05, saturate(abs(q.x)));
          float dd = abs(q.y - wy);
          a = max(a, (1.0 - sstep(th, th + 0.12, dd)) * (1.0 - sstep(0.9, 1.1, abs(q.x))));
        }
      }
      float env = sstep(0.0, 0.08, bp) * (1.0 - sstep(0.92, 1.0, bp));
      col = mix(col, hor * 0.30 + C.p2.rgb * 0.2, a * 0.8 * env * (1.0 - 0.8 * night));
    }
  }

  // rising out of the atmosphere (travel): the sky deepens toward black space
  col = mix(col, float3(0.0015, 0.002, 0.007), alt * sstep(-0.1, 0.25, h));
  float sa = max(night, alt * alt) * sstep(-0.005, 0.2, h) * (1.0 - 0.5 * sunV * (1.0 - alt));
  if (sa > 0.001) {
    col += (starField(d, 95.0, t, 0.3, 6.0, px) + starField(d, 210.0, t, 0.12, 1.6, px)) * sa;
  }
  return col;
}

inline float clouds_H(float2 xz, float lod, texture2d<float> T, float2 drift) {
  float d = T.sample(clouds_smp, (xz + drift) / CLOUDS_TILE, level(lod)).r;
  float m = T.sample(clouds_smp, (xz + drift * 0.55) / CLOUDS_MACRO + 0.37, level(max(lod - 2.97, 0.0))).g;
  float swell = sstep(0.22, 0.78, m);
  return CLOUDS_BASE + CLOUDS_AMPM * (swell - 0.5) + CLOUDS_AMPD * d * mix(0.3, 1.0, swell);
}

fragment float4 clouds_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> T [[texture(0)]]) {
  float3 rd = viewRay(in.ndc, C);
  float3 sky = clouds_sky(rd, C);
  if (rd.y > -0.0006) return float4(sky, 1.0);

  float3 ro = C.camPos.xyz;
  float2 drift = float2(1.3, 0.35) * C.p0.w;
  float yTop = CLOUDS_BASE + CLOUDS_AMPM * 0.5 + CLOUDS_AMPD;
  float yBot = CLOUDS_BASE - CLOUDS_AMPM * 0.5;
  float t0 = (yTop - ro.y) / rd.y;
  float t1 = min((yBot - ro.y) / rd.y, 9000.0);
  if (t0 > 9000.0) return float4(sky, 1.0);
  float pxA = C.viewport.w;
  float lodK = log2(pxA * 1024.0 / CLOUDS_TILE) + 0.6 + 0.5 * log2(1.0 / max(-rd.y, 0.04));
  // relief search in equal height slices (more of them close by, where tops are big on screen).
  // When the ray skims close over a dome between two samples, that stretch is searched finer, so
  // dome silhouettes don't pick up stair steps from tops the coarse search jumped over.
  const int NS = t0 < 260.0 ? 48 : 30;
  float dt = (t1 - t0) / float(NS);
  float slab = (yTop - yBot) / float(NS);
  float tp = t0, fp = 1.0, th = -1.0;
  for (int i = 1; i <= NS; i++) {
    float tt = t0 + dt * float(i);
    float3 p = ro + rd * tt;
    float f = p.y - clouds_H(p.xz, max(0.0, lodK + log2(tt)), T, drift);
    if (f >= 0.0 && min(f, fp) < slab * 1.6) {
      for (int k = 1; k <= 3; k++) {
        float ts = tp + dt * float(k) * 0.25;
        float3 q = ro + rd * ts;
        float fs = q.y - clouds_H(q.xz, max(0.0, lodK + log2(ts)), T, drift);
        if (fs < 0.0) { tt = ts; f = fs; break; }
        tp = ts; fp = fs;
      }
    }
    if (f < 0.0) {
      float a = tp, b = tt, fa = fp, fb = f;
      for (int k = 0; k < 4; k++) {
        float m = a + (b - a) * fa / (fa - fb);
        float3 q = ro + rd * m;
        float fm = q.y - clouds_H(q.xz, max(0.0, lodK + log2(m)), T, drift);
        if (fm < 0.0) { b = m; fb = fm; } else { a = m; fa = fm; }
      }
      th = a + (b - a) * fa / (fa - fb);
      break;
    }
    tp = tt; fp = f;
  }
  if (th < 0.0) return float4(sky, 1.0);

  // ---- shade the cloud top
  float3 P = ro + rd * th;
  float lod = max(0.0, lodK + log2(th));
  float e = max(0.6, max(th * pxA * 3.0, exp2(lod) * CLOUDS_TILE / 1024.0 * 3.0));
  float h0 = clouds_H(P.xz, lod, T, drift);
  float hx = clouds_H(P.xz + float2(e, 0.0), lod, T, drift);
  float hz = clouds_H(P.xz + float2(0.0, e), lod, T, drift);
  float3 N = normalize(float3(h0 - hx, e, h0 - hz));
  float3 L = C.sunDir.xyz;
  float3 Ls = normalize(float3(L.x, max(L.y, 0.05), L.z));
  float2 Lxz = normalize(Ls.xz + 1e-5);
  float slope = Ls.y / max(length(Ls.xz), 1e-3);
  float sh = 1.0;
  for (int k = 1; k <= 5; k++) {
    float dd = 2.5 * pow(2.3, float(k));
    float hk = clouds_H(P.xz + Lxz * dd, max(lod, log2(dd * 1024.0 / CLOUDS_TILE) - 3.0), T, drift);
    float occ = hk - (P.y + slope * dd);
    sh = min(sh, saturate(1.0 - occ / (1.5 + dd * 0.12)));
  }
  float hN = saturate((P.y - yBot) / (yTop - yBot));
  float ao = mix(0.40, 1.0, sstep(0.05, 0.85, hN));
  float ndl = dot(N, Ls);
  float diff = saturate(ndl * 0.7 + 0.3);
  float fwd = pow(saturate(dot(rd, Ls)), 5.0);
  float nv = saturate(dot(N, -rd));
  float rimK = pow(1.0 - nv, 2.5) * mix(0.55, 1.0, sstep(0.0, 0.15, nv));
  float3 lightC = C.sunCol.rgb;
  float fwd2 = pow(saturate(dot(rd, Ls)), 2.0);
  float top = sstep(0.55, 1.0, hN);
  float3 col = C.p2.rgb * ao * (0.6 + 0.4 * N.y)
             + lightC * 0.30 * diff * sh * mix(0.45, 1.0, ao)
             + lightC * (0.25 * fwd2 + 0.9 * fwd) * rimK * (0.25 + 0.75 * sh) * mix(0.5, 1.0, top)
             + C.p0.rgb * 0.22 * saturate(N.y);
  // aerial perspective: far tops dissolve into the horizon glow
  float3 hzC = clouds_horizon(rd, C);
  float fog = 1.0 - exp(-th * 0.00045);
  fog = max(fog, sstep(-0.06, -0.002, rd.y) * 0.92);
  col = mix(col, hzC, fog);
  col = mix(col, float3(0.0015, 0.002, 0.007), C.sunCol.w);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ the balloon (envelope, basket, ropes)
// pos.w material: 0 envelope, 1 wicker, 2 leather rim, 3 rope, 4 burner, 5 flame
struct CloudsObjU { float4x4 model; float4 params; };   // x burner glow, y palette, z extra haze
struct CloudsOut { float4 pos [[position]]; float3 wpos; float3 n; float3 lp; float mat; };

constant float CLOUDS_MOUTH = 1.22;    // envelope mouth height above the basket floor

vertex CloudsOut clouds_obj_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]],
                               constant Cam& C [[buffer(1)]], constant CloudsObjU& U [[buffer(2)]]) {
  MVert m = V[vid];
  CloudsOut o;
  float4 w = U.model * float4(m.pos.xyz, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.n = (U.model * float4(m.nrm.xyz, 0.0)).xyz;
  o.lp = m.pos.xyz;
  o.mat = m.pos.w;
  return o;
}

fragment float4 clouds_obj_fs(CloudsOut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]],
                              constant CloudsObjU& U [[buffer(2)]], constant Rig& R [[buffer(3)]]) {
  float3 N = normalize(in.n);
  if (!front) N = -N;
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 L = C.sunDir.xyz;
  float3 Lc = C.sunCol.rgb;
  float3 lp = in.lp;
  int mat = int(in.mat + 0.5);
  float burn = U.params.x;
  float3 alb = float3(0.5);
  float trans = 0.0, gloss = 0.0;
  float3 emis = float3(0.0);
  float yEnv = lp.y - CLOUDS_MOUTH;
  if (mat == 0) {
    float phi = atan2(lp.z, lp.x);
    float g = floor((phi / 6.2831853 + 0.5) * 12.0);
    bool odd = fmod(g, 2.0) > 0.5;
    float3 a = U.params.y < 0.5 ? float3(0.10, 0.25, 0.24) : float3(0.36, 0.17, 0.19);
    float3 b = float3(0.74, 0.66, 0.52);
    alb = odd ? a : b;
    float band = sstep(1.08, 1.12, yEnv) * (1.0 - sstep(1.40, 1.44, yEnv));
    alb = mix(alb, U.params.y < 0.5 ? float3(0.050, 0.070, 0.12) : float3(0.12, 0.22, 0.24), band);
    alb = mix(alb, float3(0.06, 0.05, 0.05), 1.0 - sstep(0.24, 0.28, yEnv));   // scorch-proof skirt
    // load tapes along the seams between gores
    float seam = abs(fract((phi / 6.2831853 + 0.5) * 12.0) - 0.5);
    alb *= mix(0.80, 1.0, sstep(0.0, 0.03, 0.5 - seam));
    trans = 0.55;
    // the burner lights the fabric from inside, strongest low down
    emis += alb * float3(1.0, 0.52, 0.22) * burn * 0.8 * (1.0 - sstep(0.1, 1.6, yEnv));
  } else if (mat == 1) {
    // wicker weave, low contrast so it never shimmers
    float u = lp.x + lp.z;
    float wv = sin(lp.y * 150.0) * sin(u * 70.0 + floor(lp.y * 150.0 / 3.14159) * 1.57);
    alb = float3(0.20, 0.12, 0.06) * (0.88 + 0.12 * wv);
    gloss = 0.05;
  } else if (mat == 2) {
    alb = float3(0.10, 0.06, 0.04);
    gloss = 0.25;
  } else if (mat == 3) {
    alb = float3(0.34, 0.30, 0.24);
  } else if (mat == 4) {
    alb = float3(0.07, 0.07, 0.075);
    gloss = 0.6;
  } else {
    alb = float3(0.0);
    emis = float3(3.2, 1.7, 0.7) * burn * burn * 2.0;
  }
  float ndl = dot(N, L);
  float3 col = alb * (Lc * saturate(ndl) * 0.85
                    + R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz) * 0.8 + 0.2)
                    + mix(R.ambBot.rgb, R.ambTop.rgb, N.y * 0.5 + 0.5));
  col += alb * Lc * trans * pow(saturate(-ndl), 1.5) * 0.35;
  float rimK = pow(1.0 - saturate(dot(N, V)), 3.0) * saturate(dot(-V, L) * 0.6 + 0.4);
  col += Lc * rimK * (alb * 0.9 + 0.02) * 0.6;
  if (gloss > 0.0) {
    float3 H = normalize(L + V);
    col += Lc * gloss * 0.15 * pow(saturate(dot(N, H)), 30.0);
  }
  // the burner glow also warms the basket, ropes and whoever is in it
  if (mat >= 1 && mat <= 4) col += alb * float3(1.0, 0.55, 0.25) * burn * 0.5 * saturate(N.y * 0.6 + 0.4) / (1.0 + pow(max(lp.y - 0.6, 0.0) - 0.5, 2.0));
  col += emis;
  float dist = distance(C.camPos.xyz, in.wpos);
  float hz = saturate(1.0 - exp(-dist * R.fog.w) + U.params.z);
  col = mix(col, R.fog.rgb, hz);
  col = mix(col, float3(0.0015, 0.002, 0.007), C.sunCol.w * 0.85);
  return float4(col, 1.0);
}
