// What lives and moves in the valley: a pair of kites, a skein of geese, other balloons, a boat on the lake, and now and then the
// whale. And the weather: curtains of rain, a rainbow, drops and flakes close to us.

// ------------------------------------------------------------------ birds
struct ValleyBirdU { float4 at; float4 way; };         // where the leader is (m), w seconds; which way it flies, w how much is left of them (haze)
struct ValleyBirdOut { float4 pos [[position]]; float3 n; float3 p; float3 l; };
vertex ValleyBirdOut valley_bird_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], uint k [[instance_id]],
                                    constant ValleyU& Y [[buffer(1)]], constant ValleyBirdU& B [[buffer(2)]]) {
  MVert m = V[vid];
  float3 p = m.pos.xyz, n = m.nrm.xyz;
  float t = B.at.w, id = float(k), h1 = hash2i(int2(int(k), 5)), h2 = hash2i(int2(int(k), 9));
  // the wing beats from the shoulder, its outer half following behind; now and then one glides
  float beat = t * (7.2 + 0.8 * h1) + id * 1.7, row = sstep(-0.75, -0.35, sin(t * 0.33 + h2 * 6.28));
  float span = abs(p.z), sd = sign(p.z);
  float a = (0.10 + 0.42 * sin(beat)) * row + 0.10 * (1.0 - row), b = (0.10 + 0.50 * sin(beat - 0.9)) * row + 0.02;
  if (m.pos.w > 0.5) {
    float in1 = min(span, 0.42), out1 = span - in1;
    p.z = sd * (cos(a) * in1 + cos(b) * out1);
    p.y += sin(a) * in1 + sin(b) * out1;
    float c = span > 0.42 ? b : a;
    n = normalize(float3(0.0, cos(c), -sd * sin(c)));
  } else p.y -= 0.035 * sin(beat) * row;
  // a V, one arm longer than the other, nobody quite in place
  float r = float((k + 1) / 2), arm = k % 2 == 0 ? 1.0 : -1.0;
  float3 f = B.way.xyz, side = normalize(cross(f, float3(0.0, 1.0, 0.0))), up = cross(side, f);
  float3 o = -f * (r * 2.5 + 0.5 * sin(t * 0.5 + h1 * 9.0)) + side * arm * (r * 1.75 + 0.3 * sin(t * 0.37 + h2 * 9.0)) + up * (0.35 * sin(t * 0.43 + id * 2.1) - r * 0.12);
  ValleyBirdOut q;
  q.p = B.at.xyz + (o + f * p.x + up * p.y + side * p.z) * 3.4;
  q.n = f * n.x + up * n.y + side * n.z;
  q.l = m.pos.xyz;
  q.pos = Y.viewProj * float4(q.p, 1.0);
  return q;
}
fragment float4 valley_bird_fs(ValleyBirdOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]], constant ValleyBirdU& B [[buffer(5)]]) {
  float3 E = normalize(V.eye.xyz - in.p), N = normalize(in.n); if (dot(N, E) < 0.0) N = -N;
  // snow geese: white, black at the wing tips; the kites are brown all over, lighter at the hand of the wing
  float wing = sstep(0.10, 0.14, abs(in.l.z)); float3 alb;
  if (B.way.y > 5.0) alb = mix(float3(0.120, 0.066, 0.034), float3(0.055, 0.036, 0.024), wing * sstep(-0.02, -0.12, in.l.x)) + float3(0.16, 0.12, 0.08) * sstep(0.50, 0.60, abs(in.l.z)) * sstep(0.80, 0.68, abs(in.l.z));
  else {
    alb = mix(float3(0.62, 0.61, 0.57), float3(0.050, 0.046, 0.044), wing * sstep(0.62, 0.80, abs(in.l.z)));
    alb = mix(alb, float3(0.55, 0.26, 0.12), sstep(0.62, 0.66, in.l.x) * (1.0 - wing));
  }
  float ndl = dot(N, V.sun.xyz); float4 air = valley_air(in.p, V, S);
  float3 c = alb * (V.sunCol.rgb * (saturate(ndl) * 0.9 + wing * saturate(-ndl) * 0.25) + mix(S.up.rgb, dot(S.up.rgb, float3(0.3, 0.6, 0.1)) * float3(1.0, 0.98, 1.02), 0.7) * (0.65 + 0.35 * N.y));      // (white feathers take only a hint of the sky's blue)
  return float4(mix(c, air.rgb, air.a) * U.eye.w, 1.0);
}
// a pair of kites circling on stiff wings
vertex ValleyBirdOut valley_kite_vs(const device MVert* M [[buffer(0)]], uint vid [[vertex_id]], uint k [[instance_id]], constant ValleyU& Y [[buffer(1)]], constant ValleyBirdU& B [[buffer(2)]]) {
  MVert m = M[vid]; float3 p = m.pos.xyz, n = m.nrm.xyz; float t = B.at.w, id = float(k), turn = t * (0.085 + 0.012 * id) + id * 2.4, wide = 95.0 + 34.0 * id;
  if (m.pos.w > 0.5) { float s = abs(p.z); p.y += 0.10 * s + 0.05 * sin(t * 0.7 + id) * s; p.x *= 1.35; p.z *= 1.15; } else if (p.x > 0.2) p.x = 0.2 + (p.x - 0.2) * 0.35;      // (a short neck, wings held a little up)
  float3 at = B.at.xyz + float3(cos(turn) * wide, 26.0 * sin(t * 0.05 + id * 2.0) - 22.0 * id, sin(turn) * wide), f = normalize(float3(-sin(turn), 0.02, cos(turn)));
  float3 out = float3(cos(turn), 0.0, sin(turn)), up = normalize(float3(0.0, 1.0, 0.0) - out * 0.42), side = cross(f, up);
  ValleyBirdOut q; q.p = at + (f * p.x + up * p.y + side * p.z) * 4.6; q.n = f * n.x + up * n.y + side * n.z; q.l = m.pos.xyz; q.pos = Y.viewProj * float4(q.p, 1.0); return q;
}

// ------------------------------------------------------------------ the whale
struct ValleyWhaleU { float4x4 model; float4 pose; float4 eye; };
struct ValleyWhaleOut { float4 pos [[position]]; float3 p [[centroid_perspective]]; float3 n [[centroid_perspective]]; float3 l [[centroid_perspective]]; float part [[flat]]; float2 at [[centroid_perspective]]; float3 lit [[centroid_perspective]];
  float4 air [[centroid_perspective]]; float3 fw [[flat]]; };      // (what changes slowly over it: worked out at the corners)

// bends the body and sets the fins: returns the point, turns the normal with it
inline float3 valley_whaleShape(float3 p, thread float3& n, int part, float side, constant ValleyWhaleU& W) {
  if (part == 2) {
    float lift = W.pose.w;
    // The shoulder never moves: from there the fin bends in one long arc, its tip turned by `lift`, and it is swept back
    // without turning the chord, so that the root stays sunk in the skin.
    const float hang = -0.62, reach = 0.31;
    float out = abs(p.z), k = (abs(lift) < 0.01 ? 0.01 : lift) / reach, a = hang + k * out;
    float c = cos(a), s = sin(a), nz = n.z * side, x = p.x - out * (0.50 + 0.9 * out);
    n = normalize(float3(n.x, n.y * c + nz * s, nz * c - n.y * s));
    p = float3(x, (cos(hang) - c) / k + p.y * c, (s - sin(hang)) / k - p.y * s);
    // toward the root it takes over the roundness of the flank
    n = normalize(mix(float3(0.0, -0.50, 0.86), n, sstep(0.040, 0.115, out)));
    p.z *= side; n.z *= side;
    p += float3(-0.312, -0.026, side * 0.036);
  } else if (part == 3) {
    p.x -= 0.945;
    p.y += 0.004;
  }
  // the arch of the back, and the beat that runs down to the tail
  float x = -p.x - 0.30;
  float k = max(x, 0.0);
  float y = W.pose.x * x * x * 1.6 + W.pose.y * 0.16 * k * k * k * 3.0;
  float slope = -(W.pose.x * 3.2 * x + W.pose.y * 0.48 * 3.0 * k * k);
  p.y += y;
  float c = 1.0 / sqrt(1.0 + slope * slope), s = slope * c;
  n = float3(n.x * c - n.y * s, n.x * s + n.y * c, n.z);
  return p;
}
// (the mesh has the fin of one side only; it is drawn a second time, turned over, for the other)
vertex ValleyWhaleOut valley_whale_vs(const device MVert* M [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], constant ValleyWhaleU& W [[buffer(2)]], constant ValleyAir& S [[buffer(3)]],
                                      texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]]) {
  MVert m = M[vid]; ValleyWhaleOut o; int part = int(m.pos.w * 0.5);
  float3 n = m.nrm.xyz, p = valley_whaleShape(m.pos.xyz, n, part, iid == 0 ? -1.0 : 1.0, W); float4 w = W.model * float4(p, 1.0);
  o.p = w.xyz; o.l = m.pos.xyz; o.n = (W.model * float4(n, 0.0)).xyz; o.part = float(part); o.at = float2(m.pos.w - float(part) * 2.0, m.nrm.w);
  o.pos = V.viewProj * w; o.lit = float3(mix(0.45, 1.0, valley_sunAt(valley_uv(w.xz), w.xyz, V, was, now, noise))); o.air = valley_air(w.xyz, V, S);
  o.fw = normalize((W.model * float4(1.0, 0.0, 0.0, 0.0)).xyz); return o;
}

fragment float4 valley_whale_fs(ValleyWhaleOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& Y [[buffer(3)]], constant ValleyAir& S [[buffer(4)]],
                                constant ValleyWhaleU& W [[buffer(5)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], texture3d<float> N3 [[texture(0)]]) {
  float3 V = normalize(Y.eye.xyz - in.p), N = normalize(in.n), L = Y.sun.xyz;
  float3 l = in.l;
  int part = int(in.part + 0.5);
    float m1 = N3.sample(valleyT, l * 3.3).r, m2 = N3.sample(valleyT, l * 13.0 + 0.3).g, m3 = N3.sample(valleyT, l * 61.0).g;
  // slate above, pale below, mottled where the two meet
  float3 dark = mix(float3(0.034, 0.045, 0.064), float3(0.088, 0.108, 0.136), sstep(0.25, 0.80, m1 * 0.75 + m2 * 0.25));
  // long pale scratches along its sides
  float sc = N3.sample(valleyT, float3(l.x * 2.2, l.y * 26.0, l.z * 26.0) + m1 * 0.3).g;
  dark = mix(dark, float3(0.20, 0.22, 0.24), 0.20 * sstep(0.62, 0.84, sc));
  float3 pale = float3(0.37, 0.42, 0.48);
  float ao = 1.0, white = 0.0, wet = 1.0;
  float3 alb = dark;
  float3 round = normalize(cross(in.fw, N) + 1e-5);
  if (part == 0) {
    float u = in.at.x, th = (in.at.y - 0.25) * 6.2831853;              // -90 keel, 0 side, 90 back
    float s = sin(th);
    if (th > 1.5707963) th = 3.1415927 - th;                            // both sides alike
    // the long mouth: from the tip back under the eye, turning down at its end
    float ml = -0.02 - 0.30 * sstep(0.12, 0.225, u) - 0.05 * sin(u * 20.0) * sstep(0.2, 0.05, u);
    float md = (s - ml);
    float mouth = exp(-md * md * 1500.0) * sstep(0.232, 0.215, u);
    // the throat's grooves: from the chin to the navel
    float thr = sstep(ml - 0.06, ml - 0.16, s) * sstep(0.56, 0.44, u + 0.10 * s) * sstep(0.008, 0.04, u);
    float wave = in.at.y * 96.0 + 0.5 * (m1 - 0.5);
    float fold = abs(fract(wave) - 0.5) * 2.0;                          // 0 in a groove
    float fine = saturate(1.5 - fwidth(wave) * 3.2);
    float dip = sstep(0.42, 0.0, fold);
    ao *= 1.0 - 0.52 * dip * thr * fine;
    N = normalize(N + round * (fract(wave) < 0.5 ? -1.0 : 1.0) * sstep(0.7, 0.1, fold) * 0.38 * thr * fine);
    white = sstep(-0.35, -0.85, s + 0.55 * (m1 - 0.5) + 0.35 * (m2 - 0.5)) * sstep(0.95, 0.6, u) + 0.55 * thr * sstep(0.42, 0.75, m1 + 0.25 * m2);
    white = max(white, thr * 0.22);
    ao *= 1.0 - 0.80 * mouth;
    // barnacles about the chin and the jaw's edge, old scars
    float crust = sstep(0.60, 0.74, m3) * (sstep(0.09, 0.02, u) * 0.9 + exp(-md * md * 160.0) * sstep(0.25, 0.2, u) * 0.7 + 0.10);
    alb = mix(alb, pale, saturate(white) * 0.9);
    alb = mix(alb, float3(0.42, 0.42, 0.37), crust * 0.75);
    wet *= 1.0 - 0.7 * crust;
    // the eye, in its folds, just above the corner of the mouth
    float2 e = float2((u - 0.203) * 1.0, (th + 0.13) * 0.085);
    const float size = 0.0058;
    e /= size;
    float er = length(e * float2(0.86, 1.15));
    if (er < 4.2) {
      // it lies deep between heavy lids; round them the skin is folded, more of it above
      float folds = exp(-pow((er - 1.75) / 0.20, 2.0)) + 0.7 * exp(-pow((er - 2.55) / 0.22, 2.0)) + 0.4 * exp(-pow((er - 3.4) / 0.25, 2.0)) * sstep(0.4, -0.6, e.y);
      ao *= (1.0 - 0.42 * folds) * mix(0.35, 1.0, sstep(0.8, 1.6, er));
      alb = mix(alb, dark * 0.8, sstep(4.2, 2.0, er));
      float gape = W.eye.x * 0.62 * sqrt(saturate(1.0 - e.x * e.x / 1.25));
      float open = sstep(gape, gape - 0.16, abs(e.y + 0.10)) * step(abs(e.x), 1.1);
      float2 ir = e - float2(-W.eye.y, W.eye.z) * 0.34;
      // nearly all of it dark brown, the pupil hardly to be told from it, and wet
      float3 ball = mix(float3(0.007, 0.005, 0.005), float3(0.050, 0.026, 0.014), sstep(0.22, 0.62, length(ir)));
      ball *= sstep(gape + 0.05, gape - 0.45, abs(e.y + 0.10)) * 0.7 + 0.3;
      ball += (Y.sunCol.rgb * 0.45 + S.up.rgb * 0.5) * sstep(0.26, 0.04, length(ir - float2(0.20, 0.30)));
      alb = mix(alb, ball, open);
      ao = mix(ao, 1.0, open); wet *= 1.0 - 0.7 * open;
    }
  } else if (part <= 2) {
    // the fins: white underneath and along the edge, at the shoulder like the flank they grow from
    wet *= 0.6 * sstep(0.14, 0.50, in.at.x);
    float under = in.at.y > 0.5 ? 1.0 : 0.0;
    white = saturate(under * 0.5 * sstep(0.28, 0.46, m1 * 0.5 + m2 * 0.5) + 0.5 * sstep(0.45, 0.7, m1 + 0.2 * m2)) * sstep(0.06, 0.30, in.at.x);
    alb = mix(mix(dark, pale, 0.30), mix(alb, pale, white), sstep(0.10, 0.50, in.at.x));
    alb = mix(alb, float3(0.42, 0.42, 0.37), 0.7 * sstep(0.62, 0.74, m3) * sstep(0.6, 1.0, cos(in.at.y * 6.2831853)) * sstep(0.1, 0.3, in.at.x));
  } else {
    alb = mix(alb, pale, (in.at.y > 0.5 ? 0.55 : 0.0) * sstep(0.35, 0.7, m1));
  }
  // skin: slightly uneven, wet from the cloud
  N = normalize(N + (float3(m2, m1, m3) - 0.5) * 0.16);
  float sh = in.lit.x, ndl = dot(N, L), nv = saturate(dot(N, V));
  // the sky above it, green land and water below
  float3 sun = Y.sunCol.rgb, sky = S.up.rgb * 1.15 + max(S.east.rgb * N.x + S.south.rgb * N.z, 0.0), bounce = sun * sh * float3(0.055, 0.080, 0.040) * (0.4 + Y.sun.y) + sky * float3(0.28, 0.36, 0.30);
  float3 c = alb * (sun * saturate(ndl * 0.9 + 0.1) * sh * 1.15 + sky * saturate(0.5 + 0.5 * N.y) + bounce * saturate(0.5 - 0.5 * N.y)) * ao;
  float3 H = normalize(L + V), R = reflect(-V, N);
  float fr = 0.03 + 0.97 * pow(1.0 - nv, 5.0);
  c += sun * sh * wet * (0.30 * pow(saturate(dot(N, H)), 26.0) + 1.2 * pow(saturate(dot(N, H)), 160.0)) * 0.55 * ao;
  c += mix(bounce, clouds_dome(float3(R.x, max(R.y, 0.02), R.z), U, A, SV), sstep(-0.1, 0.25, R.y)) * fr * wet * 0.65 * ao;
  // light from behind wraps round the edge
  c += sun * max(sh, 0.45) * pow(1.0 - nv, 2.6) * saturate(dot(-V, L) + 0.25) * saturate(0.35 + 0.65 * N.y) * 0.75;
  // at night its back carries the stars
  if (W.eye.w > 0.01 && part == 0) {
    float s = sin((in.at.y - 0.25) * 6.2831853);
    float back = sstep(-0.05, 0.45, s) * W.eye.w * sstep(0.12, 0.45, nv);      // (not where we look along the skin: there they would smear)
    float3 q = l * 150.0, ci = floor(q);
    float h = hash3i(int3(ci), 61u);
    if (h < 0.16) {
      float3 o = ci + 0.25 + 0.5 * float3(hash3i(int3(ci), 62u), hash3i(int3(ci), 63u), hash3i(int3(ci), 64u));
      float3 v = q - o;
      float px = length(fwidth(q));
      float r = max(0.075 + 0.10 * pow(h / 0.16, 6.0), px * 0.75);
      float mag = 0.25 + 1.9 * pow(hash3i(int3(ci), 65u), 5.0);
      c += mix(float3(0.65, 0.78, 1.0), float3(1.0, 0.86, 0.66), hash3i(int3(ci), 66u)) * mag * exp(-dot(v, v) / (r * r)) * back
         * (0.8 + 0.2 * sin(U.fwd.w * (0.5 + h * 6.0) + h * 400.0));
    }
    c += float3(0.030, 0.050, 0.095) * back * sstep(0.35, 0.8, m1) * 0.6;      // and a breath of the Milky Way
  }
  c = mix(c, in.air.rgb, in.air.a);
  return float4(c * U.eye.w, 1.0);
}

// thin mist that comes off the whale and stays hanging where it swam
struct ValleyWakeOut { float4 pos [[position]]; float2 q; float3 col; float2 own [[flat]]; };
vertex ValleyWakeOut valley_wake_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], constant float4* P [[buffer(2)]], constant ValleyAir& S [[buffer(3)]]) {
  float4 at = P[iid * 2], more = P[iid * 2 + 1]; float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;     // at: where, how wide; more: along which way, how thick
  float3 to = normalize(V.eye.xyz - at.xyz), side = normalize(more.xyz - to * dot(more.xyz, to)), up = cross(to, side), w = at.xyz + (side * k.x * 2.1 + up * k.y * 0.62) * at.w;
  float4 air = valley_air(w, V, S); ValleyWakeOut o; o.pos = V.viewProj * float4(w, 1.0); o.q = k; o.own = float2(float(iid) * 0.37, more.w);
  o.col = mix(V.sunCol.rgb * 0.16 + S.up.rgb * 0.62, air.rgb, air.a); return o;
}
fragment float4 valley_wake_fs(ValleyWakeOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], texture2d<float> noise [[texture(5)]]) {
  float r = length(in.q), n = noise.sample(valleyN, in.q * float2(0.16, 0.05) + in.own.x + float2(V.eye.w * 0.002, 0.0)).b, m = noise.sample(valleyN, in.q * float2(0.34, 0.12) + in.own.x * 3.0 - float2(V.eye.w * 0.003, 0.0)).g;
  float a = sstep(1.0, 0.1, r + 0.55 * (n - 0.4)) * sstep(0.30, 0.75, 0.6 * n + 0.4 * m) * in.own.y;
  return float4(in.col * U.eye.w * a, a);
}

// ------------------------------------------------------------------ other balloons, far below or beside us
struct ValleyBalloonOut { float4 pos [[position]]; float3 wpos; float3 n; float3 lp; float3 ln; float mat [[flat]]; float up; float4 air; };
vertex ValleyBalloonOut valley_balloon_vs(const device MVert* M [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant CloudsObjU& O [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]]) {
  CloudsOut b = clouds_place(M[vid], C, O); ValleyBalloonOut o; o.pos = b.pos; o.wpos = b.wpos; o.n = b.n; o.lp = b.lp; o.ln = b.ln; o.mat = b.mat; o.up = b.up; o.air = valley_air(b.wpos, V, S); return o;
}
fragment float4 valley_balloon_fs(ValleyBalloonOut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]], constant CloudsU& U [[buffer(2)]], constant CloudsObjU& O [[buffer(5)]], constant Rig& R [[buffer(6)]]) {
  CloudsOut b; b.pos = in.pos; b.wpos = in.wpos; b.n = in.n; b.lp = in.lp; b.ln = in.ln; b.mat = in.mat; b.up = in.up;
  return float4(mix(clouds_balloon(b, front, C, O, R).rgb, in.air.rgb, in.air.a) * U.eye.w, 1.0);
}

// ------------------------------------------------------------------ a sailing boat on the lake, with its mirror
struct ValleyBoatOut { float4 pos [[position]]; float2 q; float3 light; float4 air; float mirror [[flat]]; };
vertex ValleyBoatOut valley_boat_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], constant float4* P [[buffer(2)]], constant ValleyAir& S [[buffer(3)]],
                                    texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]]) {
  float4 b = P[iid / 2]; bool under = iid % 2 == 0; float2 k = float2(float(vid & 1), float(vid >> 1)); float3 at = float3(b.x, VALLEY_BASE - 3.0, b.y), to = normalize(V.eye.xyz - at);
  float3 side = normalize(float3(to.z, 0.0, -to.x)); float2 q = float2(k.x * 2.0 - 1.0, k.y); const float size = 21.0;
  float3 w = at + side * q.x * size * 0.62 * b.z + float3(0.0, q.y * size * (under ? -1.0 : 1.0), 0.0) + to * (under ? 14.0 : 20.0);
  ValleyBoatOut o; o.pos = V.viewProj * float4(w, 1.0); o.q = q; o.mirror = under ? 1.0 : 0.0; o.air = valley_air(at, V, S);
  float lit = valley_sunAt(valley_uv(at.xz), at, V, was, now, noise); o.light = V.sunCol.rgb * lit * (0.30 + 0.35 * saturate(dot(V.sun.xz, to.xz))) + S.up.rgb * 0.75; return o;
}
fragment float4 valley_boat_fs(ValleyBoatOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]]) {
  float2 q = in.q; float px = max(fwidth(q.x), 1e-4); if (in.mirror > 0.5) q.x += 0.05 * sin(q.y * 38.0 + V.eye.w * 1.6) * q.y;
  // the hull, a bow at each end; a tall sail and a small one before it
  float hull = sstep(px, -px, abs(q.x) - (0.56 + 1.3 * q.y)) * sstep(0.135 + 0.03 * q.x * q.x * 4.0 + px, 0.135 + 0.03 * q.x * q.x * 4.0 - px, q.y);
  float s = (q.y - 0.16) / 0.80, main_ = sstep(-px, px, q.x + 0.06) * sstep(px, -px, q.x + 0.06 - 0.55 * pow(saturate(1.0 - s), 0.8)) * step(0.0, s) * step(s, 1.0), jib = sstep(px, -px, q.x + 0.10) * sstep(-px, px, q.x + 0.10 + 0.36 * saturate(0.80 - s)) * step(0.02, s) * step(s, 0.8);
  float a = max(hull, max(main_, jib)); if (a < 0.01) discard_fragment();
  float3 c = mix(float3(0.62, 0.50, 0.36), float3(0.085, 0.045, 0.028), hull) * in.light; a *= in.mirror > 0.5 ? 0.38 * (1.0 - 0.5 * q.y) : 1.0;
  return float4(mix(c, in.air.rgb, in.air.a) * U.eye.w * a, a);
}

// ------------------------------------------------------------------ weather
// curtains of rain hanging into the valley from the grey above, one behind the other
struct ValleyRainOut { float4 pos [[position]]; float2 q; float4 col [[flat]]; float own [[flat]]; };
vertex ValleyRainOut valley_rain_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], constant ValleyAir& S [[buffer(3)]]) {
  float own = hash2i(int2(int(iid), 71)), far = mix(8200.0, 2300.0, float(iid) / 4.0), b = (fract(own * 3.0 + V.eye.w * mix(0.0011, 0.0026, own)) - 0.5) * 2.4, wide = far * mix(0.22, 0.42, own); float2 k = float2(float(vid & 1), float(vid >> 1));
  float3 out = float3(sin(b), 0.0, -cos(b)), side = float3(cos(b), 0.0, sin(b)), w = float3(0.0, mix(VALLEY_BASE - 40.0, 1500.0 + far * 0.24, k.y), 0.0) + out * far + side * ((k.x * 2.0 - 1.0) * wide + (k.y - 0.5) * far * 0.05) + float3(V.eye.x, 0.0, V.eye.z);
  ValleyRainOut o; o.pos = V.viewProj * float4(w, 1.0); o.q = float2(k.x * 2.0 - 1.0, k.y); o.own = own; float4 air = valley_air(w, V, S); o.col = float4(mix(S.up.rgb * 0.42, air.rgb, 0.4), V.weather.x * mix(0.34, 0.22, float(iid) / 4.0)); return o;
}
fragment float4 valley_rain_fs(ValleyRainOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], texture2d<float> noise [[texture(5)]]) {
  float t = V.eye.w, x = in.q.x + 0.10 * in.q.y; float n = noise.sample(valleyN, float2(x * 0.32 + in.own * 5.0, in.q.y * 0.10 + t * 0.004)).b, s = noise.sample(valleyN, float2(x * 2.4 + in.own * 9.0, in.q.y * 0.16 + t * 0.035)).g;
  float a = sstep(1.0, 0.25, abs(in.q.x) + 0.5 * (n - 0.5)) * (0.50 + 0.55 * n + 0.45 * (s - 0.5)) * sstep(0.0, 0.10, in.q.y) * sstep(1.0, 0.7, in.q.y) * in.col.a;
  return float4(in.col.rgb * U.eye.w * a, a);
}
// the rainbow: opposite the sun, where the shower still falls
fragment float4 valley_bow_fs(FSOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], texture2d<float> noise [[texture(5)]]) {
  float3 d = clouds_ray(in.ndc, U); float a = acos(clamp(-dot(d, V.sun.xyz), -1.0, 1.0)) * 57.29578;       // degrees from the point opposite the sun
  if (a < 39.0 || a > 55.0) return float4(0.0);
  float3 k = exp(-pow((a - float3(42.3, 41.6, 40.8)) / 0.55, 2.0)) + 0.22 * exp(-pow((a - float3(50.6, 51.6, 52.9)) / 0.9, 2.0));
  float where = sstep(0.20, 0.62, noise.sample(valleyN, d.xz * 0.35 + V.eye.w * 0.0004).r);
  return float4(k * dot(V.sunCol.rgb, float3(0.3, 0.6, 0.1)) * 0.052 * V.day.z * where * sstep(-0.42, -0.10, d.y) * U.eye.w, 1.0);
}
// drops and flakes close to the balloon; in the balloon's own measure
struct ValleyDropOut { float4 pos [[position]]; float2 q; float a [[flat]]; float3 col [[flat]]; };
vertex ValleyDropOut valley_drop_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant ValleyU& V [[buffer(2)]], constant ValleyAir& S [[buffer(3)]]) {
  float h1 = hash2i(int2(int(iid), 81)), h2 = hash2i(int2(int(iid), 82)), h3 = hash2i(int2(int(iid), 83)), h4 = hash2i(int2(int(iid), 84)), t = V.eye.w; bool snow = V.weather.y > 0.5;
  float fall = snow ? mix(0.50, 0.95, h4) : mix(9.0, 12.0, h4), z = -mix(1.8, 15.0, h3), high = 1.1 * -z + 1.0; float2 wide = float2(-z * 0.95 + 0.5, high);
  float3 c = float3((h1 * 2.0 - 1.0) * wide.x, (fract(h2 - t * fall / (2.0 * high)) * 2.0 - 1.0) * high, z);
  float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0; float px = -z * 0.00072;
  if (snow) { c.x += 0.28 * sin(t * 0.6 * (0.6 + h4) + h1 * 40.0) + 0.10 * sin(t * 1.7 + h2 * 30.0); float r = max(min(0.009 + 0.007 * h4, -z * mix(0.0011, 0.0021, h4)), 1.1 * px);      // (small ones only: the next to us would be as big as lanterns)
    c.xy += k * r; }
  else { float r = max(0.0035, 0.8 * px), l = 0.26 + 0.12 * h4; c.xy += float2(k.x * r + 0.05 * k.y * l, k.y * l); }
  ValleyDropOut o; o.pos = C.viewProj * float4(C.camPos.xyz + c, 1.0); o.q = k; o.col = S.up.rgb * (snow ? 1.25 : 0.9) + V.sunCol.rgb * 0.05;
  o.a = snow ? 0.75 * V.weather.y : 0.16 * V.weather.x * step(h4, V.weather.x); return o;
}
fragment float4 valley_drop_fs(ValleyDropOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]]) {
  float a = in.a * (V.weather.y > 0.5 ? sstep(1.0, 0.25, length(in.q)) : sstep(1.0, 0.2, abs(in.q.x)) * sstep(1.0, 0.3, abs(in.q.y)));
  return float4(in.col * U.eye.w * a, a);
}
