// Koi Pond: lotus. Leaves on their stems and on the water, the giant leaf that carries Clawper, buds and open flowers, drops of rain.

struct LotusLeaf {
  float4 at;     // xyz its middle, w radius
  float4 lean;   // xy slope along x and z, z turned by, w a number of its own
  float4 look;   // x how deep a funnel (below 0: hanging), y 0 on a stem, 1 on the water, 2 the giant one, z hue, w old age
  float4 root;   // xyz where its stem leaves the bed, w how thick (m)
  uint4 near;    // a bit for every lamp that reaches it
};
struct LotusLamps { float4 at[72]; };         // xyz, w brightness

// The lamps are too many to ask each of them at every point: near has bit i set where lamp i can reach.
inline float3 lotus_lampsNear(float3 p, float3 n, uint4 near, constant LotusLamps& M, constant LotusU& L, float wrap) {
  float3 sum = 0.0;
  if (L.pass.y < 1.0) return sum;
  for (int h = 0; h < 3; h++) for (uint b = near[h]; b != 0; b &= b - 1) {
    int i = h * 32 + int(ctz(b));
    float3 d = M.at[i].xyz - p; float q = dot(d, d) + 0.010;
    sum += M.at[i].w * saturate((dot(n, d) * rsqrt(q) + wrap) / (1.0 + wrap)) * max(1.0 / q - 0.20, 0.0);
  }
  return sum * float3(1.0, 0.50, 0.17) * (0.052 * L.pass.z);
}

// a leaf's surface at (r, th), its radius taken as 1
inline float3 lotus_blade(float r, float th, constant LotusLeaf& F, constant LotusU& L) {
  float s = F.lean.w * 6.283, k = F.look.y;
  if (k > 1.5) {
    // the giant leaf: flat, its rim turned up; where someone sits on it with legs over the edge, the rim is laid down like a cushion and rises again on both sides
    float aside = acos(clamp(sin(th + F.lean.z + L.seat.z), -1.0, 1.0)), press = L.tilt.w * (1.0 - sstep(0.20, 0.98, aside));
    float flat = min(r / 0.90, 1.0), q = saturate((r - 0.90) / 0.10);
    float wob = 1.0 + 0.012 * sin(5.0 * th + s) + 0.008 * sin(9.0 * th);
    float out = (flat * 0.955 + 0.045 * sin(q * 1.5708) + press * q * 0.002) * wob;
    float up = (0.118 + 0.010 * sin(4.0 * th + s)) * q * q * (2.0 - q) * (1.0 - press) - press * (0.010 * sstep(0.50, 0.90, r) + 0.004 * sstep(0.80, 1.0, r));
    return float3(cos(th) * out, up + 0.004 * r * sin(11.0 * r + 3.0 * th), sin(th) * out);
  }
  float edge = 1.0 + 0.030 * sin(3.0 * th + s) + 0.018 * sin(5.0 * th + 2.0 * s) + 0.010 * sin(11.0 * th + s);
  float y;
  if (k > 0.5) y = 0.006 + 0.030 * pow(r, 5.0) * (sin(3.0 * th + s) + 0.6 * sin(7.0 * th + 2.0 * s)) * saturate(F.look.x + 0.4);
  else {
    float fold = 0.085 * sin(2.0 * th + s) + 0.050 * sin(3.0 * th + 2.3 * s) + 0.032 * r * sin(7.0 * th + 3.0 * s) + 0.016 * r * r * sin(13.0 * th + s);
    y = F.look.x * r * r + r * r * fold * 1.25 - 0.085 * exp(-r * r * 16.0) - 0.10 * F.look.w * pow(r, 4.0);
  }
  return float3(cos(th) * r * edge, y, sin(th) * r * edge);
}
inline float3 lotus_lay(float3 q, constant LotusLeaf& F) {
  float c = cos(F.lean.z), s = sin(F.lean.z);
  q = float3(q.x * c - q.z * s, q.y, q.x * s + q.z * c) * F.at.w;
  float3 up = normalize(float3(-F.lean.x, 1.0, -F.lean.y)), x = normalize(float3(1.0, F.lean.x, 0.0)); x = normalize(x - up * dot(x, up));
  return F.at.xyz + x * q.x + up * q.y + cross(x, up) * q.z;
}
struct LotusLeafOut { float4 pos [[position]]; float3 w; float3 n; float2 p; float3 lamp; float side [[clip_distance]] [1]; uint k [[flat]]; };
struct LotusLeafIn { float3 w; float3 n; float2 p; float3 lamp; uint k [[flat]]; };
vertex LotusLeafOut lotus_leaf_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                                  constant LotusLeaf* I [[buffer(3)]], constant LotusLamps& M [[buffer(5)]], constant float2& net [[buffer(4)]]) {
  constant LotusLeaf& F = I[k];
  uint row = uint(net.y);                                   // net: rings, points in each
  float th = float(vid % row) / (net.y - 1.0) * 6.2831853, r = float(vid / row) / (net.x - 1.0);
  if (F.look.y > 1.5) r = r < 0.6 ? r * 1.45 : 0.87 + (r - 0.6) * 0.325;       // the rim gets most of the rows
  r = max(r, 0.001);
  float e = 0.01;
  float3 a = lotus_blade(r, th, F, L), u = lotus_blade(r + e, th, F, L) - lotus_blade(max(r - e, 0.0), th, F, L), v = lotus_blade(r, th + 0.02, F, L) - lotus_blade(r, th - 0.02, F, L);
  LotusLeafOut o;
  o.w = lotus_lay(a, F);
  if (F.look.y > 1.5) o.w.y = max(o.w.y, 0.005 + 0.15 * max(o.w.y + 0.02, 0.0));      // (it floats: its weight presses the rim down to the water, never under it)
  o.n = normalize(lotus_lay(cross(v, u), F) - F.at.xyz);
  o.p = float2(cos(th), sin(th)) * r;
  o.lamp = lotus_lampsNear(o.w, o.n, F.near, M, L, 0.5);
  o.k = k;
  o.pos = lotus_place(o.w, C, L);
  o.side[0] = L.pass.x > 1.5 ? 1.0 : lotus_side(o.w.y + (F.look.y > 0.5 ? 0.03 : 0.0), L);
  return o;
}
inline float2 lotus_turned(float2 v, float ca, float sa) { return float2(v.x * ca - v.y * sa, v.x * sa + v.y * ca); }
// The mascot's shadow on what it sits on: x where it touches, y where it keeps the sun away.
inline float2 lotus_seated(float3 w, constant LotusU& L) {
  float2 st = w.xz - L.seat.xy;
  if (L.seat.w <= 0.0 || dot(st, st) > 1.6) return float2(1.0);
  const float S = 0.485;
  float ca = cos(L.seat.z), sa = sin(L.seat.z);
  float2 p = lotus_turned(st, ca, sa) / S, c = p - clamp(p, float2(-0.42, -0.20), float2(0.42, 0.20));
  float round = length(c) - 0.07;
  // its legs lie on the leaf in front of it: dark right under them, a softer darkness between and round them
  float2 fo = float2(min(abs(abs(p.x) - 0.13 - 0.02 * p.y), abs(abs(p.x) - 0.37 - 0.07 * p.y)) - 0.050, max(0.2 - p.y, 0.0));
  float foot = length(max(fo, 0.0)) - 0.01;
  float under = 1.0 - L.seat.w * max(0.92 * exp(-max(round, 0.0) / 0.040), 0.86 * exp(-max(foot, 0.0) / 0.020));
  under *= 1.0 - L.seat.w * 0.42 * exp(-max(length(p - clamp(p, float2(-0.42, -0.20), float2(0.42, 0.55))), 0.0) / 0.13);
  float cast = 0.0;
  float2 to = lotus_turned(L.sun.xz / max(L.sun.y, 0.28), ca, sa);
  for (int i = 0; i < 6; i++) {
    float h = 0.62 * float(i) / 5.0;
    float2 a = p + to * h;
    float off = length(a - clamp(a, float2(-0.44, -0.20), float2(0.44, 0.20))) - 0.05, soft = 0.02 + 0.12 * h;
    cast = max(cast, sstep(soft, -soft, off));
  }
  return float2(under, 1.0 - 0.92 * cast * L.seat.w);
}
fragment float4 lotus_leaf_fs(LotusLeafIn in [[stage_in]], float4 pos [[position]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusLeaf* I [[buffer(3)]],
                              texture2d<float> noise [[texture(0)]]) {
  constant LotusLeaf& F = I[in.k];
  float3 V = normalize(C.camPos.xyz - in.w), N = normalize(in.n);
  bool top = dot(N, V) > 0.0;
  if (!top) N = -N;
  float r = length(in.p), th = atan2(in.p.y, in.p.x), R = F.at.w;
  bool giant = F.look.y > 1.5;
  // the veins: straight out from the middle, forking on the way to the rim
  float px = fwidth(r) + 1e-5, line = 0.0, puff = 0.0;
  float2 radial = in.p / max(r, 1e-3), around = float2(-radial.y, radial.x);
  float2 bump = 0.0;
  float n0 = giant ? 15.0 : 20.0;
  for (int i = 0; i < 3; i++) {
    float cnt = i == 0 ? n0 : (i == 1 ? n0 * 2.0 : n0 * 4.0), from = i == 0 ? 0.05 : (i == 1 ? 0.42 : 0.74);
    float a = th * cnt / 6.2831853 + (i == 0 ? 0.0 : 0.5), f = fract(a) - 0.5;
    float d = abs(0.5 - abs(f)) * 6.2831853 / cnt * r;         // away from the vein, in radii
    float w = (giant ? 0.0085 : 0.0055) * (1.0 - 0.55 * r) / (1.0 + 0.35 * float(i));
    float on = sstep(from, from + 0.12, r);
    line = max(line, on * sstep(w + px, w * 0.3 - px * 0.2, d) * saturate(w * 1.6 / px));
    float hill = d * cnt / 6.2831853 / max(r, 0.02) * 2.0;     // 0 on the vein … 1 between two
    puff = max(puff, (1.0 - hill) * on * (i == 2 ? 0.5 : 1.0));
    // (it curves down to the vein and up again without an edge, over two pixels at least: in the first low light an edge drew stairs)
    float edge = max(0.22, 5.0 * px * cnt / 6.2831853 / max(r, 0.02));
    bump += around * (f > 0.0 ? -1.0 : 1.0) * on * sstep(1.0, 0.0, hill) * sstep(0.0, edge, hill) * saturate(1.6 - edge) * (giant ? 0.16 : 0.11);
  }
  float g = noise.sample(lotusTile, in.p * R * 1.1 + F.lean.w * 3.7).b, m = noise.sample(lotusTile, in.p * R * 0.35 + F.lean.w * 5.1).r;
  float3 lead, back, through;
  if (giant) {
    // between the ribs of the giant leaf runs a net of smaller ones, and the leaf puffs up in every mesh
    float ring = abs(fract(r * 11.0 + 0.22 * sin(th * n0)) - 0.5) * 2.0, aa = px * 22.0;
    float net = sstep(0.86 - aa, 1.0, ring) * sstep(0.10, 0.2, r) * sstep(0.95, 0.88, r) * saturate(0.25 / aa);
    float puffed = fract(r * 11.0 + 0.22 * sin(th * n0)) - 0.5;
    bump += radial * puffed * sstep(0.5, 0.5 - max(0.16, 1.2 * aa), abs(puffed)) * 0.24 * sstep(0.95, 0.88, r) * saturate(0.4 / aa);
    line = max(line, net * 0.45);
    lead = mix(float3(0.068, 0.135, 0.040), float3(0.105, 0.165, 0.048), m) * (0.82 + 0.36 * g);
    lead = mix(lead, float3(0.17, 0.105, 0.045), 0.65 * sstep(0.50, 0.80, m) * sstep(0.3, 0.95, r));
    float rim = sstep(0.905, 0.925, r);
    back = mix(float3(0.22, 0.075, 0.060), float3(0.14, 0.13, 0.05), 0.5 * m) * (0.8 + 0.4 * g);
    if (rim > 0.0) { back = mix(back, float3(0.30, 0.095, 0.070), 0.7); lead = mix(lead, float3(0.115, 0.165, 0.050), rim); }
    lead = mix(lead, float3(0.20, 0.09, 0.05), sstep(0.985, 1.0, r) * 0.8);
    through = float3(0.20, 0.26, 0.03);
  } else {
    lead = mix(float3(0.030, 0.092, 0.050), float3(0.060, 0.128, 0.052), saturate(m * 0.8 + F.look.z * 0.6 - 0.2)) * (0.84 + 0.32 * g);
    lead = mix(lead, float3(0.20, 0.17, 0.05), F.look.w * sstep(0.45, 1.0, r + 0.4 * (m - 0.5)));
    lead = mix(lead, float3(0.15, 0.13, 0.05), 0.45 * sstep(0.968, 0.995, r));
    lead += float3(0.05, 0.065, 0.03) * exp(-r * r * 260.0);
    if (F.look.y > 0.5) {                                     // those on the water: each of its own green, olive and bronze where the sun has been at them
      float old = saturate(F.look.z * 0.9 + 0.9 * (m - 0.45) + 0.35 * r - 0.25);
      lead = mix(lead, mix(float3(0.085, 0.120, 0.030), float3(0.150, 0.095, 0.036), sstep(0.75, 1.1, old + 0.4 * (g - 0.5))), 0.75 * sstep(0.15, 0.85, old)) * (1.0 - 0.22 * sstep(0.35, 0.0, r));
    }
    back = float3(0.095, 0.150, 0.070) * (0.85 + 0.3 * g);
    through = float3(0.17, 0.30, 0.030);
  }
  lead = mix(lead, lead * 1.35 + float3(0.030, 0.040, 0.014), line * 0.8);
  back = mix(back, back * 1.3 + 0.012, line);
  float3 bw = float3(bump.x, 0.0, bump.y); float c = cos(F.lean.z), s = sin(F.lean.z);
  N = normalize(N + float3(bw.x * c - bw.z * s, 0.0, bw.x * s + bw.z * c) * (top ? 1.0 : -0.6));
  float2 seat = giant ? lotus_seated(in.w, L) : float2(1.0);
  float d = dot(N, L.sun.xyz), low = giant || F.look.y > 0.5 ? 1.0 : mix(0.55, 1.0, sstep(0.0, 0.75, in.w.y));
  float3 V2 = V, H = normalize(L.sun.xyz + V2);
  float3 col = top ? lead : back;
  float3 lit = L.sunCol.rgb * (saturate(d * 0.92 + 0.08) * seat.y * mix(1.0, seat.x, 0.85)) + mix(L.bounce.rgb, L.amb.rgb, 0.5 + 0.5 * N.y) * low * seat.x;
  if (giant) {                                                // Clawper's own colour on the leaf round it
    float2 st = in.w.xz - L.seat.xy; float q = dot(st, st) / 0.05;
    lit += float3(0.36, 0.115, 0.045) * L.seat.w * exp(-q) * (L.sunCol.rgb * 0.34 + L.amb.rgb * 0.7) * (0.25 + 0.75 * seat.x);
  }
  col *= lit;
  // the sun coming through it from the other side
  col += (giant ? 0.45 : 1.0) * through * L.sunCol.rgb * (saturate(-d) * 0.42 * (1.0 - 0.45 * line) * low * seat.x);
  // wax: a bluish bloom at a flat angle, a broad soft light toward the sun; wet it shines
  float nv = saturate(dot(N, V2)), wet = L.amb.w;
  col += (top ? 1.0 : 0.4) * L.amb.rgb * float3(0.80, 1.0, 0.98) * (0.040 + (F.look.y > 0.5 ? 0.10 : 0.20) * pow(1.0 - nv, 3.0)) * seat.x * low;
  col += (top ? 1.0 : 0.3) * L.sunCol.rgb * pow(saturate(dot(N, H)), mix(16.0, 60.0, max(wet, giant ? 0.4 : 0.0))) * (0.055 + 0.12 * wet) * seat.y;
  col = mix(col, L.amb.rgb * 0.75 + L.sunCol.rgb * 0.15, L.bounce.w * 0.55 * saturate(N.y) * sstep(0.35, 0.7, g + 0.25 * sstep(0.8, 1.0, r)));   // frost
  col += (top ? lead : back + through * 0.4) * in.lamp * seat.x;
  float4 air = lotus_air(in.w, C, L, noise);
  return float4(col * air.w + air.rgb, 1.0);
}
// its shadow
vertex LotusShadeOut lotus_leaf_shade_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant LotusU& L [[buffer(2)]], constant LotusLeaf* I [[buffer(3)]], constant float2& net [[buffer(4)]]) {
  constant LotusLeaf& F = I[k];
  uint row = uint(net.y);
  float th = float(vid % row) / (net.y - 1.0) * 6.2831853, r = float(vid / row) / (net.x - 1.0);
  LotusShadeOut o;
  float3 p = lotus_lay(lotus_blade(max(r, 0.001), th, F, L), F);
  o.pos = lotus_shadeAt(p, L); o.up = 1.0;
  return o;
}
fragment float4 lotus_leaf_shade_fs(LotusShadeOut in [[stage_in]]) { return float4(in.up, 0.0, 0.0, 1.0); }

// ---- stems: from the bed through the surface up to the middle of the leaf
struct LotusStemOut { float4 pos [[position]]; float3 w; float3 n; float3 lamp; float2 q; float side [[clip_distance]] [1]; };
struct LotusStemIn { float3 w; float3 n; float3 lamp; float2 q; };
vertex LotusStemOut lotus_stem_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                                  constant LotusLeaf* I [[buffer(3)]], constant LotusLamps& M [[buffer(5)]]) {
  constant LotusLeaf& F = I[k];
  const uint A = 9;
  float an = float(vid % A) / float(A - 1) * 6.2831853, s = float(vid / A) / 22.0;
  float3 a = F.root.xyz, d = F.at.xyz + float3(0.0, F.look.y < 0.5 ? -0.05 * F.at.w : 0.0, 0.0);
  // it rises straight and bows under the leaf
  float3 b = mix(a, float3(a.x, d.y, a.z), 0.62), at = mix(mix(a, b, s), mix(b, d, s), s);
  float3 fwd = normalize(mix(b - a, d - b, s)), x = normalize(cross(fwd, float3(0.0, 0.0, 1.0))), y = cross(fwd, x);
  LotusStemOut o;
  o.n = x * cos(an) + y * sin(an);
  o.w = at + o.n * F.root.w * (1.0 - 0.25 * s);
  o.q = float2(an, s * length(d - a));
  o.lamp = lotus_lampsNear(o.w, o.n, F.near, M, L, 0.3);
  o.pos = lotus_place(o.w, C, L);
  o.side[0] = lotus_side(o.w.y, L);
  return o;
}
fragment float4 lotus_stem_fs(LotusStemIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]],
                              texture2d<float> net [[texture(2)]], texture2d<float> shade [[texture(3)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.w);
  float g = noise.sample(lotusTile, float2(in.q.x * 0.3, in.q.y * 2.0)).b;
  float3 col = mix(float3(0.075, 0.115, 0.045), float3(0.125, 0.105, 0.050), g);
  float wetline = sstep(0.035, 0.0, abs(in.w.y - 0.008)); col *= 1.0 - 0.45 * wetline;
  float2 l = L.pass.x > 1.5 ? lotus_light(in.w, net, shade, L, 1.5, 2.5, true) : float2(1.0);
  float d = dot(N, L.sun.xyz);
  col *= L.sunCol.rgb * (saturate(d * 0.75 + 0.25) * l.x * l.y) + mix(L.bounce.rgb, L.amb.rgb, 0.5 + 0.5 * N.y);
  col += L.sunCol.rgb * float3(0.12, 0.17, 0.05) * pow(1.0 - saturate(dot(N, V)), 2.5) * saturate(-d + 0.3) * 0.7;
  col += float3(0.10, 0.12, 0.05) * in.lamp;
  if (L.pass.x > 1.5) return float4(lotus_clear(col, lotus_path(in.w, C, L), L), max(-in.w.y, 0.01));
  float4 air = lotus_air(in.w, C, L, noise);
  return float4(col * air.w + air.rgb, 1.0);
}

// ------------------------------------------------------------------ flowers
struct LotusBloom {
  float4 at;     // xyz its heart, w size (petal length)
  float4 lean;   // xy slope, z turned by, w a number of its own
  float4 look;   // x how far it is open 0…1, y pink … white, z falling apart, w petals
  uint4 near;    // a bit for every lamp that reaches it
};
struct LotusPetalOut { float4 pos [[position]]; float3 w; float3 n; float2 q; float3 lamp; float deep; float side [[clip_distance]] [1]; float white [[flat]]; };
struct LotusPetalIn { float3 w; float3 n; float2 q; float3 lamp; float deep; float white [[flat]]; };
constant uint LOTUS_PETALS = 24;
inline float3 lotus_petal(float2 q, float layer, float an, constant LotusBloom& F, float h) {
  // q: x across -1…1, y from its foot to its tip
  float v = q.y, wide = 0.40 * pow(sin(3.14159 * pow(v * 0.94 + 0.035, 0.72)), 0.80) * (0.85 + 0.25 * layer) * (1.0 - 0.10 * pow(v, 8.0));
  float open = F.look.x;
  // the outer ones lie back first; the inner ones stay up round the heart
  float back = mix(0.05 + 0.03 * layer, mix(0.42, 1.38, layer), sstep(0.15 * (1.0 - layer), 1.0, open)) + 0.10 * (h - 0.5) * open;
  float cup = mix(0.95, 0.30 + 0.35 * (1.0 - layer), open);      // it curls round what is inside it
  float a0 = back + mix(0.50, 0.30, open) * (1.0 - v) * (open + 0.45) - mix(0.42, 0.20, open) * v;
  float r = v * sin(a0) + mix(0.13, 0.10, open) * sin(3.14159 * min(v * 1.1, 1.0)) * (1.0 - open * 0.6) + 0.025;
  float y = v * cos(a0);
  float x = q.x * wide, dip = cup * x * x * 1.6;
  float3 p = float3(x, y + dip * sin(a0) * 0.8, r - dip * cos(a0));
  p.z += mix(0.0, 0.05, open) * pow(v, 6.0); 
  float c = cos(an), s = sin(an);
  return float3(p.x * c + p.z * s, p.y, -p.x * s + p.z * c);
}
inline float3 lotus_bloomLay(float3 p, constant LotusBloom& F) {
  float c = cos(F.lean.z), s = sin(F.lean.z);
  p = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) * F.at.w;
  return F.at.xyz + float3(p.x + F.lean.x * p.y, p.y - dot(F.lean.xy, p.xz), p.z + F.lean.y * p.y);
}
vertex LotusPetalOut lotus_petal_vs(uint vid [[vertex_id]], uint inst [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                                    constant LotusBloom* I [[buffer(3)]], constant LotusLamps& M [[buffer(5)]]) {
  uint k = inst / LOTUS_PETALS, i = inst % LOTUS_PETALS;
  constant LotusBloom& F = I[k];
  float layer = i < 6 ? 0.15 : (i < 14 ? 0.55 : 1.0), n = i < 6 ? 6.0 : (i < 14 ? 8.0 : 10.0), at = i < 6 ? float(i) : (i < 14 ? float(i - 6) : float(i - 14));
  float h = hash2i(int2(int(i), int(F.lean.w * 1000.0)));
  float an = (at + (h - 0.5) * 0.30) / n * 6.2831853 + layer * 2.0;
  float2 q = float2(float(vid % 7) / 3.0 - 1.0, float(vid / 7) / 10.0);
  float3 p = lotus_petal(q, layer, an, F, h), u = lotus_petal(q + float2(0.06, 0.0), layer, an, F, h) - lotus_petal(q - float2(0.06, 0.0), layer, an, F, h);
  float3 v = lotus_petal(float2(q.x * 0.9, q.y + 0.02), layer, an, F, h) - lotus_petal(float2(q.x * 0.9, max(q.y - 0.02, 0.0)), layer, an, F, h);
  if (length(u) < 1e-4) u = float3(cos(an), 0.0, -sin(an));
  LotusPetalOut o;
  o.w = lotus_bloomLay(p, F);
  o.n = normalize(lotus_bloomLay(cross(u, v), F) - F.at.xyz);
  o.q = q; o.white = F.look.y; o.deep = (1.0 - layer) * F.look.x;
  o.lamp = lotus_lampsNear(o.w, o.n, F.near, M, L, 0.8);
  o.pos = lotus_place(o.w, C, L);
  o.side[0] = lotus_side(o.w.y, L);
  return o;
}
fragment float4 lotus_petal_fs(LotusPetalIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.w);
  if (dot(N, V) < 0.0) N = -N;
  float v = in.q.y, x = in.q.x;
  // pink at the tip and along the edges, white and a little green at the foot, fine veins drawing together at the tip
  float pink = saturate(sstep(0.18, 1.0, v) * 0.95 + 0.30 * x * x * v) * (1.0 - 0.80 * in.white);
  float vein = 0.5 + 0.5 * cos(x * 26.0); float aa = fwidth(x) * 26.0; vein = mix(vein, 0.5, saturate(aa * 0.5));
  float3 col = mix(float3(0.80, 0.74, 0.66), float3(0.78, 0.17, 0.30), pink * (0.80 + 0.28 * vein));
  col = mix(col, float3(0.62, 0.66, 0.36), sstep(0.16, 0.0, v) * 0.7);
  float d = dot(N, L.sun.xyz), inside = 1.0 - 0.45 * in.deep * (1.0 - v);
  float3 lit = L.sunCol.rgb * (saturate(d * 0.75 + 0.25) * 0.85) + mix(L.bounce.rgb, L.amb.rgb, 0.6 + 0.4 * N.y);
  float3 c = col * lit * inside;
  // light glows through them
  c += col * col * float3(1.10, 0.85, 0.80) * L.sunCol.rgb * (0.62 * saturate(-d * 0.8 + 0.30)) * (0.85 + 0.15 * vein) * inside;
  c += (L.sunCol.rgb * 0.06 + L.amb.rgb * 0.10) * pow(1.0 - saturate(dot(N, V)), 3.0);
  c += col * in.lamp * 1.1;
  // the water shows its pale, shaded back
  if (L.pass.x > 0.5 && L.pass.x < 1.5) c = mix(float3(dot(c, float3(0.25, 0.60, 0.15))), c, 0.45) * 0.62;
  float4 air = lotus_air(in.w, C, L, noise);
  return float4(c * air.w + air.rgb, 1.0);
}
// the heart: a flat-topped seed pod in a ring of stamens
struct LotusHeartOut { float4 pos [[position]]; float3 w; float3 n; float3 col; float3 lamp; float side [[clip_distance]] [1]; };
struct LotusHeartIn { float3 w; float3 n; float3 col; float3 lamp; };
vertex LotusHeartOut lotus_heart_vs(uint vid [[vertex_id]], uint k [[instance_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]],
                                    constant LotusBloom* I [[buffer(3)]], constant LotusLamps& M [[buffer(5)]]) {
  constant LotusBloom& F = I[k];
  LotusHeartOut o;
  float3 p, n;
  if (vid < 200) {
    const float2 cut[8] = { float2(0.02, 0.02), float2(0.05, 0.08), float2(0.085, 0.16), float2(0.115, 0.215), float2(0.118, 0.232), float2(0.105, 0.240), float2(0.05, 0.240), float2(0.0, 0.240) };
    float an = float(vid % 25) / 24.0 * 6.2831853; int j = int(vid / 25);
    float2 c = cut[j], t = cut[min(j + 1, 7)] - cut[max(j - 1, 0)];
    p = float3(cos(an) * c.x, c.y, sin(an) * c.x); n = normalize(float3(cos(an) * t.y, -t.x, sin(an) * t.y));
    o.col = j >= 5 ? float3(0.42, 0.40, 0.09) : float3(0.30, 0.36, 0.09);
  } else {
    uint s = (vid - 200) / 6, c = (vid - 200) % 6;
    float a = float(s) * 2.399, h = hash2i(int2(int(s), 7)), out = 0.12 + 0.07 * h + 0.05 * F.look.x, y0 = 0.03, y1 = 0.17 + 0.07 * h;
    const float2 co[6] = { float2(-1, 0), float2(1, 0), float2(1, 1), float2(-1, 0), float2(1, 1), float2(-1, 1) };
    float2 q = co[c]; float w = 0.0065 + 0.004 * q.y;
    p = float3(cos(a), 0.0, sin(a)) * mix(0.07, out, q.y) + float3(-sin(a), 0.0, cos(a)) * q.x * w + float3(0.0, mix(y0, y1, q.y), 0.0);
    n = normalize(float3(cos(a), 0.8, sin(a)));
    o.col = mix(float3(0.55, 0.38, 0.10), float3(0.85, 0.62, 0.16), q.y);
  }
  p *= sstep(0.25, 0.6, F.look.x);
  o.w = lotus_bloomLay(p, F); o.n = n;
  o.lamp = lotus_lampsNear(o.w, n, F.near, M, L, 0.8);
  o.pos = lotus_place(o.w, C, L); o.side[0] = lotus_side(o.w.y, L);
  return o;
}
fragment float4 lotus_heart_fs(LotusHeartIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  float3 N = normalize(in.n);
  float3 c = in.col * (L.sunCol.rgb * (saturate(dot(N, L.sun.xyz) * 0.6 + 0.4) * 0.7) + L.amb.rgb * 0.8 + in.lamp);
  float4 air = lotus_air(in.w, C, L, noise);
  return float4(c * air.w + air.rgb, 1.0);
}
