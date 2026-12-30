// The Forgotten Field. First what everything in it shares (the car's shaders, 87_field_car.metal, use these too): the light, the car's
// shadow, the mist and the surroundings as a shiny surface sees them. All light is linear; ordinary surfaces end up between 0.03 and 0.4.
struct FieldU {
  float4x4 shadow; float4 sun, sunCol, up, down, air, wind;
  float4 moon;    // xyz toward tonight's moon, w its light in the sky 0…1
  float4 lamp;    // x how bright the car's one open lamp burns 0…1, yzw where it is
  float4 hours;   // x how dark the night sky is 0…1, y how much of a dawn it is 0…1, z a trip looks up into a clear sky 0…1, w how yellow the season is 0…1
  float4 seat;    // xyz where the mascot sits, w whether it does 0…1
  float4 glow;    // xz toward where the sun is below the horizon, w how much of its afterglow is in the sky 0…1
  float4 calm;    // x how strong the veils of mist are (little of them left by ten o'clock), y how far the mascot has sat down, z how steadily the car's lamp burns (it flickers, its lid does not) 0…1
  float4 car;     // xy where the car stands (x, z), zw the cosine and sine of the way it is turned
  float4 gust;    // x how far a gust has come along the wind (m), y how strong it is (0: a pause), z its speed (m/s), w how much still counts of what a stroke has laid over (0: nothing)
  float4 beam;    // a gap in the clouds lets the sun through on a patch of the field: xy how far its pattern has drifted, z how bright (0: none)
};

/// How much sun reaches a point near the car, 0…1 (soft edge of a few centimetres).
inline float field_sunlit(float3 w, constant FieldU& F, depth2d<float> shade) {
  constexpr sampler s(filter::linear, address::clamp_to_edge, compare_func::less_equal);
  float4 p = F.shadow * float4(w, 1.0); float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
  if (any(uv < 0.004) || any(uv > 0.996)) return 1.0;
  float sum = 0.0;
  for (int i = 0; i < 4; i++) { float2 o = float2(i & 1, i >> 1) - 0.5; sum += shade.sample_compare(s, uv + o * 1.6 / 2048.0, p.z - 0.0012, level(0)); }
  return sum * 0.25;
}
/// How much of the sky's light is left beside the car (1 all of it): under a grey sky it casts no shadow, but it darkens what grows close to it.
inline float field_beside(float3 w, constant FieldU& F) {
  float2 g = w.xz - F.car.xy, q = abs(float2(g.x * F.car.z - g.y * F.car.w, g.x * F.car.w + g.y * F.car.z));
  float d = max(length(max(q - float2(1.72, 0.55), 0.0)) - 0.36, 0.0);
  return 1.0 - 0.78 * exp(-d * 2.9) * sstep(0.75, 0.05, w.y);
}
/// The sky toward d without its clouds: the day's from the atmosphere, the night's own deep blue, the glow round the moon, a grey lid when it rains.
inline float3 field_sky(float3 d, constant FieldU& F, constant AtmosS& A, texture2d<float> SV) {
  float3 u = normalize(float3(d.x, max(d.y, 0.012), d.z));
  float3 c = atmos_sky(u, A, SV);
  // round a low sun the haze is gold, never white
  float l = dot(c, float3(0.30, 0.50, 0.20)), over = max(l - 0.30, 0.0);
  c *= mix(float3(1.0), float3(1.08, 0.98, 0.76), saturate(over * 1.6)) * (0.30 + over / (1.0 + 2.6 * over)) / max(l, 0.30);
  c += mix(float3(0.0340, 0.0520, 0.0740), float3(0.0085, 0.0150, 0.0340), sstep(0.0, 0.42, u.y)) * F.hours.x;
  if (F.glow.w > 0.001) {
    // after the sun is gone (and before it comes): orange over the spot, rose along the horizon, clear blue above
    float to = saturate(dot(normalize(u.xz), F.glow.xz) * 0.5 + 0.5), low = exp(-u.y * 7.0); to *= to;
    c += (mix(float3(0.120, 0.082, 0.112), float3(0.560, 0.255, 0.105), to * to * to) * low + float3(0.040, 0.062, 0.120) * (1.0 - low)) * F.glow.w;
  }
  if (F.moon.w > 0.001) {
    float m = saturate(dot(u, F.moon.xyz)), m4 = m * m * m * m;
    c += (float3(0.016, 0.021, 0.030) * m4 * m4 + float3(0.050, 0.062, 0.082) * pow(m, 220.0)) * F.moon.w;
  }
  float grey = F.sunCol.w;
  float3 lid = dot(c, float3(0.30, 0.50, 0.20)) * float3(0.935, 0.990, 0.950) * mix(1.58, 1.24, sstep(0.0, 0.35, u.y)) + F.up.rgb * mix(float3(0.34, 0.37, 0.38), float3(0.17, 0.20, 0.22), F.sun.w) * (1.0 - sstep(0.03, 0.22, F.sun.y) * (1.0 - F.sun.w));     // (without the sun the lid is a dim blue-grey)
  return mix(c, lid, grey * 0.94);
}
/// The mist between the eye and a point: it lies on the rice and thins out upwards.
inline float field_mist(float3 w, constant Cam& C, constant FieldU& F) {
  float r = distance(w, C.camPos.xyz);
  r = r * r / (r + 130.0);                 // (none of it between us and what stands close by: there the dark stays dark)
  float thin = exp(-r * F.air.x * (0.0026 + 0.0080 * exp(-max(w.y, 0.0) / F.air.y)));
  return 1.0 - thin * (1.0 - 0.17 * sstep(28.0, 110.0, distance(w, C.camPos.xyz)));          // (over the far carpet the green pales)
}
inline float3 field_mistCol(float3 d, constant FieldU& F, constant AtmosS& A, texture2d<float> SV) { return field_sky(float3(d.x, 0.07, d.z), F, A, SV) * 0.54 + F.up.rgb * float3(0.16, 0.20, 0.19); }
inline float3 field_air(float3 col, float3 w, constant Cam& C, constant FieldU& F, constant AtmosS& A, texture2d<float> SV) {
  return mix(col, field_mistCol(normalize(w - C.camPos.xyz), F, A, SV), field_mist(w, C, F));
}
/// What a mirror facing along r would show here: the sky, the line of trees, the green ground. rough 0…1 blurs it.
inline float3 field_around(float3 r, float rough, constant FieldU& F, constant AtmosS& A, texture2d<float> SV) {
  float3 sky = field_sky(normalize(float3(r.x, max(r.y, 0.03), r.z)), F, A, SV), trees = sky * float3(0.16, 0.20, 0.13), ground = F.down.rgb * 1.3;
  float b = 0.02 + 0.35 * rough;
  return mix(ground, mix(trees, sky, sstep(0.07 - b, 0.07 + b, r.y)), sstep(-b, b, r.y + 0.02));
}

/// The gust at a spot of the field, 0…1: a front that is steep where it arrives, runs out in a few softer waves and leaves the green still behind it. `late`: how
/// many seconds later it answers there. V: the tile of vapour, which makes the front crooked and here stronger, there weaker.
inline float field_gust(float2 p, float late, constant FieldU& F, texture2d<float> V) {
  if (F.gust.y <= 0.0) return 0.0;
  constexpr sampler tile(filter::linear, address::repeat);
  float2 n = V.sample(tile, p * 0.0145, level(1.0)).zw;
  float d = F.gust.x - late * F.gust.z - dot(p, F.wind.xy) + (n.x - 0.5) * 34.0;
  return sstep(-2.6, 2.4, d) * exp(-max(d, 0.0) / 16.0) * (0.64 + 0.36 * cos(max(d - 2.4, 0.0) * 0.52)) * mix(0.30, 1.15, sstep(0.25, 0.75, n.y)) * F.gust.y;
}
/// How the green lies over at a point from a stroke: to the right, away from us (-1…1).
inline float2 field_lying(float3 w, constant Cam& C, constant Desk& D, float much, texture2d<float> track) {
  float4 at = C.viewProj * float4(w, 1.0);
  if (at.w <= 0.1) return float2(0.0);
  float4 l = track.sample(stirZero, desk_uv(at.xy / at.w, D), level(0));
  return l.xy * much * (1.0 - 0.75 * l.z * sin(l.w * 7.0));               // (whipped, it springs back and forth a few times)
}
/// How the green shines at a spot where the wind or a hand has laid it over: paler, for one sees the backs of the leaves and the sky lies on them.
/// lay: how far it lies to the right and away from us.
inline float3 field_sheen(float3 col, float3 base, float gust, float2 lay, constant FieldU& F) {
  float away = clamp(lay.y, -1.0, 1.0) * 0.75 + abs(lay.x) * 0.30;                  // (stroked toward us one looks into the dark between the leaves)
  return col * (1.0 + 0.58 * gust + 0.58 * away) + (base * 0.55 + float3(0.028, 0.038, 0.029)) * F.up.rgb * max(gust + 0.8 * away, 0.0);
}

/// The green in its light: by a low sun and by the moon it keeps little of its colour (never lime, never painted).
inline float3 field_muted(float3 col, constant FieldU& F) {
  float l = dot(col, float3(0.30, 0.50, 0.20));
  return mix(col, l * float3(0.86, 1.01, 1.06), 0.80 * F.sun.w);
}
/// The sun on leaves: when it stands low its light is warm and takes the green out of them.
inline float3 field_gilt(float3 col, constant FieldU& F) {
  float l = dot(col, float3(0.30, 0.50, 0.20));
  return mix(col, l * float3(0.94, 1.05, 0.80), mix(0.40, 0.80, sstep(0.42, 0.08, F.sun.y)) * (1.0 - F.sun.w)) * mix(1.0, 0.66, sstep(0.0, 0.25, F.sun.y) * (1.0 - F.sun.w));
}
/// What comes from the bright side of the sky while the sun is below the horizon, on something that faces n.
inline float3 field_low(float3 n, constant FieldU& F) { return float3(0.620, 0.330, 0.180) * F.glow.w * saturate(dot(n, normalize(float3(F.glow.x, 0.35, F.glow.z))) * 0.8 + 0.2); }
/// The car's old lamp: which way it looks (to where the nose points, a little down), how strong it is at a point (a weak beam, a faint light all round), and what it throws on something that faces n.
inline float3 field_lampWay(constant FieldU& F) { return normalize(float3(-F.car.z, -0.13, F.car.w)); }
inline float field_lampAt(float3 p, constant FieldU& F) {
  float3 q = p - F.lamp.yzw; float d2 = dot(q, q) + 0.01;
  return F.lamp.x * F.calm.z * (0.09 + 1.6 * sstep(0.74, 0.985, dot(q, field_lampWay(F)) / sqrt(d2))) / (d2 + 0.12);
}
inline float3 field_lamp(float3 w, float3 n, constant FieldU& F) {
  if (F.lamp.x <= 0.0) return float3(0.0);
  return float3(1.0, 0.68, 0.29) * 0.95 * field_lampAt(w, F) * (0.35 + 0.65 * saturate(dot(n, normalize(F.lamp.yzw - w + 1e-4))));
}
/// The patch of sun that wanders over the field, 0…1 (never so near that it blinds). V: the tile of vapour.
inline float3 field_beam(float2 p, constant Cam& C, constant FieldU& F, texture2d<float> V) {
  if (F.beam.z <= 0.0) return float3(0.0);
  constexpr sampler tile(filter::linear, address::repeat);
  return float3(0.88, 0.80, 0.54) * F.beam.z * sstep(0.52, 0.70, V.sample(tile, p * 0.0042 + F.beam.xy, level(2.0)).x) * sstep(9.0, 26.0, distance(p, C.camPos.xz));
}

/// Veils of rain that walk along the edge of the wood: how much one still sees through them. b: the bearing, y: how high.
inline float field_veil(float b, float y, float t, constant FieldU& F, texture2d<float> V) {
  float rain = sstep(0.50, 0.95, F.up.w) * (1.0 - step(0.5, F.down.w)); if (rain <= 0.0) return 1.0;
  constexpr sampler tile(filter::linear, address::repeat);
  float n = V.sample(tile, float2(b * 0.55 - t * 0.0042 + y * 0.0030, 0.37 + y * 0.0040), level(3.0)).x * 0.75 + V.sample(tile, float2(b * 1.3 - t * 0.0070 + y * 0.0060, 0.81 + y * 0.0060), level(3.0)).x * 0.25;
  return 1.0 - 0.46 * rain * sstep(0.38, 0.80, n);
}

// ---- the sky and what stands furthest off in it
/// A tile of soft noise painted once: x billows, y the same finer, z slow swells, w wisps. Everything vaporous reads it.
inline float field_tileNoise(float2 p, int period, uint salt) {
  float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  int2 a = int2(i), b = a + 1; a = ((a % period) + period) % period; b = ((b % period) + period) % period;
  return mix(mix(hash3i(int3(a.x, a.y, 0), salt), hash3i(int3(b.x, a.y, 0), salt), u.x), mix(hash3i(int3(a.x, b.y, 0), salt), hash3i(int3(b.x, b.y, 0), salt), u.x), u.y);
}
inline float field_tileFbm(float2 uv, int period, int oct, uint salt) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { s += a * field_tileNoise(uv * float(period), period, salt + uint(i) * 7u); n += a; a *= 0.52; period *= 2; }
  return s / n;
}
kernel void field_vapour_cs(texture2d<float, access::write> T [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(T.get_width(), T.get_height());
  float2 bend = float2(field_tileFbm(uv, 4, 3, 90u), field_tileFbm(uv, 4, 3, 130u)) - 0.5;
  float a = field_tileFbm(uv + bend * 0.10, 4, 6, 11u), b = field_tileFbm(uv + bend * 0.06, 9, 5, 37u);
  float c = field_tileFbm(uv, 2, 3, 61u), w = field_tileFbm(float2(uv.x + bend.x * 0.22, uv.y + bend.y * 0.05), 5, 6, 77u);
  T.write(saturate((float4(a, b, c, w) - 0.5) * 1.7 + 0.5), id);
}
/// A tile of rice as one sees it across a field: blade before blade, only their upper parts showing. x how much light each spot gets, y the blade's own number.
kernel void field_grain_cs(texture2d<float, access::write> T [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  const int rows = 40, many = 76; const float tall = 0.42;
  float2 p = (float2(id) + 0.5) / float2(T.get_width(), T.get_height()); p.y = 1.0 - p.y;
  float2 o = float2(0.06, 0.5);
  int first = int(floor((p.y - tall) * float(rows))) + 1;
  bool done = false;
  for (int k = 0; k <= int(tall * float(rows)) && !done; k++) {
    int row = first + k, j = ((row % rows) + rows) % rows; float up = p.y - float(row) / float(rows);
    float at = p.x * float(many); int c = int(floor(at));
    for (int i = c - 2; i <= c + 2 && !done; i++) {
      int q = ((i % many) + many) % many;
      float a = hash3i(int3(q, j, 0), 5u), b = hash3i(int3(q, j, 1), 5u), e = hash3i(int3(q, j, 2), 5u), t = up / (tall * (0.62 + 0.38 * b));
      if (t < 0.0 || t > 1.0) continue;
      float x = at - (float(i) + a + (e - 0.5) * 2.4 * t * t), half_ = 0.40 * pow(1.0 - t * t, 0.7);
      if (abs(x) > half_) continue;
      o = float2(mix(0.10, 0.86, pow(t, 1.3)) * (0.78 + 0.44 * e) * (0.88 + 0.24 * x / half_), a); done = true;
    }
  }
  T.write(float4(o, 0.0, 1.0), id);
}
constexpr sampler fieldGrain(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
constexpr sampler fieldTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));

/// Clouds: a high thin layer seen from below, brighter toward the sun. x how much covers the sky, y how bright.
inline float2 field_clouds(float3 d, float t, constant FieldU& F, constant AtmosS& A, texture2d<float> V) {
  float2 p = d.xz / (d.y + 0.16) * 0.17 + float2(t * 0.00022, t * 0.00007), toward = normalize(A.sun.xz + 1e-4) * 0.012;
  float4 a = V.sample(fieldTile, p), b = V.sample(fieldTile, p * 2.3 + 0.37 - float2(t * 0.0001, 0.0));
  float n = a.x * 0.58 + b.w * 0.30 + a.z * 0.22, m = V.sample(fieldTile, p + toward).x;
  float open = mix(0.56, 0.36, F.sunCol.w);
  float k = sstep(open, open + 0.30, n) * sstep(0.02, 0.16, d.y);
  return float2(k, saturate(0.55 + (a.x - m) * 2.6 + (1.0 - k) * 0.35));
}

struct FieldMoonS { float4 look; };       // x its phase (0 new, 0.5 full), y how much of its disc is there
constant float FIELD_MOON_R = 0.0125;
fragment float4 field_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                             constant StarU& SU [[buffer(6)]], constant FieldMoonS& M [[buffer(7)]], texture2d<float> band [[texture(6)]], texture2d<float> V [[texture(7)]], texture2d<float> hills [[texture(8)]]) {
  float4 p = C.invViewProj * float4(in.ndc, 1.0, 1.0); float3 d = normalize(p.xyz / p.w - C.camPos.xyz);
  float3 col = field_sky(d, F, A, SV);
  float up = max(d.y, 0.0), t = C.camPos.w;
  // a closed lid of cloud has soft folds, and is lightest low down where one sees far under it
  float grey = F.sunCol.w;
  if (grey > 0.02) {
    float2 q = d.xz / (up + 0.12) * float2(0.085, 0.13) + float2(t * 0.00030, t * 0.00008);
    float fold = V.sample(fieldTile, q).x * 0.55 + V.sample(fieldTile, q * 2.3 + 0.31).w * 0.30 + V.sample(fieldTile, q * 0.45 + 0.7).z * 0.30;
    col *= mix(1.0, 0.74 + 0.50 * sstep(0.32, 0.80, fold), grey * sstep(0.0, 0.05, up) * (1.0 - 0.8 * F.hours.z));
  }
  float2 cl = d.y > 0.02 && grey < 0.86 ? field_clouds(float3(d.x, up, d.z), t, F, A, V) : float2(0.0);
  cl.x *= 0.80 * (1.0 - 0.75 * F.hours.z) * (1.0 - sstep(0.35, 0.85, grey));          // (none to be seen through a closed lid)
  float open = 1.0 - cl.x;
  // the stars' own band of light, then the moon in tonight's phase
  if (F.hours.x > 0.01) col += star_milky(d, band, SU) * F.hours.x * open * sstep(0.03, 0.22, d.y);
  if (F.moon.w > 0.001 && dot(d, F.moon.xyz) > 0.9995) {
    float3 r3 = normalize(cross(F.moon.xyz, float3(0.0, 1.0, 0.0))), u3 = cross(r3, F.moon.xyz);
    float2 q = float2(dot(d, r3), dot(d, u3)) / FIELD_MOON_R; float r = length(q), px = max(C.viewport.w, length(fwidth(d)) * 0.7) / FIELD_MOON_R, a = M.look.x * 2.0 * M_PI_F;
    if (r < 1.0 + px) {
      float3 n = float3(q, sqrt(saturate(1.0 - r * r)));
      float seas = sstep(0.42, 0.66, fbmN(q * 1.7 + 4.0, 4)), sun = sstep(-0.04, 0.22, dot(n, float3(sin(a), 0.0, -cos(a))));
      col += float3(0.86, 0.82, 0.70) * (1.0 - 0.42 * seas) * (0.72 + 0.28 * n.z) * sun * sstep(1.0 + px, 1.0 - px, r) * M.look.y * (0.25 + 0.75 * open);
    }
  }
  // the sun: a soft disc in the haze when it stands low
  float3 S = A.sun.xyz; float low = sstep(0.42, 0.10, S.y) * sstep(-0.035, 0.01, S.y) * (1.0 - F.sunCol.w);
  if (low > 0.0) {
    float ang = acos(clamp(dot(d, S), -1.0, 1.0)); float3 sc = atmos_grade(A.sunT.rgb, A);
    col += sc * low * (0.22 * sstep(0.0165, 0.0135, ang) + 0.030 * exp(-ang * 22.0) + 0.010 * exp(-ang * 6.0)) * (0.35 + 0.65 * open);
  }
  // clouds take the light of the sky round them, and the sun's on their near edges
  if (cl.x > 0.002) {
    float mu = saturate(dot(d, S) * 0.5 + 0.5);
    float3 lid = field_sky(float3(d.x, 0.10, d.z), F, A, SV);
    float3 lit = lid * 1.05 + atmos_grade(A.sunT.rgb, A) * (0.012 + 0.030 * mu * mu * mu) * sstep(-0.08, 0.10, S.y), dim = lid * 0.62 + field_sky(float3(d.x, 0.7, d.z), F, A, SV) * 0.25;
    col = mix(col, mix(dim, lit, cl.y), cl.x);
  }
  // the hills: wooded, each nearer one darker, the mist lying at their feet
  constexpr sampler line(filter::linear, address::clamp_to_edge);
  float az = atan2(d.x, -d.z), px = max(fwidth(d.y), 1e-5);
  if (d.y < 0.14) {
    float3 h = hills.sample(line, float2(az / 1.95 * 0.5 + 0.5, 0.5)).xyz, mist = field_mistCol(d, F, A, SV), wood = F.up.rgb * float3(0.085, 0.130, 0.135);
    for (int i = 0; i < 3; i++) {
      float tree = V.sample(fieldTile, float2(az * (3.0 + 2.0 * i), d.y * (7.0 + 4.0 * i) + 0.3 * i)).y - 0.5;
      float a = (0.50 + 0.17 * i) * sstep(-0.10, 0.85, d.y / h[i] + tree * 0.35) * (1.0 - 0.45 * F.calm.x);
      col = mix(col, mix(mist, wood * (1.0 + 0.9 * tree), a), sstep(h[i] + px, h[i] - px, d.y));
    }
  }
  return float4(col, 1.0);
}

/// The dark, tight shade where the mascot sits: a small sheet laid on the car's skin.
struct FieldSeatV { float4 at, stand; };          // at.w the shade when it sits there, stand.x when it stands
struct FieldSeatO { float4 pos [[position]]; float dark; };
vertex FieldSeatO field_seat_vs(uint i [[vertex_id]], const device FieldSeatV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]]) {
  FieldSeatO o; o.pos = C.viewProj * float4(V[i].at.xyz, 1.0); o.pos.z -= 0.00004 * o.pos.w; o.dark = mix(V[i].stand.x, V[i].at.w, F.calm.y) * F.seat.w; return o;
}
fragment float4 field_seat_fs(FieldSeatO in [[stage_in]]) { return float4(0.0, 0.0, 0.0, saturate(in.dark)); }
