// The real night sky (see Stars.swift): stars and planets as points with their true places, brightness and colours, the
// Milky Way.

struct StarU {
  float4 x, y, z;   // rows: from the sky's own axes to the scene's
  float4 look;      // x brightness, y height (radians) below which they sink into the haze, z twinkling, w size
  float4 more;      // free for the place
  float4 ball;      // something round in front of the sky: xyz where, seen from the camera, w radius (0 none)
};
struct StarP { float4 dir; float4 col; };   // xyz where, w magnitude; rgb colour, w a number of its own (below 0: a planet)

inline float3 star_turn(float3 d, constant StarU& U) { return float3(dot(U.x.xyz, d), dot(U.y.xyz, d), dot(U.z.xyz, d)); }
inline float3 star_turnBack(float3 w, constant StarU& U) { return U.x.xyz * w.x + U.y.xyz * w.y + U.z.xyz * w.z; }

// how much of the sky shows past the round thing in front of it
inline float star_past(float3 w, constant StarU& U) {
  if (U.ball.w <= 0.0) return 1.0;
  float b = dot(w, U.ball.xyz);
  return b <= 0.0 ? 1.0 : sstep(U.ball.w * 0.998, U.ball.w * 1.004, sqrt(max(dot(U.ball.xyz, U.ball.xyz) - b * b, 0.0)));
}

struct StarOut {
  float4 pos [[position]];
  float size [[point_size]];
  float3 col [[flat]];
  float4 shape [[flat]];   // x size of the sprite (px), y core radius, z strength of the halo, w its radius
};

// One star seen in direction w. `see`: how much of it gets through (hills, mist, water). `up`: its height in the sky when
// that is not where it is seen (a mirror image).
inline StarOut star_point(float3 w, StarP s, float see, float t, constant Cam& C, constant StarU& U, float up = -9.0) {
  StarOut o;
  float4 c = C.viewProj * float4(C.camPos.xyz + w * 100.0, 1.0);
  o.pos = float4(c.xy, c.w * 0.999999, c.w);
  float h = up > -9.0 ? up : asin(clamp(w.y, -1.0, 1.0));
  float air = U.look.y > 0.0 ? sstep(0.0, U.look.y, h) : 1.0;      // the thick air near the horizon
  float flux = pow(10.0, -0.4 * (s.dir.w - 1.0));                  // 1 for a star of the first magnitude
  // the eye does not see light in proportion: pull the range together, but keep the bright ones clearly bright
  float b = pow(flux, 0.46);
  float tw = 1.0;
  float3 col = s.col.rgb;
  if (s.col.w >= 0.0 && U.look.z > 0.0) {
    float low = 1.0 - saturate(h * 1.6), q = s.col.w * 6.2831853;
    float k = (0.07 + 0.30 * low * low) * U.look.z;
    tw = 1.0 + k * (0.6 * sin(t * 2.3 + q) * sin(t * 1.37 + q * 2.7) + 0.4 * sin(t * 5.1 + q * 1.9));
    // low bright stars sparkle in colours, as Sirius does
    col *= 1.0 + 0.25 * k * float3(sin(t * 3.1 + q), 0.0, -sin(t * 3.1 + q));
  }
  float px = C.viewport.y / 2160.0;                                // the same size in the picture at any resolution
  float core = max(0.85, (0.80 + 0.62 * b / (0.6 + b)) * px * 1.45 * U.look.w);
  float peak = min(1.7 * b, 5.0);
  float halo = saturate((b - 0.32) * 0.9) * 0.055;
  float wide = (6.0 + 11.0 * sqrt(b)) * px * U.look.w;
  o.size = clamp(2.0 * (halo > 0.001 ? max(core * 3.2, wide * 2.4) : core * 3.2), 3.0, 120.0);
  o.col = col * (peak * tw * air * see * U.look.x);
  o.shape = float4(o.size, core, halo, wide);
  if (c.w < 1.0 || max3(o.col.r, o.col.g, o.col.b) < 0.0006) { o.pos = float4(9.0, 9.0, 9.0, 1.0); o.size = 1.0; }
  return o;
}

inline StarOut star_none() { StarOut o; o.pos = float4(9.0, 9.0, 9.0, 1.0); o.size = 1.0; o.col = float3(0.0); o.shape = float4(1.0); return o; }

vertex StarOut star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U);
  return star_point(w, S[vid], star_past(w, U), C.camPos.w, C, U);
}
fragment float4 star_fs(StarOut in [[stage_in]], float2 pc [[point_coord]]) {
  float r = length(pc - 0.5) * in.shape.x;
  float core = exp(-r * r / (in.shape.y * in.shape.y));
  float q = r / in.shape.w, edge = saturate(1.0 - r / (0.5 * in.shape.x));
  float halo = in.shape.z / (1.0 + 6.0 * q * q) * edge * edge;
  return float4(in.col * (core + halo), 1.0);
}

// ------------------------------------------------------------------ the Milky Way
// galactic direction (x toward its middle, z the north pole) -> where in the painted band (30 degrees to either side)
constant float STAR_BAND = 0.5236;
inline float2 star_bandUV(float3 g) {
  return float2(0.5 - atan2(g.y, g.x) / 6.2831853, 0.5 - asin(clamp(g.z, -1.0, 1.0)) / (2.0 * STAR_BAND));
}
/// Its glow in the scene's direction d.
inline float3 star_milky(float3 d, texture2d<float> band, constant StarU& U) {
  float3 e = star_turnBack(d, U);
  float3 g = float3(dot(float3(-0.0548756, -0.8734371, -0.4838350), e), dot(float3(0.4941094, -0.4448296, 0.7469822), e),
                    dot(float3(-0.8676661, -0.1980764, 0.4559838), e));
  if (abs(g.z) > 0.499) return float3(0.0);
  constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
  return band.sample(s, star_bandUV(g), level(0)).rgb * U.look.x;
}

inline float star_bump(float2 q, float2 at, float2 wide) { float2 v = (q - at) / wide; return exp(-dot(v, v)); }
inline float star_ridge(float3 p, int oct) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < oct; i++) { float v = 1.0 - abs(vnoise3(p) * 2.0 - 1.0); s += a * v * v; n += a; p = p * 2.07 + float3(5.3, 9.1, 2.7); a *= 0.52; }
  return s / n;
}
// Painted once: the band as it really runs, with its bright clouds, the bulge, the great rift and the coal sack
fragment float4 star_milky_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float l = (0.5 - uv.x) * 6.2831853, b = (0.5 - uv.y) * 2.0 * STAR_BAND;   // radians
  float2 q = float2(l, b) * 57.29578;                                       // degrees, middle of the galaxy at 0 0
  float3 g = float3(cos(b) * cos(l), cos(b) * sin(l), sin(b));
  float3 w = g + 0.05 * (float3(fbm3(g * 7.0, 4), fbm3(g * 7.0 + 9.0, 4), fbm3(g * 7.0 + 21.0, 4)) - 0.5);
  float toward = 0.5 + 0.5 * cos(l);                                        // 1 toward the middle, 0 away from it
  float wide = mix(5.5, 9.0, toward);
  float a = abs(q.y + 1.0) / wide;
  float disk = (0.65 * exp(-a * a) + 0.35 * exp(-a * 1.1)) * mix(0.20, 0.72, pow(toward, 1.5));
  float bulge = star_bump(q, float2(0.0, -2.0), float2(17.0, 9.5));
  // star clouds
  float clouds = 0.55 * star_bump(q, float2(76.0, 1.5), float2(13.0, 5.5)) + 0.50 * star_bump(q, float2(27.0, -3.0), float2(6.0, 3.5))
               + 0.55 * star_bump(q, float2(10.0, -4.0), float2(8.0, 4.0)) + 0.35 * star_bump(q, float2(-32.0, -1.0), float2(12.0, 4.0))
               + 0.45 * star_bump(q, float2(-73.0, -1.0), float2(14.0, 4.5)) + 0.16 * star_bump(q, float2(115.0, -1.0), float2(16.0, 5.0));
  float mottle = 0.30 + 1.4 * fbm3(w * 9.0, 7);
  float glow = (disk + 0.95 * bulge + 0.6 * clouds) * mottle;
  // dust: thin dark veils close to the plane, the great rift from Cygnus down to the middle, the coal sack. It takes light
  // away layer by layer, so its edges are as soft as smoke
  float fine = fbm3(w * 26.0 + 5.0, 6), veil = star_ridge(w * 8.5, 7);
  float smoke = pow(saturate(0.62 * veil + 0.62 * fine - 0.12), 2.2) * 3.4;
  float lane = exp(-pow(abs(q.y + 0.6 + 3.0 * (fbm3(w * 5.0 + 3.0, 4) - 0.5)) / mix(2.6, 4.4, toward), 1.5));
  float rift = 0.0;
  if (q.x > -20.0 && q.x < 92.0) {
    float mid = q.x < 40.0 ? mix(1.2, 4.4, sstep(-10.0, 34.0, q.x)) : mix(4.4, 0.4, sstep(40.0, 80.0, q.x));
    float v = (q.y - mid + 5.0 * (fbm3(w * 6.0 + 7.0, 6) - 0.5)) / 3.0;
    rift = exp(-v * v) * sstep(-20.0, 4.0, q.x) * (1.0 - sstep(62.0, 92.0, q.x));
  }
  float sack = star_bump(q, float2(-57.0, 0.0), float2(3.2, 2.8));
  float tau = (lane * (0.25 + 1.5 * smoke) + rift * (0.35 + 2.0 * smoke) + 2.6 * sack * (0.6 + 0.6 * fine)) * mix(0.45, 0.8, toward);
  float dust = 1.0 - exp(-tau);
  float3 warm = mix(float3(0.66, 0.78, 1.0), float3(1.0, 0.83, 0.62), sstep(0.35, 1.0, toward) * 0.85 * exp(-abs(q.y) / 16.0));
  float3 col = warm * glow * (1.0 - 0.96 * dust);
  col *= mix(float3(1.0), float3(1.0, 0.82, 0.66), dust * 0.5);             // light that got through the dust is redder
  // grains: the stars that are just too faint to stand out
  col *= 0.80 + 0.40 * vnoise3(g * 420.0) + 0.30 * (vnoise3(g * 900.0) - 0.5);
  // glowing gas: Carina, the Lagoon, North America, Orion, Rosette; and the Andromeda galaxy
  float3 pink = float3(0.95, 0.30, 0.42);
  col += pink * (0.42 * star_bump(q, float2(-72.4, -0.7), float2(1.1, 0.9)) + 0.34 * star_bump(q, float2(6.1, -1.3), float2(0.8, 0.55))
       + 0.13 * star_bump(q, float2(85.3, -0.8), float2(1.5, 1.1)) + 0.10 * star_bump(q, float2(-153.7, -2.1), float2(0.8, 0.7)));
  col += float3(0.62, 0.42, 0.66) * 0.55 * star_bump(q, float2(-151.0, -19.4), float2(0.45, 0.38));
  float2 an = q - float2(121.2, -21.6);
  float ca = cos(0.62), sa = sin(0.62);
  an = float2(an.x * ca - an.y * sa, an.x * sa + an.y * ca) / float2(1.15, 0.32);
  col += float3(0.85, 0.82, 0.78) * (0.22 * exp(-dot(an, an)) + 0.45 * exp(-dot(an, an) * 14.0));
  col *= 1.0 - sstep(0.80, 1.0, abs(b) / STAR_BAND);
  return float4(col * 0.13, 1.0);
}
