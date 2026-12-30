// The Forgotten Field: the track a hand leaves in the rice (FieldStrokes.swift), and the drops that fly off wet leaves there.

/// How far the green lies over: xy to the right and away from us; z how hard it was whipped, w how long ago (s). A quick hand sweeps it along and lets it whip,
/// a slow one parts it to both sides. It rises slowly, the last bit slowest.
kernel void field_lay_cs(texture2d<float> was [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant float4& U [[buffer(0)]], texture2d<float> flow [[texture(13)]], constant Desk& D [[buffer(13)]], uint2 id [[thread_position_in_grid]]) {
  float4 s = was.read(id) * U.y; float2 lay = s.xy, uv = (float2(id) + 0.5) / float2(out.get_width(), out.get_height());
  if (U.z > 0.5) {
    // (the hand is wider than the stream of air it makes)
    const float2 o = float2(0.026 / D.info.w, 0.026);
    float2 w = (stir_wind(uv, flow) + stir_wind(uv + float2(o.x, 0.0), flow) + stir_wind(uv - float2(o.x, 0.0), flow) + stir_wind(uv + float2(0.0, o.y), flow) + stir_wind(uv - float2(0.0, o.y), flow)) * 0.30;
    float speed = length(w), k = sstep(0.07, 0.60, speed), whip = sstep(0.8, 2.6, speed);
    lay += (w / max(speed, 1e-4) * min(1.15, 0.45 + speed * 0.8) - lay) * (1.0 - exp(-U.x * 11.0 * k)) * step(1e-4, k);
    if (whip >= s.z && whip > 0.0) s.zw = float2(whip, 0.0);
    float2 from = (uv - D.pointer.xy) * float2(D.info.w, -1.0); float r = length(from);
    float part = exp(-r * r / (0.060 * 0.060)) * D.pointer.z * sstep(0.02, 0.3, D.pointer.w) * sstep(1.1, 0.35, length(D.motion.xy));
    lay += (from / max(r, 1e-4) * 0.95 - lay) * (1.0 - exp(-U.x * 7.0 * part)) * sstep(0.0, 0.012, r);
  }
  float much = length(lay);
  lay *= exp(-U.x * (0.16 + 0.26 * much));
  out.write(much < 0.004 ? float4(0.0) : float4(lay, s.z * exp(-U.x * 1.3), min(s.w + U.x, 20.0)), id);
}

struct FieldDropO { float4 pos [[position]]; float2 q; float4 col; };
vertex FieldDropO field_drop_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], constant Desk& D [[buffer(13)]],
                                texture2d<float> flow [[texture(13)]], texture2d<float> dye [[texture(14)]]) {
  FieldDropO o; o.pos = float4(0.0, 0.0, -2.0, 1.0); o.q = 0.0; o.col = 0.0;
  // each has its leaf; it lets go again and again, but only where the green has just been stroked
  float life = 0.75, clock = C.camPos.w / life + hash3i(int3(iid, 0, 0), 41u); int turn = int(floor(clock)); float age = fract(clock) * life;
  float a = hash3i(int3(iid, turn, 1), 41u), b = hash3i(int3(iid, turn, 2), 41u), c = hash3i(int3(iid, turn, 3), 41u), e = hash3i(int3(iid, turn, 4), 41u);
  float turned = (a * 2.0 - 1.0) * 0.62, far = mix(2.6, 13.0, b * b);
  float3 leaf = float3(C.camPos.x + sin(turned) * far, 0.46 + 0.20 * c, C.camPos.z - cos(turned) * far);
  // (no leaves where the car stands)
  float2 g = leaf.xz - F.car.xy; g = max(abs(float2(g.x * F.car.z - g.y * F.car.w, g.x * F.car.w + g.y * F.car.z)) - float2(1.72, 0.55), 0.0); if (length(g) < 0.40) return o;
  float4 at = C.viewProj * float4(leaf, 1.0); if (at.w < 0.2) return o;
  float2 uv = desk_uv(at.xy / at.w, D); float2 push = stir_wind(uv, flow); float now = max(stir_trail(uv, dye).x, sstep(0.12, 0.8, length(push))) * sstep(0.1, 0.7, F.up.w); if (now < 0.12) return o;
  push /= 1.0 + length(push);
  float2 right = normalize(float2(C.viewProj[0][0], C.viewProj[2][0]));
  float3 v = float3(right.x * push.x + right.y * push.y, 0.0, right.y * push.x - right.x * push.y) * 1.6 + float3((e - 0.5) * 0.7, 1.0 + 1.3 * e, (c - 0.5) * 0.7);
  float3 w = leaf + v * age - float3(0.0, 4.9 * age * age, 0.0), fly = v - float3(0.0, 9.8 * age, 0.0); if (w.y < 0.12) return o;
  float3 look = normalize(w - C.camPos.xyz), along = normalize(fly - look * dot(fly, look)), side = cross(along, look);
  float r = max(mix(0.0013, 0.0030, e * e), C.viewport.w * far * 0.8), stretch = r + length(fly) * 0.0022;
  o.q = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  o.pos = C.viewProj * float4(w + side * o.q.x * r + along * o.q.y * stretch, 1.0);
  o.col = float4(F.up.rgb * 0.60 + F.sunCol.rgb * 0.25, saturate(now * 1.6));
  return o;
}
fragment float4 field_drop_fs(FieldDropO in [[stage_in]]) {
  // clear water: it shows the green behind it upside down, a little darker at its rim, and the sky as one small bright spot
  float d = dot(in.q, in.q); if (d > 1.0) discard_fragment();
  float spot = sstep(0.42, 0.10, length(in.q - float2(-0.25, 0.35)));
  return float4(in.col.rgb * mix(float3(0.10, 0.16, 0.07), float3(1.0), spot), in.col.a * mix(0.30 + 0.25 * d, 0.95, spot));
}
