// Aurora Lake: polar night on a still northern lake. What its shaders share; then
//   71 the northern lights, drawn before the scene into a picture a little wider than the view (sky and lake read it)
//   72 the land: hills, forest, shore and cabin, painted once around the horizon and lit live
//   73 the boat    74 the finished scene: sky, lake, mist, moon, stars, shooting stars

struct aurora_U {        // the same as AuroraU in Aurora.swift
  float4x4 sky;          // a direction -> its place in the picture of the lights (clip space)
  float4 light;          // rgb how the lights shine on things, w their strength
  float4 tone;           // x brightness of everything, y of the lights beside it (arriving), z how far the corona has opened, w fireworks (New Year)
  float4 moon;           // xyz where it stands, w how much of it there is to see (0 none)
  float4 moonSun;        // xyz from the moon to the sun, w its radius (radians)
  float4 moonLight;      // rgb on things that face it
  float4 boat;           // xyz, w how it is turned
  float4 lamp;           // xyz, w strength
  float4 sit;            // xy where Claude sits (x, z), z which way he faces, w how much of him is there
  float4 drift;          // the ripples' offsets (0…1): two layers
  float4 air;            // xy offsets of the mist, z density, w the smoke's
  float4 smoke;          // xy bearing and height of the chimney, zw of the cabin's window
};

constant float AURORA_WIDE = 2.0;                               // the painted land reaches this far to either side (radians)
constant float2 AURORA_TALL = float2(-0.022, 0.200);            // and from here to here in height (the water 40 m away … above the tallest trees)

constexpr sampler auroraTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
constexpr sampler auroraRound(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler auroraSoft(filter::linear, mip_filter::linear, address::clamp_to_edge);

inline float aurora_sq(float x) { return x * x; }
inline float2 aurora_landUV(float az, float el) {
  return float2(az / (2.0 * AURORA_WIDE) + 0.5, 1.0 - (el - AURORA_TALL.x) / (AURORA_TALL.y - AURORA_TALL.x));
}
inline float2 aurora_lightsUV(float3 d, constant aurora_U& U) {
  float4 c = U.sky * float4(d, 0.0);
  return c.w < 0.05 ? float2(-9.0) : float2(c.x, -c.y) / c.w * 0.5 + 0.5;
}

// Noise that repeats after `n` cells.
inline float aurora_tnoise(float2 p, int2 n, int salt) {
  float2 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f);
  int2 a = int2(i), s = int2(salt * 131, salt * 57);
  int2 b = (a + 1) % n; a = a % n;
  return mix(mix(hash2i(a + s), hash2i(int2(b.x, a.y) + s), u.x), mix(hash2i(int2(a.x, b.y) + s), hash2i(b + s), u.x), u.y);
}

// ------------------------------------------------------------------ small textures painted once
// Along the curtains: r fine rays, g broader ones, b slow swells of brightness, a even slower
fragment float4 aurora_rays_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float r = 0.0;
  { // rays are bundles of thin streaks, some sharp, some soft
    float a = aurora_tnoise(uv * float2(700.0, 8.0), int2(700, 8), 1), b = aurora_tnoise(uv * float2(330.0, 8.0), int2(330, 8), 2);
    float c = aurora_tnoise(uv * float2(150.0, 6.0), int2(150, 6), 3);
    r = pow(a, 1.6) * 0.45 + pow(b, 1.8) * 0.5 + c * 0.25;
  }
  float g = pow(0.62 * aurora_tnoise(uv * float2(90.0, 6.0), int2(90, 6), 4) + 0.38 * aurora_tnoise(uv * float2(190.0, 6.0), int2(190, 6), 5), 1.5) * 1.35;
  float b = 0.65 * aurora_tnoise(uv * float2(26.0, 5.0), int2(26, 5), 6) + 0.35 * aurora_tnoise(uv * float2(55.0, 5.0), int2(55, 5), 7);
  float a = 0.7 * aurora_tnoise(uv * float2(9.0, 4.0), int2(9, 4), 8) + 0.3 * aurora_tnoise(uv * float2(19.0, 4.0), int2(19, 4), 9);
  return saturate(float4(r, g, b, a));
}
// The faint ripples of still water, repeating: xy the slope, z the height
fragment float4 aurora_ripple_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float3 s = float3(0.0);
  float n = 0.0;
  for (int i = 0; i < 56; i++) {
    float k = 2.0 + 26.0 * pow(float(i) / 56.0, 1.6), a = hash2i(int2(i, 5)) * 6.2831853;
    int2 w = int2(round(float2(cos(a), sin(a) * 0.8) * k));
    if (all(w == 0)) continue;
    float amp = pow(length(float2(w)), -1.25), ph = 6.2831853 * (dot(float2(w), uv) + hash2i(int2(i, 9)));
    s.xy += float2(w) * (cos(ph) * amp);
    s.z += sin(ph) * amp;
    n += dot(float2(w), float2(w)) * amp * amp * 0.25;
  }
  return float4(s.xy / sqrt(n), s.z, 1.0);       // slopes of about 1, scaled where they are used
}
// Vapour: r big soft shapes, g finer ones, both repeating
fragment float4 aurora_vapour_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 o = float2(0.0);
  float a = 0.5;
  int n = 4;
  for (int i = 0; i < 6; i++) {
    o += a * float2(aurora_tnoise(uv * float(n), int2(n), 20 + i), aurora_tnoise(uv * float(n * 3), int2(n * 3), 40 + i));
    n *= 2; a *= 0.5;
  }
  return float4(o, 0.0, 1.0);
}
