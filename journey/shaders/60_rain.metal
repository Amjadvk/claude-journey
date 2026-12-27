// Rainy window: what its shaders share.
// The room, in metres: the top of the window seat is y = 0, the glass is the plane z = 0, the room is +z.
// Outside there is one direction that matters, the middle of the painted town (RAIN_AXIS); directions are tangents about it.
// (60: shared, 61: light in the room, 62: the town, 63: the glass)

struct RainV { float4 pos, nrm, uv; };        // = RainV in RainTown.swift
struct RainLamp { float4 at, col; };

struct RainCar {          // = RainCarU in RainCars.swift: one car on the road (metres as in the town)
  float4 at;              // xyz the road under its middle, w how much of it is there (0: none)
  float4 fwd;             // xyz the way it looks, w how far it has come
  float4 up;              // xyz, w how far its front wheels are turned
  float4 view;            // its picture: xy the middle, zw half its size (tangents)
  float4 sway;            // on its springs: x to a side, y nodding, z up and down
  float4 lamp;            // xy, zw: the two lamps that look our way (tangents)
  float4 lamp2;           // x how far away they are, y how much they look at us (below 0: its tail lamps), z how bright they burn, w their radius
  float4 head;            // xyz its headlamps, from the car itself (along, up, across)
  float4 look;            // x what it is (0 a saloon, 1 a rickshaw, 2 a bus), y a number of its own, z the time, w its inside is lit
  float4 paint;           // rgb, w how it is painted
  float4 near[8];         // the four lamps of the town that light it most: xyz where; rgb
};

struct RainU {            // = RainU in Rain.swift: this moment's light and weather
  float4 lamp;            // xyz the bulb of the paper lamp, w how bright it burns
  float4 room;            // rgb the light of the room behind us, w how much of it the pane reflects
  float4 sky;             // rgb what comes in through the window, w a flash of lightning
  float4 sun;             // rgb the low sun, w how far round the pane it reaches
  float4 sunDir;          // xy where it stands over the town (tangents), z how clearly the silver morning comes in, w where the lightning is
  float4 beam;            // xyz toward it, in the room; w how low the light part of the sky lies
  float4 amb;             // rgb what lights the town, w mist between its roofs
  float4 skyLo, skyHi;    // the sky low down and high up; w: stars, how misted the pane is
  float4 lights;          // x how bright the town's lamps burn, y up to which one they are on, z up to which one there is power, w how blurred the pane is
  float4 rain;            // x how hard it rains, y how many drops, z how much runs, w gusts
  float4 seat;            // xyz where the mascot sits, w 1 while it does
  float4 turn;            // x which way it faces, y and z its tilt, w its size
  float4 cat, cat2;       // the cat on the roof of the stall: where, how it stands; walk, head
  float4 near;            // the cat on our own sill: x where, y how far through its walk, z 1 sitting, w how much of it is there
  float4 leaf;            // how the leaf outside hangs: x swing, y nod, zw where it hangs this time
  float4 visit;           // xy how the drops lie this time, z the rain: 0 a drizzle … 1 a downpour, w 1 while the power is out
  float4 clear;           // the sky we leave into: x how much of it is day, y dusk or dawn, z night
};

constant float RAIN_WX = 0.98, RAIN_WY = 1.45;          // the opening
constant float RAIN_DEEP = 0.44, RAIN_SEATZ = 0.64;     // the wall is this thick; the seat comes out to here
constant float3 RAIN_LAMPC = float3(1.0, 0.60, 0.30);
constant float2 RAIN_HALF = float2(0.95, 0.475), RAIN_MID = float2(0.0, -0.025);
constexpr sampler rainTown(filter::linear, mip_filter::linear, s_address::mirrored_repeat, t_address::clamp_to_edge);
constexpr sampler rainMist(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler rainTile(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));

// a direction in the room -> tangents about the middle of the painted town (RAIN_AXIS = 30 degrees to the left)
inline float3 rain_toTown(float3 d) { return float3(0.8660254 * d.x - 0.5 * d.z, d.y, 0.5 * d.x + 0.8660254 * d.z); }
inline float2 rain_tangent(float3 d) { float3 q = rain_toTown(d); return q.xy / max(-q.z, 0.05); }
inline float2 rain_townUV(float2 c) { float2 q = (c - RAIN_MID) / RAIN_HALF; return float2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5); }

inline float2 rain_softUV(float2 c) { float2 q = rain_townUV(c); q.x = 1.0 - abs(fract(q.x * 0.5) * 2.0 - 1.0); return q; }      // (mirrored past its ends)

// is the lamp with this place in the order lit just now
inline float rain_on(float order, constant RainU& U) { return U.lights.x * sstep(U.lights.y + 0.03, U.lights.y - 0.03, order) * sstep(order - 0.02, order + 0.05, U.lights.z); }
// the colour of the sky low down … high up
inline float3 rain_skyAt(float y, constant RainU& U) {
  float3 s = mix(U.skyLo.rgb, U.skyHi.rgb, sstep(-0.05, mix(0.42, 0.24, U.beam.w), y));
  return s;
}
// the two pictures of the town, put together for this moment (day: rgb as its root, a how much of the sky shows; lamp: rgb as its root, over 4)
inline float3 rain_townLight(float4 day, float3 lamp, float2 c, constant RainU& U) {
  float3 sky = rain_skyAt(c.y, U);
  float3 s = day.rgb * day.rgb * U.amb.rgb + sky * day.a;
  if (U.amb.w > 0.0) { float y = (c.y + 0.045) / 0.115; s = mix(s, U.skyLo.rgb * 0.92, U.amb.w * 0.75 * sstep(0.10, 0.62, day.a) * exp(-y * y)); }
  // the low sun: a wide glow round it, on the clouds and on everything wet
  if (U.sun.w > 0.0) { float2 q = c - U.sunDir.xy; s += U.sun.rgb * (day.a * (exp(-dot(q, q) * 8.0) * 0.42 + exp(-dot(q, q) * 45.0) * 0.75) + dot(day.rgb, day.rgb) * 0.05); }
  if (U.sky.w > 0.0) { float x = c.x - U.sunDir.w; s += float3(0.42, 0.46, 0.60) * U.sky.w * day.a * exp(-x * x * 5.0) * sstep(-0.12, 0.08, c.y); }
  return s + lamp;
}
// (walls and road near a lamp that is out keep some light from the others)
inline float3 rain_lamps(float4 lamp, constant RainU& U) {
  float3 l = lamp.rgb * lamp.rgb * 4.0;
  float rest = 0.34 * U.lights.x * sstep(0.0, 0.5, U.lights.z) / (1.0 + 2.4 * max(l.r, l.b));       // (less where it was the lamp itself or its reflection)
  // (where the light of two lamps meets, `a` lies between theirs: a wide step there, or a line shows on the road while they come on one after the other)
  float on = U.lights.x * sstep(U.lights.y + 0.13, U.lights.y - 0.13, lamp.a) * sstep(lamp.a - 0.02, lamp.a + 0.05, U.lights.z);
  return l * max(on, rest);
}
inline float3 rain_town(float2 c, float lod, texture2d<float> day, texture2d<float> lamp, constant RainU& U) {
  float2 uv = rain_townUV(c);
  return rain_townLight(day.sample(rainTown, uv, level(lod)), rain_lamps(lamp.sample(rainTown, uv, level(lod)), U), c, U);
}

// a wet or varnished surface mirroring a light (GGX)
inline float rain_ggx(float3 N, float3 V, float3 L, float rough, float f0) {
  float3 H = normalize(L + V);
  float a = rough * rough, nh = saturate(dot(N, H)), nl = saturate(dot(N, L)), nv = max(dot(N, V), 0.03), q = nh * nh * (a * a - 1.0) + 1.0;
  float k = a * 0.5, vis = 1.0 / ((nl * (1.0 - k) + k) * (nv * (1.0 - k) + k) * 4.0);
  return a * a / (3.14159 * q * q) * vis * (f0 + (1.0 - f0) * pow(1.0 - saturate(dot(H, V)), 5.0)) * nl;
}
inline float rain_ggx0(float3 N, float3 V, float3 L, float rough) { return rain_ggx(N, V, L, rough, 0.04); }

// ---- how far away the town is: 1 / metres, for the part of it with the road (made by RainTown.paint)
constant float2 RAIN_FROM = float2(0.4375, 0.3125), RAIN_PART = float2(0.5625, 0.6875);
constexpr sampler rainFar(filter::linear, mip_filter::linear, address::clamp_to_zero);
inline float rain_near(float2 c, float lod, texture2d<float> dist) { return dist.sample(rainFar, (rain_townUV(c) - RAIN_FROM) / RAIN_PART, level(lod)).x; }
// how much of something `w` metres away is hidden behind the town there
inline float rain_hidden(float2 c, float w, float lod, texture2d<float> dist) {
  float front = 1.0 / max(w - 0.55 - 0.012 * w, 1.0);
  return sstep(front, front * 1.05, rain_near(c, lod, dist));
}
// the same, point by point: at the edge of a leaf as much as the leaf covers there
inline float rain_covered(float2 c, float w, texture2d<float> dist) {
  float2 at = (rain_townUV(c) - RAIN_FROM) / RAIN_PART; float4 g = dist.gather(rainFar, at);
  float front = 1.0 / max(w - 0.55 - 0.012 * w, 1.0), most = max(max(g.x, g.y), max(g.z, g.w)), back = 1.0 / w;
  return sstep(front, front * 1.05, most) * saturate((dist.sample(rainFar, at, level(0.0)).x - back) / max(most - back, 1e-5));
}
// the light of the cars' headlamps on what stands there (near: 1 / metres), to be weighed with its colour
inline float3 rain_beams(float2 c, float near, constant RainCar* cars) {
  float3 sum = float3(0.0);
  if (near < 0.005) return sum;
  float3 p = float3(c, -1.0) / near;
  for (int i = 0; i < 2; i++) {
    constant RainCar& R = cars[i];
    float on = R.at.w * R.lamp2.z; if (on < 0.02) continue;
    float3 d = p - R.at.xyz, right = cross(R.fwd.xyz, R.up.xyz);
    float a = dot(d, R.fwd.xyz) - R.head.x; if (a < 0.1 || a > 50.0) continue;
    float y = (dot(d, R.up.xyz) - R.head.y) / a + 0.030, z = dot(d, right), up = y > 0.0 ? 0.050 : 0.200, e = 0.0;
    if (abs(y) > up * 3.0 || abs(z) > a * 0.85 + R.head.z) continue;        // (beside the beam)
    for (int k = -1; k <= 1; k += 2) { float x = (z - float(k) * R.head.z) / a + 0.04; e += exp(-x * x / 0.075) * 0.7 + exp(-x * x / 0.012) * 0.6; }
    sum += float3(1.0, 0.84, 0.60) * (on * e * exp(-y * y / (up * up)) * 120.0 / (a * a + 20.0) * sstep(0.1, 1.6, a));
  }
  return sum;
}
// what their lamps do in the wet air round them, and long on the wet road below (by day only a little)
inline float3 rain_carGlow(float2 q, constant RainCar& R, float ripple, texture2d<float> dist) {
  float w = max(R.lamp2.x, 1.0), r = R.lamp2.w / w + 0.0006, low = R.head.y / w; float3 sum = float3(0.0);
  float2 near = min(abs(q - R.lamp.xy), abs(q - R.lamp.zw));
  if (near.x > r * 14.0 || near.y > max(r * 14.0, low * 9.0) || abs(R.lamp2.y) < 0.02) return sum;
  bool one = abs(R.lamp.x - R.lamp.z) < 1e-6;
  float3 col = (R.lamp2.y > 0.0 ? float3(1.0, 0.80, 0.52) * (0.30 + 1.2 * R.lamp2.y * R.lamp2.y) : float3(1.0, 0.10, 0.045) * 0.55) * (R.at.w * R.lamp2.z);
  // (only the road mirrors them, not what stands in front of it)
  float3 up = R.up.xyz, ray = float3(q, -1.0); float flat = dot(ray, up) / min(dot(R.at.xyz, up), -0.5), onRoad = sstep(0.10, 0.03, abs(rain_near(q, 1.0, dist) / max(flat, 1e-4) - 1.0));
  float side = dot(ray / max(flat, 1e-4) - R.at.xyz, cross(R.fwd.xyz, up)); onRoad *= sstep(-1.75, -1.25, side) * sstep(4.8, 4.2, side);
  for (int k = 0; k < (one ? 1 : 2); k++) {
    float2 at = k == 0 ? R.lamp.xy : R.lamp.zw, e = q - at; float seen = 1.0 - rain_hidden(at, w, 2.0, dist), d = dot(e, e) / (r * r);
    float drop = (-e.y - low) / low, x = e.x + (ripple - 0.5) * r * 1.6;
    sum += col * seen * (0.36 * exp(-d * 0.35) + 0.045 * exp(-d * 0.028));
    if (drop > 0.0) sum += onRoad * col * seen * 0.26 * exp(-x * x / (r * r * (1.6 + 0.9 * drop))) * sstep(0.0, 0.7, drop) * exp(-drop * 0.42) * (0.55 + 0.9 * ripple);
  }
  return sum;
}
