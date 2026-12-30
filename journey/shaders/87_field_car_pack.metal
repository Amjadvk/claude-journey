// The old car's pictures, packed small (FieldCarArt.swift): four by four texels in 8 bytes (BC1 a colour, BC4 a value) or 16 (BC5 two values).
inline float3 fcar_toLinear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c < 0.04045); }
inline float3 fcar_toCode(float3 c) { return select(1.055 * pow(max(c, 1e-6), 1.0 / 2.4) - 0.055, c * 12.92, c < 0.0031308); }
/// The next smaller copy of a picture (kind 0: colours are mixed as light).
kernel void fcar_half_cs(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], constant uint& kind [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  float4 s = 0.0; for (uint k = 0; k < 4; k++) { float4 c = from.read(id * 2 + uint2(k & 1, k >> 1)); if (kind == 0) c.rgb = fcar_toLinear(c.rgb); s += c * 0.25; }
  if (kind == 0) s.rgb = fcar_toCode(s.rgb); to.write(s, id);
}
/// One value in 4 x 4 texels: two ends and seven steps between them.
inline uint2 fcar_bc4(thread const float* v) {
  float a = v[0], b = v[0]; for (int i = 1; i < 16; i++) { a = max(a, v[i]); b = min(b, v[i]); }
  uint hi = uint(saturate(a) * 255.0 + 0.5), lo = uint(saturate(b) * 255.0 + 0.5); if (hi == lo) return uint2(hi | lo << 8, 0);
  float top = float(hi) / 255.0, d = 7.0 / max(top - float(lo) / 255.0, 1e-4); uint2 bits = uint2(0);
  for (uint i = 0; i < 16; i++) {
    uint s = uint(clamp((top - v[i]) * d + 0.5, 0.0, 7.0)), c = s == 0 ? 0 : s == 7 ? 1 : s + 1, at = 16 + i * 3;
    if (at < 32) { bits.x |= c << at; if (at > 29) bits.y |= c >> (32 - at); } else bits.y |= c << (at - 32);
  }
  return uint2(hi | lo << 8 | bits.x, bits.y);
}
inline uint fcar_565(float3 c) { uint3 q = uint3(saturate(c) * float3(31.0, 63.0, 31.0) + 0.5); return q.x << 11 | q.y << 5 | q.z; }
inline float3 fcar_from565(uint c) { return float3(float(c >> 11), float(c >> 5 & 63), float(c & 31)) / float3(31.0, 63.0, 31.0); }
/// A colour in 4 x 4 texels: a line through them, its two ends and two steps between.
inline uint2 fcar_bc1(thread const float3* v) {
  float3 m = 0.0; for (int i = 0; i < 16; i++) m += v[i] / 16.0;
  float3 xx = 0.0, xy = 0.0; for (int i = 0; i < 16; i++) { float3 d = v[i] - m; xx += d * d; xy += d.xyx * d.yzz; }      // xy: xy, yz, xz
  float3 ax = float3(0.6, 0.7, 0.4); for (int k = 0; k < 5; k++) { ax = float3(xx.x * ax.x + xy.x * ax.y + xy.z * ax.z, xy.x * ax.x + xx.y * ax.y + xy.y * ax.z, xy.z * ax.x + xy.y * ax.y + xx.z * ax.z); ax /= max(length(ax), 1e-9); }
  float lo = 0.0, hi = 0.0; for (int i = 0; i < 16; i++) { float t = dot(v[i] - m, ax); lo = min(lo, t); hi = max(hi, t); }
  float in_ = (hi - lo) / 24.0; uint a = fcar_565(m + ax * (hi - in_)), b = fcar_565(m + ax * (lo + in_));
  if (a == b) return uint2(a | b << 16, 0); if (a < b) { uint t = a; a = b; b = t; }
  float3 p = fcar_from565(a), q = fcar_from565(b), d = q - p; float l = dot(d, d); uint bits = 0;
  for (uint i = 0; i < 16; i++) { uint s = uint(clamp(dot(v[i] - p, d) / l * 3.0 + 0.5, 0.0, 3.0)); bits |= (s == 0 ? 0u : s == 3 ? 1u : s + 1) << (i * 2); }
  return uint2(a | b << 16, bits);
}
/// how: x 0 colour, 1 the slopes of a relief, 2 one value; y blocks across; z which of the smaller copies this is
kernel void fcar_pack_cs(texture2d<float> from [[texture(0)]], device uint2* out [[buffer(0)]], constant uint4& how [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
  int2 top = int2(from.get_width(), from.get_height()) - 1, at = int2(id) * 4; uint n = id.y * how.y + id.x;
  if (how.x == 0) { float3 v[16]; for (int i = 0; i < 16; i++) v[i] = from.read(uint2(min(at + int2(i & 3, i >> 2), top))).rgb; out[n] = fcar_bc1(v); return; }
  float a[16], b[16]; const float k = 0.004 / (2.0 * 0.00125 * float(1u << how.z)) * 0.5;       // (4 mm from 0 to 1; slopes -1…1 are kept as 0…1)
  for (int i = 0; i < 16; i++) {
    int2 p = min(at + int2(i & 3, i >> 2), top);
    if (how.x == 2) { a[i] = from.read(uint2(p)).x; continue; }
    a[i] = 0.5 + k * (from.read(uint2(min(p + int2(1, 0), top))).x - from.read(uint2(max(p - int2(1, 0), 0))).x);
    b[i] = 0.5 + k * (from.read(uint2(min(p + int2(0, 1), top))).x - from.read(uint2(max(p - int2(0, 1), 0))).x);
  }
  if (how.x == 2) { out[n] = fcar_bc4(a); return; }
  out[n * 2] = fcar_bc4(a); out[n * 2 + 1] = fcar_bc4(b);
}
