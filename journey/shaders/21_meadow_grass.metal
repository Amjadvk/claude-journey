// The meadow's grass. Tufts of arching blades that lean together, bent and coloured once a frame (meadow_blades_cs): a blade
// is a curve with a colour at its foot and one at its tip, so neighbours stay close in tone and the light falls softly from
// the sunlit tops into the shade below. Plumes and flowers (meadow_tops_*) have hair and petals finer than a pixel: they are
// textures, blended over everything else.

struct MeadowBladeI { float4 posH; float4 shape; float4 look; };   // base xyz + length; width, rest bend xy, type (0 blade, 3 + kind of its head: stem); hue, height of the grass around, sheaf + own random, where what can be seen of it begins
struct MeadowBlade {
  float4 a;         // foot xyz, width (m)
  float4 b;         // the curve's middle point xyz, where along it the drawn part starts
  float4 c;         // tip xyz, least width drawn (m)
  half4 foot;       // colour at the foot, a: across.x
  half4 tip;        // colour at the tip, a: across.z
  half4 more;       // x stem, y how much of its own detail it can show, z how high the grass around it stands (m), w free
  half4 spare;
};
struct MeadowArgs { uint indexCount; atomic_uint instanceCount; uint indexStart; int baseVertex; uint baseInstance; };

// ---- what the whole field shares: blades, plumes and the ground take these from the same place
// how many of a kind of flower are out: 0…1 for the one with the random number `own`
inline float meadow_flowerOut(float kind, float own, constant MeadowS& S) {
  float bloom = S.b.x, wild = (0.30 + 0.25 * S.a.x) * (1.0 - S.c.x) * (1.0 - S.a.y * 0.5) * (1.0 - S.a.z);
  float amount = kind > 10.5 ? bloom : wild + 0.35 * bloom;
  return sstep(own, own + 0.04, amount);
}
// the gusts running through the field, 0…1
inline float meadow_gust(float2 xz, constant Cam& C) {
  float2 wd = C.p0.xy;
  float2 q = xz * 0.15 - wd * C.camPos.w * C.p0.w;
  float g = vnoise(q) * 0.66 + vnoise(q * 2.1 + 5.0) * 0.34;
  float roll = sin(dot(xz, wd) * 0.7 + (vnoise(xz * 0.3) - 0.5) * 4.0 - C.camPos.w * 1.25) * 0.5 + 0.5;
  return g * g * 1.5 * (0.6 + 0.4 * roll);
}
// the shadows of the clouds crossing the land by day, 1 = in the sun
inline float meadow_cloudlight(float2 xz, constant Cam& C) {
  float n = vnoise(xz * 0.035 - C.p0.xy * C.camPos.w * 0.045 + 3.0) * 0.7 + vnoise(xz * 0.09 - C.p0.xy * C.camPos.w * 0.1) * 0.3;
  return 1.0 - 0.5 * C.p3.x * (1.0 - C.sunCol.w) * sstep(0.44, 0.66, n);
}
// The lie of the grass: low swells a metre or two across, 0 in a hollow, 1 on top (= MeadowGrass.relief, which has it taller there)
// far: 0 close by; 1 some metres off, where the small ones crowd together on the picture and are left out
inline float meadow_relief(float2 p, float far) {
  float n = vnoise(p * 0.27 + float2(11.0, 4.0)) * 0.42 + mix(vnoise(p * 0.66 + float2(2.0, 31.0)), 0.5, 0.6 * far) * 0.38 + mix(vnoise(p * 1.45 + float2(23.0, 8.0)), 0.5, far) * 0.20;
  return sstep(0.26, 0.74, n);
}
// x: how high on a swell a spot lies; y: how much of the sun reaches it. A low sun throws the swells' long soft shadows over the
// field, and those of the trees and hedges beyond the brow; a high one only leaves the near sides, turned away from it, darker.
inline float2 meadow_lie(float2 p, constant Cam& C) {
  float far = sstep(5.0, 10.0, distance(p, C.camPos.xz)), h = meadow_relief(p, far);
  float3 L = C.sunDir.xyz;
  float across = max(length(L.xz), 0.2), rise = L.y / across / 0.55, over = 0.0;
  float2 to = L.xz / across;
  float near = meadow_relief(p + to * 0.55, far);
  over = max(near - h - 0.55 * rise, max(meadow_relief(p + to * 1.6, far) - h - 1.6 * rise, meadow_relief(p + to * 3.6, far) - h - 3.6 * rise));
  float2 q = float2(dot(p, float2(-to.y, to.x)), dot(p, to));
  float trees = sstep(0.42, 0.70, vnoise(float2(q.x * 0.46 + 3.0, q.y * 0.085)) * 0.66 + vnoise(float2(q.x * 1.05 + 40.0, q.y * 0.20 + 7.0)) * 0.34);
  float low = 0.58 * saturate(1.0 - C.p3.x - C.p3.y) + 0.36 * C.p3.y;
  return float2(h, (1.0 - 0.72 * sstep(0.0, 0.46, over)) * (1.0 - low * trees) * clamp(1.03 - 0.62 * (near - h), 0.70, 1.22));
}
struct MeadowTone { float3 tip, foot, through; };
// The grass's own colours at a spot: hue 0…1 is the tuft's, the rest changes over metres.
inline MeadowTone meadow_tone(float2 xz, float hue, float high, constant MeadowS& S, constant Cam& C) {
  float broad = vnoise(xz * 0.17 + 7.0), dry = sstep(0.52, 0.85, vnoise(xz * 0.12 + 21.0));
  float h = saturate(broad * 0.75 + hue * 0.35 - 0.05);
  float3 fresh = mix(float3(0.095, 0.165, 0.060), float3(0.200, 0.245, 0.070), h);
  fresh = mix(fresh, fresh * float3(0.82, 1.08, 0.80), S.a.x * 0.6);
  float3 straw = mix(float3(0.300, 0.235, 0.110), float3(0.360, 0.290, 0.150), hue);
  // here and there another kind of grass grows, bluer and finer
  float blue = sstep(0.54, 0.78, vnoise(xz * 0.55 + 60.0)) * (1.0 - 0.6 * high);
  fresh = mix(fresh, dot(fresh, float3(0.30, 0.55, 0.15)) * float3(0.66, 1.16, 0.62), 0.68 * blue);
  float gold = saturate(S.a.y * (0.55 + 0.9 * dry) + dry * 0.28);
  float3 tip = mix(fresh, straw, gold);
  tip = mix(tip, mix(float3(0.170, 0.125, 0.070), float3(0.235, 0.180, 0.105), hue), S.c.x * 0.65);
  // the low sun is redder than the leaves are green: at dusk the field turns olive and gold
  tip = mix(tip, float3(tip.r * 0.84, tip.g * 1.00, tip.b * 0.92), saturate(1.0 - C.p3.x - C.p3.y));
  // too little colour under the moon to call it green; and the evening sun must not make it acid
  float grey = dot(tip, float3(0.30, 0.55, 0.15));
  tip = mix(tip, grey * float3(0.80, 1.02, 1.10), 0.42 * C.p3.y + 0.34 * saturate(1.0 - C.p3.x - C.p3.y));
  // deeper and cooler down in the hollows
  tip *= mix(float3(0.70, 0.81, 0.84), float3(1.13, 1.10, 1.02), high);
  MeadowTone T;
  T.tip = tip;
  T.foot = tip * mix(float3(0.42, 0.55, 0.45), float3(0.50, 0.46, 0.40), gold);
  T.through = mix(float3(1.16, 1.08, 0.52), float3(1.24, 1.04, 0.62), gold);
  return T;
}
// The sky's light once it has been through the grass; sun: how much sun gets there. In the long shadows of the evening that light
// is all there is, and the grass stays green.
inline float3 meadow_green(float sun, constant Cam& C) {
  return mix(float3(0.72, 1.22, 0.80), float3(0.86, 1.06, 0.98), C.p3.x) * (1.0 + saturate(1.0 - C.p3.x - C.p3.y) * saturate(1.0 - sun) * float3(0.60, 1.05, 0.60));
}
// What shows between the blades close by: the shade in the grass, lit as they are, never dark. sun, green: what reaches it there
inline float3 meadow_between(MeadowTone T, float2 on, float3 sun, float3 green) {
  return T.tip * (sun * (on.x * 0.62 + on.y * T.through) + green * 1.15) * 0.88;
}
// Light on the top of the grass, looking along rd. x: straight on, y: through the leaves.
inline float2 meadow_sunOn(float3 rd, constant Cam& C) {
  float vl = dot(rd, C.sunDir.xyz) * 0.5 + 0.5;
  float v2 = vl * vl, v4 = v2 * v2, v16 = v4 * v4 * v4 * v4;
  return float2(0.16 + 0.60 * saturate(C.sunDir.y * 1.6), 0.07 + 0.30 * v4 * v2 + mix(0.42, 0.55, C.p3.x) * v16 * v16);
}
// the lantern's glow on what stands near it
inline float3 meadow_lamp(float3 p, constant MeadowS& S) {
  float3 d = S.lamp.xyz - p;
  return float3(1.0, 0.42, 0.14) * (2.6 * S.lamp.w / (0.6 + dot(d, d)));
}
// the share of the open sky the boulder leaves to what grows beside it
inline float meadow_byRock(float2 xz, constant Cam& C) {
  float2 q = (xz - C.p1.xz) / float2(1.02, 0.92);
  return mix(0.55, 1.0, sstep(0.80, 1.75, length(q)));
}

// ---- how the grass answers the pointer and the windows: a sheet of springs over the picture, pushed by the moving air
constant int MEADOW_SW = 96, MEADOW_SH = 54;
kernel void meadow_springs_cs(device float4* X [[buffer(0)]], constant float4& U [[buffer(1)]], texture2d<float> flow [[texture(13)]],
                              constant Desk& D [[buffer(13)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(MEADOW_SW, MEADOW_SH);
  float2 w = stir_wind(uv, flow);
  // a window carried across the sky pushes the air down on the field below it as well
  for (int i = 0; i < int(D.info.x); i++) {
    float2 v = D.moves[i].xy * D.moves[i].z;
    float over = uv.y - D.rects[i].w;
    if (over < 0.0 || dot(v, v) < 0.01) continue;
    float side = max(abs(uv.x - (D.rects[i].x + D.rects[i].z) * 0.5) - (D.rects[i].z - D.rects[i].x) * 0.5, 0.0);
    w += float2(v.x, -0.4 * abs(v.x)) * 0.75 * exp(-over * 1.6 - side * side * 40.0);
  }
  float2 push = w * (1.6 / (1.0 + 0.9 * length(w)));
  // the pointer is a hand moving through it: right round it the grass is pushed apart
  float2 away = (uv - D.pointer.xy) * float2(D.info.w, -1.0) / 0.052;
  push += away * exp(0.5 - 0.5 * dot(away, away)) * 1.9 * D.pointer.z * sstep(0.0, 0.5, D.pointer.w);
  float4 s = X[id.y * MEADOW_SW + id.x];
  float dt = U.x;
  // let go it swings back a little past upright, about once a second
  for (int k = 0; k < 2; k++) {
    s.zw += ((push - s.xy) * 38.0 - s.zw * 5.4) * dt * 0.5;
    s.xy += s.zw * dt * 0.5;
  }
  X[id.y * MEADOW_SW + id.x] = clamp(s, -4.0, 4.0);
}
inline float2 meadow_spring(float2 uv, const device float4* X) {
  float2 p = clamp(uv * float2(MEADOW_SW, MEADOW_SH) - 0.5, float2(0.0), float2(MEADOW_SW - 1, MEADOW_SH - 1) - 0.001);
  int2 i = int2(p);
  float2 f = p - float2(i);
  int k = i.y * MEADOW_SW + i.x;
  return mix(mix(X[k].xy, X[k + 1].xy, f.x), mix(X[k + MEADOW_SW].xy, X[k + MEADOW_SW + 1].xy, f.x), f.y);
}

// ---- the curve of a blade of length H bent by `bend` (the way it leans, about radians at the tip)
struct MeadowCurve { float3 mid, tip; };
inline MeadowCurve meadow_curve(float3 foot, float H, float2 bend) {
  float A = length(bend), a = 1.45 * A / (1.0 + 0.55 * A) ;
  a = min(a, 1.45);
  float2 dir = bend / max(A, 1e-4);
  float out = H * (0.66 * a - 0.115 * a * a * a), up = H * (1.0 - 0.31 * a * a);
  MeadowCurve c;
  c.mid = foot + float3(dir.x * out * 0.16, H * (0.60 - 0.09 * a * a), dir.y * out * 0.16);
  c.tip = foot + float3(dir.x * out, up, dir.y * out);
  return c;
}
inline bool meadow_seen(float3 p, float r, constant Cam& C) {
  float4x4 M = C.viewProj;
  float4 cl = M * float4(p, 1.0);
  float sx = sqrt(M[0][0] * M[0][0] + M[1][0] * M[1][0] + M[2][0] * M[2][0] + 1.0);
  float sy = sqrt(M[0][1] * M[0][1] + M[1][1] * M[1][1] + M[2][1] * M[2][1] + 1.0);
  return cl.w > -r && abs(cl.x) < cl.w + r * sx && abs(cl.y) < cl.w + r * sy;
}
// The wind (and the hand passing over it) on something growing at `foot`, H tall; z: how far the hand has laid it over
inline float3 meadow_sway(float3 foot, float H, float own, float gust, float d, constant Cam& C, constant MeadowS& S,
                          constant Desk& D, const device float4* X) {
  float t = C.camPos.w;
  float flutter = sin(t * (1.7 + own * 1.6) + own * 6.28) * (0.025 + 0.07 * gust) / (1.0 + 0.12 * d);
  float2 b = C.p0.xy * (C.p0.z * (0.10 + 0.85 * gust) + flutter);
  float laid = 0.0;
  if (D.info.z > 0.5 || S.f.z > 0.5) {
    float4 cl = C.viewProj * float4(foot + float3(0.0, H * 0.75, 0.0), 1.0);
    float2 uv = desk_uv(cl.xy / max(cl.w, 0.05), D);
    if (cl.w > 0.0 && all(uv > 0.0) && all(uv < 1.0)) {
      float2 q = meadow_spring(uv, X) * (0.85 / (1.0 + 0.10 * d)) * (0.8 + 0.4 * own);
      b += S.e.xy * q.x + S.e.zw * q.y * 0.8;
      laid = min(length(q), 1.2);
    }
  }
  return float3(b, laid);
}

kernel void meadow_blades_cs(const device MeadowBladeI* inst [[buffer(0)]], constant Cam& C [[buffer(1)]], device MeadowBlade* out [[buffer(2)]],
                             device MeadowArgs* args [[buffer(4)]], constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(5)]],
                             constant AtmosS& AS [[buffer(10)]], constant Desk& D [[buffer(13)]], const device float4* X [[buffer(6)]],
                             texture2d<float> HZ [[texture(9)]], uint i [[thread_position_in_grid]]) {
  MeadowBladeI g = inst[i];
  float3 foot = g.posH.xyz;
  float H = g.posH.w;
  if (!meadow_seen(foot + float3(0.0, H * 0.45, 0.0), H * 0.75 + 0.1, C)) return;
  float own = fract(g.look.z), stem = g.shape.w > 2.5 ? 1.0 : 0.0;
  bool flower = g.shape.w > 6.5;
  if (flower && meadow_flowerOut(g.shape.w - 3.0, own, S) < 0.5) return;            // (no stem without its flower)
  float3 v = foot + float3(0.0, H * 0.7, 0.0) - C.camPos.xyz;
  float d = length(v);
  float3 rd = v / d;
  float gust = meadow_gust(foot.xz, C);
  float3 sway = meadow_sway(foot, H, own, gust, d, C, S, D, X);
  float2 bend = g.shape.yz + sway.xy * (flower ? 0.6 : stem > 0.5 ? 0.42 : 1.0);     // (the same as its head: meadow_tops_cs)
  // something is standing in it (the fox): it leans out of its way and lies in its shade
  float shade = 0.0;
  if (S.f.w > 0.0 && stem < 0.5) {
    float2 q = foot.xz - S.f.xy;
    shade = S.f.w * exp(-dot(q, q) / 0.10);
    bend += normalize(q + 1e-4) * shade * 0.22;
  }
  MeadowCurve cv = meadow_curve(foot, H, bend);

  // No blade is drawn thinner than about a pixel and a half: thinner ones break up and sparkle. Far ones give up their own
  // shade for the field's.
  float pxm = C.viewport.z * C.viewport.y * 0.5 / d;
  float fine = sstep(1.2, 5.0, g.shape.x * pxm);
  // across the way it bends, turned a little toward us so that no blade is seen edge-on, as a line
  float2 view = normalize(rd.xz), right = float2(-view.y, view.x);
  float2 rest = normalize(g.shape.yz + 1e-4);
  float2 side = float2(rest.y, -rest.x);
  side = normalize(side * (dot(side, right) < 0.0 ? -1.0 : 1.0) + right * 0.55);

  // (the light is taken where its tip is: that is what one sees of it, and what stands beside it on the picture then shares its tone)
  float2 lie = meadow_lie(cv.tip.xz, C);
  MeadowTone T = meadow_tone(cv.tip.xz, mix(0.5, g.look.x, 0.3 + 0.7 * fine), lie.x, S, C);
  float2 on = meadow_sunOn(rd, C);
  float sun = meadow_cloudlight(cv.tip.xz, C) * lie.y, open = meadow_byRock(foot.xz, C);
  // how high its tip stands in the grass around it: what is overtopped stays in the shade
  float stand = saturate((cv.tip.y - foot.y) / max(g.look.y, 0.05));
  float top = mix(0.78, 1.0, sstep(0.35, 0.95, stand));
  float3 amb = R.ambTop.rgb * meadow_green(lie.y, C) * open;
  // where a gust lays the grass over, its flat sides mirror the sky: the silver waves in a field
  float lay = 0.85 * sstep(0.12, 0.95, gust) + 0.6 * sway.z;
  float3 sheen = (R.ambTop.rgb * float3(0.16, 0.21, 0.18) + C.sunCol.rgb * float3(0.024, 0.031, 0.021) * (1.0 + 1.6 * on.y)) * lay * (0.8 + 0.2 * own);
  float3 tip = T.tip * (C.sunCol.rgb * sun * (on.x * 0.62 + on.y * T.through) * top * mix(0.55, 1.0, open) + amb * 1.15) + sheen * open * sun;
  // tufts differ a little, the blades of one hardly do
  tip *= (0.86 + 0.28 * vnoise(cv.tip.xz * 2.1 + 50.0)) * (0.97 + 0.06 * mix(0.5, own, fine));
  float3 low = T.foot * (C.sunCol.rgb * sun * (0.07 + on.y * 0.26) * open + mix(R.ambBot.rgb, amb, 0.6) * 0.80);
  // light finds its way down between them: the shade is a deep green, never a black gap; some metres off it closes up altogether
  low = mix(low, tip * mix(0.66, 0.80, sstep(3.5, 8.0, d)), mix(0.86, 0.94, sstep(3.5, 8.0, d)));
  tip *= 1.0 - 0.30 * shade; low *= 1.0 - 0.50 * shade;
  float snow = S.a.z * (0.5 + 0.5 * sstep(0.2, 0.7, vnoise(foot.xz * 1.3) + 0.35 * own));
  if (snow > 0.0) {
    float3 white = float3(0.66, 0.70, 0.78);
    tip = mix(tip, white * (C.sunCol.rgb * sun * (on.x * 0.5 + on.y * 0.35) + amb * 1.45), snow * 0.88);
    low = mix(low, white * amb * 1.0, snow * 0.62);
  }
  if (S.lamp.w > 0.0) { float3 l = meadow_lamp(cv.tip, S); tip += T.tip * l; low += T.foot * l * 0.35; }
  if (stem > 0.5) {
    // a plume's stalk is straw, and carries the light up into the head
    float ripe = sstep(0.5, 0.7, g.look.x) * (1.0 - S.a.z * 0.6);
    float3 straw = float3(0.40, 0.34, 0.17) * (C.sunCol.rgb * sun * (on.x * 0.60 + on.y * 0.95) + amb * 1.05);
    tip = mix(tip * float3(1.14, 1.14, 1.02), straw, ripe * 0.80);
  }

  float3 haze = meadow_haze(v, HZ, AS, C);
  float f = meadow_fogAmount(d, cv.tip.y, C), f0 = meadow_fogAmount(d, foot.y + 0.1, C);
  MeadowBlade b;
  b.a = float4(foot, g.shape.x);
  // a stem comes up out of the grass: what stands between the blades is not drawn over them
  b.b = float4(cv.mid, stem > 0.5 ? max(g.look.w, min(0.80 * g.look.y / max(cv.tip.y - foot.y, 0.05), 0.60)) : g.look.w);
  b.c = float4(cv.tip, (stem > 0.5 && !flower ? 2.3 : 1.55) / pxm);
  b.foot = half4(half3(mix(low, haze, f0)), half(side.x));
  b.tip = half4(half3(mix(tip, haze, f)), half(side.y));
  b.more = half4(half(stem), half(fine), half(g.look.y), 0.0h);
  b.spare = half4(0.0h);
  uint sheaf = uint(g.look.z);
  uint at = atomic_fetch_add_explicit(&args[sheaf].instanceCount, 1u, memory_order_relaxed);
  out[args[sheaf].baseInstance + at] = b;
}

// (taken inside the blade: at the edge of something this thin a colour would otherwise be carried on past it, as bright specks)
struct MeadowBladeOut { float4 pos [[position]]; half3 col [[centroid_perspective]]; half2 q [[centroid_perspective]]; };   // q: across -1…1, how much of its own detail shows
inline MeadowBladeOut meadow_bladeCorner(float2 bv, const device MeadowBlade& b, constant Cam& C) {
  float stem = float(b.more.x), up = 1.0 - bv.y;
  float y = 1.0 - (1.0 - b.b.w) * mix(up, up * up, stem), k = 1.0 - y;
  float w = b.a.w * mix(min(1.0, 0.62 + 1.4 * y) * (1.0 - y * y * (0.55 + 0.45 * y)), 1.0 - 0.45 * y, stem);
  // (the last corner is the point itself)
  w = max(w, b.c.w * (1.0 - 0.45 * y));
  w *= mix(1.0, smoothstep(0.0, 0.16, y - b.b.w), stem);
  float3 p = b.a.xyz * (k * k) + b.b.xyz * (2.0 * k * y) + b.c.xyz * (y * y);
  p.xz += float2(float(b.foot.a), float(b.tip.a)) * (bv.x * w);
  MeadowBladeOut o;
  o.pos = C.viewProj * float4(p, 1.0);
  // the light falls off with the depth in the grass, not along each blade: neighbours at one height are one tone
  half h = half(smoothstep(0.0, float(b.more.z), p.y - b.a.y));
  o.col = mix(b.foot.rgb, b.tip.rgb, h * (0.5h + 0.5h * h));
  o.q = half2(half(bv.x * 2.0), b.more.y);
  return o;
}
vertex MeadowBladeOut meadow_blade_vs(const device float2* mesh [[buffer(0)]], const device MeadowBlade* inst [[buffer(4)]],
                                      uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]]) {
  return meadow_bladeCorner(mesh[vid], inst[iid], C);
}
fragment half4 meadow_blade_far_fs(MeadowBladeOut in [[stage_in]]) { return half4(in.col, 1.0h); }
// close by a blade is a shallow gutter: one half a little lighter than the other, its thin edges glowing
fragment half4 meadow_blade_fs(MeadowBladeOut in [[stage_in]]) {
  half x = clamp(in.q.x, -1.0h, 1.0h);      // (where a blade turns over it is a sliver, and there this can run far out: a white dot)
  return half4(in.col * (1.0h + in.q.y * (0.05h * x + 0.08h * x * x - 0.03h)), 1.0h);
}

// ------------------------------------------------------------------ the ground under it, and the slopes past the last blades
struct MeadowGroundV { float4 pos; float4 nrm; };
struct MeadowGroundOut { float4 pos [[position]]; half3 col; float3 wpos; };
vertex MeadowGroundOut meadow_ground_vs(const device MeadowGroundV* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]],
                                        constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(5)]], constant AtmosS& AS [[buffer(10)]],
                                        texture2d<float> HZ [[texture(9)]]) {
  float3 p = V[vid].pos.xyz, N = V[vid].nrm.xyz;
  float3 v = p - C.camPos.xyz;
  float d = length(v);
  float3 rd = v / d;
  float2 lie = meadow_lie(p.xz, C);
  MeadowTone T = meadow_tone(p.xz, 0.5, lie.x, S, C);
  float2 on = meadow_sunOn(rd, C);
  float sun = meadow_cloudlight(p.xz, C) * lie.y, open = meadow_byRock(p.xz, C);
  float gust = meadow_gust(p.xz, C);
  // close by it only shows in the gaps between the blades, and is lit as they are
  float bare = sstep(4.0, 16.0, d), slope = mix(1.15, 0.75 + 0.5 * saturate(dot(N, C.sunDir.xyz) * 1.5), bare);
  float3 amb = R.ambTop.rgb * open;
  float3 far = T.tip * (C.sunCol.rgb * sun * slope * (on.x * 0.55 + on.y * T.through * 0.8) + amb)
             + (R.ambTop.rgb * float3(0.11, 0.15, 0.12) + C.sunCol.rgb * float3(0.018, 0.024, 0.014)) * sstep(0.18, 0.85, gust) * sun;
  float3 col = mix(meadow_between(T, on, C.sunCol.rgb * sun * mix(0.55, 1.0, open), amb * meadow_green(lie.y, C)), far * 0.74, bare);
  col = mix(col, float3(0.66, 0.70, 0.78) * (C.sunCol.rgb * sun * (on.x * 0.5 + on.y * 0.3) + amb * 1.2) * mix(0.5, 1.0, sstep(4.0, 16.0, d)), S.a.z * 0.85);
  col += T.foot * meadow_lamp(p, S);
  MeadowGroundOut o;
  o.pos = C.viewProj * float4(p, 1.0);
  o.wpos = p;
  o.col = half3(mix(col, meadow_haze(v, HZ, AS, C), meadow_fogAmount(d, p.y, C)));
  return o;
}
fragment half4 meadow_ground_fs(MeadowGroundOut in [[stage_in]]) { return half4(in.col, 1.0h); }

// ------------------------------------------------------------------ plumes and flowers
struct MeadowTopI { float4 posH; float4 shape; float4 look; };     // the stem it stands on (as a blade); length, bend xy, kind; hue, height of the grass around, own random, size
struct MeadowTop {
  float4 a;        // the start of the head, half width
  float4 b;        // the middle of its curve, picture (layer)
  float4 c;        // its end, 1 = a flower
  half4 side;      // a plume: across it; a flower: the way it faces, times how far it domes; w how much of it to show
  half4 core;      // colour in the thick of it, a: spare
  half4 rim;       // colour of the loose hair and thin petals with the light behind them
};
constant int MEADOW_PLUMES = 4;
kernel void meadow_tops_cs(const device MeadowTopI* inst [[buffer(0)]], constant Cam& C [[buffer(1)]], device MeadowTop* out [[buffer(2)]],
                           constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(5)]], constant AtmosS& AS [[buffer(10)]],
                           constant Desk& D [[buffer(13)]], const device float4* X [[buffer(6)]], texture2d<float> HZ [[texture(9)]],
                           uint i [[thread_position_in_grid]]) {
  MeadowTopI g = inst[i];
  float3 foot = g.posH.xyz;
  float H = g.posH.w, len = g.shape.x, own = g.look.z;
  MeadowTop o;
  o.side = half4(0.0h);
  if (!meadow_seen(foot + float3(0.0, H * 0.8, 0.0), H * 0.4 + len + 0.1, C)) { out[i] = o; return; }
  bool flower = g.shape.w > 3.5;
  float3 v = foot + float3(0.0, H, 0.0) - C.camPos.xyz;
  float d = length(v);
  float3 rd = v / d;
  float show = flower ? meadow_flowerOut(g.shape.w, own, S) : 1.0;
  float gust = meadow_gust(foot.xz, C);
  float2 bend = g.shape.yz + meadow_sway(foot, H, own, gust, d, C, S, D, X).xy * (flower ? 0.6 : 0.42);
  MeadowCurve cv = meadow_curve(foot, H, bend);
  float2 view = normalize(rd.xz), right = float2(-view.y, view.x);
  float2 on = meadow_sunOn(rd, C);
  float sun = meadow_cloudlight(foot.xz, C) * mix(meadow_lie(foot.xz, C).y, 1.0, flower ? 0.3 : 0.75);       // (they stand up into the light)
  float3 haze = meadow_haze(v, HZ, AS, C);
  float f = meadow_fogAmount(d, cv.tip.y, C);
  float pxm = C.viewport.z * C.viewport.y * 0.5 / d;
  float3 amb = R.ambTop.rgb, lamp = S.lamp.w > 0.0 ? meadow_lamp(cv.tip, S) : float3(0.0);
  float3 core, rim;
  if (!flower) {
    float3 T = normalize(cv.tip - cv.mid);
    float2 lean = normalize(bend + 1e-4);
    float sag = (g.shape.w > 1.5 ? 0.12 : 0.02) + 0.20 * gust * C.p0.z + 0.10 * (own - 0.3);
    float3 s = mix(cv.mid, cv.tip, 0.86);
    o.a = float4(s, g.look.w);
    o.b = float4(s + T * len * 0.55, g.shape.w);
    o.c = float4(s + T * len * 0.92 + float3(lean.x * sag, -0.75 * sag, lean.y * sag) * len, 0.0);
    float3 sd = normalize(cross(normalize(o.c.xyz - s), rd));
    o.side = half4(half3(sd), half(show));
    // pale, silky hair: straw to rose, with the low sun in it
    float3 hair = mix(float3(0.52, 0.50, 0.29), float3(0.56, 0.39, 0.31), saturate(sstep(0.35, 0.75, vnoise(foot.xz * 0.2 + 31.0)) + 0.7 * (g.look.x - 0.5)));
    hair *= 0.72 + 0.45 * fract(own * 7.31);                       // (some are still young and dull, some ripe)
    hair = mix(hair, float3(0.72, 0.75, 0.82), S.a.z * 0.7);
    // with a low sun behind them the thick of them is dark and the loose hair burns
    float low = saturate(1.0 - C.p3.x - C.p3.y), v = dot(rd, C.sunDir.xyz) * 0.5 + 0.5;
    core = hair * (C.sunCol.rgb * sun * (on.x * 0.50 + on.y * mix(0.75, 0.35, low)) + amb * 0.80 + lamp);
    rim = hair * (C.sunCol.rgb * sun * (on.x * 0.70 + on.y * mix(3.2, 4.4, low) + low * 0.7 * v * v * v) + amb * 1.35 + lamp * 1.5);
  } else {
    // each looks its own way, most of them up to the light: many are seen from the side, few full in the face
    float way = own * 40.0, tilt = 0.25 + 0.75 * fract(own * 13.7);
    float3 n = normalize(float3(sin(way), 0.0, cos(way)) * tilt + float3(-rd.x, 0.0, -rd.z) * 0.60 + float3(bend.x, 0.0, bend.y) * 0.4 + float3(0.0, 0.85, 0.0));
    float3 ax = normalize(cross(float3(0.0, 1.0, 0.0), n)), ay = cross(n, ax);
    float turn = own * 6.28, r = max(g.look.w, 1.6 / pxm) * show;
    float3 u = (ax * cos(turn) + ay * sin(turn)) * r, w = (ay * cos(turn) - ax * sin(turn)) * r;
    o.a = float4(cv.tip, g.shape.w);
    o.b = float4(u, 0.0);
    o.c = float4(w, 1.0);
    show = sstep(0.02, 0.10, show) * sstep(0.35, 1.2, g.look.w * pxm);
    o.side = half4(half3(n * r * (g.shape.w == 5.0 ? 0.46 : 0.26)), half(show));
    float3 petal = (1.0 - 0.35 * C.p3.y) * (g.shape.w > 10.5 ? S.b.yzw * float3(0.8, 0.75, 0.75)
                 : g.look.x < 0.38 ? float3(0.60, 0.56, 0.46) : g.look.x < 0.62 ? float3(0.80, 0.55, 0.09)
                 : g.look.x < 0.82 ? float3(0.42, 0.30, 0.66) : float3(0.75, 0.30, 0.38));
    petal *= 0.80 + 0.30 * fract(own * 29.3);
    core = petal * (C.sunCol.rgb * sun * (on.x * 0.7 + on.y * 0.7) + amb * 1.15 + lamp);
    rim = petal * (C.sunCol.rgb * sun * (on.x * 0.7 + on.y * 1.4) + amb * 1.35 + lamp);
  }
  o.core = half4(half3(mix(core, haze, f)), 0.0h);
  o.rim = half4(half3(mix(rim, haze, f)), 0.0h);
  out[i] = o;
}

struct MeadowTopOut { float4 pos [[position]]; float2 uv; half3 core [[flat]]; half3 rim [[flat]]; half show [[flat]]; ushort layer [[flat]]; half lit; };
vertex MeadowTopOut meadow_top_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device MeadowTop* T [[buffer(0)]], constant Cam& C [[buffer(1)]]) {
  const device MeadowTop& m = T[iid];
  MeadowTopOut o;
  o.core = m.core.rgb; o.rim = m.rim.rgb; o.show = m.side.w;
  float x = (vid & 1) ? 1.0 : -1.0, y = float(vid >> 1) / 6.0;
  if (m.side.w <= 0.0h) { o.pos = float4(0.0, 0.0, -1.0, 1.0); o.uv = 0.0; o.layer = 0; o.lit = 0.0h; return o; }
  float3 p;
  if (m.c.w > 0.5) {
    // a shallow dome of six sides, its middle raised: seen from the side it still has a shape
    float an = y * 2.0 * M_PI_F, mid = (vid & 1) ? 0.0 : 1.0;
    float2 q = float2(cos(an), sin(an)) * 1.155 * (1.0 - mid);
    float3 out = m.b.xyz * q.x + m.c.xyz * q.y, up = float3(m.side.xyz);
    p = m.a.xyz + out + up * (mid - 0.35);
    o.layer = ushort(m.a.w);
    // the side turned to the ground is in its own shade
    o.lit = half(clamp(0.92 + 0.42 * normalize(out + up * 1.6).y - 0.30 * (1.0 - mid), 0.4, 1.25));
    o.uv = q * 0.5 + 0.5;
  } else {
    float k = 1.0 - y;
    p = m.a.xyz * (k * k) + m.b.xyz * (2.0 * k * y) + m.c.xyz * (y * y) + float3(m.side.xyz) * (x * m.a.w);
    o.layer = ushort(m.b.w);
    o.lit = 1.0h;
    o.uv = float2(x * 0.5 + 0.5, 1.0 - y);
  }
  o.pos = C.viewProj * float4(p, 1.0);
  // (both stand a hand's breadth in front of the blades they grow among, so that these do not cut them into stripes)
  float4 front = C.viewProj * float4(p + normalize(C.camPos.xyz - p) * (m.c.w > 0.5 ? 0.10 : 0.17), 1.0);
  o.pos.z = front.z / front.w * o.pos.w;
  return o;
}
constexpr sampler meadowHair(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
fragment half4 meadow_top_fs(MeadowTopOut in [[stage_in]], texture2d_array<half> P [[texture(0)]], texture2d_array<half> F [[texture(1)]]) {
  half3 t = in.layer < 4 ? P.sample(meadowHair, in.uv, in.layer).rgb : F.sample(meadowHair, in.uv, in.layer - 4).rgb;
  // (small on the picture its hairs melt into one: its edge stays the looser part)
  half side = half(in.uv.x) * 2.0h - 1.0h, loose = in.layer < 4 ? saturate(t.g * 0.55h + side * side * 1.5h + 0.10h) : t.g;
  half a = t.r * in.show * (in.layer < 4 ? 0.88h - 0.30h * loose : 0.94h);
  half3 col = mix(in.core, in.rim, loose) * (0.45h + 1.0h * t.b) * in.lit;
  return half4(col * a, a);
}

// ---- their pictures, painted once. r = how much of it covers, g = how loose and thin it is there, b = shade
inline float meadow_hair(float2 p, float2 a, float2 b, float2 c, float w) {
  // distance to a bent hair (two straight halves are enough at this size), thinning toward its end
  float best = 0.0;
  float2 m = a * 0.25 + b * 0.5 + c * 0.25;
  for (int i = 0; i < 2; i++) {
    float2 s = i == 0 ? a : m, e = i == 0 ? m : c;
    float2 pa = p - s, ba = e - s;
    float k = saturate(dot(pa, ba) / dot(ba, ba));
    float along = (float(i) + k) * 0.5;
    float r = length(pa - ba * k);
    best = max(best, saturate(1.0 - r / w) * (1.0 - along * 0.92));
  }
  return best;
}
kernel void meadow_plume_bake(texture2d_array<float, access::write> T [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
  float2 size = float2(T.get_width(), T.get_height());
  float2 uv = (float2(gid.xy) + 0.5) / size;
  int layer = int(gid.z);
  bool feather = layer >= 2;
  // in units of the head's half width: x -1…1, y 0 at the foot … L at the tip. Hair of every length grows from the stalk, few of
  // it long: the head thins out to nothing and has no outline.
  const float L = 7.0;
  float2 p = float2(uv.x * 2.0 - 1.0, (1.0 - uv.y) * L);
  float open = 1.0, loose = 0.0, shade = 0.0, sum = 1e-4;
  const int n = 900;
  float widest = feather ? 0.92 : 0.66;
  for (int i = 0; i < n; i++) {
    float h1 = hash2i(int2(i, 40 + layer)), h2 = hash2i(int2(i, 50 + layer)), h3 = hash2i(int2(i, 60 + layer)), h4 = hash2i(int2(i, 70 + layer));
    float s = (float(i) + h1) / float(n);
    float side = (i & 1) ? 1.0 : -1.0;
    float body = pow(sin(clamp(0.08 + 0.92 * (1.0 - pow(1.0 - s, feather ? 1.5 : 1.15)), 0.0, 1.0) * 3.1416), 0.7);
    float reach = (0.12 + 0.88 * pow(h2, 1.5)) * body * widest * (feather && side < 0.0 ? 0.8 : 1.0);
    float2 a = float2((h3 - 0.5) * 0.16 * body, s * L * 0.80), c, b;
    if (feather) { c = a + float2(side * reach, 0.8 + 0.9 * h4); b = a + float2(side * reach * 0.62, 0.35); }     // long, blown along
    else { c = a + float2(side * reach, 0.45 + 0.45 * h4); b = a + float2(side * reach * 0.60, 0.16); }           // bristles round a spike
    if (abs(p.x) > 1.0 || p.y < a.y - 0.1 || p.y > c.y + 0.1) continue;
    float k = meadow_hair(p, a, b, c, 0.036) * 0.21;
    open *= 1.0 - k;
    loose += k * saturate(abs(p.x) * 1.7); shade += k * (0.40 + 0.60 * h4); sum += k;
  }
  float s = p.y / (L * 0.90);
  float body = pow(sin(saturate(0.05 + 0.95 * s) * 3.1416), 0.7) * step(s, 1.0);
  // the thick of it: soft grains along the stalk
  float grain = vnoise(float2(p.x * 9.0 + float(layer) * 9.0, p.y * 5.0));
  float wide = (feather ? 0.17 : 0.26) * body;
  float core = body > 0.0 ? exp(-p.x * p.x / max(wide * wide, 1e-4)) * (0.30 + 0.30 * grain) * saturate(body * 2.0) : 0.0;
  float a = 1.0 - open * (1.0 - core);
  a *= sstep(0.0, 0.5, p.y) * sstep(1.0, 0.7, abs(p.x)) * (1.0 - sstep(L * 0.92, L, p.y));
  float g = saturate(loose / sum) * (1.0 - core * 0.6);
  T.write(float4(a, g, mix(shade / sum, 0.35 + 0.5 * grain, core), 1.0), gid.xy, gid.z);
}

inline float meadow_petal(float2 q, float len, float wide, float notch) {   // q: along, across; 1 inside
  float x = q.x / len;
  if (x < 0.0 || x > 1.0) return 0.0;
  float w = wide * sqrt(saturate(x * 1.6)) * sqrt(saturate((1.0 - x) * 3.0 - notch * exp(-q.y * q.y / (wide * wide * 0.08))));
  return sstep(0.02, -0.02, abs(q.y) - w);
}
kernel void meadow_flower_bake(texture2d_array<float, access::write> T [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
  float2 p = (float2(gid.xy) + 0.5) / float(T.get_width()) * 2.0 - 1.0;
  int layer = int(gid.z);
  float a = 0.0, thin = 0.0, shade = 0.5;
  if (layer == 1) {
    // an umbel: many tiny blossoms in one flat head
    for (int i = 0; i < 70; i++) {
      float r = sqrt((float(i) + 0.5) / 70.0) * 0.86, an = float(i) * 2.39996 + hash2i(int2(i, 5)) * 0.5;
      float2 q = p - float2(cos(an), sin(an)) * r * (0.92 + 0.16 * hash2i(int2(i, 6)));
      float k = sstep(0.095, 0.045, length(q) * (0.85 + 0.25 * cos(atan2(q.y, q.x) * 5.0 + float(i))));
      if (k > a) { a = k; shade = 0.35 + 0.4 * hash2i(int2(i, 7)) + 0.2 * (1.0 - r); thin = 0.6 * r; }
    }
  } else {
    // open flowers: many narrow petals, or five round ones
    int n = layer == 0 ? 17 : (layer == 2 ? 5 : (layer == 7 ? 6 : 8));
    float len = 0.94, wide = layer == 0 ? 0.13 : (layer == 2 ? 0.44 : (layer == 7 ? 0.36 : 0.26));
    for (int i = 0; i < n; i++) {
      float an = (float(i) + 0.25 * hash2i(int2(i, 11 + layer))) / float(n) * 6.2832;
      float2 dir = float2(cos(an), sin(an));
      float2 q = float2(dot(p, dir), dot(p, float2(-dir.y, dir.x)));
      float k = meadow_petal(q, len * (0.88 + 0.12 * hash2i(int2(i, 13 + layer))), wide, layer == 2 ? 0.8 : 0.0);
      if (k > 0.01 && k >= a * 0.999) {
        a = max(a, k);
        shade = 0.30 + 0.35 * sstep(0.1, 0.7, q.x) + 0.10 * sin(q.y * 60.0) * sstep(0.2, 0.5, q.x) + 0.12 * hash2i(int2(i, 17 + layer)) - 0.10 * sstep(0.0, wide, abs(q.y));
        thin = sstep(0.25, 0.95, q.x);
      }
    }
    // the eye of it: a small dark-gold cushion (shade only; the petal's colour carries it)
    float eye = sstep(layer == 0 ? 0.26 : 0.17, layer == 0 ? 0.20 : 0.10, length(p));
    shade = mix(shade, 0.02 + 0.22 * vnoise(p * 22.0), eye * (layer == 0 ? 0.8 : 0.6));
    thin *= 1.0 - eye;
    a = max(a, eye);
  }
  T.write(float4(a, thin, saturate(shade), 1.0), gid.xy, gid.z);
}
