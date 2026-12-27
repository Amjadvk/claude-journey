// Rainy window: the town outside. Painted once (RainTown.swift) into two pictures, sharp and blurred; put together small, once per
// picture on screen, for what is seen through the misted pane: with its discs of light, the cars and the leaf in front of the window.

struct RainTOut { float4 pos [[position]]; float3 w; float3 n; float2 uv; float mat [[flat]]; float id [[flat]]; float lit [[flat]]; float order [[flat]]; };
struct RainTwo { float4 day [[color(0)]]; float4 lamp [[color(1)]]; float near [[color(2)]]; };      // (near: 1 / metres)

vertex RainTOut rain_town_vs(const device RainV* V [[buffer(0)]], uint vid [[vertex_id]], constant float4& part [[buffer(1)]]) {
  RainV v = V[vid];
  RainTOut o;
  float3 p = v.pos.xyz;
  float w = -p.z;
  float2 full = (p.xy - RAIN_MID * w) / RAIN_HALF;
  o.pos = float4((full - part.xy * w) * part.zw, 1200.0 * (w - 2.0) / 1198.0, w);
  o.w = p; o.n = v.nrm.xyz; o.uv = v.uv.xy; o.mat = v.pos.w; o.id = v.nrm.w; o.lit = v.uv.z; o.order = v.uv.w;
  return o;
}

// how much monsoon air lies between us and there
inline float rain_haze(float3 p) { float d = length(p); return (1.0 - exp(-d / 330.0 - max(0.0, d - 60.0) / 420.0 * exp(-max(p.y + 4.0, 0.0) * 0.05))); }

fragment RainTwo rain_town_fs(RainTOut in [[stage_in]], constant RainLamp* L [[buffer(0)]], constant float4& K [[buffer(1)]]) {
  float3 p = in.w, V = normalize(-p), N = normalize(in.n);
  int m = int(in.mat + 0.5);
  RainTwo o; o.near = 1.0 / max(-p.z, 1.0);
  float dist = length(p), px = dist / (K.y);
  if (m == 5) {                        // a bulb
    o.day = float4(sqrt(float3(0.75)), 0.0);
    o.lamp = float4(sqrt(saturate(in.n * 1.0)), in.order);
    return o;
  }
  if (dot(N, V) < 0.0 && m != 0) N = -N;
  float3 alb = float3(0.2);
  float ao = 1.0, rough = 0.55, wet = 0.25, thin = 0.0, fine = saturate(0.05 / px);
  float3 wn = N;
  if (m == 0) {
    float d = in.uv.x, e = 3.0 + (vnoise(p.xz * 0.7) - 0.5) * 0.7, n = fbmN(p.xz * 0.45, 4), g = fbmN(p.xz * 3.1, 3);
    float3 grass = mix(float3(0.055, 0.105, 0.030), float3(0.115, 0.160, 0.050), n) * (0.6 + 0.8 * g) * mix(1.0, 0.62 + 0.76 * vnoise(p.xz * float2(26.0, 11.0)), saturate(0.03 / px)), soil = mix(float3(0.20, 0.085, 0.045), float3(0.14, 0.075, 0.045), g);
    alb = mix(soil, grass, sstep(e + 0.4, e + 2.4, d + (n - 0.5) * 2.5));
    float road = sstep(e + 0.25, e - 0.15, d);
    alb = mix(alb, float3(0.052, 0.054, 0.058) * (0.8 + 0.4 * g), road);
    // the road: worn tracks full of water, rough ridges between them
    float pud = sstep(0.42, 0.62, fbmN(p.xz * float2(0.55, 0.32) + 4.0, 3) + 0.18 * sin(d * 3.4)) ;
    wet = mix(0.10, 0.55 + 0.45 * pud, road);
    rough = mix(0.7, mix(0.36, 0.17, pud), road);
    float2 r = float2(vnoise(p.xz * 5.0), vnoise(p.xz * 5.0 + 9.0)) - 0.5;
    wn = normalize(N + float3(r.x, 0.0, r.y) * mix(0.30, mix(0.10, 0.025, pud), road));
    ao = 1.0 - 0.45 * sstep(1.5, 0.0, abs(d - e - 0.5));
  } else if (m == 1) {
    float h = fract(in.id * 5.0);
    alb = h < 0.34 ? float3(0.62, 0.58, 0.49) : h < 0.52 ? float3(0.56, 0.38, 0.17) : h < 0.68 ? float3(0.27, 0.42, 0.50) : h < 0.84 ? float3(0.52, 0.27, 0.19) : float3(0.36, 0.48, 0.36);
    if (in.id < 0.08) alb = float3(0.26, 0.21, 0.17);
    float s = fbmN(float2(in.uv.x * 1.7 + in.id * 40.0, in.uv.y * 0.35), 3), f = fbmN(in.uv * 2.2 + in.id * 17.0, 3);
    alb *= 0.80 + 0.28 * f;
    alb = mix(alb, alb * float3(0.42, 0.44, 0.40), sstep(0.42, 0.72, s) * 0.75);                         // where the rain has run down for years
    alb = mix(alb, float3(0.13, 0.085, 0.06), sstep(0.9, 0.1, in.uv.y - 0.2 + 0.7 * f) * 0.6);           // and splashed up
    ao = 0.62 + 0.38 * sstep(2.9, 2.1, fmod(max(in.uv.y, 0.0), 3.0));
  } else if (m == 2) {
    // rows of clay tiles, each its own shade, moss in the wet places
    float2 t = float2(in.uv.x / 0.26, in.uv.y / 0.34), i = floor(t), f = t - i;
    float h = hash2i(int2(i) + int2(int(in.id * 900.0), 3)), row = f.y;
    alb = mix(float3(0.30, 0.105, 0.055), float3(0.40, 0.17, 0.09), h) * mix(1.0, 0.75 + 0.5 * in.id, 0.8);
    alb = mix(alb, float3(0.10, 0.10, 0.045), sstep(0.50, 0.75, fbmN(in.uv * 0.8 + in.id * 30.0, 4)) * 0.75);
    float shade = mix(1.0, (0.55 + 0.45 * sstep(0.0, 0.30, row)) * (0.72 + 0.28 * sin(3.14159 * f.x)), saturate(0.17 / px - 0.6));
    alb *= shade; rough = 0.42; wet = 0.55;
    wn = normalize(N + float3(cos(3.14159 * f.x), 0.0, 0.0) * 0.30 * fine);
  } else if (m == 3) {
    float h = in.id;
    alb = mix(float3(0.040, 0.082, 0.020), float3(0.105, 0.150, 0.040), h) * (0.65 + 0.5 * in.uv.x);
    alb = h > 0.5 && in.uv.y > 0.0 ? alb * (0.9 + 0.35 * in.uv.y) : alb;
    ao = 0.40 + 0.60 * saturate(0.45 + 0.55 * N.y); rough = 0.40; wet = 0.35; thin = 0.5;
  } else if (m == 4) {
    alb = in.id > 0.4 ? float3(0.15, 0.12, 0.095) : float3(0.055, 0.042, 0.034); rough = 0.5;
  } else if (m == 6) {
    // a window: a wooden cross, dark glass or a lit room behind a curtain
    float2 q = in.uv;
    float bar = max(sstep(0.055, 0.035, abs(q.x - 0.5)), max(sstep(0.04, 0.025, abs(q.y - 0.62)), max(sstep(0.93, 0.95, q.x), sstep(0.07, 0.05, q.x))));
    float grille = sstep(0.030, 0.018, abs(fract(q.x * 7.0) - 0.5) / 7.0) * step(q.y, 0.60) * saturate(0.03 / px);
    bar = max(bar, grille * 0.8);
    alb = mix(float3(0.035, 0.042, 0.045), float3(0.09, 0.06, 0.04), bar); wet = mix(0.9, 0.2, bar); rough = 0.12;
    float3 c = in.id < 0.80 ? float3(1.0, 0.60, 0.27) : float3(0.66, 0.92, 1.0);
    float cur = 0.55 + 0.45 * sin(q.x * 38.0 + 3.0 * sin(q.y * 2.0)), open = sstep(0.10 + 0.25 * in.id, 0.16 + 0.25 * in.id, abs(q.x - 0.5));
    float room = mix(0.55 + 0.5 * exp(-dot(q - float2(0.5, 0.85), q - float2(0.5, 0.85)) * 9.0), 0.40 + 0.25 * cur, open);
    o.day = float4(0.0); o.lamp = float4(0.0, 0.0, 0.0, in.order);
    if (in.lit > 0.5) {
      // (by day it is a dark pane like the others, as far into the mist as its wall)
      float air = rain_haze(p);
      o.day = float4(sqrt(alb * 0.5 * (1.0 - air)), saturate(0.07 * (1.0 - bar) * (1.0 - air) + air * 0.86));
      o.lamp.rgb = sqrt(c * room * (1.0 - 0.88 * bar) * 0.40);
      return o;
    }
  } else if (m == 7) {
    alb = mix(float3(0.20, 0.21, 0.22), float3(0.22, 0.12, 0.07), sstep(0.45, 0.70, fbmN(in.uv * 1.3, 4))); rough = 0.35; wet = 0.7;
    float r = sin(in.uv.x * 6.2831 / 0.22); alb *= 0.8 + 0.2 * r; wn = normalize(N + float3(cos(in.uv.x * 6.2831 / 0.22) * 0.35 * fine, 0.0, 0.0));
  } else if (m == 8) {
    float h = fract(in.id * 7.3);
    alb = mix(float3(0.42, 0.36, 0.28), mix(float3(0.50, 0.33, 0.20), float3(0.30, 0.42, 0.42), step(0.5, h)), 0.30 + 0.25 * h);
    float2 q = in.uv * float2(2.6, 2.0); float2 f = abs(fract(q) - 0.5);
    alb *= mix(1.0, 0.55 + 0.45 * sstep(0.12, 0.26, max(f.x, f.y)), fine) * (0.7 + 0.5 * fbmN(in.uv * 0.9, 3));
    ao = 0.55 + 0.45 * saturate(N.z + N.y);
  } else {                                // far hills
    float t = fbmN(p.xy * float2(0.045, 0.09) + in.id * 9.0, 4);
    alb = float3(0.045, 0.075, 0.045) * (0.55 + 0.9 * t); wet = 0.0;
  }

  // the sky: a big soft light from above, a little more of it from over the open valley on the right
  float up = saturate(0.5 + 0.5 * wn.y);
  float light = mix(0.30, 1.0, up) * (0.82 + 0.25 * saturate(dot(wn, normalize(float3(0.6, 0.5, 0.5)))));
  float3 c = alb * light * ao;
  if (m == 3) c *= 1.15 + 0.35 * thin * (1.0 - up);        // (wet leaves let some of the sky through)
  float fr = pow(1.0 - saturate(dot(wn, V)), 5.0), mirror = wet * (0.03 + 0.97 * fr) * (m == 0 ? 0.62 : m == 3 ? 0.13 : 0.45);
  float haze = m == 9 ? 0.60 + 0.13 * in.id * 3.0 + 0.20 * exp(-max(p.y / -p.z - 0.02, 0.0) * 30.0) : rain_haze(p);
  o.day = float4(sqrt(saturate(c * (1.0 - haze))), saturate(mirror * (1.0 - haze) + haze * 0.86));

  // its own lamps: soft on walls and leaves, long and bright on the wet road
  float3 sum = float3(0.0); float who = 0.0, all = 1e-5;
  int n = int(K.x);
  for (int i = 0; i < n; i++) {
    float3 d = L[i].at.xyz - p;
    float d2 = dot(d, d), pw = max(L[i].col.r, L[i].col.b);
    if (d2 > pw * 90.0 && m != 0) continue;
    if (d2 > 5000.0) continue;
    float3 l = d * rsqrt(d2);
    float nl = dot(wn, l), df = saturate(mix(nl, nl * 0.5 + 0.5, 0.15 + thin * 0.5)) * 0.32, sp = wet > 0.12 && nl > 0.0 ? rain_ggx(wn, V, l, rough, 0.03) * wet : 0.0;
    float3 e = L[i].col.rgb / (d2 + 0.35) * (alb * ao * df + min(sp, 6.0) * 0.8);
    sum += e;
    float w = max(e.r, e.b); w *= sqrt(w); who += L[i].col.w * w; all += w;
  }
  // and what they light in the wet air
  o.lamp = float4(sqrt(saturate(sum * (1.0 - 0.75 * haze) * 0.25)), saturate(who / all));
  return o;
}

// the sky behind it all: slow heavy cloud, only its shape (its colour is the hour's)
fragment RainTwo rain_townsky_fs(FSOut in [[stage_in]], constant float4& part [[buffer(2)]]) {
  float2 c = (in.ndc / part.zw + part.xy) * RAIN_HALF + RAIN_MID;
  float2 q = float2(c.x * 2.2, (c.y + 0.12) * 6.5);
  float w = fbmN(q * 0.8 + 3.0, 3), n = fbmN(q + float2(w * 1.6, w * 0.8) + 11.0, 5);
  RainTwo o;
  o.day = float4(0.0, 0.0, 0.0, 0.74 + 0.26 * sstep(0.30, 0.72, n));
  o.lamp = float4(0.0); o.near = 0.0;
  return o;
}

// out of focus: the average over a disc
kernel void rain_soften(texture2d<float> day [[texture(0)]], texture2d<float> lamp [[texture(1)]], texture2d<float, access::write> dayOut [[texture(2)]],
                        texture2d<float, access::write> lampOut [[texture(3)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  float2 uv = (float2(id) + 0.5) / float2(1024.0, 512.0);
  float3 a = float3(0.0), b = float3(0.0); float sky = 0.0;
  for (int i = 0; i < 64; i++) {
    float r = sqrt((float(i) + 0.5) / 64.0), t = float(i) * 2.399963;
    float2 q = uv + float2(cos(t), sin(t)) * r * 0.015 / (2.0 * RAIN_HALF);
    float4 x = day.sample(rainTown, q, level(3.0)), y = lamp.sample(rainTown, q, level(3.0));
    a += x.rgb * x.rgb; sky += x.a; b += min(y.rgb * y.rgb, 0.12);          // (the lamps themselves come as discs)
  }
  dayOut.write(float4(sqrt(a / 64.0), sky / 64.0), id);
  lampOut.write(float4(sqrt(b / 64.0), 1.0), id);
}

// ------------------------------------------------------------------ once per picture: the town through the misted pane
fragment float4 rain_soft_fs(FSOut in [[stage_in]], constant RainU& U [[buffer(2)]], constant RainCar* cars [[buffer(5)]], texture2d<float> day [[texture(0)]], texture2d<float> lamp [[texture(1)]], texture2d<float> dist [[texture(2)]]) {
  float2 uv = ndcToUV(in.ndc), c = in.ndc * RAIN_HALF + RAIN_MID;
  // (out of focus nobody can tell which lamp lights which wall: as many of them as are on)
  float3 l = lamp.sample(linClamp, uv).rgb;
  float4 a = day.sample(linClamp, uv);
  float3 b = rain_beams(c, rain_near(c, 5.2, dist), cars) * 0.7;
  return float4(rain_townLight(a, l * l * 4.0 * U.lights.x * mix(0.35, 1.0, saturate(U.lights.y)) * saturate(U.lights.z) + a.rgb * a.rgb * b, c, U), 1.0);
}

// The same half as blurred: what is seen while the glass clears or mists over again.
fragment float4 rain_half_fs(FSOut in [[stage_in]], constant RainU& U [[buffer(2)]], constant RainCar* cars [[buffer(5)]], texture2d<float> day [[texture(0)]], texture2d<float> lamp [[texture(1)]], texture2d<float> dist [[texture(2)]]) {
  float2 uv = ndcToUV(in.ndc) * float2(1.0, 1.0), c = in.ndc * RAIN_HALF + RAIN_MID;
  float4 a = float4(0.0); float3 b = float3(0.0);
  for (int i = 0; i < 9; i++) {
    float r = sqrt(float(i) / 8.0), t = float(i) * 2.399963; float2 q = uv + float2(cos(t), sin(t)) * r * 0.0050 / (2.0 * RAIN_HALF);
    a += day.sample(rainTown, q, level(2.6)); b += min(rain_lamps(lamp.sample(rainTown, q, level(2.6)), U), 0.16);
  }
  a /= 9.0;
  return float4(rain_townLight(a, b / 9.0 + a.rgb * a.rgb * rain_beams(c, rain_near(c, 2.0, dist), cars), c, U), 1.0);
}

struct RainDOut { float4 pos [[position]]; float2 q; float3 col; float aa; float tall; float core; };
inline RainDOut rain_disc(uint vid, float2 c, float r, float tall, float3 col) {
  float2 k = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0) * 1.12;
  RainDOut o;
  o.pos = float4((c + k * float2(r, r * tall) - RAIN_MID) / RAIN_HALF, 0.0, 1.0);
  o.q = k; o.col = col; o.aa = 0.0036 / r; o.tall = tall; o.core = 0.0;
  return o;
}
// every lamp a soft disc with a warm heart; the street lamps also as a long smear on the wet road
vertex RainDOut rain_lampdisc_vs(uint vid [[vertex_id]], uint i [[instance_id]], constant RainLamp* L [[buffer(0)]], constant RainU& U [[buffer(2)]], constant float4& T [[buffer(3)]]) {
  RainLamp l = L[i];
  float2 c = l.at.xy / -l.at.z;
  float far = -l.at.z, size = l.at.w, on = rain_on(l.col.w, U);
  float h = hash2i(int2(int(i), 5)), r = U.lights.w * 0.024 * (0.50 + 0.42 * size) * (0.80 + 0.36 * h) * mix(1.12, 0.72, sstep(40.0, 170.0, far));
  // (some neon trembles a little; everything else burns still)
  on *= h > 0.9 ? 0.90 + 0.10 * sin(T.x * (2.0 + 3.0 * h)) * sin(T.x * 0.7) : 0.97 + 0.03 * sin(T.x * (0.5 + h) + h * 40.0);
  float3 col = l.col.rgb / max(l.col.r, max(l.col.g, l.col.b)); col = pow(col, 1.25);
  float b = size * size * (0.14 + 0.42 * h * h) * sqrt(60.0 / max(far, 30.0)) * exp(-far / 420.0) * pow(0.024 / r, 1.4);
  // the lamps close by have a white-hot heart
  RainDOut o = rain_disc(vid, c, r, 1.0, col * (on * b)); o.core = sstep(95.0, 45.0, far) * sstep(0.60, 0.95, size);
  return o;
}
// the lamps of the cars: two discs, and one long smear below them; hidden with what they belong to
vertex RainDOut rain_cardisc_vs(uint vid [[vertex_id]], uint i [[instance_id]], constant RainU& U [[buffer(2)]], constant RainCar* cars [[buffer(5)]], texture2d<float> dist [[texture(2)]]) {
  constant RainCar& R = cars[i / 3];
  uint part = i % 3;
  float w = max(R.lamp2.x, 1.0), r = 0.020 * U.lights.w * (0.7 + 4.0 / w), head = sstep(-0.05, 0.05, R.lamp2.y);
  float2 a = R.lamp.xy, b = R.lamp.zw, c = part == 0 ? a : part == 1 ? b : (a + b) * 0.5 - float2(0.0, 3.2 * r + 0.7 / w);
  float seen = part == 2 ? 1.0 - 0.5 * (rain_hidden(a, w, 3.0, dist) + rain_hidden(b, w, 3.0, dist)) : 1.0 - rain_hidden(c, w, 3.0, dist);
  // (a single lamp in its middle comes as two halves of one)
  float one = sstep(0.0004, 0.0, abs(a.x - b.x) + abs(a.y - b.y)) * 0.42;
  float3 col = mix(float3(1.0, 0.16, 0.08) * 0.55, float3(1.0, 0.80, 0.52) * (0.25 + 1.2 * pow(saturate(R.lamp2.y), 1.5)), head) * (R.at.w * R.lamp2.z * (0.12 + 0.88 * R.lamp2.z) * seen * exp(-w / 300.0) * (1.0 - one));
  return rain_disc(vid, c, part == 2 ? r * 1.15 : r, part == 2 ? 3.0 : 1.0, col * (part == 2 ? 0.16 : 0.9));
}
fragment float4 rain_disc_fs(RainDOut in [[stage_in]]) {
  float d = length(in.q);
  float a = in.tall > 1.5 ? exp(-dot(in.q, in.q) * 3.2) : sstep(1.0 + in.aa, 1.0 - in.aa, d) * (mix(0.86, 0.60, in.core) + 0.20 * d * d * d + 0.30 * exp(-d * d * 4.0) + 3.0 * in.core * exp(-d * d * 7.0));
  return float4(in.col * a * mix(float3(1.0), float3(1.0, 1.08, 1.25), in.core * exp(-d * d * 7.0)), 0.0);
}

// the leaf that hangs close outside the glass: dark, soft, nodding under the drops
struct RainLeafOut { float4 pos [[position]]; float2 q; };
inline float2 rain_leafAt(float2 k, constant RainU& U) {
  // k.x along it 0..1, k.y across it -1..1; it comes in at the top right and hangs down to the left
  float bend = 0.55 + 0.30 * U.leaf.y, a = 3.35 + 0.10 * U.leaf.x + bend * k.x * k.x;
  float2 root = float2(0.20 + 0.24 * U.leaf.z, 0.205 + 0.05 * min(U.leaf.w, 1.0)) + max(U.leaf.w - 1.0, 0.0) * float2(0.25, 0.42);
  if (k.x < 0.0) {                     // its stalk goes on where the rib ends and curves up out of sight
    float s = -k.x, b = 3.35 + 0.10 * U.leaf.x; float2 back = -float2(cos(b), sin(b)), t = normalize(back * 0.34 + float2(0.0, 1.10 * s));
    return root + back * s * 0.34 + float2(0.0, 0.55 * s * s) + float2(t.y, -t.x) * k.y * 0.052;
  }
  float2 along = float2(cos(3.35 + 0.10 * U.leaf.x + bend * 0.45 * k.x), sin(3.35 + 0.10 * U.leaf.x + bend * 0.45 * k.x));
  float2 side = float2(-sin(a), cos(a));
  return root + along * k.x * 0.34 + side * k.y * 0.052;
}
vertex RainLeafOut rain_leaf_vs(uint vid [[vertex_id]], constant RainU& U [[buffer(2)]]) {
  float x = float(vid >> 1) / 31.0 * 2.15 - 1.15, y = float(vid & 1) * 2.0 - 1.0;
  RainLeafOut o;
  o.pos = float4((rain_leafAt(float2(x, y * 1.4), U) - RAIN_MID) / RAIN_HALF, 0.0, 1.0);
  o.q = float2(x, y * 1.4);
  return o;
}
fragment float4 rain_leaf_fs(RainLeafOut in [[stage_in]], constant RainU& U [[buffer(2)]]) {
  float x = in.q.x, y = in.q.y, wide = max(pow(max(sin(3.14159 * pow(saturate(x), 0.72)), 0.0), 0.62), 0.07);
  float tear = 0.0;
  for (int i = 0; i < 3; i++) { float at = 0.30 + 0.21 * float(i) + 0.05 * hash2i(int2(i, 3)), s = i % 2 == 0 ? 1.0 : -1.0; tear = max(tear, sstep(0.075, 0.0, abs(x - at + 0.07 * y * s)) * sstep(0.10, 0.9, y * s)); }
  if (x < 0.1) tear = 0.0;
  float a = sstep(0.40, -0.34, abs(y) - wide) * (1.0 - 0.8 * tear) * sstep(1.0, 0.80, x);
  // lit from behind: greener between the veins, dark along the rib
  float vein = 0.95 + 0.05 * sin((x * 34.0 - abs(y) * 7.0)), rib = exp(-y * y * 90.0);
  float3 c = U.skyLo.rgb * (float3(0.062, 0.098, 0.036) * vein + 0.030) * (1.0 - 0.45 * rib);
  c += U.amb.rgb * float3(0.02, 0.035, 0.014);
  return float4(c * a, a * 0.96);
}

// ------------------------------------------------------------------ the cat on the roof opposite
inline float rain_sdSeg(float2 p, float2 a, float2 b) {
  float2 pa = p - a, ba = b - a;
  float h = saturate(dot(pa, ba) / dot(ba, ba));
  return length(pa - ba * h);
}
inline float rain_sdEll(float2 p, float2 r) { return (length(p / r) - 1.0) * min(r.x, r.y); }

// signed distance of a small cat in body units (1 = about a body length), feet on y = 0, facing +x
inline float rain_catSD(float2 u, float sit, float walk, float turn) {
  // body: long and low when walking, an upright pear when sitting
  float2 bc = mix(float2(0.0, 0.36), float2(-0.06, 0.36), sit);
  float2 br = mix(float2(0.42, 0.16), float2(0.22, 0.34), sit);
  float d = rain_sdEll(u - bc, br);
  // chest when sitting
  d = min(d, rain_sdEll(u - float2(0.06, 0.52) * sit - float2(0.0, 0.36) * (1.0 - sit), mix(float2(0.01), float2(0.13, 0.22), sit)));
  // head + ears, turning toward us while sitting
  float2 hc = mix(float2(0.50, 0.56), float2(0.10 - 0.06 * turn, 0.86), sit);
  float hr = 0.15;
  d = min(d, length(u - hc) - hr);
  float ex = mix(0.07, 0.085, turn);
  float2 e1 = hc + float2(-ex + 0.02 * (1.0 - turn), 0.10), e2 = hc + float2(ex + 0.02 * (1.0 - turn), 0.10);
  d = min(d, rain_sdSeg(u, e1, e1 + float2(-0.01, 0.08)) - 0.032);
  d = min(d, rain_sdSeg(u, e2, e2 + float2(0.01, 0.08)) - 0.032);
  // legs: walking cycle, or the front legs straight down when sitting
  float lw = 0.055;
  float legs = 1e9;
  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    float x = (i < 2 ? -0.30 : 0.26) + (i % 2 == 0 ? 0.0 : 0.07);
    float sw = 0.09 * sin(walk + fi * 1.6 + (i < 2 ? 0.0 : 3.14));
    float lift = 0.03 * max(0.0, cos(walk + fi * 1.6 + (i < 2 ? 0.0 : 3.14)));
    legs = min(legs, rain_sdSeg(u, float2(x, 0.30), float2(x + sw, lift)) - lw);
  }
  float front = min(rain_sdSeg(u, float2(0.10, 0.50), float2(0.10, 0.0)), rain_sdSeg(u, float2(0.17, 0.50), float2(0.17, 0.0))) - 0.05;
  d = min(d, mix(legs, front, sit));
  // tail: up and curled when walking, wrapped along the roof when sitting
  float2 t0 = mix(float2(-0.38, 0.42), float2(-0.22, 0.06), sit);
  float2 t1 = mix(float2(-0.60, 0.56), float2(0.05, 0.035), sit);
  float2 t2 = mix(float2(-0.66 + 0.04 * sin(walk * 0.3), 0.74), float2(0.28 + 0.04 * sin(walk * 0.21), 0.05 + 0.04 * max(0.0, sin(walk * 0.37))), sit);
  d = min(d, min(rain_sdSeg(u, t0, t1), rain_sdSeg(u, t1, t2)) - 0.05);
  return d;
}

inline float rain_catMask(float2 c, constant RainU& U, float soft) {
  float a = U.cat.w;
  if (a <= 0.001) return 0.0;
  const float S = 0.0160;     // a body length (tangents)
  float2 u = (c - U.cat.xy) / S;
  if (abs(u.x) > 1.2 || u.y < -0.4 || u.y > 1.4) return 0.0;
  float d = rain_catSD(u, U.cat.z, U.cat2.x, U.cat2.y);
  float s = soft / S;
  return (1.0 - sstep(-s, s, d)) * a;
}


// ------------------------------------------------------------------ and now and then on our own sill, close behind the glass
inline float rain_blend(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
inline float rain_ear(float2 p, float2 a, float2 b) { float2 pa = p - a, ba = b - a; float h = saturate(dot(pa, ba) / dot(ba, ba)); return length(pa - ba * h) - mix(0.062, 0.006, h); }
// signed distance to it in its own size (1 = nose to tail, or a sitting cat's height), paws on y = 0, facing +x
inline float rain_nearCatSD(float2 u, float sit, float walk, float turn, float t) {
  // one cat: every part of it has a place for walking (long and low, the tail up) and one for sitting (a pear, the tail over the edge of the sill)
  float k = sit, beat = 1.0 - k;
  float d = rain_blend(rain_sdEll(u - mix(float2(-0.17, 0.40), float2(-0.06, 0.24), k), mix(float2(0.28, 0.185), float2(0.275, 0.25), k)),
                       rain_sdEll(u - mix(float2(0.16, 0.41), float2(0.045, 0.47), k), mix(float2(0.26, 0.180), float2(0.175, 0.27), k)), mix(0.12, 0.16, k));
  float2 h = mix(float2(0.49, 0.545 + 0.012 * sin(walk * 2.0)), float2(mix(0.120, 0.075, turn), 0.790), k);
  d = rain_blend(d, rain_sdSeg(u, mix(float2(0.28, 0.46), float2(0.05, 0.60), k), h) - mix(0.105, 0.115, k), 0.10);
  d = rain_blend(d, rain_sdEll(u - h, mix(float2(0.150, 0.130), float2(0.178, 0.150), k)), 0.07);
  d = rain_blend(d, rain_sdEll(u - h - float2(0.13 * (1.0 - turn * k), -0.042), float2(0.072, 0.053)), 0.055);
  float2 e0 = mix(float2(-0.060, 0.072), float2(-0.092, 0.085), k), e1 = mix(float2(0.050, 0.080), float2(0.092, 0.085), k);
  d = rain_blend(d, min(rain_ear(u, h + e0, h + e0 + mix(float2(-0.032, 0.098), float2(-0.046, 0.120), k)), rain_ear(u, h + e1, h + e1 + mix(float2(0.016, 0.100), float2(0.042, 0.120), k))), 0.025);
  for (int i = 0; i < 4; i++) {
    float f = walk + float(i) * 1.6 + (i < 2 ? 0.0 : 3.14), x = (i < 2 ? -0.32 : 0.25) + (i % 2 == 0 ? 0.0 : 0.07);
    float2 up = mix(float2(x, 0.33), i < 2 ? float2(-0.12, 0.18) : float2(0.12, 0.40), k), foot = mix(float2(x + 0.10 * sin(f), 0.035 * max(0.0, cos(f))), i < 2 ? float2(0.02, 0.045) : float2(0.150, 0.0), k);
    d = rain_blend(d, rain_sdSeg(u, up, foot) - 0.060, 0.055);
  }
  float s = 0.10 * sin(t * 0.9) + 0.05 * sin(t * 2.3), q = 0.05 * sin(walk * 0.5) * beat;
  float2 t0 = mix(float2(-0.38, 0.45), float2(-0.25, 0.07), k), t1 = mix(float2(-0.49, 0.53), float2(-0.44, 0.045), k), t2 = mix(float2(-0.56, 0.63), float2(-0.57, 0.10 + 0.4 * s), k), t3 = mix(float2(-0.53 + q, 0.78), float2(-0.62 - 0.2 * s, 0.20 + s), k);
  return rain_blend(d, min(min(rain_sdSeg(u, t0, t1), rain_sdSeg(u, t1, t2)), rain_sdSeg(u, t2, t3)) - 0.050, 0.05);
}
constant float RAIN_CAT = 0.285, RAIN_LEDGE = -0.095;       // how tall it is, and how far behind the glass the sill outside runs (metres)
// rgb what it looks like there (against the light, a little of the lamp on its fur), a how much it hides. blur: metres
inline float4 rain_nearCat(float3 p, float3 d, float blur, constant RainU& U, float t) {
  if (U.near.w <= 0.001) return float4(0.0);
  float3 h = p + d * (RAIN_LEDGE / min(d.z, -0.05));
  float2 u = float2(U.near.x - h.x, h.y - 0.012) / RAIN_CAT;
  if (abs(u.x) > 1.0 || u.y > 1.25) return float4(0.0);
  float fur = (vnoise(float2(u.x * 60.0 + u.y * 25.0, u.y * 38.0)) - 0.5) * 0.020;
  float s = blur / RAIN_CAT, k = rain_nearCatSD(u, U.near.z, U.near.y, U.cat2.y, t), a = sstep(s, -s, k + fur * (1.0 - sstep(0.004, 0.03, s))) * U.near.w;
  if (a < 0.002) return float4(0.0);
  float edge = sstep(-0.075, 0.0, k), sharp = 1.0 - sstep(0.008, 0.035, s);
  float bars = 0.5 + 0.5 * sin(u.y * 44.0 + 7.0 * vnoise(u * 7.0) + u.x * 9.0);
  float3 coat = mix(float3(0.15, 0.115, 0.085), float3(0.055, 0.045, 0.040), bars * 0.7) * (0.8 + 0.5 * vnoise(u * float2(90.0, 45.0)));
  float3 c = coat * (U.room.rgb * (0.55 + 2.2 * U.room.w) + RAIN_LAMPC * U.lamp.w * 0.12 + U.sky.rgb * 0.13) + U.skyLo.rgb * (0.035 + 0.16 * edge * edge) * float3(0.95, 0.9, 0.8);
  // after dark: black against the lights, and they catch in the fur all round it
  float night = U.lights.x * saturate(U.lights.z) * sstep(0.5, 0.1, U.sky.g);
  c = mix(c, c * 0.30, night) + float3(1.0, 0.74, 0.42) * night * 0.075 * sstep(-0.085, 0.01, k) * sstep(0.15, 0.95, u.y) * (0.25 + 1.1 * vnoise(u * float2(5.0, 4.0) + 3.0));
  // it looks in at us for a while
  float look = U.near.z * U.cat2.y * sharp;
  if (look > 0.01) {
    float2 e = u - float2(0.075, 0.800); e.x = abs(e.x) - 0.072; float o = sstep(0.004, -0.004, length(e * float2(1.0, 1.25)) - 0.031), pupil = sstep(0.004, -0.004, abs(e.x) * 2.2 + abs(e.y) * 0.5 - 0.014);
    c = mix(c, (U.room.rgb + U.sky.rgb * 0.5 + RAIN_LAMPC * U.lamp.w * 0.06 + night * 0.55) * float3(0.62, 0.60, 0.22) * (1.0 - 0.95 * pupil), o * look);
    float2 n = u - float2(0.075, 0.742); c = mix(c, float3(0.30, 0.13, 0.11) * U.room.rgb, sstep(0.004, -0.004, abs(n.x) + max(n.y, -n.y * 1.4) - 0.016) * look);
  }
  return float4(c, a);
}
