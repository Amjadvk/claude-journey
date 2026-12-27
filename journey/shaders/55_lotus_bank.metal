// Koi Pond: the far side. Broad worn steps with moss in their joints, the frangipani, palms in the mist, the bathing house, brass lamps.

struct LotusBankOut { float4 pos [[position]]; float3 w; float3 n; float4 uv; float3 lamp; float mat [[flat]]; float side [[clip_distance]] [1]; };
struct LotusBankIn { float3 w; float3 n; float4 uv; float3 lamp; float mat [[flat]]; };
// kinds: 0 stone, 1 ferns and moss tufts, 2 frangipani bark, 3 its leaves, 4 its flowers, 5 palm trunk, 6 palm fronds, 7 roof tiles, 8 wood and plaster, 9 brass, 10 clay
vertex LotusBankOut lotus_bank_vs(const device LotusVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant LotusLamps& M [[buffer(5)]], const device uint4* near [[buffer(6)]]) {
  LotusVert v = V[vid];
  LotusBankOut o;
  o.w = v.pos.xyz; o.n = v.nrm.xyz; o.uv = v.uv; o.mat = v.pos.w;
  float sway = v.nrm.w;
  if (sway > 0.0) {
    float t = L.air.w, a = 0.35 + 0.65 * L.air.z;
    o.w += float3(sin(t * 0.42 + o.w.x * 0.35 + o.w.z * 0.2) + 0.35 * sin(t * 0.93 + o.w.x * 0.8), 0.30 * sin(t * 0.6 + o.w.x * 0.7), 0.5 * sin(t * 0.47 + o.w.z)) * (sway * 0.048 * a);
    o.w.y += sin(t * 1.2 + dot(o.w, float3(2.0, 1.5, 1.7))) * sway * 0.005 * a;
  }
  o.lamp = lotus_lampsNear(o.w, o.n, near[vid], M, L, o.mat < 0.5 ? 0.15 : 0.7);
  o.pos = lotus_place(o.w, C, L);
  o.side[0] = lotus_side(o.w.y, L);
  return o;
}
fragment float4 lotus_bank_fs(LotusBankIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.w);
  int m = int(in.mat + 0.5);
  in.uv.zw = saturate(in.uv.zw); in.lamp = max(in.lamp, 0.0);          // (just outside a thin blade these run far past their ends: single bright dots)
  if (m == 1 || m == 3 || m == 4 || m == 6) in.uv.xy = clamp(in.uv.xy, -1.0, 2.0);
  float wet = L.amb.w, ao = 1.0, shine = 0.0, gloss = 20.0, through = 0.0, wrap = 0.12;
  float3 col = 0.1, glow = 0.0;
  if (m == 0) {
    // granite worn by feet; the riser in its own shade, moss from the joints, streaks where water runs down
    float2 p = in.uv.xy;
    float4 a = noise.sample(lotusTileFast, p * 0.33 + in.uv.w * 0.37), b = noise.sample(lotusTileFast, p * float2(1.4, 1.4) + in.uv.w);
    float2 e = float2(0.006, 0.0);
    float2 grad = float2(noise.sample(lotusTileFast, (p + e.xy) * 1.1).b - noise.sample(lotusTileFast, (p - e.xy) * 1.1).b, noise.sample(lotusTileFast, (p + e.yx) * 1.1).b - noise.sample(lotusTileFast, (p - e.yx) * 1.1).b);
    col = mix(float3(0.205, 0.172, 0.132), float3(0.315, 0.275, 0.215), a.r) * (0.74 + 0.52 * b.b) * (0.88 + 0.24 * fract(in.uv.w * 7.31));
    col *= 0.86 + 0.28 * b.a;
    float flat = saturate(N.y);
    float streak = noise.sample(lotusTileFast, float2(p.x * 0.8 + 0.06 * a.b, p.y * 0.35 + in.uv.w)).g * 0.7 + a.b * 0.3;
    col = mix(col, col * float3(0.36, 0.36, 0.33), (1.0 - flat) * sstep(0.40, 0.80, streak) * 0.62);
    // green and black where it stays damp: low down, in the joints, in the corner under the next step
    float joint = exp(-in.uv.z / 0.030), damp = saturate(1.0 - in.w.y / 0.55);
    float moss = sstep(0.50, 0.68, a.g * 0.55 + b.r * 0.35 + joint * 0.40 + damp * 0.16);
    float3 green = mix(float3(0.040, 0.070, 0.016), float3(0.105, 0.150, 0.030), b.b * 0.6 + b.a * 0.4);
    col = mix(col, green, moss * (0.55 + 0.35 * flat));
    col = mix(col, float3(0.32, 0.31, 0.25), sstep(0.66, 0.76, a.g * 0.4 + b.g * 0.6) * (1.0 - moss) * 0.35);
    ao = mix(0.40, 1.0, sstep(0.0, 0.020, in.uv.z)) * (1.0 - 0.45 * exp(-abs(in.uv.y) / 0.05) * flat);
    float line = sstep(0.10 + 0.05 * a.r, 0.02, in.w.y);                         // the wet foot of the lowest one
    col *= 1.0 - 0.55 * max(line, wet * 0.75); shine = 0.05 + 0.40 * max(line * 0.5, wet) * (1.0 - moss); gloss = mix(12.0, 70.0, wet);
    N = normalize(N + float3(grad.x, 0.0, -grad.y * flat) * (1.0 + moss) * 0.9 + float3(0.0, grad.y * (1.0 - flat), 0.0) * 0.9);
    if (L.bounce.w > 0.0) col = mix(col, float3(0.70, 0.74, 0.78), L.bounce.w * flat * sstep(0.30, 0.62, b.b + 0.2 * joint) * 0.85);
  } else if (m == 1) {
    col = mix(float3(0.045, 0.090, 0.018), float3(0.120, 0.185, 0.034), in.uv.x) * (0.8 + 0.4 * in.uv.w); through = 0.55; ao = 0.35 + 0.65 * in.uv.x; wrap = 0.4;
  } else if (m == 2) {
    float4 a = noise.sample(lotusTile, float2(in.uv.x * 1.0, in.uv.y * 1.3)), b = noise.sample(lotusTile, float2(in.uv.x * 2.0, in.uv.y * 5.0));
    col = mix(float3(0.150, 0.128, 0.105), float3(0.285, 0.262, 0.225), a.r) * (0.75 + 0.5 * b.b);
    col = mix(col, float3(0.070, 0.095, 0.035), sstep(0.55, 0.75, a.g) * 0.6); ao = in.uv.z; wrap = 0.3;
    N = normalize(N + (b.b - 0.5) * float3(0.4, 0.5, 0.4));
  } else if (m == 11) {                                      // the soft stem of a banana: old sheaths, green and straw
    float a = noise.sample(lotusTile, float2(in.uv.x * 1.5, in.uv.y * 0.35)).b;
    col = mix(float3(0.075, 0.105, 0.030), float3(0.215, 0.180, 0.085), sstep(0.30, 0.70, a)); ao = in.uv.z; wrap = 0.35;
  } else if (m == 3 || m == 6) {
    float y = in.uv.y, rib = sstep(0.09, 0.02, abs(in.uv.x));
    col = m == 3 ? mix(float3(0.040, 0.098, 0.022), float3(0.085, 0.150, 0.030), in.uv.w) : mix(float3(0.036, 0.075, 0.020), float3(0.105, 0.130, 0.036), in.uv.w);
    col *= 0.82 + 0.30 * y; col += rib * float3(0.05, 0.06, 0.02); through = m == 3 ? 0.95 : 0.6; ao = in.uv.z; wrap = 0.25; shine = 0.06; gloss = 24.0;
  } else if (m == 4) {
    col = mix(float3(0.86, 0.60, 0.10), float3(0.86, 0.82, 0.74), sstep(0.10, 0.52, in.uv.y)); through = 0.6; wrap = 0.5; ao = in.uv.z;
  } else if (m == 5) {
    float a = noise.sample(lotusTile, float2(in.uv.x, in.uv.y * 0.7)).b;
    col = mix(float3(0.13, 0.11, 0.085), float3(0.23, 0.20, 0.16), a) * (0.72 + 0.28 * sstep(0.1, 0.4, abs(fract(in.uv.y * 5.0) - 0.5))); wrap = 0.3;
  } else if (m == 7) {
    float2 q = in.uv.xy * float2(4.6, 3.4); float row = floor(q.y); q.x += fmod(row, 2.0) * 0.5;
    float h = hash2i(int2(floor(q.x), row)), round = abs(fract(q.x) - 0.5) * 2.0, low = fract(q.y);
    float a = noise.sample(lotusTile, in.uv.xy * 0.4).r, fine = saturate(0.35 / (fwidth(q.x) + 1e-4));
    col = mix(float3(0.235, 0.088, 0.045), float3(0.330, 0.150, 0.080), h) * (0.70 + 0.5 * a);
    col *= mix(0.8, (0.62 + 0.38 * sqrt(max(1.0 - round * round, 0.0))) * (0.55 + 0.45 * sstep(0.0, 0.22, low)), fine);
    col = mix(col, float3(0.080, 0.090, 0.042), sstep(0.50, 0.72, noise.sample(lotusTile, in.uv.xy * 0.55 + 0.4).g) * 0.7); shine = 0.25 * wet; gloss = 40.0;
  } else if (m == 8) {
    float a = noise.sample(lotusTile, in.uv.xy * float2(0.5, 0.5)).r, b = noise.sample(lotusTile, in.uv.xy * float2(0.9, 0.12)).g;
    col = in.uv.w > 0.5 ? mix(float3(0.46, 0.40, 0.31), float3(0.60, 0.55, 0.45), a) * (1.0 - 0.45 * sstep(0.45, 0.75, b)) : mix(float3(0.075, 0.045, 0.028), float3(0.135, 0.085, 0.050), a); ao = in.uv.z;
  } else if (m == 9) {
    float a = noise.sample(lotusTile, in.uv.xy * 3.0).r;
    col = mix(float3(0.42, 0.27, 0.075), float3(0.20, 0.15, 0.07), sstep(0.45, 0.7, a)); shine = 1.1; gloss = 30.0; ao = in.uv.z; wrap = 0.25;
  } else {
    float a = noise.sample(lotusTile, in.uv.xy * 2.0).r;
    col = mix(float3(0.26, 0.105, 0.050), float3(0.36, 0.17, 0.09), a) * (0.8 + 0.3 * a); ao = in.uv.z; wrap = 0.3;
  }
  bool leafy = m == 1 || m == 3 || m == 4 || m == 6;
  if (leafy && dot(N, V) < 0.0) N = -N;
  float d = dot(N, L.sun.xyz), sun = saturate((d + wrap) / (1.0 + wrap));
  if (!leafy || m == 6) {                                    // the crowns above let the sun through in spots, which wander as they sway
    float2 at = in.w.xz - L.sun.xz / max(L.sun.y, 0.30) * in.w.y + float2(0.05 * sin(L.air.w * 0.55), 0.0);
    float hole = noise.sample(lotusTile, at * 0.085 + 0.21).r * 0.55 + noise.sample(lotusTile, at * 0.30).r * 0.45;
    sun *= mix(0.22, 1.12, sstep(0.36, 0.56, hole));
  }
  float3 lit = L.sunCol.rgb * sun * (0.35 + 0.65 * ao) + mix(L.bounce.rgb, L.amb.rgb, 0.5 + 0.5 * N.y) * ao;
  float3 c = col * lit;
  c += col * through * L.sunCol.rgb * float3(1.25, 1.35, 0.45) * (saturate(-d + 0.12) * 0.65 * ao);
  float3 H = normalize(L.sun.xyz + V);
  float fr = pow(1.0 - saturate(dot(N, V)), 4.0);
  c += (L.sunCol.rgb * pow(saturate(dot(N, H)), gloss) * 0.7 + L.amb.rgb * (0.12 + fr)) * shine * ao * (m == 9 ? col * 2.0 : float3(0.5));
  c += col * in.lamp * (0.4 + 0.6 * ao) + glow;
  float4 air = lotus_air(in.w, C, L, noise);
  // the further into the morning mist, the nearer to its colour from the dark side, never paler than it
  if (L.hours.y > 0.0) c = mix(c, min(c, air.rgb / max(1.0 - air.w, 0.05) * 0.72), L.hours.y * sstep(0.2, 0.6, 1.0 - air.w));
  return float4(c * air.w + air.rgb, 1.0);
}
