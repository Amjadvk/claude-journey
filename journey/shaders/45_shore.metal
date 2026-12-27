// Clawper — Glowing Shore: a warm beach at the head of a small bay, where the sea lights up when it moves.
//
// Beach coordinates, used by everything: x = metres out to sea from the still waterline (negative up the sand),
// q = metres along the shore (0 beside the camera, growing toward the far side of the bay). The shoreline curves, so
// a table of points along it (ShoreCurve in Shore.swift) turns (x, q) into the world.
//
// One description of the waves drives all of it. Each frame shore_table works out, for every wave and every few
// centimetres of shore, how old the wave is, where its crest is, how far it has broken and where its wash ends. The
// mesh (shore_grid) takes its shape from that; shore_field lets the foam, the light and the wetness be carried along by
// the same water, in a texture laid over the beach; the spray leaves the same crests. So they always agree.

constant int SHORE_NS = 2048;                 // samples along the shore
constant int SHORE_NW = 8;                    // waves alive at once, by index & 7
constant float SHORE_QC = 5.0, SHORE_QA = 6.0, SHORE_V0 = -3.1, SHORE_V1 = 3.95;
constant int SHORE_PL = 160, SHORE_PS = 33;   // the breaker's cross-section: points along it, stages
// the part of the beach the fields cover: x in metres, along the shore as a share of the table
constant float SHORE_FX0 = -8.5, SHORE_FX1 = 11.5, SHORE_FU0 = 0.20, SHORE_FU1 = 0.95;
// the finer patch of sand near us that can be written in
constant float SHORE_SX0 = -5.2, SHORE_SX1 = 1.0, SHORE_SQ0 = 0.0, SHORE_SQ1 = 10.0;

constexpr sampler shoreTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(3));
constexpr sampler shoreTile2(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(2));
constexpr sampler shoreStretch(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(6));
constexpr sampler shoreOnce(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler shoreRound(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
// How coarsely a pattern is read (in tiles; add log2 of the texture's size): once for all its layers, each then read a single
// time. A pixel seen at a low angle is long and narrow; this goes by half its length, as reading it twice along would, which
// is what the costly stretched reads came to.
inline float shore_coarse(float2 a, float2 b) {
  float A = dot(a, a), B = dot(b, b), most = max(A, B);
  return 0.5 * log2(max(max(min(A, B), 0.22 * most), 1e-14));
}

struct shore_U {
  float4 clock;       // x time (s), y seconds between waves, z newest wave's index, w seconds since the last frame
  float4 waves[8];    // by index & 7: x when it breaks at q = 0 (s), y height (m), z seed 0…1, w how high its wash runs (m)
  float4 grid;        // x columns, y rows, z how far the last wave has come up the beach as we leave 0…1
  float4 finger;      // the pointer on the sand: from (x, q) to (x, q)
  float4 press;       // x how hard it draws 0…1, y how wide (m), z a window is being dragged, w 1 when a visit begins and all the sand is dry
  float4 track;       // a turtle on the sand: x, q and which way it heads
  float4 stroke;      // x 1 while it is there, y how deep its flippers have dug in this stroke 0…1
  float4 dug;         // where they dig: x, q and which way it headed
};
struct shore_Wave { float4 a; float4 b; };
// a: x age since it broke (s), y its crest (x), z height (m), w the edge of its wash (x)
// b: x how far up its wash goes (m), y stage of the breaker 0…8, z age of the wash (s), w how fast its edge moves (m/s)
struct shore_Row { float4 a; };
// x the edge of the water (x), y how fast it moves (m/s), z light coming from the breaking water, w where from (x)

// what the beach looks like at this hour
struct shore_Look {
  float4 hours;       // x day, y dusk, z night, w 1 in the morning
  float4 sun;         // xyz toward the sun or the moon, w how bright its disc is
  float4 sunCol;      // its light; w how golden the late afternoon is 0…1
  float4 sky;         // light from the whole sky on level ground, w a number of this visit's own
  float4 glow;        // rgb the sea's own light, w how much of it there is
  float4 lamp;        // xyz the lantern beside the mascot, w its power
  float4 deep;        // rgb the colour of deep water, w how clear it is (1/m)
  float4 seat;        // xz where the mascot sits, y which way it faces, w its shadow
  float4 rain;        // x rain, y mist, z fade to black, w how grey the sky is
  float4 boat;        // where the boat's two ends are (x, z, x, z)
  float4 cloud;       // x how much of it, y how far it has drifted, z shade of palms on the sand, w 1 while something is written in the sand
  float4 cloudSun;    // the light on the clouds; w how much afterglow stands over the sea after sunset
  float4 cloudSky;    // and in their shade; w how late that is 0…1
  float4 netLamp;     // xyz the lamp on the fishing net, w its power
  float4 guest;       // someone walking on the sand: xyz where, w how big (m), 0 nobody
  float4 thin;        // rgb light through the top of a wave, w 1 while something moves in the water
};

inline float shore_qAt(float u) { return SHORE_QC + SHORE_QA * sinh(mix(SHORE_V0, SHORE_V1, u)); }
inline float shore_uAt(float q) { return (asinh((q - SHORE_QC) / SHORE_QA) - SHORE_V0) / (SHORE_V1 - SHORE_V0); }

// the sand, without its small ripples (the same as ShoreGround.bed in Shore.swift)
inline float shore_bed(float x, float q) {
  float y = x < 0.0 ? 0.42 * (1.0 - exp(x * 0.1)) : -0.042 * x - 0.030 * pow(max(x - 0.5, 0.0), 1.4);
  // a low tongue of dry sand where the mascot sits, and a hollow beside the camera that the wash fills
  float k = (q - 4.6) / 2.4, h = (q - 0.4) / 1.9;
  y += 0.22 * exp(-k * k) * sstep(-0.2, -2.6, x);
  y -= 0.026 * exp(-h * h) * sstep(0.5, -2.5, x);
  y += 0.030 * sin(q * 0.42 + 0.6) * sstep(10.0, 18.0, q) * sstep(0.0, -3.0, x);
  return y;
}

// how far a point is from the keel of the boat (its ends stand at these x, q: `stern` and `bow` in Shore.swift)
inline float shore_keel(float x, float q) {
  float2 a = float2(-4.35, 6.62), b = float2(-1.55, 5.42) - a, p = float2(x, q) - a;
  return length(p - b * saturate(dot(p, b) / dot(b, b)));
}
// the wind has banked the sand up against its planks
inline float shore_bank(float x, float q) { float k = (shore_keel(x, q) - 0.40) / 0.20; return 0.055 * exp(-k * k); }
inline float shore_sandy(float x, float q) { return shore_bed(x, q) + shore_bank(x, q); }

// ------------------------------------------------------------------ baked once: tiles of foam, ripples and sand
inline float shore_pn(float2 p, int f, int s) {        // smooth noise that repeats every f cells
  p *= float(f);
  float2 i = floor(p), u = p - i;
  u = u * u * (3.0 - 2.0 * u);
  int2 c = int2(i), o = int2(s * 131, s * 17);
#define corner(x, y) hash2i(((c + int2(x, y)) % f + f) % f + o)
  return mix(mix(corner(0, 0), corner(1, 0), u.x), mix(corner(0, 1), corner(1, 1), u.x), u.y);
#undef corner
}
// round holes with walls where they meet: 0 at the middle of a hole, 1 on the wall
inline float shore_holes(float2 p, int f, int s, float vary) {
  p *= float(f);
  int2 c = int2(floor(p));
  float d[25];
  float a = 1e9, b = 1e9;
  for (int k = 0; k < 25; k++) {
    int2 o = c + int2(k % 5 - 2, k / 5 - 2), w = ((o % f) + f) % f;
    float2 j = float2(hash2i(w + int2(s * 131, s * 17)), hash2i(w + int2(s * 37, s * 211)));
    d[k] = length(float2(o) + 0.05 + 0.9 * j - p) / (1.0 - vary * hash2i(w + int2(s * 71, s * 113)));
    if (d[k] < a) { b = a; a = d[k]; } else b = min(b, d[k]);
  }
  float e = 0.0;
  bool first = true;
  for (int k = 0; k < 25; k++) {
    if (first && d[k] == a) { first = false; continue; }
    e += exp(-9.0 * (d[k] - b));
  }
  return clamp(a / max(b - log(e) / 9.0, 1e-4), 0.0, 1.4);
}
// how it spreads: with this, a threshold of 1 - c leaves a share c of foam
constant float SHORE_LACE[17] = { -0.0151, 0.2114, 0.2890, 0.3446, 0.3901, 0.4312, 0.4689, 0.5048, 0.5391,
                                  0.5726, 0.6065, 0.6416, 0.6795, 0.7204, 0.7681, 0.8305, 1.0608 };
inline float shore_laceH(float2 p) {
  float2 w = p + 0.05 * (float2(shore_pn(p, 4, 1), shore_pn(p, 4, 3)) - 0.5) + 0.022 * (float2(shore_pn(p, 11, 2), shore_pn(p, 11, 4)) - 0.5)
           + 0.008 * (float2(shore_pn(p, 31, 5), shore_pn(p, 31, 6)) - 0.5);
  float h = min(shore_holes(w, 6, 21, 0.45) * 0.95, shore_holes(w, 14, 22, 0.5) * 0.80 + 0.10 + 0.30 * shore_pn(p, 5, 31));
  h = min(h, shore_holes(w, 38, 23, 0.5) * 0.62 + 0.36 + 0.30 * shore_pn(p, 10, 32));
  h += 0.03 * (shore_pn(p, 150, 33) * 0.5 + shore_pn(p, 256, 34) * 0.5 - 0.5);
  int i = 0;
  while (i < 15 && h > SHORE_LACE[i + 1]) i++;
  return saturate((float(i) + (h - SHORE_LACE[i]) / (SHORE_LACE[i + 1] - SHORE_LACE[i])) / 16.0);
}
// foam: r the lace (its walls stand highest), g bubbles, ba slopes of the lace
kernel void shore_bake_foam(texture2d<float, access::write> out [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;                       // (painted a slice at a time)
  float n = float(out.get_width());
  float2 p = (float2(id) + 0.5) / n, e = float2(1.5 / n, 0.0);
  float h = shore_laceH(p);
  float2 g = float2(shore_laceH(p + e.xy) - h, shore_laceH(p + e.yx) - h) * n / 1.5;
  float b = 1.0 - shore_holes(p, 110, 41, 0.6);
  out.write(float4(h, saturate(b), saturate(g * 0.012 + 0.5)), id);
}
// slopes of a choppy surface, made of many small waves that fit the tile exactly
kernel void shore_bake_ripples(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 p = (float2(id) + 0.5) / float(out.get_width()), g = float2(0.0);
  for (int k = 0; k < 90; k++) {
    float a = hash2i(int2(k, 1)) * 6.2831, r = 2.0 + 30.0 * pow(hash2i(int2(k, 2)), 2.0);
    float2 v = round(float2(cos(a), sin(a)) * r);
    float n = length(v);
    if (n < 1.0) continue;
    g += v / n * cos(6.2831 * (dot(v, p) + hash2i(int2(k, 3)))) * pow(n, -0.45);
  }
  out.write(float4(g * 0.16, 0.0, 1.0), id);
}
// sand: r its grain, g larger blotches, ba slopes
inline float shore_grainH(float2 p) {
  float h = 0.55 * shore_pn(p, 9, 51) + 0.30 * shore_pn(p, 23, 52) + 0.16 * shore_pn(p, 61, 53) + 0.09 * shore_pn(p, 170, 54);
  float2 c = p * 26.0;
  // the odd dimple: where a bubble came up, or a drop fell
  float d = shore_holes(p, 17, 55, 0.7);
  h -= 0.22 * exp(-d * d * 60.0) * step(0.72, shore_pn(floor(c) / 26.0, 13, 56));
  return h;
}
kernel void shore_bake_sand(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float n = float(out.get_width());
  float2 p = (float2(id) + 0.5) / n, e = float2(1.0 / n, 0.0);
  float2 g = float2(shore_grainH(p + e.xy) - shore_grainH(p - e.xy), shore_grainH(p + e.yx) - shore_grainH(p - e.yx)) * n * 0.5;
  uint2 i = id;
  float s = hash2i(int2(i)) * 0.55 + hash2i(int2(i / 2) + 77) * 0.3 + hash2i(int2(i / 3) + 191) * 0.15;
  float b = 0.5 * shore_pn(p, 5, 57) + 0.3 * shore_pn(p, 13, 58) + 0.2 * shore_pn(p, 37, 59);
  out.write(float4(s, b, saturate(g.x * 0.02 + 0.5), saturate(g.y * 0.02 + 0.5)), id);
}
// How the dry sand of this beach lies, which never changes: r how the wind's ripples wander, g where they stand higher, b how
// far the border of the damp sand is scalloped (m). x runs over SHORE_LX0…1, along the shore it is laid out like the fields.
constant float SHORE_LX0 = -14.5, SHORE_LX1 = 1.5;
inline float2 shore_across(float x, float q) { return float2(q * 0.34 - x * 0.94, q * 0.94 + x * 0.34); }
kernel void shore_bake_lie(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(out.get_width(), out.get_height());
  float x = mix(SHORE_LX0, SHORE_LX1, uv.x), q = shore_qAt(mix(SHORE_FU0, SHORE_FU1, uv.y));
  float2 r = shore_across(x, q);
  float wander = 11.0 * vnoise(r * float2(0.55, 0.62)) + 3.4 * vnoise(r * float2(1.6, 1.9) + 7.0) + 1.0 * vnoise(r * float2(5.0, 6.0) + 3.0);
  float tongue = 1.60 * (vnoise(float2(q * 0.85, x * 0.35 + 2.0)) - 0.5) + 0.75 * (vnoise(float2(q * 2.3 + 5.0, x * 0.9)) - 0.5);
  out.write(float4(wander, vnoise(r * 0.9 + 21.0), tongue, 0.0), id);
}
// tumbling white water: soft billows on billows, round on top and never sharp in the folds. r height, g fine froth, ba slopes
inline float shore_heapH(float2 p) {
  float2 w = p + 0.045 * (float2(shore_pn(p, 5, 71), shore_pn(p, 5, 72)) - 0.5) + 0.02 * (float2(shore_pn(p, 13, 73), shore_pn(p, 13, 74)) - 0.5);
  float a = 0.0, k = 0.5, n = 0.0;
  int f = 5;
  for (int i = 0; i < 6; i++) {
    float v = shore_pn(w, f, 81 + i) * 2.0 - 1.0;
    a += k * sqrt(v * v + 0.03);
    n += k; k *= 0.60; f = f * 2 + 1;
  }
  return saturate(a / n * 1.55 - 0.18);
}
kernel void shore_bake_heap(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float n = float(out.get_width());
  float2 p = (float2(id) + 0.5) / n, e = float2(1.0 / n, 0.0);
  float h = shore_heapH(p);
  float2 g = float2(shore_heapH(p + e.xy) - h, shore_heapH(p + e.yx) - h) * n;
  float fine = 0.5 * shore_pn(p, 60, 91) + 0.3 * shore_pn(p, 130, 92) + 0.2 * shore_pn(p, 250, 93);
  out.write(float4(h, fine, saturate(g.x * 0.03 + 0.5), saturate(g.y * 0.03 + 0.5)), id);
}
// clouds, seen from below: how thick. Two layers that fit the tile: heaps and thin combed streaks
kernel void shore_bake_cloud(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 p = (float2(id) + 0.5) / float(out.get_width());
  float2 w = p + 0.10 * (float2(shore_pn(p, 4, 101), shore_pn(p, 4, 102)) - 0.5) + 0.03 * (float2(shore_pn(p, 13, 103), shore_pn(p, 13, 104)) - 0.5);
  float a = 0.0, k = 0.5, n = 0.0, b = 0.0;
  int f = 4;
  for (int i = 0; i < 7; i++) {
    a += k * shore_pn(w, f, 110 + i);
    b += k * shore_pn(float2(w.x * 1.0, w.y * 3.0 - floor(w.y * 3.0)), f, 130 + i);
    n += k; k *= 0.55; f = f * 2;
  }
  out.write(float4(a / n, b / n, 0.0, 1.0), id);
}
// the shade of palm fronds on the ground, soft as the sun makes it
kernel void shore_bake_shade(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 p = (float2(id) + 0.5) / float(out.get_width());
  float s = 0.0;
  for (int tree = 0; tree < 2; tree++) {
    float2 mid = tree == 0 ? float2(0.30, 0.34) : float2(0.76, 0.80);
    float2 d = fract(p - mid + 0.5) - 0.5;
    float r = length(d), a = atan2(d.y, d.x);
    float reach = tree == 0 ? 0.40 : 0.33;
    for (int k = 0; k < 13; k++) {
      float az = float(k) * 0.4833 + 0.32 * (hash2i(int2(k, tree + 5)) - 0.5);
      float len = reach * (0.75 + 0.3 * hash2i(int2(k, tree + 9)));
      // the frond bends round as it goes out
      float bend = (hash2i(int2(k, tree + 13)) - 0.5) * 1.1 * r / reach;
      float da = a - az - bend;
      da -= 6.28318 * round(da / 6.28318);
      float across = da * r, f = r / len;
      if (f > 1.05) continue;
      float wide = 0.055 * pow(max(sin(3.1416 * min(1.0, f * 0.82 + 0.18)), 0.0), 0.7);
      float leaf = sstep(wide, wide * 0.55, abs(across));
      float comb = 0.62 + 0.38 * sin(r * 520.0 - abs(across) * 420.0 + float(k));
      float rib = sstep(0.006, 0.002, abs(across));
      s = max(s, max(leaf * mix(0.95, comb, 0.75), rib) * sstep(1.05, 0.85, f));
    }
    s = max(s, sstep(0.030, 0.014, r));
  }
  out.write(float4(s), id);
}

// ------------------------------------------------------------------ the waves
// how the breaker's stage follows its age: 0 swell, 2 upright, 3 pitching, 5 the lip lands, 7 a rolling front, 8 spent
constant float SHORE_AGE[11] = { -7.0, -3.4, -1.6, -0.6, -0.05, 0.40, 0.80, 1.15, 1.60, 2.40, 3.40 };
constant float SHORE_STG[11] = {  0.0,  0.2,  1.0,  1.9,  2.5,   3.3,  4.3,  5.0,  6.0,  7.0,  8.0 };
inline float shore_stage(float age) {
  if (age <= SHORE_AGE[0]) return 0.0;
  if (age >= SHORE_AGE[10]) return 8.0;
  int i = 0;
  while (age > SHORE_AGE[i + 1]) i++;
  int a = max(i - 1, 0), b = min(i + 2, 10);
  float h = SHORE_AGE[i + 1] - SHORE_AGE[i], t = (age - SHORE_AGE[i]) / h;
  float m0 = (SHORE_STG[i + 1] - SHORE_STG[a]) / (SHORE_AGE[i + 1] - SHORE_AGE[a]) * h;
  float m1 = (SHORE_STG[b] - SHORE_STG[i]) / (SHORE_AGE[b] - SHORE_AGE[i]) * h;
  float t2 = t * t, t3 = t2 * t;
  return (2.0 * t3 - 3.0 * t2 + 1.0) * SHORE_STG[i] + (t3 - 2.0 * t2 + t) * m0 + (3.0 * t2 - 2.0 * t3) * SHORE_STG[i + 1] + (t3 - t2) * m1;
}

constant float SHORE_BREAK = 6.2;             // where the waves break (x)
constant float SHORE_LAG = 19.0;              // how much later it breaks at the far end of the bay (s)
constant float SHORE_WASH = 2.45;             // seconds from breaking to the wash setting off up the sand
constant float SHORE_UP = 2.7, SHORE_DOWN = 5.2;

inline float shore_crest(float age) { return SHORE_BREAK - 2.2 * age + (age < 0.0 ? 0.045 : 0.10) * age * age; }
// where the foot of the rolling front is, ahead of the crest
inline float shore_toe(float age, float H) { return shore_crest(age) - 1.62 * H * sstep(0.2, 1.3, age); }

// The edge of a wash: many rounded lobes, each running up a little earlier or later, higher or lower; where two meet
// they leave a cusp.
inline float shore_edge(float q, float wash, float from, float rise, float seed, float wide, float late) {
  float n = floor(q / wide), sum = exp(-9.0 * 5.0);
  for (int j = -2; j <= 2; j++) {
    int2 id = int2(int(n) + j, int(seed * 977.0));
    float h0 = hash2i(id), h1 = hash2i(id + 311), h2 = hash2i(id + 719), h3 = hash2i(id + 1301);
    float c = (n + float(j) + 0.2 + 0.6 * h0) * wide, u = (q - c) / (wide * (0.80 + 0.65 * h1));
    float t = wash - late * h3;
    if (t <= 0.0) continue;
    float top = rise * (0.62 + 0.38 * h2) * (1.0 - u * u);
    if (top < -0.4) continue;
    // where the sand is that high
    float lo = -10.0, hi = 5.0;
    for (int k = 0; k < 11; k++) { float m = 0.5 * (lo + hi); if (shore_bed(m, q) > top) lo = m; else hi = m; }
    float x = 0.5 * (lo + hi);
    float up = saturate(t / SHORE_UP), dn = saturate((t - SHORE_UP) / SHORE_DOWN);
    float e = mix(from, x, 1.0 - (1.0 - up) * (1.0 - up));
    sum += exp(-5.0 * mix(e, max(from, 0.6), pow(dn, 1.8)));      // (a soft minimum: where two lobes meet the cusp is round)
  }
  return -log(sum) / 5.0;
}

kernel void shore_table(device shore_Wave* T [[buffer(0)]], constant shore_U& U [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
  int i = int(id.x), w = int(id.y);
  float q = shore_qAt(float(i) / float(SHORE_NS - 1));
  float4 W = U.waves[w];
  float seed = W.z * 97.0;
  // the break runs along the beach, away from the camera, and in uneven sections
  float lag = SHORE_LAG * (1.0 - exp(-max(q, -8.0) / 75.0));
  float uneven = vnoise(float2(q * 0.16 + seed, seed)) - 0.5;
  float fine = vnoise(float2(q * 0.55 + seed * 1.7, seed + 9.0)) - 0.5;
  float ragged = vnoise(float2(q * 2.3 + seed * 2.9, seed + 3.0)) - 0.5;
  float age = U.clock.x - W.x - lag - uneven * 1.5;
  // (as long as it stands the wave is smooth along its length: the small unevenness comes as it falls, or its face would be pleated)
  age -= (fine * 0.42 + ragged * 0.16) * sstep(-0.9, 0.9, age) + fine * 0.10 * sstep(0.9, -0.9, age);
  float shelter = mix(1.0, 0.16, sstep(15.0, 40.0, q));        // hardly more than ripples on the far side of the bay, behind the boat
  float H = W.y * (0.80 + 0.42 * vnoise(float2(q * 0.11 + seed * 0.3, seed + 4.0))) * shelter;
  shore_Wave o;
  float grow = mix(0.17, 1.0, sstep(-9.5, -1.0, age));
  H *= 1.0 + 0.7 * (vnoise(float2(q * 0.30 + seed, seed + 6.0)) - 0.5) * sstep(-2.0, -7.0, age);     // (far out no crest is even)
  float wash = age - SHORE_WASH;
  // (the wash keeps the wave's own time along the shore, without the break's small unevenness)
  float from = shore_toe(SHORE_WASH, H), rise = W.w * mix(1.0, 0.6, sstep(25.0, 90.0, q));
  float e1 = 9.0, ve = 0.0;
  if (wash > 0.0 && wash < SHORE_UP + SHORE_DOWN + 2.0) {
    e1 = min(shore_edge(q, wash, from, rise, W.z, 2.9, 0.75), from + 0.3);
    ve = (min(shore_edge(q, wash + 0.05, from, rise, W.z, 2.9, 0.75), from + 0.3) - e1) / 0.05;
  }
  if (U.grid.z > 0.0 && w == ((int(U.clock.z) - 7) % 8 + 8) % 8) {
    // we are leaving: the slot of the oldest wave, long spent, becomes one more sheet of water that runs all the way up to us
    wash = SHORE_UP * 0.55; age = 5.9;
    float up = mix(3.0, -10.5, U.grid.z) + 0.9 * (vnoise(float2(q * 0.55, seed)) - 0.5) + 0.35 * (vnoise(float2(q * 1.9, seed)) - 0.5) - 0.02 * (q - 3.0) * (q - 3.0) * 0.4;
    e1 = up; ve = -3.0;
  }
  o.a = float4(age, shore_crest(age), H * grow, wash > 0.0 ? e1 : shore_toe(age, H * grow));
  o.b = float4(rise, shore_stage(age), wash, ve);
  T[w * SHORE_NS + i] = o;
}

// The washes run up in lobes, but the water in them moves as one: its speed is evened out along the shore, so the foam it
// carries is not torn into threads where two lobes meet.
kernel void shore_even(device float2* V [[buffer(0)]], const device shore_Wave* T [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
  float q = shore_qAt(float(id.x) / float(SHORE_NS - 1)), sum = 0.0;
  float2 v = float2(0.0);
  for (int k = -8; k <= 8; k++) {
    int i = clamp(int(shore_uAt(q + float(k) * 0.9) * float(SHORE_NS - 1) + 0.5), 0, SHORE_NS - 1);
    float w = exp(-float(k * k) / 26.0);
    shore_Wave a = T[int(id.y) * SHORE_NS + i];
    v += float2(a.b.w, min(a.a.w, 2.6)) * w; sum += w;
  }
  V[int(id.y) * SHORE_NS + int(id.x)] = v / sum;
}

// where the water ends along the shore, and the light the breaking waves throw on the sand
kernel void shore_rows(device shore_Row* R [[buffer(0)]], constant shore_U& U [[buffer(1)]], const device shore_Wave* T [[buffer(2)]],
                       uint id [[thread_position_in_grid]]) {
  float q = shore_qAt(float(id) / float(SHORE_NS - 1));
  // still water ends in a slightly wandering line
  float edge = 0.10 + 0.22 * vnoise(float2(q * 0.7, 3.0)), v = 0.0;
  for (int k = 0; k < SHORE_NW; k++) {
    shore_Wave w = T[k * SHORE_NS + int(id)];
    if (w.a.x > 1.0 && w.a.w < edge) { edge = w.a.w; v = w.b.w; }
  }
  float glow = 0.0, from = 0.0, sum = 0.0;
  for (int k = -8; k <= 8; k++) {
    int i = clamp(int(shore_uAt(q + float(k) * 0.7) * float(SHORE_NS - 1)), 0, SHORE_NS - 1);
    float w = exp(-float(k * k) / 22.0);
    for (int m = 0; m < SHORE_NW; m++) {
      shore_Wave v = T[m * SHORE_NS + i];
      float g = sstep(-0.5, 1.2, v.a.x) * exp(-max(v.a.x - 1.2, 0.0) / 1.5) * v.a.z * w;
      glow += g; from += g * (v.a.y - 0.6 * v.a.z);
    }
    sum += w;
  }
  R[id].a = float4(edge, v, glow / sum, glow > 1e-4 ? from / glow : 3.0);
}

// ------------------------------------------------------------------ what the water carries
// Two textures over the beach. A: r how much of the surface is foam, g how freshly stirred it is (its light), ba how far
// its pattern has been carried (q, x). B: r seconds since the water left, g how fast it runs, ba a second count of how far.
// A pattern that is carried for long gets sheared into threads. So there are two counts, each begun afresh every few seconds,
// in turn, while the other one is seen.
constant float SHORE_FRESH = 4.6;
inline float2 shore_turns(float t) { return float2(t, t + 0.5 * SHORE_FRESH) / SHORE_FRESH; }
inline float2 shore_fieldAt(float x, float u) { return float2((x - SHORE_FX0) / (SHORE_FX1 - SHORE_FX0), (u - SHORE_FU0) / (SHORE_FU1 - SHORE_FU0)); }
kernel void shore_field(texture2d<float> A0 [[texture(0)]], texture2d<float> B0 [[texture(1)]],
                        texture2d<float, access::write> A1 [[texture(2)]], texture2d<float, access::write> B1 [[texture(3)]],
                        texture2d<float> ripT [[texture(4)]], constant shore_U& U [[buffer(1)]], const device shore_Wave* T [[buffer(2)]],
                        constant Cam& C [[buffer(3)]], const device float4* S [[buffer(4)]], const device float2* Even [[buffer(5)]],
                        constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]], uint2 id [[thread_position_in_grid]]) {
  float2 size = float2(A0.get_width(), A0.get_height()), uv = (float2(id) + 0.5) / size;
  float x = mix(SHORE_FX0, SHORE_FX1, uv.x), u = mix(SHORE_FU0, SHORE_FU1, uv.y), q = shore_qAt(u), t = U.clock.x, dt = U.clock.w;
  int row = clamp(int(u * float(SHORE_NS - 1) + 0.5), 0, SHORE_NS - 1), newest = int(U.clock.z);
  float2 v = float2(0.0);                                      // along the shore, out to sea (m/s)
  float under = x > 0.25 ? 1.0 : 0.0, foam = 0.0, heat = 0.0;
  // (the light is born in patches; all else the wave leaves behind is dark froth)
  float patches = x > 6.5 ? 0.0 : sstep(0.30, 0.72, vnoise(float2(q * 1.1, x * 1.3 + 0.8 * t)) * 0.6 + 0.4 * vnoise(float2(q * 3.7, x * 3.9 + 0.8 * t)));
  for (int j = newest - 7; j <= newest; j++) {
    int at = ((j % 8 + 8) % 8) * SHORE_NS + row;
    shore_Wave w = T[at];
    float age = w.a.x, wash = w.b.z, H = w.a.z, s = x - w.a.w;
    if (age < 0.5 || s <= 0.0 || wash > SHORE_UP + SHORE_DOWN + 1.5) continue;
    if (wash > 0.0) {
      float2 even = Even[at];
      float prof = min((3.2 - min(x, 3.2)) / (3.2 - even.y), 1.3);
      v.y = mix(v.y, even.x * prof, sstep(0.0, 0.25, s));
      float run = saturate(-w.b.w / 1.6);
      float rim = exp(-s / (0.05 + 0.22 * run)) * run + (1.0 - saturate(wash / 0.9)) * exp(-s / 0.9);
      foam = max(foam, rim);
      heat = max(heat, rim * (0.35 + 0.65 * run) * mix(0.70 * patches, 0.55 + 0.45 * patches, sstep(0.3, 1.2, wash)));
      if (x < 2.0) under = 1.0;
    } else {
      float r = sstep(0.0, 0.12, s) * (1.0 - sstep(0.4 * H, 1.5 * H, x - w.a.y)) * sstep(0.85, 1.25, age);
      v.y = mix(v.y, -1.9, r);
      foam = max(foam, r);
      heat = max(heat, r * (0.22 + 0.78 * exp(-s / 0.30)) * patches);
    }
  }
  // it curls a little as it goes, and the pointer and the windows push it aside
  float2 eddy = ripT.sample(shoreTile2, float2(q, x) * 0.13 + float2(0.011, -0.007) * t, level(2.0)).xy;
  v += eddy * (0.05 + 0.10 * length(v)) * under;
  float stir = 0.0;
  if (D.info.z > 0.5) {
    float4 c = S[row];
    float4 p = C.viewProj * float4(c.x + c.z * x, 0.03, c.y + c.w * x, 1.0);
    if (p.w > 0.1) {
      float2 wind = stir_wind(desk_uv(p.xy / p.w, D), flow);
      float span = p.w * 2.0 / C.viewport.z;                   // metres in a screen height, there
      float3 right = normalize(float3(C.viewProj[0].x, 0.0, C.viewProj[2].x));
      float3 ahead = float3(right.z, 0.0, -right.x);
      float3 m = (right * wind.x + ahead * wind.y * 2.4) * span;
      m *= 1.0 / (1.0 + 0.4 * length(m));
      v += float2(dot(m, float3(c.w, 0.0, -c.z)), dot(m, float3(c.z, 0.0, c.w))) * 0.9 * under;
      stir = min(length(m) * 0.5, 1.0) * under;
    }
  }
  float2 back = shore_fieldAt(x - v.y * dt, shore_uAt(q - v.x * dt));
  bool moves = under > 0.5 || foam > 0.0;
  float4 a = A0.sample(linClamp, moves ? back : uv), c0 = B0.sample(linClamp, moves ? back : uv);
  float2 on = shore_turns(t), was = shore_turns(t - dt), gone = v * float2(1.0, 0.5) * dt * step(0.5, under);
  a.zw = floor(on.x) > floor(was.x) ? float2(0.0) : a.zw - gone;
  c0.zw = floor(on.y) > floor(was.y) ? float2(0.0) : c0.zw - gone;
  // fresh foam is dense and short-lived; the lace it leaves lasts; stranded on the sand it soon goes out
  float f = a.x;
  f *= exp(-dt * (0.75 * sstep(0.45, 0.95, f) + (under > 0.5 ? 0.17 : 0.75)));
  // its light dies quickly at first, and then glimmers on for a while where the water was last
  float h = a.y * exp(-dt * (0.30 + 0.85 * sstep(0.30, 0.95, a.y)));
  h += stir * 0.10 * dt * h * 6.0;                             // stirring fans the light that is there, it adds none
  f = max(f, foam); h = max(h, heat);
  float b = 0.0;
  if (under < 0.5) {
    // (the damp creeps a hand's breadth beyond where the water was, so that the wet sand has no hard border)
    int2 i = int2(id), n = int2(size) - 1;
    float by = min(min(B0.read(uint2(max(i.x - 1, 0), i.y)).x, B0.read(uint2(min(i.x + 1, n.x), i.y)).x),
                   min(B0.read(uint2(i.x, max(i.y - 1, 0))).x, B0.read(uint2(i.x, min(i.y + 1, n.y))).x));
    b = U.press.w > 0.0 ? 90.0 : min(min(B0.read(id).x, by + 4.0) + dt, 90.0);
  }
  A1.write(float4(f, h, a.zw), id);
  B1.write(float4(b, length(v), c0.zw), id);
}

// ------------------------------------------------------------------ writing in the sand
// What was pressed into the sand on a fine patch near us: r how deep (m), g the water that has seeped in, b how smooth it was
// rubbed, a the low bank a board pushed up in front of it (m). Only what was pressed is kept; how the sand beside it is
// pushed up follows from that (shore_relief), so it does not matter in which order or how often a place is touched.
inline float2 shore_sandUV(float x, float q) { return float2((x - SHORE_SX0) / (SHORE_SX1 - SHORE_SX0), (q - SHORE_SQ0) / (SHORE_SQ1 - SHORE_SQ0)); }
inline float2 shore_sandAt(float2 uv) { return float2(mix(SHORE_SX0, SHORE_SX1, uv.x), mix(SHORE_SQ0, SHORE_SQ1, uv.y)); }
// what time and the water do to it: a few times a second, wherever something was written
kernel void shore_age(texture2d<float> H0 [[texture(0)]], texture2d<float, access::write> H1 [[texture(1)]], constant shore_U& U [[buffer(1)]],
                      const device shore_Row* Rows [[buffer(2)]], constant uint2& corner [[buffer(6)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + corner;
  float2 px = 1.0 / float2(H0.get_width(), H0.get_height()), uv = (float2(id) + 0.5) * px, p = shore_sandAt(uv);
  float dt = U.clock.w;
  float4 h = H0.read(id);
  float mean = 0.25 * (H0.sample(linClamp, uv + float2(px.x, 0) * 2.0).x + H0.sample(linClamp, uv - float2(px.x, 0) * 2.0).x
                     + H0.sample(linClamp, uv + float2(0, px.y) * 2.0).x + H0.sample(linClamp, uv - float2(0, px.y) * 2.0).x);
  float ri = clamp(shore_uAt(p.y) * float(SHORE_NS - 1), 0.0, float(SHORE_NS - 2));
  float4 row = mix(Rows[int(ri)].a, Rows[int(ri) + 1].a, fract(ri));
  float under = sstep(0.0, 0.12, p.x - row.x);
  // the water levels it, the quicker the faster it runs; out of its reach the edges crumble and the wind fills it
  h.x = mix(h.x, mean, saturate(dt * mix(0.20, 3.0, under)));
  h.x *= exp(-dt * ((U.stroke.x > 0.0 ? 0.012 : 0.09) + under * (0.20 + 0.30 * saturate(abs(row.y) / 1.5))));
  h.zw *= exp(-dt * float2(0.08 + 0.5 * under, 0.09 + 1.2 * under));
  h.y = under > 0.0 ? mix(h.y, 1.0, saturate(dt * 3.0)) : h.y * exp(-dt / 9.0);
  H1.write(h, id);
}
// what presses it right now: every frame, only where that is
kernel void shore_write(texture2d<float, access::read_write> H [[texture(0)]], constant shore_U& U [[buffer(1)]], const device shore_Row* Rows [[buffer(2)]], constant Cam& C [[buffer(3)]],
                        constant uint2& corner [[buffer(6)]], constant Desk& D [[buffer(13)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + corner;
  float2 p = shore_sandAt((float2(id) + 0.5) / float2(H.get_width(), H.get_height()));
  float x = p.x, q = p.y, dt = U.clock.w;
  float4 h = H.read(id);
  if (U.press.x > 0.0) {
    // A finger: a round trough with crumbling edges. (press.x: how far it has come since it touched the sand, finger: its last hand's
    // breadth, up to where it is.) It goes in gently and comes out gently; and on sand that is still wet it leaves no more than a dent.
    float2 a = U.finger.xy, ba = U.finger.zw - a;
    float len = length(ba), k = saturate(dot(p - a, ba) / max(len * len, 1e-8)), behind = len * (1.0 - k), wide = max(0.30, 5.0 * U.press.y);
    float d = length(p - a - ba * k) / U.press.y;
    if (d < 2.0) {
      float deep = min(U.press.y, 0.060) * 0.30 * sstep(0.0, wide, U.press.x - behind) * mix(0.30, 1.0, sstep(0.0, wide, behind));
      float wet = max(sstep(-1.3, -0.2, x - Rows[clamp(int(shore_uAt(q) * float(SHORE_NS - 1)), 0, SHORE_NS - 1)].a.x), 0.8 * sstep(-3.0, -1.5, x));
      h.x = max(h.x, deep * (1.0 - 0.72 * wet) * (1.0 - sstep(0.0, 1.70, d + 0.17 * (vnoise(p * 0.45 / U.press.y) - 0.5) + 0.035 * (vnoise(p * 1.7 / U.press.y) - 0.5))));
    }
  }
  if (U.stroke.x > 0.0) {
    // the turtle drags its belly, a broad smooth trough, and its flippers dig a row of hollows on each side
    float2 d = p - U.track.xy;
    float l = dot(d, U.track.zw), w = abs(dot(d, float2(-U.track.w, U.track.z)));
    if (abs(l) < 0.16 && w < 0.36) h.x = max(h.x, 0.034 * (1.0 - sstep(0.12, 0.30, w + 0.05 * (vnoise(p * 15.0) - 0.5))) * sstep(0.16, 0.08, abs(l)));
    if (U.stroke.y > 0.0) {
      d = p - U.dug.xy;
      l = dot(d, U.dug.zw); w = abs(dot(d, float2(-U.dug.w, U.dug.z)));
      float2 f = float2(l - 0.16 + 2.4 * max(w - 0.34, 0.0) * max(w - 0.34, 0.0), w - 0.46);     // (short commas: long ones run into each other)
      h.x = max(h.x, 0.050 * U.stroke.y * (1.0 - sstep(0.2, 1.5, length(f / float2(0.070, 0.105)) + 0.5 * (vnoise(p * 13.0) - 0.5))));
    }
  }
  if (U.press.z > 0.0) {
    float4 c = C.viewProj * float4(x, shore_bed(x, q), -q, 1.0);
    if (c.w > 0.1) {
      float2 s = desk_uv(c.xy / c.w, D);
      for (int k = 0; k < int(D.info.x); k++) {
        if (D.moves[k].z < 0.05) continue;
        float out = desk_edge(s, D.rects[k], D.info.w) * c.w * 2.0 / C.viewport.z;     // metres outside its edge
        if (out > 0.45) continue;
        // A board: what it passes over is rubbed smooth and pressed down, a little more with every hand's breadth it is dragged across,
        // so that its track begins and ends as softly as it lies between its rounded, wandering edges.
        float d = out + 0.12 * (vnoise(p * 1.9) - 0.5) + 0.04 * (vnoise(p * 6.0 + 3.0) - 0.5);
        float gone = length(D.moves[k].xy) * dt * 6.0, in = 1.0 - sstep(-0.24, 0.06, d);
        h.z = max(h.z, min(h.z + gone, in));
        float deep = 0.018 * sstep(0.0, 1.0, h.z);
        h.x = h.x < deep ? deep : mix(h.x, deep, saturate(gone * in * 2.0));
        // and it pushes a low bank before it and to its sides, none behind it
        float2 off = (s - clamp(s, D.rects[k].xy, D.rects[k].zw)) * float2(D.info.w, 1.0), way = D.moves[k].xy;
        float ahead = sstep(-0.60, 0.10, dot(off, way) / max(length(off) * length(way), 1e-5)) * sstep(0.0, 0.10, out);
        float r = (d - 0.15) / 0.095;
        h.w = mix(h.w * (1.0 - saturate(gone * 4.0) * in), max(h.w, 0.020 * exp(-r * r) * ahead * (0.75 + 0.5 * vnoise(p * float2(3.0, 3.6)))), saturate(gone * 2.5));
      }
    }
  }
  H.write(h, id);
}
// how high the sand stands there: what was pressed out of a hollow lies around it as a rounded rim
kernel void shore_heap(texture2d<float> H [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant uint2& corner [[buffer(6)]],
                       uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + corner;
  float2 px = 1.0 / float2(H.get_width(), H.get_height()), uv = (float2(id) + 0.5) * px;
  float4 h = H.read(id);
  float around = 0.0;
  for (int k = 0; k < 8; k++) {
    float a = float(k) * 0.7854 + 0.3, r = k & 1 ? 6.5 : 3.5;
    around += H.sample(linClamp, uv + float2(cos(a), sin(a)) * r * px).x;
  }
  around *= 0.125;
  float2 p = shore_sandAt(uv);
  out.write(float4(1.55 * max(around - h.x, 0.0) * (around > 0.0005 ? 0.75 + 0.40 * vnoise(p * 9.0) + 0.16 * vnoise(p * 31.0) : 1.0) + h.w - h.x), id);
}
// its height, and its slope both ways
kernel void shore_relief(texture2d<float> H [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant uint2& corner [[buffer(6)]],
                         uint2 at [[thread_position_in_grid]]) {
  int2 id = int2(at + corner), n = int2(H.get_width(), H.get_height()) - 1;
#define h(dx, dy) H.read(uint2(clamp(id + int2(dx, dy), int2(0), n))).x
  float2 cell = float2(SHORE_SX1 - SHORE_SX0, SHORE_SQ1 - SHORE_SQ0) / float2(n + 1);
  float2 g = float2(2.0 * (h(1, 0) - h(-1, 0)) + h(1, 1) - h(-1, 1) + h(1, -1) - h(-1, -1), 2.0 * (h(0, 1) - h(0, -1)) + h(1, 1) - h(1, -1) + h(-1, 1) - h(-1, -1)) / (8.0 * cell);
  out.write(float4(h(0, 0), g, 0.0), uint2(id));
#undef h
}
// small waves from what moves in the water: the plain wave equation. r height now, g a moment ago
kernel void shore_wavelets(texture2d<float> W0 [[texture(0)]], texture2d<float, access::write> W1 [[texture(1)]], constant shore_U& U [[buffer(1)]],
                           const device shore_Row* Rows [[buffer(2)]], constant Cam& C [[buffer(3)]], constant Desk& D [[buffer(13)]],
                           uint2 id [[thread_position_in_grid]]) {
  int2 i = int2(id), n = int2(W0.get_width(), W0.get_height()) - 1;
  float2 uv = (float2(id) + 0.5) / float2(n + 1);
  float x = mix(SHORE_FX0, SHORE_FX1, uv.x), u = mix(SHORE_FU0, SHORE_FU1, uv.y), q = shore_qAt(u);
#define near(dx, dy) W0.read(uint2(clamp(i + int2(dx, dy), int2(0), n))).x
  float2 h = W0.read(id).xy;
  float around = (near(1, 0) + near(-1, 0) + near(0, 1) + near(0, -1)) * 0.2 + (near(1, 1) + near(-1, 1) + near(1, -1) + near(-1, -1)) * 0.05;
#undef near
  float next = h.x + (h.x - h.y) * 0.993 + (around - h.x) * 0.42;
  float row = Rows[clamp(int(u * float(SHORE_NS - 1)), 0, SHORE_NS - 1)].a.x;
  next *= sstep(0.0, 0.25, x - row) * 0.996;
  if (U.press.x > 0.0) {
    float2 p = float2(x, q), a = U.finger.xy, b = U.finger.zw, ba = b - a;
    float len = length(ba), r = max(0.12, U.press.y * 2.2);
    float2 d = p - b;
    float k = exp(-dot(d, d) / (r * r));
    // it heaps the water up ahead of it and leaves a hollow behind
    if (len > 1e-4) next += k * dot(d / r, ba / len) * min(len / 0.03, 1.0) * 0.0095 * U.press.x;
  }
  W1.write(float4(next, h.x, 0.0, 0.0), id);
}

// ------------------------------------------------------------------ the mesh
struct shore_Vert { float4 pos; float4 nrm; float4 aux; float4 more; };
// pos: world, w = q; nrm: normal, w = x; aux: x depth of water over the sand, y stage, z how far ahead of the crest (heights), w wave height;
// more: x the way along the water's skin from the crest (m), y the height of the heap it is on (-1…1)

inline float3 shore_section(const device packed_float3* P, float l, float stage) {
  // l: where on the section (rest position ahead of the crest, in wave heights); stored evenly in a stretched scale
  float k = 6.0, lc = 0.3;
  float s0 = -log(1.0 + (lc + 6.0) * k), s1 = log(1.0 + (4.2 - lc) * k);
  float s = sign(l - lc) * log(1.0 + abs(l - lc) * k);
  float a = saturate((s - s0) / (s1 - s0)) * float(SHORE_PL - 1);
  float b = saturate(stage / 8.0) * float(SHORE_PS - 1);
  int i = min(int(a), SHORE_PL - 2), j = min(int(b), SHORE_PS - 2);
  float fa = a - float(i), fb = b - float(j);
  return mix(mix(float3(P[j * SHORE_PL + i]), float3(P[j * SHORE_PL + i + 1]), fa), mix(float3(P[(j + 1) * SHORE_PL + i]), float3(P[(j + 1) * SHORE_PL + i + 1]), fa), fb);
}

// where the tip of the falling lip rests: once it has landed most of the mesh goes to the white front (ShoreBreaker.rests)
inline float shore_tip(float stage) { return 0.28 + 0.70 * sstep(5.0, 6.0, stage); }

inline float shore_billow(float3 p) { float v = vnoise3(p) * 2.0 - 1.0; return sqrt(v * v + 0.012) - 0.11; }     // round on top, soft folds
kernel void shore_grid(device shore_Vert* V [[buffer(0)]], constant shore_U& U [[buffer(1)]], const device shore_Wave* T [[buffer(2)]],
                       const device packed_float3* P [[buffer(3)]], const device float4* S [[buffer(4)]], uint2 id [[thread_position_in_grid]]) {
  int nc = int(U.grid.x), nr = int(U.grid.y);
  int row = int(id.y) * (SHORE_NS - 1) / (nr - 1);
  float q = shore_qAt(float(row) / float(SHORE_NS - 1));
  // columns gather round the crests that are standing up or falling over
  float4 cr = float4(0.0), pull = float4(0.0);
  int n = 0;
  shore_Wave w[8];
  for (int k = 0; k < SHORE_NW; k++) {
    w[k] = T[k * SHORE_NS + row];
    float age = w[k].a.x;
    float on = max(0.45 * sstep(-14.0, -11.0, age), sstep(-6.0, -2.0, age)) * (1.0 - sstep(2.6, 4.2, age));
    if (on > 0.001 && n < 4) { cr[n] = w[k].a.y - 0.3 * w[k].a.z; pull[n] = on; n++; }
  }
  float near = 9.0 / (9.0 + 0.18 * max(abs(q - 5.0) - 12.0, 0.0));
  // the beach has columns of its own, which never move: only the sea's gather round the waves
  const float A = 5.0, WD = 0.55, X0 = -34.0, X1 = 34.0, DRY = 0.3;
  const int dry = nc * 5 / 16;
  float x0;
  if (int(id.x) < dry) {
    float k = 1.0 - float(id.x) / float(dry);
    x0 = DRY - 1.6 * sinh(k * asinh((DRY - X0) / 1.6));
  } else {
    float D = 13.0 * near;
#define F(x) (A * asinh(((x) - DRY) / A) + D * WD * dot(pull, atan(((x) - cr) / WD)))
    float f0 = F(DRY), f1 = F(X1), want = mix(f0, f1, float(int(id.x) - dry) / float(nc - 1 - dry));
    float lo = DRY, hi = X1;
    for (int k = 0; k < 9; k++) { float m = 0.5 * (lo + hi); if (F(m) < want) lo = m; else hi = m; }
    x0 = 0.5 * (lo + hi);
    for (int k = 0; k < 4; k++) {
      float4 a = (x0 - cr) / WD;
      float g = 1.0 / sqrt(1.0 + (x0 - DRY) * (x0 - DRY) / (A * A)) + D * dot(pull, 1.0 / (1.0 + a * a));
      x0 = clamp(x0 - (F(x0) - want) / g, lo, hi);
    }
#undef F
  }

  // a wave carries the water with it, but never the sand: where there is no depth nothing moves sideways
  float loose = sstep(0.2, 3.0, x0);
  float x = x0, y = 0.0, stage = 0.0, ahead = 9.0, high = 0.0, skin = 0.0, away = 1e9;
  for (int k = 0; k < SHORE_NW; k++) {
    float H = w[k].a.z, age = w[k].a.x;
    if (age < -14.0 || age > 6.0) continue;
    float l = (w[k].a.y - x0) / H;
    if (l <= -6.0 || l >= 4.2) { if (high == 0.0 && abs(l + 1.0) < away) { away = abs(l + 1.0); ahead = l < 0.0 ? -9.0 : 9.0; stage = w[k].b.y; } continue; }
    float3 s = shore_section(P, l, w[k].b.y);
    float fade = 1.0 - sstep(2.6, 4.4, age);
    x -= (s.x - l) * H * loose * fade;
    // (no crest is level: it stands higher here and lower there, until it falls)
    float k1 = vnoise(float2(q * 0.62 + w[k].b.x * 90.0, 2.0)) - 0.5, k2 = vnoise(float2(q * 1.9 + w[k].b.x * 90.0, 5.0)) - 0.5;
    y += s.y * H * fade * (1.0 + (0.20 * k1 + 0.10 * k2) * sstep(0.3, 1.6, w[k].b.y));
    if (fade > 0.0) { stage = w[k].b.y; ahead = l; high = H * fade; skin = s.z * H; }
  }
  // The rolling front is no smooth roller: billows tumble forward and down over it. They only ever swell
  // outward from its outer skin, so it can never pass through what lies folded beneath.
  float lump = 0.0;
  if (high > 0.05) {
    float before = shore_tip(stage) - ahead;                   // from the tip, up the outer skin
    float r = sstep(4.7, 5.9, stage) * sstep(-1.3, -0.2, ahead) * sstep(0.0, 0.16, before) * (1.0 - 0.45 * sstep(7.0, 8.0, stage));
    float lip = sstep(2.6, 3.8, stage) * (1.0 - sstep(4.8, 5.8, stage)) * sstep(0.02, 0.28, ahead) * (1.0 - sstep(0.06, 0.38, -before));
    if (r > 0.01) {
      float3 s = float3(q * 1.25, skin * 1.5 - U.clock.x * 1.3, U.clock.x * 0.55);
      // (none smaller than the mesh can carry: the rest is froth, see shore_froth_vs)
      lump = 0.44 * shore_billow(s) + 0.34 * shore_billow(s * float3(1.7, 1.9, 1.7) + 5.0) * sstep(0.45, 0.95, near);
      y += high * r * 0.42 * lump;
      x -= high * r * loose * 0.42 * lump * sstep(-0.5, 0.4, ahead);
    }
    if (lip > 0.01) {
      // the falling sheet is as thin as a hand: its two sides move as one, so it can bend but never pass through itself
      float2 v = float2(q * 1.4, U.clock.x * 0.7);
      float b = vnoise(v) - 0.5 + 0.55 * (vnoise(v * 2.7 + 3.0) - 0.5) + 0.25 * (vnoise(v * 6.0 + 8.0) - 0.5);
      x -= high * lip * 0.26 * b;
      y += high * lip * 0.10 * b;
    }
  }
  // the wash: a thin sheet over the sand
  float bed = shore_bed(x, q) + shore_bank(x, q), top = y;
  for (int k = 0; k < SHORE_NW; k++) {
    float a = w[k].b.z;
    if (a <= 0.0 || a > SHORE_UP + SHORE_DOWN + 1.0) continue;
    float back = x - w[k].a.w;
    if (back <= 0.0) continue;
    float thick = mix(0.20, 0.035, sstep(0.0, SHORE_UP, a)) * (1.0 - 0.7 * sstep(SHORE_UP, SHORE_UP + SHORE_DOWN, a));
    top = max(top, bed + thick * back * back / (back * back + 0.30) * exp(-max(back - 1.0, 0.0) * 0.12));
  }
  shore_Vert o;
  float4 c = S[row];
  o.pos = float4(c.x + c.z * x, max(top, bed), c.y + c.w * x, q);
  o.nrm = float4(0.0, 1.0, 0.0, x);
  o.aux = float4(top - bed, stage, ahead, high);
  o.more = float4(skin, lump, 0.0, 0.0);
  V[int(id.y) * nc + int(id.x)] = o;
}

kernel void shore_smooth(device shore_Vert* V [[buffer(0)]], constant shore_U& U [[buffer(1)]], const device float4* S [[buffer(4)]], uint2 id [[thread_position_in_grid]]) {
  int nc = int(U.grid.x), nr = int(U.grid.y), c = int(id.x), r = int(id.y);
  float3 l = V[r * nc + max(c - 1, 0)].pos.xyz, rr = V[r * nc + min(c + 1, nc - 1)].pos.xyz;
  float3 a = V[max(r - 1, 0) * nc + c].pos.xyz, b = V[min(r + 1, nr - 1) * nc + c].pos.xyz;
  float3 n = cross(rr - l, b - a);            // (up, out of the water; down only under the lip)
  float len = length(n);
  n = len > 1e-9 ? n / len : float3(0.0, 1.0, 0.0);
  // the sand's own slope is worked out exactly, so that it never stirs while the water's mesh moves
  shore_Vert v = V[r * nc + c];
  if (v.aux.x < 0.02) {
    float x = v.nrm.w, q = v.pos.w, e = 0.04;
    float4 s = S[r * (SHORE_NS - 1) / (nr - 1)];
    float gx = (shore_sandy(x + e, q) - shore_sandy(x - e, q)) / (2.0 * e), gq = (shore_sandy(x, q + e) - shore_sandy(x, q - e)) / (2.0 * e);
    float3 b = normalize(float3(-gx * s.z - gq * s.w, 1.0, -gx * s.w + gq * s.z));
    n = normalize(mix(b, n, sstep(0.0, 0.02, v.aux.x)));
  }
  V[r * nc + c].nrm.xyz = n;
}

// ------------------------------------------------------------------ the sky
// Everything that only needs to know what colour the sky is in some direction (reflections, haze) reads it from a small
// picture of the whole sky, made once a frame; its mipmaps are the sky seen in rougher water.
inline float3 shore_air(float3 d, texture2d<float> P, float lod) {
  return P.sample(shoreRound, float2(atan2(d.x, -d.z) / 6.2831853 + 0.5, sqrt(saturate(d.y)) * 0.98 + 0.01), level(lod)).rgb;
}
// what the air puts over things that far away: rgb its colour, a how much of it. (So smooth that the corners of the mesh are enough.)
inline float4 shore_haze(float3 v, constant shore_Look& L, texture2d<float> P) {
  float dist = length(v);
  return float4(shore_air(normalize(float3(v.x, 0.03 * dist, v.z)), P, 3.0), 1.0 - exp(-dist * (0.0016 + 0.016 * L.rain.y)));
}
// clouds seen from below: rgb their light, a how much they hide
inline float4 shore_clouds(float3 d, constant shore_Look& L, texture2d<float> T) {
  if (L.cloud.x <= 0.0 || d.y < 0.012) return float4(0.0);
  float2 p = d.xz / (d.y + 0.085), wind = float2(-0.6, 0.8) * L.cloud.y;
  float2 a = p * 0.040 + wind, b = p * 0.105 + wind * 1.7 + 0.4;
  float low = T.sample(shoreTile2, a).x, high = T.sample(shoreTile2, b).x;
  float raw = low * 0.68 + high * 0.32;
  float streak = T.sample(shoreTile2, float2(p.x + p.y, p.y - p.x) * float2(0.018, 0.034) + wind * 0.6).y;
  float open = mix(0.60, 0.36, L.cloud.x);
  float thick = saturate((raw - open) / 0.26), veil = saturate((streak - open + 0.03) / 0.34);
  // toward the sun they thin out and shine; away from it they shade themselves
  float2 s = L.sun.xz / max(length(L.sun.xz), 0.05);
  float before = T.sample(shoreTile2, a + s * 0.018).x * 0.68 + T.sample(shoreTile2, b + s * 0.047).x * 0.32;
  float shade = exp(-2.6 * saturate((before - open) / 0.26)), body = exp(-1.5 * thick);
  float toSun = saturate(dot(d, L.sun.xyz));
  float silver = pow(toSun, 14.0) * 1.3 + 0.5 * pow(toSun, 3.0);
  float3 c = L.cloudSun.rgb * (0.20 + 0.80 * shade) * (0.45 + 0.55 * body + silver * body) + L.cloudSky.rgb * (0.62 + 0.38 * body);
  float3 cv = L.cloudSun.rgb * (0.75 + silver) + L.cloudSky.rgb * 0.8;
  float cover = 1.0 - exp(-3.6 * thick * thick * (0.5 + 0.5 * thick)), wisp = 0.42 * veil * veil;
  float far = sstep(0.010, 0.10, d.y);
  float al = 1.0 - (1.0 - cover) * (1.0 - wisp);
  return float4(mix(cv, c, saturate(cover / max(al, 1e-3))), al * far);
}
// the whole sky without its stars; a: how much the clouds hide of what is behind them
inline float4 shore_sky(float3 d, constant shore_Look& L, constant AtmosS& A, texture2d<float> SV, texture2d<float> cloudT,
                        texture2d<float> milkyT, constant StarU& Star) {
  float y = max(d.y, 0.0);
  float3 c = float3(0.0);
  if (L.hours.z > 0.001) {
    float3 n = mix(float3(0.0150, 0.0300, 0.0460), float3(0.0036, 0.0085, 0.0215), 1.0 - exp(-y * 4.6));
    n += float3(0.0065, 0.0145, 0.0120) * exp(-y * 13.0);                       // the air's own faint light, low down
    n += L.sunCol.rgb * 0.10 * (0.25 + 0.75 * pow(saturate(dot(d, L.sun.xyz) * 0.5 + 0.5), 6.0));
    n += star_milky(d, milkyT, Star) * float3(0.86, 0.96, 1.18) * (1.0 - exp(-y * 10.0)) * 0.80;
    c = n * L.hours.z;
  }
  if (L.hours.z < 0.999) {
    float3 a = atmos_sky(d, A, SV);
    float side = 0.5 + 0.5 * dot(normalize(d.xz + 1e-4), normalize(L.sun.xz + 1e-4));
    float peak = max(a.r, max(a.g, a.b));                      // (round a low sun it stays gold and never burns out)
    if (L.hours.y > 0.0 && peak > 0.55) a *= mix(1.0, (0.55 + (peak - 0.55) / (1.0 + (peak - 0.55) / 0.55)) / peak, L.hours.y);
    if (L.sunCol.w > 0.0) {                                    // late in the afternoon the haze round the sun turns to gold
      float w = L.sunCol.w * (0.22 + 0.78 * side * side) * exp(-y * 1.5);
      a *= mix(float3(1.0), float3(0.98, 0.66, 0.35), w);
    }
    if (L.cloudSun.w > 0.0) {
      // when the sun is down its light lingers: orange on the horizon, rose above it, then the blue of the coming night
      float late = L.cloudSky.w, toward = mix(0.35, 1.0, side * side);
      float3 low = mix(float3(0.86, 0.33, 0.085), float3(0.40, 0.125, 0.045), late) * toward;
      float3 mid = mix(float3(0.40, 0.195, 0.205), float3(0.105, 0.070, 0.120), late) * mix(0.75, 1.0, side);
      float3 top = mix(float3(0.115, 0.135, 0.235), float3(0.020, 0.036, 0.090), late);
      float3 g = mix(mix(top, mid, exp(-y * mix(3.6, 5.5, late))), low, exp(-y * mix(9.0, 15.0, late)));
      a = mix(a, g, L.cloudSun.w * 0.92);
    }
    c += a * (1.0 - L.hours.z);
  }
  // dawn comes up behind us: the sky over the sea is mother-of-pearl, peach low down and pale blue above
  float pearl = L.hours.w * L.hours.y;
  if (pearl > 0.0) {
    float k = dot(L.sky.rgb, float3(0.33)) * 2.3, side = 0.5 + 0.5 * dot(normalize(d.xz + 1e-4), float2(0.35, -0.94));
    c = mix(c, k * mix(float3(1.42, 0.96, 0.74) * (0.90 + 0.22 * side), float3(0.66, 0.84, 1.16), sstep(0.0, 0.38, y)), 0.80 * pearl);
  }
  float4 k = shore_clouds(d, L, cloudT);
  c = mix(c, k.rgb, k.a);
  if (L.sunCol.w > 0.0) {                                      // (the clouds before a low sun are golden too, and the air round it shines)
    float s = saturate(dot(d, L.sun.xyz)), s4 = s * s * s * s;
    c = c * mix(float3(1.0), float3(1.02, 0.84, 0.56), L.sunCol.w * s4) + L.sunCol.w * (float3(0.34, 0.175, 0.035) * pow(s, 40.0) + float3(0.55, 0.30, 0.06) * pow(s, 400.0));
  }
  float3 grey = L.sky.rgb * mix(0.62, 0.36, sstep(0.0, 0.5, y));
  // (even in a wet evening a band of warm light is left over the sea)
  float evening = L.hours.y * (1.0 - L.hours.w);
  if (evening > 0.0) grey = mix(grey, float3(0.66, 0.31, 0.17) * mix(1.0, 0.45, L.cloudSky.w), evening * 0.80 * exp(-y * 8.0) * (0.35 + 0.65 * pow(0.5 + 0.5 * dot(normalize(d.xz + 1e-4), normalize(L.sun.xz + 1e-4)), 3.0)));
  return float4(mix(c, grey, L.rain.w * 0.82), k.a);
}
kernel void shore_pano(texture2d<float, access::write> out [[texture(0)]], constant shore_Look& L [[buffer(2)]], constant StarU& Star [[buffer(6)]],
                       constant AtmosS& A [[buffer(10)]], texture2d<float> milkyT [[texture(3)]], texture2d<float> cloudT [[texture(7)]],
                       texture2d<float> SV [[texture(10)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(out.get_width(), out.get_height());
  float a = (uv.x - 0.5) * 6.2831853, v = saturate((uv.y - 0.01) / 0.98), y = v * v, k = sqrt(max(1.0 - y * y, 0.0));
  float3 d = float3(sin(a) * k, y, -cos(a) * k);
  out.write(float4(min(shore_sky(d, L, A, SV, cloudT, milkyT, Star).rgb, 30.0), 1.0), id);
}

// ------------------------------------------------------------------ sand and water
struct shore_Out { float4 pos [[position]]; float4 air; float3 wpos; float3 n; float2 xq; float4 aux; float3 more; float row; float whole; };
// a corner of the mesh where the water may be torn: the falling lip and the white front (not where a spent front has run out over
// the sand: what is seen there is the beach, and that is the other shaders' work)
inline bool shore_tears(const device shore_Vert& v) {
  float st = v.aux.y, f = v.aux.z - shore_tip(st);
  return st > 2.9 && st < 7.85 && v.aux.x > 0.025 && v.aux.w > 0.05 && v.pos.w < 40.0 && f < 0.13 && f > mix(-0.13, -1.9, sstep(4.2, 5.4, st));
}
vertex shore_Out shore_vs(const device shore_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant shore_U& U [[buffer(4)]],
                           constant shore_Look& L [[buffer(2)]], constant int& torn [[buffer(5)]], texture2d<float> P [[texture(5)]]) {
  shore_Vert v = V[vid];
  shore_Out o;
  o.pos = C.viewProj * float4(v.pos.xyz, 1.0);
  // The triangles of the falling lip and the white front are left out here and drawn by the shader that tears them. What the
  // one leaves out the other draws: every triangle with a torn corner, and none besides (what both draw costs twice). Two
  // rows side by side may follow different waves, so it is never a matter of a margin.
  bool in = shore_tears(V[vid]);
  o.whole = in ? 0.0 : 1.0;
  // (torn 0: level ground and water, 2: the standing waves, sorted in the same way)
  if (torn == 0) { if (in || v.aux.w > 0.05) o.pos = float4(NAN); }
  else if (torn == 2) {
    if (in) o.pos = float4(NAN);
    else if (v.aux.w <= 0.05) {
      int nc = int(U.grid.x), nr = int(U.grid.y), c = int(vid) % nc, r = int(vid) / nc;
      float most = 0.0;
      for (int b = max(r - 1, 0); b <= min(r + 1, nr - 1); b++) for (int a = max(c - 1, 0); a <= min(c + 1, nc - 1); a++) most = max(most, V[b * nc + a].aux.w);
      if (most <= 0.05) o.pos = float4(NAN);
    }
  }
  else if (!in) {
    int nc = int(U.grid.x), nr = int(U.grid.y), c = int(vid) % nc, r = int(vid) / nc;
    bool l = c > 0, g = c < nc - 1, a = r > 0, b = r < nr - 1;
    if (!((l && shore_tears(V[vid - 1])) || (g && shore_tears(V[vid + 1])) || (a && shore_tears(V[vid - nc])) || (b && shore_tears(V[vid + nc]))
          || (l && b && shore_tears(V[vid + nc - 1])) || (g && a && shore_tears(V[vid - nc + 1])))) o.pos = float4(NAN);
  }
  o.wpos = v.pos.xyz;
  o.air = shore_haze(v.pos.xyz - C.camPos.xyz, L, P);
  o.n = v.nrm.xyz;
  o.xq = float2(v.nrm.w, v.pos.w);
  o.aux = v.aux;
  o.more = float3(v.more.xy, v.aux.w > 0.04 ? 0.22 * vnoise(float2(v.pos.w * 1.3, v.more.x * 1.1 - 0.5 * C.camPos.w)) : 0.0);     // (z: how the white water wanders)
  o.row = float((int(vid) / int(U.grid.x)) * (SHORE_NS - 1) / (int(U.grid.y) - 1));
  return o;
}

// the lip does not light up all along at once: short stretches of it flare and die
inline float shore_offLine(float2 p, float2 ba) { return length(p - ba * saturate(dot(p, ba) / dot(ba, ba))); }
inline float shore_flare(float q, float t) { return 0.10 + 1.15 * sstep(0.34, 0.80, 0.65 * vnoise(float2(q * 1.5 + 11.0, t * 0.9)) + 0.35 * vnoise(float2(q * 4.6, t * 1.4 + 5.0))); }

// the mirror picture is taken a little wider than the screen, so that nothing is missing at its edges
constant float SHORE_MARGIN = 0.80;

// a smooth reading of a coarse texture (B-spline, four reads)
inline float4 shore_smoothRead(texture2d<float> T, float2 uv) {
  float2 n = float2(T.get_width(), T.get_height()), p = uv * n - 0.5, f = fract(p), i = floor(p);
  float2 f2 = f * f, f3 = f2 * f;
  float2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0, w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0, w3 = f3 / 6.0, w2 = 1.0 - w0 - w1 - w3;
  float2 a = w0 + w1, b = w2 + w3, ua = (i - 0.5 + w1 / a) / n, ub = (i + 1.5 + w3 / b) / n;
  return (T.sample(linClamp, ua) * a.x + T.sample(linClamp, float2(ub.x, ua.y)) * b.x) * a.y
       + (T.sample(linClamp, float2(ua.x, ub.y)) * a.x + T.sample(linClamp, ub) * b.x) * b.y;
}
// how brightly a rough mirror throws back a light in direction s: the share of facets that are tilted just so
inline float shore_glitter(float3 V, float3 s, float2 tilt, float rough) {
  float3 h = normalize(V + s);
  float2 m = h.xz / max(h.y, 0.05) - tilt;
  float r2 = rough * rough;
  return exp(-dot(m, m) / (2.0 * r2)) / (12.0 * r2 + 0.02);
}
// rings where drops fall on a film of water: slope of the surface
inline float2 shore_drops(float2 p, float t, float amount) {
  float2 g = float2(0.0);
  for (int k = 0; k < 2; k++) {
    float2 c = p * (k == 0 ? 5.5 : 8.5) + float(k) * 3.7;
    int2 i = int2(floor(c));
    float life = 0.75, ph = t / life + hash2i(i + k * 91) * 7.0, n = floor(ph), a = fract(ph);
    int2 s = i + int2(int(n) * 57, int(n) * 131 + k * 17);
    if (hash2i(s) > amount) continue;
    float2 d = c - (float2(i) + 0.3 + 0.4 * float2(hash2i(s + 7), hash2i(s + 13)));
    float r = length(d), front = a * 0.42, e = (r - front) / 0.045;
    g += d / max(r, 0.02) * sin(e * 2.2) * exp(-e * e * 0.7) * (1.0 - a) * (1.0 - a);
  }
  return g;
}

// open water, for the bay beyond the waves
inline float3 shore_openSea(float3 p, float3 V, float dist, constant shore_Look& L, texture2d<float> P, texture2d<float> ripT, float t, float2 extra) {
  float2 r1 = ripT.sample(shoreTile, p.xz * 0.21 + float2(0.030, 0.041) * t).xy;
  float2 r2 = ripT.sample(shoreTile, float2(p.x * 0.8 - p.z * 0.6, p.x * 0.6 + p.z * 0.8) * 0.057 + float2(-0.016, 0.012) * t).xy;
  float2 tilt = (r1 * 0.45 + r2) * 0.075 * mix(1.0, 0.6, saturate(dist / 80.0)) + extra;
  float3 N = normalize(float3(tilt.x, 1.0, tilt.y));
  float c = dot(N, V);
  // facets that lean away are hidden behind others: what we see of the sea leans toward us
  c = max(c, 0.0) + 0.045 * exp(-max(c, 0.0) * 9.0);
  float fres = 0.02 + 0.98 * pow(1.0 - c, 5.0);
  fres *= 0.78;
  float3 R = reflect(-V, N);
  R.y = abs(R.y) + 0.05;
  float3 col = mix(L.deep.rgb, shore_air(normalize(R), P, 2.5), fres);
  float rough = 0.10;
  col += L.sunCol.rgb * L.sun.w * fres * shore_glitter(V, L.sun.xyz, tilt * 1.6, rough) * (1.0 - L.rain.w);
  return col;
}

// (TORN: the falling lip, full of holes. Only its few triangles are drawn that way: cutting holes is slow everywhere else)
// (This is a very long shader, and even what a pixel skips makes it slower. So it is compiled several times over, each time without the
// parts that cannot matter there: WAVE: a standing wave; LIT: the sea's own light and the lamps are on; WET: it rains or is about to.)
template <bool TORN, bool WAVE, bool LIT, bool WET> fragment float4 shore_groundLook(shore_Out in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                                const device shore_Row* Rows [[buffer(3)]],
                                texture2d<float> foamT [[texture(0)]], texture2d<float> ripT [[texture(1)]], texture2d<float> sandT [[texture(2)]],
                                texture2d<float> mirrorT [[texture(4)]], texture2d<float> P [[texture(5)]], texture2d<float> heapT [[texture(6)]],
                                texture2d<float> fieldA [[texture(8)]], texture2d<float> fieldB [[texture(9)]], texture2d<float> written [[texture(12)]],
                                texture2d<float> waveT [[texture(16)]], texture2d<float> shadeT [[texture(17)]], texture2d<float> reliefT [[texture(18)]], texture2d<float> lieT [[texture(19)]]) {
  float3 toEye = C.camPos.xyz - in.wpos;
  float dist = length(toEye);
  float3 V = toEye / dist, Ng = normalize(in.n);
  // seen from below it is turned round; but at the outline of a heap it only leans away a little, and turning it there
  // would draw a dark line (the lip is a sheet with two sides: that is turned always)
  float facing = dot(Ng, V);
  bool sheet = TORN && in.aux.y < 6.0 && abs(in.aux.z - 0.4) < 0.5;
  if (facing < 0.0) Ng = facing > -0.4 && !sheet ? normalize(Ng - V * (facing - 0.02)) : -Ng;
  float x = in.xq.x, q = in.xq.y, t = C.camPos.w;
  float day = 1.0 - L.hours.z;

  int i = clamp(int(in.row), 0, SHORE_NS - 2);
  float4 row = mix(Rows[i].a, Rows[i + 1].a, saturate(in.row - float(i)));
  float s = x - row.x;                                         // how far behind the water's edge
  // (the sand is never quite even: the edge runs a little ahead here and stays behind there)
  if (!TORN && abs(s) < 0.7) s += 0.13 * (vnoise(float2(q * 2.3 + 3.0, x * 1.3)) + 0.5 * vnoise(float2(q * 6.1, x * 3.0)) - 0.75) * sstep(0.7, 0.2, abs(s));
  float stage = in.aux.y, ahead = in.aux.z, high = WAVE ? in.aux.w : 0.0;
  float2 fuv = shore_fieldAt(x, in.row / float(SHORE_NS - 1));
  // the open bay beyond the waves is all sky and ripples
  if (!TORN && x > 16.0 && high <= 0.05) {
    float3 sea = shore_openSea(in.wpos, V, dist, L, P, ripT, t, Ng.xz * 0.8);
    return float4(max(mix(sea, in.air.rgb, in.air.a), 0.0) * L.rain.z, 1.0);
  }
  // (what the water carries is coarse: near us it is read smoothly between its points)
  bool close = dist < 10.0;
  float4 F = fieldA.sample(linClamp, fuv);
  if (close && F.x + F.y > 0.004) F = shore_smoothRead(fieldA, fuv);
  float4 lie = s < 0.0 && !TORN ? lieT.sample(linClamp, float2((x - SHORE_LX0) / (SHORE_LX1 - SHORE_LX0), fuv.y)) : float4(0.0);
  // (past waves have left the border of the damp sand scalloped, with tongues that dry last)
  float2 tongue = fuv + float2(sstep(0.05, 1.0, -s) * lie.z / (SHORE_FX1 - SHORE_FX0), 0.0);
  float4 B = fieldB.sample(linClamp, tongue);
  if (close && s <= 0.0 && B.x < 80.0) B = shore_smoothRead(fieldB, tongue);
  float foamy = F.x, heat = saturate(F.y);
  // (the water that runs round the mascot as we leave foams against it)
  if (!TORN && s > 0.0 && L.seat.w > 0.0 && dist < 8.0) foamy = max(foamy, 0.86 * L.seat.w * sstep(0.62, 0.34, length(in.wpos.xz - L.seat.xz)));
  float tide = sstep(0.0, 0.10, s) + sstep(0.0, -0.10, s) * 0.5;
  float depth = max(in.aux.x, 0.0) * sstep(0.0, 0.03, s);
  float film = s > 0.0 ? max(depth, 0.0006) : 0.0;

  // (where it thins out the mesh is too coarse to give its slope)
  if (film > 0.0) Ng = normalize(mix(float3(0.0, 1.0, 0.0), Ng, sstep(0.02, high < 0.05 ? 0.16 : 0.34, in.aux.x)));

  // where the patterns are read, and how coarsely (all of it before anything is left out: the four pixels of a group work it out together)
  float2 lq = float2(q, x) / 1.9, lx = dfdx(lq), ly = dfdy(lq);
  // the lace of foam is carried along by the water: two copies of it, each fading out before it begins afresh somewhere else
  float2 ua = lq + F.zw / 1.9, ub = lq + B.zw / 1.9;
  // (where the water has drawn it out the pattern is finer: it must be read as coarsely as that asks for)
  float la = shore_coarse(dfdx(ua), dfdy(ua)) + 10.0, lb = shore_coarse(dfdx(ub), dfdy(ub)) + 10.0;      // (foam and sand are 1024 wide)
  float2 suv = in.wpos.xz + (film > 0.0 ? -V.xz * depth * 0.35 : float2(0.0));
  float ls = shore_coarse(dfdx(suv), dfdy(suv)) + 10.0;

  // ---- the breaking wave's own white water
  float roll = 0.0, lip = 0.0, heap = 0.0, grains = 0.5, tip = 0.0, web = 0.5, cover = 1.0, strand = 0.5, hang = 9.0;
  float2 heapG = float2(0.0);
  if (high > 0.05) {
    float under = ahead - shore_tip(stage);                    // past the tip, on its lower side
    // (it is so thin that its inner side may show through: from outside that looks no different)
    if (sheet && facing < 0.0 && under > 0.0) under = -0.4 * under;
    hang = under;
    roll = sstep(4.4, 5.2, stage) * sstep(-1.35, -0.25, ahead) * (1.0 - sstep(0.02, 0.10, under)) * (1.0 - sstep(7.3, 8.0, stage));
    lip = sstep(2.2, 3.4, stage) * (1.0 - sstep(5.2, 6.2, stage)) * sstep(0.02, 0.30, ahead) * (1.0 - sstep(0.14, 0.44, under));
    if (roll + lip > 0.0) {
      // Billows of froth that pour forward over the front, quicker than it moves itself. Two layers that slide over each
      // other, so that it boils and no lump keeps its shape.
      float bend = in.more.z;
      // (measured up its front and over its top, so that nothing is drawn out; it all moves in with the wave)
      float up = x + 1.1 * in.wpos.y;
      float2 huv = float2(q * 0.42 + bend * 0.3, up * 0.42 + 1.05 * t);
      float lh = shore_coarse(dfdx(huv), dfdy(huv)) + 9.0;
      float2 guv = huv.yx * float2(2.7, -2.7) + float2(-0.21, 0.05) * t + 0.2;
      float4 h1 = heapT.sample(shoreOnce, huv, level(lh)), h2 = heapT.sample(shoreOnce, guv, level(lh + 1.43));
      heap = saturate(h1.x * 0.58 + h2.x * 0.42);
      grains = h2.y;
      heapG = (h1.zw - 0.5) + (h2.wz - 0.5) * 0.6;
      tip = saturate(1.0 - abs(under) / 0.20);
      web = foamT.sample(shoreTile2, float2(q + 0.5 * bend, up + 2.7 * t) / 1.5 + 0.09 * (h1.zw - 0.5)).x;
      if (lip > 0.0) {
        // the falling sheet is drawn out downward, and frays into drops at its edge
        float2 suv = float2(q * 0.95 + bend, in.more.x * 0.40 - 0.30 * t);
        strand = heapT.sample(shoreTile2, suv, gradient2d(float2(dfdx(q) * 0.95, dfdx(in.more.x) * 0.40), float2(dfdy(q) * 0.95, dfdy(in.more.x) * 0.40))).x;
        if (TORN) {
          // (it only frays once it hangs free)
          float left = strand * 0.55 + h2.x * 0.60 + 0.42 - lip * tip * tip * 1.60 * sstep(3.2, 4.2, stage) * (1.0 - sstep(4.6, 5.3, stage));
          cover = saturate(left / max(fwidth(left) * 1.5, 0.10) + 0.5);
        }
        heap = mix(heap, strand * 0.5 + h2.x * 0.5, lip * 0.7);
      }
    }
  }
  if (TORN && roll > 0.0) {
    // seen edge-on, white water has no outline: it thins out into spray; and its foot runs out in tongues
    float froth2 = 0.62 * heap + 0.38 * grains;
    float rim = abs(facing) * 2.6 + 1.9 * froth2 - 1.05 - 0.9 * sstep(-0.20, 0.06, ahead - shore_tip(stage)) + 1.8 * (1.0 - roll) + 1.6 * sstep(5.8, 5.0, stage);
    cover = min(cover, saturate(rim / max(fwidth(rim) * 1.5, 0.30) + 0.5));
  }
  if (TORN) cover = max(cover, sstep(0.0, 0.6, in.whole));      // (never where the unbroken water begins)
  if (TORN && cover <= 0.0) return float4(0.0);
  // Once it has landed the froth opens, first behind the crest and then all over: green water shows in the folds.
  // (while it falls there are gaps in it as well: it is clumps of froth on clear water, not a sheet of white)
  float opens = sstep(5.2, 7.4, stage) * 0.52 + 0.30 * sstep(0.1, -0.9, ahead) * sstep(5.0, 6.0, stage) + 0.34 * sstep(6.0, 5.0, stage);
  opens *= 1.0 - 0.45 * L.hours.y;                             // (against a low sun it is bright all through)
  // The lip leaves the crest as clear water; it tears white at its edge first, and in streaks that reach farther up the farther it falls.
  float torn = 0.0;
  if (lip > 0.0) {
    float g = hang < 0.0 ? 1.0 + hang / 0.24 : 1.0 - hang / 0.44, grown = sstep(2.7, 4.7, stage);
    // (here sooner and there later, by a measure that has nothing to do with the streaks: or it would begin in a row of equal puffs)
    float sooner = vnoise(float2(q * 0.74 + 31.0, 0.5 * stage)) + 0.5 * vnoise(float2(q * 2.9 + 7.0, stage)) - 0.75;
    float reach = mix(1.10, -0.20, grown) + (0.25 + 0.75 * grown) * (strand - 0.45) + 0.62 * sooner - 0.25 * (heap - 0.5);
    torn = sstep(0.0, 0.4, lip) * sstep(-0.10, 0.16, g - reach) * mix(0.62 + 0.5 * heap, 1.0, 0.5 * tip);
  }
  float white = max(roll * sstep(opens - 0.26, opens + 0.32, heap + 0.24 * (web - 0.5) + 0.02) , torn);
  // (through a gap in it one looks into more of the same)
  bool within = !TORN && facing < 0.0 && high > 0.05 && stage > 3.0 && ahead > 0.2;
  if (within) { white = 1.0; heap = 0.5 + 0.35 * heap; }
  white = saturate(white);

  // ---- foam
  float wide = max(length(lx), length(ly));                    // of a pixel, in tiles
  float2 luv = lq;
  bool first = true;
  float4 l1 = float4(0.5), l2 = float4(0.5);
  if (white < 0.97 && (foamy > 0.02 || heat > 0.02)) {      // (nothing of it is seen through white water)
    float2 turn = shore_turns(t), w = 1.0 - abs(2.0 * fract(turn) - 1.0), n = floor(turn);
    ua += fract(n.x * float2(0.618, 0.367)); ub += fract(n.y * float2(0.618, 0.367) + 0.5);
    first = w.x > w.y;
    luv = first ? ua : ub;
    l1 = (foamT.sample(shoreOnce, ua, level(la)) - 0.5) * w.x + (foamT.sample(shoreOnce, ub, level(lb)) - 0.5) * w.y;
    l1 = l1 / length(w) + 0.5;
    float fine = sstep(9.0, 6.0, dist);
    if (q < -2.0) {
      // (far to the right, on a second screen, the points it is carried by lie wide apart: where it is drawn out most its threads would run in steps)
      float drawn = 0.94 * sstep(0.6, 1.7, (first ? la : lb) - shore_coarse(lx, ly) - 10.0) * sstep(-2.0, -4.0, q);
      l1 = mix(l1, float4(0.5), drawn); fine *= 1.0 - drawn;
    }
    if (fine > 0.0) l2 = mix(l2, foamT.sample(shoreOnce, ua.yx * 3.3 + 0.31, level(la + 1.72)) * w.x
                                + foamT.sample(shoreOnce, ub.yx * 3.3 + 0.31, level(lb + 1.72)) * w.y, fine);
  }
  // Foam has a thickness. Fresh it is a close froth with small holes; then the holes grow, and what is left between them
  // thins to threads one can see the sand through.
  float fresh = sstep(0.55, 0.95, foamy);
  // (what has just been beaten up is closed, and so is what slides down a steep front: large holes only open as it ages)
  float shut = sstep(0.50, 0.85, foamy + 0.45 * sstep(0.97, 0.80, Ng.y) * sstep(0.30, 0.55, foamy)) * mix(0.76, 0.30, L.hours.z);     // (at night its light hangs in the threads)
  float lace = mix(l1.x, max(l1.x, 0.50 + 0.14 * l1.y), shut) + 0.34 * (l2.x - 0.5);
  float need = 1.0 - foamy, soft = clamp(wide * 14.0, 0.09, 0.4);
  float foam = sstep(need - soft, need + soft * 1.6, lace) * sstep(0.02, 0.10, foamy);
  float body = saturate((lace - need) * 2.0);                  // thin at the rim of a hole, thick in the walls
  float froth = fresh > 0.0 && white < 0.97 ? heapT.sample(shoreOnce, luv * 1.6, level((first ? la : lb) - 0.32)).x : 0.5;
  float pores = sstep(0.10, 0.55, l2.x + 0.5 * fresh);
  float thick = foam * mix(0.16, 1.0, body) * mix(0.35, 1.0, sstep(0.05, 0.70, foamy)) * mix(1.0, pores, 0.65);
  // ---- sand
  bool bottom = white < 0.98 && in.aux.x < 1.6;                // whether the sand can be seen at all
  float4 s1 = float4(0.5), s2 = float4(0.5);
  if (bottom) {
    s1 = sandT.sample(shoreOnce, suv / 0.9, level(ls + 0.15));
    s2 = sandT.sample(shoreOnce, suv.yx / 3.7 + 0.37, level(ls - 1.89));
  }
  float grain = s1.x, blot = s1.y * 0.45 + s2.y * 0.55;
  float3 sand = mix(float3(0.37, 0.27, 0.175), float3(0.52, 0.405, 0.275), blot) * (0.80 + 0.40 * grain);
  float2 slope = (s1.zw - 0.5) * 0.9 + (s2.zw - 0.5) * 1.3;
  float since = B.x;
  float damp = film > 0.0 ? 1.0 : 1.0 - sstep(18.0, 60.0, since + 10.0 * (s2.y - 0.5));
  float shine = film > 0.0 ? 1.0 : exp(-since / mix(5.5, 9.0, L.hours.z)) * sstep(0.0, 0.25, 1.05 - since / 26.0);
  shine = saturate(shine * (1.0 + 0.5 * (s2.y - 0.5)));
  if (film <= 0.0 && s > -0.30) {                              // just before the edge the sand has drunk its fill already: no hard line
    float soaked = sstep(-0.30, 0.0, s);
    damp = max(damp, soaked); shine = max(shine, soaked * soaked);
  }
  if (WET && L.rain.x > 0.0) {                                        // rain: all of it is dark, and water stands in the hollows
    damp = max(damp, L.rain.x * (0.80 + 0.2 * s2.y));
    shine = max(shine, L.rain.x * (0.14 + 0.80 * sstep(0.60, 0.38, 0.60 * lie.y + 0.40 * blot)));
  }
  // the last of the water stands a while in the shallow hollows
  if (film <= 0.0 && !TORN) shine = max(shine, 0.85 * exp(-since / 20.0) * sstep(0.56, 0.32, 0.65 * lie.y + 0.35 * s2.y));
  // what was written in it
  float groove = 0.0, rubbed = 0.0, sunk = 0.0;
  if (!TORN && L.cloud.w > 0.5 && film <= 0.0 && x < SHORE_SX1 && x > SHORE_SX0 && q > SHORE_SQ0 && q < SHORE_SQ1) {
    float2 wuv = shore_sandUV(x, q);
    float2 was = written.sample(linClamp, wuv).yz;
    // (seen at a low angle a pixel is much longer than wide: read far away along its length, near us smoothly between the points)
    float2 wx = dfdx(wuv), wy = dfdy(wuv), cells = float2(reliefT.get_width(), reliefT.get_height());
    float4 h = reliefT.sample(shoreStretch, wuv, gradient2d(wx, wy));
    float big = sstep(1.0, 0.35, max(length(wx * cells), length(wy * cells)));
    if (big > 0.0 && abs(h.x) + 0.01 * length(h.yz) > 0.0003) h = mix(h, shore_smoothRead(reliefT, wuv), big);      // (most of the sand is untouched)
    if (L.hours.z < 0.9 && abs(h.x) + 0.01 * length(h.yz) > 0.0003) {
      // its rim throws a shadow into it: is the sand higher a little way toward the sun?
      float2 sun = float2(L.sun.x, -L.sun.z) / max(length(L.sun.xz), 0.05);
      float climb = clamp(L.sun.y / max(length(L.sun.xz), 0.05), 0.18, 1.6);
      for (float a : { 0.018, 0.042, 0.080 }) {
        float up = reliefT.sample(shoreStretch, shore_sandUV(x + sun.x * a, q + sun.y * a), gradient2d(wx, wy)).x - h.x - a * climb;
        sunk = max(sunk, sstep(-0.004, 0.011, up));
      }
    }
    // (it is lost softly toward the water, and where it is too far away to be more than a line)
    float there = sstep(SHORE_SX1, SHORE_SX1 - 0.35, x) * sstep(0.10, 1.20, -s) * sstep(10.0, 5.0, dist);
    h *= there; sunk *= there * mix(1.0, 0.45, sstep(4.0, 7.5, dist));
    Ng = normalize(Ng - float3(h.y, 0.0, -h.z) * mix(1.45, 2.3, L.hours.z) / (1.0 + 1.3 * length(h.yz)));
    rubbed = sstep(0.0, 0.95, was.y);
    groove = saturate(-h.x / 0.016 - 0.9 * rubbed);
    // damp sand comes up from below, and in the deepest part of a groove near the water a little of it stands
    damp = max(damp, groove * 0.45);
    shine *= 1.0 - 0.7 * sstep(0.03, 0.40, length(h.yz));       // (the skin of water runs off its walls)
    // (by a low sun that little water would be all glare)
    shine = max(shine, max(L.hours.z * sstep(0.008, 0.022, -h.x) * sstep(0.2, 1.0, was.x) * 0.45 * sstep(5.0, 2.5, dist) * sstep(-2.0, -1.2, x) * (1.0 - rubbed), 0.22 * rubbed));
    sand *= (1.0 - 0.34 * rubbed) * (1.0 + 0.30 * saturate(h.x / 0.009));       // (what was thrown up is loose, dry and light)
  }
  // where it is dry the wind has drawn it into low, soft ripples
  float dry = TORN || film > 0.0 ? 0.0 : (1.0 - damp) * (1.0 - rubbed) * sstep(20.0, 7.0, dist);
  if (dry > 0.01) {
    float a = shore_across(x, q).x * 38.0 + lie.x;
    float g = (cos(a) + 0.30 * cos(2.0 * a + 0.6)) * 0.26 * dry * (0.10 + 0.90 * sstep(0.25, 0.75, 0.5 * s2.y + 0.5 * lie.y));
    Ng = normalize(Ng + float3(-0.94, 0.0, -0.34) * g);
  }
  sand *= mix(float3(1.0), mix(float3(0.47, 0.41, 0.36), float3(0.50, 0.52, 0.60), L.hours.z), damp);
  sand *= mix(float3(1.0), float3(0.98, 0.98, 1.10), L.hours.z);      // (eyes used to the dark see less of the difference)

  // ---- the surface seen: sand, or the film over it
  float2 tilt = float2(0.0);
  if (film > 0.0 && white < 0.98) {
    float calm = 1.0 / (1.0 + dist * 0.045);
    float lr = shore_coarse(lx, ly) + 9.0 + 1.79;
    float2 rip = ripT.sample(shoreOnce, float2(q, x) * 0.34 + F.zw * 0.2 + float2(0.013, 0.031) * t, level(lr - 1.56)).xy
               + ripT.sample(shoreOnce, float2(x, -q) * 0.61 + float2(-0.023, 0.015) * t, level(lr - 0.71)).xy;
    tilt = rip * (0.010 + 0.022 * saturate(B.y * 0.7) + 0.040 * sstep(0.2, 2.5, x)) * calm;
    if (L.thin.w > 0.5) {
      float2 px = 1.0 / float2(waveT.get_width(), waveT.get_height());
      tilt += float2(waveT.sample(linClamp, fuv + float2(0, px.y)).x - waveT.sample(linClamp, fuv - float2(0, px.y)).x,
                     waveT.sample(linClamp, fuv + float2(px.x, 0)).x - waveT.sample(linClamp, fuv - float2(px.x, 0)).x) * 17.0;
    }
    if (WET && L.rain.x > 0.0 && dist < 14.0) tilt += shore_drops(float2(q, x), t, L.rain.x * 0.75) * 0.24 * sstep(14.0, 5.0, dist);
  }
  if (film <= 0.0) {
    tilt = float2(slope.y, -slope.x) * -mix(0.50, 0.02, shine) * (1.0 - 0.7 * rubbed);
    if (WET && L.rain.x > 0.0 && dist < 12.0) tilt += shore_drops(float2(q, x) * 1.25, t, L.rain.x * 0.75) * 0.9 * shine * sstep(12.0, 4.0, dist);
  }
  // seen this low, facets that lean away hide behind the others: no tilt gets steeper than the view allows
  float grazing = max(V.y, 0.015) * (film > 0.0 ? mix(0.22, 0.34, sstep(0.4, 3.5, x)) : 0.45);
  tilt *= grazing / (grazing + length(tilt));
  float3 N = Ng;
  // (a low sun would make blotches of every small hollow in the sand)
  N += float3(tilt.y, 0.0, -tilt.x) * (film > 0.0 ? 1.0 : 1.0 - 0.62 * L.hours.y);                           // (tilt: along the shore, out to sea)
  if (high > 0.05 && white > 0.0) N += (float3(-0.6, -0.7, 0.0) * heapG.y + float3(0.0, 0.0, 1.0) * heapG.x) * 1.05 * white;
  // the standing face of a wave: from its foot up into the lip
  float2 f1 = float2(0.0), f2 = float2(0.0);
  float folds = 0.0;
  float upright = high > 0.05 ? sstep(0.05, 0.30, min(in.wpos.y, in.aux.x) / max(high, 0.2)) * sstep(0.985, 0.90, Ng.y) * (1.0 - sstep(2.2, 2.6, ahead)) : 0.0;
  if (upright > 0.0 && white < 0.99) {
    // The water drawn up into it runs in streaks and folds, with the wind's small ripples in them, a little longer than wide; broad, uneven
    // swellings lie under them.
    float2 up = float2(q + 0.10 * in.more.x + 0.12 * sin(in.more.x * 2.1 + q), in.more.x);
    f1 = ripT.sample(shoreTile2, up * float2(0.70, 0.16) + float2(0.03, -0.055) * t).xy; f2 = ripT.sample(shoreTile2, up.yx * float2(0.42, 2.3) + float2(-0.17, 0.05) * t).xy;
    float2 small = f1 + 0.6 * f2.yx;
    float3 lump = heapT.sample(shoreTile2, up * float2(0.17, 0.052) + float2(0.0, -0.03) * t, level(2.4)).xzw;
    float2 broad = lump.yz - 0.5;
    folds = lump.x - 0.45;
    N += upright * (float3(0.0, 0.0, 1.0) * (broad.x * 0.16 + small.x * 0.060) * sstep(0.1, 1.0, stage) + float3(0.0, 1.0, 0.0) * (broad.y * 0.12 + small.y * 0.085)) * sstep(40.0, 12.0, dist);
  }
  if (within) N = V + float3(0.0, 1.0, 0.0);
  N = normalize(N);
  // what a mirror shows is far finer than how light falls on it: the wet grains lie almost flat under their skin of water
  // (and the slope of the beach itself is mostly left out: the picture in the mirror was taken for level ground)
  float lying = (1.0 - upright) * sstep(0.90, 0.99, Ng.y);
  float3 Nm = normalize(mix(N, mix(Ng, float3(0.0, 1.0, 0.0), film > 0.0 ? 1.0 : mix(0.72, 1.0, sstep(0.3, 0.9, shine))) + float3(tilt.y, 0.0, -tilt.x) * (film > 0.0 ? 1.0 : mix(0.30, 0.085, shine)), lying));
  float nv = dot(N, V);
  if (nv < 0.03) { N = normalize(N + V * (0.03 - nv)); nv = 0.03; }

  // the mascot sits in it (p: seen from there, in its own widths): the sand is heaped a little round its body and its feet, dark where they touch
  float under = 1.0, screened = 0.0, unlamped = 0.0;
  float2 st = in.wpos.xz - L.seat.xz;
  if (!TORN && L.seat.w > 0.0 && dot(st, st) < 3.0) {
    float ca = cos(L.seat.y), sa = sin(L.seat.y);
#define seen(v) float2((v).x * ca - (v).y * sa, (v).x * sa + (v).y * ca)
    float2 p = seen(st / 0.58), c = p - clamp(p, float2(-0.42, -0.18), float2(0.42, 0.18));
    float round = length(c) - 0.07;
    float2 fo = float2(min(abs(abs(p.x) - 0.13), abs(abs(p.x) - 0.37)), abs(p.y - 0.32)) - float2(0.030, 0.10);
    float foot = length(max(fo, 0.0)) - 0.035;
    under = 1.0 - L.seat.w * max(0.90 * exp(-max(round, 0.0) / 0.070), 0.80 * exp(-max(foot, 0.0) / 0.032));
    float2 out = c / max(length(c), 1e-3);
    out = float2(out.x * ca + out.y * sa, out.y * ca - out.x * sa);
    N = normalize(N + L.seat.w * float3(out.x, 0.0, out.y) * 0.55 * exp(-max(round, 0.0) / 0.055));
    // its shadow: the box of its body drawn out along the light, softer the higher the part that throws it
    if (L.hours.z < 0.9) {
      float2 to = seen(L.sun.xz / max(L.sun.y, 0.30));
      for (int i = 0; i < 6; i++) {
        float h = 0.62 * float(i) / 5.0;
        float2 a = p + to * h;
        float off = length(a - clamp(a, float2(-0.44, -0.18), float2(0.44, 0.18))) - 0.05, soft = 0.02 + 0.13 * h;
        screened = max(screened, sstep(soft, -soft, off));
      }
      screened *= L.seat.w;
    }
    // and by night the one from its lantern
    float2 lp = seen((L.lamp.xz - L.seat.xz) / 0.58), d = lp - p;
#undef seen
    float2 k = p + d * saturate(dot(-p, d) / max(dot(d, d), 1e-4));
    unlamped = L.seat.w * sstep(1.25, 0.80, length(k / float2(0.50, 0.26)));
  }
  // ---- light on the sand
  float3 G = LIT ? L.glow.rgb * L.glow.w : float3(0.0);
  float ndl = saturate(dot(N, L.sun.xyz));
  float shade = 1.0;
  if (L.cloud.z > 0.0 && x < 1.5 && bottom) {
    float2 sway = float2(sin(t * 0.55) * 0.05 + sin(t * 0.93 + 1.0) * 0.03, sin(t * 0.41 + 2.0) * 0.04);
    // (the lower the sun the longer they are)
    float2 ground = in.wpos.xz + sway, away = L.sun.xz / max(length(L.sun.xz), 0.05);
    ground -= away * dot(ground, away) * 0.60 * L.sunCol.w;
    float leafy = shadeT.sample(shoreOnce, ground / 7.5 + float2(0.12, 0.30), level(ls - 3.9)).x;
    shade = 1.0 - 0.80 * L.cloud.z * leafy * sstep(1.5, -1.0, x);
  }
  float3 light = L.sky.rgb * (0.75 + 0.25 * N.y) * (1.0 - 0.28 * groove) + L.sunCol.rgb * ndl * shade * (1.0 - 0.60 * sunk);
  float gx = max(row.w - x, 0.25);
  float3 fromSea = G * row.z * (0.30 + 0.70 * saturate(0.5 + N.x)) * 0.42 / (0.8 + gx * gx * 0.24);
  light += fromSea + L.hours.z * (float3(0.012, 0.021, 0.042) + float3(0.085, 0.125, 0.225) * saturate(dot(N, float3(0.93, 0.27, 0.24))));      // (the sky over the sea, low from the side: it draws the ripples)
  float3 lampV = L.lamp.xyz - in.wpos;
  float lampD = dot(lampV, lampV);
  if (!TORN && LIT && L.lamp.w > 0.0) light += (1.0 - 0.92 * unlamped) * float3(1.0, 0.56, 0.24) * L.lamp.w * saturate(dot(N, lampV / sqrt(lampD)) * 0.85 + 0.15) * (1.0 / (0.03 + lampD) + 1.6 / (1.0 + lampD * lampD));
  // the mascot and the boat stand on it: they keep the light of the sky off the sand close to them
  float stood = 1.0, hides = 0.5;
  if (!TORN && dist < 14.0 && x < 1.5) {
    float2 lt = in.wpos.xz - L.lamp.xz, ba = L.boat.zw - L.boat.xy, pa = in.wpos.xz - L.boat.xy;
    stood = under * (1.0 - 0.75 * exp(-dot(lt, lt) / 0.0075) * (1.0 - L.hours.z)) * mix(0.22, 1.0, sstep(0.20, 0.80, shore_offLine(pa, ba)));
    // and off the side away from the sun they throw a short, soft shadow
    if (L.hours.z < 0.9) {
      float2 to = L.sun.xz / max(L.sun.y, 0.30);
      float away = 1.0 - sstep(0.18, 0.62, shore_offLine(pa + to * 0.22, ba));
      float2 b = lt + to * 0.10;
      away = max(away, max(screened, 0.8 * sstep(0.13, 0.04, length(b))));
      light -= L.sunCol.rgb * ndl * shade * away * 0.85;
    }
    if (L.guest.w > 0.0) {
      float2 g = in.wpos.xz - L.guest.xz;
      float near = exp(-dot(g, g) / (L.guest.w * L.guest.w));
      stood *= 1.0 - 0.92 * near; hides = mix(0.5, 1.0, near);
    }
  }
  light *= stood;
  float3 col = sand * light;

  // ---- water over it
  float fres = 0.02 + 0.98 * pow(1.0 - nv, 5.0);
  if (film > 0.0) {
    if (day > 0.02 && depth > 0.004 && bottom) {
      // sunlight gathered by the ripples into a moving net on the sand below
      float2 cu = float2(q, x) * 0.42;
      float c1 = foamT.sample(shoreTile2, cu + float2(0.020, 0.013) * t, level(1.5 + 0.35 * dist)).x, c2 = foamT.sample(shoreTile2, cu.yx * 0.83 + float2(-0.017, 0.022) * t, level(1.5 + 0.35 * dist)).x;
      float net = pow(min(c1, c2) * 1.12, 7.0);
      col += sand * L.sunCol.rgb * ndl * (net * 1.7 - 0.12) * sstep(0.004, 0.10, depth) * exp(-depth * 1.6) * (WET ? 1.0 - L.rain.w : 1.0);
    }
    float path = depth * 2.4;                                  // (light bends down as it enters)
    float3 T = exp(-L.deep.w * float3(2.1, 0.50, 0.40) * path);
    col = col * T + L.deep.rgb * (1.0 - T);
    // foam throws its shadow on the bottom
    col *= 1.0 - 0.22 * day * foamy * sstep(0.01, 0.10, depth);
  }
  // the standing wave: deep water below, sky light through the thin top of it
  float face = 0.0;
  if (high > 0.05) {
    face = sstep(0.3, mix(1.8, 1.1, L.hours.z), stage) * (1.0 - sstep(6.0, 7.2, stage)) * (1.0 - sstep(1.2, 1.9, ahead)) * (1.0 - 0.60 * sstep(11.0, 26.0, dist));
    float up = saturate(min(in.wpos.y, in.aux.x) / max(high, 0.2));
    float front = sstep(-0.5, 0.15, ahead);
    // where the water is thicker it is darker, and the light comes through only near the top
    float lines = f1.x * 0.6 + f2.y * 0.4;
    float clear = saturate(up + 0.55 * folds * (1.0 - 0.6 * up) + 0.10 * lines), dusky = 1.0 - L.hours.z;
    float3 through = L.deep.rgb * 0.9 + L.thin.rgb * (0.05 + 0.95 * pow(clear, 2.3)) * mix(0.35, 1.0, front) * (1.0 + 0.30 * lines * dusky);
    // small facets that lean back show the sky
    through += dusky * L.sky.rgb * (0.05 + 0.20 * sstep(0.10, 1.0, f1.y + 0.5 * f2.x + 0.4 * up)) * (0.35 + 0.65 * up) * front;
    if (lip > 0.0) through += dusky * L.thin.rgb * 0.30 * lip;
    col = mix(col, through, face * sstep(0.05, 0.3, up));
  }
  // reflections: the mirror picture near level ground, the open sky from the faces of the waves
  float3 R = reflect(-V, Nm);
  R.y = 0.5 * (R.y + sqrt(R.y * R.y + 0.0006));                // (never below the horizon, and without a crease)
  // wet sand is a better mirror than still water would be: the film lies on dark grains and hides nothing below it
  float still = shine * (film > 0.0 ? 1.0 - sstep(0.02, 0.25, depth) : 1.0);
  float gloaming = max(L.hours.z, 0.75 * L.hours.y * (1.0 - L.hours.w));
  if (film <= 0.0) still = max(still, 0.55 * damp * gloaming);  // (at night damp sand still shows the sky, blurred)
  float mirror = film > 0.0 ? fres : fres * mix(0.20 * damp, 1.0, shine);
  float low = 1.0 - nv;
  mirror = max(mirror, mix(0.06 + 0.80 * low * low * low * low, 0.12 + 0.80 * low * low, gloaming) * still) * 0.92;
  float flat = sstep(0.86, 0.985, Ng.y);
  bool shows = white < 0.98 && mirror > 0.003;                 // (dry sand by day shows nothing)
  float3 seen = flat < 1.0 && shows ? shore_air(normalize(R), P, 2.0) : float3(0.0);
  if (flat > 0.0 && shows) {
    float4 m = C.viewProj * float4(C.camPos.xyz + float3(R.x, -R.y, R.z) * 40.0, 1.0);
    float2 muv = ndcToUV(m.xy / m.w * float2(SHORE_MARGIN, 1.0));
    float blur = film > 0.0 ? 1.9 + 1.4 * saturate(B.y * 0.8) + 0.6 * sstep(0.5, 3.0, x) : mix(3.6, 0.5, shine);
    float2 bx = float2(0.0022, 0.0) * exp2(blur), by = float2(0.0, 0.0110) * exp2(blur);
    float3 mir = mirrorT.sample(shoreStretch, muv, gradient2d(bx, by)).rgb;
    float inside = sstep(0.0, 0.07, muv.x) * sstep(1.0, 0.93, muv.x) * sstep(1.0, 0.86, muv.y);
    if (inside < 1.0 && flat >= 1.0) seen = shore_air(normalize(R), P, 2.0);
    seen = mix(seen, mir, flat * inside);
  }
  if (shows) col = mix(col, seen, saturate(mirror) * mix(1.0, stood, hides));
  // the sun, and the lamps, on it
  float rough = film > 0.0 ? 0.060 + 0.10 * saturate(B.y * 0.6) : mix(0.22, 0.045, shine);
  float gloss = film > 0.0 ? 1.0 : max(shine, mix(0.18, 0.45, L.hours.z) * damp);
  if (white < 0.99) {
    float3 path = L.sunCol.rgb * L.sun.w * saturate(mirror + 0.02) * gloss * shore_glitter(V, L.sun.xyz, N.xz / max(N.y, 0.2), rough) * (WET ? 1.0 - L.rain.w : 1.0) * (1.0 - 0.94 * upright);
    col += path / (1.0 + max(path.r, max(path.g, path.b)) * mix(0.30, 0.95, L.hours.y));       // (gold, not a white hole in the picture)
  }
  if (!TORN && LIT && L.lamp.w > 0.0) col += float3(1.0, 0.56, 0.24) * L.lamp.w * mix(1.6, 4.0, L.hours.z) * gloss * mirror * shore_glitter(V, lampV / sqrt(lampD), N.xz / max(N.y, 0.2), rough * 0.8) / (0.06 + lampD);

  // ---- foam over it all
  // (the standing face stretches out what floats on it: there only a few faint streaks are left, which bend and break off)
  thick *= 1.0 - 0.93 * upright * (1.0 - white);
  if (upright > 0.0 && white < 0.9) {
    float2 at = float2(q * 0.9 + 0.35 * in.more.x + 0.5 * vnoise(float2(q * 0.7, in.more.x * 0.9)), in.more.x * 0.45 - 0.16 * t) / 1.9;
    float lines = foamT.sample(shoreTile, at).x;
    thick = max(thick, 0.26 * upright * day * sstep(0.86, 1.0, lines) * sstep(0.45, 0.75, vnoise(at * float2(2.6, 1.6) + 3.0)) * sstep(0.4, 1.4, stage) * sstep(22.0, 9.0, dist));
  }
  float3 bright = L.sky.rgb * 1.00 + L.sunCol.rgb * shade * (0.30 + 0.60 * ndl) + fromSea * 0.35;
  float bub = l2.y;
  float2 fg = (l1.zw - 0.5) * 1.0;
  // it lies on the water and keeps the light off what is just beside and below it
  col *= 1.0 - 0.15 * sstep(need - 0.45, need, lace) * sstep(0.05, 0.4, foamy) * day;
  float relief = 0.80 + 0.20 * body + 0.24 * fresh * (froth - 0.6) + dot(fg, float2(L.sun.z, -L.sun.x)) * 1.1 * day + 0.22 * (bub - 0.35) * sstep(7.0, 2.5, dist);
  col = mix(col, float3(0.80, 0.83, 0.85) * bright * max(relief, 0.35), thick * 0.93);
  if (high > 0.05) {
    // Air and water beaten together scatter light through and through: it is soft and bright all round, takes the colour of the
    // sky, lets the sun behind it shine through where it is thin, and its folds are full of green water, never dark.
    float thin = sstep(0.66, 1.02, in.wpos.y / max(high, 0.2));   // (light only comes through its thin top)
    float fold = saturate(-0.10 + 1.45 * heap + 0.45 * in.more.y + 0.22 * (grains - 0.5)), wrap = saturate(dot(N, L.sun.xyz) * 0.60 + 0.40);
    float through = pow(saturate(dot(-V, L.sun.xyz) * 0.5 + 0.5), 3.0) * (1.15 - 0.75 * fold) * (1.0 + 1.9 * L.hours.y * thin);
    float3 green = mix(float3(0.50, 0.64, 0.70), float3(0.66, 0.65, 0.66), L.hours.y);       // (hardly green against a low sun)
    float3 wl = L.sky.rgb * (0.86 + 0.24 * N.y) * mix(green, float3(1.0), fold)
              + L.sunCol.rgb * (0.52 * wrap * mix(green, float3(1.0), fold) + 0.42 * through) + L.thin.rgb * 0.30 * (1.0 - fold) * (1.0 - 0.7 * L.hours.y);
    wl *= mix(mix(0.66, 0.80, L.hours.y), 1.06, sstep(0.18, 0.78, 0.72 * heap + 0.28 * grains)) * (1.0 - 0.30 * lip * sstep(0.62, 0.30, strand));      // (the clumps shade each other)
    if (within) wl *= 1.0 - 0.60 * L.hours.z;                  // (at night the lip's inner side sees hardly any sky)
    col = mix(col, float3(0.68, 0.71, 0.73) * wl, white * 0.97);
  }

  // ---- the sea's own light: where the water is torn, brightest where it is torn hardest
  if (LIT && L.glow.w > 0.001) {
    float3 pale = G * float3(6.0, 2.6, 1.40);
    float h2 = heat * heat, sparks = pow(saturate(l2.y), 2.0);
    // stirred water glows from within where it has just been torn; behind the front it is dark again but for the threads of
    // the foam, and those go out one after the other
    col += G * h2 * h2 * (0.10 + 0.30 * l1.x * l1.x) * tide;
    float calmer = 1.0 - 0.9 * max(roll, lip);
    col += mix(G, pale, h2 * 0.75) * calmer * thick * (1.6 * h2 * h2 + 0.55 * heat * body * (0.3 + 1.4 * sparks)) * mix(1.0, 0.45 + 0.9 * froth, fresh);
    // the last of it glimmers along the threads, on the water and on the sand the water has left
    float wire = sstep(0.80, 0.98, l1.x + 0.22 * (l2.x - 0.5));
    col += G * calmer * wire * sstep(0.015, 0.30, heat) * (1.0 - h2) * (0.10 + 0.9 * sparks) * (s > 0.0 ? 0.5 : 0.9);
    // the running edge: a soft bead (the wash's only: over the folds of the white front its edge would jump)
    float run = saturate(-row.y / 1.3) * (1.0 - roll), ew = 0.035 + 0.0020 * dist;
    if (s > 0.0) col += mix(G, pale, 0.35) * run * (s / ew) * exp(1.0 - s / ew) * (0.25 + 0.55 * l2.x) * 0.55;
    if (high > 0.05) {
      // Light only where water is torn: along the falling lip, where that lands, and in fine veins between the billows. Each
      // stretch flares up as it breaks and is dark again a second or two later, so the light runs along the beach.
      float under = ahead - shore_tip(stage), spent = 1.0 - sstep(5.3, 7.3, stage);
      float patches = vnoise(float2(q * 0.8 + 3.0, in.more.x * 0.9 - t * 0.55)), fine = 0.55 + 0.9 * saturate(1.6 * grains - 0.3);
      float veins = sstep(0.62, 0.99, web + 0.30 * (heap - 0.5)) * sstep(0.25, 0.75, patches);
      float foot = sstep(4.5, 5.2, stage) * exp(-abs(under + 0.03) * mix(5.0, 9.0, spent)) * (0.25 + 1.1 * heap) * mix(1.0, sstep(0.20, 0.75, patches), sstep(5.2, 5.9, stage));
      float edge = lip * exp(-under * under * 260.0) * sstep(2.5, 3.6, stage) * (1.0 - sstep(5.0, 5.8, stage)) * shore_flare(q, t);
      float a = edge * 1.15 * fine + roll * (foot * (0.22 + 1.08 * spent) + veins * (0.10 + 0.50 * spent) * (1.0 - 0.5 * foot)) * fine;
      col += mix(G * float3(0.4, 0.72, 0.95), pale, sstep(0.15, 1.0, a)) * a * 1.1;
      // and a deep, dim blue inside, which one sees only close to that
      col += G * float3(0.3, 0.40, 0.62) * max(roll, lip) * (0.030 + 0.10 * spent * heap);
      float up = saturate(in.wpos.y / max(high, 0.2));
      // the glassy face: deep blue below, clearer toward the crest, in wide soft bands
      float draw = face * sstep(-0.35, 0.10, ahead) * (1.0 - sstep(1.0, 2.2, ahead)) * (1.0 - roll) * (1.0 - 0.8 * lip);
      float band = heapT.sample(shoreTile2, float2(q * 0.34 + 0.08 * ahead, ahead * 0.10 + 0.07 * t)).x;
      col += G * draw * (0.035 + 0.10 * band * up + (0.16 + 0.20 * band) * pow(up, 4.0) * sstep(0.9, 2.6, stage));
    }
  }
  // a swell still far out is mostly sky
  // (sooner while it is still low: once it stands up the light comes through it)
  float rising = sstep(1.6, 0.7, stage), distant = sstep(mix(10.0, 7.0, rising), mix(24.0, 15.0, rising), dist) * sstep(0.02, 0.14, in.aux.w) * (1.0 - white);
  // (at night the light in it shows as soon as it lifts)
  distant *= 1.0 - L.hours.z * face * sstep(-0.35, 0.10, ahead);
  if (distant > 0.0) {
    // (its back and its crest lie open to the sky; toward its foot it takes the colour of the water before it)
    float up = saturate(in.wpos.y / max(in.aux.w, 0.2));
    float3 air = shore_air(normalize(float3(-V.x, 0.05 + 0.22 * (1.0 - up), -V.z)), P, 3.0);
    col = mix(col, air * mix(mix(float3(0.66, 0.74, 0.80), float3(0.80), L.hours.y), float3(mix(0.96, 0.60, L.hours.z)), 0.5 * up + 0.5 * L.hours.z), (0.70 + 0.14 * up) * distant * (1.0 - 0.45 * L.hours.z));
  }
  // the bay beyond, one with the open sea behind it
  float beyond = sstep(9.0, 16.0, x) * (1.0 - face);
  if (beyond > 0.0) col = mix(col, shore_openSea(in.wpos, V, dist, L, P, ripT, t, Ng.xz * 0.8), beyond);
  // haze with distance
  col = mix(col, in.air.rgb, in.air.a);
  return float4(max(col, 0.0) * L.rain.z, TORN ? cover : 1.0);
}

#define SHORE_GROUND(NAME, TORN, WAVE, LIT, WET) template [[host_name(NAME)]] fragment float4 shore_groundLook<TORN, WAVE, LIT, WET> \
(shore_Out in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]], \
                                const device shore_Row* Rows [[buffer(3)]], \
                                texture2d<float> foamT [[texture(0)]], texture2d<float> ripT [[texture(1)]], texture2d<float> sandT [[texture(2)]], \
                                texture2d<float> mirrorT [[texture(4)]], texture2d<float> P [[texture(5)]], texture2d<float> heapT [[texture(6)]], \
                                texture2d<float> fieldA [[texture(8)]], texture2d<float> fieldB [[texture(9)]], texture2d<float> written [[texture(12)]], \
                                texture2d<float> waveT [[texture(16)]], texture2d<float> shadeT [[texture(17)]], texture2d<float> reliefT [[texture(18)]], texture2d<float> lieT [[texture(19)]]);
SHORE_GROUND("shore_flat_day_fs", false, false, false, false)
SHORE_GROUND("shore_flat_night_fs", false, false, true, false)
SHORE_GROUND("shore_flat_any_fs", false, false, true, true)
SHORE_GROUND("shore_wave_day_fs", false, true, false, false)
SHORE_GROUND("shore_wave_night_fs", false, true, true, false)
SHORE_GROUND("shore_wave_any_fs", false, true, true, true)
SHORE_GROUND("shore_torn_day_fs", true, true, false, false)
SHORE_GROUND("shore_torn_night_fs", true, true, true, false)
SHORE_GROUND("shore_torn_any_fs", true, true, true, true)
#undef SHORE_GROUND

// in the mirror: only what stands above the wet sand
struct shore_MOut { float4 pos [[position]]; float clip [[clip_distance]] [1]; float3 wpos; float3 n; float2 xq; float4 aux; };
vertex shore_MOut shore_mirror_vs(const device shore_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  shore_Vert v = V[vid];
  shore_MOut o;
  // (only the waves: the thin water on the sand is the mirror itself)
  o.clip[0] = v.aux.w > 0.05 ? min(v.pos.y, v.aux.x) - 0.07 : -1.0;
  o.wpos = v.pos.xyz;
  o.pos = C.viewProj * float4(v.pos.x, 0.12 - v.pos.y, v.pos.z, 1.0);
  o.pos.x *= SHORE_MARGIN;
  o.n = v.nrm.xyz;
  o.xq = float2(v.nrm.w, v.pos.w);
  o.aux = v.aux;
  return o;
}
struct shore_MIn { float4 pos [[position]]; float3 wpos; float3 n; float2 xq; float4 aux; };
fragment float4 shore_mirror_fs(shore_MIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                                texture2d<float> P [[texture(5)]], texture2d<float> heapT [[texture(6)]]) {
  float stage = in.aux.y, ahead = in.aux.z, high = in.aux.w, q = in.xq.y, t = C.camPos.w;
  float3 N = normalize(in.n);
  float up = saturate(in.wpos.y / max(high, 0.2));
  float3 col = L.deep.rgb * 0.9 + L.thin.rgb * (0.1 + 0.9 * pow(up, 1.6)) + shore_air(normalize(float3(-N.x, abs(N.y) + 0.2, -N.z)), P, 4.0) * 0.12;
  if (high > 0.05) {
    // the same white water and the same light as the wave itself (shore_groundLook), without its finest parts
    float under = ahead - shore_tip(stage), spent = 1.0 - sstep(5.3, 7.3, stage);
    float2 h = heapT.sample(shoreTile2, float2(q * 0.42, ahead * high * 0.42 - 0.34 * t)).xy;
    float roll = sstep(4.4, 5.2, stage) * sstep(-1.35, -0.25, ahead) * (1.0 - sstep(0.02, 0.10, under)) * (1.0 - sstep(7.3, 8.0, stage));
    float lip = sstep(2.2, 3.4, stage) * (1.0 - sstep(5.2, 6.2, stage)) * sstep(0.02, 0.30, ahead) * (1.0 - sstep(0.14, 0.44, under));
    col = mix(col, float3(0.70) * (L.sky.rgb + L.sunCol.rgb * 0.6) * (0.45 + 0.55 * h.x), max(roll, lip * 0.6) * 0.9);
    if (L.glow.w > 0.001) {
      float3 G = L.glow.rgb * L.glow.w;
      float patches = sstep(0.25, 0.75, vnoise(float2(q * 0.8 + 3.0, ahead * high * 0.9 - t * 0.55)));
      float foot = sstep(4.5, 5.2, stage) * exp(-abs(under + 0.03) * mix(5.0, 9.0, spent)) * (0.25 + 1.1 * h.x);
      float edge = lip * exp(-under * under * 160.0) * sstep(2.5, 3.6, stage) * (1.0 - sstep(5.0, 5.8, stage)) * shore_flare(q, t);
      float a = edge + roll * (foot * (0.15 + 0.85 * patches) * (0.15 + 0.65 * spent) + 0.25 * patches * h.x * (0.16 + 0.75 * spent));
      col += mix(G * float3(0.4, 0.72, 0.95), G * float3(4.0, 2.1, 1.25), sstep(0.15, 1.0, a)) * a + G * float3(0.3, 0.40, 0.62) * max(roll, lip) * (0.02 + 0.07 * spent * h.x);
    }
  }
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ behind everything: the sky, and the open sea
// the sky is soft: it is painted at half size (what lies above the horizon), the stars come later as points
fragment float4 shore_skyHalf_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]], constant StarU& Star [[buffer(6)]],
                                 constant AtmosS& A [[buffer(10)]], texture2d<float> milkyT [[texture(3)]], texture2d<float> cloudT [[texture(7)]],
                                 texture2d<float> SV [[texture(10)]]) {
  float3 d = viewRay(in.ndc, C);
  if (d.y < -0.004) return float4(0.0);
  d.y = max(d.y, 0.0);
  return shore_sky(d, L, A, SV, cloudT, milkyT, Star);
}
fragment float4 shore_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                            constant AtmosS& A [[buffer(10)]], texture2d<float> ripT [[texture(1)]], texture2d<float> skyT [[texture(3)]],
                            texture2d<float> P [[texture(5)]]) {
  float3 d = viewRay(in.ndc, C);
  float3 col;
  if (d.y < 0.0) {
    float dist = min(C.camPos.y / max(-d.y, 1e-4), 4000.0);
    col = shore_openSea(C.camPos.xyz + d * dist, -d, dist, L, P, ripT, C.camPos.w, float2(0.0));
    float far = 1.0 - exp(-min(dist, 900.0) * (0.0016 + 0.016 * L.rain.y));
    col = mix(col, shore_air(normalize(float3(d.x, 0.03, d.z)), P, 3.0), far);
    // This near it can only be seen through the torn front of a wave: behind that is more white water, in the shade.
    float within = 1.0 - sstep(24.0, 31.0, dist);
    if (within > 0.0) {
      float3 inside = 0.85 * (0.66 * L.sky.rgb + 0.17 * L.sunCol.rgb + L.hours.z * float3(0.030, 0.045, 0.080)) + L.glow.rgb * L.glow.w * float3(0.05, 0.08, 0.12);
      col = mix(col, inside, within);
    }
  } else {
    float4 sky = skyT.sample(linClamp, ndcToUV(in.ndc));
    col = sky.rgb;
    if (L.hours.z < 0.99) col += atmos_sun(d, A, C.viewport.w, 2.2) * mix(float3(1.0), float3(0.30, 0.13, 0.022), L.sunCol.w) * (1.0 - L.rain.w) * (1.0 - 0.9 * sky.a);
  }
  return float4(col * L.rain.z, 1.0);
}
// the sky for the mirror: looked at from below, so upside down on the picture
fragment float4 shore_mirrorSky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> P [[texture(5)]]) {
  float3 d = viewRay(in.ndc / float2(SHORE_MARGIN, 1.0), C);
  d.y = max(-d.y, 0.0005);
  return float4(shore_air(normalize(d), P, 0.0), 1.0);
}

// ---- the stars, hidden by clouds and sinking into the haze; the second copy lies in the wet sand
vertex StarOut shore_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]],
                             constant shore_Look& L [[buffer(3)]], constant float4& M [[buffer(4)]], texture2d<float> cloudT [[texture(7)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U);
  float see = L.hours.z * (1.0 - L.rain.w) * (1.0 - shore_clouds(w, L, cloudT).a) * M.y;
  if (w.y < 0.004) see = 0.0;
  StarOut o = star_point(float3(w.x, w.y * M.x, w.z), S[vid], see, C.camPos.w, C, U, asin(clamp(w.y, -1.0, 1.0)));
  if (M.x < 0.0) o.pos.x *= SHORE_MARGIN;
  return o;
}

// ------------------------------------------------------------------ spray
// Torn off the lip as it falls and thrown up where it lands: soft puffs of mist, and drops between them. Each one knows
// from its number when it leaves and how it flies, so there is nothing to remember.
struct shore_SprayOut { float4 pos [[position]]; float2 at; float2 tex [[flat]]; float4 col [[flat]]; float drop [[flat]]; };
vertex shore_SprayOut shore_spray_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                                     constant shore_U& U [[buffer(4)]], const device shore_Wave* T [[buffer(5)]], const device float4* S [[buffer(6)]],
                                     constant float4& M [[buffer(7)]]) {
  shore_SprayOut o;
  o.pos = float4(0.0, 0.0, -1.0, 0.0); o.at = float2(0.0); o.tex = float2(0.0); o.col = float4(0.0); o.drop = 0.0;
  int i = int(iid), k = int(U.clock.z) - 2 - (i % 3), slot = ((k % 8) + 8) % 8;
  float h[8];
  for (int j = 0; j < 8; j++) h[j] = hash2i(int2(i, 40 + j));
  bool drop = i >= int(M.x);
  float q = -5.0 + 55.0 * h[0] * h[0] * (0.4 + 0.6 * h[0]);
  shore_Wave w = T[slot * SHORE_NS + clamp(int(shore_uAt(q) * float(SHORE_NS - 1)), 0, SHORE_NS - 1)];
  // puffs hang about the crest and the foot of the white front all the time it stands, so that its outline is never bare
  float leaves = mix(0.15, 2.9, h[1]), lives = mix(0.55, 1.15, h[2]) * (drop ? 0.75 : 1.0), age = w.a.x - leaves, H = w.a.z;
  if (age <= 0.0 || age >= lives) return o;
  float f = age / lives, early = sstep(1.15, 0.7, leaves), crest = shore_crest(leaves), sinks = 1.0 - sstep(1.4, 3.4, leaves);
  bool top = h[7] < 0.6;                                       // (from its back; the others from its foot)
  float x0 = crest - H * mix(top ? 0.55 : 1.60, 0.25, early) - 0.1 * h[3], y0 = H * mix(top ? mix(0.20, 0.52, sinks) : 0.06, 0.96, early);
  float vx = mix(-2.6, -1.6, h[3]), vy = mix(0.3, mix(2.2, 1.5, early), h[4] * h[4]) * (drop ? 1.05 : 0.45) * (0.4 + 0.6 * sinks), vq = (h[5] - 0.5) * 1.1;
  float grav = drop ? 8.5 : 2.2;
  float x = x0 + vx * age + (drop ? 0.3 : 0.5) * age * age, y = y0 + vy * age - 0.5 * grav * age * age;
  q += vq * age;
  if (y < 0.0) return o;
  float4 c = S[clamp(int(shore_uAt(q) * float(SHORE_NS - 1)), 0, SHORE_NS - 1)];
  float3 p = float3(c.x + c.z * x, y, c.y + c.w * x);
  float4 clip = C.viewProj * float4(p, 1.0);
  if (clip.w < 0.6) return o;
  float px = 2.0 / (C.viewport.z * C.viewport.y) * clip.w;                      // metres in a pixel, there
  float r = drop ? mix(0.0016, 0.0065, h[6] * h[6] * h[6]) : mix(0.08, 0.26, h[6]) * (0.7 + 1.3 * f) * (0.6 + 0.5 * H), least = 0.75 * px;
  float drawn = max(r, least);
  float a = drop ? 0.42 * min(1.0, 1.6 * (r * r) / (drawn * drawn)) * sstep(0.0, 0.1, f) * sstep(1.0, 0.7, f) : 0.30 * sstep(0.0, 0.25, f) * pow(1.0 - f, 1.4);
  a *= sstep(0.6, 1.6, clip.w) * sstep(0.12, 0.3, H);
  float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  o.at = corner;
  o.tex = float2(h[5], h[7]) + float2(0.0, 0.05 * age);
  o.drop = drop ? 1.0 : 0.0;
  float3 G = L.glow.rgb * L.glow.w;
  float3 day = float3(0.86, 0.89, 0.91) * (L.sky.rgb + L.sunCol.rgb * (0.42 + 0.5 * pow(saturate(dot(normalize(p - C.camPos.xyz), L.sun.xyz)), 4.0)));
  float hot = (1.0 - f) * (1.0 - f);
  o.col = float4(day + G * float3(1.7, 1.5, 1.1) * (0.03 + 0.80 * hot * sstep(2.3, 0.9, leaves)) * (drop ? 1.3 : 0.50), a);
  o.col.rgb *= L.rain.z;
  o.pos = clip;
  o.pos.xy += corner * drawn * float2(C.viewport.y / C.viewport.x, 1.0) * C.viewport.z;
  return o;
}
fragment float4 shore_spray_fs(shore_SprayOut in [[stage_in]], texture2d<float> heapT [[texture(6)]]) {
  float r2 = dot(in.at, in.at);
  float a = saturate(1.0 - r2);
  a *= a;
  if (in.drop < 0.5) { float m = heapT.sample(shoreTile2, in.tex + in.at * 0.16).x; a *= 2.2 * m * m; }
  a = saturate(a * in.col.a);
  return float4(in.col.rgb * a, a);
}

// ------------------------------------------------------------------ froth
// White water has no skin. Over the breaking part of the mesh lie a few thin shells, one above the other, each with more
// holes than the one below it: together they are a layer of froth one can look into, ragged against the sea and the sky.
constant int SHORE_SHELLS = 3;
// (read inside the triangle: these are seen edge-on, where a value from just outside it can be anything)
struct shore_FrothOut { float4 pos [[position]]; float2 uv [[centroid_perspective]]; float thick [[centroid_perspective]]; float3 light [[centroid_perspective]]; float3 deep [[centroid_perspective]]; float3 glow [[centroid_perspective]]; float up [[flat]]; };
vertex shore_FrothOut shore_froth_vs(const device shore_Vert* V [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]],
                                     constant shore_Look& L [[buffer(2)]]) {
  shore_Vert v = V[vid];
  shore_FrothOut o;
  o.pos = float4(NAN); o.uv = float2(0.0); o.thick = 0.0; o.light = o.deep = o.glow = float3(0.0);
  float stage = v.aux.y, ahead = v.aux.z, high = v.aux.w, q = v.pos.w, t = C.camPos.w, u = (float(iid) + 0.5) / float(SHORE_SHELLS);
  o.up = u;
  if (high < 0.06) return o;
  float under = ahead - shore_tip(stage);
  float roll = sstep(4.5, 5.6, stage) * sstep(-1.30, -0.35, ahead) * (1.0 - sstep(0.04, 0.12, under)) * (1.0 - sstep(7.0, 8.0, stage));
  float lip = sstep(3.7, 4.9, stage) * (1.0 - sstep(5.2, 6.0, stage)) * sstep(-0.24, 0.0, under) * (1.0 - sstep(0.05, 0.20, under));
  float amount = max(roll, lip) * sstep(26.0, 15.0, q);        // (behind the boat it is small and seen edge-on: there the shells look like fur)
  if (amount < 0.004) return o;
  float3 n = v.nrm.xyz, p = v.pos.xyz + n * (u * high * (0.05 * lip + 0.17 * roll));
  p.y += u * u * high * 0.05 * roll;
  float3 toEye = normalize(C.camPos.xyz - p);
  o.pos = C.viewProj * float4(p, 1.0);
  // (seen edge-on a shell would show as a sheet: there it thins away)
  o.thick = amount * sstep(0.10, 0.45, dot(n, toEye)) * sstep(0.06, 0.16, high) * (1.0 - 0.45 * sstep(6.2, 7.8, stage));
  float bend = 0.22 * vnoise(float2(q * 1.3, v.more.x * 1.1 - 0.5 * t));
  // (the outer froth is thrown forward faster than the inner)
  o.uv = float2(q * 0.42 + bend * 0.3, (v.nrm.w + 1.1 * v.pos.y) * 0.42 + (1.05 + 0.06 * u) * t);
  float day = 0.52 + 0.48 * u;                                 // deep in it there is less light
  float wrap = saturate(dot(n, L.sun.xyz) * 0.55 + 0.45), through = pow(saturate(dot(-toEye, L.sun.xyz) * 0.5 + 0.5), 3.0) * (1.0 + 1.9 * L.hours.y * sstep(0.66, 1.02, v.pos.y / max(high, 0.2)));
  o.light = float3(0.79, 0.81, 0.82) * (L.sky.rgb * (0.86 + 0.18 * n.y) + L.sunCol.rgb * (0.58 * wrap + 0.60 * through * u)) * mix(mix(float3(day * 0.86, day * 0.97, day), float3(1.0, 0.95, 0.92) * (0.35 + 0.65 * day), L.hours.y), float3(1.0), u) * (0.80 + 0.34 * saturate(v.more.y * 1.6)) + L.thin.rgb * 0.22 * (1.0 - u) * (1.0 - 0.7 * L.hours.y);
  // the sea's light: along the lip and at the foot, for a moment
  float spent = 1.0 - sstep(5.3, 7.3, stage), foot = sstep(4.5, 5.2, stage) * exp(-abs(under + 0.03) * mix(5.0, 9.0, spent)) * spent;
  float edge = lip * exp(-under * under * 900.0) * (1.0 - sstep(5.0, 5.8, stage)) * shore_flare(q, t);
  float a = 0.75 * edge + 0.60 * foot * vnoise(float2(q * 1.1 + 3.0, t * 0.7));
  o.glow = L.glow.rgb * L.glow.w * (mix(float3(0.5, 0.8, 0.95), float3(5.0, 2.4, 1.3), saturate(a)) * a + float3(0.25, 0.4, 0.6) * 0.035);
  o.deep = float3(L.rain.z, sstep(26.0, 9.0, o.pos.w), 0.0);
  return o;
}
fragment float4 shore_froth_fs(shore_FrothOut in [[stage_in]], texture2d<float> heapT [[texture(6)]]) {
  float4 a = heapT.sample(shoreTile2, in.uv), b = heapT.sample(shoreTile2, in.uv.yx * float2(3.1, -3.1) + float2(-0.03, 0.4) * in.up);
  float h = 0.52 + 1.05 * (a.x - 0.5) + 0.55 * (b.x - 0.5) + 0.32 * (b.y - 0.5) * in.deep.y;
  float at = in.up * 0.92 + 0.02 + 0.34 * (1.0 - in.thick);
  float cover = sstep(at - 0.12 - 0.10 * in.up, at + 0.17 + 0.10 * in.up, h) * in.thick * mix(0.97, 0.84, in.up);
  float3 col = in.light * (0.52 + 0.88 * h) + in.glow * (0.10 + 2.6 * h * h * h);
  return float4(col * in.deep.x * cover, cover);
}

// ------------------------------------------------------------------ the lamps' glow in the damp air
struct shore_GlowOut { float4 pos [[position]]; float2 at; float3 col [[flat]]; float3 look [[flat]]; };
vertex shore_GlowOut shore_glow_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]]) {
  float4 lamp = iid == 0 ? float4(L.lamp.xyz, L.lamp.w * 9.0) : L.netLamp;
  if (iid > 1) {
    // fishing boats far out, their lamps riding the swell; every visit they lie somewhere else
    float2 h = float2(hash2i(int2(int(iid), int(L.sky.w * 991.0))), hash2i(int2(int(iid) + 40, int(L.sky.w * 991.0))));
    float a = mix(0.80, 1.55, fract(h.x + 0.37 * float(iid))), d = mix(190.0, 420.0, h.y), t = C.camPos.w;
    lamp = float4(C.camPos.x + sin(a) * d, 2.2 + 0.35 * sin(t * 0.55 + h.x * 40.0), C.camPos.z - cos(a) * d, L.netLamp.w * mix(0.35, 0.75, h.y) * (1.0 - L.rain.w));
  }
  shore_GlowOut o;
  float4 c = C.viewProj * float4(lamp.xyz, 1.0);
  float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  float r = iid == 0 ? 0.55 : (iid == 1 ? 4.2 : 0.018 * c.w);
  o.at = k;
  o.look = float3(iid == 0 ? 0.0 : (iid == 1 ? 0.030 : 0.050), iid == 0 ? 0.085 : 0.30, r);
  o.col = (iid > 1 && (iid & 1) == 0 ? float3(0.80, 0.72, 0.48) * 0.30 : float3(1.0, 0.52, 0.20) * (iid > 1 ? 0.45 : 1.0)) * lamp.w * L.rain.z;
  o.pos = c;
  o.pos.xy += k * r * float2(C.viewport.y / C.viewport.x, 1.0) * C.viewport.z;
  if (iid == 0) o.pos.z -= 0.0004 * c.w;
  if (lamp.w < 0.003 || c.w < 0.1) o.pos = float4(0.0, 0.0, -1.0, 0.0);
  return o;
}
fragment float4 shore_glow_fs(shore_GlowOut in [[stage_in]]) {
  float r = length(in.at), edge = saturate(1.0 - r);
  float core = in.look.x > 0.0 ? 7.0 * exp(-pow(r / in.look.x, 2.0)) : 0.0;
  return float4(in.col * (core + in.look.y * edge * edge * edge / (1.0 + 30.0 * r * r)), 0.0);
}

// ---- small lights in the water and on the wet sand: sparks under a crab's feet, what a dolphin stirs, the mascot's footprints
struct shore_Dot { float4 at; float4 col; };
struct shore_DotOut { float4 pos [[position]]; float2 at; float3 col [[flat]]; };
vertex shore_DotOut shore_dot_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                                 constant shore_Dot* D [[buffer(3)]]) {
  shore_Dot d = D[iid];
  shore_DotOut o;
  float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  float3 V = C.camPos.xyz - d.at.xyz;
  float dist = length(V), r = d.at.w, least = 1.3 * C.viewport.w * dist;
  float drawn = max(r, least);
  float3 side = normalize(float3(V.z, 0.0, -V.x)), up = d.col.w > 0.5 ? cross(float3(0.0, 1.0, 0.0), side) : normalize(cross(V, side));
  o.pos = C.viewProj * float4(d.at.xyz + (side * k.x + up * k.y) * drawn, 1.0);
  o.pos.z -= 0.0002 * o.pos.w;
  o.at = k;
  o.col = d.col.rgb * (r * r) / (drawn * drawn) * L.rain.z;
  return o;
}
fragment float4 shore_dot_fs(shore_DotOut in [[stage_in]]) {
  float r2 = dot(in.at, in.at), a = saturate(1.0 - r2);
  return float4(in.col * a * a * (0.35 + 0.65 * a * a), 0.0);
}
