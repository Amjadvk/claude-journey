// Koi Pond: under the surface. The bed, the koi, the stems going down; drawn first, where refraction shows them (lotus_sink).

struct LotusVert { float4 pos; float4 nrm; float4 uv; };

inline float lotus_path(float3 p, constant Cam& C, constant LotusU& L) {     // metres of water the light came through, down and up
  float d = max(-p.y, 0.0), h = C.camPos.y;
  float si = length(p.xz - C.camPos.xz); si = si / sqrt(si * si + (h + d) * (h + d)) / 1.333;
  float su = length(L.refr.xz);
  return d * (rsqrt(max(1.0 - si * si, 0.1)) + sqrt(1.0 + su * su) * 0.8);
}

// the gold of the lamps that drift over it
inline float3 lotus_gold(float3 p, float3 n, constant float4* M, constant LotusU& L) {
  if (L.pass.y < 5.0) return float3(0.0);
  float3 sum = 0.0; int k = int(L.more.y);
  for (int i = k; i < k + int(L.more.z); i++) { float3 d = M[i].xyz - p; float q = dot(d, d) + 0.03; sum += M[i].w * saturate(dot(n, d) * rsqrt(q) * 0.7 + 0.3) / (q * (1.0 + 0.5 * q)); }
  return sum * float3(1.0, 0.52, 0.17) * 0.42;
}

struct LotusBedOut { float4 pos [[position]]; float3 w; };
vertex LotusBedOut lotus_bed_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> colour [[texture(0)]]) {
  // a fan laid out round the place we sit at, turned step by step to where this screen looks: its points never move over the stones
  const uint NX = 240, NZ = 260;
  float part = 2.0 * L.more.w / float(NX - 1), an = (float(vid % NX) - 119.5 + round(L.more.x / part)) * part, v = float(vid / NX) / float(NZ - 1);
  float r = 0.55 + 1.2 * v + 12.6 * v * v * v * v;                                                 // finer close by
  float x = sin(an) * r + L.bed.w, z = -cos(an) * r;
  float h = colour.sample(lotusTile, lotus_stones(float2(x, z), L), level(clamp(log2(r * 0.010 / 0.0017), 0.0, 6.0))).a * 0.16;
  LotusBedOut o;
  o.w = float3(x, -lotus_depth(float2(x, z)) + h, z);
  o.pos = C.viewProj * float4(lotus_sink(o.w, C.camPos.xyz), 1.0);
  return o;
}
fragment float4 lotus_bed_fs(LotusBedOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                             texture2d<float> colour [[texture(0)]], texture2d<float> form [[texture(1)]], texture2d<float> net [[texture(2)]], texture2d<float> shade [[texture(3)]], constant float4* M [[buffer(5)]]) {
  float2 uv = lotus_stones(in.w.xz, L);
  float3 col = colour.sample(lotusTile, uv).rgb; col *= col;
  float4 f = form.sample(lotusTile, uv);
  float2 s = (f.xy - 0.5) * 6.0; s = float2(L.bed.x * s.x + L.bed.y * s.y, L.bed.x * s.y - L.bed.y * s.x);
  float3 N = normalize(float3(-s.x, 1.0, -s.y));
  float far = length(in.w - C.camPos.xyz);
  float2 l = lotus_light(in.w, net, shade, L, 0.55 + 2.2 * sstep(1.7, 4.2, far) + 2.0 * max(-in.w.y - 0.40, 0.0), 1.2, false);
  float3 to = normalize(float3(-L.refr.x, 1.0, -L.refr.z));
  float sun = saturate(dot(N, to) * 0.88 + 0.12) * l.x * l.y;
  float open = f.b * f.b * (0.45 + 0.55 * l.y);
  float3 lit = L.sunCol.rgb * (max(L.sun.y, 0.36) * 1.00 * sun) + L.amb.rgb * ((1.15 + 0.75 * (L.hours.y + L.hours.z)) * open * (0.5 + 0.5 * N.y));
  lit *= 1.0 + 2.1 * L.hours.w + 0.55 * L.hours.y + 0.40 * L.glow.w;                             // (by night our eyes open to it: moonlight on the stones)
  lit += lotus_gold(in.w, N, M, L) * (0.4 + 0.6 * f.b);
  col *= lit * mix(0.58, 1.0, f.b);
  return float4(lotus_clear(col, lotus_path(in.w, C, L), L), -in.w.y);
}

// ------------------------------------------------------------------ koi
struct LotusKoi {
  float4 spine[16];  // where its backbone is, nose to the end of the tail (1.25 body lengths); w heading
  float4 a;          // x length (m), y coat, z breath (mouth) 0…1, w how far it rolls
  float4 fins;       // x how far the pectorals are spread, y their stroke, z dorsal raised, w how thick through (a well fed one)
  float4 finCol, finRoot;
};
struct LotusKoiOut { float4 pos [[position]]; float3 w; float3 n; float3 along; float2 uv; float2 fin; float part [[flat]]; uint k [[flat]]; };

inline float3 lotus_spine(constant LotusKoi& F, float s, thread float3& fwd) {
  float q = clamp(s / 1.25, 0.0, 1.0) * 15.0;
  int i = clamp(int(q), 0, 14); float f = q - float(i);
  float3 a = F.spine[max(i - 1, 0)].xyz, b = F.spine[i].xyz, c = F.spine[i + 1].xyz, d = F.spine[min(i + 2, 15)].xyz;
  if (i == 0) a = 2.0 * b - c;
  if (i == 14) d = 2.0 * c - b;
  float3 m = (c - a) * 0.5, n = (d - b) * 0.5;
  float f2 = f * f, f3 = f2 * f;
  fwd = -normalize((6.0 * f2 - 6.0 * f) * b + (3.0 * f2 - 4.0 * f + 1.0) * m + (6.0 * f - 6.0 * f2) * c + (3.0 * f2 - 2.0 * f) * n);
  return (2.0 * f3 - 3.0 * f2 + 1.0) * b + (f3 - 2.0 * f2 + f) * m + (3.0 * f2 - 2.0 * f3) * c + (f3 - f2) * n;
}
struct LotusKoiAt { float3 p, n, along; float2 fin; };
inline LotusKoiAt lotus_koiAt(LotusVert V, constant LotusKoi& F, float t) {
  LotusKoiAt o;
  float len = F.a.x, s = V.pos.x;
  int part = int(V.pos.w + 0.5);
  float3 fwd, c = lotus_spine(F, s, fwd);
  float roll = F.a.w * (1.0 - 0.6 * s);
  float3 side = normalize(cross(fwd, float3(0.0, 1.0, 0.0))), up = cross(side, fwd);
  float3 u2 = up * cos(roll) + side * sin(roll), s2 = side * cos(roll) - up * sin(roll);
  o.fin = V.uv.xy; o.along = fwd;
  if (part <= 1) {
    float w = F.fins.w;
    float3 q = V.pos.xyz; q.z *= w;
    // the mouth opens downward and forward when it kisses the surface
    float lip = sstep(0.05, 0.0, s) * F.a.z;
    q.y += lip * (q.y > 0.0 ? 0.004 : -0.018);
    o.p = c + (u2 * q.y + s2 * q.z) * len + fwd * lip * 0.012 * len;
    o.n = normalize(u2 * V.nrm.y + s2 * V.nrm.z / w - fwd * V.nrm.x);
    return o;
  }
  float r = V.uv.x, k = V.uv.y;                              // out along the fin, across it (-1…1)
  if (part <= 5) {
    bool front = part <= 3;
    float sd = (part & 1) == 0 ? 1.0 : -1.0;
    float spread = front ? F.fins.x : 0.35 + 0.25 * F.fins.x, stroke = front ? F.fins.y : 0.3 * F.fins.y;
    float an = mix(1.18, 0.28, spread) + 0.10 * r;           // folded back … held out
    float drop = (front ? 0.24 : 0.75) + stroke * 0.55 * r * (part == 2 || part == 4 ? 1.0 : 0.92);
    float3 out = normalize(s2 * sd * cos(an) * cos(drop) - fwd * sin(an) - u2 * sin(drop) * cos(an));
    float3 across = normalize(fwd * cos(an) * 0.96 - s2 * sd * -sin(an) + u2 * (0.18 - stroke * 0.35));
    float L1 = front ? 0.225 : 0.130, wide = (front ? 0.092 : 0.058) * (0.30 + 1.10 * r - 0.42 * r * r) * (1.0 - 0.25 * pow(r, 6.0));
    float tip = 1.0 - 0.10 * k * k - 0.16 * saturate(-k);    // rounded, its front edge the longest
    float3 root = c + (s2 * sd * (front ? 0.074 : 0.050) * F.fins.w - u2 * (front ? 0.046 : 0.078)) * len;
    float wave = sin(t * 2.1 + r * 3.0 + k * 1.4 + float(part)) * 0.012 * r * r;
    o.p = root + (out * L1 * r * tip + across * (wide * k) + u2 * wave) * len;
    o.n = normalize(cross(out, across)); if (o.n.y < 0.0) o.n = -o.n;
    o.along = out;
    return o;
  }
  float bend = 0.0;
  float3 q;
  if (part == 6) {                                           // dorsal: high in front, running out behind
    float high = 0.092 * F.fins.z * (1.0 - 0.72 * k) * sstep(-0.02, 0.07, k);
    s = 0.36 + 0.36 * k + 0.055 * r * (1.0 - 0.4 * k);
    c = lotus_spine(F, s, fwd);
    q = float3(0.0, V.pos.y + r * high, 0.0); bend = sin(t * 1.7 + k * 5.0) * 0.006 * r;
  } else if (part == 7) {
    s = 0.76 + 0.07 * k + 0.05 * r;
    c = lotus_spine(F, s, fwd);
    q = float3(0.0, V.pos.y - r * 0.070 * (1.0 - 0.5 * k), 0.0);
  } else {                                                   // the tail: forked, soft, following late
    float fork = pow(abs(k), 1.25);
    s = 0.955 + r * (0.155 + 0.135 * fork);
    c = lotus_spine(F, s, fwd);
    q = float3(0.0, k * (0.037 + 0.125 * r * (0.55 + 0.45 * fork)), 0.0); bend = sin(t * 2.3 + k * 2.6) * 0.010 * r * r;
  }
  side = normalize(cross(fwd, float3(0.0, 1.0, 0.0))); up = cross(side, fwd);
  o.p = c + (up * q.y + side * bend) * len;
  o.n = side; o.along = -fwd;
  return o;
}
vertex LotusKoiOut lotus_koi_vs(const device LotusVert* V [[buffer(0)]], uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]],
                                constant LotusU& L [[buffer(2)]], constant LotusKoi* K [[buffer(3)]]) {
  LotusVert v = V[vid];
  LotusKoiAt a = lotus_koiAt(v, K[k], L.air.w + float(k) * 3.7);
  LotusKoiOut o;
  o.w = a.p; o.n = a.n; o.along = a.along; o.uv = v.uv.zw; o.fin = a.fin; o.part = v.pos.w; o.k = k;
  o.pos = lotus_place(a.p, C, L);
  return o;
}
fragment float4 lotus_koi_fs(LotusKoiOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusKoi* K [[buffer(3)]],
                             texture2d<float> net [[texture(2)]], texture2d<float> shade [[texture(3)]], texture2d_array<float> coats [[texture(4)]], constant float4* M [[buffer(5)]]) {
  constant LotusKoi& F = K[in.k];
  if (L.pass.x > 1.5 ? in.w.y > 0.01 : (L.pass.x > 0.5 && in.w.y < 0.0)) discard_fragment();
  bool wet = L.pass.x > 1.5;                                 // (false: it leaps, and is seen through air)
  float3 V = normalize(C.camPos.xyz - in.w), N = normalize(in.n);
  float2 l = wet ? lotus_light(in.w, net, shade, L, 1.6, 1.6, true) : float2(1.0);
  float3 to = normalize(float3(-L.refr.x, 1.0, -L.refr.z));
  float3 sunlight = L.sunCol.rgb * (max(L.sun.y, 0.30) * 1.0 * l.y);
  sunlight *= 1.0 + 0.7 * L.hours.w;
  float3 sky = L.amb.rgb * (1.0 + 0.5 * L.hours.w) * (1.0 + 0.5 * (L.hours.y + L.hours.z)) + lotus_gold(in.w, N, M, L) * 0.8;
  if (in.part > 1.5) {
    // a fin: rays like a fan, clear between them, the light coming through
    if (dot(N, V) < 0.0) N = -N;
    float r = in.fin.x, k = in.fin.y;
    bool tail = in.part > 7.5;
    float many = tail ? 9.0 : in.part > 5.5 ? 11.0 : 6.5, at = k * many + 0.5, aa = fwidth(at) * 2.0;
    // (every ray forks half way out)
    float one = sstep(0.95, 0.25, abs(fract(at) - 0.5) * 2.0) * saturate(1.5 - 1.2 * aa), two = sstep(0.95, 0.25, abs(fract(at * 2.0) - 0.5) * 2.0) * saturate(1.5 - 2.4 * aa);
    float line = mix(one, max(two, one * 0.5), sstep(0.35, 0.75, r)), clear = 1.0 - line;
    float3 col = mix(F.finRoot.rgb, F.finCol.rgb, sstep(0.05, 0.60, r));
    if (tail) {                                              // the skin of the body runs out into the tail between its rays
      float3 skin = coats.sample(lotusEdge, float2(0.955, 0.5 - k * 0.22), uint(F.a.y)).rgb; col = mix(skin * skin, col, sstep(0.24, 0.66, r + 0.16 * clear));
    }
    float solid = tail ? mix(0.98, 0.24, sstep(0.24, 0.80, r + 0.18 * clear - 0.05)) + 0.20 * line * r : mix(0.78, 0.20, sstep(0.0, 0.75, r + 0.12 * clear)) + 0.26 * line * (1.0 - 0.45 * r);
    solid *= sstep(1.0, 0.86, r + 0.07 * (0.5 + 0.5 * sin(k * 41.0 + 2.0 * sin(k * 17.0)))) * 0.75 + 0.25;       // thin and a little ragged at its edge
    float d = dot(N, to);
    float3 c = col * (sunlight * (0.35 + 0.40 * abs(d)) * mix(1.0, l.x, 0.75) + sky * 0.75) * (0.70 + 0.44 * line);
    float a = saturate(solid) * sstep(0.0, 0.02, 1.0 - r + 0.02) * (tail ? sstep(0.0, 0.14, r) : 1.0);      // (the tail grows out of the skin: no edge where it begins)
    if (wet) c = lotus_clear(c, lotus_path(in.w, C, L), L);
    return float4(c * a, a);
  }
  float4 t = coats.sample(lotusEdge, in.uv, uint(F.a.y));
  float3 col = t.rgb * t.rgb;
  float metal = F.finCol.w, rim = t.a;
  // each scale stands a little proud at its hind edge
  N = normalize(N + in.along * (rim - 0.75) * -0.34 * sstep(0.18, 0.26, in.uv.x));
  float nl = dot(N, to), wrap = saturate(nl * 0.72 + 0.28);
  float under = 0.5 + 0.5 * N.y;
  float3 lit = sunlight * (wrap * mix(1.0, l.x, 0.80)) + sky * (0.25 + 0.75 * under * under) + float3(0.10, 0.11, 0.06) * sunlight * (1.0 - under);
  float3 H = normalize(to + V);
  float nh = saturate(dot(N, H)), nv = saturate(dot(N, V));
  float3 sheen = sunlight * (pow(nh, 26.0) * (0.35 + 0.65 * l.x) * (0.16 + 0.75 * metal)) * mix(float3(1.0), col * 1.6, metal);
  sheen += sky * pow(1.0 - nv, 3.0) * (0.22 + 0.35 * metal) * mix(float3(1.0), col * 1.4, metal);
  float3 c = col * lit * (1.0 - 0.25 * metal) + sheen * mix(1.0, rim, 1.4);
  // toward the tail the body is thin and takes the light as the fin does: no step where one becomes the other
  float thin = sstep(0.80, 0.955, in.uv.x);
  if (thin > 0.0) { float3 flank = normalize(cross(in.along, float3(0.0, 1.0, 0.0))); c = mix(c, col * (sunlight * (0.35 + 0.40 * abs(dot(flank, to))) * mix(1.0, l.x, 0.75) + sky * 0.75) * 0.88, thin); }
  if (!wet) return float4(c + L.sunCol.rgb * pow(nh, 120.0) * 0.8 + L.amb.rgb * pow(1.0 - nv, 4.0) * 0.5, 1.0);
  return float4(lotus_clear(c, lotus_path(in.w, C, L), L), max(-in.w.y, 0.02));
}
// what the sun sees of it, for its shadow on the bed
struct LotusShadeOut { float4 pos [[position]]; float up; };
inline float4 lotus_shadeAt(float3 p, constant LotusU& L) {
  float2 uv = lotus_bedUV(p.xz + L.refr.xz * (lotus_depth(p.xz) + p.y));
  return float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.5, 1.0);
}
vertex LotusShadeOut lotus_koi_shade_vs(const device LotusVert* V [[buffer(0)]], uint vid [[vertex_id]], uint k [[instance_id]],
                                        constant LotusU& L [[buffer(2)]], constant LotusKoi* K [[buffer(3)]]) {
  LotusVert v = V[vid];
  LotusShadeOut o;
  float3 p = lotus_koiAt(v, K[k], L.air.w + float(k) * 3.7).p;
  // how high it swims (0.4 on the bed … 1 near the surface), so that one below another is shaded and not the other way round; fins let most of the light through
  o.pos = lotus_shadeAt(p, L); o.up = v.pos.w > 1.5 ? 0.18 : 0.4 + 0.6 * saturate((lotus_depth(p.xz) + p.y) / 0.6);
  return o;
}
fragment float4 lotus_koi_shade_fs(LotusShadeOut in [[stage_in]]) { return float4(0.0, in.up, 0.0, 1.0); }
