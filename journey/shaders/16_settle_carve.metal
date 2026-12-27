// Clawper — small round creatures on your windows (SettleCarve.swift): a crab, a starfish, a frog … Each is a shape made of
// distances: limbs are tapered rods between joints the processor has worked out, bodies are written out in the creature's own
// file, and everything flows into one skin. The screen looks at them straight on, so a pixel is one ray toward the back, and
// whatever lies aside of that ray can be left out from the start: that is what makes it cheap.
//
// Lengths are in the creature's own units: points, counted from the spot of the edge it stands on.

struct SettleCarve {
  float4 box;            // the part of the screen it covers (points): x0 y0 x1 y1
  float4 at;             // xy the spot on the edge (points), z points for one of its own units, w how much of it is there
  float4 ax, ay, az;     // the axes of its body; w: the middle of the body
  float4 a, b, c;        // whatever the creature needs
  float4 size;           // x how many rods, y how far in front of the spot it reaches, z how far behind, w its own height
};
struct SettleCarveOut { float4 pos [[position]]; float2 q; };
vertex SettleCarveOut settle_carve_vs(uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant SettleCarve& U [[buffer(3)]]) {
  float2 p = float2((vid & 1) ? U.box.z : U.box.x, (vid & 2) ? U.box.w : U.box.y);
  SettleCarveOut o;
  o.pos = settle_clip(float3(p, 0.0), F);
  o.q = (p - U.at.xy) / U.at.z;
  return o;
}

// ------------------------------------------------------------------ shapes
inline float settle_smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
inline float settle_smax(float a, float b, float k) { return -settle_smin(-a, -b, k); }
inline float settle_egg(float3 p, float3 r) { float a = length(p / r), b = length(p / (r * r)); return a * (a - 1.0) / max(b, 1e-4); }
// a rod from a to b, each with its own thickness
inline float settle_rod(float3 p, float4 a, float4 b) {
  float3 d = b.xyz - a.xyz, q = p - a.xyz;
  float h = saturate(dot(q, d) / max(dot(d, d), 1e-5));
  return length(q - d * h) - mix(a.w, b.w, h);
}
inline float settle_rod_flat(float2 p, float4 a, float4 b) {
  float2 d = b.xy - a.xy, q = p - a.xy;
  return length(q - d * saturate(dot(q, d) / max(dot(d, d), 1e-5))) - max(a.w, b.w);
}
// which rods come anywhere near the ray at q
inline uint settle_rods_near(float2 q, constant float4* R, int n, float reach) {
  uint m = 0;
  for (int i = 0; i < n; i++) if (settle_rod_flat(q, R[i * 2], R[i * 2 + 1]) < reach) m |= 1u << uint(i);
  return m;
}
inline float3 settle_own(float3 p, constant SettleCarve& U) {
  float3 q = p - float3(U.ax.w, U.ay.w, U.az.w);
  return float3(dot(q, U.ax.xyz), dot(q, U.ay.xyz), dot(q, U.az.xyz));
}

// ------------------------------------------------------------------ light
struct SettleSkin { float3 albedo; float gloss, thin, metal; };      // gloss 0 dull … 1 wet; thin: how much light goes through it; metal: it only mirrors
inline float3 settle_skin_lit(SettleSkin m, float3 p, float3 N, float open, float shade, float reach, SettleLight L) {
  float up = p.y;
  open *= settle_open(up, reach);
  float key = saturate((dot(N, L.keyDir.xyz) + 0.35) / 1.35) * mix(0.35, 1.0, shade), sun = saturate((dot(N, L.rimDir.xyz) + 0.15) / 1.15);
  float3 amb = mix(L.ambBot.rgb, L.ambTop.rgb, N.y * 0.5 + 0.5) + L.below.rgb * saturate(0.35 - 0.65 * N.y) * exp(-max(up, 0.0) / (reach * 2.0));
  float graze = pow(1.0 - saturate(N.z), 3.0), edge = graze * saturate(dot(N, L.rimDir.xyz) * 0.7 + 0.35);
  float3 c = m.albedo * (L.keyCol.rgb * key * key + amb) * open + (m.albedo * sun * sun * 0.75 + (m.albedo + 0.05) * edge * 0.45) * L.rimCol.rgb * mix(0.6, 1.0, open);
  c += m.albedo * m.thin * (L.rimCol.rgb * 0.30 + L.keyCol.rgb * 0.18) * (0.25 + graze) * mix(0.5, 1.0, open);
  if (m.metal > 0.0) {
    // polished: the room in it, a bright sky with the lamp in it, a dark horizon, and the window below
    float3 R = float3(2.0 * N.z * N.xy, 2.0 * N.z * N.z - 1.0);
    float sky = smoothstep(-0.05, 0.55, R.y), band = exp(-pow((R.y - 0.62) / 0.20, 2.0)) + 0.35 * exp(-pow((R.y - 0.12) / 0.06, 2.0));
    float3 room = mix(L.ambBot.rgb * 0.8 + L.below.rgb * 0.9 * smoothstep(0.0, -0.7, R.y), L.ambTop.rgb * 0.9 + L.keyCol.rgb * 0.18, sky)
                + (L.ambTop.rgb * 0.8 + L.keyCol.rgb * 0.42) * band * mix(0.5, 1.0, shade)
                + L.keyCol.rgb * pow(saturate(dot(R, L.keyDir.xyz)), 14.0) * 1.1 * shade + L.rimCol.rgb * pow(saturate(dot(R, L.rimDir.xyz)), 10.0) * 0.8;
    c = mix(c, m.albedo * room * mix(0.35, 1.0, open), m.metal);
  }
  // what shines: the lights as broad soft patches, and the sky along the rim
  float3 Hk = normalize(L.keyDir.xyz + float3(0.0, 0.0, 1.0)), Hr = normalize(L.rimDir.xyz + float3(0.0, 0.0, 1.0));
  float pw = mix(10.0, 60.0, m.gloss);
  c += m.gloss * (L.keyCol.rgb * pow(saturate(dot(N, Hk)), pw) * shade * 0.55 + L.rimCol.rgb * pow(saturate(dot(N, Hr)), pw) * 0.40
                  + L.ambTop.rgb * (0.10 + graze) * saturate(N.y * 0.6 + 0.4) * 0.45) * open;
  return c;
}

// ------------------------------------------------------------------ looking at it
// B is a creature: near(q) picks what this ray can meet, d(p) the distance, skin(p) what it is made of there.
template <typename B> float3 settle_carve_look(thread const B& b, float3 p, constant SettleCarve& U, SettleLight L) {
  const float e = 0.16; const float2 k = float2(1.0, -1.0);
  float3 N = normalize(k.xyy * b.d(p + k.xyy * e) + k.yyx * b.d(p + k.yyx * e) + k.yxy * b.d(p + k.yxy * e) + k.xxx * b.d(p + k.xxx * e));
  // less light in the folds, and behind whatever stands in the way of the key light
  float open = 1.0 - saturate((0.7 - b.d(p + N * 0.7)) * 0.40 + (1.8 - b.d(p + N * 1.8)) * 0.20 + (3.6 - b.d(p + N * 3.6)) * 0.09);
  float shade = 1.0, t = 0.9;
  for (int i = 0; i < 5; i++) { float d = b.d(p + L.keyDir.xyz * t + N * 0.25); shade = min(shade, saturate(0.5 + 2.2 * d / t)); t += clamp(d, 0.8, 2.6); }
  return settle_skin_lit(b.skin(p), p, N, open, shade, U.size.w, L);
}
template <typename B> float4 settle_carve(thread B& b, float2 q, constant SettleCarve& U, constant SettleFrame& F, SettleLight L) {
  if (!b.near(q)) return float4(0.0);
  float px = F.size.z * U.at.z, z = U.size.y, was = 1e3, low = 1e3, lowZ = 0.0;      // px: pixels in one of its units
  float4 rim = float4(0.0); bool open = true, hit = false;
  for (int i = 0; i < 44; i++) {
    float d = b.d(float3(q, z));
    if (d < 0.03) { hit = true; break; }
    // a ray that only just misses an edge takes a share of its colour: smooth outlines, inside the shape as well
    if (d < low) { low = d; lowZ = z; }
    if (open && d > was && low * px < 1.0 && d > low + 0.25) {
      float k = 1.0 - low * px;
      rim = float4(settle_carve_look(b, float3(q, lowZ), U, L), 1.0) * k; open = false;
    }
    if (!open || d > low + 0.6) low = 1e3;
    was = d;
    z -= max(d * 0.92, 0.04);
    if (z < -U.size.z) break;
  }
  float4 c = float4(0.0);
  if (hit) c = float4(settle_carve_look(b, float3(q, z), U, L), 1.0);
  else if (open && low * px < 1.0) { float k = 1.0 - low * px; c = float4(settle_carve_look(b, float3(q, lowZ), U, L), 1.0) * k; }
  c = rim + c * (1.0 - rim.a);
  return c * (U.at.w * F.more.x);
}
