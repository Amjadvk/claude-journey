// The Forgotten Field: the edge of the jungle (FieldJungle.swift).
struct FieldWallV { float4 at, uv; };
struct FieldWallO { float4 pos [[position]]; float2 uv; float2 way; float edge; float3 mist; };
vertex FieldWallO field_wall_vs(uint i [[vertex_id]], const device FieldWallV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]],
                                constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  // (painted from 1.93 m up: it goes up and down with our eye, so that the far edge of the rice always covers its foot)
  FieldWallO o; o.pos = C.viewProj * float4(V[i].at.x, V[i].at.y + C.camPos.y - 1.93, V[i].at.z, 1.0); o.uv = V[i].uv.xy; o.way = V[i].uv.zw; o.edge = V[i].at.w;
  o.mist = field_mistCol(normalize(V[i].at.xyz - C.camPos.xyz), F, A, SV); return o;
}
constexpr sampler fieldWall(filter::linear, mip_filter::linear, address::clamp_to_edge);
fragment float4 field_wall_fs(FieldWallO in [[stage_in]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], texture2d<float> T [[texture(0)]], texture2d<float> S [[texture(1)]], texture2d<float> V [[texture(7)]]) {
  // the crowns move a little by themselves, every tree in its own time; a gust that has crossed the rice bends them a moment later
  float t = C.camPos.w, up = saturate(in.way.y * 9.0), gust = 0.0;
  if (F.gust.y > 0.0) {
    float2 to = float2(sin(in.way.x), -cos(in.way.x));
    gust = field_gust(C.camPos.xz + to * in.edge, 2.6, F, V) * saturate(0.25 + in.way.y * 14.0);
  }
  float2 uv = in.uv + float2((sin(t * 0.62 + in.way.x * 61.0) + 0.5 * sin(t * 1.07 + in.way.x * 143.0)) * F.wind.z * up * up * 0.0006
                             + gust * (0.55 + 0.45 * sin(t * 1.7 + in.way.x * 47.0)) * -0.00050 * dot(F.wind.xy, float2(cos(in.way.x), sin(in.way.x))), gust * 0.0006 * sin(t * 2.3 + in.way.x * 83.0));
  float4 s = T.sample(fieldWall, uv, bias(-0.5));
  if (s.a < 0.01) discard_fragment();
  float3 f = S.sample(fieldWall, uv).xyz, base = s.rgb * s.rgb;
  float far = 30.0 * exp2(f.z * 3.737), high = 1.93 + in.way.y * far;
  float2 nn = clamp(f.xy * 2.0 - 1.0, -1.0, 1.0); float cb = cos(in.way.x), sb = sin(in.way.x);
  float3 right = float3(cb, 0.0, sb), to = float3(sb, 0.0, -cb), n = right * nn.x + float3(0.0, nn.y, 0.0) - to * sqrt(saturate(1.0 - dot(nn, nn)));
  // the picture holds the light of an even grey sky; the sun comes on top, through the leaves when it stands behind them
  float nl = dot(n, F.sun.xyz), i4 = saturate(dot(to, F.sun.xyz)); i4 *= i4; i4 *= i4;
  float leaf = sstep(1.02, 1.25, base.g / max(base.r, 1e-3)), open = sstep(0.004, 0.060, base.g);
  base = field_muted(base, F) * mix(1.0, 0.80, F.up.w * (1.0 - F.down.w));
  float3 even = F.up.rgb + field_low(n, F) * open + field_beam(C.camPos.xz + to.xz * far, C, F, V) * open * (0.4 + 0.6 * saturate(nn.y)), struck = F.sunCol.rgb * open * (saturate(nl) * 1.5 + leaf * float3(1.5, 1.3, 0.5) * (0.12 + 0.3 * saturate(-nl) + 1.1 * i4));
  float3 col = mix(base, float3(0.55, 0.58, 0.63), F.down.w * sstep(0.35, 0.9, nn.y) * open * 0.6) * even * (1.0 + gust * 0.9 * (V.sample(fieldTile, float2(in.way.x * 9.0 - t * 0.11, in.way.y * 9.0)).x - 0.32)) + F.up.rgb * float3(0.0015, 0.0055, 0.0000);
  col += field_gilt(base, F) * struck;
  // the mist: between us and the wood, more of it among the trees, and in the gap long banks that lie at the foot of the hills
  float clear = exp(-far * far / (far + 130.0) * F.air.x * (0.0026 + 0.0080 * exp(-max(high, 0.0) / F.air.y))) * exp(-clamp(far - in.edge - 6.0, 0.0, 60.0) * 0.0065);
  float bank = sstep(110.0, 260.0, far) * 0.5 + F.calm.x * sstep(30.0, 120.0, far) * 1.6;
  if (bank > 0.01) {
    float a = V.sample(fieldTile, float2(in.way.x * 1.9 + t * 0.00012, high * 0.035)).x, b = V.sample(fieldTile, float2(in.way.x * 4.7 - t * 0.0002, high * 0.06)).w;
    clear *= exp(-bank * exp(-max(high, 0.0) / (3.5 + 5.0 * a)) * (0.25 + 1.5 * a * b));
  }
  clear *= field_veil(in.way.x, high, t, F, V);
  return float4(mix(in.mist, col, clear) * s.a, s.a);
}
