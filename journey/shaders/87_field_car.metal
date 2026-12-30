// The old racing car of the Forgotten Field (FieldCar.swift): its paint, dirt and glass come from three pictures, rain, snow and light from the place.
struct FcarV { float4 at, n; };
struct FcarU { float4x4 car; float4 look, lid; };
/// The pop-up lamp's lid (part 6) and what rises under it (7), turned about its hinge; shut, the lamp is not there at all.
inline float3 fcar_lid(float3 p, float part, constant FcarU& U, float lamp, thread float3& n) {
  if (part < 5.5) return p;
  float a = lamp * 0.46, c = cos(a), s = sin(a); if (part > 6.5 && a < 0.01) return float3(U.lid.xy, -0.58);
  float2 d = p.xy - U.lid.xy; n = float3(n.x * c + n.y * s, n.y * c - n.x * s, n.z);
  return float3(U.lid.xy + float2(d.x * c + d.y * s, d.y * c - d.x * s), p.z);
}
// (centroid: a pixel that a thin triangle only touches must not read values from outside it, those were white dots)
struct FcarO {
  float4 pos [[position]]; float3 w [[centroid_perspective]];
  float3 p [[centroid_perspective]], n [[centroid_perspective]];      // where it is in the car itself with everything shut, and which way it faces there: the paint is laid out by these
  float2 sky [[centroid_perspective]]; float mat [[flat]]; float part [[flat]];
};

vertex FcarO fcar_vs(uint i [[vertex_id]], const device FcarV* v [[buffer(0)]], constant Cam& C [[buffer(1)]], const device float2* sky [[buffer(2)]],
                      constant FieldU& F [[buffer(5)]], constant FcarU& U [[buffer(6)]]) {
  float3 n = v[i].n.xyz, p = fcar_lid(v[i].at.xyz, v[i].n.w, U, F.lamp.x, n);
  FcarO o; o.w = (U.car * float4(p, 1.0)).xyz; o.p = v[i].at.xyz; o.n = v[i].n.xyz; o.sky = sky[i]; o.mat = v[i].at.w; o.part = v[i].n.w;
  o.pos = C.viewProj * float4(o.w, 1.0); return o;
}
vertex float4 fcar_shadow_vs(uint i [[vertex_id]], const device FcarV* v [[buffer(0)]], constant FieldU& F [[buffer(5)]], constant FcarU& U [[buffer(6)]]) {
  float3 n = v[i].n.xyz; return F.shadow * (U.car * float4(fcar_lid(v[i].at.xyz, v[i].n.w, U, F.lamp.x, n), 1.0));
}
vertex float4 fcar_depth_vs(uint i [[vertex_id]], const device FcarV* v [[buffer(0)]], constant float4x4& M [[buffer(1)]]) { return M * float4(v[i].at.xyz, 1.0); }

/// What each corner sees of the sky (x) and of the ground round the car (y), 0…1: added up over the directions, eight at a time.
kernel void fcar_sky_cs(uint i [[thread_position_in_grid]], const device FcarV* v [[buffer(0)]], device float2* sum [[buffer(1)]], constant float4x4* M [[buffer(2)]],
                        constant float4* D [[buffer(3)]], constant uint& first [[buffer(4)]], array<depth2d<float>, 8> maps [[texture(0)]]) {
  constexpr sampler s(filter::linear, address::clamp_to_edge, compare_func::less_equal);
  float3 p = v[i].at.xyz, n = v[i].n.xyz; float2 got = first ? float2(0.0) : sum[i];
  for (uint k = 0; k < 8; k++) {
    float3 d = D[k].xyz; float c = dot(n, d); if (c <= 0.0) continue;
    float4 q = M[k] * float4(p + n * 0.010 + d * 0.006, 1.0); float2 uv = q.xy * float2(0.5, -0.5) + 0.5;
    float seen = maps[k].sample_compare(s, uv, q.z - 0.0008, level(0)) * c * 4.0 / D[k].w;
    if (d.y > 0.0) got.x += seen;
    else {      // down to the ground: dark under the car, open beside it
      float3 g = p + d * max(p.y - 0.13, 0.0) / max(-d.y, 0.02); float2 o = max(abs(g.xz) - float2(2.05, 0.85), 0.0);
      got.y += seen * (0.12 + 0.88 * sstep(0.0, 0.8, length(o)));
    }
  }
  sum[i] = got;
}

// ---- the paint: one sheet of pictures, seen straight from above, from the left, the front … (blender/fcar_charts.py prints this table)
struct FcarChart { float4 u, v; float3 d; };
constant FcarChart fcar_charts[8] = {
  { float4(0.19531, 0.0, 0.0, 0.44824), float4(0.0, 0.0, 0.28409, 0.2642), float3(0.0, 1.0, 0.0) },   // top
  { float4(0.19531, 0.0, 0.0, 0.44824), float4(0.0, -0.28409, 0.0, 0.84659), float3(0.0, 0.0, 1.0) },   // left
  { float4(0.0, 0.0, 0.19531, 0.18164), float4(0.0, -0.28409, 0.0, 1.0455), float3(-1.0, 0.0, 0.0) },   // front
  { float4(0.19531, 0.13672, 0.0, 0.37891), float4(0.0, 0.0, 0.28409, 0.22727), float3(-0.57346, 0.81923, 0.0) },   // wing
  { float4(0.19531, 0.0, 0.0, 0.54297), float4(0.0, -0.28409, 0.0, 0.81818), float3(0.0, 0.0, 1.0) },   // legL
  { float4(0.19531, 0.0, 0.0, 0.54297), float4(0.0, -0.28409, 0.0, 0.96591), float3(0.0, 0.0, 1.0) },   // legR
  { float4(0.097656, 0.0, 0.0, 0.5874), float4(0.0, -0.14205, 0.0, 1.0), float3(0.0, 0.0, -1.0) },   // right
  { float4(0.0, 0.0, 0.097656, 0.88379), float4(0.0, -0.14205, 0.0, 0.99148), float3(1.0, 0.0, 0.0) },   // rear
};
constexpr sampler fcarPaint(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
struct FcarSkin { float3 col, lift; float gloss; };        // lift: how steeply its relief climbs, and which way
struct FcarPics { texture2d<float> paint, slope, gloss; };

inline FcarSkin fcar_read(int k, float3 p, float3 dx, float3 dy, FcarPics T) {
  FcarChart c = fcar_charts[k]; float2 uv = float2(dot(c.u, float4(p, 1.0)), dot(c.v, float4(p, 1.0)));
  gradient2d g = gradient2d(float2(dot(c.u.xyz, dx), dot(c.v.xyz, dx)), float2(dot(c.u.xyz, dy), dot(c.v.xyz, dy)));
  FcarSkin s; s.col = T.paint.sample(fcarPaint, uv, g).rgb; s.gloss = T.gloss.sample(fcarPaint, uv, g).x;
  float2 l = T.slope.sample(fcarPaint, uv, g).xy * 2.0 - 1.0; s.lift = normalize(c.u.xyz) * l.x + normalize(c.v.xyz) * l.y; return s;
}
/// The skin's look at a point: by the chart that sees it best, softly blended with the next best where two meet.
inline FcarSkin fcar_skin(float3 p, float3 n, float3 dx, float3 dy, int part, FcarPics T) {
  int a, b; float wa, wb;
  if (part == 4) { a = 3; wa = abs(dot(n, fcar_charts[3].d)) * 1.15; b = p.z > 0.0 ? 4 : 5; wb = abs(n.z); if (abs(p.z) < 0.66) wb = 0.0; }
  else if (part == 0 && p.x < -2.02 && p.y < 0.455 && abs(n.z) < 0.8) return fcar_read(2, p, dx, dy, T);      // the bumper's ledges and the kidney: under the bonnet's stripes, not of them
  else if (part == 3) return fcar_read(p.z > 0.0 ? 1 : 6, p, dx, dy, T);      // the wheels: only from their side, above them is the arch
  else {
    a = 0; wa = n.y; b = n.z > 0.0 ? 1 : 6; wb = abs(n.z);
    int e = n.x < 0.0 ? 2 : 7; float we = abs(n.x) * sstep(1.86, 2.0, abs(p.x));
    if (we > min(wa, wb)) { if (wa < wb) { a = e; wa = we; } else { b = e; wb = we; } }
  }
  float t = sstep(-0.10, 0.10, wb - wa);
  if (t < 0.02) return fcar_read(a, p, dx, dy, T);
  if (t > 0.98) return fcar_read(b, p, dx, dy, T);
  FcarSkin s = fcar_read(a, p, dx, dy, T), q = fcar_read(b, p, dx, dy, T);
  s.col = mix(s.col, q.col, t); s.lift = mix(s.lift, q.lift, t); s.gloss = mix(s.gloss, q.gloss, t); return s;
}
/// Black rubber and plastic out of the charts' sight (mirrors, wiper, slats, the lip under the nose): gone grey on top, dust, algae, mud; `chip` where an edge is worn.
inline float3 fcar_rubber(float3 p, float3 n, float chip, bool low) {
  float a = vnoise3(p * 17.0), b = vnoise3(p * 58.0), c = vnoise3(p * 210.0), q = a * 0.45 + b * 0.35 + c * 0.20;
  float3 col = mix(float3(0.020, 0.021, 0.021), float3(0.050, 0.052, 0.050), q);
  col = mix(col, float3(0.185, 0.190, 0.182), saturate(n.y * 0.9 + 0.15) * sstep(0.36, 0.66, a * 0.6 + c * 0.4) * (low ? 0.30 : 0.62));            // bleached by the sun
  col = mix(col, float3(0.150, 0.135, 0.100), sstep(0.40, 0.70, b * 0.6 + a * 0.4 + 0.10 * n.y) * (low ? 0.50 : 0.22));                               // dust and dried mud
  col = mix(col, float3(0.060, 0.078, 0.028) * (0.6 + 0.8 * c), sstep(0.50, 0.70, a * 0.7 + c * 0.3 + (low ? 0.08 : -0.13)) * 0.75);                   // algae
  if (low) col = mix(col, float3(0.145, 0.115, 0.070) * (0.7 + 0.6 * c), sstep(0.27, 0.15, p.y + 0.10 * (a - 0.5)) * 0.75);
  return mix(col, float3(0.33, 0.33, 0.31) * (0.7 + 0.6 * c), chip);
}
/// How much of a rib is still drawn when it turns by `step` radians from one pixel to the next: finer than the picture it would crawl.
inline float fcar_fine(float step) { return sstep(3.0, 1.5, step); }
/// The driving lamp and the indicator in the nose, seen into: fluted glass, a tarnished bowl and its bulb a finger's length behind, a black seal, dirt washed into the corners.
inline float3 fcar_noseLamp(float3 p, float3 e, bool amber, float px, thread float& soil) {
  float2 q = float2(abs(p.z), p.y), lo = amber ? float2(0.650, 0.3535) : float2(0.500, 0.3535), hi = amber ? float2(0.716, 0.4345) : float2(0.644, 0.4345), c = (lo + hi) * 0.5;
  float ribs = amber ? 1500.0 : 900.0, flute = sin(q.x * ribs) * fcar_fine(px * ribs), in_ = min(min(q.x - lo.x, hi.x - q.x), min(q.y - lo.y, hi.y - q.y));
  float2 b = q + float2(e.z * (p.z < 0.0 ? -1.0 : 1.0), e.y) / max(e.x, 0.3) * 0.034 + float2(flute * 0.0040, 0.0), d = (b - c) / (amber ? float2(0.040, 0.044) : float2(0.068, 0.041)); float l = length(d);
  float tarnish = vnoise3(float3(b * 90.0, 3.0)) * 0.6 + vnoise3(float3(b * 300.0, 7.0)) * 0.4;
  float bowl = sstep(1.08, 0.94, l) * (0.16 + 0.62 * sstep(0.7, -0.8, d.y + 0.25 * d.x)) * (0.45 + 0.75 * tarnish), bulb = exp(-l * l * 26.0), ring = exp(-pow((l - 0.36) * 9.0, 2.0));
  float3 col = amber ? float3(0.70, 0.225, 0.026) * (0.26 + 1.05 * bowl + 0.60 * bulb) : float3(0.62, 0.66, 0.64) * (0.03 + bowl) * (1.0 - 0.6 * ring) + float3(0.42, 0.40, 0.32) * bulb;
  col *= 0.80 + 0.26 * flute;
  float run = vnoise3(float3(q.x * 130.0, q.y * 14.0, 1.0)), spot = vnoise3(p * 420.0);
  soil = saturate(0.16 + 0.42 * sstep(0.45, 0.75, run) + 0.55 * sstep(0.016, 0.002, in_) + 0.45 * sstep(c.y, lo.y, q.y + 0.02 * (run - 0.5)) * run + 0.35 * sstep(0.62, 0.72, spot));
  col = mix(col, (amber ? float3(0.255, 0.140, 0.056) : float3(0.200, 0.195, 0.155)) * (0.7 + 0.6 * spot), soil);
  col = mix(col, float3(0.070, 0.088, 0.032), 0.8 * sstep(0.013, 0.003, in_ + 0.006 * (run - 0.5)) * sstep(0.35, 0.6, spot * 0.5 + run * 0.5) * sstep(hi.y, c.y, q.y));
  return mix(float3(0.014), col, sstep(0.0018, 0.0040, in_));
}
/// Rain on a pane: beads that sit, and runs that find their way down it. xy how the water bends the light there, z how wet and clear the place is.
inline float3 fcar_drops(float2 p, float t, float wet) {
  float3 o = 0.0;
  for (int k = 0; k < 2; ++k) {
    float s = k == 0 ? 52.0 : 104.0; float2 g = p * s + float(k) * 7.3, i = floor(g), f = g - i - 0.5; float a = hash2i(int2(i) + 3), b = hash2i(int2(i) + 17), c = hash2i(int2(i) + 41);
    float r = (0.16 + 0.26 * b) * sstep(1.0 - 0.46 * wet, 1.04 - 0.46 * wet, c); float2 d = (f - (float2(a, b) - 0.5) * 0.5) / max(r, 1e-3); float in_ = sstep(1.0, 0.72, length(d)) * step(0.02, r); o.xy = mix(o.xy, d, in_); o.z = max(o.z, in_ * 0.8);
  }
  float x = p.x * 17.0, i = floor(x), h = hash2i(int2(int(i), 5)), way = 0.5 + 0.26 * sin(p.y * 13.0 + h * 40.0) + 0.10 * sin(p.y * 41.0 + h * 90.0), head = fract(t * (0.020 + 0.030 * h) + h * 7.0) * 1.9 - 0.2, side = (x - i - way) / 0.085;
  float track = exp(-side * side) * sstep(head + 0.004, head - 0.010, p.y) * sstep(head - 0.75, head - 0.05, p.y) * step(0.35, h) * wet; o.xy = mix(o.xy, float2(side, -0.5), track); o.z = max(o.z, track * 1.25);
  return o;
}
constant float3 fcar_plain[12] = { float3(0.36), float3(0.045), float3(0.030), float3(0.05), float3(0.40), float3(0.016, 0.017, 0.015), float3(0.36, 0.17, 0.05), float3(0.22, 0.24, 0.23), float3(0.20, 0.05, 0.04), float3(0.12), float3(0.030, 0.028, 0.024), float3(0.36, 0.34, 0.28) };

static float3 fcar_lit(FcarO in, bool front, constant Cam& C, constant FieldU& F, constant FcarU& U, depth2d<float> shade, constant AtmosS& A, texture2d<float> SV, FcarPics T) {
  float3 dx = dfdx(in.p), dy = dfdy(in.p), v = normalize(in.w - C.camPos.xyz);
  int m = int(in.mat + 0.5), part = int(in.part + 0.5); float2 sky = saturate(in.sky); float lamp = F.lamp.x * F.calm.z;      // (it flickers, its lid does not)
  float3 n0 = dot(in.n, in.n) > 1e-8 ? normalize(in.n) : float3(0, 1, 0), nc = n0;
  float3 col = fcar_plain[m]; float gloss = 0.12;
  if (!front) { sky = float2(0.05, 0.10); if (m == 0) m = 5; col = fcar_plain[m]; }                  // the inside of a panel: dark, it sees next to nothing
  bool nose = in.p.x < -1.95 && in.p.y < 0.47 && (part == 0 || part == 2), black = part == 5 || (m == 1 && nose && (part == 2 || abs(in.p.z) < 0.495)), lens = nose && part == 0 && (m == 6 || m == 7) && abs(in.p.z) < 0.725;
  bool painted = m != 5 && m != 9 && m != 11 && part != 7 && front && !black && !lens; float soil = 0.0;
  if (painted) {
    FcarSkin s = fcar_skin(in.p, n0, dx, dy, part, T); col = s.col * U.look.w; gloss = s.gloss;
    nc = normalize(n0 - (s.lift - n0 * dot(s.lift, n0)));
    if (m == 6) { float w = vnoise3(in.p * float3(160.0, 40.0, 160.0)); col *= (0.62 + 0.50 * mix(0.5, sstep(-0.6, 0.6, sin((in.p.x + in.p.z) * 1100.0)), fcar_fine(1100.0 * length(float2(dx.x + dx.z, dy.x + dy.z))))) * (0.55 + 0.75 * w); }      // (fluted too, and dirty)
  } else if (lens) {
    col = fcar_noseLamp(in.p, normalize(v * float3x3(U.car[0].xyz, U.car[1].xyz, U.car[2].xyz)), m == 6, length(float2(dx.z, dy.z)), soil); gloss = 0.75 * (1.0 - soil);
  } else if (black && front && m == 1) {
    float bulge = length(fwidth(n0)) / max(length(fwidth(in.p)), 1e-5), chip = part == 5 ? sstep(45.0, 120.0, bulge) * sstep(0.52, 0.64, vnoise3(in.p * 46.0) * 0.65 + vnoise3(in.p * 170.0) * 0.35) : 0.0;
    col = fcar_rubber(in.p, n0, chip, part != 5);
  }
  float3 turned = nc; if (part > 5) fcar_lid(float3(0.0), in.part, U, F.lamp.x, turned);
  float3 n = normalize((U.car * float4(turned, 0.0)).xyz), up = normalize((U.car * float4(n0, 0.0)).xyz); if (!front) n = -n;
  // ---- rain makes it dark and smooth, snow lies on what looks up
  float wet = F.up.w * sstep(-0.5, 0.3, up.y) * (m == 2 ? 0.3 : 1.0);
  col *= mix(1.0, m == 2 ? 0.80 : 0.40 + 0.18 * gloss, wet); float smooth_ = mix(gloss, 1.0, wet * 0.9);
  if (wet > 0.0) n = normalize(mix(n, up, wet * 0.55 * sstep(0.2, 0.8, up.y)));                      // water fills the small relief
  float sun = saturate(dot(n, F.sun.xyz)); if (sun * max(F.sunCol.r, F.sunCol.b) > 0.002) sun *= field_sunlit(in.w + up * 0.012, F, shade);
  // what the corner sees of the sky, bent by the small relief
  float bend = clamp((0.62 + 0.38 * n.y) / (0.62 + 0.38 * up.y), 0.5, 1.4);
  float3 light = F.sunCol.rgb * sun + F.up.rgb * sky.x * bend + F.down.rgb * sky.y + field_low(n, F) * sky.x;
  // (it lies in patches, thickest where something holds it, and slides off steep glass)
  float snow = 0.0;
  if (F.down.w > 0.02 && up.y > 0.45 && sky.x > 0.10) {
    float lies = F.down.w * 0.62 + vnoise(in.p.xz * float2(5.0, 7.0) + 3.7) * 0.45 + (n.y - 0.9) * 1.1 + (1.0 - sky.x) * 0.45 - (m == 2 ? 0.22 : 0.0);
    if (lies > 0.44 && lies < 1.08) lies += vnoise(in.p.xz * 31.0) * 0.30;      // (only where that still decides)
    snow = sstep(0.74, 1.08, lies) * sstep(0.45, 0.75, up.y) * sstep(0.10, 0.35, sky.x) * sstep(0.05, 0.3, F.down.w);
    col = mix(col, float3(0.60, 0.64, 0.70), snow * 0.94); n = normalize(mix(n, up, snow * 0.8));
  }
  float3 r = reflect(v, n); float cosv = saturate(-dot(n, v)), f = 0.04 + 0.96 * pow(1.0 - cosv, 5.0);
  if (m == 11) {      // the lamp's glass: ribs, a small tired bulb behind them, dirt washed down over it
    float2 q = float2(in.p.z + 0.575, in.p.y - 0.4857) / 0.0485; float rib = 0.5 + 0.5 * cos(q.x * 34.0) * fcar_fine(700.0 * length(float2(dx.z, dy.z))), far = length(q * float2(1.0, 1.15)), soil = sstep(0.30, 0.75, vnoise3(float3(q.x * 9.0, q.y * 2.2, 4.0)) * 0.7 + vnoise3(in.p * 260.0) * 0.3) * 0.55 + 0.35 * sstep(-0.1, -0.9, q.y);
    float glow = (0.16 + 1.15 * exp(-dot(q, q) * 7.0) + 0.34 * exp(-far * far * 1.8)) * (0.72 + 0.42 * rib) * (1.0 - 0.75 * soil) * sstep(1.02, 0.86, length(q));
    return mix(float3(0.16, 0.17, 0.15) * (0.6 + 0.6 * rib), float3(0.17, 0.14, 0.09), soil) * light + field_around(r, 0.2, F, A, SV) * f * (1.0 - soil) + float3(1.0, 0.60, 0.20) * lamp * glow;
  }
  if (m == 2) {      // glass: a dull film of dirt, thinner where the wiper went; the dark cabin behind it; the sky softly on it
    float clear = gloss * (1.0 - snow), beam = 1.0; if (F.up.w > 0.3 && F.down.w < 0.02) { bool aside = abs(n0.z) > abs(n0.x); float3 w = fcar_drops(aside ? float2(in.p.x, 1.15 - in.p.y) : float2(in.p.z, in.p.x * -1.15), C.camPos.w, sstep(0.3, 0.9, F.up.w));      // (the side panes lean, but down is down)
      clear = mix(clear, 0.82, w.z * 0.75); r = normalize(r + float3(0.0, -w.y * w.z * 0.9, 0.0)); beam = 1.0 + w.z * (0.55 * w.y + 0.25 * w.x); } float3 behind = float3(0.020, 0.025, 0.021) * (F.up.rgb * 0.8 + F.down.rgb * 0.3);
    return mix(col * light, behind, clear * 0.86) * beam + (field_around(r, 0.35, F, A, SV) + F.sunCol.rgb * 0.05) * f * (0.42 + 0.58 * clear) * saturate(sky.x * 1.3);
  }
  float3 out = col * light;
  float shine = lens ? max(smooth_, 0.8 * (1.0 - soil)) : m == 6 || m == 7 || m == 8 ? 0.8 : smooth_ * (1.0 - snow);
  float seen = f * shine * saturate(sky.x * 1.4 - 0.1) * (1.0 + 0.6 * wet); if (seen > 0.004) out += field_around(r, 1.0 - 0.75 * shine, F, A, SV) * seen;
  if (sun > 0.0) { float3 h = normalize(F.sun.xyz - v); float e = exp2(3.0 + 5.0 * shine); out += F.sunCol.rgb * sun * pow(saturate(dot(n, h)), e) * (e + 2.0) * 0.004 * (0.2 + shine); }
  // the lamp's light on the lid above it and on the bonnet's edge
  if (lamp > 0.0) { float3 q = in.p - float3(-2.13, 0.62, -0.575); float l = length(q); out += col * float3(1.0, 0.62, 0.24) * lamp * (part == 6 ? (front && n0.y > 0.2 ? 0.0 : 1.3) : part == 7 || m == 5 ? 0.7 : 0.6 * sstep(0.03, -0.10, q.x)) * exp(-l * 8.0); }
  return out;
}
#define FCAR_IN FcarO in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], constant FcarU& U [[buffer(6)]], depth2d<float> shade [[texture(5)]], \
  constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], texture2d<float> paint [[texture(0)]], texture2d<float> slope [[texture(1)]], texture2d<float> gloss [[texture(2)]]
/// The mist before it, where there is any (the car stands close to the eye).
inline float3 fcar_air(float3 col, float3 w, constant Cam& C, constant FieldU& F, constant AtmosS& A, texture2d<float> SV) { return field_mist(w, C, F) > 0.006 ? field_air(col, w, C, F, A, SV) : col; }
fragment float4 fcar_fs(FCAR_IN) {
  return float4(fcar_air(fcar_lit(in, front, C, F, U, shade, A, SV, FcarPics{paint, slope, gloss}), in.w, C, F, A, SV), 1.0);
}
