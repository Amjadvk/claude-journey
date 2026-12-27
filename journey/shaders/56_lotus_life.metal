// Clawper — Koi Pond: the frog, the kingfisher and the dragonfly. Small meshes in parts, each part placed by its own matrix (LotusLife.swift).
struct LotusLifeOut { float4 pos [[position]]; float3 w; float3 n; float4 col; float solid; float3 lamp; float side [[clip_distance]] [1]; };
struct LotusLifeIn { float3 w; float3 n; float4 col; float solid; float3 lamp; };
vertex LotusLifeOut lotus_life_vs(const device LotusVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], constant float4x4* M [[buffer(3)]], constant LotusLamps& A [[buffer(5)]]) {
  LotusVert v = V[vid];
  float4x4 m = M[int(v.pos.w + 0.5)];
  LotusLifeOut o;
  o.w = (m * float4(v.pos.xyz, 1.0)).xyz; o.n = (m * float4(v.nrm.xyz, 0.0)).xyz; o.col = v.uv; o.solid = v.nrm.w;
  o.lamp = lotus_lampsNear(o.w, normalize(o.n + 1e-5), uint4(~0u, ~0u, 0xffu, 0u), A, L, 0.8);
  o.pos = lotus_place(o.w, C, L);
  o.side[0] = lotus_side(o.w.y, L);
  return o;
}
fragment float4 lotus_life_fs(LotusLifeIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant LotusU& L [[buffer(2)]], texture2d<float> noise [[texture(0)]]) {
  float3 N = normalize(in.n + 1e-5), V = normalize(C.camPos.xyz - in.w);
  if (in.solid < 0.98 && dot(N, V) < 0.0) N = -N;
  float d = dot(N, L.sun.xyz), nv = saturate(dot(N, V)), gloss = in.col.w;
  float3 c = in.col.rgb * (L.sunCol.rgb * saturate(d * 0.85 + 0.15) + mix(L.bounce.rgb, L.amb.rgb, 0.5 + 0.5 * N.y) + in.lamp);
  float3 H = normalize(L.sun.xyz + V);
  c += L.sunCol.rgb * pow(saturate(dot(N, H)), mix(10.0, 90.0, gloss)) * mix(0.01, 0.30, gloss * gloss) + L.amb.rgb * pow(1.0 - nv, 4.0) * 0.35 * gloss;
  if (gloss <= 0.0) c = in.col.rgb;
  float4 air = lotus_air(in.w, C, L, noise);
  c = c * air.w + air.rgb;
  float a = in.solid > 0.98 ? 1.0 : in.solid;
  return float4(c * a, a);
}
