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
    float fl = sin(t * (6.0 + 3.0 * v.aux.w) + v.aux.w * 40.0) * 0.035 * (0.3 + str) * s;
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

// a clump of pointed leaves on a card (uv in -1…1); returns coverage
inline float tree_clump(float2 uv, float seed, float aa) {
  float a = 0.0;
  for (int i = 0; i < 13; i++) {
    float fi = float(i);
    // two rings of small leaves around a few in the middle, each pointing outward
    float ring = i < 3 ? 0.12 : (i < 8 ? 0.42 : 0.70);
    float ang = fi * 2.39996 + seed * 6.283;
    float r = ring * (0.8 + 0.4 * fract(seed * 7.31 + fi * 0.377));
    float2 c = float2(cos(ang), sin(ang)) * r;
    float2 dir = normalize(c + float2(cos(seed * 9.0 + fi), sin(seed * 9.0 + fi)) * 0.3);
    float2 q = uv - c;
    float2 lq = float2(dot(q, dir), dot(q, float2(-dir.y, dir.x)));
    float len = 0.25 + 0.06 * fract(seed * 3.7 + fi * 0.61), w = 0.10;
    float xx = lq.x / len;
    float d = abs(lq.y) - w * saturate(1.0 - xx * xx);
    a = max(a, abs(xx) < 1.0 ? sstep(aa, -aa, d) : 0.0);
  }
  return a;
}

// The clumps baked once into a mipmapped array (16 shapes): a leaf fragment reads one texel instead of drawing 13
// leaves, and the mipmaps soften a far clump properly.
constant int TREE_CLUMPS = 16;
kernel void tree_clump_bake(texture2d_array<float, access::write> T [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
  float n = float(T.get_width());
  float2 uv = (float2(gid.xy) + 0.5) / n * 2.0 - 1.0;
  float seed = (float(gid.z) + 0.5) / float(TREE_CLUMPS);
  T.write(float4(tree_clump(uv, seed, 2.4 / n)), gid.xy, gid.z);
}
constexpr sampler treeClumpS(filter::linear, mip_filter::linear, address::clamp_to_edge);

fragment float4 tree_fs(TreeOut in [[stage_in]], bool ff [[front_facing]], constant Cam& C [[buffer(1)]],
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
    float fw = max(fwidth(uv.x), fwidth(uv.y));
    float detail = 1.0 - sstep(0.12, 0.35, fw);          // a card only a few pixels across: a soft blob
    float shape = clumpT.sample(treeClumpS, uv * 0.5 + 0.5, uint(seed * float(TREE_CLUMPS)) % uint(TREE_CLUMPS)).r;
    float blob = (1.0 - sstep(0.55, 1.0, length(uv))) * 0.85;
    alpha = mix(blob, shape, detail);
    if (alpha < 0.02) discard_fragment();

    float3 N = normalize(in.n);
    float depth = in.aux.z;                               // 0 deep inside the crown … 1 at its surface
    float hue = fract(seed * 13.7);
    float3 alb = mix(float3(0.070, 0.120, 0.040), float3(0.120, 0.160, 0.055), hue);
    float3 fallC = mix(float3(0.42, 0.17, 0.05), float3(0.55, 0.40, 0.08), fract(seed * 5.3));
    alb = mix(alb, fallC, autumn * sstep(0.25, 0.75, fract(seed * 3.1) * 0.6 + autumn * 0.6));
    alb = mix(alb, float3(0.22, 0.15, 0.08), sstep(0.0, 0.3, bare));
    alb = mix(alb, U.bloom.rgb * 0.75, blossom * step(fract(seed * 7.7), 0.55));
    float ndl = dot(N, L);
    float sh = sstep(-0.25, 0.6, ndl) * mix(0.35, 1.0, depth * depth);   // the crown shades its own far side and core
    float ao = mix(0.3, 1.0, depth);
    alb *= 0.75 + 0.5 * fract(seed * 23.1);                // each clump a little lighter or darker
    float back = pow(saturate(dot(rd, L)), 5.0) * (0.35 + 0.65 * (1.0 - depth * 0.5));
    float3 amb = mix(U.ambBot.rgb, U.ambTop.rgb, N.y * 0.5 + 0.5) * ao;
    col = alb * (sunC * saturate(ndl * 0.6 + 0.4) * sh * 1.2 + amb * 1.3);
    col += alb * float3(1.25, 1.35, 0.75) * sunC * back * U.sunCol.w;   // light through the leaves
    float snowK = snow * sstep(0.2, 0.7, N.y) * depth;
    col = mix(col, float3(0.80, 0.83, 0.88) * (sunC * 0.6 * sh + amb * 1.4), snowK);
  } else {
    float3 N = normalize(ff ? in.n : -in.n);
    float n = vnoise(float2(in.aux.x * 9.0, in.aux.y * 2.5)) * 0.6 + vnoise(float2(in.aux.x * 23.0, in.aux.y * 7.0)) * 0.4;
    float3 alb = mix(float3(0.035, 0.030, 0.026), float3(0.085, 0.072, 0.060), n);
    float ndl = saturate(dot(N, L));
    float under = sstep(0.0, 1.5, in.aux.z);              // boughs inside the crown are in its shade
    float3 amb = mix(U.ambBot.rgb, U.ambTop.rgb, N.y * 0.5 + 0.5);
    col = alb * (sunC * ndl * mix(0.9, 0.35, under) + amb * 1.3);
    col = mix(col, float3(0.75, 0.78, 0.84) * (sunC * 0.5 + amb * 1.3), snow * sstep(0.3, 0.8, N.y) * 0.8);
  }
  // the train's valley: the plume grass hides the foot of the tree (U.bloom.w = 1 there)
  if (U.bloom.w > 0.5 && P.y < U.grass.y && rd.y < 0.0) {
    float sTop = (U.grass.y - C.camPos.y) / rd.y;
    float inside = (dist - sTop) * length(rd.xz);
    float occ = max(sstep(0.4, 2.2, inside), sstep(U.grass.y - 0.6, U.grass.x + 0.4, P.y));
    alpha *= 1.0 - occ;
    if (alpha < 0.02) discard_fragment();
  }
  // the air between us
  float3 hz = U.haze.rgb;
  if (U.ambTop.w > 0.001) hz = mix(hz, atmos_horizon(rd, A, SV), U.ambTop.w);
  col = mix(col, hz, min(1.0 - exp(-dist * U.haze.w), U.grass.z));
  return float4(col, alpha * in.fade);
}
