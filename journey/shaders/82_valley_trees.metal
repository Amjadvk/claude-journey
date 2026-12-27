// The trees of the valley: real crowns as far as they can be told apart, then the canopy painted on the land (81_valley) goes on.
//   valley_plant_cs    where trees stand and of what kind (once): woods, rows along river and lanes, single ones on the pastures
//   valley_rank_cs     each frame: those in view, with their light and their air worked out once for the whole tree
//   valley_tree_*      the crowns; only the half that faces us is ever built
//   valley_cast_*      the shadow a tree in the open lays on the grass

struct ValleyTree { float4 at; float4 look; };                     // at: foot, height (m); look: shape, a number of its own, how light its wood is, how open it stands 0…1
struct ValleyCrown { float4 at, way, leaf, air; };                 // way: xz toward us, sun, how open; leaf: colour, shape
struct ValleyCast { float4 at; float4 way; };                      // at: middle of the crown over the ground, how wide; way: which way and how far (m), how dark
struct ValleyDraw { atomic_uint count; };
struct ValleyCall { uint indices; atomic_uint instances; uint first; int base; uint start; };

constant float VALLEY_TREES_NEAR = 1750.0, VALLEY_TREES_MID = 3000.0, VALLEY_TREES_FAR = 4700.0;       // (mirrored in ValleyTrees.swift)
constant float VALLEY_TREES_CELL = 9.4;
struct ValleyWay { float4 at[8]; };                                // where the flight leads, at an eighth of it, a quarter … its end

// is p hidden behind the land, or too far off for a tree, all along the flight?
inline bool valley_hidden(float3 p, constant ValleyWay& W, texture2d<float> H) {
  const float3 from[5] = { float3(0.0, 1262.0, 0.0), float3(190.0, 1245.0, 60.0), float3(-190.0, 1245.0, 60.0), float3(130.0, 1245.0, -130.0), float3(-130.0, 1245.0, -130.0) };
  float2 size = float2(H.get_width(), H.get_height());
  for (int k = 0; k < 21; ++k) {
    float3 eye = k < 5 ? from[k] : W.at[(k - 5) / 2].xyz + float3((k & 1) ? 110.0 : -110.0, 0.0, 0.0);
    bool seen = true; float3 v = p - eye; float s = 1.0, step = 18.0 / length(v);
    if (length(v.xz) > VALLEY_TREES_FAR || (k > 4 && abs(atan2(v.x, -v.z)) > 1.0)) continue;
    for (int i = 0; i < 34 && seen; ++i) {
      s -= step; step *= 1.16; if (s < 0.05) break;
      float3 q = eye + v * s; if (length(q.xz) < VALLEY_R0) break;
      seen = H.read(uint2(clamp(valley_uv(q.xz), 0.0, 0.9999) * size)).x < q.y + 4.0;
    }
    if (seen) return false;
  }
  return true;
}

kernel void valley_plant_cs(texture2d<float> H [[texture(0)]], texture2d<float> cover [[texture(1)]], texture2d<float> facing [[texture(2)]], texture2d<float> noise [[texture(3)]],
                            device ValleyTree* trees [[buffer(0)]], constant ValleyWay& way [[buffer(1)]], device ValleyDraw* n [[buffer(3)]],
                            constant uint4& room [[buffer(4)]], constant ValleyTown& town [[buffer(5)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  int2 c = int2(at + from.xy) - int2(560, 1060);
  float h1 = hash2i(c + 9000), h2 = hash2i(c + 19000), h3 = hash2i(c + 29000), h4 = hash2i(c * 3 + 39000), h5 = hash2i(c * 5 + 49000);
  float2 p = (float2(c) + 0.5 + 0.44 * (float2(h1, h2) * 2.0 - 1.0)) * VALLEY_TREES_CELL; float r = length(p);
  if (r < VALLEY_R0 * 1.02 || length(p + float2(0.0, clamp(-p.y, 0.0, VALLEY_WAY))) > VALLEY_TREES_FAR + 700.0 || abs(atan2(p.x, -p.y)) > 1.93) return;
  float2 uv = valley_uv(p); float4 a = cover.sample(valleyS, uv, level(0.0)), f = facing.sample(valleyS, uv, level(0.0));
  float ny = sqrt(saturate(1.0 - dot(f.xy * 2.0 - 1.0, f.xy * 2.0 - 1.0))), steep = 1.0 - ny;
  float ground = valley_drawn(p, H), high = ground - VALLEY_BASE, water = (a.w - 0.5) * 80.0, stand = noise.sample(valleyN, p / 5200.0, level(0.0)).r;
  float kind = -1.0, tall = 0.0, open = 0.0; bool firs = noise.sample(valleyN, p / 3700.0 + 0.4, level(0.0)).g + 0.22 * sstep(300.0, 1100.0, high) > 0.62;
  float woods = f.w + 0.42 * (h3 - 0.48);
  if (woods > 0.5) {
    // the edge of a wood is lower, with bushes; inside now and then one stands over the others
    float edge = sstep(0.85, 0.5, f.w); open = 0.45 * edge;
    if (h4 < 0.10) return;                                         // (a gap)
    if (firs && h5 < 0.86) { kind = 4.0 + floor(h1 * 1.999); tall = mix(15.0, 27.0, h2 * h2 * 0.6 + 0.4 * h4); }
    else if (h5 > 0.955) { kind = 6.0; tall = mix(20.0, 27.0, h2); open = 0.5; }
    else { kind = floor(h1 * 3.999); tall = mix(11.0, 18.5, 0.6 * h2 + 0.4 * h4) * mix(1.0, 0.72, edge); }
  } else if (a.x > 0.45 || water > -5.0) return;
  else {
    float farm = valley_farmed(p, high, steep, water, f.w), grove = noise.sample(valleyN, p / 1300.0, level(0.0)).b;
    // clumps: now and then a small wood of its own, and wide stretches without one
    float2 q = p / 170.0; int2 k0 = int2(floor(q)); float clump = 0.0;
    for (int j = -1; j <= 1; ++j) for (int i = -1; i <= 1; ++i) {
      int2 k = k0 + int2(i, j); if (hash2i(k + 5100) > 0.30) continue;
      float2 o = (q - (float2(k) + 0.5 + 0.8 * (float2(hash2i(k + 5200), hash2i(k + 5300)) - 0.5))) * 170.0; float turn = 6.28 * hash2i(k + 5400);
      o = float2(o.x * cos(turn) + o.y * sin(turn), 1.8 * (o.y * cos(turn) - o.x * sin(turn)));
      clump = max(clump, sstep(1.0, 0.75, length(o) / mix(16.0, 46.0, hash2i(k + 5500))));
    }
    open = clump > 0.5 ? 0.7 : 1.0;
    bool few = h5 < 0.35;
    if (water > -26.0) { if (h3 < 0.03 + 0.85 * sstep(0.48, 0.58, noise.sample(valleyN, p / 700.0, level(0.0)).g)) { kind = few ? 5.0 : floor(h1 * 3.999); tall = mix(7.0, 14.0, h4); } }
    else if (farm > 0.5) {
      ValleyField q = valley_field(p, high, steep);
      float rows = vnoise(p / 210.0 + 60.0), hedge = vnoise(p / 75.0 + 21.0);
      if (q.lane > 3.6 && q.lane < 9.5) { if (h3 < 0.80 * sstep(0.52, 0.60, rows)) { kind = few ? 7.0 : floor(h1 * 3.999); tall = few ? mix(3.0, 5.0, h4) : mix(7.0, 13.0, h4); } }
      else if (q.lane < 3.7) kind = -1.0;
      else if (clump > 0.5 && h3 < 0.75) { kind = few ? 7.0 : floor(h1 * 3.999); tall = few ? mix(3.0, 5.0, h4) : mix(8.0, 14.0, h4); }
      else if (hedge > 0.61 && q.edge < 5.0 && h3 < 0.55) { kind = h5 < 0.75 ? 7.0 : floor(h1 * 3.999); tall = h5 < 0.75 ? mix(2.6, 4.6, h4) : mix(6.0, 10.0, h4); }
    } else if (a.y > 0.4) { if (h3 < 0.02 + 0.30 * clump) { kind = h5 < 0.6 ? 6.0 : 5.0; tall = mix(10.0, 17.0, h4); } }          // shade trees in the tea
    else if (steep < 0.45) {
      float many = 0.004 + 0.20 * sstep(0.58, 0.74, grove) + 0.40 * sstep(0.22, 0.48, f.w) + 0.70 * clump;
      if (h3 < many) { bool low = h5 < 0.45; kind = low ? 7.0 : firs && h5 < 0.8 ? 5.0 : floor(h1 * 3.999); tall = low ? mix(2.6, 5.0, h4) : mix(7.0, 15.0, h4); }
    }
  }
  // in the village: a tree here and there between the houses, none in the streets
  ValleyNear v = valley_town(p, town);
  if (v.home < 45.0 || v.way < 12.0) {
    if (v.way < 7.0 || v.home < 5.5) return;
    if (v.home < 30.0) { kind = h3 < 0.42 ? floor(h1 * 3.999) : h3 < 0.56 ? 7.0 : h3 < 0.62 ? 5.0 : -1.0; tall = kind > 6.5 ? 3.5 : mix(6.0, 11.0, h4); open = 1.0; }
  }
  if (kind < 0.0 || steep > 0.62) return;
  if (valley_hidden(float3(p.x, ground + tall, p.y), way, H)) return;
  ValleyTree t; t.at = float4(p.x, ground - 0.5, p.y, tall); t.look = float4(kind, fract(h2 * 7.0 + h4), sstep(0.30, 0.70, stand) * (kind > 3.5 && kind < 5.5 ? 0.35 : 1.0), open);
  uint i = atomic_fetch_add_explicit(&n[0].count, 1u, memory_order_relaxed);
  if (i < room.x) trees[i] = t;
}

struct ValleyRank { float4 planes[4]; uint4 room, first; };        // room: for how many of each fineness in view, and for shadows; first: where each begins
kernel void valley_blank_cs(const device uint* from [[buffer(0)]], device uint* to [[buffer(1)]], uint i [[thread_position_in_grid]]) { to[i] = from[i]; }
kernel void valley_rank_cs(const device ValleyTree* T [[buffer(0)]], device ValleyCrown* O [[buffer(1)]], device ValleyCall* calls [[buffer(2)]], constant ValleyU& V [[buffer(3)]],
                           constant ValleyAir& S [[buffer(4)]], constant ValleyRank& R [[buffer(5)]], device ValleyCast* casts [[buffer(6)]],
                           const device uint* many [[buffer(8)]],
                           texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> noise [[texture(2)]], uint i [[thread_position_in_grid]]) {
  if (i >= many[0]) return;
  ValleyTree t = T[i]; float off = length(V.eye.xz - t.at.xz); if (off > VALLEY_TREES_FAR) return;
  // toward the end of their range they stand lower and lower in the painted canopy, and grow out of it as we come nearer; the shape
  // gets finer on the way, for one tree a little sooner than for the next
  t.at.w *= 1.0 - 0.55 * sstep(VALLEY_TREES_FAR - 700.0, VALLEY_TREES_FAR, off);
  float own = off * (0.90 + 0.10 * fract(t.look.y * 7.3)); int ring = own < VALLEY_TREES_NEAR ? 0 : own < VALLEY_TREES_MID ? 1 : 2;
  float4 q = float4(t.at.xyz + float3(0.0, t.at.w * 0.5, 0.0), 1.0);
  for (int k = 0; k < 4; ++k) if (dot(R.planes[k], q) < -t.at.w) return;
  uint at = atomic_fetch_add_explicit(&calls[ring].instances, 1u, memory_order_relaxed);
  if (at >= R.room[ring]) return;
  float2 to = normalize(V.eye.xz - t.at.xz);
  ValleyCrown c;
  c.at = t.at;
  float lit = valley_sunAt(valley_uv(t.at.xz), q.xyz, V, was, now, noise);
  c.way = float4(to, lit, t.look.w);
  float sunny = dot(V.sunCol.rgb, float3(0.3, 0.6, 0.1)) * max(V.sun.y, 0.05); sunny /= sunny + dot(S.up.rgb, float3(0.3, 0.6, 0.1));
  float3 leaf = valley_leaf(t.look.y, t.look.z, V); bool fir = t.look.x > 3.5 && t.look.x < 5.5;
  if (fir) leaf = mix(float3(0.018, 0.043, 0.022), float3(0.032, 0.060, 0.024), t.look.y);
  c.leaf = float4(valley_dim(leaf, V), t.look.x);
  c.air = valley_air(q.xyz, V, S);
  O[R.first[ring] + at] = c;
  // the shadow it lays on open ground
  if (t.look.w > 0.6 && ring < 2 && lit > 0.04 && V.sun.y > 0.03 && t.at.w > 4.0) {
    uint j = atomic_fetch_add_explicit(&calls[3].instances, 1u, memory_order_relaxed);
    if (j < R.room.w) {
      ValleyCast s; float up = t.at.w * 0.55; float2 away = -V.sun.xz / max(V.sun.y, 0.12) * up;
      s.at = float4(t.at.x, t.at.y + 0.5, t.at.z, t.at.w * (fir ? 0.20 : 0.42)); s.way = float4(away, lit * sunny * (1.0 - c.air.a), 0.0);
      casts[j] = s;
    }
  }
}

// ------------------------------------------------------------------ the crowns
struct ValleyShape { float4 p, n; };                               // p: in shares of its height, w how open to the sky; n: outward, w 1 the trunk
struct ValleyTreeOut { float4 pos [[position]]; float3 n; float2 uv; float4 leaf; float4 air; float4 light; };       // leaf.w: snow; light: sun, sky, how high in the crown, trunk
vertex ValleyTreeOut valley_tree_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device ValleyShape* M [[buffer(0)]], constant ValleyU& V [[buffer(1)]], const device ValleyCrown* T [[buffer(2)]],
                                    constant uint2& per [[buffer(3)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  ValleyCrown t = T[iid]; ValleyShape s = M[per.y + uint(t.leaf.w) * per.x + vid];
  float2 f = t.way.xy, side = float2(f.y, -f.x);                   // f toward us
  float id = fract(t.at.x * 0.137 + t.at.z * 0.071), flip = id > 0.5 ? 1.0 : -1.0;
  float3 l = float3(s.p.x * flip, s.p.y, s.p.z), n = float3(s.n.x * flip, s.n.y, s.n.z);
  float broad = 0.88 + 0.30 * fract(id * 17.0);
  float3 w = t.at.xyz + float3(side.x * l.x + f.x * l.z, 0.0, side.y * l.x + f.y * l.z) * (t.at.w * broad); w.y += l.y * t.at.w;
  // the wind goes through the tops, and so does a gust from the pointer
  float sway = l.y * l.y * t.at.w; float2 push = float2(0.018 * sin(V.eye.w * 0.9 + t.at.x * 0.021 + t.at.z * 0.013), 0.010 * sin(V.eye.w * 0.7 + t.at.x * 0.017)) * (0.4 + V.weather.w);
  float4 c = V.viewProj * float4(w, 1.0); float pale = 0.0;
  if (D.info.z > 0.5) { float2 g = stir_wind(desk_uv(c.xy / c.w, D), flow); float q = length(g); g /= 1.0 + q; push += float2(0.7 * g.x, 0.0) + 0.16 * q / (1.0 + q) * float2(sin(V.eye.w * 5.0 + id * 40.0), 0.0); pale = sstep(0.01, 0.22, q); }
  w.xz += side * push.x * sway + f * push.y * sway; w.y -= abs(push.x) * sway * 0.3;
  ValleyTreeOut o;
  o.pos = V.viewProj * float4(w, 1.0);
  o.n = float3(side.x * n.x + f.x * n.z, n.y, side.y * n.x + f.y * n.z);
  o.uv = float2(l.x, l.y) * t.at.w / 9.0 + float2(id * 13.0, id * 29.0);
  o.leaf = float4(mix(t.leaf.rgb, dot(t.leaf.rgb, float3(0.5)) * float3(1.35, 1.70, 1.35), pale * (0.26 + 0.30 * sin(V.eye.w * 3.0 - t.at.x * 0.03 + id * 6.0))), valley_winter(t.at.y - VALLEY_BASE, V));
  o.air = t.air;
  float up = sstep(0.18, 0.78, l.y);
  o.light = float4(t.way.z * mix(0.10 + 0.90 * up, 0.70 + 0.30 * up, t.way.w), s.p.w * mix(0.22 + 0.78 * up, 0.60 + 0.40 * up, t.way.w), l.y, s.n.w);
  return o;
}
fragment float4 valley_tree_fs(ValleyTreeOut in [[stage_in]], constant CloudsU& U [[buffer(2)]], constant ValleyU& V [[buffer(3)]], constant ValleyAir& S [[buffer(4)]],
                               texture2d_array<float> tiles [[texture(6)]]) {
  float4 l = tiles.sample(valleyT, in.uv, 3); float2 k = l.xy * 2.0 - 1.0;
  float3 N = normalize(normalize(in.n) + float3(k.x * 0.8, -k.y * 0.8, k.x * 0.4));
  float3 alb = in.leaf.rgb * (0.50 + 0.95 * l.z) * (0.84 + 0.32 * l.w);
  if (in.leaf.w > 0.01) alb = valley_dusted(alb, in.leaf.w, sstep(-0.30, 1.0, normalize(in.n).y + 0.45 * (l.z - 0.4)));
  if (in.light.w > 0.5) alb = float3(0.075, 0.062, 0.048);
  float3 L = V.sun.xyz; float ndl = dot(N, L);
  float3 sky = max(S.up.rgb + S.east.rgb * N.x + S.south.rgb * N.z, 0.0);
  // light also comes through the leaves when the sun stands behind them
  float through = saturate(-ndl * 0.6 + 0.15) * 0.45 * (1.0 - in.light.w);
  float3 c = alb * (V.sunCol.rgb * in.light.x * ((saturate(ndl * 0.85 + 0.15) + through * float3(1.05, 1.1, 0.5)) * (0.95 + 1.1 * V.sunCol.w)) + sky * in.light.y * (0.60 + 0.40 * N.y) * (0.55 + 0.6 * l.z) + V.sunCol.rgb * (0.045 + 1.4 * valley_back(N, V)) * in.light.y * (1.0 - 0.85 * V.sun.w));
  return float4(mix(c, in.air.rgb, in.air.a) * U.eye.w, 1.0);
}

// ------------------------------------------------------------------ their shadows
struct ValleyCastOut { float4 pos [[position]]; float2 q; float dark [[flat]]; };
vertex ValleyCastOut valley_cast_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant ValleyU& V [[buffer(1)]], const device ValleyCast* T [[buffer(2)]], texture2d<float> H [[texture(0)]]) {
  ValleyCast s = T[iid]; float2 k = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  float far = length(s.way.xy); float2 a = s.way.xy / max(far, 1e-3), b = float2(-a.y, a.x);
  // from under the tree to beyond the top of its shadow
  float half_ = far * 0.62 + s.at.w; float2 p = s.at.xz + a * (far * 0.78 + k.x * half_) + b * (k.y * s.at.w * 1.15);
  float3 w = float3(p.x, valley_drawn(p, H) + 0.4, p.y);
  float3 to = V.eye.xyz - w; w += to * (5.0 / length(to));          // (a little nearer than the ground it lies on)
  ValleyCastOut o; o.pos = V.viewProj * float4(w, 1.0); o.q = k; o.dark = s.way.z; return o;
}
fragment float4 valley_cast_fs(ValleyCastOut in [[stage_in]]) {
  float r = length(in.q * float2(1.0, 1.0)); float k = sstep(1.0, 0.45, r) * in.dark;
  return float4(mix(float3(1.0), float3(0.36, 0.42, 0.55), k), 1.0);
}
