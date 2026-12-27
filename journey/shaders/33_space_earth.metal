// Deep Space, home from orbit (SpaceEarth.swift): India and the seas around it from 420 km up.
// The Earth is a sphere of radius 1. "Map axes": x east, y north, z up at the middle of the map (13 N, 77.5 E).
// The maps are painted once, the weather once a visit; the air is a small table; the picture itself only looks things up.

struct EarthU {
  float4 mx, my, mz;      // rows: from the scene's axes to the map's; w where the camera is
  float4 sun;             // xyz toward the sun (map axes), w the sine of its height below us
  float4 moon;            // xyz toward the moon (map axes), w how much light it gives
  float4 look;            // x light of the sun, y how much the lights of the towns show, z the airglow, w time
  float4 cam;             // x height (radius 1), y cosine of the edge of the Earth, z how far the daylight has gone out as we leave, w light of the air (its own exposure)
  float4 flash[4];        // lightning: xyz where, w how bright
  float4 meteorA, meteorB;// a meteor in the air below: its head and its tail (scene directions), w brightness
  float4 air;             // x how much taller the air is drawn than it is (dawn and dusk)
  float4 disc;            // the moon in the sky: xyz where (scene), w radius (0 none)
  float4 low;             // the low: xy where (km on the map), z how wide, w how far it has turned
};

constant float EARTH_KM = 6371.0;
constant float EARTH_S = 0.14, EARTH_G = 0.126;             // how fast the map coarsens outward, where it ends
constexpr sampler earth_map(filter::linear, mip_filter::linear, max_anisotropy(12), address::clamp_to_edge);
constexpr sampler earth_sky(filter::linear, mip_filter::linear, max_anisotropy(2), address::clamp_to_edge);
constexpr sampler earth_soft(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler earth_tile(filter::linear, mip_filter::linear, max_anisotropy(4), address::repeat);

// a point of the sphere -> the flat plane of the map (stereographic: shapes stay true) -> the texture and back
inline float2 earth_plane(float3 p) { return p.xy / (1.0 + p.z); }
inline float2 earth_uv(float2 q) { return 0.5 + float2(0.5, -0.5) * q / (EARTH_G * sqrt(1.0 + dot(q, q) / (EARTH_S * EARTH_S))); }
inline float2 earth_ndc(float2 q) { return q / (EARTH_G * sqrt(1.0 + dot(q, q) / (EARTH_S * EARTH_S))); }
inline float2 earth_unuv(float2 uv) {
  float2 g = (uv - 0.5) * float2(2.0, -2.0) * EARTH_G;
  return g / sqrt(max(1.0 - dot(g, g) / (EARTH_S * EARTH_S), 0.03));
}
inline float3 earth_ball(float2 q) { float k = dot(q, q); return float3(2.0 * q, 1.0 - k) / (1.0 + k); }

// ============================================================================ the maps
struct EarthSeg { float4 ab; float4 k; };   // ends (km on the plane); x 0 coast, 1 river, 2 mountains, y width, z height

// x how far inland (km, sea below 0), y how far outside a river's banks (km), z height of the mountains (km)
fragment float4 earth_dist_fs(FSOut in [[stage_in]], const device EarthSeg* S [[buffer(0)]], constant uint& n [[buffer(1)]]) {
  float2 p = earth_unuv(ndcToUV(in.ndc)) * 2.0 * EARTH_KM;
  float coast = 1e9, river = 1e9, high = 0.0;
  bool inside = false;
  for (uint i = 0; i < n; i++) {
    float2 a = S[i].ab.xy, b = S[i].ab.zw, e = b - a, v = p - a;
    float2 w = v - e * saturate(dot(v, e) / dot(e, e));
    float d2 = dot(w, w);
    if (S[i].k.x < 0.5) {
      coast = min(coast, d2);
      if ((a.y > p.y) != (b.y > p.y) && p.x < e.x * (p.y - a.y) / e.y + a.x) inside = !inside;
    } else if (S[i].k.x < 1.5) river = min(river, sqrt(d2) - S[i].k.y * 0.5);
    else { float h = S[i].k.z * exp(-d2 / (S[i].k.y * S[i].k.y)); high = max(high, h) + 0.15 * min(high, h); }
  }
  return float4(sqrt(coast) * (inside ? 1.0 : -1.0), river, high, 1.0);
}

inline float earth_ridged(float2 p, int oct) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { float v = 1.0 - abs(vnoise(p) * 2.0 - 1.0); s += a * v * v; n += a; p = float2(p.x * 1.62 + p.y * 1.21, -p.x * 1.21 + p.y * 1.62) + 7.3; a *= 0.52; }
  return s / n;
}
inline float2 earth_warp(float2 km, float size, float much) {
  return km + (float2(fbmN(km / size + 3.7, 4), fbmN(km / size + 91.3, 4)) - 0.5) * much;
}
struct EarthSite { float2 km; float lat, lon; float4 d; };
inline EarthSite earth_site(float2 uv, texture2d<float> dist, constant float4* axes) {
  EarthSite s;
  float2 q = earth_unuv(uv);
  float3 m = earth_ball(q), e = axes[0].xyz * m.x + axes[1].xyz * m.y + axes[2].xyz * m.z;
  s.km = q * 2.0 * EARTH_KM;
  s.lat = asin(clamp(e.z, -1.0, 1.0)) * 57.29578; s.lon = atan2(e.y, e.x) * 57.29578;
  // bays and headlands: the drawn line is good to some ten kilometres, noise bends it further down
  float2 w = earth_warp(earth_warp(s.km, 60.0, 17.0), 16.0, 6.5);
  s.d = dist.sample(linClamp, earth_uv(w / (2.0 * EARTH_KM)));
  return s;
}
// the crest of the Western Ghats (degrees east) at a latitude
inline float earth_crest(float lat) {
  const float c[8] = { 77.35, 77.05, 76.0, 75.2, 74.5, 73.95, 73.65, 73.7 };
  float x = clamp((lat - 8.4) / 1.8, 0.0, 6.99);
  int i = int(x);
  return mix(c[i], c[i + 1], x - float(i));
}

// height of the land in km (a rough sort: enough to catch the light)
fragment float4 earth_height_fs(FSOut in [[stage_in]], texture2d<float> dist [[texture(0)]], constant float4* axes [[buffer(0)]]) {
  EarthSite s = earth_site(ndcToUV(in.ndc), dist, axes);
  float land = sstep(0.0, 25.0, s.d.x);
  float2 w = earth_warp(s.km, 45.0, 26.0);
  float rough = earth_ridged(w / 34.0, 7);
  float tibet = sstep(28.0, 31.5, s.lat - 0.09 * abs(s.lon - 88.0) * step(88.0, s.lon)) * sstep(74.0, 80.0, s.lon) * sstep(37.5, 35.0, s.lat);
  float crags = earth_ridged(earth_warp(s.km, 16.0, 11.0) / 13.0, 7);
  float high = s.d.z * (0.18 + 0.75 * rough + 0.62 * (crags - 0.2)) * (0.62 + 0.76 * fbmN(s.km / 110.0 + 23.0, 3)) + tibet * (1.4 + 0.9 * rough + 0.7 * crags);
  float hills = land * (0.05 + 0.22 * sstep(0.35, 0.8, fbmN(s.km / 160.0 + 5.0, 4))) * rough;
  return float4(high * sstep(-2.0, 12.0, s.d.x) + hills, 0.0, 0.0, 1.0);
}

inline float earth_blob(float2 at, float2 c, float2 w) { float2 v = (at - c) / w; return exp(-dot(v, v)); }
// towns' own cells: x distance to the nearest edge-ish, y a number of the cell
inline float2 earth_cells(float2 p) {
  float2 i = floor(p), f = p - i;
  float d1 = 9.0, d2 = 9.0, id = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 c = int2(i) + int2(x, y);
    float2 o = float2(x, y) + float2(hash2i(c), hash2i(c + int2(57, 113))) - f;
    float d = dot(o, o);
    if (d < d1) { d2 = d1; d1 = d; id = hash2i(c + int2(211, 17)); } else d2 = min(d2, d);
  }
  return float2(sqrt(d2) - sqrt(d1), id);
}

struct EarthGround { float4 colour [[color(0)]]; float4 relief [[color(1)]]; };
// colour of the ground (light it sends back), a = water; relief: how it leans to the east
fragment EarthGround earth_ground_fs(FSOut in [[stage_in]], texture2d<float> dist [[texture(0)]], texture2d<float> height [[texture(1)]],
                                     constant float4* axes [[buffer(0)]], constant float4& season [[buffer(1)]]) {
  float2 uv = ndcToUV(in.ndc), px = 1.0 / float2(height.get_width(), height.get_height());
  EarthSite s = earth_site(uv, dist, axes);
  float2 at = float2(s.lat, s.lon);
  float h = height.sample(linClamp, uv).r;
  float round = 0.25 * (height.sample(linClamp, uv + px * 5.0).r + height.sample(linClamp, uv - px * 5.0).r
              + height.sample(linClamp, uv + float2(5.0, -5.0) * px).r + height.sample(linClamp, uv + float2(-5.0, 5.0) * px).r);
  float hx = height.sample(linClamp, uv + float2(px.x, 0.0)).r - height.sample(linClamp, uv - float2(px.x, 0.0)).r;
  float hy = height.sample(linClamp, uv + float2(0.0, px.y)).r - height.sample(linClamp, uv - float2(0.0, px.y)).r;
  float texel = length(earth_unuv(uv + float2(px.x, 0.0)) - earth_unuv(uv)) * 2.0 * EARTH_KM;      // km

  // ---- how green
  float crest = earth_crest(s.lat), south = sstep(7.5, 8.5, s.lat) * sstep(22.0, 20.5, s.lat);
  float big = fbmN(s.km / 230.0 + 11.0, 5), mid = fbmN(s.km / 48.0 + 31.0, 5), fine = fbmN(s.km / 9.0 + 71.0, 5);
  float west = south * sstep(crest + 0.35, crest - 0.15, s.lon + (mid - 0.5) * 0.5) * step(68.0, s.lon);          // the wet side of the Ghats
  float green = 0.32 + 0.55 * (big - 0.5);
  green += 0.75 * west + 0.45 * south * exp(-pow((s.lon - crest) / 0.45, 2.0));
  green += 0.45 * earth_blob(at, float2(23.5, 89.5), float2(2.6, 2.6)) + 0.55 * earth_blob(at, float2(26.0, 93.5), float2(3.0, 4.0)) + 0.6 * earth_blob(at, float2(19.0, 95.0), float2(6.0, 3.6))
         + 0.50 * earth_blob(at, float2(19.3, 82.4), float2(2.2, 1.8)) + 0.35 * earth_blob(at, float2(22.6, 85.0), float2(1.6, 2.6)) + 0.3 * earth_blob(at, float2(22.4, 79.8), float2(1.0, 2.2))
         + 0.6 * earth_blob(at, float2(7.0, 80.5), float2(1.2, 0.9)) + 0.3 * earth_blob(at, float2(8.8, 80.5), float2(0.9, 0.8)) + 0.35 * earth_blob(at, float2(28.0, 80.0), float2(1.3, 5.0))
         + 0.45 * earth_blob(at, float2(30.8, 75.0), float2(1.6, 1.8)) + 0.3 * earth_blob(at, float2(26.5, 82.5), float2(1.7, 4.5)) + 0.4 * earth_blob(at, float2(16.4, 81.2), float2(0.6, 1.0))
         + 0.35 * earth_blob(at, float2(10.9, 79.3), float2(0.6, 0.7)) + 0.7 * sstep(97.0, 99.0, s.lon) * sstep(24.0, 18.0, s.lat);
  green -= 0.75 * earth_blob(at, float2(27.0, 70.8), float2(2.7, 2.7)) + 0.35 * earth_blob(at, float2(23.6, 70.0), float2(1.0, 2.2)) + 0.30 * earth_blob(at, float2(17.6, 76.2), float2(2.6, 1.7))
         + 0.22 * earth_blob(at, float2(14.8, 77.4), float2(1.6, 1.2)) + 0.12 * earth_blob(at, float2(9.4, 78.3), float2(0.8, 0.6)) + 1.0 * sstep(67.6, 65.5, s.lon) * step(12.0, s.lat);
  float dryness = sstep(67.8, 66.0, s.lon) * step(10.0, s.lat);
  // the Indus and its fields through the desert; every river is a green thread
  green += 0.55 * exp(-max(s.d.y, 0.0) / 26.0) * sstep(24.0, 24.6, s.lat) * sstep(74.0, 72.0, s.lon) + 0.22 * exp(-max(s.d.y, 0.0) / 6.0);
  float veins = earth_ridged(earth_warp(s.km, 22.0, 12.0) / 21.0, 6);
  green += 0.42 * (veins - 0.42) + 0.62 * (mid - 0.5) + 0.34 * (fine - 0.5) + season.x * (1.0 - dryness);
  green = saturate(green);

  // ---- soil, crops, forest, sand, rock, snow
  float red = saturate(0.35 + 0.9 * earth_blob(at, float2(15.0, 76.6), float2(3.6, 2.0)) + 0.5 * earth_blob(at, float2(11.0, 78.0), float2(1.6, 1.2)) + 0.8 * (mid - 0.5));
  float black = earth_blob(at, float2(19.6, 76.6), float2(2.2, 2.6)) * (0.5 + 0.8 * (big - 0.3));      // the dark cotton soils
  float3 soil = mix(float3(0.205, 0.160, 0.078), float3(0.225, 0.128, 0.050), red);
  soil = mix(soil, float3(0.082, 0.064, 0.050), saturate(black));
  float sand = saturate(earth_blob(at, float2(27.2, 70.8), float2(2.3, 2.1)) * 1.3 + dryness);
  float dunes = vnoise(float2(dot(s.km, float2(0.55, 0.83)) / 3.4, dot(s.km, float2(-0.83, 0.55)) / 24.0) + fine * 1.6);
  soil = mix(soil, float3(0.315, 0.232, 0.146) * (0.80 + 0.30 * dunes) * (0.8 + 0.4 * mid), sand);
  soil *= (0.66 + 0.68 * fine) * (0.62 + 0.76 * mid);
  float2 field = earth_cells(earth_warp(s.km, 8.0, 3.0) / 3.1);
  float3 crops = mix(float3(0.060, 0.088, 0.028), float3(0.120, 0.122, 0.044), field.y) * (0.65 + 0.7 * fine);
  float3 forest = mix(float3(0.020, 0.036, 0.013), float3(0.036, 0.054, 0.020), fine) * (0.8 + 0.4 * mid);
  float woods = saturate(sstep(0.62, 0.92, green + 0.22 * (veins - 0.4)) + 0.75 * sstep(0.35, 1.1, h) * sstep(0.35, 0.55, green));
  float3 c = mix(soil, crops, sstep(0.22, 0.62, green + 0.12 * (field.y - 0.5)));
  c = mix(c, forest, woods);
  c = mix(c, float3(0.150, 0.122, 0.098) * (0.7 + 0.6 * fine), sstep(1.6, 3.2, h) * (1.0 - 0.6 * woods));
  // snow: a soft edge two kilometres of height wide, never a line; it stays longer on the north sides
  float line = 4.1 - 0.05 * (s.lat - 28.0) + 0.5 * (mid - 0.5);
  float snow = sstep(line - 1.5, line + 0.9, 0.35 * h + 0.65 * round + 0.12 * clamp(hy / texel * 2.0, -1.0, 1.0));
  c = mix(c, float3(0.52, 0.60, 0.72), snow * 0.92);

  // ---- water
  float salt = earth_blob(at, float2(23.85, 69.8), float2(0.38, 1.3)) * sstep(0.35, 0.6, mid + 0.2);     // the white Rann of Kutch
  c = mix(c, float3(0.42, 0.40, 0.36), salt * 0.8);
  float wide = max(texel * 0.55, 0.45);
    // (it winds more than the coast does; and its sides are soft, or it would break into dashes far off)
  float bank = dist.sample(linClamp, earth_uv(earth_warp(earth_warp(s.km, 60.0, 17.0), 27.0, 24.0) / (2.0 * EARTH_KM))).y;
  float river = max(1.0 - sstep(-wide * 0.5, wide * 0.5, bank + 0.5 * (fine - 0.5)), 0.46 * (1.0 - sstep(0.3, 2.6, bank + 1.0 * (fine - 0.5))));
  // the reservoirs: few, from ponds to lakes
  float ponds = vnoise(earth_warp(s.km, 5.0, 4.0) / 2.6 + 40.0), lakes = vnoise(earth_warp(s.km, 9.0, 8.0) / 7.5 + 77.0), where = vnoise(s.km / 52.0 + 9.0);
  float tank = max(sstep(0.93, 0.985, ponds * 0.70 + 0.36 * where), 0.9 * sstep(0.955, 0.99, lakes * 0.74 + 0.30 * where)) * (1.0 - sand) * (1.0 - woods) * step(h, 0.8);
  float shore = sstep(-wide, wide, s.d.x + 0.6 * (fine - 0.5));
  float beach = exp(-pow((s.d.x - 0.5) / (0.9 + texel * 0.6), 2.0));
  c = mix(c, float3(0.30, 0.25, 0.18), beach * 0.45 * sstep(0.42, 0.62, mid));
  float off = max(-s.d.x, 0.0);
  float silt = exp(-off / 26.0) * saturate(0.10 + 1.1 * earth_blob(at, float2(21.4, 72.2), float2(1.1, 0.8)) + 1.0 * earth_blob(at, float2(21.6, 89.4), float2(1.0, 2.6)) + 0.8 * earth_blob(at, float2(16.0, 81.4), float2(0.7, 1.2))
             + 0.7 * earth_blob(at, float2(15.8, 95.6), float2(1.0, 1.6)) + 0.6 * earth_blob(at, float2(23.6, 67.6), float2(0.9, 0.9))) * (0.55 + 0.9 * fbmN(earth_warp(s.km, 40.0, 40.0) / 24.0, 5));
  float shelf = max(exp(-off / 13.0) * 0.55, 0.9 * earth_blob(at, float2(9.35, 79.45), float2(0.55, 0.5)) * step(s.d.x, 0.0)) * (0.5 + 0.9 * mid);
  float3 sea = float3(0.0024, 0.0095, 0.030) * (0.86 + 0.28 * fbmN(earth_warp(s.km, 160.0, 150.0) / 90.0, 5));
  sea = mix(sea, float3(0.010, 0.050, 0.066), saturate(shelf));
  sea = mix(sea, float3(0.085, 0.080, 0.052), saturate(silt));
  float inland = max(river, tank * 0.9);
  c = mix(c, float3(0.24, 0.20, 0.145), (1.0 - sstep(0.0, wide + 1.6, bank - 0.8 * (fine - 0.35))) * 0.30 * (1.0 - west));      // its sand
  c = mix(c, float3(0.020, 0.036, 0.042), inland);
  c = mix(sea, c, shore);
  EarthGround o;
  o.colour = float4(c, max(inland * 0.30, 1.0 - shore));             // small waters hardly take the sun's glint
  float lean = -hx / (2.0 * texel);                                    // rises to the east: faces west
  // steep country hides some of its light in its own valleys
  o.colour.rgb *= mix(1.0, 0.62 + 0.50 * sstep(-0.45, 0.45, h - round), sstep(1.2, 3.0, s.d.z) * shore);
  o.relief = float4(0.5 + 0.5 * tanh(lean * mix(4.0, 1.5, sstep(1.0, 3.5, s.d.z)) * shore), 0.0, 0.0, 1.0);
  return o;
}

// ---- the lights of the towns: soft dots added up, then stored
struct EarthSpot { float4 at; float4 k; };        // xy on the plane, z radius (km), w brightness; x warmth
struct EarthSpotOut { float4 pos [[position]]; float size [[point_size]]; float2 k [[flat]]; float r [[flat]]; };
vertex EarthSpotOut earth_spot_vs(uint vid [[vertex_id]], const device EarthSpot* S [[buffer(0)]], constant float4& tile [[buffer(1)]]) {
  EarthSpot s = S[vid];
  float k = 1.0 + dot(s.at.xy, s.at.xy) / (EARTH_S * EARTH_S);
  float km = 2.0 * EARTH_KM * EARTH_G * 2.0 / tile.w * k;   // of one pixel here (outward it grows faster: close enough)
  float r = max(s.at.z / km, 0.62), e = s.at.z / km / r;
  EarthSpotOut o;
  o.pos = float4(earth_ndc(s.at.xy) * tile.z + tile.xy, 0.0, 1.0);
  o.size = ceil(r * 5.0) + 2.0;
  o.r = r / o.size;
  o.k = float2(s.at.w * e * e, s.k.x);
  return o;
}
fragment float4 earth_spot_fs(EarthSpotOut in [[stage_in]], float2 pc [[point_coord]]) {
  float2 v = (pc - 0.5) / in.r;
  float a = exp(-dot(v, v)) * in.k.x;
  return float4(a, a * in.k.y, 0.0, 1.0);
}
fragment float4 earth_store_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
  float v = src.read(uint2(in.pos.xy) % uint2(src.get_width(), src.get_height())).r;
  return float4(v / (1.0 + v * 0.42) * 0.42, 0.0, 0.0, 1.0);          // a knee, so the middle of a big city keeps its shape
}
fragment float4 earth_warm_fs(FSOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
  float2 v = src.sample(linClamp, ndcToUV(in.ndc)).rg;
  return float4((v.g + 0.0005 * 0.6) / (v.r + 0.0005), 0.0, 0.0, 1.0);
}

// ---- weather
inline float earth_puffs(float2 p, int oct) {          // round heads on a ragged base
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) {
    float2 c = floor(p), f = p - c;
    float d = 1.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
      int2 q = int2(c) + int2(x, y);
      float2 o = float2(x, y) + float2(hash2i(q + 31), hash2i(q + int2(97, 5))) - f;
      d = min(d, dot(o, o));
    }
    s += a * (1.0 - d); n += a; a *= 0.55;
    p = float2(p.x * 1.7 + p.y * 1.13, -p.x * 1.13 + p.y * 1.7) + 3.1;
  }
  return s / n;
}
inline float2 earth_turned(float2 v, float a) { float c = cos(a), n = sin(a); return float2(v.x * c - v.y * n, v.x * n + v.y * c); }
// cells of the open sea: x 0 in the middle ... 1 on the border between two, y a number of the cell
inline float2 earth_comb(float2 p) { float2 c = earth_cells(p); return float2(1.0 - saturate(c.x * 1.9), c.y); }
// where a wide, soft layer stands up: x its height (km), y how much small cloud and vapour is left along its edges.
// `grain`: the place, drawn out along the wind, so that ridges and valleys follow it
inline float2 earth_deck(float body, float2 grain, float2 at) {
  float knots = fbmN(at / 30.0 + 60.0, 5), rag = fbmN(at / 9.0 + 23.0, 4);
  float x = body + 0.75 * (knots - 0.5) + 0.30 * (rag - 0.5);
  float fill = sstep(0.16, 0.80, x);                                                   // it rises over ten or twenty kilometres, never at a wall
  float ridge = sstep(0.30, 0.70, fbmN(grain, 5)), group = saturate((fbmN(at / 44.0 + 8.0, 4) - 0.44) * 4.2) * sstep(0.30, 0.75, x);
  float heads = earth_puffs(at / 13.0, 4);
  float h = fill * (1.2 + fill * (0.2 + 5.6 * ridge * (0.55 + 0.9 * knots))) + group * (0.35 + 0.65 * ridge) * (1.5 + 9.5 * sstep(0.30, 1.0, heads));
  h *= 0.80 + 0.55 * (heads - 0.5);
  return float2(min(h, 14.0), sstep(-0.10, 0.34, x));
}

// w, this visit's weather:  0 seed, how cloudy, how much high cloud   1 the low: where, how wide, how strong   2 streets: where, how
// wide, how much   3 their wind; how much fog in the northern plain; how clear home is   4 the front: middle of the circle it is part of,
// its radius, how strong   5 the wind up high; number of towers; which way the front lies from that middle   6 the jet stream: a point on it,
// how wide, how much ice in it   7... towers: where, how wide, how strong
fragment float4 earth_cloud_fs(FSOut in [[stage_in]], texture2d<float> dist [[texture(0)]], constant float4* axes [[buffer(0)]], constant float4* w [[buffer(1)]]) {
  float2 uv = ndcToUV(in.ndc), q = earth_unuv(uv);
  float3 m = earth_ball(q), e = axes[0].xyz * m.x + axes[1].xyz * m.y + axes[2].xyz * m.z;
  float2 at = float2(asin(clamp(e.z, -1.0, 1.0)), atan2(e.y, e.x)) * 57.29578, km = q * 2.0 * EARTH_KM, seed = w[0].xy * 900.0;
  float d = dist.sample(linClamp, uv).x, sea = sstep(20.0, -40.0, d);

  // ---- the low winds the whole sky round it up: everything below is drawn on the unwound map
  float2 v = km - w[1].xy;
  float r = length(v) / w[1].z, power = w[1].w;
  float2 un = earth_turned(v, power * 2.3 * log(r + 0.14) * exp(-0.16 * r * r));
  float2 p = w[1].xy + un, pw = earth_warp(earth_warp(p + seed, 170.0, 90.0), 40.0, 22.0);
  float arms = 0.0, core = 0.0;
  if (power > 0.0) {
    float th = atan2(un.y, un.x) + 2.2 * (fbmN(pw / 210.0, 4) - 0.5) + w[0].x * 6.0;
    arms = pow(0.5 + 0.5 * cos(2.0 * th), 2.3) * sstep(0.12, 0.5, r) * sstep(2.5, 0.9, r) * (0.75 + 0.5 * cos(th));
    core = exp(-pow(r / 0.42, 2.0)) * (1.0 - 0.75 * exp(-pow(r / 0.075, 2.0)));
  }

  // ---- how clear it is: dry country, the slack air beside a low, and home
  float dry = saturate(earth_blob(at, float2(25.0, 73.0), float2(5.5, 6.5)) + sstep(68.0, 62.0, at.y) * step(14.0, at.x));
  float crest = earth_crest(at.x), inland = at.y - crest;
  float home = w[3].w * saturate(earth_blob(at, float2(10.0, 76.0), float2(2.9, 1.5)) + 0.8 * earth_blob(at, float2(8.2, 77.6), float2(1.7, 1.6)));
  float slack = power * exp(-pow((r - 1.35) / 0.6, 2.0)) * (1.0 - arms);
  float far = fbmN(pw / 520.0, 5), meso = fbmN(pw / 150.0 + 7.0, 5), lumps = fbmN(pw / 46.0 + 3.0, 5);
  // fair weather: a few crowds of twenty to forty kilometres in a wide region that has them, with open sea between
  float fair = saturate((far - 0.47) * 3.0 + (meso - 0.5) * 2.8 + w[0].z) * sstep(0.40, 0.66, lumps) + 0.10 * saturate((far - 0.45) * 5.0);

  // ---- the low's own layer, and the front's
  float high = 0.0, rest = 0.0, ice = 0.0;
  if (power > 0.0) {
    float bands = sstep(0.34, 0.68, fbmN(p / 66.0 + 44.0, 4));                             // rain bands, with gaps between them
    float body = max(core * 1.15, arms * (0.20 + 0.95 * bands) * sstep(2.3, 1.0, r)) * min(power * 1.2, 1.0) * (0.55 + 0.85 * meso);
    if (body > 0.02) { float2 k = earth_deck(body, pw / 30.0, pw); high = k.x; rest = k.y * sstep(0.02, 0.2, body); }
  }
  float behind = 0.0;
  if (w[4].w > 0.0) {
    // an arc hundreds of kilometres long: towers along its sharp fore edge, a layer behind it that breaks up slowly
    float2 fv = km - w[4].xy;
    float a = atan2(fv.y, fv.x) - w[5].w; a -= 6.283185 * round(a / 6.283185);
    float along = a * w[4].z;
    float2 bend = float2(fbmN((km + seed) / 240.0 + 5.0, 4), fbmN((km + seed) / 60.0 + 25.0, 4)) - 0.5;
    float s = length(fv) - w[4].z + 150.0 * bend.x + 26.0 * bend.y, ends = exp(-pow(along / 820.0, 4.0));
    behind = sstep(14.0, -30.0, s) * ends * w[4].w;
    float gaps = fbmN(float2(along / 150.0, s / 90.0) + 30.0 + 1.2 * bend, 5);          // it is not one wall: groups, and thinner stretches
    float body = behind * (0.85 * exp(-pow((s + 34.0) / 46.0, 2.0)) * (0.35 + 1.2 * gaps) + 1.05 * sstep(-430.0, -100.0, s) * (0.10 + 0.9 * meso + 1.5 * (gaps - 0.5)));
    if (body > 0.02) {
      float2 k = earth_deck(body, float2(s / 24.0, along / 120.0) + 1.6 * bend, km + seed);
      // the line of towers itself
      float line = exp(-pow((s + 26.0) / 17.0, 2.0)) * ends * sstep(0.34, 0.60, fbmN(float2(along / 46.0, 3.0), 3));
      high = max(high, max(k.x, 13.5 * line * (0.45 + 0.8 * saturate(earth_puffs((km + seed) / 15.0, 5) - 0.25))));
      rest = max(rest, k.y * sstep(0.02, 0.2, body));
    }
    rest = max(rest, 0.55 * ends * w[4].w * exp(-pow((s - 34.0) / 5.0, 2.0)) * sstep(0.42, 0.60, fbmN(float2(along / 60.0, 9.0), 3)));   // (a thin roll of cloud runs ahead)
    ice = behind * sstep(-420.0, -120.0, s) * 0.42 * saturate(1.7 * fbmN(float2(along / 60.0, s / 130.0) + 2.0 * bend, 6) - 0.35);
    behind *= sstep(-640.0, -240.0, s);
  }

  // ---- thunderstorms: a heap of towers, a dome where the strongest one shoots through, and an anvil drawn out by the wind up high
  float2 blow = w[5].xy, side = float2(-blow.y, blow.x);
  float2 comb = float2(dot(km + seed, blow) / 150.0, dot(km + seed, side) / 24.0);
  float threads = fbmN(comb + 2.6 * (float2(fbmN(km / 110.0 + 5.0, 4), fbmN(km / 70.0 + 35.0, 4)) - 0.5), 7);
  float skirts = 0.0;
  for (int i = 0; i < int(w[5].z); i++) {
    float4 t = w[7 + i];
    float2 tv = km - t.xy;
    float z = t.z;
    if (dot(tv, tv) > z * z * 90.0) continue;
    float2 n1 = fract(t.xy * float2(0.137, 0.273)), n2 = fract(t.yx * float2(0.351, 0.119));       // no two alike
    float2 wob = float2(fbmN((km + seed) / (z * 0.9) + 13.0, 5), fbmN((km + seed) / (z * 0.9) + 57.0, 5)) - 0.5;
    float heads = earth_puffs((km + seed + wob * z * 0.5) / (z * 0.42), 5);
    float knobs = earth_puffs((km + seed + wob * z * 0.3) / (z * 0.19) + 7.0, 4);
    // the heap: a main tower and its younger neighbours on the side the wind comes from
    float2 c2 = (-blow * (0.55 + 0.5 * n1.x) + side * (n1.y - 0.5) * 1.6) * z, c3 = (side * (n2.x > 0.5 ? 1.0 : -1.0) * (0.75 + 0.4 * n2.y) - blow * 0.25) * z;
    float2 tw = tv + wob * z * 1.5;
    float3 near3 = float3(length(tw) / (z * 1.45), length(tw - c2) / (z * 1.10), length(tw - c3) / (z * 1.00));
    // round domes, not walls: seen from the side a wall is drawn out over more of the picture than the map has points for
    float3 dome = float3(1.0, 0.82, 0.64) * exp(-1.5 * near3 * near3 * near3);
    float x = max(dome.x, max(dome.y, dome.z)) * (0.30 + 1.15 * heads) - 0.10;
    float2 dv = tv - (blow * (n1.y - 0.35) + side * (n2.y - 0.5)) * z * 0.45;
    // (broad heaps under the ice, as they look from up here: a tall one with steep sides stands on the land like a tooth)
    float tower = t.w * (9.0 * sstep(0.03, 1.05, x) * (0.34 + 0.62 * heads + 0.50 * knobs) + 2.2 * exp(-dot(dv, dv) / (z * z * 0.06)) * sstep(0.3, 0.8, x));
    high = max(high, min(tower, 12.0));
    float rr = length(tv) / z;
    skirts = max(skirts, t.w * exp(-rr * rr * 0.34));
    // the anvil: knobbly and sharp on the side the wind comes from; on the other it runs out into threads and then into nothing
    float turn = 0.5 * (n2.x - 0.5), longer = 3.2 + 2.6 * n1.y;
    float2 a = earth_turned(float2(dot(tv, blow), dot(tv, side)) / z, turn);
    a += float2(1.0, 1.5 + 0.35 * max(a.x, 0.0)) * wob * 1.5 + 0.55 * (heads - 0.6) * float2(-1.0, sign(a.y)) * sstep(1.6, 0.0, a.x);
    float down = max(a.x, 0.0), spread = (1.25 + 0.4 * n1.x) + 0.26 * down;
    float reach = length(float2(a.x > 0.0 ? a.x / longer : a.x / 1.35, a.y / spread));
    float thick = saturate((1.0 - reach) * mix(3.6, 1.3, saturate(down * 0.7)));
    float fray = saturate(0.22 + 2.6 * (threads - 0.36));
    ice = max(ice, t.w * thick * mix(0.74 + 0.9 * (heads - 0.6) + 0.5 * (threads - 0.5), fray, sstep(0.2, 2.0, down)) * exp(-0.16 * down * down * 9.0 / (longer * longer)));
  }

  // the shield over the middle of the low, drawn out along the arms (its threads close on themselves all the way round)
  if (power > 0.0) {
    float2 round = un / max(length(un), 1e-3) * 2.6 + length(un) / 34.0 * float2(0.35, 1.0);
    float shield = power * saturate(1.15 * core + 0.80 * arms * (0.4 + 1.2 * far) + 1.6 * (fbmN(p / 120.0 + 31.0, 6) - 0.52)) * sstep(2.2, 0.3, r);
    ice = max(ice, shield * (0.22 + 0.78 * saturate(0.1 + 2.6 * (fbmN(round, 6) - 0.36))) * 0.80);
  }

  // ---- fog on the northern plain, up to the foot of the mountains, and shreds of it in the valleys of the Ghats
  float fog = w[3].z * saturate(earth_blob(at, float2(27.4, 80.0), float2(2.0, 6.0)) * 1.6 - 0.2 + 0.9 * (fbmN(km / 130.0 + 2.0, 6) - 0.5)) * sstep(29.9 + 0.36 * (77.0 - at.y), 29.2 + 0.36 * (77.0 - at.y), at.x);
  float still = sstep(0.93, 1.0, w[3].z);                                              // (the clear winter day)
  float valley = sstep(0.52, 0.80, earth_ridged(earth_warp(km, 30.0, 20.0) / 26.0, 5)) * exp(-pow((inland - 0.16) / 0.34, 2.0)) * sstep(8.3, 9.0, at.x) * sstep(18.0, 14.5, at.x);
  // the smoke and haze of the plains reach far down into the valleys of the middle country then
  float haze = still * saturate(earth_blob(at, float2(22.8, 76.0), float2(1.7, 7.0)) * 1.5 - 0.15 + 1.5 * (fbmN(float2(km.x / 190.0, km.y / 60.0) + 12.0, 6) - 0.5));
  high = max(high, max(0.40 * fog, 0.34 * haze) + 0.95 * still * valley * sstep(0.34, 0.58, fbmN(km / 60.0 + 15.0, 4)));

  // ---- streets: fine lines a little way off the coast, wider rows further out, and where the sea is warm and open they break into cells
  float2 wind = w[3].xy;
  float streets = 0.0, streetsIn = w[2].w * exp(-pow(length(km - w[2].xy) / w[2].z, 4.0)) * sstep(25.0, -20.0, d);
  if (streetsIn > 0.01) {
    float2 sw = km + seed + 30.0 * (float2(fbmN((km + seed) / 210.0, 4), fbmN((km + seed) / 210.0 + 40.0, 4)) - 0.5);
    float across = dot(sw, float2(-wind.y, wind.x)), along = dot(sw, wind), off = -d + 120.0 * (fbmN((km + seed) / 190.0 + 9.0, 4) - 0.5);
    float2 sway = float2(fbmN(sw / 70.0 + 2.0, 4), fbmN(sw / 34.0 + 12.0, 3)) - 0.5;
    float fine = sstep(0.44, 0.70, fbmN(float2(along / 60.0, across / 7.0) + 1.3 * sway.x, 4));
    float rows = sstep(0.42, 0.70, fbmN(float2(along / 74.0, across / 17.0) + 1.5 * sway, 4));
    float2 c = earth_comb(earth_warp(km + seed, 60.0, 42.0) / 38.0);
    float net = saturate(1.15 * pow(c.x, 2.2) + 1.1 * (fbmN((km + seed) / 12.0, 5) - 0.5) - 0.06);
    streets = max(max(0.40 * fine * sstep(16.0, 60.0, off) * sstep(300.0, 150.0, off), 0.62 * rows * sstep(110.0, 260.0, off) * sstep(560.0, 380.0, off)), 0.80 * net * sstep(330.0, 520.0, off));
    streets *= streetsIn * (0.45 + 1.1 * fbmN((km + seed) / 150.0 + 70.0, 4));
  }
  float ghats = sstep(7.6, 8.6, at.x) * sstep(20.5, 17.0, at.x) * exp(-pow((inland - 0.05 + 0.5 * (lumps - 0.5)) / 0.24, 2.0)) * saturate(2.6 * (meso - 0.36));

  // ---- small clouds: how much of the sky they fill
  float open = (1.0 - 0.9 * saturate(home)) * (1.0 - 0.6 * saturate(slack));
  float small = fair * (1.0 - 0.75 * dry) * (1.0 - 0.8 * streetsIn) * open * (1.0 - 0.8 * behind);
  small = max(small, max(streets * open, 0.42 * ghats * (1.0 - 0.6 * saturate(home)) * (1.0 - 0.8 * w[6].w)));
  small = max(small, (0.72 * saturate(skirts * (0.1 + 1.4 * lumps)) + 0.30 * skirts * sstep(0.45, 0.7, lumps)) * (1.0 - 0.5 * saturate(home)));
  small = max(small, rest * (0.20 + 0.75 * sstep(0.34, 0.66, lumps)));                 // the bands end in broken cloud, not at a cut
  small = max(small, 0.50 * behind * sstep(0.44, 0.66, lumps));

  // ---- ice, thin, combed by the wind; its threads run out into nothing
  float2 h = earth_warp(km + seed, 420.0, 210.0), cb = float2(dot(h, blow) / 210.0, dot(h, side) / 40.0);
  float bent = fbmN(h / 130.0, 3) - 0.5;
  float silk = 0.6 * fbmN(cb + float2(0.5, 1.9) * bent, 9) + 0.4 * fbmN(float2(cb.x * 1.9 + 0.3 * cb.y, cb.y * 3.1 - 0.5 * cb.x) + float2(0.8, 3.4) * bent + 9.0, 8), veil = fbmN(h / 330.0 + 17.0, 4);
  float thin = saturate((veil - 0.50 + w[0].w) * 3.4) * pow(saturate((silk - 0.34) * 2.5), 1.6) * 0.34 * sstep(0.30, 0.62, fbmN(h / 74.0 + 41.0, 4));
  ice = max(ice, thin * (1.0 - 0.5 * saturate(home)));
  // the jet stream: one great fan of ice across the whole sky, tight where it begins, opening as it goes
  if (w[6].w > 0.0) {
    float2 fv = km - w[6].xy;
    float a = dot(fv, blow), b = dot(fv, side) - a * a / 5200.0 + 190.0 * (fbmN((km + seed) / 760.0 + 3.0, 2) - 0.5);
    float opened = 1.0 + 0.55 * sstep(-900.0, 1100.0, a) * 2.0, c = b / opened;
    float env = exp(-pow(abs(c) / w[6].z, 2.6)) * sstep(0.26, 0.56, fbmN(float2(a / 380.0, c / 90.0) + 50.0, 4));
    float2 k = float2(a / 340.0, c / 19.0) + float2(0.5, 3.2) * (float2(fbmN(km / 260.0 + 6.0, 3), fbmN(float2(a / 700.0, c / 420.0) + 66.0, 2)) - 0.5) + float2(0.0, 0.7) * (fbmN(float2(a / 300.0, c / 60.0) + 90.0, 2) - 0.5);
    float hair = 0.62 * fbmN(k, 8) + 0.38 * fbmN(float2(k.x * 2.3 + 0.12 * k.y, k.y * 3.3) + 31.0, 7);
    // across it, here and there, the short ripples of the fast air
    float ripple = 0.5 + 0.5 * sin(a / 3.6 + 7.0 * fbmN(float2(a / 60.0, c / 40.0), 4) + c * 0.05), where = sstep(0.54, 0.72, fbmN(km / 95.0 + 12.0, 3));
    ice = max(ice, w[6].w * env * (0.10 * env + 0.95 * pow(saturate((hair - 0.31) * 2.3), 1.5)) * mix(1.0, 0.45 + 0.75 * ripple, 0.16 * where) * mix(0.30, 1.0, sstep(0.34, 0.62, fbmN(float2(a / 640.0, c / 52.0) + 70.0, 4))));
  }
  return float4(sqrt(saturate(high / 16.0)), saturate(small), saturate(ice), 1.0);
}

// how high anything stands near here (sqrt of km / 16), so that the picture need not look for clouds where there are none; y the same for small ones
fragment float4 earth_most_fs(FSOut in [[stage_in]], texture2d<float> cloudT [[texture(0)]]) {
  float2 uv = ndcToUV(in.ndc), most = float2(0.0);
  for (int y = -4; y <= 4; y++) for (int x = -4; x <= 4; x++) most = max(most, cloudT.sample(earth_soft, uv + float2(x, y) * 0.0034, level(2.0)).rg);
  return float4(most, 0.0, 1.0);
}

// What the sun does with the big clouds, painted anew when it has moved a little:  x how much of it reaches the ground, y how much the top of
// the cloud, z how far that top stands above its surroundings (hollows are dark), w which way the great ridges lean, toward the sun or away
// `taller`: on the ground the towers count for more than they are, so that their shadows show from under them
inline float earth_past(texture2d<float> cloudT, float2 km, float h, float2 way, float rise, float taller) {
  float dark = 0.0, s = 1.0, far = min(15.4 * taller / rise, 260.0), grow = pow(far, 1.0 / 13.0);
  for (int i = 0; i < 14; i++) {
    float v = cloudT.sample(earth_soft, earth_uv((km + way * s) / (2.0 * EARTH_KM)), level(max(log2(s * 0.16), 0.0))).r, over = v * v * 16.0 * taller - h - s * rise;
    dark = max(dark, saturate(over / (0.45 + 0.12 * s * (rise + 0.10))));
    s *= grow;
  }
  float s2 = min(max(12.5 * taller - h, 0.0) / rise, 260.0);
  float ice = cloudT.sample(earth_soft, earth_uv((km + way * s2) / (2.0 * EARTH_KM)), level(clamp(log2(s2 * 0.05 + 0.5), 0.5, 4.0))).b;
  return (1.0 - dark) * exp(-1.4 * taller * ice * sstep(12.5, 9.0, h));
}
fragment float4 earth_shade_fs(FSOut in [[stage_in]], texture2d<float> cloudT [[texture(0)]], constant EarthU& E [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc), q = earth_unuv(uv), km = q * 2.0 * EARTH_KM;
  float3 p = earth_ball(q), L = E.sun.xyz;
  float ndl = dot(p, L);
  float3 across = L - p * ndl;
  float flat = max(length(across), 0.02), rise = max(ndl, 0.045) / flat;
  float2 way = (earth_plane(normalize(p + across / flat * (20.0 / EARTH_KM))) * 2.0 * EARTH_KM - km) / 20.0;
  float2 lv = km - E.low.xy;
  way = earth_turned(way, -E.low.w * exp(-dot(lv, lv) / (E.low.z * E.low.z)));           // (the map of the clouds is turned with the low)
  float v = cloudT.sample(earth_soft, uv, level(0.6)).r, h = v * v * 16.0;
  float h3 = cloudT.sample(earth_soft, uv, level(2.6)).r, h4 = cloudT.sample(earth_soft, uv, level(4.0)).r, h5 = cloudT.sample(earth_soft, uv, level(5.0)).r;
  float3 round = float3(h3 * h3, h4 * h4, h5 * h5) * 16.0;
  float a = cloudT.sample(earth_soft, earth_uv((km + way * 7.0) / (2.0 * EARTH_KM)), level(2.0)).r, b = cloudT.sample(earth_soft, earth_uv((km - way * 7.0) / (2.0 * EARTH_KM)), level(2.0)).r;
  float slope = (b * b - a * a) * 16.0 / 14.0;                                               // falls toward the sun: lit
  float hollow = 0.10 * (h - round.x) + 0.055 * (h - round.y) + 0.030 * (h - round.z);
  return float4(earth_past(cloudT, km, 0.0, way, rise, 1.45), earth_past(cloudT, km, h + 0.35, way, rise, 1.0), 0.5 + 0.44 * tanh(2.6 * hollow), 0.5 + 0.5 * tanh(slope * 1.3));
}

// ---- the fine tile, 128 km wide, repeating: x grain of the towns, y fields, w wind on the water
inline float earth_wrap(float2 p, int period) {
  float2 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f);
  int2 a = int2(i) % period, b = (a + 1) % period;
  return mix(mix(hash2i(a), hash2i(int2(b.x, a.y)), u.x), mix(hash2i(int2(a.x, b.y)), hash2i(b), u.x), u.y);
}
inline float earth_wrapN(float2 uv, int period, int oct, float keep) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { s += a * earth_wrap(uv * float(period), period); n += a; a *= keep; period *= 2; }
  return s / n;
}
inline float2 earth_wrapCells(float2 p, int period) {
  float2 i = floor(p), f = p - i;
  float d1 = 9.0, d2 = 9.0, id = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 c = (int2(i) + int2(x, y) + period) % period;
    float2 o = float2(x, y) + float2(hash2i(c + 400), hash2i(c + int2(57, 113))) - f;
    float d = dot(o, o);
    if (d < d1) { d2 = d1; d1 = d; id = hash2i(c + int2(211, 17)); } else d2 = min(d2, d);
  }
  return float2(sqrt(d2) - sqrt(d1), id);
}
// single lamps and clusters: very few are bright, most are hardly there
inline float earth_lamps(float2 uv, int period, float size, int seed) {
  float2 p = uv * float(period), c = floor(p), f = p - c;
  float s = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 q = (int2(c) + int2(x, y) + period) % period;
    float2 o = float2(x, y) + float2(hash2i(q + 131 + seed), hash2i(q + int2(297, 45 + seed))) - f;
    float much = hash2i(q + int2(17 + seed, 611)), wide = size * (0.50 + 0.9 * hash2i(q + int2(71, 7 + seed)));
    s += pow(much, 6.5) * exp(-dot(o, o) / (wide * wide));
  }
  return s;
}
// Round heads that melt into each other where they touch, with creases between them; repeating.
inline float earth_wrapHeads(float2 uv, int period, int seed) {
  float2 p = uv * float(period), c = floor(p), f = p - c;
  float s = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 q = (int2(c) + int2(x, y) + period) % period;
    float2 o = float2(x, y) + float2(hash2i(q + 31 * seed), hash2i(q + int2(97, 5 + seed))) - f;
    s += exp(-7.0 * dot(o, o));
  }
  return 1.0 + log(max(s, 1e-6)) / 7.0;
}
// The small clouds, repeating every EARTH_PUFF km. x: one landscape of heads on heads, from twenty kilometres down to one. Its peaks are the
// clouds of a nearly empty sky; the fuller the sky, the further down it is filled, so that neighbours grow together into larger bodies.
// y: smaller heads, for the skin of big clouds
constant float EARTH_PUFF = 192.0;
fragment float4 earth_puff_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 w = uv + 0.034 * (float2(earth_wrapN(uv, 11, 3, 0.45), earth_wrapN(uv.yx + 0.31, 11, 3, 0.45)) - 0.5);
  float2 w2 = w + 0.006 * (float2(earth_wrapN(uv, 60, 3, 0.5), earth_wrapN(uv.yx + 0.17, 60, 3, 0.5)) - 0.5);
  float x = 0.50 * earth_wrapHeads(w, 9, 1) + 0.26 * earth_wrapHeads(w2, 21, 2) + 0.14 * earth_wrapHeads(w2, 47, 3) + 0.07 * earth_wrapHeads(w2, 101, 4) + 0.03 * earth_wrapHeads(w2, 211, 5);
  float y = 0.50 * earth_wrapHeads(w2, 30, 6) + 0.28 * earth_wrapHeads(w2, 64, 7) + 0.15 * earth_wrapHeads(w2, 130, 8) + 0.07 * earth_wrapHeads(w2, 270, 9);
  return float4(pow(saturate((x - 0.55) / 0.45), 1.7), saturate((y - 0.50) / 0.50), 0.0, 1.0);
}
fragment float4 earth_tile_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 w = uv + 0.010 * (float2(earth_wrapN(uv, 16, 4, 0.5), earth_wrapN(uv.yx, 13, 4, 0.5)) - 0.5);
  float2 blocks = earth_wrapCells(w * 96.0, 96);
  float dense = earth_wrapN(uv, 40, 4, 0.6);
  // the lamps gather along lanes, so that neighbours join into short strings
  float lane = 1.0 - abs(earth_wrapN(w, 34, 3, 0.5) * 2.0 - 1.0), street = 0.45 + 1.3 * sstep(0.74, 0.96, lane);
  float grain = 0.030 + 0.10 * sstep(0.10, 0.0, blocks.x) * sstep(0.35, 0.65, dense) * blocks.y
              + (earth_lamps(w, 280, 0.32, 0) * (0.35 + 1.4 * sstep(0.38, 0.68, dense)) + 1.1 * earth_lamps(w, 104, 0.21, 50)) * street;
  float2 fields = earth_wrapCells(w * 74.0, 74);
  float farm = 0.5 + 0.42 * (fields.y - 0.5) + 0.30 * (earth_wrapN(uv, 20, 6, 0.6) - 0.5) - 0.10 * sstep(0.12, 0.0, fields.x);
  float wind = earth_wrapN(w + 0.02 * (earth_wrapN(uv, 9, 3, 0.5) - 0.5), 12, 7, 0.62);
  return float4(grain * 0.8, farm, 0.0, wind);
}

// ============================================================================ the air
// A table of the light the air sends our way: across, how far from the sun's side we look (0 toward it, 1 away); down, the
// first half rays that end on the ground, the second half rays that pass over the edge.
constant float3 EARTH_BR = float3(5.8e-3, 13.5e-3, 33.1e-3);      // per km
constant float3 EARTH_BO = float3(0.42e-3, 0.95e-3, 0.085e-3);    // ozone (less than there is: three colours make it too pink)
constant float EARTH_BM = 7.0e-3, EARTH_HR = 8.0, EARTH_HM = 1.6, EARTH_TOP = 100.0;
constant int EARTH_AW = 96, EARTH_AH = 256;

inline float3 earth_dens(float r) {
  float h = max(r - EARTH_KM, 0.0);
  return float3(exp(-h / EARTH_HR), exp(-h / EARTH_HM), max(0.0, 1.0 - abs(h - 25.0) / 15.0));
}
inline float3 earth_through(float3 od) { return exp(-(EARTH_BR * od.x + EARTH_BM * 1.1 * od.y + EARTH_BO * od.z)); }

fragment float4 earth_air_fs(FSOut in [[stage_in]], constant EarthU& E [[buffer(0)]]) {
  float az = (in.pos.x - 0.5) / float(EARTH_AW - 1) * 3.14159265;
  int row = int(in.pos.y);
  float r = EARTH_KM * (1.0 + E.cam.x), s;
  bool ground = row < EARTH_AH / 2;
  float x = float(row % (EARTH_AH / 2)) / float(EARTH_AH / 2 - 1);
  if (ground) { float mu = max(x * x, 1e-4); s = EARTH_KM / r * sqrt(1.0 - mu * mu); }
  else s = (EARTH_KM + EARTH_TOP * pow(x, 1.5)) / r;
  s = min(s, 0.99999);
  float3 d = float3(s * cos(az), s * sin(az), -sqrt(1.0 - s * s)), ro = float3(0.0, 0.0, r);
  float se = E.sun.w;
  float3 L = float3(sqrt(max(1.0 - se * se, 0.0)), 0.0, se);
  float b = dot(ro, d), top = EARTH_KM + EARTH_TOP;
  float in2 = b * b - r * r + top * top;
  if (in2 <= 0.0) return float4(0.0);
  float t0 = max(-b - sqrt(in2), 0.0), t1 = -b + sqrt(in2);
  if (ground) t1 = -b - sqrt(max(b * b - r * r + EARTH_KM * EARTH_KM, 0.0));
  const int N = 40, M = 12;
  float ds = (t1 - t0) / float(N);
  float3 od = float3(0.0), sR = float3(0.0);
  float sM = 0.0;
  for (int i = 0; i < N; i++) {
    float3 p = ro + d * (t0 + ds * (float(i) + 0.5));
    float pr = length(p), pl = dot(p, L);
    float3 dn = earth_dens(pr) * ds;
    float shade = 1.0;
    if (pl < 0.0) shade = sstep(-3.0, 5.0, sqrt(max(pr * pr - pl * pl, 0.0)) - EARTH_KM);
    if (shade > 0.0) {
      float len = -pl + sqrt(max(pl * pl - pr * pr + top * top, 0.0)), dl = len / float(M);
      float3 ol = float3(0.0);
      for (int k = 0; k < M; k++) ol += earth_dens(length(p + L * (dl * (float(k) + 0.5)))) * dl;
      float3 T = earth_through(od + dn * 0.5 + ol) * shade;
      sR += dn.x * T; sM += dn.y * T.r;
    }
    od += dn;
  }
  return float4(sR, sM);
}

// Very bright light is held down as a whole, not colour by colour, so that it stays orange or blue instead of going white.
inline float3 earth_hold(float3 c, float most) { float m = max3(c.r, c.g, c.b) / most; return c * rsqrt(1.0 + m * m); }

/// The air's light for a ray (d, map axes): `mu` how steeply it meets the ground, or `high` how far (km) above the edge it passes.
inline float3 earth_air(texture2d<float> air, constant EarthU& E, float3 d, float3 up, bool ground, float mu, float high) {
  if (E.cam.w <= 0.0) return float3(0.0);
  float3 a = d - up * dot(d, up), b = E.sun.xyz - up * E.sun.w;
  float az = acos(clamp(dot(a, b) * rsqrt(max(dot(a, a) * dot(b, b), 1e-9)), -1.0, 1.0)) / 3.14159265;
  float half_ = float(EARTH_AH / 2);
  float x = ground ? sqrt(saturate(mu)) : pow(saturate(high / EARTH_TOP), 1.0 / 1.5);
  float v = (x * (half_ - 1.0) + 0.5 + (ground ? 0.0 : half_)) / float(EARTH_AH);
  float4 s = air.sample(linClamp, float2((az * float(EARTH_AW - 1) + 0.5) / float(EARTH_AW), v));
  if (!ground) s *= sstep(EARTH_TOP, EARTH_TOP * 0.75, high);
  float c = dot(d, E.sun.xyz), g = 0.76;
  float pR = 0.0597 * (1.0 + c * c) + 0.012;
  float pM = 0.1193 * ((1.0 - g * g) * (1.0 + c * c)) / ((2.0 + g * g) * pow(1.0 + g * g - 2.0 * g * c, 1.5));
  // a camera sees the blue of the air a little greener than the sum says, and near the ground a little less of it
  float3 see = ground ? float3(0.90, 1.00, 0.92) * (1.0 - 0.66 * mu) : mix(float3(0.95, 1.16, 0.80), float3(0.95, 1.03, 1.02), sstep(0.0, 0.3, E.sun.w));
  return earth_hold(E.cam.w * see * (s.rgb * EARTH_BR * pR + s.rgb * (s.a / max(s.r, 1e-5)) * EARTH_BM * pM), 1.15);
}
// how much air a slanting ray meets, straight down = 1
inline float earth_mass(float mu) { mu = max(mu, 0.0); return 1.0 / (mu + 0.025 * exp(-11.0 * mu)); }
constant float3 EARTH_TAU = float3(0.0575, 0.128, 0.278);         // of the whole air, straight down

// ============================================================================ the picture

// how steep the waves stand: lanes of smooth water between fields ruffled by the wind
inline float earth_ruffled(texture2d<float> tileT, float2 km, float fine) {
  float2 k = float2(km.x * 0.83 - km.y * 0.56, km.x * 0.56 + km.y * 0.83);
  float wide = tileT.sample(earth_tile, k / 1500.0).w, lanes = tileT.sample(earth_tile, km.yx / 610.0 + 0.37).w;
  float w = saturate(0.5 + 2.6 * (wide - 0.5) + 1.7 * (lanes - 0.5));
  return 0.005 + 0.030 * w * w * (0.4 + 1.2 * fine);
}

// ---- the clouds. The map holds how high the big ones stand, how much of the sky small ones fill, and the ice high above.
struct EarthDeck {
  float a, big;           // how much we see of the clouds, and which part of that is the big ones
  float h;                // how high the top is that we look at (km)
  float2 km;              // where it stands
};
inline float earth_tall(texture2d<float> cloudT, float2 km, float lod) { float v = cloudT.sample(earth_soft, earth_uv(km / (2.0 * EARTH_KM)), level(lod)).r; return v * v * 16.0; }
// how far the top there stands above the ray (km). Low things and clear air count as far off, or the ground would always be the nearest
inline float earth_miss(texture2d<float> cloudT, float2 km, float h, float lod) { float tall = earth_tall(cloudT, km, lod); return tall - h - 3.0 * saturate(1.8 - tall); }
// small clouds: how thick they are here. `lost`: how much of the detail is lost far away
inline float earth_small(float amount, float number, float lost) {
  float x = number + amount * 1.12 - 1.02;
  return mix(max(0.5 * (x + sqrt(x * x + 0.004)) - 0.004, 0.0), amount * amount * 0.30, lost) * sstep(0.02, 0.14, amount);
}
inline float earth_heads(texture2d<float> puffT, float2 km, float blur) { return puffT.sample(earth_tile, km / EARTH_PUFF, bias(blur)).x; }

// the dark seas of the moon as we know them: the Sea of Rains upper left, Serenity and Tranquillity upper right, the
// Ocean of Storms down the left side, Crises small and alone at the right edge, the southern highlands bright
inline float earth_maria(float2 p) {
  float2 w = p + 0.16 * (float2(fbmN(p * 4.0 + 9.0, 4), fbmN(p * 4.0 + 31.0, 4)) - 0.5);
  const float4 sea[9] = { float4(-0.27, 0.52, 0.28, 0.24), float4(0.26, 0.45, 0.17, 0.16), float4(0.44, 0.16, 0.21, 0.16), float4(-0.62, 0.22, 0.20, 0.38), float4(-0.30, -0.24, 0.24, 0.17),
                          float4(-0.60, -0.36, 0.10, 0.10), float4(0.80, 0.30, 0.07, 0.11), float4(0.68, -0.10, 0.10, 0.18), float4(0.50, -0.27, 0.10, 0.10) };
  float s = 0.0;
  for (int i = 0; i < 9; i++) { float2 v = (w - sea[i].xy) / sea[i].zw; s += exp(-dot(v, v) * 1.3); }
  return sstep(0.12, 0.60, s) * (0.72 + 0.56 * fbmN(p * 5.0 + 3.0, 4));
}

fragment float4 earth_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant EarthU& E [[buffer(2)]], constant StarU& U [[buffer(3)]],
                            texture2d<float> groundT [[texture(0)]], texture2d<float> reliefT [[texture(1)]], texture2d<float> lightsT [[texture(2)]],
                            texture2d<float> warmT [[texture(3)]], texture2d<float> cloudT [[texture(4)]], texture2d<float> tileT [[texture(5)]],
                            texture2d<float> airT [[texture(6)]], texture2d<float> band [[texture(7)]], texture2d<float> puffT [[texture(8)]],
                            texture2d<float> shadeT [[texture(9)]], texture2d<float> mostT [[texture(10)]]) {
  float3 sd = viewRay(in.ndc, C);                                                       // scene axes
  float3 d = float3(dot(E.mx.xyz, sd), dot(E.my.xyz, sd), dot(E.mz.xyz, sd));           // map axes
  float3 ro = float3(E.mx.w, E.my.w, E.mz.w), L = E.sun.xyz;
  float r = 1.0 + E.cam.x;
  float3 up = ro / r;
  float b = dot(ro, d), k = b * b - r * r + 1.0;
  bool hit = k > 0.0 && b < 0.0;
  // rays that miss carry on along the edge, so the maps' derivatives stay sane there
  float t = hit ? -b - sqrt(k) : -b;
  float3 p = normalize(ro + d * t);
  float2 q = earth_plane(p), uv = earth_uv(q), km = q * 2.0 * EARTH_KM;
  float mu = saturate(-dot(p, d));
  float day = E.look.x, night = E.look.y;

  // where the sun stands from here: xy on the screen, z whether we see it, w how high above the edge (km)
  float4 sunAt = float4(0.0);
  {
    float4 sc = C.viewProj * float4(C.camPos.xyz + C.sunDir.xyz * 100.0, 1.0);
    if (sc.w > 0.0 && day > 0.0) {
      float sb = dot(ro, L), low = sb < 0.0 ? (sqrt(max(r * r - sb * sb, 0.0)) - 1.0) * EARTH_KM / E.air.x : 1e3;
      sunAt = float4((in.ndc - sc.xy / sc.w) * float2(C.viewport.x / C.viewport.y, 1.0), 1.0, low);
      sunAt.y *= mix(1.45, 1.0, sstep(2.0, 45.0, low));                                 // the thick air flattens it as it sets
    }
  }
  float3 col;
  if (!hit) {
    float high = (sqrt(max(r * r - b * b, 0.0)) - 1.0) * EARTH_KM;
    if (b > 0.0) high = 1e4;
    float3 T = exp(-EARTH_TAU * 76.0 * exp(-high / E.air.x / 7.0));
    col = star_milky(sd, band, U) * float3(0.80, 0.96, 1.22) * T;
    if (C.p3.x >= 0.0) {                                                                 // it falls through the empty sky right of the mascot
      float3 k = float3(0.98 * sd.x - 0.20 * sd.z, sd.y, 0.20 * sd.x + 0.98 * sd.z);
      col += space_comet(float3(-k.x, 0.8776 * k.y - 0.4794 * k.z, 0.8776 * k.z + 0.4794 * k.y), C.p3.x, float3(0.75, -1.0, -0.2), C.viewport.w) * 1.5 * (0.35 + 0.65 * night);
    }
    // the moon, with tonight's shape
    if (E.disc.w > 0.0) {
      float3 m = sd - E.disc.xyz * dot(sd, E.disc.xyz);
      float rr = length(m) / E.disc.w;
      if (rr < 1.05 && dot(sd, E.disc.xyz) > 0.0) {
        float3 mr = normalize(cross(E.disc.xyz, float3(0.0, 1.0, 0.0))), mu2 = cross(mr, E.disc.xyz);
        float3 nm = float3(dot(m, mr), dot(m, mu2), 0.0) / E.disc.w;
        nm.z = sqrt(max(1.0 - dot(nm.xy, nm.xy), 0.0));
        float3 S = float3(dot(C.sunDir.xyz, mr), dot(C.sunDir.xyz, mu2), -dot(C.sunDir.xyz, E.disc.xyz));
        if (E.disc.w > 0.02) S = normalize(mix(S, float3(-0.32, 0.22, 1.2), 0.85));     // the great one shows us most of its face
        float maria = earth_maria(nm.xy) * (1.0 - 0.5 * sstep(0.7, 1.0, rr));
        float lit = pow(saturate(dot(nm, S)), 0.7) * (0.90 + 0.22 * earth_ridged(nm.xy * 6.0 + 3.0, 4));
        float a = 1.0 - sstep(1.0 - 1.5 * C.viewport.w / E.disc.w, 1.0, rr);
        col = mix(col, float3(1.10, 1.02, 0.90) * (0.012 + lit * mix(1.0, 0.50, maria) * (0.86 + 0.28 * fbmN(nm.xy * 9.0, 4))) * mix(0.8, 1.1, night) * T, a);
      }
    }
    // the sun: a small round disc (measured on the screen: the wide view would pull it into an egg)
    if (sunAt.z > 0.0) {
      float a = length(sunAt.xy), px = 2.0 / C.viewport.y, R = 0.0075;
      col += T * (float3(1.0, 0.96, 0.88) * 6.0 * (1.0 - sstep(R - px, R + px, a)) + float3(1.0, 0.86, 0.66) * 8.0 * pow(max(a / R, 1.0), -2.8) * sstep(0.45, 0.05, a)) * sstep(0.0, 1.0, day);
    }
    // airglow: a thin green shell some 95 km up, seen edge on, golden below, faint red above
    if (high < 400.0) {
      float g = (high - 95.0) / 4.0;
      float edge = g > 0.0 ? exp(-g * g) : 0.72 * exp(g * 0.55) + 0.28 / (1.0 - g * 0.35);
      float gold = (high - 87.0) / 4.0;
      gold = gold > 0.0 ? exp(-gold * gold) : exp(gold * 0.35);
      float red = high < 95.0 ? 0.0 : exp(-(high - 95.0) / 75.0) * sstep(95.0, 170.0, high);
      col += E.look.z * (float3(0.040, 0.078, 0.034) * edge + float3(0.034, 0.024, 0.008) * gold + float3(0.013, 0.004, 0.005) * red);
      col += earth_air(airT, E, d, up, false, 0.0, max(high, 0.0) / E.air.x);
    }
  } else {
    float ndl = dot(p, L);
    float2 ux = dfdx(uv), uy = dfdy(uv);
    float4 fine = tileT.sample(earth_tile, km / 128.0);

    // ---- the clouds, seen from the side as they really stand: from the ground up the view moves over the map by `lean` a km
    float2 lean = (earth_plane(normalize(p - d * (15.0 / EARTH_KM / max(mu, 0.09)))) * 2.0 * EARTH_KM - km) / 15.0;
    float2 dk = fwidth(km), kx = dfdx(km), ky = dfdy(km);
    // (the clouds' own textures get these steps along with them: where one cloud stands before another the place jumps, and the
    // sampler would take that for a picture seen from very far away and draw a blurred line there)
    kx = float2(kx.x * 0.8 - kx.y * 0.6, kx.x * 0.6 + kx.y * 0.8) / 83.0; ky = float2(ky.x * 0.8 - ky.y * 0.6, ky.x * 0.6 + ky.y * 0.8) / 83.0;
    float size = max(dk.x, dk.y), lost = saturate(log2(max(size, 0.2) / 1.1) / 3.2);
    float lod = max(log2(max(sqrt(dk.x * dk.y), size * 0.35) / 1.25), 0.0);
    // the low turns, slowly: from here on we are on the map of the clouds, turned with it
    float2 lv = km + lean * 5.0 - E.low.xy;
    float turning = -E.low.w * exp(-dot(lv, lv) / (E.low.z * E.low.z)), turnC = cos(turning), turnS = sin(turning);
    float2 kc = km + float2(lv.x * turnC - lv.y * turnS, lv.x * turnS + lv.y * turnC) - lv;      // where the ground under us lies on it
    lean = float2(lean.x * turnC - lean.y * turnS, lean.x * turnS + lean.y * turnC);
    EarthDeck top = { 0.0, 0.0, 0.0, kc };
    float2 tk = float2(kc.x * 0.8 - kc.y * 0.6, kc.x * 0.6 + kc.y * 0.8);
    float aBig = 0.0, hBig = 1.0;
    float2 most = mostT.sample(linClamp, earth_uv((kc + lean * 5.0) / (2.0 * EARTH_KM))).rg;      // the highest cloud anywhere near
    most.x = most.x * most.x * 16.0;
    if (most.x > 0.03) {
      // down from there until the view meets a cloud. Rays that only just miss one see its vapour.
      // (a little softer than the map is, or a cliff would show its pixels)
      float soft = max(lod, 0.55), before = -3.0, near = -9.0, dh = (most.x + 0.25) / 7.0;
      bool met = false;
      for (int i = 0; i < 7 && !met; i++) {
        float h = most.x - dh * float(i), over = earth_tall(cloudT, kc + lean * h, soft) - h;
        float miss = over - 3.0 * saturate(1.8 - over - h);
        if (miss > near) { near = miss; hBig = h; }
        if (over > 0.0) {
          float w = over / (over - before), h1 = h + dh * w, o1 = earth_tall(cloudT, kc + lean * h1, soft) - h1;
          hBig = o1 > 0.0 ? mix(h1, h + dh, o1 / (o1 - before)) : mix(h, h1, over / (over - o1));
          met = true; near = 1.0;
        }
        before = over;
      }
      // between two steps a crest may stand closer than either saw
      if (!met && near > -3.0) for (int i = 0; i < 3; i++) {
        dh *= 0.5;
        float up1 = hBig + dh, dn = hBig - dh, a = earth_miss(cloudT, kc + lean * up1, up1, soft), b1 = earth_miss(cloudT, kc + lean * dn, dn, soft);
        if (a > near && a > b1) { near = a; hBig = up1; } else if (b1 > near) { near = b1; hBig = dn; }
      }
      // what is low is frayed and thin, whichever way we meet it; what is high is solid
      aBig = sstep(-2.1, 0.15, near) * sstep(0.7, 2.6, hBig);
      float2 skin = puffT.sample(earth_tile, tk / 61.0).xy;
      float foot = earth_tall(cloudT, kc + lean * 0.6, lod), frayed = foot * (0.20 + 1.5 * (0.6 * skin.x + 0.4 * skin.y));
      float a = 1.0 - exp(-frayed * (0.35 + 0.75 * frayed));
      hBig = mix(min(foot, 1.4), hBig, saturate(aBig * 1.6));
      aBig = 1.0 - (1.0 - aBig) * (1.0 - a);
    }
    float3 here = cloudT.sample(earth_sky, earth_uv((kc + lean * 1.4) / (2.0 * EARTH_KM))).rgb;
    // small clouds are as tall as they are thick: we look a first time where a low one would be, then where this one really is
    float thick = 0.0, hSmall = 1.2;
    float2 ks = kc + lean * 1.2;
    if (here.g > 0.015) {
      hSmall = 0.8 + 2.6 * min(earth_small(here.g, earth_heads(puffT, ks, 1.0), lost), 0.9);
      ks = kc + lean * hSmall;
      thick = earth_small(here.g, earth_heads(puffT, ks, 0.0), lost);
    }
    float aSmall = 1.0 - exp(-thick * (1.7 + 9.0 * thick));
    // the damp air they stand in, thickest between the clouds of a crowd
    float damp = here.g * here.g * 0.62;
    aSmall = 1.0 - (1.0 - aSmall) * (1.0 - 0.75 * damp * damp - 0.12 * damp);
    top.a = 1.0 - (1.0 - aBig) * (1.0 - aSmall);
    top.big = aBig / max(top.a, 1e-4);
    top.h = mix(hSmall, hBig, top.big);
    top.km = kc + lean * top.h;
    float hi = cloudT.sample(earth_sky, earth_uv((kc + lean * 12.5) / (2.0 * EARTH_KM))).b, iced = hi;
    if (hi > 0.0 && most.x > 11.0) hi *= sstep(14.4, 11.4, earth_tall(cloudT, kc + lean * 12.5, max(lod, 1.6)));      // the highest domes stand out of it
    float aLow = top.a, aHi = 1.0 - exp(-hi * (0.5 + 2.7 * hi)), low = top.a, tall = saturate(top.h / 11.0) * top.a;
    float3 pc = normalize(p - d * (top.h / EARTH_KM / max(mu, 0.09)));
    float4 g = float4(0.1, 0.1, 0.1, 0.0);
    if (aLow < 0.995) {                                                                  // (nobody sees the ground under a thick cloud)
      g = groundT.sample(earth_map, uv, gradient2d(ux, uy));
      // the great white range far away: soft shapes, not every gully drawn along the horizon
      if (mu < 0.32) {
        float3 round = groundT.sample(earth_soft, uv, gradient2d(ux * 3.0, uy * 3.0)).rgb;
        g.rgb = mix(g.rgb, round, sstep(0.10, 0.28, round.b) * sstep(0.32, 0.14, mu));
      }
    }
    float land = 1.0 - g.a;
    float3 alb = g.rgb * (1.0 + (fine.y - 0.5) * 1.1 * land);
    float shaded = 0.0;
    float3 surf = float3(0.0), cloud = float3(0.0);
    float3 V = -d;
    // how rough the sea is: only asked where the sun or the moon could glitter on it, or the evening air shows it
    float3 mid = normalize(L + V);
    float steep = max(dot(p, mid), 0.05), slant = (1.0 - steep * steep) / (steep * steep);
    bool glitter = g.a > 0.02 && aLow < 0.99 && slant < 0.55 && day > 0.0;
    float wind = g.a > 0.02 && aLow < 0.99 && (glitter || night > 0.004 || ndl < 0.16) ? earth_ruffled(tileT, km, fine.w) : 0.02;

    if (day > 0.0 && ndl > -0.22) {
      float3 sunT = exp(-EARTH_TAU * earth_mass(ndl)) * sstep(-0.012, 0.03, ndl);
      float sE = L.x - p.x * ndl;                                                       // how far the sun leans to the east there
      // far off the mountains are seen from the side: one long range, not every ridge
      float slope = (reliefT.sample(earth_soft, uv, bias(3.0 * sstep(0.45, 0.08, mu))).r - 0.5) * 2.0 * mix(0.45, 1.0, sstep(0.05, 0.5, mu));
      float lit = max(ndl + slope * sE * 0.95, 0.0);
      float3 side = L - p * ndl;
      float flat = max(length(side), 0.02), rise = max(ndl, 0.045) / flat;
      float2 way = (earth_plane(normalize(p + side / flat * (20.0 / EARTH_KM))) * 2.0 * EARTH_KM - km) / 20.0;
      way = float2(way.x * turnC - way.y * turnS, way.x * turnS + way.y * turnC);
      // the clouds' shadows: they lie apart from the cloud, further the higher it stands and the lower the sun
      float sunny = 1.0;
      if (aLow < 0.995) {
        float2 u2 = kc + way * min(1.6 / rise, 30.0);
        float under = earth_small(cloudT.sample(earth_soft, earth_uv(u2 / (2.0 * EARTH_KM)), level(lod)).g, earth_heads(puffT, u2, 1.0), max(lost, 0.6 * sstep(0.35, 0.0, ndl)));
        sunny = shadeT.sample(earth_soft, earth_uv(kc / (2.0 * EARTH_KM))).r * exp(-under * (3.0 + 7.0 * under));
      }
      float dark = 0.12 + 0.88 * sunny;
      shaded = (1.0 - sunny) * (1.0 - aLow);
      float3 blue = float3(0.095, 0.165, 0.30) * sstep(-0.16, 0.25, ndl);                 // light from the sky
      surf = alb * (sunT * lit * dark + blue * 0.55) * 0.3183;
      // the sea: the sun's glint, spread by the waves, and a little of the sky
      if (g.a > 0.02 && aLow < 0.99) surf += g.a * blue * 0.05 * pow(1.0 - mu, 4.0);
      if (glitter) {
        float3 h = mid;
        float c = steep, tan2 = slant;
        // smooth lanes and ruffled fields of wind, tens to hundreds of kilometres wide, and finer streaks in them
        float F = 0.02 + 0.98 * pow(1.0 - saturate(dot(V, h)), 5.0);
        float D = exp(-tan2 / wind) / (3.14159 * wind * c * c * c * c);
        float shine = 0.034 * F * D / (4.0 * max(mu, 0.16)) * sstep(-0.02, 0.16, ndl);
        // held down as the eye sees it, after the exposure and the way up through the air, so that the waves always show in it
        float3 silver = mix(sunT, float3(0.95, 1.0, 1.03) * dot(sunT, float3(0.35, 0.45, 0.20)), mix(0.45, 0.72, sstep(0.15, 0.5, ndl))) * exp(EARTH_TAU * 0.6 * min(earth_mass(mu), 9.0));
        // streaks the wind has combed, slicks that stay dark
        float2 w = float2(km.x * 0.83 - km.y * 0.56, km.x * 0.56 + km.y * 0.83);
        float comb = tileT.sample(earth_tile, float2(w.x / 1100.0, w.y / 260.0) + 0.1).w * 0.6 + tileT.sample(earth_tile, w / 330.0).w * 0.4;
        float lanes = 0.35 + 0.95 * sstep(0.36, 0.64, comb);
        surf += g.a * earth_hold(silver * shine * day, 1.5) * dark * lanes / day;
      }
      float3 less = exp(EARTH_TAU * min(earth_mass(mu), 9.0) * sstep(0.02, 0.45, ndl));  // there is less air above the clouds
      // toward evening the eye is wide open for the dark land; the clouds still in full sun must not go flat with it
      float shy = pow(min(4.4 / day, 1.0), sstep(-0.02, 0.16, ndl));
      if (aLow > 0.004) {
        // the sun reaches high tops later and whiter: less of the air is in its way
        float air = exp(-top.h / 7.0), dip = -sqrt(2.0 * top.h / EARTH_KM);
        float3 sunC = exp(-EARTH_TAU * air * earth_mass(ndl - dip * 0.8)) * sstep(dip - 0.012, dip + 0.03, ndl);
        sunC *= mix(float3(1.02, 0.74, 0.50), float3(1.0), sstep(0.0, 0.42, ndl + top.h * 0.006));
        // what the map of light says: does the sun reach this top, does it stand above its neighbours, how do the great ridges lean
        float4 shade = shadeT.sample(earth_soft, earth_uv(top.km / (2.0 * EARTH_KM)), level(max(lod - 1.0, 0.0)));
        // the shape of the top: whole heaps from the map, heads and folds on them from the tile
        float e = 2.0 + 1.2 * size;
        float2 ka = top.km + way * e;
        float H = earth_tall(cloudT, top.km, lod), Ha = earth_tall(cloudT, ka, lod);
        float2 climb = top.h * float2(0.8, 0.6);                                          // (on a steep side the heads sit one above the other)
        float2 tb = (float2(top.km.x * 0.8 - top.km.y * 0.6, top.km.x * 0.6 + top.km.y * 0.8) + climb) / 83.0, ta = (float2(ka.x * 0.8 - ka.y * 0.6, ka.x * 0.6 + ka.y * 0.8) + climb) / 83.0;
        float2 fold = puffT.sample(earth_tile, tb, gradient2d(kx, ky)).xy, foldA = puffT.sample(earth_tile, ta, gradient2d(kx * 1.7, ky * 1.7)).xy;
        float rough = sstep(0.3, 4.0, H) * (1.0 + 0.3 * sstep(6.0, 11.0, H)) * (1.0 - 0.75 * lost) * (1.0 - 0.45 * sstep(0.55, 0.9, mu));     // (softer from straight above)
        float big = (H - Ha) / e * 0.62 + (shade.w - 0.5) * 1.1 + ((fold.x - foldA.x) * 0.9 + (fold.y - foldA.y) * 0.5) * rough;
        // small ones: the side of the head we look at, and of the whole crowd it belongs to
        float little = 0.0, round = 0.5;
        if (top.big < 0.98 && here.g > 0.015) {
          float near = earth_small(here.g, earth_heads(puffT, ks + way * (1.3 + size), 1.0), lost), wide = earth_small(here.g, earth_heads(puffT, ks + way * 4.5, 3.0), lost);
          little = ((thick - near) * 2.3 + (thick - wide) * 1.5) * (1.0 - 0.5 * lost);
          round = saturate(0.14 + 0.95 * thick);
        }
        float turned = mix(little, big, top.big);
        turned *= rsqrt(1.0 + turned * turned);                                          // rounded off, never flat black or white
        float open = saturate(mix(round, shade.z + 0.040 * (top.h - 7.8) + 0.62 * (0.6 * fold.x + 0.4 * fold.y - 0.42) * rough, top.big));
        float shine = mix(shadeT.sample(earth_soft, earth_uv(ks / (2.0 * EARTH_KM))).r, shade.y, top.big);
        float face = saturate(ndl * 0.36 + 0.16 + turned * 0.68 - 0.07 * top.big * sstep(5.0, 10.0, H));
        // Near evening the light bends through cream, peach and rose on its way round a cloud
        float direct = face * shine, evening = sstep(0.42, 0.12, ndl);
        float3 hue = mix(float3(1.0), mix(float3(1.08, 0.80, 0.72), float3(1.0, 1.0, 0.95), sstep(0.04, 0.42, direct)), evening);
        // light that has wandered through the cloud reaches the shade, too
        float3 lightIn = sunC * shy * (direct * hue + (0.05 + 0.13 * open) * mix(float3(1.0), float3(1.02, 0.86, 0.84), evening));
        cloud = pow(less, 0.55) * (lightIn * mix(1.30, 1.55, evening) * (0.34 + 0.72 * open) + blue * shy * float3(1.02, 0.93, 0.84) * (0.26 + 0.72 * open) * mix(1.0, 0.72, evening)) * 0.86 * 0.3183;
        surf = mix(surf, earth_hold(cloud * day, 1.50) / day, aLow);
      }
      if (aHi > 0.004) {
        float dip = -0.0626;
        float3 sunC = exp(-EARTH_TAU * 0.17 * earth_mass(ndl - dip * 0.8)) * sstep(dip - 0.012, dip + 0.03, ndl) * mix(float3(1.02, 0.80, 0.60), float3(1.0), sstep(-0.03, 0.34, ndl));
        float2 ki = kc + lean * 12.5;
        float2 ahead = float2(cloudT.sample(earth_soft, earth_uv((ki + way * (4.0 + 2.0 * size)) / (2.0 * EARTH_KM)), bias(0.7)).b, cloudT.sample(earth_soft, earth_uv((ki + way * 17.0) / (2.0 * EARTH_KM)), bias(2.0)).b);
        float t = (iced - ahead.x) * 5.0 + (iced - ahead.y) * 1.5; t *= rsqrt(1.0 + t * t);
        float3 ice = pow(less, 0.8) * (sunC * shy * float3(0.97, 0.99, 1.02) * (0.42 + 0.26 * sqrt(saturate(ndl)) + mix(0.26, 0.52, sstep(0.02, 0.30, ndl)) * t) + blue * shy * 0.8) * 0.94 * 0.3183;
        surf = mix(surf, earth_hold(ice * day, 1.40) / day, aHi);
      }
      surf *= day;
    } else surf = float3(0.0);

    if (night > 0.004) {
      float dim = sstep(0.10, -0.10, ndl);                                              // street lights come on as it gets dark
      // in this faint light a storm is a soft heap of vapour, without the hard outline the sun gives it
      float body = 1.0;
      if (aBig > 0.01) body = mix(1.0, sstep(0.3, 5.5, earth_tall(cloudT, top.km, max(lod, 3.0))), top.big);
      float a = 1.0 - (1.0 - aLow * body * (0.42 + 0.48 * sstep(0.05, 0.6, tall))) * (1.0 - aHi * 0.60);
      // moonlight and airglow on the sea, the land and the clouds
      float ml = saturate(dot(p, E.moon.xyz)) * E.moon.w;
      float3 pale = float3(0.55, 0.72, 1.0) * ml * 2.0 + float3(0.19, 0.23, 0.24);
      float3 h = normalize(E.moon.xyz + V);
      float c = max(dot(p, h), 0.05), tan2 = (1.0 - c * c) / (c * c);
      float glint = g.a * (0.02 + 0.98 * pow(1.0 - saturate(dot(V, h)), 5.0)) * exp(-tan2 / wind) / (12.6 * wind * max(mu, 0.1)) * sstep(0.0, 0.30, dot(p, E.moon.xyz));
      glint = glint / (1.0 + 1.1 * glint);
      float2 mk = (earth_plane(normalize(p + normalize(E.moon.xyz - p * dot(p, E.moon.xyz) + 1e-5) * (3.0 / EARTH_KM))) * 2.0 * EARTH_KM - km);
      float side = 0.0;
      if (a > 0.01) side = mix((thick - earth_small(here.g, earth_heads(puffT, ks + mk * 0.45, 0.0), lost)) * 1.6,
                       (earth_tall(cloudT, top.km, lod) - earth_tall(cloudT, top.km + mk, lod)) * 0.35 + (puffT.sample(earth_tile, top.km / 83.0).x - puffT.sample(earth_tile, (top.km + mk) / 83.0).x) * 0.8, top.big);
      side *= rsqrt(1.0 + side * side);
      float lean = (reliefT.sample(earth_soft, uv, bias(3.0 * sstep(0.45, 0.08, mu))).r - 0.5) * 2.0 * mix(0.3, 1.0, sstep(0.05, 0.5, mu));
      float3 dusk = min(alb, float3(0.20, 0.23, 0.29)) * pale * 0.12 * clamp(1.0 + 3.0 * lean * (E.moon.x < p.x ? -1.0 : 1.0), 0.25, 1.9) + float3(0.52, 0.80, 1.25) * glint * E.moon.w * 0.28;
      float3 veil = pale * exp(EARTH_TAU * 0.6 * min(earth_mass(mu), 9.0)) * (0.013 + 0.034 * a * (0.42 + 0.58 * max(tall, 0.7 * aHi)) * (1.0 + 0.55 * side * (1.0 - 0.7 * aHi)));
      dusk = mix(dusk, veil, a);
      // the towns, and the clouds lit by them from below
      if (dim > 0.002) {
        float v = lightsT.sample(earth_map, uv, gradient2d(ux, uy)).r, glow = lightsT.sample(earth_soft, uv, gradient2d(ux * 18.4, uy * 18.4)).r;
        float wm = warmT.sample(linClamp, uv).r;
        v = v / max(0.42 - 0.42 * v, 0.02);
        glow = glow / max(0.42 - 0.42 * glow, 0.05);
        float3 tint = mix(float3(1.0, 0.82, 0.60), float3(1.0, 0.56, 0.20), wm);
        // close by, streets and single lamps come out of the soft map; from far away their sum is the same
        float grain = mix(1.0, fine.x / tileT.sample(earth_tile, float2(0.5), level(12.0)).x, 0.86 * (1.0 - g.a));
        v *= grain * (1.0 - 0.72 * g.a * sstep(0.04, 0.22, glow));                          // only their glow hangs over the water
        tint = mix(tint, float3(1.0, 0.88, 0.72), 0.65 * sstep(1.2, 5.0, v));
        // under a cloud a town is a soft patch of lit vapour, in the shape of that cloud and paler than the lamps themselves
        float3 lamplit = mix(tint, float3(0.92, 0.80, 0.66), 0.45) * a * (0.05 + 0.34 * exp(-2.6 * tall) * sstep(0.0, 0.35, low + hi));
        float3 town = tint * v * (1.0 - a) + glow * (tint * float3(1.0, 0.90, 0.78) * 0.05 * (1.0 - a) + lamplit);
        dusk += town * dim;
        for (int i = 0; i < 4; i++) {
          if (E.flash[i].w <= 0.0) continue;
          float3 v3 = (pc - E.flash[i].xyz) * EARTH_KM;
          float d2 = dot(v3, v3);
          if (d2 > 60000.0) continue;
          float inside = max(low * body, 0.75 * hi);                                             // whole heads light up, the anvil over them glows
          dusk += float3(0.31, 0.50, 1.0) * E.flash[i].w * (exp(-d2 / 700.0) * inside * inside * (0.25 + 1.2 * inside) + 0.17 * exp(-d2 / 7000.0) * (inside + 0.4 * hi)) * dim;
        }
      }
      surf += dusk * night * 1.35;
    }
    float3 T = exp(-EARTH_TAU * earth_mass(mu));
    float3 air = earth_air(airT, E, d, up, true, mu, 0.0) * (1.0 - 0.38 * shaded * mu);
    // At dusk the lit air over the dark sea is deep blue, then a muted rose, then a warm sheen toward the sun; the simple sum
    // above would leave it grey. Not at the very edge, where it meets the arc.
    float late = sstep(0.16, 0.0, ndl) * sstep(0.01, 0.22, mu);
    if (late > 0.0) {
      float3 hue = mix(float3(0.34, 0.60, 1.25), float3(1.02, 0.66, 0.78), sstep(-0.13, 0.01, ndl));
      hue = mix(hue, float3(0.60, 0.80, 1.05), sstep(-0.01, 0.09, ndl));
      float grey = dot(air, float3(0.30, 0.50, 0.20));
      air = mix(air, hue * grey * 0.70, late * 0.85) * (1.0 + 7.0 * (wind - 0.02) * late * g.a);
    }
    col = (surf * T + air) * mix(float3(1.0), float3(0.50, 0.85, 1.45), E.cam.z);          // (the light goes out into blue, not into grey)
    // lights far off drown in the haze they make themselves
    col += night * float3(0.0070, 0.0088, 0.0105) * pow(1.0 - mu, 4.0);
    if (E.meteorA.w > 0.0) {
      float3 a = E.meteorB.xyz, e = E.meteorA.xyz - a, w = sd - a;
      float s = clamp(dot(w, e) / dot(e, e), 0.0, 1.0);
      // a thin trail that tapers away behind a small round head
      float want = 0.0013 * (0.2 + 0.8 * s * s), wide = max(want, C.viewport.w * 0.62);
      float dd = length(w - e * s) / wide, hd = length(sd - E.meteorA.xyz) / max(0.0015, C.viewport.w * 0.9);
      col += (mix(float3(0.30, 0.90, 0.58), float3(0.80, 1.0, 0.86), s) * exp(-dd * dd) * s * s * (0.35 + 0.65 * s) * min(1.0, want / wide)
              + float3(0.90, 1.0, 0.90) * exp(-hd * hd) * 0.6) * E.meteorA.w;
    }
  }
  // its glare: in the eye, not in the sky, so it lies over the air and the edge of the Earth alike. Red when it is low.
  if (sunAt.z > 0.0) {
    float a = length(sunAt.xy);
    float3 through = exp(-EARTH_TAU * 26.0 * exp(-max(sunAt.w, 0.0) / 9.0));
    col += through * float3(1.0, 0.80, 0.56) * (0.55 * exp(-a / 0.045) + 0.16 * exp(-a / 0.17) + 0.030 * exp(-a / 0.55)) * sstep(-4.0, 14.0, sunAt.w) * sstep(0.0, 1.0, day)
           * mix(1.0, 0.25, sstep(0.05, 0.45, E.sun.w));
  }
  return float4(col, 1.0);
}
