// Claude Journey — shared shader code. Files in this folder are concatenated in name order.
#include <metal_stdlib>
using namespace metal;

struct Cam {
  float4x4 viewProj;
  float4x4 invViewProj;
  float4 camPos;    // xyz eye, w time (s)
  float4 viewport;  // x w px, y h px, z projY = 1/tan(fov/2), w radians per pixel
  float4 sunDir;    // xyz toward key light, w night amount 0..1
  float4 sunCol;    // rgb radiance
  float4 p0, p1, p2, p3;  // scene specific
};

struct Rig {   // lights for lit objects (mascot, rocks)
  float4 keyDir, keyCol, rimDir, rimCol, ambTop, ambBot, fog;
};

constexpr sampler linClamp(filter::linear, address::clamp_to_edge);
constexpr sampler linWrap(filter::linear, address::repeat);

inline float sstep(float e0, float e1, float x) {
  float t = saturate((x - e0) / (e1 - e0));
  return t * t * (3.0 - 2.0 * t);
}
inline uint hmix(uint h) {
  h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16; return h;
}
inline float hash2i(int2 i) {
  uint h = hmix(uint(i.x) * 0x8da6b343u + 0x68e31da4u);
  h = hmix(h ^ (uint(i.y) * 0xd8163841u));
  return float(h) * (1.0 / 4294967296.0);
}
inline float hash3i(int3 i, uint salt) {
  uint h = hmix(uint(i.x) * 0x8da6b343u ^ salt);
  h = hmix(h ^ (uint(i.y) * 0xd8163841u));
  h = hmix(h ^ (uint(i.z) * 0xcb1ab31fu));
  return float(h) * (1.0 / 4294967296.0);
}
inline float vnoise(float2 p) {
  float2 i = floor(p);
  float2 f = p - i;
  float2 u = f * f * (3.0 - 2.0 * f);
  int2 ii = int2(i);
  float a = hash2i(ii), b = hash2i(ii + int2(1, 0)), c = hash2i(ii + int2(0, 1)), d = hash2i(ii + int2(1, 1));
  return a + (b - a) * u.x + (c - a) * u.y + (a - b - c + d) * u.x * u.y;
}
inline float vnoise3(float3 p) {
  float3 i = floor(p);
  float3 f = p - i;
  float3 u = f * f * (3.0 - 2.0 * f);
  int3 c = int3(i);
  float n000 = hash3i(c, 1u), n100 = hash3i(c + int3(1, 0, 0), 1u);
  float n010 = hash3i(c + int3(0, 1, 0), 1u), n110 = hash3i(c + int3(1, 1, 0), 1u);
  float n001 = hash3i(c + int3(0, 0, 1), 1u), n101 = hash3i(c + int3(1, 0, 1), 1u);
  float n011 = hash3i(c + int3(0, 1, 1), 1u), n111 = hash3i(c + int3(1, 1, 1), 1u);
  return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
             mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}
inline float fbmN(float2 p, int oct) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { s += a * vnoise(p); n += a; p = p * 2.03 + 17.1; a *= 0.5; }
  return s / n;
}
inline float fbm3(float3 p, int oct) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { s += a * vnoise3(p); n += a; p = p * 2.02 + float3(11.3, 7.1, 3.7); a *= 0.5; }
  return s / n;
}

// Fullscreen triangle placed on the far plane: with a depth test of lessEqual against a depth
// buffer cleared to 1, it only shades pixels nothing else covered (sky / space background).
struct FSOut { float4 pos [[position]]; float2 ndc; };
vertex FSOut fsq_vs(uint vid [[vertex_id]]) {
  float2 p = float2(float((vid << 1) & 2), float(vid & 2));
  FSOut o;
  o.ndc = p * 2.0 - 1.0;
  o.pos = float4(o.ndc, 1.0, 1.0);
  return o;
}
inline float2 ndcToUV(float2 ndc) { return float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5); }
inline float3 viewRay(float2 ndc, constant Cam& C) {
  float4 a = C.invViewProj * float4(ndc, 1.0, 1.0);
  return normalize(a.xyz / a.w - C.camPos.xyz);
}

// Point-like stars on the sphere. One candidate star per 3D cell; size is about one pixel.
inline float3 starField(float3 d, float scale, float t, float density, float bright, float pxA) {
  float3 p = d * scale;
  float3 c = floor(p);
  int3 ci = int3(c);
  float h = hash3i(ci, 17u);
  if (h > density) return float3(0.0);
  float3 o = c + 0.2 + 0.6 * float3(hash3i(ci, 3u), hash3i(ci, 5u), hash3i(ci, 7u));
  float3 v = o - p;
  v -= d * dot(v, d);
  float dist = length(v);
  float sz = max(pxA * scale * 0.85, 0.015);
  float m = hash3i(ci, 11u);
  float b = pow(m, 9.0) * bright + 0.0018;
  float tw = 0.78 + 0.22 * sin(t * (1.1 + 3.0 * m) + h * 60.0);
  float core = exp(-dist * dist / (sz * sz));
  float3 tint = mix(float3(0.70, 0.80, 1.0), float3(1.0, 0.80, 0.60), hash3i(ci, 13u));
  return tint * b * core * tw;
}

// Lit felt / stone helper: soft wrap diffuse + hemisphere ambient + rim.
inline float3 litSurface(float3 albedo, float3 N, float3 Ng, float3 V, constant Rig& R, float ao, float wrapK) {
  float ndl = dot(N, R.keyDir.xyz);
  float wrap = saturate((ndl + wrapK) / (1.0 + wrapK));
  float3 diff = albedo * R.keyCol.rgb * wrap * wrap;
  float3 amb = albedo * mix(R.ambBot.rgb, R.ambTop.rgb, N.y * 0.5 + 0.5);
  float nv = saturate(dot(Ng, V));
  float rimK = pow(1.0 - nv, 2.4) * saturate(dot(Ng, R.rimDir.xyz) * 0.75 + 0.4);
  float3 rim = R.rimCol.rgb * rimK * (albedo * 1.3 + 0.08);
  return (diff + amb) * ao + rim * sqrt(ao);
}
inline float3 applyFog(float3 col, float3 wpos, constant Cam& C, constant Rig& R) {
  float dist = distance(C.camPos.xyz, wpos);
  return mix(col, R.fog.rgb, 1.0 - exp(-dist * R.fog.w));
}

// Soft caustic net on surfaces under water (the Deep, the koi pond).
inline float deep_caustic(float2 xz, float t) {
  float2 cq = xz * 0.8 + float2(t * 0.05, -t * 0.03);
  float cn = 1.0 - abs(vnoise(cq) * 2.0 - 1.0);
  float cn2 = 1.0 - abs(vnoise(cq * 1.9 + 7.0) * 2.0 - 1.0);
  return pow(cn * cn2, 4.0);
}
