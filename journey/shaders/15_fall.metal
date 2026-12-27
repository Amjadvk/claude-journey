// Falling things, shared by the places with weather: rain streaks, snow, blossom petals, autumn leaves.
// They drift in a cube around the camera and wrap, so a few thousand instances fill the view.
struct FallU {
  float4 box;     // xyz centre, w half size
  float4 vel;     // xyz drift in m/s (wind + falling), w kind: 0 snow, 1 petal, 2 leaf, 3 rain
  float4 col;     // rgb colour as lit, w share of the instances that are drawn (0…1)
  float4 extra;   // x time, y size (m), z flutter (m), w fade with distance (m)
};
struct FallOut { float4 pos [[position]]; float2 q; float3 col; float kind; float a; };

vertex FallOut fall_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]],
                       constant FallU& U [[buffer(2)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  const float2 corners[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };
  float2 cq = corners[vid];
  float t = U.extra.x;
  int kind = int(U.vel.w + 0.5);
  int id = int(iid);
  float3 h = float3(hash2i(int2(id, 11)), hash2i(int2(id, 12)), hash2i(int2(id, 13)));
  float span = 2.0 * U.box.w;
  float speed = 0.75 + 0.5 * hash2i(int2(id, 14));
  float ph = hash2i(int2(id, 15)) * 6.2831;
  float3 p = h * span + U.vel.xyz * (t * speed);
  if (kind != 3) p += float3(sin(t * 0.9 + ph), 0.25 * sin(t * 1.3 + ph * 2.0), cos(t * 0.7 + ph * 1.3)) * U.extra.z;
  float3 lo = U.box.xyz - U.box.w;
  p = lo + (p - lo - span * floor((p - lo) / span));
  float3 V = normalize(C.camPos.xyz - p);
  float3 right = normalize(cross(float3(0.0, 1.0, 0.0), V));
  float3 up = cross(V, right);
  float size = U.extra.y * (0.7 + 0.6 * hash2i(int2(id, 16)));
  float3 w;
  if (kind == 3) {
    // a thin streak along the fall, as long as a drop travels in a shutter's time
    float3 vd = normalize(U.vel.xyz);
    float3 side = normalize(cross(vd, V));
    w = p + side * cq.x * size + vd * cq.y * length(U.vel.xyz) * 0.018;
  } else {
    float spin = t * (0.6 + 1.6 * h.x) + ph;
    float2 r = float2(cos(spin), sin(spin));
    float2 qq = float2(cq.x * r.x - cq.y * r.y, cq.x * r.y + cq.y * r.x);
    float flip = kind == 0 ? 1.0 : (0.3 + 0.7 * abs(cos(t * (1.0 + h.y) + ph)));   // tumbling
    w = p + right * qq.x * size * flip + up * qq.y * size;
  }
  FallOut o;
  // swept along by the pointer and the windows: the whole flake by the air at its middle, so it keeps its shape
  float4 mid = C.viewProj * float4(p, 1.0);
  o.pos = C.viewProj * float4(w, 1.0);
  if (mid.w > 0.0) o.pos.xy += (stir_sweep(mid, D, flow, kind == 3 ? 0.10 : 0.26).xy - mid.xy) / mid.w * o.pos.w;
  o.q = cq;
  o.kind = float(kind);
  float d = distance(p, C.camPos.xyz);
  o.a = step(hash2i(int2(id, 17)), U.col.w) * sstep(kind == 3 ? 1.2 : 0.3, kind == 3 ? 2.5 : 0.9, d) * (1.0 - sstep(U.extra.w * 0.6, U.extra.w, d));
  o.col = U.col.rgb * (0.75 + 0.5 * h.z);
  return o;
}

fragment float4 fall_fs(FallOut in [[stage_in]]) {
  float2 q = in.q;
  int kind = int(in.kind + 0.5);
  float a;
  if (kind == 0) { float r = saturate(1.0 - dot(q, q)); a = r * r * 0.92; }                // snowflake: soft all the way out
  else if (kind == 1) { float r = length(q * float2(1.0, 1.55)); a = saturate((1.0 - r) / max(fwidth(r) * 1.5, 0.04)); }           // petal
  else if (kind == 2) { float r = length(q * float2(1.8, 1.0)) + 0.25 * abs(q.y); a = saturate((1.0 - r) / max(fwidth(r) * 1.5, 0.04)); } // leaf
  else a = (1.0 - abs(q.x)) * (1.0 - q.y * q.y) * 0.3;                                    // rain
  a *= in.a;
  if (a < 0.004) discard_fragment();
  return float4(in.col, a);
}

// A shower of shooting stars (a legendary moment): p = progress through it (~70 s). The streaks start in a
// band of sky around azimuth azC (atan2(x, z) of the direction) and elevations el0…el0+elS, falling away.
inline float3 meteorShower(float3 rd, float p, float px, float azC, float azS, float el0, float elS) {
  float3 acc = float3(0.0);
  float el = asin(clamp(rd.y, -1.0, 1.0));
  if (el < 0.0) return acc;
  float az = atan2(rd.x, rd.z);
  float da = atan2(sin(az - azC), cos(az - azC));
  for (int i = 0; i < 30; i++) {
    float h1 = hash2i(int2(i, 601)), h2 = hash2i(int2(i, 602)), h3 = hash2i(int2(i, 603)), h4 = hash2i(int2(i, 604));
    float ts = 0.03 + 0.9 * float(i) / 30.0 + 0.03 * h1;
    float u = (p - ts) / (0.03 + 0.02 * h4);
    if (u < 0.0 || u > 1.0) continue;
    float2 a0 = float2((h2 - 0.5) * azS, el0 + elS * h3);
    float2 dm = normalize(float2((h4 < 0.5 ? -1.0 : 1.0) * (0.45 + 0.5 * h1), -0.6));
    float len = 0.14 + 0.14 * h1;
    float2 head = a0 + dm * len * u;
    float2 tail = a0 + dm * len * max(0.0, u - 0.45);
    float2 q = float2((da - tail.x) * cos(el), el - tail.y);
    float2 ab = float2((head.x - tail.x) * cos(el), head.y - tail.y);
    float k = saturate(dot(q, ab) / max(dot(ab, ab), 1e-6));
    float d = length(q - ab * k);
    float w = max(px * 1.2, 0.0012);
    float env = sstep(0.0, 0.15, u) * (1.0 - sstep(0.7, 1.0, u));
    acc += float3(0.85, 0.92, 1.0) * exp(-d * d / (w * w)) * (0.25 + 0.75 * k) * env * 2.2 * (0.6 + 0.4 * h3);
  }
  return acc;
}
