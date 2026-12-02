// Rainy window: a cozy room at night, rain beading and running on the glass, a rain-blurred city beyond.
// World: sill top is y = 0, the glass is the plane z = 0 (opening |x| < RAIN_WX, 0 < y < RAIN_WY), room is +z.
// Cam: p0 = lamp position xyz, w intensity; p1 = (mascot x, z, shadow radius, rain amount);
//      p2 = (mug x, z, radius, cloud cover); p3 = (stars, bokeh size scale, drops amount, 0)
// RainLook (buffer 2): time of day and the rare moments, see Rain.swift

struct RainLook {
  float4 a;   // day, night, dawn, alt-city mix (late-night city when b.z > 0, else daytime city)
  float4 b;   // lightning flash, flash azimuth, late night, alt sharp-texture lod shift
  float4 c;   // cat: azimuth, elevation of its feet, sitting 0..1, alpha
  float4 d;   // cat: walk phase, head turn toward us 0..1, 0, 0
};

constant float RAIN_WX = 0.95;
constant float RAIN_WY = 1.45;
constant float RAIN_WALL = 0.35;
constant float RAIN_SILLZ = 0.45;
constant float RAIN_SILLX = 1.14;
constant float RAIN_SILLT = 0.045;
constant float3 RAIN_LAMPC = float3(1.0, 0.70, 0.47);

// ------------------------------------------------------------------ the city beyond the glass
// c is the view direction in tangent space (d.xy / -d.z); R the bokeh radius in the same units.

inline float3 rain_palette(float h) {
  if (h < 0.42) return float3(1.0, 0.74, 0.50);       // warm window / sodium, desaturated
  if (h < 0.70) return float3(0.62, 0.80, 1.0);       // cool white street light
  if (h < 0.84) return float3(0.45, 0.85, 0.82);      // teal shop sign
  if (h < 0.93) return float3(0.95, 0.86, 0.76);      // neutral
  if (h < 0.97) return float3(0.45, 0.95, 0.62) * 0.8; // traffic green
  return float3(1.0, 0.36, 0.30) * 0.7;               // soft red
}

// one layer of point lights on a jittered grid, each drawn as a soft bokeh disc of radius ~R
inline float3 rain_bokeh(float2 c, float2 cell, float R, float prob, float2 yr, uint salt, float t, float bright, float px) {
  float2 g = c / cell;
  int2 ci = int2(floor(g));
  float3 acc = float3(0.0);
  for (int j = -1; j <= 1; j++) {
    for (int i = -1; i <= 1; i++) {
      int2 id = ci + int2(i, j);
      float h = hash3i(int3(id, int(salt)), salt);
      if (h > prob) continue;
      float2 o = float2(hash3i(int3(id, 3), salt + 1u), hash3i(int3(id, 5), salt + 2u));
      float2 ctr = (float2(id) + 0.12 + 0.76 * o) * cell;
      if (ctr.y < yr.x || ctr.y > yr.y) continue;
      float hs = hash3i(int3(id, 9), salt + 3u);
      float r = R * (0.7 + 0.6 * hs);
      float d = length(c - ctr);
      float edge = max(r * 0.10, px * 1.5);
      if (d > r + edge) continue;
      float disc = 1.0 - sstep(r - edge, r + edge * 0.4, d);
      float rim = 1.0 + 0.22 * sstep(0.5 * r, r, d);
      float3 col = rain_palette(hash3i(int3(id, 11), salt + 4u));
      float b = bright * (0.25 + 0.75 * h / prob) * clamp(pow(0.011 / r, 2.0), 0.0, 5.0);
      b *= 0.88 + 0.12 * sin(t * (0.4 + hs) + h * 40.0);
      acc += col * b * disc * rim;
    }
  }
  return acc;
}

// headlights and tail lights moving along a road
inline float3 rain_cars(float2 c, float y0, float dir, float R, uint salt, float t, float3 col, float bright, float px) {
  float speed = 0.05;
  float x = c.x - dir * t * speed;
  float cell = 0.075;
  int ci = int(floor(x / cell));
  float3 acc = float3(0.0);
  for (int i = -1; i <= 1; i++) {
    int id = ci + i;
    float h = hash2i(int2(id, int(salt)));
    if (h > 0.45) continue;
    float cx = (float(id) + 0.2 + 0.6 * hash2i(int2(id, int(salt) + 7))) * cell;
    for (int k = 0; k < 2; k++) {
      float2 p = float2(cx + (k == 0 ? -0.006 : 0.006), y0);
      float r = R * 0.85;
      float d = length(float2(x, c.y) - p);
      float edge = max(r * 0.1, px * 1.5);
      acc += col * (1.0 - sstep(r - edge, r + edge * 0.4, d)) * bright * clamp(pow(0.011 / r, 2.0), 0.0, 5.0);
    }
  }
  return acc;
}

// building silhouettes: columns of width w, heights from a hash; returns coverage, with edges softened by R
inline float rain_skyline(float2 c, float w, float h0, float h1, float gap, uint salt, float R, float px, thread float& colId) {
  int ci = int(floor(c.x / w));
  float m = 0.0;
  colId = -1.0;
  float soft = R * 0.8 + px;
  for (int i = -1; i <= 1; i++) {
    int id = ci + i;
    float hh = hash2i(int2(id, int(salt)));
    float top = mix(h0, h1, hh * hh);
    float x0 = float(id) * w + gap, x1 = float(id + 1) * w - gap;
    float mx = sstep(x0 - soft, x0 + soft, c.x) * (1.0 - sstep(x1 - soft, x1 + soft, c.x));
    float my = 1.0 - sstep(top - soft, top + soft, c.y);
    float k = mx * my;
    if (k > m) { m = k; colId = float(id); }
  }
  return m;
}

constant float RAIN_TH0 = -1.7, RAIN_TH1 = 1.7, RAIN_PH0 = -0.8, RAIN_PH1 = 1.0;

inline float2 rain_cityUV(float2 c) {
  return float2((c.x - RAIN_TH0) / (RAIN_TH1 - RAIN_TH0), (RAIN_PH1 - c.y) / (RAIN_PH1 - RAIN_PH0));
}

// sky over the city: light-polluted haze, a low cloud deck lit from below, stars when it clears
inline float3 rain_sky(float2 c, float3 d, float t, constant Cam& C, constant RainLook& LK) {
  float cloudK = C.p2.w, starK = C.p3.x;
  float dayK = LK.a.x, nightK = LK.a.y, dawnK = LK.a.z;
  float up = c.y;
  // evening (the original look)
  float3 col = mix(float3(0.050, 0.060, 0.072), float3(0.010, 0.014, 0.028), sstep(-0.05, 0.75, up));
  col = mix(col, float3(0.002, 0.004, 0.011), sstep(0.6, 1.4, up));
  col += float3(0.040, 0.026, 0.020) * exp(-max(up + 0.05, 0.0) * 7.0) * (1.0 - 0.5 * nightK - 0.4 * LK.b.z);
  float3 cloudC = float3(0.050, 0.048, 0.056) * (1.0 + 0.6 * exp(-max(up, 0.0) * 3.0));
  // dawn: cool blue, brightest low down
  if (dawnK > 0.0) {
    float3 dc = mix(float3(0.060, 0.078, 0.110), float3(0.016, 0.026, 0.055), sstep(-0.05, 0.9, up));
    col = mix(col, dc, dawnK);
    cloudC = mix(cloudC, float3(0.055, 0.066, 0.090) * (1.0 + 0.4 * exp(-max(up, 0.0) * 3.0)), dawnK);
  }
  // day: a soft overcast grey-blue, never bright
  if (dayK > 0.0) {
    float3 dc = mix(float3(0.150, 0.162, 0.178), float3(0.085, 0.105, 0.135), sstep(-0.05, 1.0, up));
    col = mix(col, dc, dayK);
    cloudC = mix(cloudC, float3(0.150, 0.155, 0.165) * (1.0 + 0.12 * exp(-max(up, 0.0) * 3.0)), dayK);
  }
  col *= 1.0 - 0.4 * nightK;
  cloudC *= 1.0 - 0.4 * nightK;
  float cl = fbmN(float2(c.x * 1.3 + t * 0.006, up * 3.2) + 4.0, 4);
  // by day the overcast only breaks up as the rain eases, it never clears to stars
  float cov = sstep(0.42, 0.75, cl) * mix(cloudK, 0.45 + 0.55 * cloudK, dayK) * sstep(-0.05, 0.25, up);
  col = mix(col, cloudC, cov * 0.85);
  // distant sheet lightning: the cloud deck glows softly from within, behind the buildings
  if (LK.b.x > 0.0) {
    float dx = c.x - LK.b.y;
    float glow = exp(-dx * dx * 6.0) * sstep(-0.2, 0.05, up) * exp(-max(up - 0.05, 0.0) * 2.0);
    col += float3(0.30, 0.33, 0.42) * LK.b.x * glow * (0.5 + 0.5 * cov) * 0.8;
  }
  float sk = starK * (1.0 - cov) * sstep(0.15, 0.6, up) * (1.0 - dayK) * (1.0 - 0.7 * dawnK);
  if (sk > 0.001) col += starField(d, 110.0, t, 0.2, 7.0, C.viewport.w) * sk + starField(d, 240.0, t, 0.05, 1.8, C.viewport.w) * sk;
  return col;
}

// everything in front of the sky, premultiplied: rgb = emitted/lit colour, a = how much sky it hides
inline float4 rain_cityLayer(float2 c, float R, float px, int mode) {
  float dayM = mode == 2 ? 1.0 : 0.0, lateM = mode == 1 ? 1.0 : 0.0;
  float idF;
  float far = rain_skyline(c, 0.055, -0.08, 0.10, 0.002, 21u, R * 0.5, px, idF);
  float3 farC = float3(0.030, 0.036, 0.046) + float3(0.040, 0.032, 0.026) * hash2i(int2(int(idF), 5)) * 0.6 * (1.0 - 0.5 * lateM);
  // by day the far blocks are pale grey shapes in the rain haze
  farC = mix(farC, float3(0.105, 0.115, 0.130) + float3(0.012, 0.012, 0.010) * hash2i(int2(int(idF), 5)), dayM);
  float3 rgb = farC * far;
  float a = far;
  // distant tower
  float2 tw = float2(-0.62, 0.36);
  float towerM = sstep(0.014 + R * 0.6, 0.010, abs(c.x - tw.x)) * (1.0 - sstep(tw.y - R * 0.5, tw.y + R * 0.5 + px, c.y));
  rgb = mix(rgb, mix(float3(0.020, 0.024, 0.032), float3(0.085, 0.092, 0.105), dayM), towerM);
  a = max(a, towerM);
  // near buildings across the street, with lit windows
  float idN;
  float nearM = rain_skyline(c, 0.17, -0.02, 0.42, 0.012, 33u, R, px, idN);
  float bh = hash2i(int2(int(idN), 77));
  float3 nearC = mix(float3(0.012, 0.014, 0.020), float3(0.052, 0.058, 0.068) * (0.85 + 0.3 * bh), dayM);
  float lit = (0.18 + 0.4 * bh) * (1.0 - 0.7 * lateM) * (1.0 - 0.75 * dayM);
  float3 wtint = bh < 0.6 ? float3(1.0, 0.76, 0.54) : float3(0.70, 0.84, 1.0);
  float2 wg = float2(c.x / 0.016, c.y / 0.022);
  int2 wi = int2(floor(wg));
  float2 wf = fract(wg);
  float on = step(hash3i(int3(wi, int(idN)), 91u), lit);
  float win = on * sstep(0.12, 0.2, wf.x) * sstep(0.88, 0.8, wf.x) * sstep(0.2, 0.3, wf.y) * sstep(0.85, 0.75, wf.y);
  float sharpK = saturate(1.0 - R / 0.012);
  float glow = mix(lit * 0.42, win, sharpK);
  nearC += wtint * glow * 0.11 * (0.7 + 0.3 * vnoise(float2(idN * 3.1, floor(c.y / 0.06)))) * (1.0 - 0.5 * dayM);
  // by day the unlit windows show as slightly lighter panes reflecting the overcast sky
  float pane = sstep(0.12, 0.2, wf.x) * sstep(0.88, 0.8, wf.x) * sstep(0.2, 0.3, wf.y) * sstep(0.85, 0.75, wf.y) * (1.0 - on);
  nearC += float3(0.020, 0.023, 0.028) * mix(0.45, pane, sharpK) * dayM;
  rgb = mix(rgb, nearC, nearM);
  a = max(a, nearM);
  // bokeh: street lamps, shop signs, bright windows
  // street lights are mostly off by day; late at night most of the windows have gone dark
  float street = 1.0 - 0.72 * dayM, windows = (1.0 - 0.65 * lateM) * (1.0 - 0.8 * dayM);
  float3 bk = rain_bokeh(c, float2(0.075, 0.06), R, 0.55, float2(-0.55, -0.10), 101u, 0.0, 0.62, px) * street;
  bk += rain_bokeh(c, float2(0.09, 0.07), R * 1.4, 0.35, float2(-0.45, 0.0), 111u, 0.0, 0.5, px) * street * (1.0 - 0.3 * lateM);
  bk += rain_bokeh(c, float2(0.11, 0.09), R * 1.15, 0.38, float2(-0.20, 0.30), 202u, 0.0, 0.45, px) * (0.35 + 0.65 * nearM) * windows;
  bk += rain_bokeh(c, float2(0.05, 0.04), R * 0.55, 0.35, float2(-0.18, 0.06), 303u, 0.0, 0.22, px) * windows;
  bk += rain_bokeh(c, float2(0.08, 0.07), R * 0.9, 0.22, float2(0.05, 0.40), 404u, 0.0, 0.32, px) * nearM * windows;
  rgb += mix(float3(0.045, 0.034, 0.028) * (1.0 - 0.4 * lateM), float3(0.05, 0.055, 0.06), dayM)
       * exp(-max(c.y + 0.32, 0.0) * 9.0) * sstep(-0.75, -0.4, c.y);
  return float4(rgb + bk, a);
}

// baked once: x = sharp (R small) or blurred
fragment float4 rain_bake_fs(FSOut in [[stage_in]], constant float4& P [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 c = float2(mix(RAIN_TH0, RAIN_TH1, uv.x), mix(RAIN_PH1, RAIN_PH0, uv.y));
  return rain_cityLayer(c, P.x, P.y, int(P.z + 0.5));
}

// the moving parts: traffic and the tower's slow aviation light
inline float3 rain_cityLive(float2 c, float R, float t, float px, constant RainLook& LK) {
  float carK = 1.0 - 0.55 * LK.a.x - 0.5 * LK.b.z;
  float3 col = rain_cars(c, -0.33, 1.0, R, 401u, t, float3(0.95, 0.90, 0.82), 0.45 * carK, px);
  col += rain_cars(c, -0.36, -1.0, R, 402u, t, float3(0.80, 0.32, 0.26), 0.16 * carK, px);
  float2 tw = float2(-0.62, 0.37);
  float blink = pow(saturate(sin(t * 1.4)), 12.0);
  float tr = R * 0.7 + 0.004;
  col += float3(1.0, 0.30, 0.25) * 0.5 * blink * (1.0 - sstep(tr * 0.85, tr, length(c - tw))) * clamp(pow(0.011 / tr, 2.0), 0.0, 5.0);
  return col;
}

// ------------------------------------------------------------------ the cat on the rooftop across the street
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

inline float rain_catMask(float2 c, constant RainLook& LK, float soft) {
  float a = LK.c.w;
  if (a <= 0.001) return 0.0;
  const float S = 0.042;   // a body length, in radians of view
  float2 u = (c - LK.c.xy) / S;
  if (abs(u.x) > 1.2 || u.y < -0.4 || u.y > 1.4) return 0.0;
  float d = rain_catSD(u, LK.c.z, LK.d.x, LK.d.y);
  float s = soft / S;
  return (1.0 - sstep(-s, s, d)) * a;
}

inline float3 rain_cityView(float2 c, float3 d, float t, constant Cam& C, constant RainLook& LK,
                            texture2d<float> tex, texture2d<float> alt, float lod, float altLod, float R, float px) {
  float2 uv = rain_cityUV(c);
  float4 L = float4(0.0);
  if (uv.y >= 0.0 && uv.y <= 1.0) {
    float k = LK.a.w;
    if (k < 0.999) L = tex.sample(linClamp, uv, level(lod));
    if (k > 0.001) L = mix(L, alt.sample(linClamp, uv, level(altLod)), k);
  }
  float3 col = rain_sky(c, d, t, C, LK) * (1.0 - L.a) + L.rgb * (1.0 - 0.12 * LK.a.y) + rain_cityLive(c, R, t, px, LK);
  float cat = rain_catMask(c, LK, max(R * 0.13, px * 1.5));
  if (cat > 0.0) col = mix(col, mix(float3(0.008, 0.009, 0.012), float3(0.028, 0.031, 0.038), LK.a.x), cat);
  return col;
}

// ------------------------------------------------------------------ rain on the glass
struct RainDrop { float a; float2 q; float r; };

inline void rain_take(thread RainDrop& best, float a, float2 q, float r) {
  if (a > best.a) { best.a = a; best.q = q; best.r = r; }
}

// beaded drops sitting still on the glass (one per cell at most)
inline void rain_static(thread RainDrop& best, float2 g, float s, float prob, float r0, float r1, uint salt, float clearK, float2 fw) {
  float2 gc = g / s;
  int2 ci = int2(floor(gc));
  float h = hash3i(int3(ci, 1), salt);
  if (h > prob * (1.0 - clearK)) return;
  float2 o = float2(hash3i(int3(ci, 2), salt), hash3i(int3(ci, 4), salt));
  float2 ctr = (float2(ci) + 0.32 + 0.36 * o) * s;
  float hr = hash3i(int3(ci, 6), salt);
  float r = s * mix(r0, r1, hr * hr);
  float2 q = (g - ctr) / r;
  q.y *= 1.0 + 0.12 * q.y;            // a little heavier at the bottom
  q.x *= 1.0 + 0.08 * (o.x - 0.5);
  float d = length(q);
  float aa = length(fw) / r * 1.2 + 0.02;
  float a = 1.0 - sstep(1.0 - aa, 1.0 + aa, d);
  rain_take(best, a, q, r);
}

// big drops that let go and run down, leaving a wet trail and a line of tiny beads
inline void rain_runners(thread RainDrop& best, thread float& clearK, thread float& wet, float2 g, float t, float rainK, float2 fw) {
  const float CW = 0.055;
  int col = int(floor(g.x / CW));
  float P = 22.0 + 14.0 * hash2i(int2(col, 1));
  float u = t + hash2i(int2(col, 2)) * P;
  int ev = int(floor(u / P));
  float tau = u - float(ev) * P;
  if (hash3i(int3(col, ev, 3), 7u) > 0.5 * rainK + 0.05) return;
  float v = 0.13 + 0.12 * hash3i(int3(col, ev, 4), 7u);
  float top = RAIN_WY - 0.05 - 0.5 * hash3i(int3(col, ev, 5), 7u);
  float start = 2.0 * hash3i(int3(col, ev, 6), 7u);
  float tt = max(tau - start, 0.0);
  float yd = top - v * (tt + 0.45 * sin(tt * 1.9) / 1.9);
  float seedX = float(col) * 7.31 + float(ev) * 1.7;
  float base = (float(col) + 0.5) * CW;
  float r = CW * (0.10 + 0.06 * hash3i(int3(col, ev, 8), 7u));
  // the running drop itself
  float xd = base + (vnoise(float2(yd * 9.0, seedX)) - 0.5) * CW * 0.55;
  float2 q = (g - float2(xd, yd)) / r;
  if (q.y > 0.0) q.y /= 1.0 + 0.6 * saturate(q.y);   // stretched tail above
  float d = length(q);
  float aa = length(fw) / r * 1.2 + 0.02;
  rain_take(best, (1.0 - sstep(1.0 - aa, 1.0 + aa, d)) * step(0.0, tau - start), q, r);
  // the trail it has left above itself
  if (g.y > yd && g.y < top && tau > start) {
    float xp = base + (vnoise(float2(g.y * 9.0, seedX)) - 0.5) * CW * 0.55;
    float age = (g.y - yd) / v;
    float tw = r * mix(0.55, 0.35, saturate(age / 6.0));
    float dx = abs(g.x - xp);
    float tm = 1.0 - sstep(tw * 0.6, tw + length(fw), dx);
    clearK = max(clearK, tm * (1.0 - sstep(9.0, 20.0, age)) + (1.0 - sstep(r * 1.4, r * 2.6, dx)) * (1.0 - sstep(4.0, 16.0, age)) * 0.85);
    wet = max(wet, tm * exp(-age * 0.18));
    // beads left behind along the trail
    float cs = 0.016;
    float cyi = floor(g.y / cs);
    float hb = hash3i(int3(col, ev, int(cyi)), 11u);
    if (hb < 0.55) {
      float by = (cyi + 0.5) * cs;
      if (by > yd + r) {
        float bx = base + (vnoise(float2(by * 9.0, seedX)) - 0.5) * CW * 0.55;
        float br = r * (0.16 + 0.22 * hb);
        float2 bq = (g - float2(bx, by)) / br;
        float bd = length(bq);
        float baa = length(fw) / br * 1.2 + 0.02;
        rain_take(best, 1.0 - sstep(1.0 - baa, 1.0 + baa, bd), bq, br);
      }
    }
  }
}

// ------------------------------------------------------------------ room lighting
inline float3 rain_lampAt(float3 p, float3 N, constant Cam& C) {
  float3 L = C.p0.xyz - p;
  float d2 = dot(L, L);
  float3 l = L * rsqrt(d2);
  return RAIN_LAMPC * C.p0.w * saturate(dot(N, l)) / (d2 + 0.02);
}
// cool light coming in from the city through the window
// colour of the light coming in through the window at this hour (lightning brightens it for a moment)
inline float3 rain_windowLight(constant RainLook& LK) {
  float3 wl = float3(0.045, 0.060, 0.080);
  wl = mix(wl, float3(0.050, 0.068, 0.100), LK.a.z);
  wl = mix(wl, float3(0.150, 0.165, 0.185), LK.a.x);
  wl *= 1.0 - 0.25 * LK.a.y;
  return wl + float3(0.10, 0.11, 0.14) * LK.b.x * 0.5;
}
// extra soft fill from a bright (daytime) window, zero at the evening level
inline float3 rain_dayAmb(float3 wl) { return max(wl - float3(0.045, 0.060, 0.080), 0.0) * 0.5; }
inline float3 rain_windowAt(float3 p, float3 N, float3 wl) {
  float3 wc = float3(clamp(p.x, -RAIN_WX, RAIN_WX), clamp(p.y, 0.1, RAIN_WY - 0.1), 0.0);
  float3 L = wc - p;
  float d = length(L) + 1e-3;
  return wl * (0.35 + 0.65 * saturate(dot(N, L / d))) / (1.0 + d * d * 3.0);
}
// soft shadows on the sill under the mascot, cushion, mug and books, plus the lamp-cast ones
inline float rain_sillShadow(float3 p, constant Cam& C) {
  float s = 1.0;
  float2 m = C.p1.xy;
  float3 L = C.p0.xyz;
  // contact under the cushion / mascot
  float2 dm = (p.xz - m - float2(0.02, 0.0)) / float2(0.23, 0.18);
  s *= mix(0.35, 1.0, sstep(0.75, 1.25, length(dm)));
  // lamp-cast shadow of the mascot body (centre ~0.16 up), projected onto the sill
  float3 mc = float3(m.x, 0.16, m.y);
  float k = L.y / max(L.y - mc.y, 0.05);
  float2 sp = L.xz + (mc.xz - L.xz) * k;
  float2 ds = p.xz - sp;
  float2 ax = normalize(sp - L.xz);
  float along = dot(ds, ax), across = dot(ds, float2(-ax.y, ax.x));
  float sh = length(float2(along / 0.24, across / 0.15));
  s *= mix(0.45, 1.0, sstep(0.6, 1.4, sh));
  // mug
  float2 g = C.p2.xy;
  s *= mix(0.4, 1.0, sstep(0.8, 1.5, length(p.xz - g) / C.p2.z));
  float3 gc = float3(g.x, 0.05, g.y);
  float kg = L.y / max(L.y - gc.y, 0.05);
  float2 gp = L.xz + (gc.xz - L.xz) * kg;
  s *= mix(0.55, 1.0, sstep(0.7, 1.5, length(p.xz - gp) / 0.06));
  // books by the left jamb
  float2 db = (p.xz - float2(-0.76, 0.20)) / float2(0.15, 0.11);
  s *= mix(0.4, 1.0, sstep(0.75, 1.15, length(db)));
  return s;
}

inline float3 rain_wood(float3 p, float3 N, float3 V, constant Cam& C, float3 wl) {
  float grain = fbmN(float2(p.x * 2.2, p.z * 46.0 + fbmN(p.xz * float2(3.0, 9.0), 2) * 3.0), 3);
  float rings = sin((p.z * 70.0 + grain * 9.0)) * 0.5 + 0.5;
  float3 alb = mix(float3(0.13, 0.075, 0.042), float3(0.20, 0.12, 0.068), grain * 0.7 + rings * 0.3);
  float sh = rain_sillShadow(p, C);
  float3 lit = alb * (rain_lampAt(p, N, C) * sh + rain_windowAt(p, N, wl) * (0.6 + 0.4 * sh) + float3(0.012, 0.010, 0.010) + rain_dayAmb(wl));
  // varnish: a broad reflection of the lamp
  float3 L = normalize(C.p0.xyz - p);
  float3 H = normalize(L + V);
  float spec = pow(saturate(dot(N, H)), 60.0) * 0.6 + pow(saturate(dot(N, H)), 12.0) * 0.05;
  lit += RAIN_LAMPC * C.p0.w * spec * sh / (dot(C.p0.xyz - p, C.p0.xyz - p) + 0.02) * 0.25;
  return lit;
}

inline float3 rain_plaster(float3 p, float3 N, float3 alb, constant Cam& C, float3 wl) {
  float n = vnoise(p.xy * 40.0 + p.z * 13.0) * 0.5 + vnoise(p.xy * 9.0 + p.z * 5.0) * 0.5;
  alb *= 0.92 + 0.16 * n;
  return alb * (rain_lampAt(p, N, C) + rain_windowAt(p, N, wl) + float3(0.010, 0.009, 0.009) + rain_dayAmb(wl));
}

// ------------------------------------------------------------------ the room + glass (fills what the props didn't)
fragment float4 rain_room_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainLook& LK [[buffer(2)]],
                             texture2d<float> cityBlur [[texture(0)]], texture2d<float> citySharp [[texture(1)]],
                             texture2d<float> altBlur [[texture(2)]], texture2d<float> altSharp [[texture(3)]]) {
  float3 wl = rain_windowLight(LK);
  float t = C.camPos.w;
  float3 o = C.camPos.xyz;
  float3 d = viewRay(in.ndc, C);
  float px = C.viewport.w;

  float best = 1e9;
  int hit = 0;   // 1 glass, 2 sill top, 3 sill front, 4 jamb L, 5 jamb R, 6 head, 7 wall, 8 curtain, 9 sill underside
  float3 N = float3(0.0);
  // glass / window opening
  if (d.z < 0.0) {
    float tg = -o.z / d.z;
    float3 h = o + d * tg;
    if (tg > 0.0 && abs(h.x) < RAIN_WX && h.y > 0.0 && h.y < RAIN_WY) { best = tg; hit = 1; N = float3(0, 0, 1); }
  }
  // sill top (y = 0)
  if (d.y < 0.0) {
    float ts = -o.y / d.y;
    float3 h = o + d * ts;
    if (ts > 0.0 && ts < best && abs(h.x) < RAIN_SILLX && h.z > 0.0 && h.z < RAIN_SILLZ) { best = ts; hit = 2; N = float3(0, 1, 0); }
  }
  // sill front face and underside
  if (d.z < 0.0) {
    float tf = (RAIN_SILLZ - o.z) / d.z;
    float3 h = o + d * tf;
    if (tf > 0.0 && tf < best && abs(h.x) < RAIN_SILLX && h.y < 0.0 && h.y > -RAIN_SILLT) { best = tf; hit = 3; N = float3(0, 0, 1); }
  }
  if (d.y > 0.0) {
    float tu = (-RAIN_SILLT - o.y) / d.y;
    float3 h = o + d * tu;
    if (tu > 0.0 && tu < best && abs(h.x) < RAIN_SILLX && h.z > RAIN_WALL && h.z < RAIN_SILLZ) { best = tu; hit = 9; N = float3(0, -1, 0); }
  }
  // jambs and head of the window recess
  if (d.x < 0.0) {
    float tj = (-RAIN_WX - o.x) / d.x;
    float3 h = o + d * tj;
    if (tj > 0.0 && tj < best && h.z > 0.0 && h.z < RAIN_WALL && h.y > 0.0 && h.y < RAIN_WY) { best = tj; hit = 4; N = float3(1, 0, 0); }
  }
  if (d.x > 0.0) {
    float tj = (RAIN_WX - o.x) / d.x;
    float3 h = o + d * tj;
    if (tj > 0.0 && tj < best && h.z > 0.0 && h.z < RAIN_WALL && h.y > 0.0 && h.y < RAIN_WY) { best = tj; hit = 5; N = float3(-1, 0, 0); }
  }
  if (d.y > 0.0) {
    float th = (RAIN_WY - o.y) / d.y;
    float3 h = o + d * th;
    if (th > 0.0 && th < best && h.z > 0.0 && h.z < RAIN_WALL && abs(h.x) < RAIN_WX) { best = th; hit = 6; N = float3(0, -1, 0); }
  }
  // curtain hanging on the left, in front of the wall
  if (d.z < 0.0) {
    float tc = (0.52 - o.z) / d.z;
    float3 h = o + d * tc;
    if (tc > 0.0 && tc < best && h.x > -1.55 && h.x < -0.86 + 0.02 * sin(h.y * 3.0) && h.y > -1.2 && h.y < 2.2) { best = tc; hit = 8; N = float3(0, 0, 1); }
  }
  // the wall around the recess
  if (d.z < 0.0) {
    float tw = (RAIN_WALL - o.z) / d.z;
    float3 h = o + d * tw;
    bool inRecess = abs(h.x) < RAIN_WX && h.y > -RAIN_SILLT && h.y < RAIN_WY;
    if (tw > 0.0 && tw < best && !inRecess) { best = tw; hit = 7; N = float3(0, 0, 1); }
  }

  float3 V = -d;
  float3 col = float3(0.006, 0.005, 0.005);
  float3 p = o + d * best;

  if (hit == 1) {
    float2 g = p.xy;
    float2 fw = fwidth(g);
    float rainK = C.p1.w, dropsK = C.p3.z;
    // window frame: a painted wooden border inside the opening
    float fx = RAIN_WX - abs(g.x), fy = min(g.y, RAIN_WY - g.y);
    float fr = min(fx, fy);
    if (fr < 0.045) {
      float3 fN = fr < 0.012 ? (fx < fy ? float3(-sign(g.x) * 0.7, 0, 0.7) : float3(0, g.y < 0.7 ? 0.7 : -0.7, 0.7)) : float3(0, 0, 1);
      float3 alb = float3(0.17, 0.16, 0.15) * (0.94 + 0.06 * vnoise(g * 60.0));
      col = alb * (rain_lampAt(p + float3(0, 0, 0.04), normalize(fN), C) + rain_windowAt(p + float3(0, 0, 0.04), fN, wl) * 0.5 + 0.01 + rain_dayAmb(wl));
      col *= mix(0.55, 1.0, sstep(0.0, 0.01, fr) * (1.0 - sstep(0.035, 0.045, fr)) + sstep(0.04, 0.045, fr) * 0.6);
      return float4(col, 1.0);
    }

    // drops: running drops first (they clear the beads in their trails), then the beaded layers
    RainDrop dr; dr.a = 0.0; dr.q = float2(0.0); dr.r = 1.0;
    float clearK = 0.0, wet = 0.0;
    rain_runners(dr, clearK, wet, g, t, rainK, fw);
    rain_runners(dr, clearK, wet, g + float2(0.0275, 0.0), t + 11.0, rainK, fw);
    float dk = dropsK;
    rain_static(dr, g, 0.026, 0.55 * dk, 0.10, 0.30, 31u, clearK, fw);
    rain_static(dr, g + float2(0.013, 0.007), 0.012, 0.42 * dk, 0.12, 0.30, 32u, clearK, fw);
    rain_static(dr, g + float2(0.004, 0.003), 0.0056, 0.22 * dk, 0.12, 0.26, 33u, clearK, fw);

    // condensation along the bottom of the pane
    float fogA = (sstep(0.30, 0.02, g.y) * (0.45 + 0.55 * fbmN(g * float2(7.0, 11.0), 3)) + 0.06) * (1.0 - clearK) * (0.4 + 0.6 * dk);
    // a moving film of water makes the city shimmer slightly
    float2 film = float2(vnoise(g * float2(14.0, 5.0) + float2(0.0, t * 0.55)), vnoise(g * float2(14.0, 5.0) + float2(7.0, t * 0.55))) - 0.5;
    float2 c = float2(atan2(d.x, -d.z), asin(clamp(d.y, -1.0, 1.0)));
    float blurMul = C.p3.y * (1.0 + 1.8 * fogA);
    float R = 0.030 * blurMul;
    c += film * 0.006 * rainK + float2(0.004 * wet, 0.0);
    float lodB = log2(max(blurMul, 1.0)) * 2.4;
    float3 cityC = rain_cityView(c, d, t, C, LK, cityBlur, altBlur, lodB, lodB, R, px);
    if (dr.a > 0.01) {
      // inside a drop: a small, sharper, upside-down picture of the city
      float qd = length(dr.q);
      float2 cq = c - dr.q * 0.16;
      float rpx = dr.r / max(length(fw), 1e-6);
      float lodS = max(log2(0.16 / max(rpx, 1.0) / 0.00166), 0.0);
      float3 inside = rain_cityView(cq, d, t, C, LK, citySharp, altSharp, lodS, max(lodS - LK.b.w, 0.0), 0.0035, px * 2.0);
      // a drop is a little lens: it gathers light, so its picture is brighter than the blur around it
      float3 soft = rain_cityView(cq * 0.6 + c * 0.4, d, t, C, LK, cityBlur, altBlur, 1.0, 1.0, R, px);
      inside = (inside * 0.65 + soft * 0.55) * 1.15 + float3(0.006, 0.007, 0.009);
      float rim = sstep(0.72, 1.0, qd);
      inside *= 1.0 - 0.6 * rim * sstep(1.5, 5.0, rpx);
      float3 Lv = normalize(C.p0.xyz - p);
      float2 hl = normalize(Lv.xy + float2(1e-4)) * 0.45;
      float glint = pow(saturate(1.0 - length(dr.q - hl) / 0.32), 3.0);
      inside += RAIN_LAMPC * glint * 0.30 * C.p0.w / (dot(C.p0.xyz - p, C.p0.xyz - p) + 0.02);
      inside += float3(0.020, 0.016, 0.014) * sstep(0.35, 1.0, -dr.q.y) * rim;
      cityC = mix(cityC, inside, dr.a);
    }
    // frosted condensation: milky, lifted by the lamp
    float3 L = C.p0.xyz - p;
    float3 lampOnGlass = RAIN_LAMPC * C.p0.w / (dot(L, L) + 0.02);
    cityC = mix(cityC, cityC * 0.65 + float3(0.020, 0.022, 0.026) + wl * 0.25 * LK.a.x + lampOnGlass * 0.035, fogA * 0.8);
    // wet trail edges catch a little light
    cityC += float3(0.012, 0.012, 0.014) * wet * 0.5;
    // reflection of the room and the lamp in the glass
    float cosI = saturate(-d.z);
    float fres = 0.04 + 0.5 * pow(1.0 - cosI, 5.0);
    float3 rd = float3(d.x, d.y, -d.z);
    float3 lv = normalize(L);
    float lr = saturate(dot(rd, lv));
    float3 refl = RAIN_LAMPC * (pow(lr, 1800.0) * 3.0 + pow(lr, 120.0) * 0.08) * C.p0.w * 2.0 + float3(0.010, 0.008, 0.007);
    col = cityC + refl * fres * 2.2;
  } else if (hit == 2) {
    col = rain_wood(p, N, V, C, wl);
    // the cool glow of the window falls on the sill near the glass
    col += wl * float3(0.22, 0.27, 0.28) * sstep(0.25, 0.0, p.z) * sstep(RAIN_WX + 0.02, RAIN_WX - 0.1, abs(p.x));
  } else if (hit == 3 || hit == 9) {
    col = rain_wood(p, N, V, C, wl) * (hit == 9 ? 0.5 : 0.85);
    float e = sstep(-0.006, 0.0, p.y);
    col *= 1.0 + 0.4 * e;
  } else if (hit >= 4 && hit <= 6) {
    float ao = sstep(0.0, 0.08, min(p.z, min(RAIN_WX - abs(p.x), min(p.y, RAIN_WY - p.y)) + 0.02));
    col = rain_plaster(p, N, float3(0.30, 0.27, 0.24), C, wl) * (0.55 + 0.45 * ao);
  } else if (hit == 7) {
    col = rain_plaster(p, N, float3(0.26, 0.23, 0.20), C, wl);
    // the lamp's warm pool on the wall
    col *= 1.0 - 0.3 * sstep(0.0, 1.2, -p.y);
  } else if (hit == 8) {
    // curtain: soft folds, muted blue-grey linen
    float fold = sin(p.x * 38.0 + sin(p.y * 1.7) * 1.4) ;
    float3 cN = normalize(float3(fold * 0.55, 0.0, 1.0));
    float3 alb = float3(0.075, 0.090, 0.110) * (0.9 + 0.1 * vnoise(p.xy * float2(300.0, 6.0)));
    col = alb * (rain_lampAt(p, cN, C) + rain_windowAt(p, cN, wl) + 0.012 + rain_dayAmb(wl)) * (0.75 + 0.25 * fold);
    col *= sstep(-1.55, -1.3, p.x) * 0.5 + 0.5;
  }
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ props: cushion, books, mug
struct RainPOut { float4 pos [[position]]; float3 wpos; float3 n; float mat; };

vertex RainPOut rain_prop_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  MVert m = V[vid];
  RainPOut o;
  o.wpos = m.pos.xyz;
  o.n = m.nrm.xyz;
  o.mat = m.pos.w;
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  return o;
}

fragment float4 rain_prop_fs(RainPOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RainLook& LK [[buffer(2)]]) {
  float3 wl = rain_windowLight(LK);
  float3 p = in.wpos;
  float3 V = normalize(C.camPos.xyz - p);
  float3 N = normalize(in.n);
  if (dot(N, V) < 0.0) N = -N;
  int mat = int(in.mat + 0.5);
  float3 alb;
  float specK = 0.0, specP = 40.0;
  float ao = sstep(-0.01, 0.03, p.y) * 0.6 + 0.4;
  if (mat == 1) {         // glazed mug: muted slate blue
    alb = float3(0.085, 0.115, 0.14) * (0.95 + 0.05 * vnoise(p.xy * 300.0));
    specK = 1.0; specP = 90.0;
  } else if (mat == 2) {  // tea
    alb = float3(0.05, 0.022, 0.008);
    specK = 1.6; specP = 300.0;
  } else if (mat == 5) {  // knitted cushion: rows of V stitches
    float2 k = float2(p.x * 70.0, (p.z + p.y) * 55.0);
    float vx = abs(fract(k.x) - 0.5);
    float st = sin((k.y + vx * 1.4) * 6.2831);
    N = normalize(N + float3((fract(k.x) - 0.5) * 0.35, 0.0, st * 0.10));
    alb = float3(0.085, 0.105, 0.105) * (0.92 + 0.08 * st) * (0.93 + 0.07 * vnoise(p.xz * 30.0));
  } else if (mat == 6) {  // cloth book cover, dusty blue
    alb = float3(0.045, 0.060, 0.085) * (0.9 + 0.1 * vnoise(p.xz * 400.0));
    specK = 0.15; specP = 12.0;
  } else if (mat == 7) {  // sage cover
    alb = float3(0.065, 0.078, 0.058) * (0.9 + 0.1 * vnoise(p.xz * 400.0));
    specK = 0.15; specP = 12.0;
  } else {                // page edges
    float lines = 0.85 + 0.15 * vnoise(float2(p.y * 2400.0, p.x * 3.0));
    alb = float3(0.30, 0.27, 0.22) * lines;
  }
  float3 col = alb * (rain_lampAt(p, N, C) + rain_windowAt(p, N, wl) + float3(0.012, 0.010, 0.010) + rain_dayAmb(wl)) * ao;
  // wrap a little light around so the dark side isn't dead
  float3 L = C.p0.xyz - p;
  float d2 = dot(L, L);
  float3 l = L * rsqrt(d2);
  col += alb * RAIN_LAMPC * C.p0.w * saturate(dot(N, l) * 0.5 + 0.5) * 0.15 / (d2 + 0.02);
  if (specK > 0.0) {
    float3 H = normalize(l + V);
    float fres = 0.04 + 0.96 * pow(1.0 - saturate(dot(N, V)), 5.0);
    col += RAIN_LAMPC * C.p0.w * pow(saturate(dot(N, H)), specP) * specK * (0.3 + fres) / (d2 + 0.02) * 0.6;
    // the window reflected in the glaze
    float3 R = reflect(-V, N);
    col += wl * 0.7 * sstep(0.2, 0.9, -R.z) * fres * specK;
  }
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ steam from the mug (additive billboard)
struct RainSOut { float4 pos [[position]]; float2 uv; float3 wpos; };

vertex RainSOut rain_steam_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  float2 corners[6] = { float2(-1, 0), float2(1, 0), float2(1, 1), float2(-1, 0), float2(1, 1), float2(-1, 1) };
  float2 k = corners[vid];
  float3 base = float3(C.p2.x, 0.088, C.p2.y);
  float3 toCam = normalize(C.camPos.xyz - base);
  float3 right = normalize(cross(float3(0, 1, 0), toCam));
  float3 w = base + right * k.x * 0.06 + float3(0, 1, 0) * k.y * 0.20;
  RainSOut o;
  o.pos = C.viewProj * float4(w, 1.0);
  o.uv = k;
  o.wpos = w;
  return o;
}

fragment float4 rain_steam_fs(RainSOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float t = C.camPos.w;
  float2 uv = in.uv;
  float y = uv.y;
  // wisps rise, widen and curl as they go up
  float sway = (vnoise(float2(y * 2.5 - t * 0.35, 3.0)) - 0.5) * 0.9 * y;
  float x = uv.x * (1.4 - 0.5 * y) - sway;
  float2 q = float2(x * 2.2, y * 3.0 - t * 0.42);
  float n = fbmN(q + float2(fbmN(q * 1.3 + t * 0.05, 2) * 1.2, 0.0), 4);
  float wisp = sstep(0.48, 0.78, n) * exp(-x * x * 3.0);
  float fade = sstep(0.0, 0.12, y) * (1.0 - sstep(0.45, 1.0, y));
  float3 L = C.p0.xyz - in.wpos;
  float3 lit = RAIN_LAMPC * C.p0.w / (dot(L, L) + 0.02) * 0.05 + float3(0.012, 0.015, 0.02);
  return float4(lit * wisp * fade * 1.4, 0.0);
}
