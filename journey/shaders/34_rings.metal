// Inside the rings of a giant planet (Rings.swift): the light there, the planet behind it, the far rings, the sky.
// The rings lie in the plane y = 0; the planet's middle lies in it too, so the plane cuts the planet in half.

struct RingsU {
  float4 planet;     // xyz its middle, w its radius
  float4 globe;      // x how far it has turned, y how flat it is (height / width), z the shadow of the rings: its tilt, w how strong
  float4 sun;        // xyz toward the sun, w how much everything is dimmed as we leave
  float4 light;      // rgb sunlight, w how far the sun is behind the planet (0 … 1)
  float4 shine;      // rgb the planet's light on the ice, w how large a part of it is lit
  float4 fill;       // rgb light from the rest of the rings, w night
  float4 ring;       // x inner edge, y outer edge, z our own distance from the planet's middle, w how bright the planet is, with the eye as wide open as for the ice
  float4 wave;       // x height (m), y waves per metre (radians), z where they are now, w how far in from us the moon's gap begins (m)
  float4x4 toSun;    // world -> the sun's map of shadows
  float4 map;        // x size of one of its dots, y its depth (m), z its reach (m), w 0
  float4 side;       // xyz where the light comes from in the dark: the sunlit rings far out, w how dark it is
  float4 seat;       // xyz the mascot, w how much of it is there
  float4 pose;       // x cos, y sin of its turn, z its size, w how high the boulder has risen in the wave
  float4 feet[4], hips[4];
  float4 moon;       // the moon crossing the planet: xyz, w radius (0 none)
  float4 swell[3];   // what a dragged window sends through the ice: xy where from, z how long ago (s), w how strong (0 none)
};

constexpr sampler ringsCmp(filter::linear, address::clamp_to_edge, compare_func::less_equal);
constexpr sampler ringsLine(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler ringsMap(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge, max_anisotropy(4));
constexpr sampler ringsTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));

// how far a spot is from the planet's middle, less our own distance: exact enough for the fine lanes close by
inline float rings_off(float2 p, constant RingsU& U, float2 eye) {
  float2 q = p - eye, c = U.planet.xz - eye;
  float r = length(q - c);
  return (dot(q, q) - 2.0 * dot(q, c)) / (r + U.ring.z);
}
// the rings there: rgb their colour, a how closely packed (0…1)
inline float4 rings_lane(float off, float wide, constant RingsU& U, texture2d<float> P) {
  float span = U.ring.y - U.ring.x, x = (off + U.ring.z - U.ring.x) / span;
  float4 c = P.sample(ringsLine, float2(x, 0.5), level(log2(max(wide / span * float(P.get_width()), 1.0))));
  float aa = max(wide / span, 1e-4);
  c.a *= sstep(-aa, aa, x) * sstep(-aa, aa, 1.0 - x);
  return c;
}
// How much sunlight gets past the planet to a spot. Its edge is soft, and the last light through its air is red.
inline float3 rings_sunlight(float3 p, constant RingsU& U) {
  float3 q = p - U.planet.xyz, L = U.sun.xyz;
  q.y /= U.globe.y; L.y /= U.globe.y;
  float l2 = dot(L, L), s = dot(q, L) / l2;
  if (s > 0.0) return float3(1.0);
  float b = length(q - L * s) / U.planet.w;
  return pow(float3(sstep(0.990, 1.030, b)), float3(0.75, 1.0, 1.35));
}
// the ripples that the small moon in the gap raises: how high, and which way they slope (away from the planet)
inline float2 rings_wave(float off, constant RingsU& U) {
  float d = off + U.wave.w, env = d < 0.0 ? 0.0 : (1.0 - exp(-d * 0.6)) * exp(-d * 0.035);
  float a = U.wave.y * off - U.wave.z;
  return float2(sin(a), cos(a) * U.wave.y) * (U.wave.x * env);
}
// the swells a dragged window has sent out: how high, and which way they slope
inline float3 rings_swells(float2 p, constant RingsU& U) {
  float3 s = float3(0.0);
  for (int i = 0; i < 3; i++) {
    float4 w = U.swell[i];
    if (w.w <= 0.0 || w.z > 12.0) continue;
    float2 d = p - w.xy;
    float l = length(d), x = l - 1.5 * w.z, k = 0.10 * w.w * sstep(0.0, 0.5, w.z) * exp(-w.z * 0.30) * exp(-x * x * 0.8);
    s += float3(k * cos(x * 2.6), d / max(l, 0.1) * (-k * (2.6 * sin(x * 2.6) + 1.6 * x * cos(x * 2.6))));
  }
  return s;
}
// The light of a round stone seen from the side it shows us: full with the sun behind us, a crescent against it.
inline float rings_phase(float cosA) {
  float a = acos(clamp(cosA, -1.0, 1.0));
  return (sin(a) + (M_PI_F - a) * cos(a)) / M_PI_F;
}

// ------------------------------------------------------------------ the planet's clouds, painted once
struct RingsPaint { float4 seed; float4 belt[4]; float4 storm[6]; float4 look; };      // storm: xyz where, w its size (below 0: turns the other way)

inline float rings_jet(float s, constant RingsPaint& B) {      // the winds along the belts, over the sine of the latitude
  return sin(s * 17.0 + B.seed.x) * 0.55 + sin(s * 31.0 + B.seed.y) * 0.35 + 0.9 * exp(-s * s * 60.0);
}
// vnoise3 (x) and which way it rises (yzw)
inline float4 rings_slope(float3 p) {
  float3 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
  int3 c = int3(i);
  float a = hash3i(c, 1u), b = hash3i(c + int3(1, 0, 0), 1u), d = hash3i(c + int3(0, 1, 0), 1u), e = hash3i(c + int3(1, 1, 0), 1u);
  float g = hash3i(c + int3(0, 0, 1), 1u), h = hash3i(c + int3(1, 0, 1), 1u), k = hash3i(c + int3(0, 1, 1), 1u), l = hash3i(c + int3(1, 1, 1), 1u);
  float x0 = mix(a, b, u.x), x1 = mix(d, e, u.x), x2 = mix(g, h, u.x), x3 = mix(k, l, u.x), y0 = mix(x0, x1, u.y), y1 = mix(x2, x3, u.y);
  return float4(mix(y0, y1, u.z), du * float3(mix(mix(b - a, e - d, u.y), mix(h - g, l - k, u.y), u.z), mix(x1 - x0, x3 - x2, u.z), y1 - y0));
}
// which way the pressure rises: the wind goes round its highs and lows
inline float3 rings_rise(float3 p, float3 o) {
  const float3 a = float3(5.0, 17.0, 5.0), b = float3(13.0, 36.0, 13.0), c = float3(34.0, 80.0, 34.0);
  return rings_slope(p * a + o).yzw * a + 0.36 * rings_slope(p * b + o * 1.7).yzw * b + 0.045 * rings_slope(p * c + o * 2.3).yzw * c;
}
// the belts over the sine of the latitude: x broad, y fine, z where they are grey
inline float3 rings_belts(float s, constant float4* belts) {
  float x = clamp((s + 1.02) / 2.04, 0.0, 1.0) * 4094.0;
  int i = int(x);
  return mix(belts[i].xyz, belts[i + 1].xyz, x - float(i));
}
fragment float4 rings_planet_bake_fs(FSOut in [[stage_in]], constant RingsPaint& B [[buffer(0)]], constant float4* belts [[buffer(1)]]) {
  float2 uv = ndcToUV(in.ndc);
  float lon = uv.x * 2.0 * M_PI_F, lat = mix(1.5608, -1.30, uv.y);
  float3 p = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)), start = p;
  float3 o = B.seed.xyz * 7.0;
  // follow the cloud back along the wind that brought it here
  const int N = 44;
  // (what is seen is the cloud of many hours, one above the other: the belts are gathered along the way, which keeps their edges soft)
  // each step is gathered at four spots between its ends, or the edges would show the steps as beads
  float eye = 0.0, sum = 0.0;
  float3 belt = 0.0;
  for (int i = 0; i < N; i++) {
    float3 east = normalize(cross(float3(0.0, 1.0, 0.0), p) + 1e-5);
    float calm = mix(0.35, 1.0, sstep(-0.3, 0.6, sin(p.y * 24.0 + B.seed.z)));
    float3 v = cross(p, rings_rise(p, o)) * 0.00105 * calm * B.look.x + east * rings_jet(p.y, B) * 0.0030;
    for (int k = 0; k < 6; k++) {
      float w = abs(B.storm[k].w);
      if (w < 1e-4) continue;
      float3 d = p - B.storm[k].xyz;
      d.y *= 1.8;
      float r2 = dot(d, d) / (w * w);
      if (r2 < 9.0) {
        v += cross(p, d) * (0.21 * sign(B.storm[k].w)) * exp(-r2);
        v -= east * rings_jet(p.y, B) * 0.0030 * exp(-r2 * 0.7);
        if (i == 0) eye = max(eye, exp(-r2 * 1.6));
      }
    }
    float3 next = normalize(p - v);
    float waver = 0.006 * (vnoise3(p * float3(7.0, 12.0, 7.0) + o) - 0.5);
    for (int k = 0; k < 4; k++) {
      float far = (float(k) + 0.5) * 0.25, w = sstep(0.05, 0.6, (float(i) + far) / float(N));
      belt += w * rings_belts(mix(p.y, next.y, far) + waver, belts);
      sum += w;
    }
    p = next;
  }
  // the belts, taken from where the cloud came from
  float s = p.y + 0.010 * (fbm3(p * float3(4.0, 9.0, 4.0) + o, 3) - 0.5);
  belt /= sum;
  float silk = 0.75 * fbm3(p * float3(7.0, 110.0, 7.0) + o, 3) + 0.25 * fbm3(p * float3(16.0, 330.0, 16.0) + o, 2), wisp = fbm3(p * float3(20.0, 70.0, 20.0) + o * 2.0, 3);
  float k = saturate(belt.x * 0.58 + (belt.y - 0.5) * 0.50 + (silk - 0.5) * 0.80 + (wisp - 0.5) * 0.26 + 0.22);
  float3 c = mix(B.belt[0].rgb, B.belt[1].rgb, sstep(-0.10, 0.52, k));
  c = mix(c, B.belt[2].rgb, sstep(0.36, 1.0, k));
  float polar = sstep(0.62, 0.95, abs(start.y) + 0.05 * (silk - 0.5));
  c = mix(c, B.belt[3].rgb * (0.82 + 0.36 * k), polar * 0.85);
  float grey = belt.z * (1.0 - polar);
  c = mix(c, B.belt[3].rgb * (0.80 + 0.40 * k), grey * 0.55);
  c *= 0.86 + 0.28 * wisp + 0.16 * (silk - 0.5);
  // the storms: paler, with a darker collar
  c = mix(c, B.belt[2].rgb * (0.92 + 0.30 * wisp), sstep(0.30, 0.80, eye) * 0.62);
  c *= 1.0 - 0.20 * sstep(0.05, 0.22, eye) * (1.0 - sstep(0.24, 0.42, eye));
  return float4(c, saturate(0.5 + (wisp - 0.5) * 1.3 + (k - 0.5) * 0.35));
}

// ------------------------------------------------------------------ behind everything: stars, planet, rings
struct RingsHit { float t, edge; float3 n; };      // how far to the planet (< 0: past it), how far past its edge the ray goes (in its radii), and where on it
inline RingsHit rings_globe(float3 ro, float3 rd, constant RingsU& U) {
  RingsHit h;
  float3 q = (ro - U.planet.xyz) / U.planet.w, d = rd;
  q.y /= U.globe.y; d.y /= U.globe.y;
  float k = length(d); d /= k;
  float b = dot(q, d), c = dot(q, q) - b * b;
  h.edge = sqrt(max(c, 0.0)) - 1.0;
  float s = 1.0 - c;
  h.t = b < 0.0 && s > 0.0 ? (-b - sqrt(s)) * U.planet.w / k : (b < 0.0 ? 0.0 : -1.0);
  h.n = normalize(q + d * (b < 0.0 ? -b - sqrt(max(s, 0.0)) : 0.0));
  return h;
}
// What the globe looks like where a ray meets it.
inline float3 rings_planet(RingsHit h, float3 d, float px, constant RingsU& U, texture2d<float> clouds, texture2d<float> lanes) {
  float3 L = U.sun.xyz, n = h.n;
  float3 N = normalize(float3(n.x, n.y / U.globe.y, n.z));
  float mu = saturate(-dot(N, d)), m0 = dot(N, L);
  // its clouds (the map's seam falls where nobody sees it: the step across it is taken out)
  float lon = atan2(n.z, n.x) / (2.0 * M_PI_F) + U.globe.x, lat = asin(clamp(n.y, -1.0, 1.0));
  float2 uv = float2(fract(lon), (1.5608 - lat) / 2.8608);
  float foot = px / U.planet.w / max(mu, 0.06);
  float4 c = clouds.sample(ringsMap, uv, gradient2d(float2(px / U.planet.w / (2.0 * M_PI_F) / max(cos(lat), 0.15), 0.0), float2(0.0, foot / 2.8608)));
  // high thin haze lies over the belts, on some more than on others: it takes the hardness out of their edges and lets them lie at different depths
  float haze = 0.50 + 0.32 * vnoise(float2(n.y * 9.0 + 3.0, 2.5));
  float3 soft = 0.5 * (clouds.sample(ringsMap, uv, level(2.0)).rgb + clouds.sample(ringsMap, uv, level(3.4)).rgb);
  c.rgb = mix(c.rgb, soft * 0.97 + 0.012, haze);
  // day, dusk and night: the light goes slowly, red at the last
  float relief = (c.a - 0.5) * 0.10 * (1.0 - sstep(0.1, 0.6, m0));
  float3 day = float3(sstep(-0.11, 0.62, m0 + relief), sstep(-0.085, 0.66, m0 + relief), sstep(-0.06, 0.72, m0 + relief));
  day = mix(day, day * day, 0.35) * (0.62 + 0.38 * saturate(m0));
  float3 col = c.rgb * day * pow(float3(max(mu, 0.02)), float3(0.20, 0.32, 0.46));
  // the shadow of the rings
  float3 S = normalize(float3(L.x, 0.0, L.z)) * cos(U.globe.z) - float3(0.0, sin(U.globe.z), 0.0);
  float3 at = n * float3(1.0, U.globe.y, 1.0) * U.planet.w;
  if (at.y > 0.0) {
    float3 on = at + S * (at.y / sin(U.globe.z));
    float r = length(on.xz), w = px / max(mu, 0.25) / tan(U.globe.z) + 0.25;
    if (r < U.ring.y + 4.0) { float k = rings_lane(r - U.ring.z, w, U, lanes).a; col *= 1.0 - U.globe.w * k * k * sstep(0.0, 0.03, n.y); }
  }
  // a moon's round shadow on the clouds
  if (U.moon.w > 0.0) {
    float3 q = at + U.planet.xyz - U.moon.xyz;
    float s = dot(q, L), b = length(q - L * s) / U.moon.w;
    if (s < 0.0) col *= 1.0 - 0.93 * (1.0 - sstep(0.80, 1.12, b));
  }
  col *= U.light.rgb * U.ring.w;
  // the night side: a little light from the rings, most of it near them
  col += c.rgb * U.fill.rgb * 1.1 * (0.30 + 0.70 * exp(-abs(n.y) * 2.6)) * (0.30 + 0.70 * mu);
  // the air above the clouds: it brightens toward the edge where the sun is on it
  float air = pow(1.0 - mu, 2.6), lit = sstep(-0.22, 0.45, m0);
  col = mix(col, float3(0.200, 0.215, 0.225) * U.light.rgb * U.ring.w * lit, air * 0.72);
  return col;
}
// The air past the edge, and the thin bright line round the night side when the sun is behind it.
inline float3 rings_rim(float edge, float3 n, float3 d, constant RingsU& U) {
  float3 L = U.sun.xyz;
  float m0 = dot(n, L), past = max(edge, 0.0), inside = max(-edge, 0.0);
  float3 col = float3(0.085, 0.095, 0.110) * sstep(-0.20, 0.45, m0) * exp(-past / 0.0090) * (edge > 0.0 ? 1.0 : 0.0);
  // light bent and scattered through the air toward us: strongest close to where the sun stands
  float near = saturate(dot(d, L)), k = sstep(0.55, 0.97, near);
  if (k > 0.0) {
    float thin = exp(-past / 0.0026) * exp(-inside / 0.0046);
    float w = 0.10 + 0.90 * pow(near, 14.0);
    col += thin * w * k * mix(float3(1.05, 0.46, 0.17), float3(1.0, 0.80, 0.58), sstep(-0.0015, 0.0035, edge)) * (0.35 + 0.65 * U.light.w) * 1.15;
  }
  return col;
}

// Fine dust between the stones: it veils what is far off, and lights up toward the sun.
inline float3 rings_dust(float3 col, float3 p, float3 d, float dist, constant RingsU& U) {
  float c = saturate(dot(d, U.sun.xyz)), k = (1.0 - exp(-dist * 0.007)) * exp(-abs(p.y) * 0.9) * (0.16 + 0.38 * pow(c, 4.0));
  if (k < 0.004) return col;
  float3 sun = U.light.rgb * rings_sunlight(p, U);
  return mix(col, sun * (float3(0.080, 0.076, 0.072) + float3(0.36, 0.29, 0.22) * pow(c, 5.0)) + U.shine.rgb * 0.22 + U.fill.rgb * 0.30, k);
}

// The sheet of fine ice dust between the stones and, far out, the rings as lines and tones. `off`: from our own lane, `wide`: how much of the
// lanes one pixel covers.
inline float rings_streak(float2 u, float2 ux, float2 uy, texture2d<float> T) {
  return T.sample(ringsTile, u, gradient2d(ux, uy)).b * 0.55 + T.sample(ringsTile, u * float2(3.1, 3.7) + 0.4, gradient2d(ux * 3.1, uy * 3.7)).b * 0.45;
}
struct RingsSheet { float3 col; float cover; };
inline RingsSheet rings_sheet(float3 p, float3 d, float dist, float px, float3 eye, constant RingsU& U, texture2d<float> lanes, texture2d<float> gravel, depth2d<float> M) {
  RingsSheet f;
  float2 c = U.planet.xz - eye.xz, q = p.xz - eye.xz, way = normalize(q - c);
  float off = rings_off(p.xz, U, eye.xz), wide = dist * px * mix(1.0, 1.0 / max(-d.y, 0.002), abs(dot(way, normalize(d.xz))));
  float4 lane = rings_lane(off, wide, U, lanes);
  // along a lane the dust thickens and thins in long soft streaks
  float along = atan2(way.x * -c.y + way.y * c.x, dot(way, -c)) * U.ring.z;
  // (raked by all that has passed through it: low ridges that catch the light)
  float2 u = float2(along * 0.011, off * 0.060), ux = float2(px * dist * 0.011 * 3.0, 0.0), uy = float2(0.0, wide * 0.060);
  float streak = rings_streak(u, ux, uy, gravel), near = sstep(45.0, 8.0, dist), step = max(wide, 0.035);
  float2 w = rings_wave(off, U);
  if (near > 0.0) w.y += (rings_streak(u + float2(0.0, step * 0.060), ux, uy, gravel) - streak) / step * 0.10 * near;
  lane.a = saturate(lane.a + (streak - 0.5) * 0.9 * lane.a);
  float3 L = U.sun.xyz, swell = rings_swells(p.xz, U), N = normalize(float3(-w.y * way.x - swell.y, 1.0, -w.y * way.y - swell.z));
  float3 sun = rings_sunlight(p, U) * U.light.rgb;
  if (dist < 40.0 && U.map.z > 0.0) {                    // the stones throw their shadows on it
    float4 s = U.toSun * float4(p, 1.0);
    float m = max(abs(s.x), abs(s.y));
    if (m < 0.99) {
      float2 v = float2(s.x * 0.5 + 0.5, 0.5 - s.y * 0.5);
      float lit = 0.0, e = U.map.x * 1.5, low = mix(2.4, 1.0, sstep(0.10, 0.45, U.sun.y));      // (the lower the sun, the longer a dot of the map: finer steps along it)
      for (int y = -2; y <= 2; y++) for (int x = -1; x <= 1; x++) lit += M.sample_compare(ringsCmp, v + float2(float(x) * 1.2, float(y) * 0.75 * low) * e, s.z) * (y == -2 || y == 2 ? 0.5 : 1.0);
      lit /= 12.0;
      sun *= mix(1.0, lit, sstep(0.99, 0.88, m));
    }
  }
  // A sheet of dust seen at a slant is brighter than one seen from above, and it glows when the sun shines through it from the other side.
  float m0 = max(dot(N, L), 0.0), mu = max(-d.y, 0.004), ph = rings_phase(dot(-d, L));
  float back = pow(saturate(dot(d, L)), 5.0);
  float g = gravel.sample(ringsTile, p.xz * 1.3).r, fine = mix(1.0, 0.82 + 0.36 * g, exp(-dist * 0.05));
  f.col = lane.rgb * (sun * (m0 / (m0 + mu) * (0.30 + 0.70 * ph) * mix(1.00, 1.26, near) + back * 0.55 * (1.0 - 0.5 * lane.a)) + U.shine.rgb * 0.60 + U.fill.rgb * float3(1.35, 1.75, 1.95)) * fine * mix(0.26, 1.10, lane.a);
  f.col = rings_dust(f.col, p, d, dist, U);
  f.cover = 1.0 - pow(1.0 - min(lane.a, 0.99) * 0.92, 0.7 + 0.30 / max(mu, 0.05));
  return f;
}

fragment float4 rings_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant RingsU& U [[buffer(2)]], constant StarU& S [[buffer(3)]],
                             texture2d<float> clouds [[texture(0)]], texture2d<float> lanes [[texture(1)]], texture2d<float> milky [[texture(2)]], texture2d<float> gravel [[texture(3)]], depth2d<float> shades [[texture(4)]]) {
  float3 d = viewRay(in.ndc, C), ro = C.camPos.xyz;
  float px = C.viewport.w;
  float3 col = float3(0.0);
  RingsHit h = rings_globe(ro, d, U);
  float t = d.y < -1e-5 ? -ro.y / d.y : 1e9;
  RingsSheet f; f.cover = 0.0; f.col = float3(0.0);
  float shows = 1.0;
  if (t < 900.0) {
    f = rings_sheet(ro + d * t, d, t, px, ro, U, lanes, gravel, shades);
    if (h.t > 0.0 && h.t < t) f.cover = 0.0;            // the far side of the rings goes behind the planet
    shows = 1.0 - f.cover;
  }
  if (shows > 0.002) {
    float dist = length(U.planet.xyz - ro), aa = px * dist / U.planet.w;
    float disc = h.t >= 0.0 ? sstep(aa, -aa, h.edge) : 0.0;
    if (disc < 1.0) {
      if (S.look.x > 0.01) col += star_milky(d, milky, S) * (1.0 - exp(-max(h.edge, 0.0) / 0.01) * step(0.0, h.t));
      if (C.p3.x >= 0.0) col += space_comet(d, C.p3.x, U.sun.xyz, px);
      // the sun itself: small out here
      float s = acos(clamp(dot(d, U.sun.xyz), -1.0, 1.0));
      col += float3(1.0, 0.94, 0.84) * 7.0 * sstep(0.0048 + px, 0.0048 - px, s) * (1.0 - disc);
    }
    if (disc > 0.0) col = mix(col, rings_planet(h, d, px * max(h.t, 1.0), U, clouds, lanes), disc);
    if (h.t >= 0.0 && h.edge < 0.05) col += rings_rim(h.edge, h.n, d, U);
    if (U.moon.w > 0.0) {
      float3 q = ro - U.moon.xyz;
      float b = dot(q, d), e = sqrt(max(dot(q, q) - b * b, 0.0)) / U.moon.w, a = px * -b / U.moon.w;
      if (b < 0.0 && e < 1.0 + a && !(h.t > 0.0 && h.t < -b)) {
        float3 n = normalize(q + d * (-b - sqrt(max(1.0 - e * e, 0.0)) * U.moon.w)), g = n * 5.0;
        float rough = fbm3(g, 4), m = saturate(dot(normalize(n + 0.35 * (float3(fbm3(g + 3.0, 4), fbm3(g + 9.0, 4), fbm3(g + 14.0, 4)) - 0.5)), U.sun.xyz));
        col = mix(col, (float3(0.40, 0.37, 0.33) * (0.7 + 0.6 * rough)) * (U.light.rgb * m + U.fill.rgb * 0.3 + U.shine.rgb * 0.4), sstep(1.0 + a, 1.0 - a, e));
      }
    }
  }
  col = col * shows + f.col * f.cover;
  return float4(col * U.sun.w, 1.0);
}

// The real stars: behind the planet, its air and the rings.
vertex StarOut rings_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]],
                             constant RingsU& R [[buffer(3)]], texture2d<float> lanes [[texture(0)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U), ro = C.camPos.xyz;
  RingsHit h = rings_globe(ro, w, R);
  float see = h.t >= 0.0 ? sstep(0.0, 0.03, h.edge) : 1.0;
  if (w.y < 0.0) {
    float3 p = ro + w * (ro.y / max(-w.y, 1e-4));
    see *= pow(1.0 - rings_lane(rings_off(p.xz, R, ro.xz), 2.0, R, lanes).a, 4.0);
  }
  return star_point(w, S[vid], see * R.sun.w, C.camPos.w, C, U);
}
