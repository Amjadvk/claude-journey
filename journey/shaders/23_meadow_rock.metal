// The boulder and the stones beside it. The mesh has the planes, ledges, cracks and moss cushions (MeadowRock.swift); grain,
// pits, lichen and the moss's own texture come from three tileable pictures painted once, laid on from three sides.
struct MeadowRockU {
  float4x4 model;
  float4 seat;      // where the mascot sits xyz, w how much of it is there (its shade on the stone)
  float4 info;      // x how fine the grain is (repeats a metre), y how mossy, z how light the stone, w the height of the ground it lies on
  float4 pose;      // xy which way it faces (cos, sin), z how far it has sat down, w how high the grass stands round the stone
  float4 feet[4];   // its legs: just above the sole xyz, w how thick
  float4 hips[4];   // and where they start
};
struct MeadowRockOut { float4 pos [[position]]; float3 wpos; float3 n; float3 lp; float2 mask; };   // mask: moss, open sky

vertex MeadowRockOut meadow_rock_vs(const device MeadowGroundV* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]],
                                    constant MeadowRockU& U [[buffer(2)]]) {
  MeadowRockOut o;
  float4 w = U.model * float4(V[vid].pos.xyz, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.n = (U.model * float4(V[vid].nrm.xyz, 0.0)).xyz;
  o.lp = V[vid].pos.xyz;
  o.mask = float2(V[vid].pos.w, V[vid].nrm.w);
  return o;
}

constexpr sampler meadowStoneS(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
struct MeadowGrain { float2 bump; float tone, pit; };
inline MeadowGrain meadow_grain(texture2d_array<float> T, float2 uv, uint layer) {
  float4 s = T.sample(meadowStoneS, uv, layer);
  MeadowGrain g;
  g.bump = s.xy * 2.0 - 1.0; g.tone = s.z; g.pit = s.w;
  return g;
}
fragment float4 meadow_rock_fs(MeadowRockOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant MeadowRockU& U [[buffer(2)]],
                               constant Rig& R [[buffer(3)]], constant MeadowS& S [[buffer(4)]], constant AtmosS& A [[buffer(10)]],
                               texture2d<float> HZ [[texture(9)]], texture2d_array<float> T [[texture(0)]]) {
  float3 Ng = normalize(in.n), P = in.lp * U.info.x;
  float3 V = normalize(C.camPos.xyz - in.wpos), L = C.sunDir.xyz;
  float3 k = pow(abs(Ng), 5.0);
  k /= k.x + k.y + k.z;
  float moss0 = in.mask.x * U.info.y, up = in.wpos.y - U.info.w;
  float3 Px = dfdx(P), Py = dfdy(P);                    // (the pictures are only read where they show)
  // stone
  float3 bump = float3(0.0); float tone = 0.0, pit = 0.0;
  if (k.x > 0.02) { MeadowGrain g = meadow_grain(T, P.zy, 0); bump += k.x * float3(0.0, g.bump.y, g.bump.x); tone += k.x * g.tone; pit += k.x * g.pit; }
  if (k.y > 0.02) { MeadowGrain g = meadow_grain(T, P.xz, 0); bump += k.y * float3(g.bump.x, 0.0, g.bump.y); tone += k.y * g.tone; pit += k.y * g.pit; }
  if (k.z > 0.02) { MeadowGrain g = meadow_grain(T, P.xy, 0); bump += k.z * float3(g.bump.x, g.bump.y, 0.0); tone += k.z * g.tone; pit += k.z * g.pit; }
  // (looked at closely it is made of crystals)
  float2 cq = (k.y > k.x && k.y > k.z ? P.xz : k.x > k.z ? P.zy : P.xy) * 2.9 + 0.37;
  float speck = T.sample(meadowStoneS, cq, 0).z - 0.5;
  tone = saturate(tone + speck * 0.55);
  float broad = vnoise(P.xz * 1.3 + P.y * 1.7) * 0.6 + vnoise(P.xy * 3.1 + 4.0) * 0.4;
  float3 alb = mix(float3(0.105, 0.098, 0.092), float3(0.255, 0.238, 0.212), saturate(tone * 0.75 + broad * 0.45 - 0.08)) * U.info.z;
  alb = mix(alb, alb * float3(1.18, 0.98, 0.78), sstep(0.52, 0.80, vnoise(P.xy * 2.1 + 11.0)) * 0.7);       // rusty stains
  // lichen: pale rosettes, most of them where the light comes from above
  // (each side's own rosettes thin out where the stone turns away from it, so that none is cut off at the turn)
  float4 li = float4(0.0);
  float grows = sstep(0.30, 0.62, vnoise(P.xz * 0.9 + P.y + 21.0)) * (1.0 - sstep(0.1, 0.4, moss0));
  for (int i = 0; i < 3; i++) {
    if (k[i] < 0.2 || grows <= 0.0) continue;
    float2 lq = (i == 0 ? P.zy : i == 1 ? P.xz : P.xy) * 0.62 + 0.3, gx = (i == 0 ? Px.zy : i == 1 ? Px.xz : Px.xy) * 0.62, gy = (i == 0 ? Py.zy : i == 1 ? Py.xz : Py.xy) * 0.62;
    float4 s = T.sample(meadowStoneS, lq, 2, gradient2d(gx, gy));
    s.a = sstep(0.0, 0.7, s.a - 1.0 + sstep(0.2, 0.75, k[i]) * (0.75 + 0.5 * pit));
    if (s.a > li.a) li = s;
  }
  float lich = li.a * grows;
  float3 lichC = li.b < 0.56 ? float3(0.34, 0.36, 0.29) : li.b < 0.84 ? float3(0.42, 0.42, 0.37) : float3(0.36, 0.30, 0.16);
  alb = mix(alb, lichC * (0.36 + 0.95 * li.r) * (0.78 + 0.35 * li.g), lich * 0.86);
  // Where the sun only grazes the stone its grain must not catch it: every pit would light up as a bright dash.
  float faces = dot(Ng, L);
  float graze = mix(0.34, 1.0, sstep(0.0, 0.60, faces));
  float3 N = normalize(Ng + bump * 1.35 * (1.0 - 0.4 * lich)), Ns = normalize(Ng + bump * graze * (1.0 - 0.4 * lich));     // Ns: for the sun
  // moss: grows over the grain, edge first in the pits
  MeadowGrain mg; mg.bump = 0.0; mg.tone = 0.5; mg.pit = 0.5;
  bool mossy = moss0 > 0.10 || (S.a.z > 0.0 && Ng.y > 0.2);
  if (mossy) { mg.tone = 0.0; mg.pit = 0.0; }
  float3 mbump = float3(0.0);
  for (int i = 0; i < 3; i++) {
    if (!mossy || k[i] < 0.03) continue;
    float2 q = (i == 0 ? P.zy : i == 1 ? P.xz : P.xy) * 1.15, gx = (i == 0 ? Px.zy : i == 1 ? Px.xz : Px.xy) * 1.15, gy = (i == 0 ? Py.zy : i == 1 ? Py.xz : Py.xy) * 1.15;
    float4 s = T.sample(meadowStoneS, q, 1, gradient2d(gx, gy));
    float2 b = s.xy * 2.0 - 1.0;
    mbump += k[i] * (i == 0 ? float3(0.0, b.y, b.x) : i == 1 ? float3(b.x, 0.0, b.y) : float3(b.x, b.y, 0.0));
    mg.tone += k[i] * s.z; mg.pit += k[i] * s.w;
  }
  float moss = sstep(0.39, 0.55, moss0 + (mg.pit - 0.5) * 0.50 + (0.5 - pit) * 0.22);
  float3 mossC = mix(float3(0.042, 0.070, 0.018), float3(0.130, 0.165, 0.046), mg.tone) * (0.75 + 0.5 * vnoise(P.xz * 5.0));
  mossC = mix(mossC, float3(0.155, 0.125, 0.050), S.a.y * 0.6 + S.c.x * 0.3);
  mossC = mix(mossC, dot(mossC, float3(0.3, 0.55, 0.15)) * float3(0.80, 1.05, 1.05), 0.5 * C.p3.y);
  N = normalize(mix(N, normalize(Ng + mbump * 0.45), moss));
  Ns = normalize(mix(Ns, N, moss));
  alb = mix(alb, mossC, moss);
  float wet = R.fog.w > 0.0 ? sstep(0.55, 0.95, S.a.w) : 0.0;
  alb *= 1.0 - 0.42 * wet * (1.0 - 0.6 * moss);
  float ao = in.mask.y * mix(1.0, 0.55 + 0.6 * pit, 0.8 * (1.0 - moss)) * mix(1.0, 0.70 + 0.42 * mg.pit, moss);
  float snow = S.a.z * sstep(0.45, 0.75, Ng.y + (mg.pit - 0.5) * 0.3);
  alb = mix(alb, float3(0.66, 0.70, 0.77), snow);
  N = normalize(mix(N, Ng, snow * 0.8)); Ns = normalize(mix(Ns, Ng, snow * 0.8));
  ao = mix(ao, in.mask.y, snow);

  // the shade of the grass round its foot, and of the one who sits on it
  ao *= mix(0.72, 1.0, sstep(0.0, 0.40, up));
  float3 q = in.wpos - U.seat.xyz;
  float2 b = float2(q.x * U.pose.x - q.z * U.pose.y, q.z * U.pose.x + q.x * U.pose.y);      // from the middle of its body, turned with it
  float low = U.pose.z, near = sstep(-0.24, -0.04, q.y);
  float under = exp(-(b.x * b.x / 0.085 + b.y * b.y / 0.045));
  // tight and dark where it touches: under the body as far as it is down, and under each foot
  float2 e = max(abs(b) - float2(0.20, 0.10), 0.0);
  float body = exp(-dot(e, e) / 0.0032) * mix(0.30, 0.80, low), feet = 0.0, round = 0.0, legs = 0.0;
  if (U.seat.w > 0.0 && dot(q, q) < 1.6) for (int i = 0; i < 4; i++) {
    float3 a = in.wpos - U.hips[i].xyz, ba = U.feet[i].xyz - U.hips[i].xyz;
    float bb = dot(ba, ba), d = max(length(a - ba * saturate(dot(a, ba) / bb)) - U.feet[i].w, 0.0);
    feet = max(feet, exp(-d / 0.0075)); round = max(round, exp(-d / 0.034));
    // the shadow of the leg: how close the ray to the light passes by it, softer the further it falls
    float t = dot(L, ba), l = dot(L, a), u = saturate((dot(ba, a) - t * l) / max(bb - t * t, 1e-6)), s = max(t * u - l, 0.0);
    u = saturate((dot(ba, a) + t * s) / bb);
    legs = max(legs, 1.0 - sstep(-1.0, 1.0, (length(a + L * s - ba * u) - U.feet[i].w) / (0.004 + 0.10 * s)));
  }
  ao *= 1.0 - U.seat.w * near * saturate(1.0 - (1.0 - under * 0.55) * (1.0 - body) * (1.0 - round * 0.62)) * 0.90;
  // its shadow, thrown by the sun or the moon
  float3 c = float3(0.0, 0.20, 0.0) - q;
  float along = dot(c, L);
  float2 off = float2(length((c - L * along).xz), (c - L * along).y);
  float cast = along > 0.0 ? sstep(0.36, 0.16, length(off / float2(1.0, 0.85))) * U.seat.w : 0.0;
  cast = max(cast, legs * U.seat.w * sstep(0.02, 0.10, L.y));

  float sun = meadow_cloudlight(in.wpos.xz, C) * (1.0 - 0.85 * cast);
  // moss is velvet: the light goes softly round it and into it
  float ndl = mix(saturate(dot(Ns, L)), saturate(dot(Ns, L) * 0.62 + 0.30), moss);
  float3 sky = mix(R.ambBot.rgb * float3(0.8, 1.1, 0.5) + R.ambTop.rgb * float3(0.24, 0.34, 0.16), R.ambTop.rgb, saturate(N.y * 0.5 + 0.55));
  float3 col = alb * (C.sunCol.rgb * sun * ndl * 0.95 * sstep(0.2, 0.7, ao) + sky * 1.35 * ao);
  float key = saturate(dot(N, R.keyDir.xyz) * 0.8 + 0.2);
  col += alb * R.keyCol.rgb * key * key * 0.42 * ao;
  float3 H = normalize(L + V);
  float gloss = mix(0.10, 0.9, wet) * (1.0 - moss * 0.8) * sstep(-0.05, 0.35, faces);
  col += C.sunCol.rgb * sun * pow(saturate(dot(Ns, H)), mix(10.0, 60.0, wet)) * gloss * 0.35 * ao;
  float nv = 1.0 - saturate(dot(Ng, V));
  col += R.rimCol.rgb * alb * nv * nv * nv * saturate(dot(Ng, L) + 0.5) * (0.6 + 1.1 * moss) * ao * sstep(0.6, 1.8, up / U.pose.w);      // (none down in the grass, where its tips would glint between the blades)
  if (S.lamp.w > 0.0) { float3 l = S.lamp.xyz - in.wpos; col += alb * meadow_lamp(in.wpos, S) * saturate(dot(N, normalize(l)) * 0.7 + 0.3) * 2.0; }
  col *= 1.0 - mix(0.80, 0.42, moss) * feet * U.seat.w;                 // (moss comes up round a foot: no dark line between them)
  // Down among the blades it is overgrown: what shows between them has their own shaded colour, and the stone comes up out of it softly
  // (higher up at its ends, where it runs out among them)
  float tall = U.pose.w * (1.0 + 0.55 * sstep(0.78, 1.00, length(in.lp.xz / float2(1.02, 0.84)))), grown = up / tall < 1.35 ? sstep(0.86, 0.48, up / tall + 0.30 * (vnoise(P.xz * 7.0 + P.y * 5.0) - 0.5) + 0.34 * (mg.pit - 0.5)) : 0.0;
  if (grown > 0.0) {
    float2 on = meadow_sunOn(-V, C), lie = meadow_lie(in.wpos.xz, C);
    float open = meadow_byRock(in.wpos.xz, C);
    MeadowTone G = meadow_tone(in.wpos.xz, 0.5, lie.x, S, C);
    float3 deep = meadow_between(G, on, C.sunCol.rgb * meadow_cloudlight(in.wpos.xz, C) * lie.y * mix(0.55, 1.0, open), R.ambTop.rgb * open * meadow_green(lie.y, C));
    deep = mix(deep, float3(0.60, 0.65, 0.73) * R.ambTop.rgb, S.a.z * 0.7);
    col = mix(col, deep, grown);
  }
  return float4(meadowFog(col, in.wpos, C, A, HZ), 1.0);
}

// ---- the three pictures: 0 stone, 1 moss (xy slope, z tone, w height), 2 lichen (r shade, g its own tone, b kind, a cover)
inline float meadow_pnoise(float2 p, int n, uint salt) {      // value noise that repeats after n
  float2 i = floor(p), f = p - i, u = f * f * (3.0 - 2.0 * f);
  int2 c = int2(i);
#define corner(o) hash3i(int3(((c + (o)) % n + n) % n, 0), salt)
  return mix(mix(corner(int2(0, 0)), corner(int2(1, 0)), u.x), mix(corner(int2(0, 1)), corner(int2(1, 1)), u.x), u.y);
#undef corner
}
inline float3 meadow_pcells(float2 p, int n, uint salt) {     // nearest, second nearest, the cell's own number
  float2 i = floor(p), f = p - i;
  float a = 9.0, b = 9.0, id = 0.0;
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    int2 q = ((int2(i) + int2(x, y)) % n + n) % n;
    float2 o = float2(x, y) + float2(hash3i(int3(q, 1), salt), hash3i(int3(q, 2), salt)) - f;
    float d = length(o);
    if (d < a) { b = a; a = d; id = hash3i(int3(q, 3), salt); } else if (d < b) b = d;
  }
  return float3(a, b, id);
}
inline float meadow_stoneHeight(float2 uv) {
  float h = 0.0, a = 0.34; int n = 6;
  for (uint i = 0; i < 7; i++) { h += a * (meadow_pnoise(uv * float(n), n, 100u + i) - 0.5); a *= 0.60; n *= 2; }
  float2 w = uv + 0.035 * float2(meadow_pnoise(uv * 9.0, 9, 120u), meadow_pnoise(uv * 9.0, 9, 121u));
  float3 c = meadow_pcells(w * 4.0, 4, 130u);
  h -= 0.16 * (1.0 - sstep(0.0, 0.045, c.y - c.x)) * sstep(0.35, 0.7, meadow_pnoise(uv * 5.0, 5, 131u));   // hairline cracks
  h += 0.10 * (c.z - 0.5);
  float3 g = meadow_pcells(uv * 46.0, 46, 140u);
  h -= 0.085 * (1.0 - sstep(0.02, 0.42, g.x)) * sstep(0.60, 0.90, g.z);                                   // pits, shallow bowls
  h += 0.03 * (1.0 - sstep(0.0, 0.46, g.x)) * step(g.z, 0.30);                                           // grit
  return h;
}
inline float meadow_mossHeight(float2 uv) {
  float2 w = uv + 0.012 * float2(meadow_pnoise(uv * 24.0, 24, 150u), meadow_pnoise(uv * 24.0, 24, 151u));
  float3 a = meadow_pcells(w * 13.0, 13, 152u), b = meadow_pcells(w * 44.0, 44, 153u), c = meadow_pcells(uv * 120.0, 120, 154u);
  return 0.50 * sqrt(saturate(1.0 - a.x * a.x * 1.4)) + 0.24 * saturate(1.0 - b.x * 1.1) + 0.14 * saturate(1.0 - c.x * 1.1) + 0.10 * a.z;
}
kernel void meadow_stone_bake(texture2d_array<float, access::write> T [[texture(0)]], constant uint3& from [[buffer(9)]], uint3 at [[thread_position_in_grid]]) {
  uint3 gid = at + from;                         // (painted a slice at a time)
  float n = float(T.get_width()), e = 1.0 / n;
  float2 uv = (float2(gid.xy) + 0.5) / n;
  if (gid.z == 0) {
    float h = meadow_stoneHeight(uv);
    float2 g = float2(h - meadow_stoneHeight(uv + float2(e, 0.0)), h - meadow_stoneHeight(uv + float2(0.0, e))) * n * 0.055;
    float crystal = meadow_pcells(uv * 90.0, 90, 160u).z;
    float tone = saturate(0.5 + h * 0.9 + 0.28 * (crystal - 0.5));
    T.write(float4(saturate(g * 0.5 + 0.5), tone, saturate(0.62 + h * 1.3)), gid.xy, gid.z);
  } else if (gid.z == 1) {
    float h = meadow_mossHeight(uv);
    float2 g = float2(h - meadow_mossHeight(uv + float2(e, 0.0)), h - meadow_mossHeight(uv + float2(0.0, e))) * n * 0.045;
    T.write(float4(saturate(g * 0.5 + 0.5), saturate(h * 1.15 - 0.12), saturate(h)), gid.xy, gid.z);
  } else {
    // rosettes of all sizes: a grey, crumbling middle, a paler thick rim, an edge of fine lobes that breaks up
    float cover = 0.0, shade = 0.5, kind = 0.0, tone = 0.5;
    float2 lobes = 0.016 * (float2(meadow_pnoise(uv * 26.0, 26, 170u), meadow_pnoise(uv * 26.0, 26, 171u)) - 0.5)
                 + 0.011 * (float2(meadow_pnoise(uv * 74.0, 74, 172u), meadow_pnoise(uv * 74.0, 74, 173u)) - 0.5);
    float crumb = meadow_pnoise(uv * 150.0, 150, 191u) * 0.6 + meadow_pnoise(uv * 310.0, 310, 192u) * 0.4;
    for (int layer = 0; layer < 3; layer++) {
      int m = layer == 0 ? 6 : layer == 1 ? 14 : 31;
      float3 c = meadow_pcells((uv + lobes) * float(m), m, 180u + uint(layer));
      if (c.z > 0.50) continue;
      float x = c.x / (0.16 + 0.60 * c.z);
      if (x < 1.0) {
        float rim = sstep(0.66, 0.90, x);
        cover = max(cover, sstep(1.0, 0.92, x) * sstep(0.02, 0.12, c.y - c.x) * sstep(0.24, 0.42, crumb + 0.22 * rim + 0.10));
        shade = 0.48 + 0.14 * rim + 0.08 * sstep(0.0, 0.5, x) + 0.55 * (crumb - 0.5);
        kind = fract(c.z * 7.3); tone = fract(c.z * 31.7);
      }
    }
    T.write(float4(saturate(shade), tone, kind, cover), gid.xy, gid.z);
  }
}
