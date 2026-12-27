// ------------------------------------------------------------------ the fox (a rare visitor)
// A solid animal, felt out along each ray inside a card that faces us; the grass before it hides its legs.
struct MeadowFoxU {
  float4 base;    // xyz on the ground under it, w size
  float4 right;   // xyz camera right (flattened)
  float4 ahead;   // xyz the way it goes
  float4 anim;    // x gait phase, y walking 0…1 (0 = standing), z head up 0…1, w fade
};
struct MeadowFoxOut { float4 pos [[position]]; float3 wpos; };
vertex MeadowFoxOut meadow_fox_vs(uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant MeadowFoxU& F [[buffer(2)]]) {
  float2 c = float2((vid & 1) ? 0.72 : -0.72, (vid & 2) ? 0.66 : -0.05) * F.base.w;
  MeadowFoxOut o;
  o.wpos = F.base.xyz + F.right.xyz * c.x + float3(0.0, c.y, 0.0);
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  return o;
}
inline float meadow_smin(float a, float b, float k) {
  float h = saturate(0.5 + 0.5 * (b - a) / k);
  return mix(b, a, h) - k * h * (1.0 - h);
}
inline float meadow_limb(float3 p, float3 a, float3 b, float ra, float rb) {      // tapers from one end to the other
  float3 pa = p - a, ba = b - a;
  float h = saturate(dot(pa, ba) / dot(ba, ba));
  return length(pa - ba * h) - mix(ra, rb, h);
}
inline float meadow_egg(float3 p, float3 c, float3 r) {
  float3 q = (p - c) / r;
  float k = length(q);
  return k * (k - 1.0) / max(length(q / r), 1e-4);
}
struct MeadowFox { float d, ear, leg, tail; float3 head; };       // how far it is, and to its parts; the middle of the head
// p: ahead, up, to its side
inline MeadowFox meadow_foxAt(float3 p, float4 anim) {
  float ph = anim.x, walk = anim.y, up = anim.z;
  p.y -= 0.010 * sin(ph * 2.0) * walk;
  MeadowFox f;
  float3 m = float3(p.xy, abs(p.z));
  // a deep chest, a waist, a round haunch
  float d = meadow_limb(p, float3(0.12, 0.286, 0.0), float3(-0.16, 0.298, 0.0), 0.080, 0.077);
  d = meadow_smin(d, meadow_egg(p, float3(0.115, 0.285, 0.0), float3(0.105, 0.102, 0.074)), 0.05);
  d = meadow_smin(d, meadow_egg(p, float3(-0.155, 0.284, 0.0), float3(0.104, 0.094, 0.072)), 0.05);
  // the neck is short and thick with fur, the head carried low when it walks
  float3 h = float3(0.272 - 0.020 * up, 0.356 + 0.060 * up, 0.0);
  f.head = h;
  d = meadow_smin(d, meadow_limb(p, float3(0.150, 0.318, 0.0), h - float3(0.028, 0.012, 0.0), 0.084, 0.056), 0.045);
  float face = meadow_egg(p, h, float3(0.058, 0.047, 0.050));
  face = meadow_smin(face, meadow_egg(m, h + float3(-0.008, -0.014, 0.028), float3(0.044, 0.034, 0.030)), 0.02);       // cheeks
  face = meadow_smin(face, meadow_limb(p, h + float3(0.030, -0.012, 0.0), h + float3(0.118, -0.030, 0.0), 0.028, 0.0095), 0.022);
  d = meadow_smin(d, face, 0.024);
  float3 e = m - (h + float3(-0.022, 0.034, 0.030));
  f.ear = meadow_limb(e, float3(0.0), float3(-0.012, 0.062, 0.012), 0.023, 0.003);
  d = meadow_smin(d, f.ear, 0.010);
  // the brush, thin at its root, then as full as the body
  float sway = sin(ph * 0.5 + 1.0) * 0.03 * walk;
  float3 t0 = float3(-0.235, 0.305, 0.0), t1 = float3(-0.345, 0.232, sway), t2 = float3(-0.490, 0.182 + 0.02 * walk, sway * 2.2), t3 = float3(-0.575, 0.190 + 0.03 * walk, sway * 3.0);
  f.tail = meadow_smin(meadow_limb(p, t0, t1, 0.026, 0.050), meadow_limb(p, t1, t2, 0.050, 0.047), 0.03);
  f.tail = meadow_smin(f.tail, meadow_limb(p, t2, t3, 0.047, 0.008), 0.03);
  d = meadow_smin(d, f.tail, 0.022);
  f.leg = 1e3;
  for (int i = 0; i < 4; i++) {
    float x = i < 2 ? 0.135 : -0.165, side = (i & 1) ? 0.040 : -0.040;
    float a = ph + ((i == 0 || i == 3) ? 0.0 : 3.14159) + ((i & 1) ? 0.25 : 0.0);        // trotting: diagonal pairs together
    float3 hip = float3(x, 0.27, side), foot = float3(x + sin(a) * 0.085 * walk, 0.010 + max(0.0, cos(a)) * 0.045 * walk, side);
    float3 knee = mix(hip, foot, 0.52) + float3(i < 2 ? 0.012 : -0.028, 0.0, 0.0);
    f.leg = min(f.leg, min(meadow_limb(p, hip, knee, i < 2 ? 0.032 : 0.042, 0.020), meadow_limb(p, knee, foot, 0.019, 0.014)));
  }
  f.d = meadow_smin(d, f.leg, 0.028);
  return f;
}
fragment float4 meadow_fox_fs(MeadowFoxOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                              constant MeadowFoxU& F [[buffer(2)]], constant AtmosS& A [[buffer(10)]], texture2d<float> HZ [[texture(9)]]) {
  float3 X = F.ahead.xyz, Y = float3(0.0, 1.0, 0.0), Z = cross(X, Y);
  float size = F.base.w;
  float3 rel = (in.wpos - F.base.xyz) / size, rd = normalize(in.wpos - C.camPos.xyz);
  float3 o = float3(dot(rel, X), rel.y, dot(rel, Z)), v = float3(dot(rd, X), rd.y, dot(rd, Z));
  float px = C.viewport.w * distance(C.camPos.xyz, in.wpos) / size;
  float t = -0.62, least = 1e3, at = t;
  MeadowFox f;
  for (int i = 0; i < 30; i++) {
    f = meadow_foxAt(o + v * t, F.anim);
    if (f.d < least) { least = f.d; at = t; }
    if (f.d < 0.0006 || t > 0.62) break;
    t += f.d * 0.92;
  }
  float cover = 1.0 - sstep(0.0, px * 1.4, least);
  if (cover < 0.02) discard_fragment();
  float3 p = o + v * at;
  f = meadow_foxAt(p, F.anim);
  const float e = 0.004;
  float3 n = normalize(float3(meadow_foxAt(p + float3(e, 0, 0), F.anim).d, meadow_foxAt(p + float3(0, e, 0), F.anim).d, meadow_foxAt(p + float3(0, 0, e), F.anim).d) - f.d + 1e-6);
  // hair, laid back along the body
  float3 q = float3(p.x * 26.0 + p.y * 22.0, p.y * 90.0 - p.x * 18.0, p.z * 90.0);
  float hair = vnoise3(q) * 0.6 + vnoise3(q * 2.1 + 9.0) * 0.4;
  n = normalize(n + float3(-0.10, 0.28, 0.20) * (hair - 0.5));
  // rust along the back, paler down the sides, cream below; black stockings and ears
  float3 h = f.head, m = float3(p.xy, abs(p.z));
  float3 alb = mix(float3(0.300, 0.150, 0.062), float3(0.225, 0.084, 0.030), sstep(-0.25, 0.75, n.y)) * (0.70 + 0.60 * hair);
  float3 cream = float3(0.43, 0.37, 0.29) * (0.80 + 0.40 * hair);
  alb = mix(alb, cream, sstep(-0.20, -0.75, n.y) * sstep(0.006, 0.03, f.leg));
  alb = mix(alb, cream, sstep(0.010, -0.010, meadow_egg(m, h + float3(0.045, -0.034, 0.030), float3(0.080, 0.028, 0.036))));              // cheeks and throat
  alb = mix(alb, cream, sstep(0.02, -0.02, meadow_egg(p, float3(0.215, 0.285, 0.0), float3(0.040, 0.070, 0.050))) * 0.85);
  alb = mix(alb, float3(0.030, 0.022, 0.018), sstep(0.010, 0.0, f.leg) * sstep(0.20, 0.11, p.y));
  alb = mix(alb, float3(0.040, 0.028, 0.022), sstep(0.004, -0.001, f.ear) * sstep(0.045, 0.070, p.y - h.y));
  alb = mix(alb, cream * 1.15, sstep(-0.470, -0.520, p.x + 0.03 * hair));
  float eye = length((m - h - float3(0.040, 0.010, 0.040)) * float3(1.0, 1.3, 0.7));
  alb = mix(alb, float3(0.010), max(sstep(0.0115, 0.0075, eye), sstep(0.016, 0.011, length(p - h - float3(0.124, -0.028, 0.0)))));
  // the scene's light on something round: the sun going softly round it and burning in the loose fur at its edge, the sky from
  // above, its own shade and the grass's below
  float3 N = normalize(X * n.x + Y * n.y + Z * n.z), L = C.sunDir.xyz;
  float deep = sstep(0.10, 0.36, p.y), nv = saturate(-dot(N, rd)), wrap = saturate(dot(N, L) * 0.65 + 0.35), edge = pow(1.0 - nv, 2.5);
  float3 col = alb * (R.ambTop.rgb * (0.35 + 0.95 * saturate(N.y * 0.5 + 0.5)) + C.sunCol.rgb * wrap * 0.50 + R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz)) * 0.22);
  col *= mix(0.42, 1.0, deep) * (0.62 + 0.38 * sstep(-0.7, 0.3, n.y));
  col += C.sunCol.rgb * (alb + 0.03) * edge * saturate(dot(N, L) + 0.55) * (0.75 + 0.9 * C.p3.y) * mix(0.3, 1.0, deep);
  col = meadowFog(col, in.wpos, C, A, HZ);
  return float4(col, cover * F.anim.w);
}

// ------------------------------------------------------------------ what flies: egrets and a kite far off, butterflies and dragonflies close by
struct MeadowFlyV { float4 pos; float4 uv; };     // pos: right, up, ahead (half a wing span = 1), w part: 0 body, 1 wing, 2 legs and bill; uv: across the wing (0 front), along it (0 root), hind wing, 0
struct MeadowFlyer {
  float4 at;        // xyz, half its wing span
  float4 right;     // w: how far the wings are up (radians)
  float4 ahead;     // w: how much the outer wing follows late
  float4 look;      // kind (0 egret, 1 kite, 2 butterfly, 3 dragonfly), its own number, how much of it is there, 0
};
struct MeadowFlyOut { float4 pos [[position]]; float3 wpos; float3 n; float4 uv; float4 look [[flat]]; float part [[flat]]; };
vertex MeadowFlyOut meadow_fly_vs(const device MeadowFlyV* V [[buffer(0)]], const device MeadowFlyer* I [[buffer(2)]], uint vid [[vertex_id]],
                                  uint iid [[instance_id]], constant Cam& C [[buffer(1)]]) {
  MeadowFlyV v = V[vid];
  MeadowFlyer f = I[iid];
  float3 p = v.pos.xyz, n = float3(0.0, 1.0, 0.0);
  if (v.pos.w == 1.0) {
    float side = sign(p.x), x = abs(p.x), a = f.right.w, elbow = f.look.x < 1.5 ? 0.46 : 9.0;
    float b = a + f.ahead.w, in = min(x, elbow), out = x - in;
    p.x = side * (in * cos(a) + out * cos(b));
    p.y += in * sin(a) + out * sin(b);
    float q = x > elbow ? b : a;
    n = float3(-side * sin(q), cos(q), 0.0);
  } else n = normalize(float3(p.x, v.uv.z, 0.0) + 1e-4);
  float3 R = f.right.xyz, F = f.ahead.xyz, U = normalize(cross(R, F));
  MeadowFlyOut o;
  o.wpos = f.at.xyz + (R * p.x + U * p.y + F * p.z) * f.at.w;
  o.n = normalize(R * n.x + U * n.y + F * n.z);
  o.pos = C.viewProj * float4(o.wpos, 1.0);
  o.uv = v.uv; o.look = f.look; o.part = v.pos.w;
  return o;
}
fragment float4 meadow_fly_fs(MeadowFlyOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                              constant MeadowS& S [[buffer(4)]], constant AtmosS& A [[buffer(10)]], texture2d<float> HZ [[texture(9)]]) {
  float3 V = normalize(C.camPos.xyz - in.wpos), L = C.sunDir.xyz, N = normalize(in.n);
  if (dot(N, V) < 0.0) N = -N;
  float kind = in.look.x, own = in.look.y, a = in.look.z, through = 0.35;
  float x = in.uv.x, y = in.uv.y, wing = in.part == 1.0 ? 1.0 : 0.0;
  float3 alb;
  if (kind < 0.5) alb = in.part == 2.0 ? float3(0.16, 0.12, 0.05) : float3(0.74, 0.73, 0.70) * (1.0 - 0.16 * wing * sstep(0.3, 1.0, x));
  else if (kind < 1.5) { alb = mix(float3(0.120, 0.070, 0.038), float3(0.045, 0.032, 0.024), wing * sstep(0.35, 0.9, max(x, y))); through = 0.10; }
  else if (kind < 2.5) {
    // wings of coloured dust: dark edges, light spots along them, veins
    float3 base = own < 0.36 ? float3(0.80, 0.70, 0.22) : own < 0.62 ? float3(0.78, 0.76, 0.68) : own < 0.84 ? float3(0.72, 0.30, 0.07) : float3(0.20, 0.33, 0.58);
    float edge = max(sstep(0.70, 0.90, y), max(sstep(0.10, 0.02, x), sstep(0.86, 0.98, x)) * 0.8);
    float spot = sstep(0.055, 0.030, length(float2((fract(x * 4.0) - 0.5) * 0.25, y - 0.86)));
    float vein = sstep(0.10, 0.02, abs(fract(x * 5.0 + 0.5) - 0.5)) * 0.35 * sstep(0.1, 0.3, y);
    alb = mix(base * (0.80 + 0.25 * y), float3(0.045, 0.032, 0.026), saturate(edge * 0.9 + vein));
    alb = mix(alb, float3(0.75, 0.68, 0.52), spot * 0.8);
    if (wing < 0.5) alb = float3(0.045, 0.035, 0.028);
    through = 0.55;
  } else if (wing > 0.5) {
    // clear wings beating too fast to see: a shimmer of sky
    float nv = saturate(dot(N, V));
    a *= (0.16 + 0.22 * sstep(0.10, 0.0, x) + 0.25 * sstep(0.10, 0.06, length(float2(x - 0.12, (y - 0.86) * 1.5)))) * (0.6 + 0.4 * nv);
    alb = float3(0.55, 0.60, 0.62); through = 0.9;
  } else alb = own < 0.5 ? float3(0.40, 0.075, 0.040) : float3(0.055, 0.17, 0.23);
  float vl = saturate(dot(-V, L));
  float3 sky = mix(R.ambBot.rgb + R.ambTop.rgb * 0.45, R.ambTop.rgb, N.y * 0.5 + 0.5);
  float3 col = alb * (C.sunCol.rgb * (saturate(dot(N, L)) * 0.6 + wing * through * (0.25 + vl * vl * 0.9)) + sky * 1.25 + R.keyCol.rgb * 0.20);
  col = meadowFog(col, in.wpos, C, A, HZ);
  return float4(col * a, a);
}

// ------------------------------------------------------------------ what drifts: seeds on their down, midges dancing in the last sun, dust, fireflies
struct MeadowMote { float4 at; float4 look; };    // at: xyz (or three random numbers), size (m); look: kind, its own number, how much of it, turn
struct MeadowMoteOut { float4 pos [[position]]; float2 q; half4 col [[flat]]; float2 look [[flat]]; };   // col a: 1 lies over what is behind, 0 only adds light
vertex MeadowMoteOut meadow_mote_vs(const device MeadowMote* M [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]],
                                    constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(5)]], constant float4& U [[buffer(2)]],
                                    constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  MeadowMote m = M[iid];
  float t = C.camPos.w, kind = m.look.x, own = m.look.y, show = m.look.z, size = m.at.w;
  float3 p = m.at.xyz, r = p, eye = C.camPos.xyz;
  float2 wd = C.p0.xy;
  float day = C.p3.x, nt = C.p3.y, dusk = saturate(1.0 - day - nt);
  if (kind < 0.5) {
    // seeds sail with the wind, rising and sinking, always somewhere in the air before us
    float along = t * (0.16 + 0.55 * C.p0.z) * (0.7 + 0.6 * own);
    float3 q = float3(r.x * 9.0 + wd.x * along, r.y, r.z * 8.0 + wd.y * along * 0.4);
    p = float3(fract(q.x / 9.0) * 9.0 - 4.5, 0.0, -1.7 - fract(q.z / 8.0) * 8.0);
    p.y = eye.y - 0.55 + r.y * 1.35 + 0.18 * sin(t * 0.31 + own * 40.0) + 0.05 * sin(t * 0.9 + own * 71.0);
    show *= U.x * sstep(0.0, 0.8, 4.5 - abs(p.x));
  } else if (kind < 1.5) {
    // midges: a few loose columns of them over the grass toward the sun
    float g = floor(own * 3.0);
    float3 c = float3(0.95 + g * 1.05, eye.y - 0.42 + 0.10 * g, -4.6 - g * 1.5);
    c.xz += 0.25 * float2(sin(t * 0.21 + g), cos(t * 0.17 + g * 2.0));
    float w = 1.6 + 2.2 * r.x;
    p = c + float3((r.x - 0.5) * 0.9 + 0.09 * sin(t * w + r.y * 50.0), (r.y - 0.5) * 1.1 + 0.16 * sin(t * w * 1.37 + r.z * 40.0), (r.z - 0.5) * 0.9 + 0.09 * cos(t * w * 0.9 + r.x * 30.0));
    show *= U.y;
  } else if (kind < 2.5) {
    // fireflies: over the grass from close by to far down the field, each with its own slow rhythm
    float d = 4.7 + 23.0 * r.x * r.x, a = (r.y * 2.0 - 1.0) * 0.72 - 0.12;
    p = float3(sin(a) * d, 0.0, -cos(a) * d);
    p.xz += float2(sin(t * 0.23 + own * 31.0) + 0.4 * sin(t * 0.61 + own * 17.0), cos(t * 0.19 + own * 23.0)) * (0.30 + 0.02 * d);
    p.y = meadow_crown(p.xz) + 0.38 + 0.85 * r.z * r.z + 0.10 * sin(t * 0.4 + own * 50.0);
    float ph = fract(t * (0.10 + 0.06 * r.z) + own * 7.3);
    show *= U.z * sstep(0.0, 0.10, ph) * sstep(0.55, 0.22, ph);
  } else if (kind < 3.5) {
    // dust in the air close to us
    p = float3((fract(r.x + t * 0.006 * (0.5 + own)) - 0.5) * 6.0, eye.y - 0.7 + 1.5 * fract(r.y + 0.004 * t * (own - 0.4)), -0.9 - r.z * 4.5);
    p += 0.05 * float3(sin(t * 0.4 + own * 60.0), cos(t * 0.33 + own * 45.0), 0.0);
    show *= U.w;
  }
  float3 v = p - eye;
  float dist = length(v);
  float3 rd = v / max(dist, 1e-3);
  // nothing drifts across the mascot's face
  float3 face = C.p1.xyz + float3(0.0, 0.20, 0.0) - eye;
  if (kind != 2.0 && kind != 5.0 && dist < length(face) + 0.2) show *= sstep(0.34, 0.48, length(rd * length(face) - face));
  float vl = saturate(dot(rd, C.sunDir.xyz));
  float back = 0.10 + 0.25 * vl * vl + 0.9 * pow(vl, 24.0);
  MeadowMoteOut o;
  float3 col; float over = 0.0;
  float px = C.viewport.z * C.viewport.y * 0.5 / max(dist, 0.1), least = 1.0;
  if (kind == 0.0 || kind == 4.0) {
    col = float3(0.78, 0.74, 0.66) * (C.sunCol.rgb * (0.16 + back * 1.4) + R.ambTop.rgb * 1.2); over = 1.0;
    least = 2.5;
  } else if (kind == 1.0) { col = float3(1.0, 0.78, 0.48) * C.sunCol.rgb * back * 0.75; over = 0.6; }
  else if (kind == 3.0) { col = float3(1.0, 0.88, 0.70) * C.sunCol.rgb * back * 0.10; size *= 1.0 + 0.7 * sstep(2.5, 1.0, dist); }
  else { col = float3(0.62, 0.80, 0.20) * 1.35; least = 6.0; }
  // smaller than its least size it is drawn at that size, and fainter
  float s = max(size, least / px);
  show *= min(1.0, size * size / (s * s) * 1.6);
  o.look = float2(kind, own * 6.28 + m.look.w + t * 0.12 * (own - 0.5));
  o.col = half4(half3(col), half(over)) * half(saturate(show));
  o.pos = C.viewProj * float4(p, 1.0);
  if (kind < 0.5) o.pos = stir_sweep(o.pos, D, flow, 0.5);
  float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
  o.q = corner;
  o.pos.xy += corner * s * C.viewport.z * float2(C.viewport.y / C.viewport.x, 1.0);
  if (show < 0.004) o.pos = float4(0.0, 0.0, -1.0, 1.0);
  return o;
}
fragment half4 meadow_mote_fs(MeadowMoteOut in [[stage_in]]) {
  float r = length(in.q), k;
  if (r > 1.0) discard_fragment();
  if (in.look.x == 0.0 || in.look.x == 4.0) {
    // a parachute of fine hairs around a small dark seed
    float a = atan2(in.q.y, in.q.x) + in.look.y, w = fwidth(r);
    float hair = pow(0.5 + 0.5 * cos(a * 11.0 + 2.0 * sin(a * 3.0)), 5.0);
    k = (0.16 + 0.62 * mix(hair, 0.4, saturate(w * 7.0))) * (1.0 - r * r) + 0.55 * exp(-r * r * 60.0);
  } else if (in.look.x == 2.0 || in.look.x == 5.0) {
    float g = 1.0 - r;
    k = 1.0 * exp(-r * r * 46.0) + 0.085 * g * g;
  } else k = (1.0 - r * r) * (1.0 - r * r);
  return in.col * half(k);
}

// ------------------------------------------------------------------ the evening sun's light standing in the air over the field
struct MeadowShaftOut { float4 pos [[position]]; half3 col; };
constant float MEADOW_SHAFT_ROWS = 40.0, MEADOW_SHAFT_COLUMNS = 96.0;                  // (MeadowLife.swift draws as many)
// It is so soft that a net of points over the picture is enough: worked out at every pixel it cost a millisecond.
vertex MeadowShaftOut meadow_shaft_vs(uint vid [[vertex_id]], uint row [[instance_id]], constant Cam& C [[buffer(1)]], constant float4& U [[buffer(2)]]) {
  float2 ndc = float2(float(vid >> 1) / MEADOW_SHAFT_COLUMNS, (float(row) + float(vid & 1)) / MEADOW_SHAFT_ROWS) * 2.0 - 1.0;
  // some metres off: what is nearer (the mascot, the closest grass) stands in front of it
  float3 ahead = normalize(viewRay(float2(0.0), C));
  float4 c = C.viewProj * float4(C.camPos.xyz + ahead * 5.2, 1.0);
  float3 d = viewRay(ndc, C), L = meadow_sunDirection(C);
  float2 a = float2(atan2(d.x, -d.z), asin(d.y)), s = float2(atan2(L.x, -L.z), asin(L.y));
  float2 q = (a - s) * float2(1.0, 1.25);
  float r = length(q), t = C.camPos.w;
  // beams between the clouds and the crowns of the trees: soft, slowly opening and closing
  float an = atan2(q.y, q.x);
  float beam = vnoise(float2(an * 3.4 + 9.0, t * 0.030)) * 0.75 + vnoise(float2(an * 8.0 + 3.0, t * 0.047)) * 0.25;
  beam = 0.12 + 1.25 * sstep(0.36, 0.68, beam);
  beam = mix(0.75, beam, sstep(0.02, 0.16, r));
  // toward the grass they melt into one another and are gone before they could draw an edge on it
  beam = mix(0.45, beam, sstep(-0.16, -0.02, a.y));
  float k = beam * exp(-r * 2.6) * sstep(-0.235, 0.0, a.y) * sstep(0.10, -0.03, a.y - s.y);
  MeadowShaftOut o;
  // (where there is no light the net closes up, and nothing is drawn)
  o.pos = a.y < -0.30 || a.y - s.y > 0.16 ? float4(0.0, 0.0, -1.0, 1.0) : float4(ndc, c.z / c.w, 1.0);
  o.col = half3(C.sunCol.rgb * float3(1.0, 0.80, 0.52) * k * U.x);
  return o;
}
fragment half4 meadow_shaft_fs(MeadowShaftOut in [[stage_in]]) { return half4(in.col, 0.0h); }
