// The cloud a trip goes through (Trips.swift): a layer of it, a few hundred metres thick, that we rise or fall through. It is
// marched at a sixth of the picture's size, through the camera of the place that is being drawn, and laid over that place:
// everything behind the mascot lies behind the cloud, and only what floats between him and us lies in front of him.

struct TripU {
  float4 right, up, fwd;     // the view; w of right and up: the tangents of the half angles; w of fwd: time (s)
  float4 eye;                // where we are in the cloud's own metres (y: above its base); w how closed it is, 0…1
  float4 layer;              // x how high it stands (m), y how far away the mascot is (m), z how much the daylight hides what is beyond, w night
  float4 light;              // toward the sun or the moon
  float4 sun, top, low;      // its light (w: how far the place behind the cloud has gone under in it); the light from the sky above, and from below
  float4 zenith, horizon;    // the light of the air behind it all, once we are out on top
};
constexpr sampler tripS(filter::linear, mip_filter::none, address::repeat);

inline float3 trip_ray(float2 ndc, constant TripU& U) {
  return normalize(U.fwd.xyz + U.right.xyz * (ndc.x * U.right.w) + U.up.xyz * (ndc.y * U.up.w));
}
// how much of a cloud there may be at this height; c: the lie of it round here
inline float trip_body(float h, float3 c) { return sstep(-0.06, 0.26, h + (c.b - 0.5) * 0.30) * sstep(1.10, 0.62, h + (c.r - 0.55) * 0.95); }
inline float3 trip_bent(float3 P, float3 c) { return P + (c.brg - 0.5) * float3(150.0, 60.0, 150.0); }
// 0 clear … 1 full cloud. near: how much of the finest wisps can be told apart from here
inline float trip_cloud(float3 P, constant TripU& U, texture3d<float> N, float near, thread float3& c) {
  float h = P.y / U.layer.x;
  if (h < -0.12 || h > 1.12) return 0.0;
  c = N.sample(tripS, P / 1300.0 + 0.21).rgb;
  float3 q = trip_bent(P, c);
  float b = N.sample(tripS, q / 560.0).r, body = trip_body(h, c);
  float d = saturate((b - mix(1.02, 0.24, U.eye.w * body)) / 0.40);
  if (d <= 0.0) return 0.0;
  float w = N.sample(tripS, q / 190.0 + 0.4).g;
  if (near > 0.0) w = mix(w, w * 0.58 + N.sample(tripS, (q + (w - 0.5) * 30.0) / 61.0 + 0.7).g * 0.42, near);
  float e = w * 0.60 * (1.0 - 0.60 * d);
  d = saturate((d - e) / (1.0 - e));
  // (inside it is not an even fog: there are thick places and thin ones, and we look from one into the next)
  return d * sqrt(d) * mix(1.0, 0.10 + 1.9 * sstep(0.30, 0.74, w) * sstep(0.30, 0.62, c.r * 0.5 + b * 0.5), 0.86);
}

// the same without its wisps, close to a place whose lie is known: enough for its shade
inline float trip_shade(float3 P, float3 c, constant TripU& U, texture3d<float> N) {
  float d = saturate((N.sample(tripS, trip_bent(P, c) / 560.0).r - mix(1.02, 0.24, U.eye.w * trip_body(P.y / U.layer.x, c))) / 0.40);
  return d * d * (0.55 + 0.35 * d);
}

struct TripTwo { float4 all [[color(0)]]; float4 near [[color(1)]]; };
fragment TripTwo trip_march_fs(FSOut in [[stage_in]], constant TripU& U [[buffer(0)]], texture3d<float> N [[texture(0)]]) {
  float3 ro = U.eye.xyz, rd = trip_ray(in.ndc, U), L = U.light.xyz;
  float H = U.layer.x, far = 1500.0;
  TripTwo o;
  o.all = float4(0.0, 0.0, 0.0, 1.0); o.near = o.all;
  float t0 = 1.5, t1 = far, lo = -0.12 * H, hi = 1.12 * H;
  if (ro.y < lo) { if (rd.y <= 0.01) return o; t0 = max(t0, (lo - ro.y) / rd.y); t1 = min(t1, (hi - ro.y) / rd.y); }
  else if (ro.y > hi) { if (rd.y >= -0.01) return o; t0 = max(t0, (hi - ro.y) / rd.y); t1 = min(t1, (lo - ro.y) / rd.y); }
  else t1 = min(t1, (rd.y > 0.0 ? hi - ro.y : ro.y - lo) / max(abs(rd.y), 1e-4));
  if (t0 >= t1) return o;
  int2 p = int2(in.pos.xy);
  int x = p.x & 3, y = p.y & 3, a = x ^ y;
  float jit = (float(((a & 1) << 3) | ((y & 1) << 2) | (a & 2) | ((y & 2) >> 1)) + 0.5) / 16.0;      // (sixteen depths that even out when it is read back)
  float toward = 0.5 + 0.5 * dot(rd, L), ph = 0.72 + 0.75 * pow(toward, 5.0);
  float T = 1.0, t = t0;
  float3 acc = float3(0.0);
  bool past = false;
  float shade = -1.0;
  for (int i = 0; i < 48 && t < t1; i++) {
    float dt = min(clamp(t * 0.15, 3.0, 44.0), t1 - t + 0.5), tt = t + dt * jit;
    if (!past && t > U.layer.y) { o.near = float4(acc, T); past = true; }
    float3 P = ro + rd * tt;
    float3 c = float3(0.5);
    float d = trip_cloud(P, U, N, sstep(170.0, 50.0, tt), c) * sstep(far, far * 0.55, tt) * sstep(3.0, 34.0, tt);      // (what brushes past the lens would only flicker)
    if (d > 0.004) {
      // how much cloud lies toward the light: what is close by, and all that is still above
      if (T > 0.10 || shade < 0.0) shade = trip_shade(P + L * 16.0, c, U, N) * 28.0 + trip_shade(P + L * 50.0, c, U, N) * 50.0;
      float s = shade;
      float above = max(H - P.y, 0.0) / max(L.y, 0.30) * 0.42 * U.eye.w;
      float x1 = s * 0.040 + above * 0.0240;                              // (dark at its base, blazing on top: never a white wall)
      float E = 0.62 * exp(-x1) + 0.38 * exp(-x1 * 0.26);
      float h = saturate(P.y / H);
      E *= 0.45 + 0.95 * saturate(d * 1.5);                             // (we look from thin places into thick ones)
      float3 li = U.sun.rgb * (E * ph) + mix(U.low.rgb, U.top.rgb, h * h * (3.0 - 2.0 * h)) * (0.55 + 0.45 * exp(-s * 0.035));
      float sT = exp(-d * dt * 0.030);
      acc += li * (T * (1.0 - sT));
      T *= sT;
      if (T < 0.02) { acc /= 1.0 - T; T = 0.0; break; }
    }
    t += dt;
  }
  o.all = float4(acc, T);
  if (!past) o.near = o.all;
  return o;
}

// The sixteen depths of `jit` evened out: the middle of four by four of them, so nothing of their pattern is left. (That middle lies
// half a pixel further right and down, which trip_read takes back.)
fragment TripTwo trip_even_fs(FSOut in [[stage_in]], texture2d<float> all [[texture(0)]], texture2d<float> near [[texture(1)]]) {
  float2 d = 1.0 / float2(all.get_width(), all.get_height()), uv = in.pos.xy * d;
  TripTwo o;
  o.all = float4(0.0); o.near = float4(0.0);
  for (int i = 0; i < 4; i++) {
    float2 q = uv + d * float2((i & 1) == 0 ? -0.5 : 1.5, i < 2 ? -0.5 : 1.5);
    o.all += 0.25 * all.sample(linClamp, q); o.near += 0.25 * near.sample(linClamp, q);
  }
  return o;
}
inline float4 trip_read(texture2d<float> t, float2 ndc) {
  return vc_read(t, ndc * float2(0.5, -0.5) + 0.5 - 0.5 / float2(t.get_width(), t.get_height()));
}
struct TripOut { float4 pos [[position]]; float2 ndc; };
vertex TripOut trip_vs(uint vid [[vertex_id]], constant float& z [[buffer(0)]]) {
  TripOut o;
  o.ndc = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
  o.pos = float4(o.ndc, z, 1.0);
  return o;
}
// (what is there is kept by the share in the last number, and this light is added to it)
fragment float4 trip_all_fs(TripOut in [[stage_in]], constant TripU& U [[buffer(0)]], texture2d<float> all [[texture(0)]]) {
  float4 c = trip_read(all, in.ndc);
  c.a *= mix(1.0, c.a, 0.7);                    // (a closed cloud: the lights of a town beyond it are far brighter than it is)
  // before the next place comes in, this one is lost for good: more cloud behind the thin places
  c.rgb += c.a * U.sun.w * (U.sun.rgb * 0.30 + (U.top.rgb + U.low.rgb) * 0.40);
  c.a *= 1.0 - U.sun.w;
  if (U.layer.z <= 0.0) return c;
  float3 rd = trip_ray(in.ndc, U);
  float3 air = mix(U.horizon.rgb, U.zenith.rgb, 1.0 - exp(-max(rd.y + 0.06, 0.0) * 4.2)) * U.layer.z;
  return float4(c.rgb + c.a * air, c.a * (1.0 - 0.94 * U.layer.z));
}
fragment float4 trip_near_fs(TripOut in [[stage_in]], texture2d<float> near [[texture(0)]]) {
  return trip_read(near, in.ndc);
}
