// Clawper — what comes to rest on your windows: the tools every kind of guest shares (Settle.swift, SettleButterfly.swift …).
//
// Places and sizes are in points on the main screen: x from the left, y UP from the bottom, z toward you. The window itself
// covers everything below its top edge, so feet and roots simply carry on behind it.

struct SettleFrame {
  float4 size;      // xy the screen in points, z pixels in a point, w time (s)
  float4 more;      // x how much of it all is there: 1, and 0 while the journey moves on
};
struct SettleLight {      // the light of the place, as seen from the front of the screen
  float4 keyDir, keyCol;  // a broad soft light that shows the shape
  float4 rimDir, rimCol;  // the sun, the moon, a lamp: often from behind
  float4 ambTop, ambBot;  // from above and below
  float4 below;           // what comes back up from the window underneath
};

// a point of the screen in clip space, in front of everything the place has drawn
inline float4 settle_clip(float3 p, constant SettleFrame& F) {
  return float4(p.xy / F.size.xy * 2.0 - 1.0, clamp(0.010 - p.z * 1e-5, 0.0001, 0.019), 1.0);
}
// share of a pixel covered, from a distance in any unit (positive inside): an even edge at every size and angle
inline float settle_cover(float d) { return saturate(d / max(fwidth(d), 1e-5) + 0.5); }
// The same for lines, which must not get thinner than the picture can show: `half` is half the width, in pixels, it is drawn with
// (at least 0.8), and the result how strongly.
inline float settle_line(float wide, constant SettleFrame& F, thread float& half_) {
  float px = max(wide * F.size.z * 0.5, 0.05);
  half_ = max(px, 0.8);
  return min(1.0, px / half_);
}
// how much of the sky something sees `up` points above the edge it stands on, `reach` its own size
inline float settle_open(float up, float reach) { return mix(0.42, 1.0, sstep(-0.15 * reach, reach, up)); }

// A small solid body: `up` points above the edge. The sun is a real light here, not only a rim.
inline float3 settle_lit(float3 albedo, float3 N, float up, float reach, constant SettleLight& L) {
  float open = settle_open(up, reach);
  float key = saturate((dot(N, L.keyDir.xyz) + 0.45) / 1.45), sun = saturate((dot(N, L.rimDir.xyz) + 0.15) / 1.15);
  float3 amb = mix(L.ambBot.rgb, L.ambTop.rgb, N.y * 0.5 + 0.5) + L.below.rgb * saturate(0.35 - 0.65 * N.y) * exp(-max(up, 0.0) / (reach * 2.0));
  float edge = pow(1.0 - saturate(N.z), 3.0) * saturate(dot(N, L.rimDir.xyz) * 0.7 + 0.35);
  return albedo * (L.keyCol.rgb * key * key + amb) * open + (albedo * sun * sun * 0.75 + (albedo + 0.05) * edge * 0.45) * L.rimCol.rgb * mix(0.6, 1.0, open);
}
// A thin leaf, wing or petal, light on the side it is seen from and what shines through from the other. N faces you.
inline float3 settle_thin(float3 albedo, float3 through, float3 N, float up, float reach, constant SettleLight& L) {
  float open = settle_open(up, reach);
  float key = dot(N, L.keyDir.xyz), sun = dot(N, L.rimDir.xyz);
  float3 amb = mix(L.ambBot.rgb, L.ambTop.rgb, N.y * 0.5 + 0.5) + L.below.rgb * 0.45 * exp(-max(up, 0.0) / (reach * 2.0));
  return albedo * (L.keyCol.rgb * (0.30 + 0.70 * saturate(key * 0.8 + 0.2)) + amb + L.rimCol.rgb * saturate(sun) * 0.85) * open
       + through * (L.rimCol.rgb * saturate(-sun * 0.9 + 0.1) * 0.62 + L.keyCol.rgb * saturate(-key) * 0.35) * mix(0.7, 1.0, open);
}

// ------------------------------------------------------------------ where something small touches the edge
struct SettleContact { float4 at; };     // xy the middle of the touch, z how wide, w how dark
struct SettleContactOut { float4 pos [[position]]; float2 q; float dark [[flat]]; };
vertex SettleContactOut settle_contact_vs(const device SettleContact* K [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                          constant SettleFrame& F [[buffer(1)]]) {
  float4 c = K[iid].at;
  float2 q = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : 0.0);
  SettleContactOut o;
  o.q = q; o.dark = c.w * F.more.x;
  o.pos = settle_clip(float3(c.xy + q * float2(c.z * 0.5, 2.4), -50.0), F);
  return o;
}
fragment half4 settle_contact_fs(SettleContactOut in [[stage_in]]) {
  float k = max(1.0 - dot(in.q, in.q), 0.0);
  return half4(0.0h, 0.0h, 0.0h, half(in.dark * k * k));
}
