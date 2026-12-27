// Real trees (Trees3D.swift): tapered bark tubes and leaf clumps on small cards, swaying in the wind, lit as one
// soft crown (leaves facing away from the light sit in the crown's own shade; looking toward a low sun the leaves
// glow through). Leaf shapes fade to soft blobs once a card is only a few pixels across, so nothing shimmers.
struct TreeVert { float4 pos; float4 nrm; float4 aux; };
struct TreeInst { float4 pos; float4 rot; };
struct TreeU { float4 sunDir, sunCol, ambTop, ambBot, haze, wind, season, bloom, grass; };

struct TreeOut {
  float4 pos [[position]];
  float3 wpos;
  float3 n;
  float4 aux;
  float kind;
  float fade;
};

vertex TreeOut tree_vs(const device TreeVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]],
                       constant TreeInst& I [[buffer(2)]], constant TreeU& U [[buffer(3)]]) {
  TreeVert v = V[vid];
  float s = I.pos.w;
  float cy = cos(I.rot.x), sy = sin(I.rot.x);
  float3 p = v.pos.xyz * s;
  p = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
  float3 n = v.nrm.xyz;
  n = float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy);
  float3 wp = I.pos.xyz + p;

  // wind: the whole tree leans with the gusts, limbs more than the trunk, twigs most; leaves flutter
  float t = U.wind.w + I.rot.y * 13.0;
  float sw = v.nrm.w;
  float2 wd = U.wind.xy;
  float str = U.wind.z;
  float gust = 0.55 + 0.45 * sin(t * 0.37 + I.rot.y * 5.0) * sin(t * 0.23 + 1.3);
  float bend = str * gust * sw * sw * 0.32 * s;
  float wob = sin(t * 1.25 + wp.x * 0.25 + wp.z * 0.21) * 0.35 + sin(t * 2.6 + v.pos.y * 0.7 + v.pos.x) * 0.15;
  wp.xz += wd * bend * (1.0 + wob);
  wp.y -= bend * 0.15;
  if (v.pos.w > 0.5) {
    float fl = sin(t * (2.4 + 1.8 * v.aux.w) + v.aux.w * 40.0) * 0.022 * (0.3 + str) * s;
    wp += n * fl;
  }
  TreeOut o;
  o.wpos = wp;
  o.pos = C.viewProj * float4(wp, 1.0);
  o.n = n;
  o.aux = v.aux;
  o.kind = v.pos.w;
  o.fade = I.rot.z;
  return o;
}

// A spray of leaves on a card (uv in -1…1): twigs forking from the lower edge, a pointed leaf at each step, the nearer ones
// over the others. x cover, y how light the leaf is, zw which way it is tilted.
inline float4 tree_clump(float2 uv, int seed, float aa) {
  float4 o = float4(0.0, 0.5, 0.5, 0.5);
  float front = -1.0;
  for (int i = 0; i < 46; i++) {
    float h1 = hash2i(int2(i, seed)), h2 = hash2i(int2(i, seed + 100)), h3 = hash2i(int2(i, seed + 200)), h4 = hash2i(int2(i, seed + 300));
    // where it grows: along one of five twigs fanning out
    float twig = (float(i % 5) - 2.0) * 0.50 + (hash2i(int2(i % 5, seed + 400)) - 0.5) * 0.35, along = 0.12 + 0.80 * (float(i / 5) + h1) / 9.5;
    float2 dir = float2(sin(twig), cos(twig));
    float2 c = float2(0.0, -0.82) + dir * along * 1.62 + float2(dir.y, -dir.x) * 0.10 * sin(along * 5.0 + twig * 3.0);
    float side = (i / 5) % 2 == 0 ? 1.0 : -1.0;
    float a = twig + side * (0.65 + 0.55 * h2);
    float2 ld = float2(sin(a), cos(a) - 0.25);
    ld = normalize(ld);
    float len = (0.20 + 0.11 * h3) * (1.0 - 0.25 * along), w = len * (0.20 + 0.07 * h4);
    float2 q = uv - c, lq = float2(dot(q, ld), dot(q, float2(-ld.y, ld.x)));
    float x = lq.x / len;
    if (x < -0.05 || x > 1.05) continue;
    float wide = w * sqrt(saturate(x * 4.0)) * pow(saturate(1.0 - x), 0.65);
    float k = sstep(aa, -aa, abs(lq.y) - wide);
    if (k > 0.5 && h4 > front) {
      front = h4;
      // darker beneath, one half of the leaf lighter than the other, a pale midrib
      float rib = 1.0 - sstep(0.0, aa * 1.4, abs(lq.y));
      o.y = saturate(0.24 + 0.52 * h4 + 0.10 * (lq.y > 0.0 ? 1.0 : -1.0) + 0.14 * rib);
      o.zw = saturate(0.5 + 0.5 * (ld * 0.45 + float2(-ld.y, ld.x) * (lq.y > 0.0 ? 0.35 : -0.35)));
    }
    o.x = max(o.x, k);
  }
  for (int t = 0; t < 5; t++) {
    float twig = (float(t) - 2.0) * 0.50 + (hash2i(int2(t, seed + 400)) - 0.5) * 0.35;
    float2 dir = float2(sin(twig), cos(twig)), q = uv - float2(0.0, -0.82);
    float al = dot(q, dir), ac = dot(q, float2(dir.y, -dir.x)) - 0.10 * sin(al / 1.62 * 5.0 + twig * 3.0);
    if (al > 0.0 && al < 1.3 && abs(ac) < 0.012 && o.x < 0.5) o = float4(1.0, 0.12, 0.5, 0.5);
  }
  return o;
}

// The sprays baked once into a mipmapped array: a leaf fragment reads one texel instead of drawing 46 leaves.
constant int TREE_CLUMPS = 16;
kernel void tree_clump_bake(texture2d_array<float, access::write> T [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
  float n = float(T.get_width());
  float4 c = float4(0.0);
  float3 look = float3(0.0); float sum = 0.0;
  for (int k = 0; k < 4; k++) {
    float2 uv = (float2(gid.xy) + float2(0.25 + 0.5 * float(k & 1), 0.25 + 0.5 * float(k >> 1))) / n * 2.0 - 1.0;
    float4 s = tree_clump(uv, int(gid.z) * 7 + 1, 1.0 / n);
    c.x += s.x * 0.25; look += s.yzw * s.x; sum += s.x;
  }
  c.yzw = sum > 0.0 ? look / sum : float3(0.42, 0.5, 0.5);
  T.write(c, gid.xy, gid.z);
}
constexpr sampler treeClumpS(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));

fragment float4 tree_fs(TreeOut in [[stage_in]], constant Cam& C [[buffer(1)]],
                        constant TreeU& U [[buffer(3)]], texture2d_array<float> clumpT [[texture(2)]],
                        constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  float3 P = in.wpos;
  float3 toP = P - C.camPos.xyz;
  float dist = length(toP);
  float3 rd = toP / dist;
  float3 L = U.sunDir.xyz;
  float3 sunC = U.sunCol.rgb;
  float autumn = U.season.x, bare = U.season.y, blossom = U.season.z, snow = U.season.w;
  float3 col;
  float alpha = 1.0;
  bool leaf = in.kind > 0.5;
  if (leaf) {
    float seed = in.aux.w;
    // the bare season: most clumps gone, a few brown ones clinging on
    if (seed < bare * 0.9) discard_fragment();
    float2 uv = in.aux.xy;
    float4 leafT = clumpT.sample(treeClumpS, uv * 0.5 + 0.5, uint(seed * float(TREE_CLUMPS)) % uint(TREE_CLUMPS));
    // the edge of a leaf is one pixel wide at every size; smaller pictures lose cover, so they are given some back
    float texels = max(length(dfdx(uv)), length(dfdy(uv))) * 0.5 * float(clumpT.get_width());
    float cover = leafT.x * (1.0 + 0.22 * max(0.0, log2(texels)));
    alpha = saturate((cover - 0.5) / max(fwidth(cover), 0.04) + 0.5);
    if (alpha < 0.05) discard_fragment();

    float3 N = normalize(in.n);
    float depth = in.aux.z;                               // 0 deep inside the crown … 1 at its surface
    float hue = fract(seed * 13.7);
    float3 alb = mix(float3(0.060, 0.108, 0.034), float3(0.125, 0.165, 0.050), hue) * (0.50 + 1.05 * leafT.y);
    N = normalize(N + float3(leafT.z - 0.5, 0.0, leafT.w - 0.5) * 1.1);
    float3 fallC = mix(float3(0.42, 0.17, 0.05), float3(0.55, 0.40, 0.08), fract(seed * 5.3));
    alb = mix(alb, fallC, autumn * sstep(0.25, 0.75, fract(seed * 3.1) * 0.6 + autumn * 0.6));
    alb = mix(alb, float3(0.22, 0.15, 0.08), sstep(0.0, 0.3, bare));
    alb = mix(alb, U.bloom.rgb * 1.15 * (0.7 + 0.5 * leafT.y), blossom * step(fract(seed * 7.7), 0.55));
    // by moonlight hardly any green is left
    alb = mix(alb, dot(alb, float3(0.3, 0.6, 0.1)) * float3(0.86, 1.02, 1.12), 0.58 * (1.0 - U.sunDir.w));
    float ndl = dot(N, L);
    float sh = sstep(-0.30, 0.55, ndl) * mix(0.26, 1.0, depth * depth);   // the crown shades its own far side and core
    float ao = mix(0.36, 1.0, depth * depth);
    alb *= 0.80 + 0.4 * fract(seed * 23.1);                // each clump a little lighter or darker
    float vl = saturate(dot(rd, L));
    float back = (0.20 + 0.90 * vl * vl * vl * vl) * (0.25 + 0.75 * depth * depth) * (0.55 + 0.9 * leafT.y);
    float3 amb = mix(U.ambBot.rgb, U.ambTop.rgb, N.y * 0.5 + 0.5) * ao;
    col = alb * (sunC * saturate(ndl * 0.6 + 0.4) * sh * 1.2 + amb * 1.3);
    col += alb * float3(1.25, 1.35, 0.75) * sunC * back * U.sunCol.w;   // light through the leaves
    float snowK = snow * sstep(0.2, 0.7, N.y) * depth;
    col = mix(col, float3(0.80, 0.83, 0.88) * (sunC * 0.6 * sh + amb * 1.4), snowK);
  } else {
    float3 N = normalize(in.n);
    float n = vnoise(float2(in.aux.x * 9.0, in.aux.y * 2.5)) * 0.6 + vnoise(float2(in.aux.x * 23.0, in.aux.y * 7.0)) * 0.4;
    float3 alb = mix(float3(0.035, 0.030, 0.026), float3(0.085, 0.072, 0.060), n);
    float ndl = saturate(dot(N, L));
    float under = sstep(0.0, 1.5, in.aux.z);              // boughs inside the crown are in its shade
    float3 amb = mix(U.ambBot.rgb, U.ambTop.rgb, N.y * 0.5 + 0.5);
    col = alb * (sunC * ndl * mix(0.9, 0.35, under) + amb * 1.3);
    col = mix(col, float3(0.75, 0.78, 0.84) * (sunC * 0.5 + amb * 1.3), snow * sstep(0.3, 0.8, N.y) * 0.8);
  }
  // below the brow of the hill we see it only through slits in the grass: there it is as green as the grass is (or it looks like dirt in it)
  if (U.bloom.w > 0.5) {
    float low = sstep(U.grass.x + 0.010, U.grass.x - 0.004, rd.y / max(length(rd.xz), 1e-3));
    col = mix(col, float3(0.050, 0.098, 0.028) * (sunC * 0.45 + U.ambTop.rgb * 1.1), low);
  }
  // the air between us
  float3 hz = U.haze.rgb;
  if (U.ambTop.w > 0.001) hz = mix(hz, atmos_horizon(rd, A, SV), U.ambTop.w);
  col = mix(col, hz, min(1.0 - exp(-dist * U.haze.w), U.grass.z));
  return float4(col, alpha * in.fade);
}
