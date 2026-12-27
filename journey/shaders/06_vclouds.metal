// Volumetric clouds: a layer of cumulus marched through at a quarter of the screen's resolution (VClouds.swift),
// shaped by a tileable 3D noise baked once (low-frequency billows in r, fine wisps in g), lit by the sun or the
// moon with the light scattered on through them (a forward-scattering phase, light marched toward the sun, a
// "powder" darkening at the thin edges facing away), and faded into the sky's haze with distance.
// The pass gives amounts, not colours, so each place colours them with its own palette (painted or physical):
//   r = sunlight scattered toward the eye, g = sky light, b = how much is lost in the haze, a = what shows through.
//   sky = sky * a + sunColour * r + skyColour * g + horizon * b
// Each frame is blended with the last (reprojected; clouds are far enough to treat as at infinity) so the
// quarter-resolution march converges smooth instead of shimmering.

struct VCloudU {
  float4x4 invViewProj;
  float4x4 prevViewProj;
  float4 camPos;      // xyz eye (m), w time (s)
  float4 sunDir;      // xyz toward the light
  float4 sunCol;      // rgb light colour, w density
  float4 ambTop;      // rgb sky light from above, w coverage 0…1
  float4 ambBot;      // rgb light from below (the ground, a sea of cloud), w cloud base (m)
  float4 haze;        // x seconds since the last frame (the wind's drift), w haze distance (m)
  float4 wind;        // xy drift direction, z speed (m/s), w cloud top (m)
  float4 view;        // x, y target size (px); z silver lining strength; w horizon fade start (sin of elevation)
  float4 frame;       // x frame number, y history weight (0 = start afresh), z march length cap (m), w 1 = march a
                      // quarter of the pixels each frame (in turn), the rest carried from the last frame
};

// ---- the baked noise (one 128^3 volume, tiling in every direction)
inline float vc_hash(int3 c, int period, uint salt) {
  c = ((c % period) + period) % period;
  return hash3i(c, salt);
}
inline float vc_value(float3 p, int period, uint salt) {
  float3 i = floor(p), f = p - i;
  float3 u = f * f * (3.0 - 2.0 * f);
  int3 c = int3(i);
  float a = vc_hash(c, period, salt), b = vc_hash(c + int3(1, 0, 0), period, salt);
  float cc = vc_hash(c + int3(0, 1, 0), period, salt), d = vc_hash(c + int3(1, 1, 0), period, salt);
  float e = vc_hash(c + int3(0, 0, 1), period, salt), f2 = vc_hash(c + int3(1, 0, 1), period, salt);
  float g = vc_hash(c + int3(0, 1, 1), period, salt), h = vc_hash(c + int3(1, 1, 1), period, salt);
  return mix(mix(mix(a, b, u.x), mix(cc, d, u.x), u.y), mix(mix(e, f2, u.x), mix(g, h, u.x), u.y), u.z);
}
// distance to the nearest of one jittered point per cell (cells repeat every `period`)
inline float vc_worley(float3 p, int period, uint salt) {
  float3 i = floor(p), f = p - i;
  float best = 1.0;
  for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int3 o = int3(x, y, z);
    int3 c = int3(i) + o;
    float3 pt = float3(o) + float3(vc_hash(c, period, salt), vc_hash(c, period, salt + 7u), vc_hash(c, period, salt + 13u));
    best = min(best, length(pt - f));
  }
  return saturate(best);
}

/// The cloud texture read back smoothly at full resolution: a cubic B-spline from four bilinear taps, so the
/// small texture's pixels never show as blocks.
inline float4 vc_read(texture2d<float> VC, float2 uv) {
  float2 sz = float2(VC.get_width(), VC.get_height());
  float2 p = uv * sz - 0.5, f = fract(p), i = p - f;
  float2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
  float2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
  float2 w2 = (1.0 + 3.0 * f + 3.0 * f * f - 3.0 * f * f * f) / 6.0;
  float2 w3 = f * f * f / 6.0;
  float2 g0 = w0 + w1, g1 = w2 + w3;
  float2 h0 = (i - 1.0 + w1 / g0 + 0.5) / sz, h1 = (i + 1.0 + w3 / g1 + 0.5) / sz;
  return g0.y * (g0.x * VC.sample(linClamp, float2(h0.x, h0.y)) + g1.x * VC.sample(linClamp, float2(h1.x, h0.y)))
       + g1.y * (g0.x * VC.sample(linClamp, float2(h0.x, h1.y)) + g1.x * VC.sample(linClamp, float2(h1.x, h1.y)));
}

kernel void vcloud_noise(texture3d<float, access::write> T [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
  const float N = 128.0;
  float3 p = (float3(gid) + 0.5) / N;
  // billows: value fbm made lumpy by inverted Worley (rounded heaps rather than smoke)
  float fb = vc_value(p * 4.0, 4, 1u) * 0.5 + vc_value(p * 8.0, 8, 2u) * 0.3 + vc_value(p * 16.0, 16, 3u) * 0.2;
  float w1 = 1.0 - vc_worley(p * 4.0, 4, 11u), w2 = 1.0 - vc_worley(p * 8.0, 8, 17u);
  float wb = w1 * 0.65 + w2 * 0.35;
  float billow = saturate(fb * 0.55 + wb * 0.6 - 0.15);
  // wisps for the edges
  float d1 = 1.0 - vc_worley(p * 12.0, 12, 23u), d2 = 1.0 - vc_worley(p * 24.0, 24, 29u), d3 = vc_value(p * 32.0, 32, 31u);
  float wisp = d1 * 0.55 + d2 * 0.3 + d3 * 0.15;
  // a smooth broad field for where clouds gather (coverage)
  float weather = vc_value(p * 2.0, 2, 41u) * 0.6 + vc_value(p * 4.0, 4, 43u) * 0.3 + vc_value(p * 8.0, 8, 47u) * 0.1;
  T.write(float4(billow, wisp, weather, 1.0), gid);
}

constexpr sampler vcS(filter::linear, mip_filter::none, address::repeat);

inline float vc_density(float3 P, constant VCloudU& U, texture3d<float> N, bool detail) {
  float base = U.ambBot.w, top = U.wind.w;
  float h = (P.y - base) / (top - base);
  if (h <= 0.0 || h >= 1.0) return 0.0;
  float3 q = P;
  q.xz += U.wind.xy * U.wind.z * U.camPos.w;
  float weather = N.sample(vcS, float3(q.x / 30000.0, q.z / 30000.0, 0.37)).b;
  float cov = U.ambTop.w;
  float c = 0.703 - 0.42 * cov;                              // the weather field sits around 0.5
  float local = sstep(c - 0.055, c + 0.135, weather);
  if (local <= 0.0) return 0.0;
  // cumulus: a flat base, swelling, a rounded top (taller where the weather is thick)
  float topH = 0.45 + 0.55 * local;
  float hg = sstep(0.0, 0.14, h) * (1.0 - sstep(topH * 0.45, topH, h));
  q.y += U.camPos.w * 1.5;                                  // slowly boiling
  float b = N.sample(vcS, q * float3(1.0 / 3700.0, 1.0 / 2650.0, 1.0 / 3700.0)).r;
  float d = saturate((b - (1.0 - local * hg)) / max(local * hg, 0.05));
  if (detail && d > 0.0) {
    // frayed by the wind: broad wisps, then fine ones, curled and drawn out sideways; most where the cloud is thin
    float w = N.sample(vcS, q * (1.0 / 1100.0) + float3(0.3, 0.1, 0.7)).g;
    float3 c = q + float3(260.0, 90.0, 200.0) * (w - 0.5);
    w = w * 0.55 + N.sample(vcS, c * float3(1.0 / 420.0, 1.0 / 300.0, 1.0 / 420.0)).g * 0.45;
    float e = w * 0.47 * (1.0 - 0.55 * d);
    d = saturate((d - e) / (1.0 - e));
  }
  // vapour, not a solid: it thins out toward its edges instead of ending there
  d = pow(d, 1.3);
  return d * U.sunCol.w;
}

inline float vc_hg(float c, float g) {
  float g2 = g * g;
  return (1.0 - g2) / (12.566 * pow(max(1.0 + g2 - 2.0 * g * c, 1e-3), 1.5));
}

inline float4 vc_march(float3 ro, float3 rd, float2 px, constant VCloudU& U, texture3d<float> N) {
  if (rd.y < 0.004) return float4(0.0, 0.0, 0.0, 1.0);
  float base = U.ambBot.w, top = U.wind.w;
  float t0 = max((base - ro.y) / rd.y, 0.0), t1 = (top - ro.y) / rd.y;
  const float FAR = 70000.0;
  if (t0 > FAR) return float4(0.0, 0.0, 0.0, 1.0);
  t1 = min(min(t1, FAR), t0 + U.frame.z);
  const int NS = 32;
  float len = t1 - t0;
  float dt = len / float(NS);
  // an ordered 4x4 pattern, moved on each frame, so the history blend averages the steps out
  int2 ip = int2(px) & 3;
  const float bayer[16] = {0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5};
  float jit = fract((bayer[ip.y * 4 + ip.x] + 0.5) / 16.0 + U.frame.x * 0.6180339);
  float3 L = U.sunDir.xyz;
  float cosT = dot(rd, L);
  float phase = mix(vc_hg(cosT, 0.62), vc_hg(cosT, -0.15), 0.35) * 12.566;   // 1 = isotropic
  float silver = 1.0 + U.view.z * pow(saturate(cosT), 8.0);
  const float SIG = 0.0105;            // extinction per metre at density 1, toward the eye
  const float SIGL = 0.021;           // and toward the sun
  float sunA = 0.0, skyA = 0.0;
  float T = 1.0;
  float dSum = 0.0, wSum = 0.0;
  for (int i = 0; i < NS; i++) {
    float t = t0 + (float(i) + jit) * dt;
    float3 P = ro + rd * t;
    float d = vc_density(P, U, N, T > 0.25);
    if (d <= 0.001) continue;
    // light: a few growing steps toward the sun through the cloud above this point
    float od = 0.0;
    float sl = 90.0;
    float3 Q = P;
    for (int j = 0; j < 3; j++) {
      Q += L * sl;
      od += vc_density(Q, U, N, false) * sl;
      sl *= 2.6;
    }
    // light that has scattered many times inside the cloud keeps going much further (a second, softer octave)
    float Tl = exp(-SIGL * od * 0.6) + 0.45 * exp(-SIGL * od * 0.12);
    float powder = 1.0 - exp(-8.4 * d);
    float hgt = saturate((P.y - base) / (top - base));
    float amb = mix(0.45, 1.0, sstep(0.0, 1.0, hgt)) * mix(0.6, 1.0, exp(-od * SIGL * 0.08));
    float sun = Tl * mix(phase * silver, 1.0, 0.25) * mix(1.0, powder, 0.2);
    float sT = exp(-SIG * d * dt);
    sunA += T * sun * (1.0 - sT);
    skyA += T * amb * (1.0 - sT);
    float wgt = T * (1.0 - sT);
    dSum += t * wgt; wSum += wgt;
    T *= sT;
    if (T < 0.01) break;
  }
  // far clouds melt into the haze, and toward the horizon
  // far clouds thin away into the sky itself (rather than into a haze colour that would never quite match it),
  // so the horizon stays open instead of closing into a wall
  float dist = wSum > 0.0 ? dSum / wSum : t0;
  float fade = exp(-dist / U.haze.w) * sstep(0.0, U.view.w, rd.y) * (1.0 - sstep(35000.0, 60000.0, dist));
  float a = (1.0 - T) * fade;
  return float4(sunA * fade, skyA * fade, 0.0, 1.0 - a);
}

fragment float4 vcloud_fs(FSOut in [[stage_in]], constant VCloudU& U [[buffer(0)]], texture3d<float> N [[texture(0)]],
                          texture2d<float> prev [[texture(1)]]) {
  float4 w = U.invViewProj * float4(in.ndc, 1.0, 1.0);
  float3 ro = U.camPos.xyz;
  float3 rd = normalize(w.xyz / w.a - ro);
  bool fresh = U.frame.y <= 0.0;
  float4 old = float4(0.0);
  bool have = false;
  if (!fresh) {
    // where this bit of cloud was last frame: at the cloud layer along this ray, a wind's drift back
    // (the pixels not marched this frame then move with the wind too, not in steps of four frames)
    float tc = (U.ambBot.w - ro.y) / rd.y;
    if (!(tc > 0.0)) tc = 5000.0;
    float3 pw = ro + rd * clamp(tc, 500.0, 30000.0);
    pw.xz += U.wind.xy * U.wind.z * U.haze.x;
    float4 pc = U.prevViewProj * float4(pw, 1.0);
    if (pc.w > 0.0) {
      float2 puv = ndcToUV(pc.xy / pc.w);
      if (all(puv >= 0.0) && all(puv <= 1.0)) { old = prev.sample(linClamp, puv); have = true; }
    }
  }
  // a quarter of the pixels each frame, in turn; the others keep what they had
  int2 ip = int2(in.pos.xy) & 1;
  int turn = int(U.frame.x) & 3;
  bool mine = (ip.x + ip.y * 2) == turn;
  if (have && U.frame.w > 0.5 && !mine) return old;
  float4 now = vc_march(ro, rd, in.pos.xy, U, N);
  if (!have) return now;
  return mix(now, old, U.frame.w > 0.5 ? U.frame.y * 0.7 : U.frame.y);
}
