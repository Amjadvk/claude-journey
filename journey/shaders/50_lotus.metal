// Clawper — Koi Pond: an old temple tank in Kerala, seen from its edge. What every part of it shares, the waves, and the light they
// bend on to the bed. The water is the plane y = 0; metres; we look along -z.

struct LotusU {
  float4 sun;      // xyz toward the sun (the moon by night), w night
  float4 sunCol;   // rgb its light, w how strong the nets of light are
  float4 amb;      // rgb light from the sky, w rain 0…1
  float4 bounce;   // rgb light from below, w frost 0…1
  float4 mist;     // rgb its colour, w how thick it lies on the water
  float4 air;      // x how high the mist reaches, y haze per metre, z wind, w time
  float4 hours;    // day, dawn, dusk, night
  float4 leaf;     // the big leaf: xyz its middle, w its radius
  float4 tilt;     // xy how it leans (slope along x and z), z turned by, w how far its near rim is pressed down
  float4 seat;     // the mascot: xz where, y turned by, w how much it is there
  float4 pass;     // x 0 the picture, 1 the mirror, 2 under water; y how many lamps, z lamplight, w how open the flowers are
  float4 moon;     // xyz toward it, w its phase
  float4 glow;     // rgb light round the sun in the mist, w how golden the hour is
  float4 refr;     // xz how far sunlight moves sideways per metre of depth, y ripples' strength, w clouds
  float4 more;     // x which way this screen looks (radians to the right of straight ahead), y the first of the lamps that drift, z how many of them
  float4 toes[4];  // where each leg goes through the water: xz, zw which way it points there, as long as the cut is wider than long
  float4 toeR;     // and how thick each is there (m; 0: that foot is out of the water)
  float4 bed;      // which stones lie here this visit: xy cosine and sine of the turn, z where along the picture they start, w where we stand (x)
};

constant float LOTUS_BED_X = -3.4, LOTUS_BED_Z = -5.2, LOTUS_BED_W = 6.8, LOTUS_BED_D = 4.8;     // what the light nets and shadows cover
constant float LOTUS_SIM_X = -5.7, LOTUS_SIM_Z = -10.5, LOTUS_SIM = 12.0;
constant float LOTUS_BANK = -9.3, LOTUS_LEFT = -6.2, LOTUS_RIGHT = 9.6;                                           // where the steps meet the water

constexpr sampler lotusTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
constexpr sampler lotusTileFast(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(3));
constexpr sampler lotusEdge(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
// (past its borders a picture goes on mirrored: no seam)
constexpr sampler lotusOn(filter::linear, mip_filter::linear, address::mirrored_repeat, max_anisotropy(4));
constexpr sampler lotusZero(filter::linear, mip_filter::linear, address::clamp_to_zero);

// how deep the bed lies: deeper the further out we look, whichever way, and up again to the foot of the steps
// the stones are one painted square laid again and again: every visit it lies turned and moved
inline float2 lotus_stones(float2 xz, constant LotusU& L) { return float2(L.bed.x * xz.x - L.bed.y * xz.y, L.bed.y * xz.x + L.bed.x * xz.y) / 3.4 + float2(L.bed.z, L.bed.z * 1.7); }
inline float lotus_depth(float2 xz) {
  float out = max(-xz.y, abs(xz.x) * 0.9), a = max(out - 1.0, 0.0), b = max(out - 3.0, 0.0);
  float shore = min(min(xz.x - LOTUS_LEFT, LOTUS_RIGHT - xz.x), xz.y - LOTUS_BANK) - 0.70;
  return min(0.40 + 0.055 * a + 0.012 * b * b, 0.40 + 0.55 * max(shore, 0.0));
}
inline float2 lotus_bedUV(float2 xz) { return float2((xz.x - LOTUS_BED_X) / LOTUS_BED_W, (xz.y - LOTUS_BED_Z) / LOTUS_BED_D); }
inline float2 lotus_simUV(float2 xz) { return (xz - float2(LOTUS_SIM_X, LOTUS_SIM_Z)) / LOTUS_SIM; }
inline float2x2 lotus_rot(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, s), float2(-s, c)); }

// Where something under water seems to be: on the line from the eye to the spot where its light leaves the still surface, as far away as the
// light has come. Feet bend at the waterline and the bed lies higher the further we look, as in life.
inline float3 lotus_sink(float3 p, float3 eye) {
  if (p.y >= 0.0) return p;
  float2 to = p.xz - eye.xz;
  float D = length(to), h = eye.y, d = -p.y;
  float x = D * h / (h + d * 0.75);
  for (int i = 0; i < 4; i++) {
    float a = sqrt(x * x + h * h), b = sqrt((D - x) * (D - x) + d * d);
    float f = x / a - 1.333 * (D - x) / b, g = h * h / (a * a * a) + 1.333 * d * d / (b * b * b);
    x = clamp(x - f / g, 0.0, D);
  }
  float2 dir = to / max(D, 1e-4);
  float a = sqrt(x * x + h * h), b = sqrt((D - x) * (D - x) + d * d);
  float3 S = float3(eye.x + dir.x * x, 0.0, eye.z + dir.y * x);
  return eye + (S - eye) * (1.0 + b / a);
}
inline float4 lotus_place(float3 p, constant Cam& C, constant LotusU& L) {
  return C.viewProj * float4(L.pass.x > 1.5 ? lotus_sink(p, C.camPos.xyz) : p, 1.0);
}
// keeps to its own side of the surface (the picture shows both: the water covers what is below)
inline float lotus_side(float y, constant LotusU& L) { return L.pass.x > 2.5 ? -1.0 : L.pass.x > 1.5 ? 0.004 - y : (L.pass.x > 0.5 ? y + 0.002 : 1.0); }

// what the air in a direction shows of the light round the sun
inline float3 lotus_haze(float3 d, constant Cam& C, constant LotusU& L) {
  float s = saturate(dot(d, float3(L.sun.x, abs(L.sun.y) * (C.camPos.y < 0.0 ? -1.0 : 1.0), L.sun.z)));
  return L.mist.rgb + L.glow.rgb * (0.25 * s * s * s + 0.75 * pow(s, 14.0));
}
// The mist: thick on the water, thinner with height, drifting in banks; and the haze of the distance. rgb light it adds, w what still gets through.
inline float4 lotus_air(float3 p, constant Cam& C, constant LotusU& L, texture2d<float> noise) {
  float3 e = C.camPos.xyz; e.y = abs(e.y);
  float3 v = p - C.camPos.xyz;
  float dist = length(v), H = L.air.x, y = max(p.y, 0.0), dy = y - e.y;
  float lie = abs(dy) < 0.01 ? exp(-y / H) : H * (exp(-e.y / H) - exp(-y / H)) / dy;
  float bank = noise.sample(lotusTile, p.xz * float2(0.045, 0.07) + float2(L.air.w * 0.0045, 0.0), level(0)).r;
  float far = max(dist - 2.5, 0.0);
  float thick = L.mist.w * lie * far * (0.35 + 1.5 * bank * bank) + L.air.y * far;
  float T = exp(-thick);
  return float4(lotus_haze(v / dist, C, L) * (1.0 - T), T);
}

// ------------------------------------------------------------------ waves
struct LotusWaveU {
  float4 size;        // x cells, y step (s), z how many splashes, w speed squared times (step / cell) squared
  float4 leaf;        // xz its middle, y its radius, w how fast it moves up
  float4 step;        // x what is left of the speed, y how far the last step lies behind the picture 0…1, z time, w rain
  float4 splash[48];  // xz where, y how wide, w how strongly it pushes the surface up (m/s)
};
// the height next door; the big leaf and the steps stand in the way: waves turn back
inline float lotus_nextDoor(texture2d<float, access::read> was, int2 at, int n, float2 w, float mine, constant LotusWaveU& W) {
  bool solid = length(w - W.leaf.xz) < W.leaf.y || w.y < LOTUS_BANK;
  return solid ? mine : was.read(uint2(clamp(at, 0, n - 1))).x;
}
inline float lotus_between(texture2d<float, access::read> was, int2 at, int n, float k) { float4 q = was.read(uint2(clamp(at, 0, n - 1))); return mix(q.z, q.x, k); }
kernel void lotus_wave_cs(texture2d<float, access::read> was [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                          constant LotusWaveU& W [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  int n = int(W.size.x);
  int2 c = int2(id);
  float4 me = was.read(id);            // x height, y speed, z the height a step ago
  float2 p = float2(LOTUS_SIM_X, LOTUS_SIM_Z) + (float2(id) + 0.5) * (LOTUS_SIM / W.size.x);
  float cell = LOTUS_SIM / W.size.x;
  float around = 0.0, diag = 0.0;
  for (int i = 0; i < 9; i++) {
    if (i == 4) continue;
    int2 o = int2(i % 3, i / 3) - 1;
    float2 w = p + float2(o) * cell;
    // the big leaf and the steps stand in the way: waves turn back
    bool solid = length(w - W.leaf.xz) < W.leaf.y || w.y < LOTUS_BANK;
    float h = solid ? me.x : was.read(uint2(clamp(c + o, 0, n - 1))).x;
    if (i % 2 == 1) around += h; else diag += h;
  }
  float lap = (around * 4.0 + diag - 20.0 * me.x) / 6.0;
  float v = me.y + lap * W.size.w / W.size.y;
  float2 e = float2(min(id, uint2(n - 1) - id)) / 26.0;
  float rim = saturate(min(e.x, e.y));
  v *= W.step.x * (0.86 + 0.14 * rim);
  v += lap * 0.004 / W.size.y;                        // the finest ones die first
  for (int i = 0; i < int(W.size.z); i++) {
    float2 d = p - W.splash[i].xz;
    float r2 = dot(d, d) / (W.splash[i].y * W.splash[i].y);
    if (r2 < 9.0) v += W.splash[i].w * (1.0 - r2 * 0.5) * exp(-r2 * 0.5);      // pushed down in the middle it comes up round it
  }
  float ld = length(p - W.leaf.xz);
  if (ld < W.leaf.y + 3.0 * cell) v += W.leaf.w * exp(-abs(ld - W.leaf.y) / cell);
  v = clamp(v, -0.6, 0.6);
  float h = clamp((me.x + v * W.size.y) * 0.9994, -0.05, 0.05);
  if (ld < W.leaf.y || p.y < LOTUS_BANK) { h = mix(me.x, 0.0, 0.05); v = 0.0; }
  out.write(float4(h, v, me.x, 0.0), id);
}
kernel void lotus_still_cs(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) { out.write(float4(0.0), id); }
inline float lotus_height(texture2d<float, access::read> was, uint2 id, int2 o, float part) {
  float4 q = was.read(uint2(clamp(int2(id) + o, 0, int(was.get_width()) - 1))); return mix(q.z, q.x, part);
}
// Between two steps, as slopes: rg, b the height, a how much the slope varies.
kernel void lotus_slope_cs(texture2d<float, access::read> was [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                           constant LotusWaveU& W [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 p = float2(LOTUS_SIM_X, LOTUS_SIM_Z) + (float2(id) + 0.5) * (LOTUS_SIM / W.size.x);
  float2 s = float2(lotus_height(was, id, int2(1, 0), W.step.y) - lotus_height(was, id, int2(-1, 0), W.step.y), lotus_height(was, id, int2(0, 1), W.step.y) - lotus_height(was, id, int2(0, -1), W.step.y)) * (W.size.x / (2.0 * LOTUS_SIM));
  if (length(p - W.leaf.xz) < W.leaf.y - 0.03) s = 0.0;
  out.write(float4(s, lotus_height(was, id, int2(0), W.step.y), dot(s, s)), id);
}
// The ripples a breath of wind draws: some waves that fit a square of 2.6 m, each running at its own true speed.
kernel void lotus_ripple_cs(texture2d<float, access::write> out [[texture(0)]], constant float4& T [[buffer(0)]], constant float4* waves [[buffer(1)]],
                            uint2 id [[thread_position_in_grid]]) {
  float2 p = (float2(id) + 0.5) / float(out.get_width()) * 6.2831853;
  float2 s = 0.0;
  for (int i = 0; i < int(T.y); i++) {
    float4 w = waves[i];                              // xy whole waves across, z slope, w phase (already moved on)
    s += normalize(w.xy) * w.z * cos(dot(w.xy, p) + w.w);
  }
  out.write(float4(s, s * s), id);
}
// The rings of raindrops too small and too many for the waves, on a square of 2 m that repeats: cells with one drop in each now and then. rg slopes, b how much they vary.
kernel void lotus_rings_cs(texture2d<float, access::write> out [[texture(0)]], constant float4& T [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  const float cell = 0.2; const int N = 10;
  float2 g = (float2(id) + 0.5) / float(out.get_width()) * float(N), i = floor(g), s = 0.0;
  for (int b = 0; b <= 1; b++) for (int a = 0; a <= 1; a++) {
    float2 c = i + float2(a, b) - step(fract(g), 0.5);
    int2 w = (int2(c) + N) % N;
    float h = hash2i(w + 100), k = floor(T.x * 0.74 + h), ph = fract(T.x * 0.74 + h);
    float2 at = c + 0.5 + 0.7 * (float2(hash2i(w + int2(int(k), 3)), hash2i(w + int2(5, int(k)))) - 0.5), d = (g - at) * cell;
    float r = length(d), front = ph * 0.19, x = (r - front) / 0.0145;
    float amp = (1.0 - ph) * (1.0 - ph) * sstep(0.0, 0.06, ph) * exp(-x * x * 0.35);
    s += d / max(r, 1e-3) * cos(x * 2.4) * amp;
  }
  out.write(float4(s, dot(s, s), 0.0), id);
}
kernel void lotus_probe_cs(texture2d<float, access::sample> slopes [[texture(0)]], device float4* out [[buffer(0)]], constant float4* at [[buffer(1)]], uint id [[thread_position_in_grid]]) {
  out[id] = slopes.sample(linClamp, lotus_simUV(at[id].xy), level(0));
}

// smooth between the cells of a coarse grid (a cubic B-spline in four reads)
inline float4 lotus_soft(texture2d<float> T, float2 uv, float mip = 0.0) {
  float2 n = float2(T.get_width(uint(mip)), T.get_height(uint(mip))), p = uv * n - 0.5, i = floor(p), f = p - i;
  float2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0, w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
  float2 w3 = f * f * f / 6.0, w2 = 1.0 - w0 - w1 - w3, g0 = w0 + w1, g1 = w2 + w3;
  float2 a = (i - 0.5 + w1 / g0) / n, b = (i + 1.5 + w3 / g1) / n;
  return (T.sample(linClamp, float2(a.x, a.y), level(mip)) * g0.x + T.sample(linClamp, float2(b.x, a.y), level(mip)) * g1.x) * g0.y
       + (T.sample(linClamp, float2(a.x, b.y), level(mip)) * g0.x + T.sample(linClamp, float2(b.x, b.y), level(mip)) * g1.x) * g1.y;
}
// how much the wind touches the water here: patches that wander, glassy calm between them
inline float lotus_breeze(float2 xz, constant LotusU& L, texture2d<float> noise) {
  float a = noise.sample(lotusTile, xz * float2(0.055, 0.085) + float2(L.air.w * 0.006, L.air.w * 0.002), level(0)).g;
  float b = noise.sample(lotusTile, xz * float2(0.16, 0.24) - float2(L.air.w * 0.011, 0.0), level(1)).g;
  return 0.10 + 1.45 * sstep(0.44, 0.78, a * 0.75 + b * 0.25);
}

// ------------------------------------------------------------------ the nets of light: rays bent at the surface, crowding on the bed
struct LotusNetOut { float4 pos [[position]]; float2 was; float2 now; };
constant int LOTUS_RAYS_X = 336, LOTUS_RAYS_Z = 238;
vertex LotusNetOut lotus_net_vs(uint vid [[vertex_id]], constant LotusU& L [[buffer(2)]], texture2d<float> waves [[texture(0)]],
                                texture2d<float> ripple [[texture(1)]], texture2d<float> noise [[texture(2)]]) {
  float2 g = float2(float(vid % uint(LOTUS_RAYS_X)) / float(LOTUS_RAYS_X - 1), float(vid / uint(LOTUS_RAYS_X)) / float(LOTUS_RAYS_Z - 1));
  g = g * 1.10 - 0.05;
  float2 xz = float2(LOTUS_BED_X + g.x * LOTUS_BED_W, LOTUS_BED_Z + g.y * LOTUS_BED_D), at = xz - L.refr.xz * 0.45;     // where that ray came in
  // of the waves only what is broad enough to bend light into a soft band; and it is never the same along a crest, so a wake breaks into shorter lines that cross
  float2 s = lotus_soft(waves, lotus_simUV(at), 1.0).xy; s /= sqrt(1.0 + dot(s, s) * 70.0);
  s *= 0.35 + 1.1 * sstep(0.30, 0.70, noise.sample(lotusTile, at * 0.42 + float2(L.air.w * 0.012, 0.0), level(1)).b);
  float2 r = ripple.sample(lotusTile, at / 2.6, level(0)).xy + transpose(lotus_rot(0.9)) * ripple.sample(lotusTile, lotus_rot(0.9) * at / 3.7 + 0.31, level(0)).xy;
  // the calm places keep a little of it: the eye does not see such small slopes, but the light does
  s += r * L.refr.y * (0.80 + 0.35 * lotus_breeze(at, L, noise));
  float deep = min(lotus_depth(xz), 0.62);
  LotusNetOut o;
  o.was = xz;
  o.now = xz - s * deep * 0.92;
  float2 uv = lotus_bedUV(o.now);
  o.pos = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.5, 1.0);
  return o;
}
fragment float4 lotus_net_fs(LotusNetOut in [[stage_in]]) {
  float a = abs(determinant(float2x2(dfdx(in.was), dfdy(in.was)))), b = abs(determinant(float2x2(dfdx(in.now), dfdy(in.now))));
  return float4(min(a / max(b, 1e-9), 6.0));
}
// Light on something under water at p: x the nets (1 where the water is still), y what leaves and fish let through.
inline float2 lotus_light(float3 p, texture2d<float> net, texture2d<float> shade, constant LotusU& L, float blurN, float blurS, bool fish) {
  float up = lotus_depth(p.xz) + p.y;                                // above the bed: where the same light would land
  float2 uv = lotus_bedUV(p.xz + L.refr.xz * up);
  float2 q = min(uv, 1.0 - uv);
  float in = sstep(0.0, 0.05, min(q.x, q.y));
  float n = fish ? net.sample(lotusOn, uv, level(blurN)).r : net.sample(lotusOn, uv, bias(blurN)).r;
  // a crest is never brighter than those of water at rest: many rays in one spot make a wider line, not a blinding one
  n = n < 1.0 ? n : 1.0 + 1.9 * (1.0 - exp((1.0 - n) / 1.9));
  n += 0.42 * exp(-n * 3.2);                                          // where the waves take the light away some always comes in from the side
  n = max(mix(1.0, n, L.sunCol.w * (fish ? 1.0 : 1.45 - 1.05 * sstep(1.7, 4.4, -p.z))), 0.22);
  float2 s = shade.sample(lotusZero, uv, level(blurS)).rg;
  return float2(n, (1.0 - (0.82 - 0.22 * (L.hours.y + L.hours.z) - 0.46 * L.hours.w) * s.r * in) * (fish ? 1.0 - 0.60 * sstep(0.12, 0.26, (s.g - 0.4) / 0.6 - up / 0.6) * in : 1.0 - 0.80 * sstep(0.0, 0.42, s.g) * in));
}
// What the water takes from light on its way down and up to us, and what it adds of its own.
inline float3 lotus_clear(float3 col, float path, constant LotusU& L) {
  float3 T = exp(-float3(0.50, 0.215, 0.36) * path);
  float3 own = float3(0.085, 0.130, 0.055) * (L.amb.rgb * 0.75 + L.sunCol.rgb * 0.14 * max(L.sun.y, 0.06));
  return col * T + own * (1.0 - T) ;
}
