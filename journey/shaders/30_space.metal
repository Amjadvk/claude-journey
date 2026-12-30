// Clawper — what the scenes of Deep Space share: the rare comet, and the real stars (see Stars.swift) behind the planet.

// A slow comet high in the upper left, its faint tail streaming away from the star.
inline float3 space_comet(float3 d, float pr, float3 L, float px) {
  float3 A = normalize(float3(-0.66, 0.42, -1.0)), B = normalize(float3(-0.2, 0.3, -1.0));
  float3 H = normalize(mix(A, B, pr));
  float c = dot(d, H);
  if (c < 0.97) return float3(0.0);
  float3 v = d - H * c;
  float3 tl = -L + H * dot(L, H);
  float3 td = tl / max(length(tl), 1e-4);
  float along = dot(v, td);
  float perp = length(v - td * along);
  float r2 = dot(v, v);
  float head = exp(-r2 / (px * px * 2.2)) * 1.4 + exp(-r2 / (0.004 * 0.004)) * 0.10;
  float tail = 0.0;
  float len = 0.17;
  if (along > 0.0 && along < len) {
    float a = along / len;
    float w = 0.0018 + 0.014 * a;               // the dust tail widens as it trails off
    tail = exp(-perp * perp / (w * w)) * pow(1.0 - a, 1.7) * 0.16;
    float wi = 0.0012 + 0.003 * a;              // a thin, straight, bluer ion tail
    tail += exp(-perp * perp / (wi * wi)) * pow(1.0 - a, 1.2) * 0.07;
  }
  float fade = sstep(0.0, 0.12, pr) * (1.0 - sstep(0.85, 1.0, pr));
  return (float3(0.85, 0.92, 1.05) * head + float3(0.62, 0.74, 0.98) * tail) * fade;
}

// Low over the edge of the planet the stars sink into its air.
vertex StarOut space_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U);
  float see = star_past(w, U), b = dot(w, U.ball.xyz);
  if (b > 0.0) see *= sstep(0.02, 0.50, sqrt(max(dot(U.ball.xyz, U.ball.xyz) - b * b, 0.0)) - U.ball.w);
  return star_point(w, S[vid], see, C.camPos.w, C, U);
}
