// Physically based sky and aerial haze, written for Clawper from S. Hillaire, "A Scalable and Production Ready
// Sky and Atmosphere Rendering Technique" (EGSR 2020). Units are kilometres. Three small lookup tables:
//   transmittance 256x64 (made once), multiple scattering 32x32 (made once), sky view 192x96 (each frame, it
//   follows the sun). A scene samples the sky view for its sky, and the sky's horizon colour for its distance haze.

// AtmosU (a pass's uniforms): sun xyz toward the sun, w camera altitude (km); k (aerosol amount, ozone amount,
// ground albedo, 0).
struct AtmosU { float4 sun; float4 k; };
// AtmosS (what a scene's shaders get, buffer ATMOS_BUF): sun xyz toward the sun, w how much of the sky is the
// physical one (0 = the scene's own sky); k (exposure, desaturation, haze distance scale, horizon warmth);
// sunT rgb = sunlight left after the atmosphere (the colour of direct light), w the sun disc's brightness;
// tint rgb = a grade multiplied over the sky (weather, season), w the aerosol amount the tables were made with.
struct AtmosS { float4 sun; float4 k; float4 sunT; float4 tint; };

constant float ATM_RG = 6360.0, ATM_RT = 6460.0;
constant float3 ATM_RAY_S = float3(5.802e-3, 13.558e-3, 33.1e-3);
constant float ATM_MIE_S = 3.996e-3, ATM_MIE_E = 4.440e-3;
constant float3 ATM_OZO_A = float3(0.650e-3, 1.881e-3, 0.085e-3);
constant float2 ATM_TSIZE = float2(256.0, 64.0);
constant float2 ATM_MSIZE = float2(32.0, 32.0);
constant float2 ATM_SSIZE = float2(192.0, 96.0);
constant float ATM_PI = 3.14159265;

struct AtmMedium { float3 scatR; float scatM; float3 ext; };
inline AtmMedium atm_medium(float h, float mieK, float ozoK) {
  float dR = exp(-max(h, 0.0) / 8.0);
  float dM = exp(-max(h, 0.0) / 1.2);
  float dO = max(0.0, 1.0 - abs(h - 25.0) / 15.0);
  AtmMedium m;
  m.scatR = ATM_RAY_S * dR;
  m.scatM = ATM_MIE_S * dM * mieK;
  m.ext = m.scatR + ATM_MIE_E * dM * mieK + ATM_OZO_A * dO * ozoK;
  return m;
}
// distance from radius r, direction cosine mu (to the local up), to the sphere of radius R; -1 if missed
inline float atm_sphere(float r, float mu, float R) {
  float disc = r * r * (mu * mu - 1.0) + R * R;
  if (disc < 0.0) return -1.0;
  float s = sqrt(disc);
  float t0 = -r * mu - s, t1 = -r * mu + s;
  return t0 > 0.0 ? t0 : (t1 > 0.0 ? t1 : -1.0);
}
// a [0,1] parameter <-> the texture coordinate that lands exactly on the first/last texel centres
inline float atm_toUV(float x, float n) { return (x * (n - 1.0) + 0.5) / n; }
inline float atm_fromUV(float u, float n) { return (u * n - 0.5) / (n - 1.0); }

// transmittance table: (r, mu) <-> uv (Bruneton's parameterisation, rays that miss the ground only)
inline float2 atm_transUV(float r, float mu) {
  float H = sqrt(ATM_RT * ATM_RT - ATM_RG * ATM_RG);
  float rho = sqrt(max(0.0, r * r - ATM_RG * ATM_RG));
  float disc = r * r * (mu * mu - 1.0) + ATM_RT * ATM_RT;
  float d = max(0.0, -r * mu + sqrt(max(disc, 0.0)));
  float dMin = ATM_RT - r, dMax = rho + H;
  return float2(atm_toUV((d - dMin) / (dMax - dMin), ATM_TSIZE.x), atm_toUV(rho / H, ATM_TSIZE.y));
}
inline float3 atm_T(texture2d<float> TL, float r, float mu) {
  return TL.sample(linClamp, atm_transUV(r, mu)).rgb;
}
inline float3 atm_psi(texture2d<float> ML, float r, float muS) {
  float2 uv = float2(atm_toUV(muS * 0.5 + 0.5, ATM_MSIZE.x), atm_toUV(saturate((r - ATM_RG) / (ATM_RT - ATM_RG)), ATM_MSIZE.y));
  return ML.sample(linClamp, uv).rgb;
}
inline float atm_phaseR(float c) { return 3.0 / (16.0 * ATM_PI) * (1.0 + c * c); }
inline float atm_phaseM(float c, float g) {   // Cornette-Shanks
  float g2 = g * g;
  return 3.0 / (8.0 * ATM_PI) * (1.0 - g2) * (1.0 + c * c) / ((2.0 + g2) * pow(max(1.0 + g2 - 2.0 * g * c, 1e-4), 1.5));
}

fragment float4 atmos_trans_fs(FSOut in [[stage_in]], constant AtmosU& U [[buffer(0)]]) {
  float xm = atm_fromUV(in.pos.x / ATM_TSIZE.x, ATM_TSIZE.x);
  float xr = atm_fromUV(in.pos.y / ATM_TSIZE.y, ATM_TSIZE.y);
  float H = sqrt(ATM_RT * ATM_RT - ATM_RG * ATM_RG);
  float rho = H * saturate(xr);
  float r = sqrt(rho * rho + ATM_RG * ATM_RG);
  float dMin = ATM_RT - r, dMax = rho + H;
  float d = dMin + saturate(xm) * (dMax - dMin);
  float mu = d == 0.0 ? 1.0 : clamp((H * H - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
  float len = max(atm_sphere(r, mu, ATM_RT), 0.0);
  float3 od = 0.0;
  const int N = 48;
  float dt = len / float(N);
  for (int i = 0; i < N; i++) {
    float t = (float(i) + 0.5) * dt;
    float h = sqrt(r * r + t * t + 2.0 * r * mu * t) - ATM_RG;
    od += atm_medium(h, U.k.x, U.k.y).ext * dt;
  }
  return float4(exp(-od), 1.0);
}

// Multiple scattering (the paper's section 5.5): the light scattered more than once, as if isotropic, for a
// point at height (y) with the sun at zenith cosine (x).
fragment float4 atmos_ms_fs(FSOut in [[stage_in]], constant AtmosU& U [[buffer(0)]], texture2d<float> TL [[texture(0)]]) {
  float muS = atm_fromUV(in.pos.x / ATM_MSIZE.x, ATM_MSIZE.x) * 2.0 - 1.0;
  float r = ATM_RG + saturate(atm_fromUV(in.pos.y / ATM_MSIZE.y, ATM_MSIZE.y)) * (ATM_RT - ATM_RG);
  r = clamp(r, ATM_RG + 0.01, ATM_RT - 0.01);
  float3 P0 = float3(0.0, r, 0.0);
  float3 S = float3(sqrt(saturate(1.0 - muS * muS)), muS, 0.0);
  float3 Lsum = 0.0, Fsum = 0.0;
  const int NA = 8, NS = 20;
  for (int i = 0; i < NA; i++) {
    for (int j = 0; j < NA; j++) {
      float ct = 1.0 - 2.0 * (float(j) + 0.5) / float(NA);
      float ph = 2.0 * ATM_PI * (float(i) + 0.5) / float(NA);
      float st = sqrt(saturate(1.0 - ct * ct));
      float3 D = float3(st * cos(ph), ct, st * sin(ph));
      float tG = atm_sphere(r, ct, ATM_RG);
      float tT = atm_sphere(r, ct, ATM_RT);
      bool ground = tG > 0.0;
      float len = ground ? tG : max(tT, 0.0);
      float dt = len / float(NS);
      float3 T = 1.0, L = 0.0, F = 0.0;
      for (int s = 0; s < NS; s++) {
        float3 P = P0 + D * ((float(s) + 0.5) * dt);
        float pr = length(P);
        AtmMedium m = atm_medium(pr - ATM_RG, U.k.x, U.k.y);
        float3 sc = m.scatR + m.scatM;
        float3 Ts = atm_T(TL, pr, dot(P / pr, S));
        float3 stepT = exp(-m.ext * dt);
        float3 integ = (1.0 - stepT) / max(m.ext, 1e-7);
        L += T * sc * Ts * (1.0 / (4.0 * ATM_PI)) * integ;
        F += T * sc * integ;
        T *= stepT;
      }
      if (ground) {
        float3 P = P0 + D * tG;
        float3 n = normalize(P);
        L += T * atm_T(TL, ATM_RG + 1e-3, dot(n, S)) * saturate(dot(n, S)) * U.k.z / ATM_PI;
      }
      Lsum += L;
      Fsum += F;
    }
  }
  float invN = 1.0 / float(NA * NA);
  // F was integrated without a phase; the isotropic phase (1/4pi) times the sphere (4pi) leaves the plain mean
  float3 L2 = Lsum * invN, fms = Fsum * invN;
  return float4(L2 / max(1.0 - fms, 1e-3), 1.0);
}

// The sky-view table: radiance for every direction above the horizon at the camera, for a sun of illuminance 1.
// x = azimuth from the sun (squared, so it is finest near the sun), y = zenith angle (finest at the horizon).
inline float2 atm_skyParams(float r) {
  float vHor = sqrt(max(r * r - ATM_RG * ATM_RG, 0.0));
  float beta = acos(clamp(vHor / r, 0.0, 1.0));
  return float2(ATM_PI - beta, beta);   // zenith angle of the horizon, its dip
}
inline float2 atm_skyUV(float r, float viewZenCos, float lightViewCos) {
  float zenHor = atm_skyParams(r).x;
  float vz = min(acos(clamp(viewZenCos, -1.0, 1.0)), zenHor);
  float y = 1.0 - sqrt(saturate(1.0 - vz / zenHor));
  float x = sqrt(saturate(0.5 - 0.5 * lightViewCos));
  return float2(atm_toUV(x, ATM_SSIZE.x), atm_toUV(y, ATM_SSIZE.y));
}

fragment float4 atmos_sky_fs(FSOut in [[stage_in]], constant AtmosU& U [[buffer(0)]],
                             texture2d<float> TL [[texture(0)]], texture2d<float> ML [[texture(1)]]) {
  float x = saturate(atm_fromUV(in.pos.x / ATM_SSIZE.x, ATM_SSIZE.x));
  float y = saturate(atm_fromUV(in.pos.y / ATM_SSIZE.y, ATM_SSIZE.y));
  float r = ATM_RG + max(U.sun.w, 0.002);
  float zenHor = atm_skyParams(r).x;
  float vz = zenHor * (1.0 - (1.0 - y) * (1.0 - y)) - 1e-4;
  float lvc = 1.0 - 2.0 * x * x;
  float3 Sd = normalize(U.sun.xyz);
  // a frame with the sun in the x-y plane
  float sunZen = Sd.y;
  float3 S = float3(sqrt(saturate(1.0 - sunZen * sunZen)), sunZen, 0.0);
  float sv = sin(vz);
  float3 D = float3(sv * lvc, cos(vz), sv * sqrt(saturate(1.0 - lvc * lvc)));
  float mu = D.y;
  float tT = atm_sphere(r, mu, ATM_RT);
  float tG = atm_sphere(r, mu, ATM_RG);
  float len = tG > 0.0 ? tG : max(tT, 0.0);
  len = min(len, 400.0);
  float cosT = dot(D, S);
  float pR = atm_phaseR(cosT), pM = atm_phaseM(cosT, 0.8);
  // more steps toward the horizon where the path is long
  int N = int(mix(18.0, 40.0, saturate(1.0 - abs(mu) * 4.0)));
  float3 P0 = float3(0.0, r, 0.0);
  float3 T = 1.0, L = 0.0;
  float tPrev = 0.0;
  for (int i = 0; i < N; i++) {
    // quadratic step spacing: short steps near the eye, long ones far away
    float f1 = (float(i) + 1.0) / float(N);
    float t1 = len * f1 * f1;
    float dt = t1 - tPrev;
    float t = tPrev + 0.5 * dt;
    tPrev = t1;
    float3 P = P0 + D * t;
    float pr = length(P);
    float3 up = P / pr;
    float muSun = dot(up, S);
    AtmMedium m = atm_medium(pr - ATM_RG, U.k.x, U.k.y);
    float shadow = atm_sphere(pr, muSun, ATM_RG) > 0.0 ? 0.0 : 1.0;
    float3 Ts = atm_T(TL, pr, muSun);
    float3 sc = m.scatR + m.scatM;
    float3 Sc = (m.scatR * pR + m.scatM * pM) * Ts * shadow + atm_psi(ML, pr, muSun) * sc;
    float3 stepT = exp(-m.ext * dt);
    L += T * Sc * (1.0 - stepT) / max(m.ext, 1e-7);
    T *= stepT;
  }
  return float4(L, 1.0);
}

// ---- what scenes use -----------------------------------------------------------------------------------------
constant float ATMOS_ALT = 0.25;   // the camera's altitude for the sky view (km): a valley a little above the sea

// the graded physical sky for direction d (y up), not counting the sun's disc
inline float3 atmos_raw(float3 d, constant AtmosS& A, texture2d<float> SV) {
  float r = ATM_RG + ATMOS_ALT;
  float3 S = A.sun.xyz;
  float2 dh = d.xz, sh = S.xz;
  float ld = length(dh), ls = length(sh);
  float lvc = (ld > 1e-5 && ls > 1e-5) ? dot(dh / ld, sh / ls) : 1.0;
  return SV.sample(linClamp, atm_skyUV(r, d.y, lvc)).rgb;
}
inline float3 atmos_grade(float3 L, constant AtmosS& A) {
  L *= A.k.x;
  float l = dot(L, float3(0.2126, 0.7152, 0.0722));
  L = mix(L, float3(l), A.k.y);
  return L * A.tint.rgb;
}
inline float3 atmos_sky(float3 d, constant AtmosS& A, texture2d<float> SV) {
  return atmos_grade(atmos_raw(d, A, SV), A);
}
// the sun's disc and its tight aureole, already graded (0 if the sun is below the horizon of d)
inline float3 atmos_sun(float3 d, constant AtmosS& A, float px, float size) {
  float c = dot(d, A.sun.xyz);
  float ang = acos(clamp(c, -1.0, 1.0));
  float R = 0.0047 * size;
  float w = max(px * 1.2, R * 0.08);
  float disc = 1.0 - sstep(R - w, R + w, ang);
  float limb = disc > 0.0 ? 0.6 + 0.4 * sqrt(saturate(1.0 - pow(ang / R, 2.0))) : 0.0;
  float3 L = A.sunT.rgb * (disc * limb * A.sunT.w);
  return atmos_grade(L, A) * sstep(-0.01, 0.004, d.y);
}
// The colour the distance takes along d: the sky just above the horizon in that bearing (warm toward a low sun,
// blue away from it). Haze for something `dist` metres away mixes toward it by the atmosphere's own extinction.
inline float3 atmos_horizon(float3 d, constant AtmosS& A, texture2d<float> SV) {
  float3 h = normalize(float3(d.x, 0.035, d.z));
  return atmos_sky(h, A, SV);
}
inline float3 atmos_haze(float3 col, float3 d, float dist, constant AtmosS& A, texture2d<float> SV) {
  float km = dist * 0.001 * A.k.z;
  float3 ext = ATM_RAY_S + ATM_MIE_E * A.tint.w;
  float3 T = exp(-ext * km);
  return col * T + atmos_horizon(d, A, SV) * (1.0 - T);
}
