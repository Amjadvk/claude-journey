// The land around the lake, painted once into a picture that runs around the horizon: bearing across, height up. It is real
// ground (a grid in rings around the boat) with real spruces, boulders and a cabin on it, and what is kept is not its colour
// but what the light needs: first picture r how bright the stuff is, g how much it faces up, b how much sky it sees, a cover;
// second picture rg which way it faces (east, toward us), b how far it is, a light of its own (the cabin's window).

struct aurora_LandOut { float4 a [[color(0)]]; float4 b [[color(1)]]; };
constant float AURORA_FAR = 24000.0;

inline float aurora_ridged(float2 p, int oct) {
  float s = 0.0, a = 0.5, w = 1.0, blunt = 0.30;
  p += 0.55 * (float2(vnoise(p * 1.3 + 3.3), vnoise(p * 1.3 + 8.8)) - 0.5);         // no ridge runs straight
  for (int i = 0; i < oct; i++) {
    float e = vnoise(p) * 2.0 - 1.0, v = 1.0 + 0.6 * blunt - sqrt(e * e + blunt * blunt);      // the large ones are round-backed: a sharp one is a ruler line across a mountain
    blunt *= 0.62;
    v = max(v, 0.0); v *= v * w; w = saturate(v * 1.6); s += a * v; a *= 0.5;
    p = float2(p.x * 1.62 - p.y * 1.22, p.x * 1.22 + p.y * 1.62) + 9.7;
  }
  return s;
}
// How far the water reaches at a bearing: a wide bay ahead, a wooded headland close on the left, a low point on the right
inline float aurora_shoreAt(float az) {
  float r = 560.0 + 190.0 * (vnoise(float2(az * 2.3 + 5.0, 1.5)) - 0.5) + 60.0 * (vnoise(float2(az * 9.0, 4.5)) - 0.5);
  r = mix(r, 150.0 + 50.0 * vnoise(float2(az * 6.0, 9.5)), sstep(-0.40, -0.66, az));
  r = mix(r, 185.0 + 40.0 * vnoise(float2(az * 12.0, 3.5)), sstep(0.13, 0.33, az) * sstep(0.62, 0.47, az));
  r = mix(r, 210.0 + 60.0 * vnoise(float2(az * 6.0, 2.5)), sstep(0.80, 1.10, az));
  // low tongues of land that reach into the bay
  r -= 270.0 * exp(-aurora_sq((az + 0.335) / 0.050)) + 210.0 * exp(-aurora_sq((az - 0.020) / 0.060)) + 90.0 * exp(-aurora_sq((az + 0.16) / 0.035));
  return r + 5.0 * (vnoise(float2(az * 60.0, 6.5)) - 0.5);
}
constant float4 AURORA_FELLS[13] = {        // bearing, distance (km), radius (km), height (m)
  { -1.80, 7.0, 2.4, 520 }, { -1.35, 10.0, 3.0, 840 }, { -0.92, 8.0, 2.5, 560 }, { -0.56, 12.0, 3.2, 1010 }, { -0.27, 9.0, 2.0, 520 },
  { -0.06, 14.0, 3.0, 1230 }, { 0.13, 8.2, 1.9, 400 }, { 0.32, 13.0, 3.1, 1040 }, { 0.55, 8.6, 2.3, 600 }, { 0.80, 12.0, 2.9, 980 },
  { 1.10, 9.0, 2.6, 640 }, { 1.45, 11.0, 3.0, 900 }, { 1.85, 8.0, 2.5, 600 } };

// Thin ice on the lake: torn sheets here and there, wide along the shore (above 0: there is some)
inline float aurora_ice(float2 p, float d) {
  float2 q = p + 9.0 * (float2(vnoise(p * 0.07), vnoise(p * 0.07 + 31.0)) - 0.5);
  return fbmN(q * float2(0.024, 0.040) + 6.0, 5) - 0.545 + 0.20 * exp(d / 16.0);
}
// The height of the ground (m above the water)
inline float aurora_ground(float2 p, int oct) {
  float r = length(p), az = atan2(p.x, -p.y), d = r - aurora_shoreAt(az);
  if (d < 0.0) return 0.05;                // a sheet of ice, cut out where there is none
  float h = 1.0 * (1.0 - exp(-d * 0.22)) + 0.5 * sstep(0.0, 14.0, d) * vnoise(p * 0.11) + 0.16 * vnoise(p * 0.6) * sstep(0.5, 4.0, d);
  // drifts and banks along the bay, so the shore is no straight edge
  if (az > -0.5 && az < 0.2) h += 2.6 * sstep(-0.50, -0.40, az) * sstep(0.20, 0.10, az) * aurora_sq(vnoise(float2(az * 21.0, 8.5 + d * 0.012))) * sstep(1.0, 16.0, d) * sstep(90.0, 30.0, d);
  h += 9.0 * sstep(6.0, 170.0, d) * (0.35 + fbmN(p * 0.008, 3)) * (1.0 + 0.6 * sstep(-0.28, -0.50, az));
  h += 15.0 * sstep(40.0, 330.0, d) * sstep(1800.0, 700.0, d) * aurora_sq(vnoise(p * 0.0052 + 2.0));       // low rises, so the far edge of the shore is no level line
  h += sstep(120.0, 2600.0, d) * 120.0 * fbmN(p * 0.0011 + 3.0, 4);
  if (r > 2200.0) {
    float f = 0.0, near = 0.0;
    for (int i = 0; i < 13; i++) {
      float4 m = AURORA_FELLS[i];
      float2 c = float2(sin(m.x), -cos(m.x)) * m.y * 1000.0, v = (p - c) / (m.z * 1000.0);
      // spurs and hollows: no fell is a cone
      float2 b = v * 1.9 + m.x * 7.0;
      v += 0.42 * (float2(fbmN(b, 3), fbmN(b + 17.0, 3)) - 0.5) + 0.10 * (float2(vnoise(b * 3.7), vnoise(b * 3.7 + 9.0)) - 0.5);
      float g = exp(-dot(v, v) * 1.15);
      f += pow(m.w * g, 5.0); near = max(near, g);
    }
    f = pow(f, 0.2);                    // where two fells meet they run into each other, without a crease
    float rough = aurora_ridged(p * 0.00033 + 1.7, oct);
    h += f * (0.72 + 0.62 * rough) + 60.0 * near * (fbmN(p * 0.0016, 4) - 0.5);
  }
  return h;
}

// one slice of the picture at a time: S x the bearing of its middle, y half its width
inline float4 aurora_landClip(float3 p, float4 S) {
  float r = length(p.xz), az = atan2(p.x, -p.z), el = atan2(p.y - 0.85, r);
  return float4((az - S.x) / S.y, 1.0 - aurora_landUV(az, el).y * 2.0, r / AURORA_FAR, 1.0);
}
// ao: how much sky it sees
inline aurora_LandOut aurora_paint(float bright, float3 N, float ao, float3 p, float glow) {
  float2 to = normalize(-p.xz), side = float2(-to.y, to.x);              // toward us, and to our right
  aurora_LandOut o;
  o.a = float4(bright, N.y * 0.5 + 0.5, ao, 1.0);
  o.b = float4(dot(N.xz, side) * 0.5 + 0.5, dot(N.xz, to) * 0.5 + 0.5, saturate(log2(max(length(p.xz), 60.0) / 60.0) / 8.7), glow);
  return o;
}

struct aurora_GrOut { float4 pos [[position]]; float3 p; };
vertex aurora_GrOut aurora_ground_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4& G [[buffer(0)]],
                                    constant float4& S [[buffer(5)]]) {
  float az = S.x + (float(vid >> 1) / G.x * 2.0 - 1.0) * S.y * 1.002;
  float j = float(iid + (vid & 1));
  float r = 40.0 * pow(AURORA_FAR * 0.98 / 40.0, j / G.y);
  float2 q = float2(sin(az), -cos(az)) * r;
  aurora_GrOut o;
  o.p = float3(q.x, aurora_ground(q, 7), q.y);
  o.pos = aurora_landClip(o.p, S);
  return o;
}
fragment aurora_LandOut aurora_ground_fs(aurora_GrOut in [[stage_in]], constant float4& G [[buffer(0)]]) {
  float2 q = in.p.xz;
  float r = length(q), az = atan2(q.x, -q.y), d = r - aurora_shoreAt(az);
  if (d < 0.0) {
    float ice = aurora_ice(q, d);
    if (ice < 0.0) discard_fragment();
    // grey and wet at the rim, dusted with snow further in
    float dust = sstep(0.0, 0.05, ice) * (0.55 + 0.45 * vnoise(q * 0.5));
    return aurora_paint(0.30 + 0.66 * dust, float3(0, 1, 0), 0.9, in.p, 0.0);
  }
  float e = max(0.25, r * 0.0020);
  float h0 = aurora_ground(q, 9);
  float3 N = normalize(float3(h0 - aurora_ground(q + float2(e, 0), 9), e, h0 - aurora_ground(q + float2(0, e), 9)));
  float steep = 1.0 - N.y;
  float snow = 1.0;
  float ao = 1.0;
  // the painted woods and the bare rock begin here and there up the slopes, not along a line
  float wild = sstep(1250.0, 2500.0, r + 1300.0 * (fbmN(q * 0.0017 + 9.0, 3) - 0.5));
  if (wild > 0.0) {
    // rock where it is too steep for snow, in ribs; woods on the lower slopes, thinning toward the bare tops
    float ribs = fbmN(float2(q.x * 0.010, h0 * 0.022) + q * 0.0016, 5);
    snow = 1.0 - 0.86 * sstep(0.10, 0.30, steep + 0.22 * (ribs - 0.5));
    float line = 250.0 + 170.0 * (fbmN(q * 0.0012 + 4.0, 3) - 0.5);
    float wood = sstep(line, line - 170.0, h0) * sstep(0.40, 0.60, 0.65 * fbmN(q * 0.0016 + 5.0, 3) + 0.35 * fbmN(q * 0.0060, 3));
    float tips = vnoise(float2(az * 900.0, h0 * 0.12)) * vnoise(float2(az * 1700.0, h0 * 0.23) + 7.0);
    snow = mix(0.95, mix(snow, 0.26 + 0.55 * tips, wood * 0.88), wild);
    ao = mix(0.86, 0.72 + 0.28 * aurora_ridged(q * 0.00033 + 1.7, 5) + 0.10 * (N.y - 0.8), wild);
  } else {
    snow = 0.93 + 0.07 * vnoise(q * 0.9);
    ao = mix(1.0, mix(0.86, 0.50, sstep(-0.36, -0.48, az)), sstep(4.0, 60.0, d));                 // it is dim between the trees
    // wet dark stones and ice where the water meets the snow
    snow *= mix(0.32, 1.0, sstep(0.04, 0.34, in.p.y));
  }
  // the light of the cabin's window on the snow in front of it
  float3 w = float3(G.z, 0.0, G.w) - in.p;
  float glow = 0.26 / (1.0 + dot(w.xz, w.xz) * 0.05) * step(r, 1000.0);
  return aurora_paint(snow, N, ao, in.p, glow);
}

// ---- spruces and boulders: the same few shapes set down many times. I: bearing, how far behind the waterline (m), size (m), turn
struct aurora_Mesh { float4 pos; float4 nrm; };   // pos.w snow, nrm.w how much sky it sees
struct aurora_TrOut { float4 pos [[position]]; float3 p; float3 n; float snow; float ao; };
vertex aurora_TrOut aurora_stand_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device aurora_Mesh* M [[buffer(0)]],
                                    const device float4* I [[buffer(1)]], constant float4& K [[buffer(2)]],
                                    constant float4& S [[buffer(5)]]) {
  aurora_Mesh m = M[vid];
  float4 t = I[iid];
  float r = aurora_shoreAt(t.x) + t.y;
  float2 q = float2(sin(t.x), -cos(t.x)) * r;
  float c = cos(t.w), s = sin(t.w);
  float3 l = m.pos.xyz * t.z, n = m.nrm.xyz;
  l = float3(l.x * c + l.z * s, l.y, l.z * c - l.x * s);
  n = float3(n.x * c + n.z * s, n.y, n.z * c - n.x * s);
  aurora_TrOut o;
  o.p = float3(q.x, max(aurora_ground(q, 3), -0.1) - K.x * t.z, q.y) + l;
  o.pos = aurora_landClip(o.p, S);
  o.n = n; o.snow = m.pos.w; o.ao = m.nrm.w;
  return o;
}
fragment aurora_LandOut aurora_tree_fs(aurora_TrOut in [[stage_in]], bool front [[front_facing]]) {
  float3 N = normalize(in.n);
  float g = vnoise(in.p.xy * 9.0 + in.p.z * 5.0);
  return aurora_paint(mix(0.055 + 0.04 * g, 0.72 + 0.10 * g, in.snow), normalize(N + float3(0.0, 0.9 * in.snow, 0.0)), in.ao, in.p, 0.0);
}
fragment aurora_LandOut aurora_stone_fs(aurora_TrOut in [[stage_in]]) {
  if (in.p.y < 0.0) discard_fragment();             // the rest is under water
  float3 N = normalize(in.n + 0.5 * (float3(vnoise3(in.p * 3.0), vnoise3(in.p * 3.0 + 7.0), vnoise3(in.p * 3.0 + 19.0)) - 0.5));
  float cap = sstep(0.24, 0.46, N.y + 0.25 * (vnoise3(in.p * 1.7) - 0.5));
  float rock = 0.10 + 0.10 * vnoise3(in.p * 5.0);
  return aurora_paint(mix(rock, 0.93, cap), normalize(mix(N, float3(0, 1, 0), cap * 0.4)), 0.55 + 0.45 * sstep(0.0, 0.8, in.p.y), in.p, 0.0);
}
// ---- the cabin: a box with a snowy roof. pos.w: 0 logs, 1 snow, 2 window, 3 its frame and the door
vertex aurora_TrOut aurora_cabin_vs(uint vid [[vertex_id]], const device aurora_Mesh* M [[buffer(0)]], constant float4x4& T [[buffer(1)]],
                                    constant float4& S [[buffer(5)]]) {
  aurora_TrOut o;
  float4 w = T * float4(M[vid].pos.xyz, 1.0);
  o.p = w.xyz;
  o.pos = aurora_landClip(o.p, S);
  o.n = (T * float4(M[vid].nrm.xyz, 0.0)).xyz;
  o.snow = M[vid].pos.w; o.ao = M[vid].nrm.w;
  return o;
}
fragment aurora_LandOut aurora_cabin_fs(aurora_TrOut in [[stage_in]]) {
  float m = in.snow, logs = 0.10 + 0.08 * abs(sin(in.p.y * 14.0));
  float bright = m < 0.5 ? logs : m < 1.5 ? 0.95 : m < 2.5 ? 0.0 : 0.03;
  return aurora_paint(bright, normalize(in.n), in.ao, in.p, m > 1.5 && m < 2.5 ? 1.0 : 0.0);
}
