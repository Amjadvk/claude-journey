// The highland valley under the balloon: real land in metres. What it is made of lies in pictures painted once, laid out by
// bearing and distance from where the flight begins, finest along the way it takes (Flight in Clouds.swift):
//   valley_shape_cs    how high the ground stands
//   valley_paint_cs    which way it faces, how open it lies to the sky, where woods, rock, tea and water are
//   valley_floor_cs    fields, lanes and river banks of the valley floor, a texel about as big as a pixel seen from the balloon
//   valley_tile_cs     small patterns that repeat, for what is finer: canopy, rock, grass, leaves
//   valley_sun_cs      where the sun or the moon reaches the ground (again whenever the light has moved on)
// Everything standing on the land (82_valley_trees, 83_valley_village, 84_valley_life) takes its light and its air from here.

struct ValleyU {
  float4x4 viewProj;
  float4 eye;        // where we are (m); w seconds
  float4 grid;       // columns and rows of the mesh, texels a step; w how far the newer shadow picture has taken over
  float4 sun;        // toward the sun or the moon; w how much of the evening there is
  float4 sunCol;     // its colour; w night 0…1
  float4 season;     // autumn, snow, blossom, dryness
  float4 weather;    // wet, snow in the air, how much high streaky cloud this visit has, breeze
  float4 bloom;      // rgb the blossom's colour; w lushness
  float4 day;        // how far the sun is down for the valley, morning mist, the rainbow, how much of the clouds there is (less while travelling) (0 … 1)
  float4 balloon;    // the balloon, w how dark its shadow is
  float4 whale;      // the whale's middle, w its length
  float4 whaleWay;   // the way it swims, w 1 while it is there
};
// the light of the open sky on the land, and the colour the distance takes toward each bearing (made anew each frame)
struct ValleyAir { float4 up, east, south; float4 haze[64]; };

constant float VALLEY_R0 = 560.0, VALLEY_R1 = 36000.0;
constant float VALLEY_HALF = 0.98;                                 // half the bearing at the edge (radians): b = HALF (s + s^3)
// how far the balloon flies up the valley, and how near the nearest ground is that it sees (m). Up to where the two meet all land is
// passed that close, so it is painted equally fine; beyond, it grows coarser with the distance from the end of the flight
constant float VALLEY_WAY = 5200.0, VALLEY_CLOSE = 1300.0, VALLEY_REACH = VALLEY_WAY + VALLEY_CLOSE;
constant float VALLEY_RATE = 7.734381, VALLEY_BEND = (VALLEY_REACH - VALLEY_R0) / VALLEY_CLOSE / VALLEY_RATE;      // RATE: (REACH - R0) / CLOSE + log((R1 - WAY) / CLOSE)
constant float VALLEY_F0 = 700.0, VALLEY_F1 = 10000.0, VALLEY_FWIDE = 2500.0;      // the floor's picture: from, to (m up the valley), how wide
constant float VALLEY_FALL_ = VALLEY_REACH - VALLEY_F0 + VALLEY_CLOSE - VALLEY_CLOSE * VALLEY_CLOSE / (VALLEY_F1 - VALLEY_WAY), VALLEY_FBEND = (VALLEY_REACH - VALLEY_F0) / VALLEY_FALL_;      // m of land in all its rows, were they all as close
constant float VALLEY_BASE = 600.0;                                // how high the valley floor lies
constexpr sampler valleyS(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4)), valleyF(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
constexpr sampler valleyT(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
constexpr sampler valleyN(filter::linear, mip_filter::linear, address::repeat);

inline float valley_far(float v) { return v < VALLEY_BEND ? VALLEY_R0 + VALLEY_CLOSE * VALLEY_RATE * v : VALLEY_WAY + VALLEY_CLOSE * exp(VALLEY_RATE * (v - VALLEY_BEND)); }
// how near the flight ever comes to land this far up the valley
inline float valley_nearest(float r) { return r < VALLEY_REACH ? min(r, VALLEY_CLOSE) : r - VALLEY_WAY; }
inline float2 valley_place(float2 uv) {
  float s = uv.x * 2.0 - 1.0, b = VALLEY_HALF * (s + s * s * s);
  return float2(sin(b), -cos(b)) * valley_far(uv.y);
}
inline float2 valley_uv(float2 p) {
  float r = length(p), q = atan2(p.x, -p.y) / VALLEY_HALF;
  float k = sqrt(q * q * 0.25 + 1.0 / 27.0), a = q * 0.5 + k, c = q * 0.5 - k;       // s^3 + s = q
  float s = pow(a, 1.0 / 3.0) - pow(-c, 1.0 / 3.0);
  return float2(s * 0.5 + 0.5, r < VALLEY_REACH ? (r - VALLEY_R0) / (VALLEY_CLOSE * VALLEY_RATE) : VALLEY_BEND + log((r - VALLEY_WAY) / VALLEY_CLOSE) / VALLEY_RATE);
}
// the floor's picture runs up the valley along its great bends, its rows as close as the angle needs at which we look down when nearest
inline float valley_bends(float d) { return d * 0.09 + (210.0 + 0.052 * d) * sin(0.00150 * d - 0.53); }      // (mirrored in ValleyLand.swift)
inline float2 valley_floorPlace(float2 uv) {
  float d = uv.y < VALLEY_FBEND ? VALLEY_F0 + VALLEY_FALL_ * uv.y : VALLEY_WAY + 1.0 / (1.0 / VALLEY_CLOSE - (uv.y - VALLEY_FBEND) * VALLEY_FALL_ / (VALLEY_CLOSE * VALLEY_CLOSE));
  return float2((uv.x - 0.5) * VALLEY_FWIDE + valley_bends(d), -d);
}
inline float2 valley_floorUV(float2 p) {
  float d = -p.y;
  return float2((p.x - valley_bends(d)) / VALLEY_FWIDE + 0.5, d < VALLEY_REACH ? (d - VALLEY_F0) / VALLEY_FALL_ : VALLEY_FBEND + (1.0 / VALLEY_CLOSE - 1.0 / (d - VALLEY_WAY)) * VALLEY_CLOSE * VALLEY_CLOSE / VALLEY_FALL_);
}

// ------------------------------------------------------------------ the lie of the land
inline float3 valley_noised(float2 p) {                            // value and slope
  float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0), du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
  int2 c = int2(i);
  float a = hash2i(c), b = hash2i(c + int2(1, 0)), d = hash2i(c + int2(0, 1)), e = hash2i(c + int2(1, 1));
  return float3(a + (b - a) * u.x + (d - a) * u.y + (a - b - d + e) * u.x * u.y, du * (float2(b - a, d - a) + (a - b - d + e) * u.yx));
}
constant float2x2 VALLEY_TURN = float2x2(float2(0.8, -0.6), float2(0.6, 0.8));
// ridges that branch: each finer set runs off the slopes of the coarser ones and dies out where the ground is steep already
// (the crests are a little rounded: a slope that changed sign at once would leave a step in the finer sets)
inline float valley_ridges(float2 p, int oct) {
  float a = 0.5, h = 0.0; float2 d = 0.0;
  float2x2 back = float2x2(1.0);
  for (int i = 0; i < oct; ++i) {
    float3 n = valley_noised(p);
    float k = 2.0 * n.x - 1.0, m = sqrt(k * k + 0.004), v = 1.0 - m;
    d -= back * n.yz * (a * 2.0 * k / sqrt(k * k + 0.05));
    h += a * v * v / (1.0 + 0.55 * dot(d, d));
    p = VALLEY_TURN * p * 2.03; back = back * transpose(VALLEY_TURN); a *= 0.48;
  }
  return h;
}
inline float valley_river(float d) { return valley_bends(d) + 60.0 * sin(0.0049 * d + 1.0); }      // (mirrored in ValleyLand.swift)
inline float valley_lake(float2 p) {                               // above 0: in the lake (m from its shore, about)
  float d = -p.y; float2 q = float2((p.x - valley_river(d) - 60.0) / 520.0, (d - 4700.0) / 1250.0);
  float r = length(q) + 0.22 * (vnoise(p / 420.0) - 0.5) + 0.10 * (vnoise(p / 130.0) - 0.5) + 0.035 * (vnoise(p / 45.0) - 0.5);
  return (1.0 - r) * 420.0;
}
struct ValleyLie { float ground, water, off; };                    // water: m into it (below 0: from it), off: m from the river's middle (right +)
inline ValleyLie valley_lie(float2 p, int fine) {
  float d = -p.y, r = length(p);
  float2 w = p + 260.0 * (float2(vnoise(p / 1500.0 + 3.0), vnoise(p / 1500.0 + 17.0)) - 0.5);
  float x = w.x - valley_river(clamp(d, -2000.0, 12000.0)), side = x < 0.0 ? -1.0 : 1.0;
  // spurs from both sides reach into the floor in turn
  float spur = 0.5 + 0.5 * sin(d / 640.0 + (side < 0.0 ? 0.4 : 3.3) + 1.4 * vnoise(float2(d / 1700.0, side * 7.0)));
  float floorHalf = 170.0 + 330.0 * spur + 120.0 * sstep(3000.0, 5200.0, d);
  float s = max(abs(x) - floorHalf, 0.0);
  float tall = mix(620.0, 1500.0, sstep(1500.0, 9000.0, r)) * (0.72 + 0.62 * vnoise(float2(d / 2300.0 + side * 5.0, side)));
  float up = 1.0 - exp(-pow(s / 1150.0, 1.45));
  float rid = valley_ridges(p / 2100.0 + 4.7, fine);
  float h = tall * up * (0.52 + 0.95 * rid);
  // the high mountains at the back, two of them the leaders
  float far = sstep(8500.0, 17000.0, r + 1500.0 * (vnoise(p / 5000.0) - 0.5));
  float2 h1 = (p - float2(sin(-0.30), -cos(-0.30)) * 15500.0) / 4300.0, h2 = (p - float2(sin(0.17), -cos(0.17)) * 20500.0) / 5200.0;
  float around = atan2(h2.y, h2.x), l2 = length(h2) * (1.0 + 0.17 * cos(3.0 * around + 0.9) + 0.07 * cos(5.0 * around));       // (a horn with three long ridges)
  float horn = max(pow(max(0.0, 1.0 - length(h1)), 1.5) * 2100.0, pow(max(0.0, 1.0 - l2), 1.55) * 3700.0);
  float lead = sstep(0.75, 0.10, l2);                              // (its summit stands clear of its own ridges)
  h += far * (500.0 + 1700.0 * valley_ridges(p / 6200.0 + 9.3, fine) * (1.0 - 0.75 * lead)) + horn * (0.58 + 0.70 * valley_ridges(p / 2600.0 + 2.0, fine) * (1.0 - 0.45 * lead) + 0.17 * lead);
  h += 9.0 * vnoise(p / 160.0) * (0.3 + up);
  ValleyLie L;
  L.off = p.x - valley_river(d) + 26.0 * (vnoise(p / 90.0) - 0.5) + 9.0 * (vnoise(p / 28.0) - 0.5);
  // the river: here a narrow run, there wide and slow
  float wide = 13.0 + 20.0 * vnoise(float2(d / 260.0, 2.0)) + 8.0 * vnoise(float2(d / 90.0, 9.0));
  L.water = max(d > 0.0 && d < 9000.0 ? wide - abs(L.off) : -999.0, valley_lake(p));
  float bank = sstep(-90.0, 4.0, L.water);
  L.ground = VALLEY_BASE + mix(h, min(h, -3.0), bank);
  return L;
}
inline float valley_woods(float2 p, float steep, float high) {      // how thickly wooded
  float n = fbmN(p / 520.0 + 31.0, 5);
  return sstep(0.40, 0.60, n + 0.20 * steep - 0.10 * sstep(0.0, 1.0, (120.0 - high) / 120.0)) * sstep(2150.0, 1650.0, high + 500.0 * n);
}

kernel void valley_shape_cs(texture2d<float, access::write> H [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  at += from.xy; if (at.x >= H.get_width() || at.y >= H.get_height()) return;
  float2 p = valley_place((float2(at) + 0.5) / float2(H.get_width(), H.get_height()));
  H.write(float4(valley_lie(p, 9).ground, 0.0, 0.0, 0.0), at);
}
// the ground's height at any place (the picture holds full numbers, which not every chip can blend itself)
inline float valley_ground(float2 p, texture2d<float> H) {
  float2 size = float2(H.get_width(), H.get_height()), q = clamp(valley_uv(p) * size - 0.5, float2(0.0), size - 1.001), f = fract(q); uint2 c = uint2(q);
  float a = H.read(c).x, b = H.read(min(c + uint2(1, 0), uint2(size) - 1)).x, d = H.read(min(c + uint2(0, 1), uint2(size) - 1)).x, e = H.read(min(c + uint2(1, 1), uint2(size) - 1)).x;
  return mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
}

// the same as it is drawn, in triangles of 4 points of the picture, near us of 8 (ValleyLand.swift: step, broad): whatever stands
// on the land asks here, or it would float or sink
inline float valley_drawn(float2 p, texture2d<float> H) {
  float2 size = float2(H.get_width(), H.get_height()), q = clamp(valley_uv(p) * size - 0.5, float2(0.0), size - 1.0);
  float s = q.y < size.y * 13.0 / 18.0 ? 8.0 : 4.0; float2 c = floor(q / s), f = q / s - c; uint2 last = uint2(size) - 1;
  float a = H.read(min(uint2(c * s), last)).x, b = H.read(min(uint2((c + float2(1.0, 0.0)) * s), last)).x, d = H.read(min(uint2((c + float2(0.0, 1.0)) * s), last)).x, e = H.read(min(uint2((c + 1.0) * s), last)).x;
  return f.x + f.y < 1.0 ? a + f.x * (b - a) + f.y * (d - a) : e + (1.0 - f.x) * (d - e) + (1.0 - f.y) * (b - e);
}

// how much is what: x rock, y tea, z how dry the grass is, w woods
inline float4 valley_cover(float2 p, float steep, float high, float water) {
  float n2 = fbmN(p / 90.0 + 5.0, 3);
  float rocky = sstep(0.38, 0.58, steep + 0.16 * (n2 - 0.5) + 0.30 * sstep(1500.0, 2400.0, high));
  float woods = valley_woods(p, steep * 2.2, high) * sstep(3.0, -16.0, water) * (1.0 - rocky);
  float tea = sstep(0.47, 0.54, fbmN(p / 880.0 + 60.0, 4)) * sstep(0.035, 0.07, steep) * sstep(0.42, 0.30, steep) * sstep(560.0, 400.0, high) * sstep(10.0, 40.0, high);
  float dry = saturate(0.7 * fbmN(p / 700.0, 4) + 0.5 * sstep(200.0, 1100.0, high));
  return float4(rocky, tea, dry, woods);
}

kernel void valley_paint_cs(texture2d<float, access::read> H [[texture(0)]], texture2d<float, access::write> A [[texture(1)]], texture2d<float, access::write> N [[texture(2)]],
                            constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  at += from.xy; int2 size = int2(H.get_width(), H.get_height()); int2 c = int2(at); if (c.x >= size.x || c.y >= size.y) return;
  float2 uv = (float2(at) + 0.5) / float2(size), p = valley_place(uv);
  float3 q[4]; int2 st[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
  for (int i = 0; i < 4; ++i) { int2 k = clamp(c + st[i], int2(0), size - 1); float2 g = valley_place((float2(k) + 0.5) / float2(size)); q[i] = float3(g.x, H.read(uint2(k)).x, g.y); }
  float3 n = normalize(cross(q[2] - q[3], q[0] - q[1])); if (n.y < 0.0) n = -n;
  float h = H.read(at).x;
  ValleyLie L = valley_lie(p, 1);
  // how open it lies: the rise of the land around, near and further off
  float shut = 0.0;
  for (int i = 0; i < 8; ++i) {
    float a = float(i) * 0.785 + 0.3, up = 0.0;
    for (int k = 1; k <= 5; ++k) { float s = 40.0 * exp2(float(k)); float2 g = p + s * float2(cos(a), sin(a)); int2 t = clamp(int2(valley_uv(g) * float2(size)), int2(0), size - 1); up = max(up, (H.read(uint2(t)).x - h) / s); }
    shut += up / sqrt(1.0 + up * up);
  }
  float4 cov = valley_cover(p, 1.0 - n.y, h - VALLEY_BASE, L.water);
  A.write(float4(cov.xyz, saturate(0.5 + L.water / 80.0)), at);
  N.write(float4(n.xz * 0.5 + 0.5, 1.0 - shut / 8.0, cov.w), at);
}

// ------------------------------------------------------------------ fields and lanes
// the high road runs along the left bank (mirrored in ValleyVillage.swift)
inline float valley_road(float d) { return valley_river(d) - 118.0 - 34.0 * sin(d * 0.0043 + 0.8) - 16.0 * sin(d * 0.0117); }
// the village: where its houses stand and its streets run (laid out in ValleyVillage.swift)
struct ValleyTown { float4 count; float4 home[64][2]; float4 way[24]; };      // count: houses, streets, how far up the bridge stands, the first of the farms; home: x, z, turn, kind; length, width, wall, roof; way: from, to
constant float2 VALLEY_TOWN = float2(265.0, -1720.0);              // its middle, roughly
struct ValleyNear { float home, way; };                            // m to the nearest house, to the middle of the nearest street
inline ValleyNear valley_town(float2 p, constant ValleyTown& T) {
  ValleyNear n = { 999.0, 999.0 };
  bool far = length(p - VALLEY_TOWN) > 520.0;                      // (out there stand only the farms)
  for (int i = far ? int(T.count.w) : 0; i < int(T.count.x) - (far ? 1 : 0); ++i) {
    float4 h = T.home[i][0], z = T.home[i][1]; float2 o = p - h.xy; if (dot(o, o) > 3600.0) continue;
    o = float2(o.x * cos(h.z) + o.y * sin(h.z), o.y * cos(h.z) - o.x * sin(h.z));
    n.home = min(n.home, length(max(abs(o) - z.xy * 0.5, 0.0)));
  }
  if (far) return n;
  for (int i = 0; i < int(T.count.y); ++i) {
    float4 w = T.way[i]; float2 b = w.zw - w.xy, a = p - w.xy;
    n.way = min(n.way, length(a - b * saturate(dot(a, b) / dot(b, b))));
  }
  return n;
}
struct ValleyField { float id, edge, across, along, lane; };       // edge: m to its border; across, along: m within it; lane: m to the nearest lane
inline ValleyField valley_field(float2 p, float high, float steep) {
  float d = -p.y; float2 q = p + 22.0 * (float2(vnoise(p / 170.0 + 40.0), vnoise(p / 170.0 + 80.0)) - 0.5) + 5.0 * (float2(vnoise(p / 41.0), vnoise(p / 41.0 + 9.0)) - 0.5);
  float2 g = float2(q.x - valley_river(-q.y), -q.y);
  // the farms: patches with a way of their own, lanes where they meet
  float2 cell = g / float2(330.0, 420.0); int2 c = int2(floor(cell)); float d1 = 9.0, d2 = 9.0; int2 mine = c; float2 at = 0.0;
  for (int j = -1; j <= 1; ++j) for (int i = -1; i <= 1; ++i) {
    int2 k = c + int2(i, j); float2 m = float2(k) + 0.5 + 0.36 * (float2(hash2i(k + 501), hash2i(k + 733)) * 2.0 - 1.0), o = cell - m; float e = dot(o, o);
    if (e < d1) { d2 = d1; d1 = e; mine = k; at = m; } else d2 = min(d2, e);
  }
  float turn = (hash2i(mine + 91) - 0.5) * 1.5 + (hash2i(mine + 17) < 0.4 ? 1.5708 : 0.0), wide = mix(26.0, 54.0, hash2i(mine + 5));
  float2 o = g - at * float2(330.0, 420.0); o = float2(o.x * cos(turn) - o.y * sin(turn), o.x * sin(turn) + o.y * cos(turn));
  float terrace = sstep(0.018, 0.045, steep) * sstep(9.0, 22.0, high);
  if (terrace > 0.5) { o = float2(high * 6.4 + 46.0 * vnoise(p / 150.0 + 6.0) + 5.0 * vnoise(p / 24.0), g.y * 1.0 + 0.4 * g.x); wide = 27.0; }        // on the slopes they follow the ground, step above step, now narrower, now wider
  float i = floor(o.x / wide), len = mix(70.0, 190.0, hash2i(int2(int(i), mine.x * 7 + mine.y))) * (terrace > 0.5 ? 0.9 : 1.0), jj = o.y / len + hash2i(int2(int(i) + 77, mine.y)), j = floor(jj);
  ValleyField F;
  F.across = (o.x / wide - i) * wide; F.along = (jj - j) * len;
  float2 lo = float2(F.across, F.along), hi = float2(wide, len) - lo;
  if (terrace > 0.5) {                                             // (every other bank is so low that two steps look like one, for a stretch)
    int2 stretch = int2(floor(g / 120.0)); int s = stretch.x * 31 + stretch.y * 17;
    if (hash2i(int2(int(i), 191 + s)) < 0.42) lo.x = 99.0; if (hash2i(int2(int(i) + 1, 191 + s)) < 0.42) hi.x = 99.0;
  }
  float2 b = min(lo, hi);
  float farm = (sqrt(d2) - sqrt(d1)) * 170.0 - 1.5; if (terrace > 0.5) farm = 99.0;
  float2 k = max(7.0 - b, 0.0);
  F.edge = min(7.0 - length(k), min(min(b.x, b.y), farm - 2.5));
  F.id = hash2i(int2(int(i) * 57 + mine.x * 911, int(j) * 131 + mine.y * 677));
  F.lane = min(abs(farm + 1.0), abs(p.x - valley_road(d) + 3.0 * (vnoise(p / 30.0) - 0.5)));
  return F;
}
// how much of the floor is farmed
inline float valley_farmed(float2 p, float high, float steep, float water, float woods) {
  float d = length(p);
  return sstep(0.085, 0.05, steep) * sstep(118.0, 88.0, high + 30.0 * vnoise(p / 210.0)) * sstep(-9.0, -17.0, water + 9.0 * vnoise(p / 37.0)) * sstep(0.62, 0.38, woods) * sstep(7300.0, 6300.0, d);
}

// rgb what grows there; a: below 0.25 flooded, 0.25 dry land, 0.5 the shore, 1 deep water
inline float4 valley_floorAt(float2 p, float px, float deep, texture2d<float> H, constant ValleyTown& T) {
  float r = length(p);
  float2 e = float2(10.0, 0.0);
  float h = valley_ground(p, H); float2 g = float2(valley_ground(p + e, H) - valley_ground(p - e, H), valley_ground(p + e.yx, H) - valley_ground(p - e.yx, H)) / 20.0;
  float steep = 1.0 - 1.0 / sqrt(1.0 + dot(g, g)), high = h - VALLEY_BASE;
  ValleyLie L = valley_lie(p, 1);
  float4 cov = valley_cover(p, steep, high, L.water);
  float n1 = fbmN(p / 60.0, 4), n2 = vnoise(p / 9.0), n3 = vnoise(p / 3.1);
  float farm = valley_farmed(p, high, steep, L.water, cov.w);
  // rough grass between river and fields
  float3 col = mix(float3(0.060, 0.115, 0.024), float3(0.120, 0.150, 0.042), saturate(0.25 + 0.9 * (n1 - 0.3))) * (0.78 + 0.3 * n2 + 0.14 * n3);
  col = mix(col, float3(0.030, 0.062, 0.018), sstep(0.60, 0.72, n1 + 0.10 * n3) * 0.8);                  // scrub
  float flood = 0.0;
  if (farm > 0.001) {
    ValleyField f = valley_field(p, high, steep);
    float id = f.id, tone = fract(id * 37.7), near = max(px, deep * 0.6), wander = fbmN(p / 640.0 + 11.0, 3), broad = vnoise(p / 26.0 + id * 9.0);
    // most are green: young rice, standing crops, meadow, dark leaf; one in twelve is bare earth, and a few in the wet places under water
    bool wetland = vnoise(p / 330.0 + 57.0) + 0.25 * sstep(12.0, 2.0, high) > 0.69;
    int crop = id < 0.27 ? 0 : id < 0.50 ? 1 : id < 0.68 ? 2 : id < 0.81 ? 3 : id < 0.895 ? 4 : wetland ? 5 : id < 0.95 ? 0 : 2;
    float3 c = crop == 0 ? mix(float3(0.082, 0.160, 0.027), float3(0.100, 0.178, 0.032), tone) : crop == 1 ? mix(float3(0.050, 0.112, 0.023), float3(0.066, 0.132, 0.026), tone)
             : crop == 2 ? mix(float3(0.080, 0.134, 0.034), float3(0.104, 0.148, 0.038), tone) : crop == 3 ? mix(float3(0.036, 0.086, 0.021), float3(0.048, 0.102, 0.024), tone)
             : crop == 4 ? mix(float3(0.128, 0.108, 0.072), float3(0.158, 0.142, 0.086), tone) : float3(0.070, 0.124, 0.034);
    // neighbours lie close in tone, and the tone drifts slowly along the valley: fresher here, riper there
    float3 mean = mix(float3(0.056, 0.120, 0.024), float3(0.096, 0.148, 0.034), saturate(wander * 1.7 - 0.35));
    c = mix(c, mean, crop == 4 ? 0.22 : 0.42);
    // each has a grain of its own: fine blades, rows, mown swathes, bushes, furrows
    float every = crop == 0 ? 1.7 : crop == 1 ? 2.6 : crop == 2 ? 9.0 : crop == 3 ? 3.6 : 2.2, row = abs(fract(f.across / every + 0.25 * (n2 - 0.5)) - 0.5) * 2.0;
    float grain = crop == 0 ? 0.90 + 0.10 * row + 0.16 * (n3 - 0.5) : crop == 1 ? 0.84 + 0.30 * row : crop == 2 ? 0.93 + 0.12 * sstep(0.35, 0.65, row) + 0.22 * (n2 - 0.5)
                : crop == 3 ? 0.70 + 0.56 * sstep(0.15, 0.75, row) * (0.7 + 0.6 * n3) : 0.86 + 0.26 * row;
    c *= mix(1.0, grain, sstep(0.9 * every, 0.35 * every, near)) * (0.80 + 0.40 * broad) * (0.93 + 0.14 * n3);
    c = mix(c, mean * 0.8, 0.5 * sstep(0.56, 0.70, vnoise(p / 15.0 + id * 31.0)) * step(float(crop), 3.5));       // (it came up unevenly)
    // verges between them, narrow here and wide there, some grown up into hedges
    float thick = 1.2 + 3.4 * vnoise(p / 34.0 + 5.0) * vnoise(p / 11.0) + (steep > 0.02 ? 0.8 : 0.0), hedge = sstep(0.56, 0.66, vnoise(p / 75.0 + 21.0));
    float3 bund = mix(float3(0.066, 0.112, 0.029) * (0.75 + 0.5 * n3), float3(0.026, 0.056, 0.017) * (0.7 + 0.7 * n2), hedge);
    flood = (crop == 5 ? 1.0 : 0.0) * sstep(thick + 0.8, thick + 2.0 + near, f.edge - 5.0 * vnoise(p / 13.0 + 9.0) - 2.0 * n3) * sstep(0.18, 0.26, vnoise(p / 24.0 + id * 40.0) + 0.20 * vnoise(p / 6.0));      // (young plants stand in it here and there)
    if (crop == 5) bund = mix(bund, float3(0.104, 0.112, 0.052), 0.5);
    col = mix(col, mix(bund, c, sstep(thick - 0.7 - near, thick + 1.3 + near, f.edge + 1.2 * (n3 - 0.5))), farm);
    flood *= farm;
    // lanes: two pale ruts
    float lane = f.lane;
    float3 dust = float3(0.172, 0.156, 0.112) * (0.85 + 0.3 * n3);
    float on = sstep(2.6 + near, 2.0 - near * 0.5, lane) * min(1.0, 2.4 / near);
    col = mix(col, float3(0.050, 0.090, 0.024), sstep(6.0 + near, 3.6, lane) * farm * 0.7);
    col = mix(col, dust, on * farm * 0.9); flood *= 1.0 - sstep(5.0, 3.0, lane);
  }
  // the village: gardens behind the houses, trodden earth before them, streets
  ValleyNear town = valley_town(p + 1.6 * (float2(n2, vnoise(p / 9.0 + 7.0)) - 0.5), T);
  if (town.home < 60.0 || town.way < 12.0) {
    float yard = sstep(26.0, 14.0, town.home + 14.0 * (n1 - 0.5));
    float2 b = p / float2(9.0, 7.0) + 0.6 * float2(n1, n2); float bed = hash2i(int2(floor(b)) + 400), rows = sstep(0.2, 0.5, abs(fract(b.y * 4.0) - 0.5) * 2.0);
    float3 green = mix(float3(0.066, 0.118, 0.026), float3(0.096, 0.146, 0.036), bed) * (0.75 + 0.45 * n3);
    green = mix(green, bed < 0.3 ? float3(0.100, 0.072, 0.045) : float3(0.050, 0.105, 0.022), sstep(0.55, 0.60, fract(bed * 7.7)) * (0.4 + 0.5 * rows));
    float3 earth = float3(0.190, 0.160, 0.115) * (0.80 + 0.4 * n3);
    green = mix(green, earth, 0.85 * sstep(6.5, 2.0, town.home + 3.0 * n2));
    col = mix(col, green, yard); flood *= 1.0 - yard;
    col = mix(col, float3(0.235, 0.212, 0.170) * (0.85 + 0.3 * n3), sstep(3.4 + px, 2.4 - 0.5 * px, town.way)); flood *= sstep(4.0, 7.0, town.way);
  }
  // the river's banks: grass right down to the water on the outside of its bends, gravel on the inside and in the wide places
  float w = L.water + 5.0 * (n2 - 0.5) + 2.0 * (n3 - 0.5), way = -p.y;
  float curve = valley_river(way + 90.0) + valley_river(way - 90.0) - 2.0 * valley_river(way), inside = sstep(-2.0, 7.0, curve * sign(L.off) * 1.0 + 5.0 * (vnoise(float2(way / 130.0, 4.0)) - 0.35));
  float bar = sstep(-4.0 - 26.0 * inside, 1.0 - 14.0 * inside, w) * (0.35 + 0.65 * inside);
  float3 gravel = mix(float3(0.215, 0.202, 0.178), float3(0.140, 0.132, 0.112), n1) * (0.80 + 0.4 * n3);
  col = mix(col, gravel, bar);
  col = mix(col, float3(0.060, 0.058, 0.046), sstep(-3.5, 0.0, w) * 0.65);                                // wet at the edge
  float a = 0.25 + 0.25 * sstep(-10.0, 0.0, L.water) + 0.5 * saturate(L.water / 26.0);
  return float4(saturate(col), max(a - 0.25 * flood * sstep(-12.0, -16.0, L.water), 0.0));
}
kernel void valley_floor_cs(texture2d<float> H [[texture(0)]], texture2d<float, access::write> F [[texture(1)]], constant ValleyTown& T [[buffer(0)]],
                            constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  at += from.xy; float2 size = float2(F.get_width(), F.get_height()); if (at.x >= F.get_width() || at.y >= F.get_height()) return;
  // far away one row of the picture is many metres deep: the mean of several points in it, or slanting fields would break up into steps
  float r = valley_nearest(-valley_floorPlace((float2(at) + 0.5) / size).y), deep = VALLEY_FALL_ / size.y * max(1.0, r * r / (VALLEY_CLOSE * VALLEY_CLOSE)); int n = clamp(int(ceil(deep / 2.2)), 1, 4); float4 c = 0.0;
  for (int i = 0; i < n; ++i) c += valley_floorAt(valley_floorPlace((float2(at) + float2(0.5, (float(i) + 0.5) / float(n))) / size), max(r * 0.00045, VALLEY_FWIDE / size.x), deep / float(n), H, T);
  c /= float(n); F.write(float4(sqrt(c.rgb), c.a), at);
}

// ------------------------------------------------------------------ patterns that repeat
inline float valley_pn(float2 p, int n, int s) {                   // noise that repeats after n
  float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0); int2 c = int2(i);
  int x0 = ((c.x % n) + n) % n, x1 = (x0 + 1) % n, y0 = ((c.y % n) + n) % n, y1 = (y0 + 1) % n;
  return mix(mix(hash2i(int2(x0, y0) + s), hash2i(int2(x1, y0) + s), u.x), mix(hash2i(int2(x0, y1) + s), hash2i(int2(x1, y1) + s), u.x), u.y);
}
inline float valley_pf(float2 p, int n, int oct, int s) {
  float v = 0.0, a = 0.5, t = 0.0;
  for (int i = 0; i < oct; ++i) { v += a * valley_pn(p * float(n), n, s + i * 37); t += a; a *= 0.5; n *= 2; }
  return v / t;
}
// heaps side by side, n across the tile: how high (0 the gap between them … 1), and which one
inline float2 valley_heaps(float2 p, int n, int s, float low) {
  float2 q = p * float(n); int2 c = int2(floor(q)); float2 best = 0.0;
  for (int j = -1; j <= 1; ++j) for (int i = -1; i <= 1; ++i) {
    int2 k = c + int2(i, j), w = ((k % n) + n) % n; float h = hash2i(w * 7 + s);
    float2 o = q - (float2(k) + 0.5 + 0.40 * (float2(hash2i(w + s), hash2i(w + s + 311)) * 2.0 - 1.0));
    float rad = 0.50 + 0.38 * h, e = 1.0 - dot(o, o) / (rad * rad), v = e > 0.0 ? sqrt(e) * mix(low, 1.0, h) : 0.0;
    if (v > best.x) best = float2(v, hash2i(w + s + 97));
  }
  return best;
}
inline float2 valley_pattern(int kind, float2 p) {                 // how high, and a tone
  if (kind == 0) {                                                 // the tops of a wood
    float2 w = p + 0.010 * (float2(valley_pn(p * 48.0, 48, 5), valley_pn(p * 48.0, 48, 9)) - 0.5);
    float2 c = valley_heaps(w, 22, 3, 0.45), l = valley_heaps(w, 88, 21, 0.5);
    return float2(c.x * (0.72 + 0.28 * l.x), c.y);
  }
  if (kind == 1) {                                                 // rock: across, and up the face
    float2 w = p + 0.09 * (float2(valley_pf(p, 3, 4, 5), valley_pf(p, 3, 4, 55)) - 0.5);
    float h = 0.0, a = 0.36; int n = 3;
    for (int i = 0; i < 6; ++i) {                                  // gullies between ribs, each finer set turned a little
      float r = 1.0 - abs(2.0 * valley_pn(float2(w.x * float(n * 2), w.y * float(n) + 0.35 * sin(w.x * 6.2831853 * float(i + 1))), n * 2, 41 + i * 7) - 1.0);
      h += a * r * r; w += 0.012 * (r - 0.5) / float(i + 1); a *= 0.66; n *= 2;
    }
    float beds = valley_pn(float2(w.x * 4.0, w.y * 44.0), 44, 71) * 0.6 + valley_pn(float2(w.x * 9.0, w.y * 91.0), 91, 73) * 0.4;
    float stain = valley_pf(float2(p.x * 1.0, p.y * 1.0) + 0.02 * float2(h, 0.0), 6, 4, 95) * 0.6 + valley_pn(float2(p.x * 40.0, p.y * 5.0), 40, 97) * 0.4;
    return float2(saturate(h * 0.86 + 0.20 * (beds - 0.5)), saturate(0.55 * stain + 0.45 * beds));
  }
  if (kind == 2) {                                                 // rough grass: tussocks, small bushes, tracks of cattle along the slope
    float2 b = valley_heaps(p, 30, 61, 0.2);
    float bush = b.y > 0.975 ? b.x : 0.0, t = valley_pf(p, 24, 5, 15), track = 1.0 - abs(2.0 * valley_pn(float2(p.x * 5.0, p.y * 34.0 + 1.5 * valley_pn(p * 8.0, 8, 3)), 34, 31) - 1.0);
    return float2(0.52 * t + 0.12 * track + 0.60 * bush, bush > 0.05 ? 0.0 : 0.30 + 0.70 * valley_pf(p, 9, 6, 45));
  }
  float2 l = valley_heaps(p, 12, 131, 0.35), m = valley_heaps(p, 31, 151, 0.4);                             // leaves in sprays
  return float2(0.62 * l.x + 0.38 * m.x, 0.5 * l.y + 0.5 * m.y);
}
// xy which way it is tilted, z how high, w its tone
kernel void valley_tile_cs(texture2d_array<float, access::write> T [[texture(0)]], constant uint3& from [[buffer(9)]], uint3 at [[thread_position_in_grid]]) {
  at += from; float n = float(T.get_width()); float2 p = (float2(at.xy) + 0.5) / n, e = float2(1.0 / n, 0.0);
  const float steep[4] = { 0.026, 0.040, 0.018, 0.036 };
  int k = int(at.z);
  float2 c = valley_pattern(k, p); float dx = valley_pattern(k, p + e.xy).x - valley_pattern(k, p - e.xy).x, dy = valley_pattern(k, p + e.yx).x - valley_pattern(k, p - e.yx).x;
  float3 N = normalize(float3(-dx, -dy, 2.0 / n / steep[k]));
  T.write(float4(N.xy * 0.5 + 0.5, saturate(c)), at.xy, at.z);
}
// slow noise in four sorts: r clouds, g patches, b mottling, a streaks
kernel void valley_noise_cs(texture2d<float, access::write> T [[texture(0)]], uint2 at [[thread_position_in_grid]]) {
  float2 p = (float2(at) + 0.5) / float(T.get_width());
  float c = valley_pf(p + 0.05 * float2(valley_pn(p * 6.0, 6, 3), valley_pn(p * 6.0, 6, 13)), 3, 6, 201), g = valley_pf(p, 6, 6, 301), b = valley_pf(p, 24, 4, 401);
  float s = valley_pn(float2(p.x * 64.0, p.y * 6.0) + 0.0, 64, 501) * 0.6 + valley_pn(float2(p.x * 128.0, p.y * 14.0), 128, 511) * 0.4;
  T.write(saturate(float4((c - 0.5) * 1.8 + 0.5, (g - 0.5) * 1.8 + 0.5, (b - 0.5) * 1.6 + 0.5, s)), at);
}

// ------------------------------------------------------------------ the light
kernel void valley_sun_cs(texture2d<float, access::read> H [[texture(0)]], texture2d<float, access::write> S [[texture(1)]], constant float4& L [[buffer(0)]],
                          constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  at += from.xy; if (at.x >= S.get_width() || at.y >= S.get_height()) return;
  float2 size = float2(H.get_width(), H.get_height());
  float2 uv = (float2(at) + 0.5) / float2(S.get_width(), S.get_height()), p = valley_place(uv);
  float3 P = float3(p.x, H.read(uint2(uv * size)).x + 3.0, p.y), D = normalize(L.xyz);
  float lit = 1.0, t = max(12.0, 0.006 * (length(p) - VALLEY_WAY));
  for (int i = 0; i < 56 && lit > 0.0; ++i) {
    float3 Q = P + D * t; if (Q.y > 4200.0) break;
    float g = H.read(uint2(clamp(valley_uv(Q.xz) * size, float2(0.0), size - 1.0))).x;
    lit = min(lit, saturate(0.5 + (Q.y - g) / (t * 0.030)));
    t *= 1.13; t += 4.0;
  }
  S.write(float4(lit), at);
}
// the sky's light for the land and the colour of the distance, once for the whole frame
kernel void valley_air_cs(device ValleyAir& O [[buffer(0)]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]],
                          constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], uint at [[thread_position_in_grid]]) {
  float night = V.sunCol.w, ev = V.sun.w, wet = max(V.weather.x, V.weather.y);
  float b = (float(at) / 64.0 * 2.0 - 1.0) * 3.14159265; float3 d = float3(sin(b), 0.02, -cos(b));
  float3 hz = clouds_dome(normalize(d), U, A, SV);
  float toSun = pow(saturate(0.5 + 0.5 * dot(normalize(d.xz), normalize(V.sun.xz + 1e-5))), 9.0), grey = dot(hz, float3(0.3, 0.6, 0.1));
  // the air: blue by day; at evening gold only toward the sun, slate blue and rose elsewhere (and never so bright that it hides the land)
  grey = grey / (1.0 + 1.5 * grey);
  toSun *= 0.25 + 0.75 * sstep(-0.10, 0.02, U.light.w);              // (once it has set the blue comes up the valley)
  float3 eve = grey * mix(float3(0.50, 0.60, 1.06), float3(1.62, 0.84, 0.36), toSun);
  float3 c = mix(mix(hz * float3(0.42, 0.62, 0.92), eve, sqrt(ev)), mix(hz, dot(hz, float3(0.3, 0.6, 0.1)) * float3(0.50, 0.86, 1.22), 0.8) * (2.1 + 1.1 * wet), sstep(0.0, 0.5, night));      // (the last red stays in the sky, the valley turns blue)
  c *= mix(float3(1.0), mix(float3(0.31, 0.42, 0.61), float3(0.55), ev), sstep(1300.0, 4000.0, V.eye.y) * (1.0 - night));      // (thin and deep blue from high up)
  O.haze[at] = float4(mix(c, dot(c, float3(0.3, 0.6, 0.1)) * float3(0.80, 0.90, 0.96), 0.80 * wet), 1.0);
  if (at == 0) {
    float3 s[5];
    s[0] = clouds_dome(float3(0.0, 1.0, 0.0), U, A, SV);
    s[1] = clouds_dome(normalize(float3(1.0, 0.35, 0.0)), U, A, SV); s[2] = clouds_dome(normalize(float3(-1.0, 0.35, 0.0)), U, A, SV);
    s[3] = clouds_dome(normalize(float3(0.0, 0.35, 1.0)), U, A, SV); s[4] = clouds_dome(normalize(float3(0.0, 0.35, -1.0)), U, A, SV);
    // in the evening the open sky fills the shade with blue, not with the horizon's orange
    for (int i = 0; i < 5; ++i) {
      s[i] = mix(s[i], float3(0.62, 0.82, 1.28) * max(dot(s[i], float3(0.3, 0.6, 0.1)), 0.13), 0.75 * max(ev, sstep(0.0, 0.4, night))) * (1.0 + 2.3 * ev) + float3(0.062, 0.120, 0.146) * night * (1.0 + 0.9 * wet);      // (at night enough blue-green to read the slopes by)
      s[i] = mix(s[i], dot(s[i], float3(0.3, 0.6, 0.1)) * float3(1.35, 1.42, 1.50), 0.7 * wet * (1.0 - night));
    }
    O.up = float4(s[0] * 0.75 + (s[1] + s[2] + s[3] + s[4]) * 0.10, 0.0); O.east = float4((s[1] - s[2]) * 0.20, 0.0); O.south = float4((s[3] - s[4]) * 0.20, 0.0);
  }
}
// the colour of the haze at the end of a view, by its bearing
inline float3 valley_haze(float3 d, constant ValleyAir& S) {
  float b = (atan2(d.x, -d.z) / 3.14159265 * 0.5 + 0.5) * 64.0; int i = int(b); return mix(S.haze[i & 63].rgb, S.haze[(i + 1) & 63].rgb, b - float(i));
}
// the sky as water sees it: grey while it rains or snows
inline float3 valley_above(float3 d, constant CloudsU& U, constant AtmosS& A, texture2d<float> SV, constant ValleyU& V, constant ValleyAir& S) {
  float shut = sstep(0.0, 0.4, max(V.weather.x, V.weather.y)); float3 c = shut < 1.0 ? clouds_dome(d, U, A, SV) : float3(0.0);
  return shut > 0.0 ? mix(c, valley_haze(d, S) * mix(1.15, 0.65, sstep(0.0, 0.35, d.y)), shut) : c;
}
// what the distance lays over p: its colour, and how much of it
inline float4 valley_air(float3 p, constant ValleyU& V, constant ValleyAir& S) {
  float3 v = p - V.eye.xyz, c = valley_haze(v, S); float dist = length(v);
  // (near us the evening's air is the blue of the shade it hangs in, not yet the gold behind it)
  c = mix(c, S.up.rgb * 0.55, V.sun.w * (1.0 - V.sunCol.w) * sstep(6500.0, 1500.0, dist));
  float thick = max(dist - 700.0, 0.0) / mix(mix(30000.0, 44000.0, V.sun.w), 15000.0, exp(-max(p.y - VALLEY_BASE, 0.0) / 700.0)) * mix(1.0, 0.80, V.sun.w) * (1.0 + 0.55 * V.weather.x + 0.9 * V.weather.y);
  return float4(c, max(1.0 - exp(-thick), sstep(24000.0, 36000.0, dist)));      // (nothing is left of it where our land ends)
}
inline float valley_cloudShade(float2 p, constant ValleyU& V, texture2d<float> noise) {
  float n = noise.sample(valleyN, p / 6000.0 + float2(V.eye.w * 0.0012, 0.3), level(0.0)).r;      // (patches of a kilometre or two: there is always sun somewhere)
  return 1.0 - 0.64 * sstep(0.56, 0.70, n) * (1.0 - max(V.sunCol.w, 0.6 * V.sun.w));
}
// the shadows of the balloon and of the whale, gliding over whatever lies below; softer the higher they are
inline float valley_overhead(float3 p, constant ValleyU& V) {
  float s = 1.0; float2 slant = V.sun.xz / max(V.sun.y, 0.08);
  if (V.balloon.w > 0.0) {
    float2 q = p.xz - (V.balloon.xz - slant * (V.balloon.y - p.y)); float2 a = normalize(slant + 1e-5); q = float2(dot(q, a) * max(V.sun.y, 0.08), dot(q, float2(-a.y, a.x)));
    // (the envelope, drawn in toward its mouth, and the basket below it)
    float low_ = 40.0 * length(V.sun.xz), x = clamp(q.x / low_, 0.0, 1.0), body = length(float2(q.x < 0.0 ? q.x : 0.0, q.y)) - 27.0 * (1.0 - 0.80 * x * x), end = q.x - 0.92 * low_, hung = max(abs(q.x - 1.16 * low_), abs(q.y)) - 5.0;
    s *= 1.0 - V.balloon.w * max(sstep(4.0, -4.0, max(body, end)), sstep(3.0, -2.0, hung));
  }
  if (V.whaleWay.w > 0.0) {
    float2 q = p.xz - (V.whale.xz - slant * (V.whale.y - p.y)), a = normalize(V.whaleWay.xz); float x = dot(q, a) / V.whale.w, y = abs(dot(q, float2(-a.y, a.x))) / V.whale.w;
    float half_ = 0.105 * sqrt(saturate(1.0 - pow((x - 0.12) / 0.38, 2.0))) + 0.030 * sstep(0.10, -0.10, x) * sstep(-0.52, -0.40, x) + 0.12 * sstep(0.05, 0.0, abs(x + 0.47)) + 0.17 * sstep(0.07, 0.0, abs(x - 0.10 + 0.35 * max(y - 0.09, 0.0)));
    s *= 1.0 - 0.72 * sstep(0.040, -0.040, y - half_) * step(abs(x), 0.6);
  }
  return s;
}
// how much of the sun reaches a place on the land
// (once the sun is down for the valley it still reaches the heights)
inline float valley_sunAt(float2 uv, float3 p, constant ValleyU& V, texture2d<float> was, texture2d<float> now, texture2d<float> noise) {
  return mix(1.0, 0.10 + 0.90 * sstep(500.0, 2300.0, p.y - VALLEY_BASE), V.day.x) * mix(was.sample(valleyS, uv, level(0.0)).x, now.sample(valleyS, uv, level(0.0)).x, V.grid.w) * valley_cloudShade(p.xz, V, noise) * (1.0 - mix(0.85, 0.60, V.sunCol.w) * max(V.weather.x, V.weather.y)) * valley_overhead(p, V);
}
inline float3 valley_dim(float3 alb, constant ValleyU& V) {        // by moonlight hardly any colour is left
  return mix(alb, dot(alb, float3(0.3, 0.6, 0.1)) * float3(0.72, 1.06, 1.16), 0.55 * V.sunCol.w);
}
// (a slope turned away from the sun looks at the sunlit side of the valley, which throws some of its light back; under rain
// and snow there is no sunlit side)
inline float3 valley_back(float3 N, constant ValleyU& V) { return float3(1.02, 1.0, 0.74) * (0.32 * saturate(-dot(N.xz, V.sun.xz)) * (1.0 - V.sunCol.w) * (1.0 - 0.9 * max(V.weather.x, V.weather.y))); }
inline float3 valley_lit(float3 alb, float3 N, float lit, float open, constant ValleyU& V, constant ValleyAir& S) {
  alb = valley_dim(alb, V);
  float3 sky = max(S.up.rgb + S.east.rgb * N.x + S.south.rgb * N.z, 0.0);
  return alb * (V.sunCol.rgb * (saturate(dot(N, V.sun.xyz)) * lit * (0.92 + 1.9 * V.sunCol.w) + (0.05 + valley_back(N, V)) * open * (1.0 - 0.85 * V.sun.w)) + sky * open * (0.55 + 0.45 * N.y));
}
// winter: white on the slopes, only a dusting on the valley's floor, so that the fields stay green
inline float valley_winter(float high, constant ValleyU& V) { return V.season.y * (0.20 + 0.80 * sstep(20.0, 1000.0, high)); }
// the snow on a crown: a dusting over all of it, thicker where it looks up
inline float3 valley_dusted(float3 leaf, float winter, float up) {
  leaf = mix(leaf, dot(leaf, float3(0.3, 0.6, 0.1)) * float3(0.98, 1.06, 0.90), saturate(0.9 * winter));
  return mix(leaf, float3(0.60, 0.65, 0.72), saturate(1.5 * winter) * mix(0.035, 0.74, up * up));
}
// leaves: id a number of the tree's own, stand what the wood around it is like (0 dark and blue-green … 1 light and yellow-green)
inline float3 valley_leaf(float id, float stand, constant ValleyU& V) {
  float3 c = mix(mix(float3(0.020, 0.047, 0.021), float3(0.034, 0.066, 0.018), id), mix(float3(0.046, 0.080, 0.018), float3(0.082, 0.108, 0.026), id * id), stand);
  float turned = sstep(fract(id * 7.3) * 0.9, fract(id * 7.3) * 0.9 + 0.12, V.season.x);
  c = mix(c, mix(float3(0.205, 0.070, 0.016), float3(0.215, 0.135, 0.020), fract(id * 13.1)), turned * 0.92);
  c = mix(c, V.bloom.rgb * 0.34, V.season.z * step(0.80, fract(id * 5.7)) * 0.85);
  return c;
}

// ------------------------------------------------------------------ drawing it
struct ValleyOut { float4 pos [[position]]; float3 p; float2 uv; float2 floorUV; float4 air; float far; };
vertex ValleyOut valley_vs(uint vid [[vertex_id]], constant ValleyU& U [[buffer(0)]], constant ValleyAir& S [[buffer(1)]], texture2d<float> H [[texture(0)]]) {
  uint cols = uint(U.grid.x) + 1; uint2 g = uint2(vid % cols, vid / cols);
  uint2 size = uint2(H.get_width(), H.get_height()), at = min(g * uint(U.grid.z), size - 1);
  ValleyOut o;
  o.uv = (float2(at) + 0.5) / float2(size);
  float2 p = valley_place(o.uv);
  o.p = float3(p.x, H.read(at).x, p.y);
  o.pos = U.viewProj * float4(o.p, 1.0);
  o.floorUV = valley_floorUV(p); o.far = valley_far(o.uv.y);
  o.air = valley_air(o.p, U, S);
  return o;
}

// the rock's pattern, going over into the next coarser one with the distance
inline float4 valley_rock(texture2d_array<float> tiles, float2 q, float2 gx, float2 gy, float k) {
  float4 r = k < 1.0 ? tiles.sample(valleyT, q, 1, gradient2d(gx, gy)) : float4(0.0);
  return k > 0.0 ? mix(r, tiles.sample(valleyT, q * 0.5, 1, gradient2d(gx * 0.5, gy * 0.5)), k) : r;
}
// moonlight on water: no narrow path, for the moon stands to the side of most of it, but a shine broken by the waves, more of it the
// nearer one looks to where the moon stands. sparkle: how the waves lean here (0 … 1)
inline float3 valley_moonlight(float3 d, float sparkle, float lit, constant CloudsU& U, constant ValleyU& V) {
  float side = acos(clamp(dot(normalize(d.xz), normalize(U.light.xz + 1e-5)), -1.0, 1.0)), near = exp(-side * side / 0.24);
  float full = saturate(V.sunCol.b / 0.42 - 0.60);                 // (a thin moon only just shows in it)
  return V.sunCol.rgb * V.sunCol.w * full * near * mix(0.45, 1.0, lit) * (1.0 - 0.85 * max(V.weather.x, V.weather.y)) * (0.09 + 0.52 * sstep(0.62 - 0.10 * near, 0.92 - 0.10 * near, sparkle));
}
// the land as something mirrored in water sees it
inline float3 valley_glimpse(float3 q, texture2d<float> cover, texture2d<float> facing, texture2d<float> was, texture2d<float> now, texture2d<float> noise, constant ValleyU& V, constant ValleyAir& S) {
  float2 uv = valley_uv(q.xz); float4 a = cover.sample(valleyS, uv, level(1.0)), f = facing.sample(valleyS, uv, level(1.0));
  float3 N; N.xz = f.xy * 2.0 - 1.0; N.y = sqrt(saturate(1.0 - dot(N.xz, N.xz))); float high = q.y - VALLEY_BASE;
  float3 alb = mix(mix(float3(0.075, 0.125, 0.030), float3(0.030, 0.056, 0.018), f.w), float3(0.150, 0.135, 0.120), a.x);
  alb = mix(alb, float3(0.62, 0.67, 0.74), sstep(2050.0, 2700.0, high) * sstep(0.62, 0.40, 1.0 - N.y));
  float3 c = valley_lit(alb, N, valley_sunAt(uv, q, V, was, now, noise), f.z, V, S);
  float4 air = valley_air(q, V, S); c = mix(c, air.rgb, air.a);
  return c / (1.0 + 0.9 * dot(c, float3(0.3, 0.6, 0.1)));          // (water gives back less of what is bright than of what is dark, to the eye)
}

// what a still water at p sees along r: the slope that stands there, or the sky over it (with a soft edge between them)
inline float3 valley_mirror(float3 p, float3 r, float3 sky, int steps, texture2d<float> H, texture2d<float> cover, texture2d<float> facing, texture2d<float> was, texture2d<float> now, texture2d<float> noise, constant ValleyU& V, constant ValleyAir& S) {
  float s = 18.0, clear = 1.0, grow = steps > 30 ? 1.17 : 1.46; float3 q = p; float2 size = float2(H.get_width(), H.get_height());
  for (int i = 0; i < steps; ++i) {
    float3 k = p + r * s; if (k.y > 4000.0 || s > 34000.0) break;
    float over = (k.y - H.read(uint2(clamp(valley_uv(k.xz), 0.0, 0.9999) * size)).x) / s;
    if (over < clear) { clear = over; q = k; }
    if (over < -0.006) break;
    s = s * grow + 6.0;
  }
  float behind = sstep(0.026, -0.010, clear);
  return behind > 0.0 ? mix(sky, valley_glimpse(q, cover, facing, was, now, noise, V, S), behind) : sky;
}

fragment float4 valley_fs(ValleyOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]],
                          constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                          texture2d<float> cover [[texture(0)]], texture2d<float> facing [[texture(1)]], texture2d<float> was [[texture(2)]], texture2d<float> now [[texture(3)]],
                          texture2d<float> ground [[texture(4)]], texture2d<float> noise [[texture(5)]], texture2d_array<float> tiles [[texture(6)]], texture2d<float> H [[texture(7)]],
                          constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  float2 p = in.p.xz, px = dfdx(p), py = dfdy(p); float t = V.eye.w;
  // a gust from the pointer or a window: grass and crops show their paler side, and the lake roughens under it
  float puff = 0.0; if (D.info.z > 0.5) { float4 at = V.viewProj * float4(in.p, 1.0); puff = sstep(0.01, 0.22, length(stir_wind(desk_uv(at.xy / at.w, D), flow))); }
  float4 a = cover.sample(valleyS, in.uv), f = facing.sample(valleyS, in.uv);
  float3 N; N.xz = f.xy * 2.0 - 1.0; N.y = sqrt(saturate(1.0 - dot(N.xz, N.xz)));
  float high = in.p.y - VALLEY_BASE, steep = 1.0 - N.y, open = f.z;
  float3 view = in.p - V.eye.xyz; float dist = length(view); float3 d = view / dist;
  float lit = valley_sunAt(in.uv, in.p, V, was, now, noise);
  float4 slow = noise.sample(valleyN, p / 5200.0);                  // stands of trees, dry and fresh pasture

  // grass, finer near us and coarser far away, so that it is as crisp everywhere
  float off = length(view.xz), zoom = max(log2(off / 1500.0), 0.0), z0 = floor(zoom), z1 = sstep(0.35, 0.95, zoom - z0), s0 = exp2(-z0) / 150.0;
  float4 gr = z1 < 1.0 ? tiles.sample(valleyT, p * s0, 2, gradient2d(px * s0, py * s0)) : float4(0.0);
  if (z1 > 0.0) gr = mix(gr, tiles.sample(valleyT, p * s0 * 0.5, 2, gradient2d(px * s0 * 0.5, py * s0 * 0.5)), z1);
  float dry = saturate(a.z + 0.7 * (slow.g - 0.5) + 0.35 * V.season.w - 0.20 * V.bloom.w);
  float4 mid = noise.sample(valleyN, p / 760.0 + 0.3);
  float3 alb = mix(mix(float3(0.044, 0.102, 0.017), float3(0.088, 0.148, 0.026), saturate(0.5 * slow.b + 0.8 * mid.g - 0.15)), float3(0.150, 0.155, 0.044), sstep(0.30, 1.0, dry + 0.35 * (mid.b - 0.5)));
  alb = mix(float3(0.026, 0.054, 0.016), alb * (0.55 + 0.80 * gr.w) * (0.80 + 0.40 * gr.z), sstep(0.0, 0.30, gr.w));
  float3 n = N; float2 tilt = (gr.xy * 2.0 - 1.0) * 0.55;

  // tea on the gentle slopes: rows along the contour, paths between the plots
  if (a.y > 0.02) {
    float every = 3.1, w = (valley_ground(p, H) - VALLEY_BASE) / every + 0.35 * slow.b, near = fwidth(high) / every;      // (the ground's own height: along the mesh's triangles the rows would be jagged)
    float4 clump = noise.sample(valleyN, p / 210.0 + 0.4); w += 1.1 * (mid.g - 0.5) + 0.35 * (clump.b - 0.5);            // (the rows drift apart and together, and break where bushes are missing)
    float row = mix(0.5, 0.5 + 0.5 * cos(w * 6.2831853), sstep(0.30, 0.62, 0.55 * mid.b + 0.45 * clump.g)), plot = noise.sample(valleyN, p / 900.0).g, path = sstep(0.030, 0.012, abs(plot - 0.5));
    float3 bush = mix(float3(0.038, 0.100, 0.018), float3(0.062, 0.140, 0.022), slow.g) * mix(0.76, 0.48 + 0.56 * row, sstep(0.62, 0.22, near)) * (0.85 + 0.30 * gr.z);
    bush = mix(bush, float3(0.120, 0.105, 0.060), 0.55 * path);
    float tea = sstep(0.35, 0.65, a.y);
    alb = mix(alb, bush, tea); tilt *= 1.0 - 0.5 * tea;
  }
  // the floor of the valley
  float water = a.w * 2.0 - 1.0, flood = 0.0;                      // water: above 0 in it
  float2 fu = in.floorUV; float onFloor = sstep(0.0, 0.03, min(min(fu.x, 1.0 - fu.x), min(fu.y * 0.6 + 0.004, 1.0 - fu.y))) * sstep(150.0, 118.0, high) ;
  if (onFloor > 0.0) {
    float4 g = ground.sample(valleyF, fu);
    float flat = sstep(0.16, 0.09, steep);
    alb = mix(alb, g.rgb * g.rgb, onFloor * flat);
    float4 swell = noise.sample(valleyN, p / 330.0 + 0.7), fine = noise.sample(valleyN, p / 88.0);                 // (no field is quite level)
    tilt = mix(tilt, (float2(swell.b, swell.g) - 0.5) * 0.42 + (float2(fine.g, fine.b) - 0.5) * 0.22 + 0.3 * tilt, onFloor * flat);
    flood = saturate(1.0 - g.a * 4.0) * onFloor * flat; tilt *= 1.0 - flood;
    water = mix(water, (g.a - 0.5) * 2.0, onFloor);
  }
  // woods seen from above; near us real trees stand on their dark floor (82_valley_trees)
  float wood = f.w;
  if (wood > 0.02) {
    const float ks = 1.0 / 256.0;
    float4 c = tiles.sample(valleyT, p * ks, 0, gradient2d(px * ks, py * ks));
    float side = sstep(0.05, 0.14, steep);                        // (on a slope the crowns stand one above the other)
    if (side > 0.0 && off > 3900.0) {
      float k = ks * 0.8, yx = dfdx(in.p.y), yy = dfdy(in.p.y); float2 q; float2 gx, gy;
      if (abs(N.x) > abs(N.z)) { q = float2(p.y, -in.p.y * 1.2); gx = float2(px.y, -yx); gy = float2(py.y, -yy); } else { q = float2(p.x, -in.p.y * 1.2); gx = float2(px.x, -yx); gy = float2(py.x, -yy); }
      c = mix(c, tiles.sample(valleyT, q * k, 0, gradient2d(gx * k, gy * k)), side);
    }
    float trees = sstep(4700.0, 4000.0, off);                  // (real ones stand here: only their floor is painted, in no crown's shape)
    float on = sstep(0.42, 0.58, wood + 0.45 * (c.z - 0.45) * (1.0 - trees) - 0.10 * trees);
    float3 leaf = valley_leaf(c.w, sstep(0.30, 0.70, slow.r), V) * mix(0.30 + 1.05 * c.z, 0.45, trees);
    if (V.season.y > 0.01) leaf = valley_dusted(leaf, valley_winter(high, V), mix(0.45, 0.85, sstep(0.20, 0.90, c.z)) * (1.0 - 0.8 * trees));
    alb = mix(alb, leaf, on); tilt = mix(tilt, (c.xy * 2.0 - 1.0) * (1.0 - trees), on); open *= 1.0 - on * mix(0.45 * (1.0 - c.z), 0.45, trees); lit *= 1.0 - 0.65 * on * trees;
  }
  if (puff > 0.0) alb *= 1.0 + puff * float3(0.62, 0.60, 0.72) * (sstep(0.40, 0.62, noise.sample(valleyN, float2(p.x / 620.0 - t * 0.075, p.y / 260.0)).r) - 0.42);      // (in streaks that run with the wind, as much darker as paler: it must never look like a lamp)
  n = normalize(n + float3(tilt.x, 0.0, tilt.y));
  // rock where it is too steep: its pattern is laid on the upright planes, so it runs down the face and is never drawn out
  float rocky = a.x, face = 0.42;
  bool cold = high > 1500.0; float2 relief = 0.0; float across = sstep(0.42, 0.58, abs(N.x) / (abs(N.x) + abs(N.z) + 1e-4));
  if (rocky > 0.02 || cold) {
    float k0 = exp2(-z0) / 420.0; const float kb = 1.0 / 3100.0;
    float yx = dfdx(in.p.y), yy = dfdy(in.p.y); float4 r = 0.0, big = 0.0;
    if (across < 0.99) {
      float2 q = float2(p.x, -in.p.y), gx = float2(px.x, -yx), gy = float2(py.x, -yy);
      r += (1.0 - across) * valley_rock(tiles, q * k0, gx * k0, gy * k0, z1);
      big += (1.0 - across) * tiles.sample(valleyT, q * kb, 1, gradient2d(gx * kb, gy * kb));
    }
    if (across > 0.01) {
      float2 q = float2(p.y, -in.p.y), gx = float2(px.y, -yx), gy = float2(py.y, -yy);
      r += across * valley_rock(tiles, q * k0, gx * k0, gy * k0, z1);
      big += across * tiles.sample(valleyT, q * kb, 1, gradient2d(gx * kb, gy * kb));
    }
    float2 rt = (r.xy * 2.0 - 1.0) + 0.9 * (big.xy * 2.0 - 1.0); face = 0.6 * r.z + 0.4 * big.z; relief = rt;
    float on = sstep(0.36, 0.56, rocky + 0.70 * (face - 0.42));
    float3 stone = mix(float3(0.088, 0.082, 0.080), float3(0.245, 0.220, 0.190), 0.55 * r.w + 0.45 * big.w) * (0.35 + 1.35 * face);
    alb = mix(alb, stone, on); open *= mix(1.0, saturate(0.40 + 1.2 * face), on);
    n = normalize(mix(n, normalize(N + 1.1 * mix(float3(rt.x, -rt.y, 0.0), float3(0.0, -rt.y, rt.x), across)), on));
  }
  // snow where it can lie, lower down in winter
  float line = mix(2050.0, 420.0, V.season.y), winter = valley_winter(high, V);
  float snow = sstep(line, line + mix(650.0, 1000.0, V.season.y), high + 700.0 * (slow.b - 0.5) + 260.0 * (gr.z - 0.4)) * sstep(0.58, 0.44, steep + 0.75 * (face - 0.42));
  if (winter > 0.01 && wood < 0.95) {
    // lower down it gathers in the hollows and melts on what stands out; between, the grass is dull and only dusted
    float2 reach = float2(0.022 * in.far + 14.0, 0.0); float round = 0.0;
    for (int i = 0; i < 4; ++i) { float2 o = i < 2 ? reach : reach.yx; round += valley_ground(p + (i & 1 ? -o : o), H); }
    float hollow = clamp((round * 0.25 - in.p.y) / (0.045 * reach.x), -1.0, 1.0), lies = 1.25 * winter + 0.28 * hollow * sstep(40.0, 260.0, high) + 0.22 * (mid.b - 0.5) + 0.34 * (gr.z - 0.45);
    alb = mix(alb, dot(alb, float3(0.3, 0.6, 0.1)) * float3(1.10, 1.02, 0.78), saturate(1.6 * winter) * 0.75 * (1.0 - rocky)); alb = mix(alb, float3(0.42, 0.45, 0.49), 0.45 * winter * sstep(0.55, 0.25, steep));
    snow = max(snow, sstep(0.50, 0.16, steep) * sstep(0.45, 0.62, lies) * 0.86 * sstep(0.9, 0.3, wood));
  }
  alb = mix(alb, float3(0.64, 0.68, 0.75) * mix(1.0, 0.78, V.season.y), snow); n = normalize(mix(n, N + 0.55 * mix(float3(relief.x, -relief.y, 0.0), float3(0.0, -relief.y, relief.x), across), snow)); open = mix(open, max(open, f.z * 0.9), snow);
  alb *= 1.0 - 0.28 * V.weather.x * (1.0 - snow);                  // wet ground is darker

  float3 c = valley_lit(alb, n, lit, open, V, S);
  // flooded fields and wet ground hold the sky
  if (flood > 0.01) {
    float3 r = normalize(float3(d.x, abs(d.y) + 0.02, d.z)); float fr = 0.06 + 0.94 * pow(1.0 - r.y, 5.0); float4 ripple = noise.sample(valleyN, p / 46.0 + t * 0.004);
    float3 w = mix(float3(0.066, 0.072, 0.042), float3(0.050, 0.085, 0.030), slow.g) * (V.sunCol.rgb * lit * V.sun.y + S.up.rgb) 
      + valley_mirror(in.p, normalize(r + float3(0.0, 0.05 * (ripple.b - 0.5), 0.0)), valley_above(r, U, A, SV, V, S), 13, H, cover, facing, was, now, noise, V, S) * (0.10 + 0.72 * fr);
    if (V.sunCol.w > 0.01) w += 0.6 * valley_moonlight(d, 0.5 * ripple.b + 0.5 * ripple.g, lit, U, V);
    c = mix(c, w, flood * 0.88);
  }
  if (water > -0.02) {
    // the river runs, the lake lies still but for the patches the wind roughens
    float way = -p.y, slope = valley_river(way + 5.0) - valley_river(way - 5.0); float2 down = normalize(float2(-slope, 10.0));
    float lake = sstep(-10.0, 30.0, valley_lake(p)), gust = sstep(0.42, 0.72, noise.sample(valleyN, p / 2300.0 + float2(t * 0.0021, t * 0.0012)).g) * (0.35 + 0.65 * V.weather.w); gust = max(gust, 0.8 * puff);
    // (measured from the middle of the river, so that its bends do not squeeze the waves into stripes)
    float2 fl = float2((valley_river(way) - p.x) * down.y, p.y);
    float4 r1 = noise.sample(valleyN, mix(fl * float2(1.0 / 55.0, 1.0 / 90.0) - float2(0.0, t * 0.021), p / 210.0 + float2(t * 0.012, t * 0.007), lake));
    float4 r2 = noise.sample(valleyN, mix(fl * float2(1.0 / 23.0, 1.0 / 47.0) - float2(0.0, t * 0.034), p.yx / 130.0 - float2(t * 0.011, t * 0.015), lake));
    float rough = mix(0.045, 0.010 + 0.040 * gust, lake);
    float3 wn = normalize(float3((r1.b - 0.5) + (r2.g - 0.5), 1.0 / rough * 0.5, (r2.b - 0.5) + (r1.g - 0.5)));
    float3 r = reflect(d, wn); r.y = max(abs(r.y), 0.01);
    // what stands behind it is mirrored in it: along a calmer ray, as the eye sees the small waves together
    float3 rc = reflect(d, normalize(mix(wn, float3(0.0, 1.0, 0.0), 0.82))); rc.y = max(abs(rc.y), 0.01);
    float3 sky = valley_above(normalize(float3(r.x, r.y + rough * 0.9, r.z)), U, A, SV, V, S), m = valley_mirror(in.p, rc, sky, 40, H, cover, facing, was, now, noise, V, S);
    m = mix(m, sky, 0.60 * gust * lake);
    float fr = 0.02 + 0.98 * pow(1.0 - saturate(-dot(d, wn)), 5.0);
    float deep = saturate(water * mix(1.0, 1.6, lake));
    float3 light = V.sunCol.rgb * lit * max(V.sun.y, 0.0) + S.up.rgb;
    float3 body = mix(mix(float3(0.105, 0.108, 0.078), float3(0.036, 0.098, 0.074), sstep(0.0, 0.55, deep)), float3(0.010, 0.034, 0.034), max(lake, 0.6 * deep)) * light;
    float3 w = mix(body, m, min(fr * 1.1 + 0.02 + 0.05 * lake, 1.0));
    // the sun or the moon in it: a path of single glints, where the waves lean just so
    float3 hw = normalize(U.light.xyz - d); float lean = (1.0 - hw.y * hw.y) / (hw.y * hw.y), wave = mix(0.075 + 0.055 * V.sunCol.w, 0.050 + 0.060 * gust, lake);
    float path = exp(-lean / (2.0 * wave * wave)), glint = path * sstep(0.70 - 0.22 * path, 0.86 - 0.16 * path, 0.5 * r1.b + 0.5 * r2.b + 0.22 * (r1.a - 0.5));
    // (each gleam is broken up again by the ripples on the waves, or up close they would look like floes)
    float r3 = noise.sample(valleyN, mix(fl / float2(6.5, 13.0) - float2(0.0, t * 0.09), p / 30.0 + t * 0.02, lake)).b; glint *= mix(1.7 * sstep(0.46, 0.74, r3), 1.0, 0.7 * lake);
    w += V.sunCol.rgb * lit * glint * mix(1.6, 1.3, V.sunCol.w);
    if (V.sunCol.w > 0.01) w += valley_moonlight(d, 0.42 * r1.b + 0.40 * r2.b + 0.18 * r3 + 0.22 * (r1.a - 0.5), lit, U, V);
    // white where it is shallow and quick
    float quick = sstep(0.55, 0.75, noise.sample(valleyN, float2(way / 1900.0, 0.37)).g) * (1.0 - lake);
    float foam = sstep(0.60, 0.85, r1.a * 0.7 + r2.b * 0.5) * quick * sstep(0.0, 0.10, water) * 0.55;
    w = mix(w, float3(0.55, 0.60, 0.62) * light, foam);
    c = mix(c, w, sstep(-0.02, 0.03, water));
  }
  c = mix(c, in.air.rgb, in.air.a);
  return float4(c * U.eye.w, 1.0);
}

inline float valley_streaks(float3 d, constant ValleyU& V, texture2d<float> noise) {
  float amount = V.weather.z * sstep(0.04, 0.17, d.y);
  if (amount < 0.01) return 0.0;
  float2 q = d.xz / (d.y + 0.16), a = float2(dot(q, float2(0.89, 0.46)), dot(q, float2(-0.46, 0.89))) + float2(V.eye.w * 0.0011, 0.0);
  float2 bend = noise.sample(valleyN, a * 0.055 + 0.17).rg - 0.5; a.y += 0.75 * bend.x;
  float where = noise.sample(valleyN, a * float2(0.050, 0.095) + 0.61).g, comb = noise.sample(valleyN, a * float2(0.055, 0.46) + bend.y * 0.12).b, hair = noise.sample(valleyN, a * float2(0.17, 1.30)).g;
  return amount * 0.74 * sstep(0.38, 0.74, where + 0.30 * (comb - 0.5)) * sstep(0.25, 0.80, 0.68 * comb + 0.32 * hair);
}
fragment float4 valley_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant CloudsU& U [[buffer(2)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                              constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]], texture2d<float> noise [[texture(5)]], texture2d<float> VC [[texture(12)]], texture2d<float> milky [[texture(8)]], constant StarU& SU [[buffer(6)]]) {
  float3 d = clouds_ray(in.ndc, U);
  float night = U.lightCol.w, alt = C.sunCol.w, t = C.camPos.w;
  float3 c = clouds_dome(d, U, A, SV);
  // from high up the land ends in blue haze, and the rim of the earth stands out against a deepening sky
  float rim = -sqrt(max(V.eye.y - 1300.0, 0.0) * 3.1e-7), aloft = sstep(1300.0, 4000.0, V.eye.y);
  c *= mix(float3(1.0), mix(float3(0.155, 0.265, 0.48), float3(0.33), V.sun.w), aloft * sstep(0.42, 0.0, d.y) * (1.0 - night));
  c *= mix(float3(1.0), float3(0.42, 0.62, 0.88), sstep(0.02, 0.34, d.y) * (1.0 - night) * (1.0 - 0.75 * U.hor.w));
  c *= 1.0 - 0.10 * V.sun.w * sstep(0.34, 0.10, d.y);              // (a little calmer round the evening sun: a tall screen shows much of it)
  c += atmos_sun(d, A, C.viewport.w, 1.6) * (1.0 - night);
  c = mix(c, float3(0.0015, 0.002, 0.007), alt * sstep(-0.1, 0.25, d.y));
  float sa = clouds_starlight(d, night, alt);
  if (sa > 0.001) {
    float3 mw = star_milky(d, milky, SU) * SU.more.z * float3(0.70, 0.86, 1.12), e = star_turnBack(d, SU);
    float g = dot(mw, float3(3.2)), px = C.viewport.w;
    mw *= 0.35 + 0.9 * saturate(g);
    c += (mw + starField(e, 150.0, t * 0.6, 0.05 + 0.20 * g, 0.9, px) + starField(e, 320.0, t * 0.6, min(0.6, 0.9 * g), 0.42, px)) * sa;
  }
  if (night > 0.55) c += clouds_moon(d, C.p3.w, C.viewport.w, U) * sstep(0.55, 0.9, night) * (1.0 - alt);
  // from high up the air is palest just above the earth's rim
  c = mix(c, valley_haze(d, S) * 1.02, aloft * (1.0 - alt) * (1.0 - 0.5 * night) * exp(-max(d.y - rim, 0.0) * 9.0));
  // high streaks of ice cloud, combed by the wind, lit from below in the evening
  float streaks = valley_streaks(d, V, noise);
  if (streaks > 0.004) {
    float toward = saturate(dot(d, V.sun.xyz) * 0.5 + 0.5);
    float3 lit = V.sunCol.rgb * mix(float3(0.175, 0.185, 0.195), float3(0.150, 0.095, 0.086) * (0.62 + 0.62 * toward * toward), V.sun.w) * (1.0 - 0.80 * night) + S.up.rgb * 0.35;
    c = mix(c, lit, streaks * (1.0 - 0.22 * V.sun.w) * (1.0 - alt) * (1.0 - 0.70 * night));
  }
  // fair-weather clouds behind the peaks; rain and snow draw a grey ceiling over everything
  float4 k = mix(float4(0.0, 0.0, 0.0, 1.0), vc_read(VC, ndcToUV(in.ndc)), V.day.w * sstep(0.21, 0.11, d.y)); float shut = sstep(0.0, 0.4, max(V.weather.x, V.weather.y) * V.day.w), through = mix(k.a, mix(1.0, 0.08, sstep(0.01, 0.15, d.y)), shut); float3 low = valley_haze(d, S);
  // (its underside: long torn folds, close together toward the horizon)
  float2 under = d.xz / (max(d.y, 0.0) + 0.09); float ceiling = 0.6 * noise.sample(valleyN, under * float2(0.050, 0.085) + V.eye.w * 0.00022).b + 0.4 * noise.sample(valleyN, under * float2(0.13, 0.21) + V.eye.w * 0.00040).g;
  float3 sun = V.sunCol.rgb * mix(mix(float3(0.74, 0.79, 0.82), float3(0.118, 0.083, 0.067), V.sun.w), float3(0.24), night), cl = sun * k.r + S.up.rgb * float3(1.12, 1.20, 1.18) * k.g * (1.0 - 0.55 * night);
  cl = mix(cl / (1.0 + mix(1.5, 3.4, V.sun.w) * dot(cl, float3(0.3, 0.6, 0.1))) + low * k.b, low * mix(1.30, 0.62, sstep(0.03, 0.30, d.y)) * (1.0 - through) * (0.62 + 0.80 * ceiling), shut);
  float3 back = mix(c, low * mix(1.35, 0.90, sstep(0.0, 0.32, d.y)), shut);             // (a strip of light stays under it at the end of the valley)
  c = mix(back * through + cl, c, alt);
  c = mix(c, low * mix(1.0, 0.75, sstep(rim, rim - 0.25, d.y)), sstep(rim + 0.0012 + 0.016 * aloft, rim - 0.0012 - 0.010 * aloft, d.y));
  return float4(c, 1.0);
}

vertex StarOut valley_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]], constant CloudsU& CU [[buffer(4)]], constant ValleyU& V [[buffer(5)]], texture2d<float> VC [[texture(12)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U);
  float4 c = C.viewProj * float4(C.camPos.xyz + w * 100.0, 1.0);
  if (c.w < 1.0 || abs(c.x) > c.w * 1.05 || abs(c.y) > c.w * 1.05) return star_none();
  float night = CU.lightCol.w, see = clouds_starlight(w, night, C.sunCol.w) * VC.sample(valleyS, ndcToUV(c.xy / c.w), level(0.0)).a * (1.0 - 0.92 * sstep(0.9965, 0.9997, dot(w, CLOUDS_MOON)) * sstep(0.55, 0.9, night) * (1.0 - C.sunCol.w));
  see *= 1.0 - sstep(0.0, 0.4, max(V.weather.x, V.weather.y) * V.day.w);      // (no stars under the ceiling of rain or snow)
  return see < 0.002 ? star_none() : star_point(w, S[vid], see, C.camPos.w, C, U);
}
