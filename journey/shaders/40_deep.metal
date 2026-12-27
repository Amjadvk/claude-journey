// The deep sea: water, light shafts, the surface seen from below, fish schools and a whale, jellyfish,
// marine snow, the mascot's glass bubble and its lamp. Every symbol here is prefixed deep_.
// Cam params: p0 = (depth 0 surface … 1 deep, dark 0…1, lamp 0…1, aspect); p1 = lamp xyz;
//             p2 = bubble centre xyz, w radius; p3 = (water fog density, bubble trail 0…1, night glow 0…1, water brightness for the hour)
// Fish kinds (school.extra.w): 0 sardine, 1 gold-striped fusilier, 2 dusky jack, 3 whale, 4 manta ray.

inline float3 deep_water(float3 d, float D) {
  float k = sstep(-0.6, 0.9, d.y);
  k *= k;
  float3 c0 = mix(float3(0.003, 0.011, 0.022), float3(0.03, 0.10, 0.15), k);
  float3 c1 = mix(float3(0.022, 0.09, 0.13), float3(0.085, 0.27, 0.35), k);
  return mix(c1, c0, D);
}
inline float deep_light(constant Cam& C) { return C.sunCol.g / 0.66; }
// the water's own glow follows the hour: a little brighter by day, much darker at night
inline float3 deep_waterK(constant Cam& C, float3 d, float D) { return deep_water(d, D) * C.p3.w; }

// looking up through the surface: Snell's window with a wavy rim, ripples, and the sun
inline float3 deep_surface(float3 d, float D, float t, float3 L) {
  float shallow = (1.0 - D) * (1.0 - D);
  if (shallow < 0.002 || d.y < 0.25) return float3(0.0);
  float2 q = d.xz / max(d.y, 0.05);
  float wob = fbmN(q * 2.2 + float2(t * 0.15, -t * 0.11), 3) - 0.5;
  float cosT = d.y + wob * 0.05;
  float win = sstep(0.64, 0.70, cosT);
  float rim = exp(-pow((cosT - 0.665) * 40.0, 2.0));
  float rip = fbmN(q * 5.0 + float2(-t * 0.25, t * 0.2), 4);
  // the sky through moving water: deep blue in the hollows of the waves, light on their backs, bright threads where they focus it
  float fold = 1.0 - abs(2.0 * fbmN(q * 3.4 + float2(t * 0.21, -t * 0.17) + wob * 1.4, 4) - 1.0);
  float3 sky = mix(float3(0.028, 0.130, 0.225), float3(0.150, 0.345, 0.440), sstep(0.28, 0.74, rip)) + float3(0.36, 0.50, 0.50) * pow(fold, 13.0) * (0.15 + 1.1 * sstep(0.35, 0.75, rip));
  float3 ds = normalize(d + float3(wob * 0.08, 0.0, wob * 0.08));
  float sun = pow(saturate(dot(ds, L)), 260.0) * 5.0 + pow(saturate(dot(d, L)), 16.0) * 0.5;
  float3 c = sky * win + float3(0.3, 0.55, 0.65) * rim * 0.32 + float3(1.0, 0.96, 0.88) * sun * win;
  c += float3(0.04, 0.14, 0.18) * (1.0 - win) * sstep(0.25, 0.6, d.y) * (0.4 + rip);
  return c * shallow;
}

// god rays converging on the light, as seen at infinity
inline float deep_rays(float3 d, float3 L, float t) {
  float3 e1 = normalize(cross(L, float3(0.0, 0.0, 1.0)));
  float3 e2 = cross(L, e1);
  float2 pr = float2(dot(d, e1), dot(d, e2));
  float2 dir = pr / max(length(pr), 1e-4);
  float ca = cos(t * 0.004), sa = sin(t * 0.004);
  dir = float2(dir.x * ca - dir.y * sa, dir.x * sa + dir.y * ca);
  float n = fbmN(dir * 6.0 + float2(0.0, t * 0.02), 3);
  float n2 = vnoise(dir * 19.0 + float2(t * 0.015, 3.0));
  float r = pow(saturate(n * 0.85 + n2 * 0.3 - 0.25), 2.0);
  return r * sstep(-0.3, 0.85, dot(d, L));
}

fragment float4 deep_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 d = viewRay(in.ndc, C);
  float D = C.p0.x, t = C.camPos.w;
  float3 L = C.sunDir.xyz;
  float3 col = deep_waterK(C, d, D);
  col += C.sunCol.rgb * deep_rays(d, L, t) * 0.3;
  col += deep_surface(d, D, t, L) * C.p3.w * C.p3.w;
  return float4(col * (1.0 - C.p0.y), 1.0);
}

// ------------------------------------------------------------------ sea floor
struct deep_TVert { float4 pos; float4 nrm; };
struct deep_TOut { float4 pos [[position]]; float3 wpos; float3 n; float rays; };

vertex deep_TOut deep_floor_vs(const device deep_TVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  deep_TOut o;
  o.wpos = V[vid].pos.xyz;
  o.n = V[vid].nrm.xyz;
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  // the rays in the open water behind, for far sand that melts into it
  float3 v = o.wpos - C.camPos.xyz;
  float dist = length(v);
  o.rays = dist > 14.0 ? deep_rays(v / dist, C.sunDir.xyz, C.camPos.w) : 0.0;
  return o;
}

// sand: broad patches of tone, pebbly grain close by, wind-row ripples that fade with distance
inline float3 deep_sand(float2 xz, float height, float nearK) {
  float tone = vnoise(xz * 0.25) * 0.6 + vnoise(xz * 1.7) * 0.4;
  float3 alb = mix(float3(0.16, 0.17, 0.155), float3(0.34, 0.33, 0.28), tone);
  float rip = sin(xz.x * 5.2 + xz.y * 1.3 + fbmN(xz * 0.35, 3) * 5.0);
  alb *= 1.0 + 0.16 * rip * nearK;
  alb *= 0.9 + 0.2 * vnoise(xz * 9.0) * nearK;
  // dark weed and shell litter gathered in the hollows
  return alb * (1.0 - 0.35 * sstep(0.55, 0.8, fbmN(xz * 0.6 + 40.0, 3)) * sstep(0.2, -0.3, height + 5.1));
}
// what lies on the bottom: the light from above with its moving net, the bubble's lamp when it is near, and the water between
inline float3 deep_bottom(float3 alb, float3 N, float3 wpos, float open, float rays, constant Cam& C) {
  float D = C.p0.x;
  float3 v = wpos - C.camPos.xyz;
  float dist = length(v);
  float caus = deep_caustic(wpos.xz, C.camPos.w) * (0.55 + 1.2 * (1.0 - D));
  float3 col = alb * C.sunCol.rgb * (0.14 + 0.6 * saturate(N.y)) * (1.0 + caus * 1.3 * sstep(0.0, 0.7, N.y)) * open;
  col += alb * float3(0.10, 0.17, 0.24) * D * (0.35 + 0.65 * saturate(N.y)) * open;      // by night the eye finds a little blue down there
  float3 lv = C.p1.xyz - wpos;
  float ld = length(lv);
  col += alb * float3(1.0, 0.66, 0.42) * C.p0.z * 1.2 / (1.0 + ld * ld * 0.5) * open;
  // what is far away melts into the same haze as the open water at the horizon
  float gone = sstep(16.0, 54.0, dist), f = max(1.0 - exp(-dist * C.p3.x * 0.8), gone);
  float3 hd = normalize(float3(v.x, mix(-0.06 * dist, v.y, gone), v.z));
  float3 haze = deep_waterK(C, hd, D);
  haze += C.sunCol.rgb * rays * 0.3 * gone;
  return mix(col, haze, f) * (1.0 - C.p0.y);
}
fragment float4 deep_floor_fs(deep_TOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> shade [[texture(0)]]) {
  float nearK = exp(-distance(in.wpos, C.camPos.xyz) * 0.11);
  float dark = shade.sample(stirZero, (in.wpos.xz + float2(32.0, 44.0)) / float2(64.0, 48.0)).r;
  return float4(deep_bottom(deep_sand(in.wpos.xz, in.wpos.y, nearK), normalize(in.n), in.wpos, 1.0 - dark, in.rays, C), 1.0);
}

// boulders and loose stones: sand lies on their backs and is banked against their feet, and a thin crust grows on the rest
struct deep_StoneOut { float4 pos [[position]]; float3 wpos; float3 n; float above; float seed; };
vertex deep_StoneOut deep_stone_vs(const device deep_TVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  deep_StoneOut o;
  o.wpos = V[vid].pos.xyz; o.above = V[vid].pos.w;
  o.n = V[vid].nrm.xyz; o.seed = V[vid].nrm.w;
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  return o;
}
fragment float4 deep_stone_fs(deep_StoneOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 p = in.wpos * 1.6 + in.seed * 7.0;
  float nearK = exp(-distance(in.wpos, C.camPos.xyz) * 0.11);
  float a = vnoise3(p), b = vnoise3(p * 2.3 + 5.0), c = vnoise3(p * 5.1 + 11.0);
  float3 N = normalize(normalize(in.n) + (float3(a, b, c) - 0.5) * 0.7);
  float3 alb = mix(float3(0.105, 0.115, 0.115), float3(0.22, 0.215, 0.19), a * 0.5 + c * 0.5);
  alb = mix(alb, float3(0.20, 0.135, 0.14), sstep(0.52, 0.72, b) * 0.55);                 // pink crust
  alb = mix(alb, float3(0.12, 0.145, 0.075), sstep(0.50, 0.75, vnoise3(p * 0.8 + 21.0)) * sstep(0.0, 0.6, N.y) * 0.6);   // a film of weed on top
  float lies = sstep(0.68, 1.02, N.y + (b - 0.5) * 0.7) * 0.6;
  float foot = sstep(0.34 + 0.20 * a, 0.02, in.above);
  alb = mix(alb, deep_sand(in.wpos.xz, in.wpos.y, nearK), max(lies, foot));
  float open = mix(0.42, 1.0, sstep(-0.1, 0.75, in.above + 0.35 * N.y)) * (0.8 + 0.4 * c);
  N = normalize(mix(N, float3(0.0, 1.0, 0.0), foot * 0.6));
  return float4(deep_bottom(alb, N, in.wpos, mix(open, 0.45, foot * foot), 0.0, C), 1.0);
}

// ------------------------------------------------------------------ fish schools, the manta ray and the whale
struct deep_Vert { float4 pos; float4 nrm; };
struct deep_Fish { float4 off; float4 info; };
struct deep_School { float4 center; float4 radii; float4 motion; float4 extra; };
struct deep_FOut {
  float4 pos [[position]];
  float3 wpos;
  float3 n;
  float3 lp;      // position in the animal's own frame (x toward the nose, y up, z to the side), before it bends
  float ly;
  float nly;      // its own normal's up component (tells back from belly on flat animals)
  float part;
  float tone;
  float fogK;
  float3 fogC;
  float px;       // its length on screen in pixels: small fish drop their fine markings
  float kind [[flat]];
};

// what swims, floats and rises keeps its place and speed from frame to frame (41_deep_life)
struct deep_Swim {
  float4 pos;     // xyz, w where its tail is in the beat
  float4 vel;     // xyz, w how alarmed it is 0…1
  float4 turn;    // xyz how it turns (axis x radians a second), w how wide the tail beats
  float4 body;    // x bent into the turn, y rolled into it
};
constant int DEEP_JOINTS = 8;      // of a kelp stalk
constant int DEEP_AIR = 420;       // bubbles

inline void deep_schoolAt(constant deep_School& S, float t, thread float3& c, thread float3& fwd) {
  if (S.motion.z > 1.5) {          // a single fish placed by the CPU (the curious one at the bubble)
    c = S.center.xyz;
    fwd = normalize(S.radii.xyz);
  } else if (S.motion.z < 0.5) {
    float a = t * S.motion.x + S.motion.y;
    c = S.center.xyz + float3(cos(a) * S.radii.x, sin(a * 2.0 + 1.3) * S.radii.y, sin(a) * S.radii.z);
    fwd = float3(-sin(a) * S.radii.x, 2.0 * cos(a * 2.0 + 1.3) * S.radii.y, cos(a) * S.radii.z) * sign(S.motion.x);
    fwd = normalize(fwd);
  } else {
    float u = fract(t / S.motion.x + S.motion.y) - 0.5;
    c = S.center.xyz + S.radii.xyz * u * 2.0 + float3(0.0, sin(t * 0.05) * 0.6, 0.0);
    fwd = normalize(S.radii.xyz);
  }
}

// a fish's own place in its school: each weaves a little inside it
inline float3 deep_slot(constant deep_School& sc, deep_Fish f, float t) {
  float3 c, fwd;
  deep_schoolAt(sc, t, c, fwd);
  float3 side = normalize(cross(fwd, float3(0.0, 1.0, 0.0))), up = cross(side, fwd);
  float ph = f.info.y;
  float3 o = f.off.xyz + float3(sin(t * 0.37 + ph) * 0.22, sin(t * 0.29 + ph * 1.7) * 0.1, sin(t * 0.21 + ph * 2.3) * 0.3) * (0.4 + f.info.z);
  return c + side * o.x + up * o.y + fwd * o.z;
}

vertex deep_FOut deep_fish_vs(const device deep_Vert* V [[buffer(0)]], const device deep_Fish* F [[buffer(4)]],
                              constant deep_School* S [[buffer(5)]], const device deep_Swim* W [[buffer(6)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                              constant Cam& C [[buffer(1)]]) {
  deep_Vert v = V[vid];
  deep_Fish f = F[iid];
  int si = int(f.info.x + 0.5);
  constant deep_School& sc = S[si];
  float t = C.camPos.w;
  float ph = f.info.y;
  float freq = sc.extra.x * (0.85 + 0.3 * f.info.z), beat = t * freq - ph * 3.0, wide = 1.0;
  float3 P, fw, sd, uw;
  float bend = 0.0;
  if (sc.motion.w > 0.5) {           // it swims by itself
    deep_Swim m = W[iid];
    P = m.pos.xyz;
    fw = normalize(m.vel.xyz);
    beat = m.pos.w; wide = m.turn.w; bend = m.body.x;
    sd = normalize(cross(fw, float3(0.0, 1.0, 0.0)));
    uw = cross(sd, fw);
    // (a manta banks a little as it glides, and shows its pale side; never so far that a wing stands up)
    float roll = sc.extra.z > 1.5 ? clamp(m.body.y * 0.4 + 0.10 + 0.04 * sin(t * 0.11), -0.18, 0.18) : m.body.y;
    float cr = cos(roll), sr = sin(roll);
    float3 u0 = uw;
    uw = u0 * cr - sd * sr; sd = sd * cr + u0 * sr;
  } else {
    deep_schoolAt(sc, t, P, fw);
    sd = normalize(cross(fw, float3(0.0, 1.0, 0.0)));
    uw = cross(sd, fw);
  }

  float size = f.off.w;
  float3 lp = v.pos.xyz;
  lp.y *= 1.0 + sc.center.w;       // deeper-bodied kinds
  float3 lp0 = lp;
  float along = v.pos.w;
  float tailW = sstep(0.3, -0.45, along);
  float w = sin(along * 7.0 - beat) * sc.extra.y * wide * (0.15 + tailW);
  float3 n = v.nrm.xyz;
  int mode = int(sc.extra.z + 0.5);   // 0 tail beats sideways, 1 up and down (whale), 2 wings flap (manta)
  if (mode == 2) {
    float wz = abs(lp.z) / 0.86;
    float a = beat - wz * 1.7;
    float amp = sc.extra.y * pow(wz, 1.5);
    lp.y += sin(a) * amp;
    // lean the normal with the wing
    float slope = (sin(a) * 1.5 * amp / max(wz, 0.05) - cos(a) * 1.7 * amp) / 0.86 * sign(lp.z);
    n = normalize(n - float3(0.0, 0.0, slope) * n.y);
  } else if (mode == 1) lp.y += w; else lp.z += w;
  // the whole body bends into a turn, along the curve it swims
  float bx = lp.x - 0.12, slope = -bend * bx;
  lp.z -= 0.5 * bend * bx * bx;
  lp.x -= lp.z * slope * 0.5;
  n = normalize(float3(n.x - n.z * slope, n.y, n.z + n.x * slope));
  float3 wp = P + (fw * lp.x + uw * lp.y + sd * lp.z) * size;

  deep_FOut out;
  out.wpos = wp;
  out.pos = C.viewProj * float4(wp, 1.0);
  out.n = fw * n.x + uw * n.y + sd * n.z;
  out.lp = lp0;
  out.ly = mode == 2 ? v.pos.w : v.pos.y / (mode == 1 ? 0.08 : 0.105);
  out.nly = v.nrm.y;
  out.part = v.nrm.w;
  out.tone = f.info.w;
  out.kind = sc.extra.w;
  float3 vv = wp - C.camPos.xyz;
  float dist = length(vv);
  out.px = size * 0.8 * C.viewport.z * C.viewport.y * 0.5 / dist;
  out.fogK = 1.0 - exp(-dist * C.p3.x * (mode == 1 ? 1.1 : 1.0));
  out.fogC = deep_waterK(C, vv / dist, C.p0.x);
  return out;
}

fragment float4 deep_fish_fs(deep_FOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 N = normalize(in.n);
  float3 V = normalize(C.camPos.xyz - in.wpos);
  bool fin = in.part > 0.5;
  if (fin && dot(N, V) < 0.0) N = -N;
  float3 L = C.sunDir.xyz;
  float ly = in.ly, x = in.lp.x, y = in.lp.y, z = in.lp.z;
  float t = C.camPos.w;
  int kind = int(in.kind + 0.5);
  float backK = sstep(-0.2, 0.8, ly);
  float3 alb;
  float gloss = 1.0, caus = 0.0;
  if (kind == 3) {
    // whale: slate back, pale pleated throat and belly, old scars and mottling
    float belly = sstep(0.1, -0.5, ly);
    float mott = fbmN(float2(x * 24.0, z * 24.0 + y * 9.0), 3);
    alb = mix(float3(0.085, 0.11, 0.135), float3(0.33, 0.37, 0.39), belly * 0.85);
    alb *= 0.78 + 0.44 * mott;
    alb *= 1.0 - 0.24 * (0.5 + 0.5 * sin(z * 430.0)) * belly * sstep(0.0, 0.12, x);
    if (fin) alb = float3(0.12, 0.15, 0.175) * (0.78 + 0.44 * mott);
    gloss = 0.3;
    caus = deep_caustic(in.wpos.xz * 0.6, t) * saturate(N.y) * 1.4;
  } else if (kind == 4) {
    // manta ray: charcoal above with pale shoulder flashes, white below with gill slits and dusky wingtips
    float az = abs(z);
    float mott = fbmN(float2(x * 9.0, z * 9.0), 3);
    float3 topC = float3(0.06, 0.08, 0.10);
    topC = mix(topC, float3(0.25, 0.28, 0.30), exp(-pow((x - 0.20) / 0.07, 2.0) - pow((az - 0.20) / 0.11, 2.0)) * 0.85);
    float3 botC = float3(0.88, 0.94, 0.94);
    float slits = sstep(0.35, 0.8, sin(x * 150.0 + az * 60.0)) * sstep(0.04, 0.07, az) * sstep(0.15, 0.11, az) * sstep(0.06, 0.09, x) * sstep(0.29, 0.26, x);
    botC *= 1.0 - 0.5 * slits;
    botC = mix(botC, float3(0.15, 0.18, 0.20), sstep(0.42, 0.84, az) * 0.8);
    botC = mix(topC * 1.5, botC, sstep(0.0, 0.55, ly));                        // the dark of the back comes softly round the edge
    botC = mix(botC, float3(0.15, 0.18, 0.20), sstep(0.1, 0.9, fbmN(float2(x * 14.0 + 5.0, z * 14.0), 3)) * 0.25);
    alb = (in.nly > 0.0 ? topC : botC) * (0.85 + 0.3 * mott);
    if (fin) alb = float3(0.07, 0.09, 0.11);
    gloss = 0.45;
    caus = deep_caustic(in.wpos.xz * 0.9, t) * saturate(N.y) * 1.2;
  } else {
    float det = sstep(26.0, 100.0, in.px);
    float3 back = float3(0.14, 0.20, 0.25), flank = float3(0.36, 0.41, 0.44);
    if (kind == 1) { back = float3(0.12, 0.20, 0.27); flank = float3(0.40, 0.43, 0.44); }
    if (kind == 2) { back = float3(0.085, 0.10, 0.105); flank = float3(0.25, 0.27, 0.26); }
    // countershaded: a dark back over mirror-bright flanks and belly
    alb = mix(flank, back, backK) * in.tone;
    alb = mix(alb, float3(0.46, 0.50, 0.52), exp(-pow((ly - 0.05) * 7.0, 2.0)) * 0.35);
    if (kind == 1) alb = mix(alb, float3(0.50, 0.43, 0.19) * in.tone, exp(-pow((ly - 0.30) * 5.5, 2.0)) * 0.8 * sstep(-0.3, -0.12, x));
    if (kind == 2) alb *= 1.0 - 0.45 * exp(-pow((x - 0.30) / 0.02, 2.0) - pow((ly - 0.45) / 0.25, 2.0));   // dark spot on the gill cover
    if (kind == 0) alb *= 1.0 - 0.3 * det * exp(-pow((ly - 0.42) * 9.0, 2.0)) * sstep(0.45, 0.8, 0.5 + 0.5 * sin(x * 70.0));
    // scales, only on fish big enough on screen to hold them
    float sK = sstep(170.0, 380.0, in.px) * sstep(-0.27, -0.2, x) * sstep(0.34, 0.27, x);
    float2 g = float2(x, y) * 34.0;
    g.x += 0.5 * floor(g.y);
    float2 gf = fract(g) - 0.5;
    alb *= 1.0 - 0.2 * sK * sstep(0.28, 0.52, length(gf * float2(1.0, 0.9)));
    gloss = 1.0 + 0.5 * sK * (hash2i(int2(floor(g))) - 0.5);
    // gill cover, pectoral fin, eye
    float gl = abs(x - 0.315 + y * y * 9.0);
    alb *= 1.0 - 0.38 * det * (1.0 - sstep(0.003, 0.011, gl));
    float pec = length((float2(x, y) - float2(0.235, -0.012)) / float2(0.055, 0.014));
    alb *= 1.0 - 0.3 * det * (1.0 - sstep(0.7, 1.0, pec));
    float er = length(float2(x - 0.405, y - 0.016));
    alb = mix(alb, float3(0.50, 0.51, 0.47), det * (1.0 - sstep(0.019, 0.023, er)));
    alb = mix(alb, float3(0.012), det * (1.0 - sstep(0.011, 0.014, er)));
    if (fin) {
      alb = mix(back, flank, 0.35) * in.tone;
      if (kind == 1) alb = mix(alb, float3(0.40, 0.34, 0.15), 0.6);
      if (kind == 2) alb = mix(alb, float3(0.20, 0.19, 0.09), 0.5);
      // fin rays fanning from the fin's root
      float ray = x < -0.27 ? sin(atan2(y, -(x + 0.22)) * 50.0) : sin((x + y * 0.45) * 210.0);
      alb *= 1.0 - 0.28 * sstep(80.0, 200.0, in.px) * (0.5 + 0.5 * ray);
    }
  }
  float down = N.y * 0.5 + 0.5;
  float3 R = reflect(-V, N);
  float3 env = deep_waterK(C, R, C.p0.x);
  float3 col = alb * (C.sunCol.rgb * (0.25 + 0.75 * down) * (1.0 + caus) + env * 1.6);
  float sheen = pow(saturate(dot(R, L)), 6.0) * 0.45 * gloss;
  col += C.sunCol.rgb * sheen * (fin ? 0.3 : 1.0) * (1.0 - backK * 0.5);
  // warm light from the bubble's lamp on anything that swims close
  float3 lv = C.p1.xyz - in.wpos;
  float ld = length(lv);
  float lk = C.p0.z / (1.0 + ld * ld * 1.2);
  col += (alb + 0.03) * float3(1.0, 0.66, 0.42) * lk * (saturate(dot(N, lv / ld)) * 0.8 + 0.2) * 2.2;
  col = mix(col, in.fogC, in.fogK);
  return float4(col * (1.0 - C.p0.y), 1.0);
}

// ------------------------------------------------------------------ light shafts (sheets along the light, facing us)
struct deep_SOut { float4 pos [[position]]; float2 uv; float k; float seed; };

vertex deep_SOut deep_shaft_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]]) {
  int ii = int(iid);
  float h1 = hash2i(int2(ii, 1)), h2 = hash2i(int2(ii, 2)), h3 = hash2i(int2(ii, 3)), h4 = hash2i(int2(ii, 4));
  float t = C.camPos.w;
  float3 L = C.sunDir.xyz;
  float3 base = float3(mix(-17.0, 15.0, h1) + sin(t * 0.021 + h2 * 6.0) * 0.9, 0.0, -mix(4.0, 36.0, h2 * h2));
  float W = mix(0.8, 3.2, h3) * (1.0 + 0.25 * sin(t * 0.03 + h4 * 6.0));
  float3 side = normalize(cross(L, C.camPos.xyz - base));
  const int2 co[6] = {int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1)};
  int2 k = co[vid % 6];
  float u = float(k.x) * 2.0 - 1.0, v = float(k.y) * 1.4;
  float3 p = base + L * mix(-10.0, 24.0, v) + side * u * W;
  deep_SOut o;
  o.pos = C.viewProj * float4(p, 1.0);
  o.uv = float2(u, v);
  float dist = distance(base, C.camPos.xyz);
  float flick = 0.5 + 0.5 * sin(t * (0.045 + 0.05 * h4) + h4 * 6.283);
  o.k = flick * flick * exp(-dist * 0.03) * sstep(2.0, 5.0, dist);
  o.seed = h1 * 37.0;
  return o;
}

fragment float4 deep_shaft_fs(deep_SOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float u = in.uv.x, v = in.uv.y;
  float t = C.camPos.w;
  float edge = 1.0 - u * u;
  edge *= edge;
  float streak = vnoise(float2(u * 2.2 + in.seed, v * 1.5 - t * 0.02)) * 0.7 + vnoise(float2(u * 5.0 + in.seed, v * 0.7)) * 0.3;
  float vert = sstep(0.02, 0.4, v) * (0.35 + 0.65 * v) * sstep(1.4, 1.0, v);        // no end to be seen when looking up on the way down
  float bright = 0.13 * (0.35 + 0.65 * (1.0 - C.p0.x)) + 0.11;
  float3 col = C.sunCol.rgb * bright * edge * vert * (0.35 + 0.9 * streak) * in.k;
  return float4(col * (1.0 - C.p0.y), 0.0);
}

// ------------------------------------------------------------------ jellyfish
struct deep_Jelly { float4 pos; float4 info; };
struct deep_Way { float4 at; float4 lean; };   // where one would be in still water, w how much of it shows; xy how it leans, z how hard it swims (DeepJellies.swift)
struct deep_Drift {
  float4 home;    // the same as deep_Way.at
  float4 at[5];   // how far the water has carried the bell, and four points down its tentacles
  float4 vel;     // the bell's speed
  float4 tilt;    // xy how it leans, zw how fast that changes
  float4 pump;    // x where it is in the beat, y startled 0…1
};
struct deep_JOut {
  float4 pos [[position]];
  float3 wpos;
  float3 n;
  float part;
  float s;
  float across;
  float ang;
  float3 tint;
  float k;
  float con;
  float kh [[flat]];
};

inline float3 deep_jellyTint(float h) {
  float3 cyan = float3(0.32, 0.70, 0.95), lilac = float3(0.58, 0.50, 0.98), rose = float3(0.90, 0.56, 0.82);
  return mix(mix(cyan, lilac, sstep(0.2, 0.5, h)), rose, sstep(0.65, 0.9, h));
}
// each jellyfish swims a little off the vertical, its own way
inline float3 deep_tilt(float3 v, float2 a) {
  float cz = cos(a.x), sz = sin(a.x), cx = cos(a.y), sx = sin(a.y);
  v = float3(v.x * cz - v.y * sz, v.x * sz + v.y * cz, v.z);
  return float3(v.x, v.y * cx - v.z * sx, v.y * sx + v.z * cx);
}
inline float3 deep_strand(float3 al, float s, float len, float R, float a0, float sp, float t, bool oral) {
  return al + float3(0.0, -s * len, 0.0)
       + float3(sin(s * 4.0 - t * 0.7 + sp), 0.0, cos(s * 3.3 - t * 0.6 + sp)) * R * (oral ? 0.5 : 0.9) * s
       + float3(cos(a0), 0.0, sin(a0)) * R * (oral ? 0.1 : 0.35) * s;
}

// A jellyfish is light: a dark blade or fish in front of it would look like a bite out of it. So the far ones are drawn
// smaller and nearer, just behind the mascot's bubble and in front of the kelp and the schools, just as large on screen and as faint as where they belong.
inline float deep_forward(deep_Jelly j) { return min(1.0, (5.3 + 0.3 * fract(j.info.y * 3.7)) / -j.pos.z); }
// a quick squeeze, and a slow opening
inline float deep_squeeze(float cyc) { return sstep(0.0, 0.16, cyc) * (1.0 - sstep(0.16, 0.8, cyc)); }
// how far a tentacle is carried, s of the way down it
inline float3 deep_trail(const device deep_Drift& d, float s) {
  float x = saturate(s) * 4.0;
  int i = min(int(x), 3);
  float f = x - float(i);
  f = f * f * (3.0 - 2.0 * f) * 0.5 + f * 0.5;
  return mix(d.at[i].xyz, d.at[i + 1].xyz, f) - d.at[0].xyz;
}

vertex deep_JOut deep_jelly_vs(const device deep_Jelly* J [[buffer(4)]], const device deep_Drift* W [[buffer(6)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                               constant Cam& C [[buffer(1)]]) {
  deep_Jelly j = J[iid];
  float t = C.camPos.w;
  float forward = deep_forward(j), R = j.pos.w * forward;
  float ph = j.info.y;
  float kh = fract(j.info.x * 7.31 + 0.13);            // which sort: a flat saucer … a tall dome
  float tall = mix(0.55, 1.08, kh);
  const device deep_Drift& d = W[iid];
  float con = deep_squeeze(d.pump.x) * (1.0 + 0.5 * d.pump.y);
  float3 c = d.home.xyz + d.at[0].xyz;
  float2 tl = d.tilt.xy;
  float wrapFade = d.home.w;

  const int2 co[6] = {int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1)};
  int q = int(vid) / 6;
  int2 k = co[vid % 6];
  float3 p, n = float3(0.0, 1.0, 0.0);
  float part, s, across = 0.0, ang = 0.0;
  float rr = R * (1.0 - 0.2 * con);
  float hh = R * 0.78 * tall * (1.0 + 0.12 * con);
  if (q < 336) {
    int ring = q / 28, seg = q % 28;
    float u = float(ring + k.y) / 12.0;
    float a = float(seg + k.x) / 28.0 * 6.2831853;
    float th = u * 1.75;
    float rb = R * (1.0 - 0.2 * con * sstep(0.3, 1.0, u));
    // a lobed, gently rippling margin
    float r = sin(th) * rb * (1.0 + (0.025 * sin(a * 8.0 + t * 1.3) + 0.03 * sin(a * 16.0)) * sstep(0.6, 1.0, u));
    p = c + deep_tilt(float3(cos(a) * r, cos(th) * hh, sin(a) * r), tl);
    n = deep_tilt(normalize(float3(cos(a) * sin(th) / rb, cos(th) / hh, sin(a) * sin(th) / rb)), tl);
    part = 0.0;
    s = u;
    ang = a;
  } else {
    bool oral = q >= 336 + 308;
    int qq = oral ? q - 644 : q - 336;
    int segs = oral ? 18 : 22;
    int strand = qq / segs, sg = qq % segs;
    s = float(sg + k.y) / float(segs);
    float a0 = float(strand) / (oral ? 4.0 : 14.0) * 6.2831853 + (oral ? 0.4 : 0.0);
    float3 al = oral ? float3(cos(a0) * R * 0.12, -R * 0.05, sin(a0) * R * 0.12)
                     : float3(cos(a0) * rr * 0.95, -0.178 * hh, sin(a0) * rr * 0.95);
    float len = oral ? j.info.w * R * 1.7 : j.info.w * R * 3.2 * (0.75 + 0.5 * hash2i(int2(strand, int(iid))));
    float sp = float(strand) * 1.7 + ph;
    float down = s * (oral ? 0.55 : 1.0);
    p = c + deep_tilt(deep_strand(al, s, len, R, a0, sp, t, oral), tl) + deep_trail(d, down);
    float3 p2 = c + deep_tilt(deep_strand(al, s + 0.02, len, R, a0, sp, t, oral), tl) + deep_trail(d, down + 0.02 * (oral ? 0.55 : 1.0));
    float3 tang = normalize(p2 - p + float3(0.0, -1e-4, 0.0));
    float3 vd = normalize(C.camPos.xyz - p);
    float3 ax = normalize(cross(tang, vd));
    float dist = distance(p, C.camPos.xyz);
    // oral arms are broad frilled ribbons; the tentacles are hair-fine
    float wWorld = oral ? R * 0.21 * (1.0 - s * 0.5) * (0.7 + 0.3 * sin(s * 17.0 + t * 0.8 + sp)) : R * 0.022 * (1.0 - 0.6 * s);
    float wMin = dist * C.viewport.w * 0.9;
    float wUse = max(wWorld, wMin);
    across = float(k.x) * 2.0 - 1.0;
    p += ax * across * wUse;
    part = oral ? 2.0 : 1.0;
    n = vd;
    wrapFade *= wWorld / wUse;
  }
  deep_JOut o;
  o.wpos = p;
  o.pos = C.viewProj * float4(p, 1.0);
  o.n = n;
  o.part = part;
  o.s = s;
  o.across = across;
  o.ang = ang;
  o.tint = deep_jellyTint(j.info.x);
  float dist = distance(p, C.camPos.xyz);
  o.k = exp(-dist / forward * 0.055) * wrapFade * (1.0 - C.p0.y) * (1.0 + 0.7 * C.p3.z);
  o.con = con;
  o.kh = kh;
  return o;
}

fragment float4 deep_jelly_fs(deep_JOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 e;
  if (in.part < 0.5) {
    float3 N = normalize(in.n);
    float nv = abs(dot(N, V));
    float u = in.s, a = in.ang;
    // the jelly itself: a faint body that thickens toward the silhouette
    float body = 0.055 + 0.11 * (1.0 - nv) + pow(1.0 - nv, 2.5) * 0.30;
    // inside the bell: radial canals (or broad stripes on the tall kinds), four pale horseshoes near the crown
    float lines = in.kh > 0.55
      ? pow(0.5 + 0.5 * cos(a * 8.0), 2.5) * sstep(0.18, 0.6, u) * 0.20
      : pow(0.5 + 0.5 * cos(a * 16.0), 9.0) * sstep(0.12, 0.5, u) * 0.17;
    lines *= 1.0 - sstep(0.92, 1.0, u);
    float gon = exp(-pow((u - 0.25) / 0.075, 2.0)) * pow(saturate(0.5 + 0.5 * cos(a * 4.0)), 0.7);
    float speck = vnoise(float2(a * 5.0, u * 9.0) + in.kh * 31.0);
    float rim = pow(sstep(0.86, 1.0, u), 2.0);
    float topLit = saturate(N.y) * 0.06 * deep_light(C);
    e = in.tint * (body + lines + topLit + rim * 0.6 * (0.6 + 0.4 * in.con)) * (0.8 + 0.4 * speck) * (1.0 + 0.4 * in.con);
    e += mix(in.tint, float3(1.0, 0.86, 0.80), 0.55) * gon * 0.20 * (1.0 - 0.6 * in.kh);
  } else if (in.part < 1.5) {
    // (at a partly covered pixel these run a little past the strand's end: a power of a negative number is not one)
    e = in.tint * 0.45 * pow(saturate(1.0 - in.s), 1.4) * saturate(1.0 - in.across * in.across);
  } else {
    float ruff = vnoise(float2(in.across * 2.5 + in.s * 13.0, in.s * 7.0 + in.kh * 9.0));
    float edge = 1.0 - sstep(0.5 + 0.45 * ruff, 1.0, abs(in.across));
    e = mix(in.tint, float3(0.9, 0.9, 1.0), 0.3) * 0.17 * (1.0 - in.s * 0.85) * sstep(0.0, 0.10, in.s) * edge * (0.5 + 1.0 * ruff);
  }
  return float4(e * in.k, 0.0);
}

// ------------------------------------------------------------------ marine snow, and bubbles trailing the sinking bubble
struct deep_POut { float4 pos [[position]]; float size [[point_size]]; float3 col; float soft; };

constant int DEEP_SNOW = 4000;     // specks; the bubbles behind the sinking bubble follow
inline float3 deep_snowAt(int id, float t) {
  float h1 = hash2i(int2(id, 101)), h2 = hash2i(int2(id, 102)), h3 = hash2i(int2(id, 103)), h4 = hash2i(int2(id, 104)), h5 = hash2i(int2(id, 105));
  float3 p = (float3(h1, h2, h3) - 0.5) * float3(18.0, 14.0, 24.0) + float3(0.0, 1.0, -12.5);
  p.y -= t * (0.02 + 0.03 * h4);
  p.x += sin(t * 0.11 + h5 * 6.283) * 0.3 + t * 0.012;
  p.z += cos(t * 0.09 + h4 * 6.283) * 0.2;
  p.x = fmod(p.x + 9.0 + 900.0, 18.0) - 9.0;
  p.y = fmod(p.y + 6.0 + 1400.0, 14.0) - 6.0;
  // the later ones are finer and closer to the glass: they show which way the water goes (the last only where it is stirred)
  if (id >= 1400) { p.z = -1.7 - 5.5 * h3; p.xy *= float2(-p.z / 9.0, -p.z / 9.0) * float2(0.85, 0.75); }
  return p;
}

vertex deep_POut deep_snow_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], const device float4* W [[buffer(6)]]) {
  int id = int(vid);
  float t = C.camPos.w;
  float h1 = hash2i(int2(id, 101)), h2 = hash2i(int2(id, 102)), h3 = hash2i(int2(id, 103));
  float h4 = hash2i(int2(id, 104)), h5 = hash2i(int2(id, 105));
  float light = deep_light(C);
  float3 w;
  float wsize;
  float3 col;
  float2 carried = float2(0.0);
  float close = 1.0;
  if (id < DEEP_SNOW) {
    w = deep_snowAt(id, t);
    carried = W[id].xy;
    wsize = mix(0.008, 0.024, h4 * h4);
    col = float3(0.42, 0.56, 0.62) * mix(0.25, 1.0, h5) * 0.3 * light;
    if (id >= 1400) { wsize *= 0.32; col *= 0.8; }
    // a flake that drifts right up to the glass would be a pale disc: it fades out before it is large enough to be one
    else close = 1.0 - sstep(0.0032, 0.0062, wsize * C.viewport.z * 0.5 / max((C.viewProj * float4(w, 1.0)).w, 0.05));
    // turned over by moving water their flat sides catch the light for a moment, so the current can be read
    float stirred = saturate(W[id].z * 2.5);
    if (id >= 2600) close *= stirred;
    col *= 1.0 + 3.4 * stirred;
    wsize *= 1.0 + 0.5 * stirred;
    // at night a few specks glow on their own, slowly flaring and fading (not where the water is stirred)
    float bio = id < 1400 ? sstep(0.80, 0.84, hash2i(int2(id, 106))) * C.p3.z * (1.0 - saturate(W[id].z * 3.0)) : 0.0;
    if (bio > 0.0) {
      float fl = 0.5 + 0.5 * sin(t * (0.3 + 0.5 * h3) + h1 * 40.0);
      col += mix(float3(0.10, 0.55, 0.62), float3(0.25, 0.42, 0.85), h2) * 0.22 * bio * fl * fl;
      wsize = max(wsize, 0.016);
    }
    float ld = distance(w, C.p1.xyz);
    col += float3(1.0, 0.66, 0.42) * C.p0.z * 0.5 / (1.0 + ld * ld * 6.0);
  } else {
    float u = fract(t * 0.32 + h1);
    w = C.p2.xyz + float3((h2 - 0.5) * 0.45 + sin(u * 9.0 + h3 * 6.0) * 0.05, C.p2.w * 0.75 + u * 3.5, (h3 - 0.5) * 0.35);
    wsize = mix(0.012, 0.035, h4) * (1.0 + u);
    col = float3(0.55, 0.75, 0.85) * 0.35 * C.p3.y * (1.0 - u) * light;
  }
  float4 clip = C.viewProj * float4(w, 1.0);
  clip.xy += carried * float2(2.0 * C.viewport.y / C.viewport.x, 2.0) * clip.w;
  float dist = max(clip.w, 0.05);
  float px = wsize * C.viewport.z * C.viewport.y * 0.5 / dist;
  float sz = clamp(px, 1.5, 300.0);
  float energy = min(1.0, (px * px + 2.0) / (sz * sz));
  deep_POut o;
  o.pos = clip;
  o.size = sz;
  o.col = col * close * energy * exp(-dist * 0.045) * (1.0 - C.p0.y);
  o.soft = 0.0;
  return o;
}

fragment float4 deep_snow_fs(deep_POut in [[stage_in]], float2 pc [[point_coord]]) {
  float r = length(pc * 2.0 - 1.0);
  return float4(in.col * exp(-r * r * 4.5) * (1.0 - sstep(0.7, 1.0, r)), 0.0);
}

// the bubble's lamp: a small glass bulb in a brass cap, hanging by its cord from the glass above it, and a wide soft halo
constant float DEEP_LAMP = 0.50;          // how much of the bubble the lamp and its cord are drawn on (m)
vertex deep_POut deep_glow_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  float3 w = C.p1.xyz;
  float4 clip = C.viewProj * float4(w, 1.0);
  float dist = max(clip.w, 0.05);
  float wsize = vid == 0 ? DEEP_LAMP : 1.1;
  float px = wsize * C.viewport.z * C.viewport.y * 0.5 / dist;
  float sz = clamp(px, 2.0, 500.0);
  float energy = min(1.0, (px * px + 3.0) / (sz * sz));
  // the halo hangs in the water in front of the mascot as well: tested against what is nearer, or its body would cut an edge into it
  if (vid == 1) { float4 near = C.viewProj * float4(w + normalize(C.camPos.xyz - w) * 0.75, 1.0); clip.z = near.z / near.w * clip.w; }
  deep_POut o;
  o.pos = clip;
  o.size = sz;
  o.col = (vid == 0 ? float3(3.2, 2.2, 1.35) * 1.5 : float3(1.0, 0.64, 0.38) * 0.11) * C.p0.z * energy;
  o.soft = vid == 0 ? 0.0 : 1.0;
  return o;
}

fragment float4 deep_glow_fs(deep_POut in [[stage_in]], float2 pc [[point_coord]]) {
  float2 q = pc * 2.0 - 1.0;
  float r = length(q);
  if (in.soft > 0.5) return float4(in.col * exp(-r * r * 5.0) * (1.0 - sstep(0.8, 1.0, r)), 0.0);
  q *= DEEP_LAMP * 0.5;                                       // metres from the middle of the bulb, y down
  float px = max(fwidth(q.x), 1e-4), b = length(q) / 0.030;
  float glow = exp(-b * b * 7.0) + 0.10 * exp(-b * b * 1.1);                                              // the hot thread and the light it fills the bulb with
  float shell = 0.16 * sstep(0.62, 1.0, b) * saturate((1.0 - b) * 0.030 / px + 0.5);                      // the glass, seen at its edge
  float up = -q.y, half_ = mix(0.0135, 0.0095, sstep(0.026, 0.046, up)), across = q.x / half_;
  float cap = saturate((half_ - abs(q.x)) / px + 0.5) * saturate((up - 0.026) / px + 0.5) * saturate((0.047 - up) / px + 0.5);
  float ribs = 0.7 + 0.3 * cos(up * 6.2831853 / 0.0052);
  float cord = saturate((0.0022 - abs(q.x)) / px + 0.5) * saturate((up - 0.046) / px + 0.5) * sstep(0.164, 0.152, up);
  float3 brass = float3(0.115, 0.070, 0.030) * (0.35 + 1.1 * exp(-(across + 0.35) * (across + 0.35) * 7.0)) * ribs;
  return float4(in.col * (glow + shell * 0.5) * (1.0 - cap) + in.col * brass * cap + in.col * 0.016 * cord, 0.0);
}

// ------------------------------------------------------------------ the glass bubble
struct deep_BOut { float4 pos [[position]]; float3 wpos; float3 n; };

vertex deep_BOut deep_bubble_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant float4* K [[buffer(2)]]) {
  const int2 co[6] = {int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1)};
  int q = int(vid) / 6;
  int2 k = co[vid % 6];
  int i = q % 64, j = q / 64;
  float phi = float(i + k.x) / 64.0 * 6.2831853;
  float th = float(j + k.y) / 32.0 * 3.1415927;
  float3 n = float3(sin(th) * cos(phi), cos(th), sin(th) * sin(phi));
  // K[2]: which way the water struck it, w how far it is pressed: an oval that keeps its volume, narrower one way and wider
  // round the middle. K[3] makes the side that was struck a little flatter than the far one.
  float a = dot(n, K[2].xyz), b = dot(n, K[3].xyz);
  float r = 1.0 + K[2].w * (1.5 * a * a - 0.5) + K[3].w * (2.5 * b * b * b - 1.5 * b);
  // K[1]: where the curious fish taps, w how far the glass gives just there
  float g = dot(n, K[1].xyz), hit = K[1].w * exp(-(1.0 - g) * 40.0);
  r += hit;
  float3 p = C.p2.xyz + n * C.p2.w * r;
  n = normalize(n + (n * g - K[1].xyz) * hit * 40.0 - (K[2].xyz - n * a) * K[2].w * 3.0 * a - (K[3].xyz - n * b) * K[3].w * (7.5 * b * b - 1.5));
  deep_BOut o;
  o.wpos = p;
  o.n = n;
  o.pos = C.viewProj * float4(p, 1.0);
  return o;
}

fragment float4 deep_bubble_fs(deep_BOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant float4* K [[buffer(2)]]) {
  float3 N = normalize(in.n);
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float nv = dot(N, V);
  bool front = nv > 0.0;
  float3 Nf = front ? N : -N;
  float fres = pow(1.0 - abs(nv), 4.0);
  float3 R = reflect(-V, Nf);
  float3 L = C.sunDir.xyz;
  float3 env = deep_waterK(C, R, C.p0.x) * 1.4 + C.sunCol.rgb * pow(saturate(dot(R, L)), 30.0) * 0.5;
  float3 col = env * (0.03 + fres * 0.85);
  float3 lv = C.p1.xyz - in.wpos;
  float ld = length(lv);
  col += float3(1.0, 0.66, 0.42) * C.p0.z * 0.035 / (1.0 + ld * ld * 30.0);
  if (front) col += C.sunCol.rgb * pow(saturate(dot(R, L)), 300.0) * 1.2;
  col *= front ? 1.0 : 0.45;
  return float4(col * K[0].x, 0.0);
}

// ------------------------------------------------------------------ the anglerfish (a rare moment)
// p: angler params passed as two float4s: A[0] = centre xyz, w size; A[1] = (lure 0…1, reveal 0…1, facing ±1, bob)
struct deep_AOut { float4 pos [[position]]; float2 uv; float3 wpos; };

vertex deep_AOut deep_angler_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant float4* A [[buffer(2)]]) {
  const int2 co[6] = {int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1)};
  int2 k = co[vid % 6];
  float2 uv = float2(k) * 2.0 - 1.0;
  float3 f = normalize(C.camPos.xyz - A[0].xyz);
  float3 r = normalize(cross(float3(0.0, 1.0, 0.0), f));
  float3 u = cross(f, r);
  float3 p = A[0].xyz + (r * uv.x * 1.3 + u * uv.y) * A[0].w;
  deep_AOut o;
  o.pos = C.viewProj * float4(p, 1.0);
  o.uv = float2(uv.x * 1.3 * A[1].z, uv.y);
  o.wpos = p;
  return o;
}

// the animal in the billboard's frame (x forward toward the lure, y up): a round body, a long lower jaw, a fringed tail and
// back fin; negative inside
constant float2 DEEP_GAPE = float2(0.60, -0.03);
inline float deep_gape(float2 q) {
  float2 g = q - DEEP_GAPE;
  g = float2(g.x * 0.97 + g.y * 0.24, -g.x * 0.24 + g.y * 0.97);      // opens a little upward
  return (length(g / float2(0.42, 0.155)) - 1.0) * 0.155;
}
inline float deep_anglerSDF(float2 q) {
  float body = (length((q - float2(-0.02, 0.0)) / float2(0.62, 0.46)) - 1.0) * 0.46;
  float jaw = (length((q - float2(0.36, -0.24)) / float2(0.45, 0.20)) - 1.0) * 0.20;
  float stem = length(max(abs(q - float2(-0.68, 0.0)) - float2(0.14, 0.07), 0.0)) - 0.03;
  float2 t = q - float2(-0.74, 0.0);
  float tail = max(length(t) - 0.30 - 0.018 * sin(atan2(t.y, -t.x) * 17.0), abs(t.y) + t.x * 0.9);
  float2 f = q - float2(-0.30, 0.30);
  float fin = max(length(f) - 0.27 - 0.014 * sin(atan2(f.y, f.x) * 21.0), abs(f.x) * 0.75 - f.y);
  float d = min(min(body, jaw), min(stem, min(tail, fin)));
  return max(d, min(-deep_gape(q), 0.60 - q.x));                       // the open mouth, seen past the cheek
}
// what the lure lights: a row of long teeth along one lip. t how far along a tooth, 0 at the lip
inline float deep_teeth(float2 q, float side, float px) {
  float pitch = 0.074, u = (q.x + (side > 0.0 ? 0.0 : 0.037)) / pitch, id = floor(u), h = hash2i(int2(int(id), side > 0.0 ? 71 : 72));
  float x = (id + 0.5) * pitch - (side > 0.0 ? 0.0 : 0.037);
  if (x < 0.30 || x > 0.94) return 0.0;
  float2 g = float2(x - DEEP_GAPE.x, 0.0);
  float half_ = 0.155 * sqrt(max(1.0 - g.x * g.x / (0.42 * 0.42), 0.0));
  float lip = DEEP_GAPE.y + g.x * 0.24 + side * half_, len = min(0.05 + 0.12 * h * h, half_ * 1.35);
  float t = (lip - q.y) * side / len;
  if (t < -0.25 || t > 1.0) return 0.0;
  float w = (0.010 + 0.05 * len) * (1.0 - t * t) + 0.002, off = abs(q.x - x - 0.016 * t * t * (h - 0.3));
  return sstep(w + px, w - px, off) * sstep(-0.25, 0.0, t);
}

fragment float4 deep_angler_fs(deep_AOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant float4* A [[buffer(2)]]) {
  float2 q = in.uv;
  float px = fwidth(q.y) + 1e-5, lureK = A[1].x, reveal = A[1].y;
  float2 lure = float2(0.92, 0.42 + A[1].w * 0.05);
  // the rod it carries its light on, growing out of the forehead
  float2 a = float2(0.26, 0.38), c = float2(0.44, 0.86), pa = q - a;
  float s = saturate(dot(pa, lure - a) / dot(lure - a, lure - a));
  for (int i = 0; i < 3; i++) {
    float2 p = mix(mix(a, c, s), mix(c, lure, s), s), d = 2.0 * mix(c - a, lure - c, s);
    s = saturate(s + dot(q - p, d) / dot(d, d));
  }
  float2 onRod = mix(mix(a, c, s), mix(c, lure, s), s);
  float rodW = max(mix(0.020, 0.007, s), px * 0.8), rod = sstep(rodW + px, rodW - px, length(q - onRod));
  float d = deep_anglerSDF(q), gape = deep_gape(q);
  float mouth = sstep(px, -px, gape) * step(0.18, q.x);
  // the lips run on round the open mouth and nearly meet in front
  float lip = max(abs(gape - 0.014) - 0.024 * sstep(1.06, 0.80, q.x), 0.30 - q.x);
  float skin = sstep(px, -px, min(d, lip));
  float teeth = max(deep_teeth(q, 1.0, px), deep_teeth(q, -1.0, px)) * lureK;
  float cov = max(max(skin, rod), sstep(0.1, 0.6, teeth));
  if (cov * reveal < 0.003) discard_fragment();

  // the lure is a lamp just in front of it: everything it shows, it shows from there
  float2 b = (q - float2(0.08, -0.06)) / float2(0.80, 0.50);
  float up = sqrt(max(1.0 - dot(b, b), 0.02));
  float wart = vnoise(q * 15.0) * 0.6 + vnoise(q * 34.0 + 7.0) * 0.4;
  float2 e = float2(0.012, 0.0);
  float2 bump = float2(vnoise((q + e) * 15.0) - vnoise((q - e) * 15.0), vnoise((q + e.yx) * 15.0) - vnoise((q - e.yx) * 15.0));
  float3 N = normalize(float3(b.x * 0.9, b.y * 1.1, up) - float3(bump * 0.9, 0.0));
  float3 toL = float3(lure, 0.62) - float3(q, up * 0.36);
  float l2 = dot(toL, toL), fall = 1.0 / (1.0 + l2 * 7.0);
  float3 glow = float3(0.30, 0.95, 0.90) * lureK;
  float lit = saturate(dot(N, toL / sqrt(l2)) * 0.8 + 0.2);
  float3 col = float3(0.0016, 0.0032, 0.0042) + float3(0.24, 0.23, 0.22) * (0.45 + 0.8 * wart) * lit * fall * glow * 2.0;
  // wet lips
  col += glow * 0.10 * fall * exp(-pow((gape - 0.018) / 0.014, 2.0));
  // the dark inside the mouth, a little light on its floor
  col = mix(col, float3(0.0008, 0.0015, 0.002) + float3(0.10, 0.05, 0.05) * glow * fall * sstep(0.02, -0.12, q.y - DEEP_GAPE.y - (q.x - DEEP_GAPE.x) * 0.24) * 0.7, mouth * (1.0 - rod));
  // a small eye that catches it
  float2 ey = q - float2(0.33, 0.215);
  float er = length(ey), eye = sstep(0.052 + px, 0.052 - px, er);
  float3 ball = float3(0.10, 0.13, 0.12) * glow * fall * 2.0 * sstep(0.022, 0.040, er) + glow * 1.6 * fall * exp(-dot(ey - float2(0.016, 0.013), ey - float2(0.016, 0.013)) * 9000.0);
  col = mix(col, ball, eye);
  col = mix(col, float3(0.66, 0.52, 0.48) * glow * fall * (0.6 + 2.0 * fall) * 2.6, teeth);
  col = mix(col, float3(0.10, 0.12, 0.12) * glow * (0.15 + 1.2 * s * s), rod * (1.0 - eye));
  // the water between us and it (by day it would be a black cut-out otherwise)
  float3 v = in.wpos - C.camPos.xyz;
  float dist = length(v);
  col += (deep_waterK(C, v / dist, C.p0.x) - float3(0.002, 0.003, 0.004)) * (1.0 - exp(-dist * C.p3.x)) * mix(1.0, 0.45, C.p3.z);
  float al = cov * reveal * (1.0 - C.p0.y);
  return float4(col * al, al);
}

vertex deep_POut deep_lure_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant float4* A [[buffer(2)]]) {
  float3 f = normalize(C.camPos.xyz - A[0].xyz);
  float3 r = normalize(cross(float3(0.0, 1.0, 0.0), f));
  float3 u = cross(f, r);
  float3 w = A[0].xyz + (r * 0.92 * A[1].z + u * (0.42 + A[1].w * 0.05)) * A[0].w;
  float4 clip = C.viewProj * float4(w, 1.0);
  float dist = max(clip.w, 0.05);
  float wsize = vid == 0 ? 0.075 : 1.5;
  float px = wsize * C.viewport.z * C.viewport.y * 0.5 / dist;
  float sz = clamp(px, 2.0, 500.0);
  float energy = min(1.0, (px * px + 3.0) / (sz * sz));
  deep_POut o;
  o.pos = clip;
  o.size = sz;
  o.col = (vid == 0 ? float3(0.55, 1.6, 1.5) : float3(0.10, 0.42, 0.45) * 0.14) * A[1].x * energy * (1.0 - C.p0.y);
  o.soft = vid == 0 ? 0.0 : 1.0;
  return o;
}

// ------------------------------------------------------------------ kelp: tall stalks with streaming blades, rooted on the sea floor
struct deep_Kelp { float4 pos; float4 info; };   // pos xyz root, w height; info x phase, y sway, z tone, w blade length
struct deep_KOut { float4 pos [[position]]; float3 wpos; float3 n; float2 uv; float tone; float part; };

inline float3 deep_stipe(deep_Kelp k, float s, float t) {
  float ph = k.info.x, s2 = s * s;
  float3 p = k.pos.xyz + float3(0.0, s * k.pos.w, 0.0);
  p.x += ((sin(t * 0.21 + ph + s * 2.6) * 0.55 + sin(t * 0.13 + ph * 1.7 + s * 5.0) * 0.2) + 0.9) * k.info.y * s2;
  p.z += cos(t * 0.17 + ph * 1.3 + s * 2.1) * 0.4 * k.info.y * s2;
  return p;
}
// how far the push of the water leans it, s of the way up (xy) and how fast (zw)
inline float4 deep_leant(const device float4* W, float s) {
  float x = saturate(s) * float(DEEP_JOINTS);
  int i = min(int(x), DEEP_JOINTS - 1);
  float f = x - float(i);
  float4 b = i > 0 ? W[i - 1] : float4(0.0), c = W[i], a = i > 1 ? W[i - 2] : float4(0.0), d = i < DEEP_JOINTS - 1 ? W[i + 1] : c * 2.0 - b;
  return b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a)));
}
inline float3 deep_stipeAt(deep_Kelp k, const device float4* W, float s, float t) {
  float2 l = deep_leant(W, s).xy;
  // (it leans without growing longer)
  return deep_stipe(k, s, t) + float3(l.x, -min(dot(l, l) / (2.0 * max(s, 0.15) * k.pos.w), 0.4 * s * k.pos.w), l.y);
}
inline float3 deep_blade(float3 root, float3 dir, float r, float Lb, float a) {
  // out from the stalk, then streaming with the current and drooping
  return root + (dir * r + float3(0.75, -0.28, 0.1) * r * r * 0.8) * Lb
       + float3(0.0, sin(a + r * 3.5), cos(a * 0.86 + r * 2.9)) * 0.07 * r;
}

vertex deep_KOut deep_kelp_vs(const device deep_Kelp* K [[buffer(4)]], const device float4* W0 [[buffer(6)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                              constant Cam& C [[buffer(1)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  deep_Kelp k = K[iid];
  const device float4* W = W0 + iid * DEEP_JOINTS;
  float t = C.camPos.w;
  const int2 co[6] = {int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1)};
  int q = int(vid) / 6;
  int2 c = co[vid % 6];
  float across = float(c.x) * 2.0 - 1.0;
  deep_KOut o;
  float3 p, n;
  if (q < 24) {
    float s = float(q + c.y) / 24.0;
    p = deep_stipeAt(k, W, s, t);
    float3 tang = normalize(deep_stipeAt(k, W, s + 0.02, t) - p);
    float3 vd = normalize(C.camPos.xyz - p);
    // (wider at the foot, where it grows out of its roots)
    float w = max((0.04 + 0.075 * exp(-s * k.pos.w * 4.5)) * (1.0 - 0.5 * s) * sqrt(saturate((1.0 - s) * 9.0)), distance(p, C.camPos.xyz) * C.viewport.w * 0.8);
    p += normalize(cross(tang, vd)) * across * w;
    n = vd;
    o.uv = float2(across, s);
    o.part = 0.0;
    o.tone = k.info.z;
  } else if (q >= 240) {
    // roots: they arch out from the foot of the stalk and go into the sand
    int b = (q - 240) / 6;
    float u = float((q - 240) % 6 + c.y) / 6.0, h = hash2i(int2(b, int(iid) * 7 + 9)), az = (float(b) + 0.7 * h) * 0.698 + k.info.x, reach = 0.24 + 0.26 * h;
    float3 out = float3(cos(az), 0.0, sin(az));
    float2 arch = float2(u * reach, 0.15 + (0.13 + 0.12 * h) * (1.0 - u * u) - 0.07 * u), next = float2((u + 0.05) * reach, 0.15 + (0.13 + 0.12 * h) * (1.0 - (u + 0.05) * (u + 0.05)) - 0.07 * (u + 0.05));
    p = k.pos.xyz + out * arch.x + float3(0.0, arch.y, 0.0);
    float3 tang = normalize(out * (next.x - arch.x) + float3(0.0, next.y - arch.y, 0.0)), vd = normalize(C.camPos.xyz - p);
    p += normalize(cross(tang, vd)) * across * max(0.030 * (1.0 - 0.6 * u), distance(p, C.camPos.xyz) * C.viewport.w * 0.8);
    n = normalize(vd + float3(0.0, 0.8, 0.0));
    o.uv = float2(across, u * 0.02);
    o.part = 0.0;
    o.tone = k.info.z;
  } else {
    int qq = q - 24;
    int b = qq / 9, sg = qq % 9;
    float hb = hash2i(int2(b, int(iid) * 7 + 3)), hb2 = hash2i(int2(b, int(iid) * 7 + 5));
    float sb = 0.08 + 0.90 * (float(b) + hb) / 24.0;
    float az = float(b) * 2.39996 + k.info.x;
    float r = float(sg + c.y) / 9.0;
    float Lb = k.info.w * (0.65 + 0.55 * hb2);
    float3 root = deep_stipeAt(k, W, sb, t);
    // a blade streams with the water that passes it, and trails behind its stalk
    float2 trail = -deep_leant(W, sb).zw * 0.5;
    if (D.info.z > 0.5) {
      float4 cl = C.viewProj * float4(root, 1.0);
      if (cl.w > 0.0) { float2 w = stir_wind(desk_uv(cl.xy / cl.w, D), flow); trail += float2(w.x, 0.3 * w.y) / (1.0 + 0.6 * length(w)) * 1.4 / (1.0 + 0.05 * cl.w); }
    }
    float3 pull = float3(trail.x, 0.0, trail.y) / (1.0 + length(trail)) * Lb * 0.8;
    float3 dir = normalize(float3(cos(az), 0.45, sin(az)));
    float a = t * 0.5 + k.info.x + float(b) * 1.3;
    p = deep_blade(root, dir, r, Lb, a) + pull * r * r;
    float3 tang = normalize(deep_blade(root, dir, r + 0.05, Lb, a) + pull * (r + 0.05) * (r + 0.05) - p);
    float3 wd = normalize(cross(tang, float3(0.0, 1.0, 0.0)));
    float tw = hb * 6.0 + r * 1.2 + sin(t * 0.3 + float(b)) * 0.3;
    wd = normalize(wd * cos(tw) + cross(tang, wd) * sin(tw));
    float w = Lb * 0.105 * pow(max(sin(3.14159 * pow(r, 0.6)), 0.0), 0.7);
    p += wd * across * w;
    n = cross(tang, wd);
    o.uv = float2(across, r);
    o.part = 1.0;
    o.tone = k.info.z * (0.75 + 0.5 * hb);
  }
  o.wpos = p;
  o.n = n;
  o.pos = C.viewProj * float4(p, 1.0);
  return o;
}

fragment float4 deep_kelp_fs(deep_KOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 N = normalize(in.n);
  float3 v = in.wpos - C.camPos.xyz;
  float dist = length(v);
  float3 V = -v / dist;
  if (dot(N, V) < 0.0) N = -N;
  float3 L = C.sunDir.xyz;
  float3 alb;
  if (in.part < 0.5) {
    alb = float3(0.085, 0.085, 0.04) * (1.0 - 0.4 * in.uv.x * in.uv.x);
  } else {
    alb = mix(float3(0.13, 0.135, 0.05), float3(0.25, 0.215, 0.075), saturate(in.tone - 0.4));
    alb *= 1.0 - 0.32 * exp(-pow(in.uv.x * 5.0, 2.0));                       // midrib
    alb *= 0.86 + 0.14 * sin(in.uv.y * 34.0 + in.uv.x * in.uv.x * 5.0);      // crinkled surface
  }
  // lit from above, glowing a little where the light comes through the blade toward us
  float thru = pow(saturate(dot(-V, L)), 2.0) * in.part;
  float3 col = alb * C.sunCol.rgb * (0.30 + 0.6 * abs(dot(N, L)) + 0.4 * saturate(N.y))
             + alb * float3(1.25, 1.2, 0.6) * C.sunCol.rgb * thru * 1.1
             + alb * deep_waterK(C, N, C.p0.x) * 1.5;
  col *= 1.0 + deep_caustic(in.wpos.xz, C.camPos.w) * 0.6 * sstep(-2.0, 4.0, in.wpos.y);
  float3 lv = C.p1.xyz - in.wpos;
  float ld = length(lv);
  col += alb * float3(1.0, 0.66, 0.42) * C.p0.z * 1.6 / (1.0 + ld * ld * 0.8);
  col = mix(col, deep_waterK(C, -V, C.p0.x), 1.0 - exp(-dist * C.p3.x));
  return float4(col * (1.0 - C.p0.y), 1.0);
}
