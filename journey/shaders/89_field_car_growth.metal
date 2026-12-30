// What grows on the old car of the Forgotten Field (FieldCarGrowth.swift): moss, creepers, weeds, loose leaves.
struct FcarG { packed_ushort3 p; uchar sway, beat; char2 n; uchar kind, open; uchar4 col; };
struct FcarGO { float4 pos [[position]]; float3 w [[centroid_perspective]]; float3 n [[centroid_perspective]]; half4 col [[centroid_perspective]]; float2 sky [[centroid_perspective]]; float kind [[flat]]; };
inline float3 fcar_growAt(FcarG g, constant float4* box) { return box[0].xyz + box[1].xyz * float3(ushort3(g.p)) / 65535.0; }
inline FcarGO fcar_grow(FcarG g, float2 sky, float2 push, constant Cam& C, constant FieldU& F, constant FcarU& U, constant float4* box, texture2d<float> T) {
  float2 q = float2(g.n) / 127.0; float3 n = float3(q, 1.0 - abs(q.x) - abs(q.y)); if (n.z < 0.0) n.xy = (1.0 - abs(n.yx)) * select(float2(-1.0), float2(1.0), n.xy >= 0.0);
  float3 w = (U.car * float4(fcar_growAt(g, box), 1.0)).xyz; float loose = float(g.sway) / 255.0, beat = float(g.beat) / 255.0 * 6.2832, t = C.camPos.w; n = normalize((U.car * float4(n, 0.0)).xyz);
  // the wind: a lean while a gust goes by, a small tremble of each leaf's own
  float gust = field_gust(w.xz, 0.0, F, T); float2 lean = F.wind.xy * gust * 0.030 + push;
  float2 own = float2(sin(t * 1.7 + beat), cos(t * 1.35 + beat * 1.7)) * (0.0012 + 0.0022 * gust);
  float2 go = (lean + own) * loose; w.xz += go; w.y -= dot(go, go) * 6.0 * loose + 0.5 * abs(go.x) * loose; n = normalize(n + float3(go.x, 0.0, go.y) * 9.0);
  FcarGO o; o.w = w; o.n = n; o.col = half4(half3(fcar_toLinear(float3(g.col.rgb) / 255.0)), half(float(g.open) / 255.0)); o.sky = sky; o.kind = float(g.kind); o.pos = C.viewProj * float4(w, 1.0); return o;
}
vertex FcarGO fcar_grow_vs(uint i [[vertex_id]], const device FcarG* v [[buffer(0)]], constant Cam& C [[buffer(1)]], const device float2* sky [[buffer(2)]], constant float4* box [[buffer(4)]],
                           constant FieldU& F [[buffer(5)]], constant FcarU& U [[buffer(6)]], constant Desk& D [[buffer(13)]], texture2d<float> T [[texture(7)]], texture2d<float> flow [[texture(13)]]) {
  float2 push = 0.0;
  if (D.info.z > 0.5 && v[i].sway > 8) {      // whatever stirs the air in front of it
    float4 at = C.viewProj * (U.car * float4(fcar_growAt(v[i], box), 1.0)); float2 w = stir_wind(desk_uv(at.xy / at.w, D), flow); w /= 1.0 + 0.6 * length(w);
    push = (float2(C.viewProj[0][0], C.viewProj[2][0]) / max(length(float2(C.viewProj[0][0], C.viewProj[2][0])), 1e-4) * w.x + float2(0.0, -0.4) * w.y) * 0.045;
  }
  return fcar_grow(v[i], sky[i], push, C, F, U, box, T);
}
vertex float4 fcar_grow_shadow_vs(uint i [[vertex_id]], const device FcarG* v [[buffer(0)]], constant float4* box [[buffer(4)]], constant FieldU& F [[buffer(5)]], constant FcarU& U [[buffer(6)]]) {
  return F.shadow * (U.car * float4(fcar_growAt(v[i], box), 1.0));
}
fragment float4 fcar_grow_fs(FcarGO in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], depth2d<float> shade [[texture(5)]],
                             constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]]) {
  float3 v = normalize(in.w - C.camPos.xyz), n = normalize(in.n); float3 col = float3(in.col.rgb); int kind = int(in.kind + 0.5); bool leaf = kind >= 3; float2 sky = saturate(in.sky); float open = float(in.col.a);
  if (leaf && dot(n, v) > 0.0) n = -n;
  if (kind == 0) { float3 q = in.w * 210.0, g = float3(vnoise3(q), vnoise3(q + 19.0), vnoise3(q * 1.7 + 47.0)); col *= 0.62 + 0.76 * (g.x * 0.4 + g.z * 0.6); n = normalize(n + (g - 0.5) * 1.1); }       // moss: a fine pile, soft to the light (finer than this the picture cannot hold)
  float wet = F.up.w; col *= mix(1.0, leaf ? 0.82 : 0.66, wet);
  if (F.down.w > 0.02 && n.y > 0.3) col = mix(col, float3(0.62, 0.66, 0.72), F.down.w * sstep(0.30, 0.95, n.y) * sstep(0.35, 0.65, vnoise3(in.w * 16.0)) * (leaf ? 0.6 : 0.8) * sstep(0.15, 0.5, sky.x));
  float sun = max(F.sunCol.r, F.sunCol.b) > 0.002 ? field_sunlit(in.w + n * 0.008, F, shade) : 0.0, nl = dot(n, F.sun.xyz), into = saturate(dot(v, F.sun.xyz)), thin = leaf ? 0.55 : kind == 1 ? 0.35 : 0.0;
  float3 through = float3(1.25, 1.25, 0.55) * thin * (saturate(-nl) * 0.8 + 0.20 + 0.7 * into * into * into);
  float sees = mix(0.55, 1.0, 0.5 + 0.5 * n.y);
  col = field_muted(col, F); float3 struck = field_gilt(col, F) * F.sunCol.rgb * sun * open * (saturate(nl) + through * 0.6), even = (F.up.rgb * max(sky.x, 0.12) * sees * (1.0 + thin * 0.35) + F.down.rgb * sky.y + field_low(n, F) * sky.x + field_lamp(in.w, n, F) * 0.5) * open;
  col = col * even + struck;
  float3 r = reflect(v, n); float f = 0.035 + 0.965 * pow(1.0 - saturate(-dot(n, v)), 5.0);
  if (leaf && f > 0.06) col += field_around(r, 0.6 - 0.4 * wet, F, A, SV) * (f - 0.06) * (0.45 + 0.5 * wet) * sky.x * open;
  return float4(fcar_air(col, in.w, C, F, A, SV), 1.0);
}
