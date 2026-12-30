// The Forgotten Field: rice, weeds and the dark ground under them (FieldPlants.swift, FieldLand.swift).
struct FieldPlantV { float4 at, side, n, foot; };
struct FieldPlantI { float4 at, look; };
// (centroid: at the edge of a thin leaf the colour must not run on beyond the leaf)
struct FieldPlantO { float4 pos [[position]]; half3 col [[centroid_perspective]]; half3 across [[centroid_perspective]]; };

/// The green of the carpet by its patches: hue 0 blue-green … 1 yellow-green.
inline float3 field_green(float hue) { return mix(mix(float3(0.052, 0.104, 0.021), float3(0.086, 0.150, 0.026), sstep(0.0, 0.5, hue)), float3(0.128, 0.190, 0.036), sstep(0.45, 1.0, hue)); }

vertex FieldPlantO field_plant_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device FieldPlantV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], const device FieldPlantI* P [[buffer(4)]],
                                  constant FieldU& F [[buffer(5)]], depth2d<float> shade [[texture(5)]], constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]],
                                  constant Desk& D [[buffer(13)]], texture2d<float> T [[texture(7)]], texture2d<float> track [[texture(9)]]) {
  FieldPlantV v = V[vid]; FieldPlantI p = P[iid];
  float c = cos(p.look.x), s = sin(p.look.x), h = p.at.w, t = C.camPos.w;
  float3x3 R = float3x3(float3(c, 0, s), float3(0, 1, 0), float3(-s, 0, c));
  float3 q = R * v.at.xyz * h, side = R * v.side.xyz, n = R * v.n.xyz, foot = float3(p.at.x, 0.0, p.at.z) + R * float3(v.foot.x, 0.0, v.foot.y) * p.look.w;
  int mat = int(v.n.w); float own = fract(v.n.w), y = saturate(v.at.y), dist = distance(foot, C.camPos.xyz);
  // the wind, and whatever strokes it: a stiff foot, a loose tip (every tuft has its own lean besides)
  float g = field_gust(foot.xz, 0.0, F, T), loose = y * y;
  float2 push = float2(cos(p.look.x * 5.0), sin(p.look.x * 5.0)) * p.at.y + F.wind.xy * g * (0.62 + 0.34 * sstep(14.0, 7.0, dist) + 0.10 * sin(t * 4.1 + own * 9.0 + foot.x * 1.3))
              + float2(sin(t * 1.9 + own * 40.0 + p.at.x), cos(t * 1.6 + own * 31.0 + p.at.z)) * (0.006 + 0.05 * F.wind.z + 0.020 * g);
  float2 lay = 0.0;
  if (F.gust.w > 0.0) {
    lay = field_lying(foot + float3(0.0, h * 0.6, 0.0), C, D, F.gust.w, track);
    float2 right = normalize(float2(C.viewProj[0][0], C.viewProj[2][0])), over = (right * lay.x + float2(right.y, -right.x) * lay.y) * 1.05;
    // (the car does not give way)
    float2 from = foot.xz - F.car.xy, k = float2(from.x * F.car.z - from.y * F.car.w, from.x * F.car.w + from.y * F.car.z), out = k - clamp(k, float2(-1.72, -0.55), float2(1.72, 0.55));
    out = float2(out.x * F.car.z + out.y * F.car.w, -out.x * F.car.w + out.y * F.car.z) / max(length(out), 1e-3);
    push += over - out * min(dot(over, out), 0.0) * sstep(0.9, 0.5, length(k - clamp(k, float2(-1.72, -0.55), float2(1.72, 0.55))));
  }
  // drops knock on the leaves: each dips and comes up again, now here, now there
  float rain = sstep(0.50, 0.90, F.up.w) * (1.0 - step(0.5, F.down.w));
  if (rain > 0.0 && dist < 16.0) {
    float beat = t * (0.55 + 0.5 * fract(own * 91.0)) + own * 57.0 + p.at.x * 3.1, age = fract(beat); float2 to = float2(cos(p.look.x * 5.0 + own * 6.0), sin(p.look.x * 5.0 + own * 6.0));
    push += to * rain * (0.10 + 0.15 * step(0.70, fract(own * 57.0)) * sstep(16.0, 8.0, dist) * sstep(0.0, 0.14, age) * exp(-age * 5.0) * (0.7 + 0.3 * cos(age * 17.0)));
  }
  float lp = length(push); push *= min(1.0, 0.95 / max(lp, 1e-4));
  q.xz += push * loose * h; q.y -= dot(push, push) * loose * h * 0.45;
  float3 w = foot + q, e = w - C.camPos.xyz; float far = length(e); e /= far;
  // never thinner than the picture can show, and a leaf seen on its edge still has some width
  float half_ = length(side), least = C.viewport.w * far * 0.85, slim = sstep(1.0, 0.86, v.at.w * (mat == 0 ? 1.0 : 0.0));
  if (half_ > 1e-6) side *= max(1.0, least * slim / half_);
  float3 right = normalize(cross(e, float3(0.0, 1.0, 0.0)));
  side += right * v.side.w * max(0.0, least - abs(dot(side, right))) * slim;
  w += side;
  FieldPlantO o; o.pos = C.viewProj * float4(w, 1.0);

  // ---- colour: by patch and by plant, hardly by leaf (further off not at all)
  float calm = sstep(9.0, 26.0, dist), hue = saturate(p.look.y + (own - 0.5) * mix(0.42, 0.10, calm)), tip = v.at.w;
  float3 col = field_green(hue) * mix(float3(0.74, 0.90, 0.74), float3(1.08, 1.06, 1.10), sstep(4.5, 12.0, dist));
  col *= mix(mix(0.56, 1.34, fract(own * 7.31)), 1.0, calm);
  // some blades have bleached toward their tips
  if (mat == 0) col = mix(col, col * 1.15 + float3(0.030, 0.034, 0.018), sstep(0.40, 1.0, tip) * sstep(0.25, 0.9, fract(own * 13.7)) * (1.0 - calm));
  col += float3(0.014, 0.006, 0.022) * sstep(18.0, 80.0, dist);
  float gone = sstep(1.0 - p.look.z - F.hours.w * 0.25, 1.15 - p.look.z - F.hours.w * 0.25, own * 0.8 + 0.2 * tip) * (mat == 0 ? 1.0 : 0.0);
  col = mix(col, mix(float3(0.120, 0.108, 0.058), float3(0.066, 0.058, 0.034), own), gone * 0.8);
  float thin = 1.0;                                     // how much light comes through
  // in the dry season, and round the harvest, a little gold lies in patches over the green
  if (F.hours.w > 0.0) { float gold = 0.42 * F.hours.w * (0.25 + 0.75 * sstep(0.45, 0.80, p.look.y)); col = mix(col, dot(col, float3(0.30, 0.50, 0.20)) * float3(1.34, 1.06, 0.42), gold); }
  if (mat == 1) { col = mix(float3(0.075, 0.080, 0.042), float3(0.120, 0.105, 0.060), own); thin = 0.3; }
  if (mat == 2) { col = mix(float3(0.045, 0.075, 0.025), float3(0.075, 0.060, 0.032), own); thin = 0.3; }
  if (mat == 3) { col = mix(float3(0.026, 0.064, 0.016), float3(0.074, 0.130, 0.030), own * 0.65 + 0.35 * hue); thin = 0.8; }
  col = mix(col, float3(0.70, 0.74, 0.80), F.down.w * sstep(0.35, 0.95, y) * 0.55 * sstep(0.2, 0.7, own));
  col = field_muted(col, F) * mix(1.0, 0.70, F.up.w * (1.0 - F.down.w));                    // (wet it is darker)
  // ---- light: the sky reaches only the tips; at the foot, and close under the car, it is nearly dark
  float roof = saturate(w.y / max(h, 0.05)), depth = mix(0.035, 0.42, calm), open = mix(depth, 1.0, pow(sstep(-0.05, 0.98, roof), mix(1.9, 1.0, calm)));
  open *= 1.0 - (1.0 - field_beside(w, F)) * (1.0 - 0.85 * roof);
  open *= mix(1.0, 0.84, calm);
  if (dot(n, e) > 0.0) n = -n;
  n = normalize(mix(n, float3(0.0, 1.0, 0.0), 0.9 * calm));          // (far off one sees the whole canopy's light, as on the sheet)
  float sun = field_sunlit(float3(foot.x, max(0.05, w.y), foot.z), F, shade) * open * mix(1.0, sstep(0.15, 0.95, roof), sstep(0.42, 0.08, F.sun.y) * (1.0 - calm)), nl = dot(n, F.sun.xyz), into = saturate(dot(e, F.sun.xyz));
  float3 glow = float3(1.12, 1.26, 0.62) * thin * (saturate(-nl) * 0.75 + 0.22 + 0.9 * into * into * into * into);
  float3 base = col, even = (mix(F.down.rgb, F.up.rgb, 0.55 + 0.45 * n.y) + field_low(n, F) + field_beam(foot.xz, C, F, T) + field_lamp(w, n, F)) * open * (1.0 + 0.35 * F.sun.w * (1.0 - calm));
  float3 struck = field_gilt(col, F) * F.sunCol.rgb * sun * (saturate(nl) * 0.9 + glow * 0.62);
  // wet leaves mirror the sky where they lie flat to our eye
  float edge = 1.0 - saturate(-dot(n, e)); edge *= edge;
  col = col * even + struck + F.up.rgb * (mix(0.034, 0.012, calm) + mix(0.42, 0.085, calm) * edge * edge) * sstep(-0.1, 0.8, n.y) * open * open * (0.55 + 0.25 * F.up.w) * (1.0 - 0.6 * calm) * (mat == 3 ? 0.45 : 1.0);
  col = field_sheen(col, base * open, g * roof, lay * roof, F);
  // deep inside only what has come through the leaves: green, and in the dark hours a little more of it, for the eye has opened
  col += F.up.rgb * mix(float3(0.0050, 0.0122, 0.0000), float3(0.0170, 0.0300, 0.0260), max(F.sun.w, F.glow.w)) * (1.0 - open);
  float hazy = field_mist(w, C, F); if (dist > 20.0) hazy = 1.0 - (1.0 - hazy) * mix(1.0, field_veil(atan2(e.x, -e.z), 0.0, t, F, T), sstep(20.0, 70.0, dist));
  o.col = half3(mix(col, field_mistCol(e, F, A, SV), hazy));
  o.across = half3(half(v.side.w), half(mat == 0 ? saturate(1.15 - far / 9.0) : mat == 3 ? saturate(1.3 - far / 11.0) : 0.0), half(mat == 3 ? 1.0 : 0.0));
  return o;
}
fragment float4 field_plant_fs(FieldPlantO in [[stage_in]]) {
  // close by a leaf has a pale rib, and one half of it is folded away from the light
  half x = in.across.x, k = in.across.y;
  half rib = 1.0h - smoothstep(0.0h, mix(0.30h, 0.12h, in.across.z), abs(x));
  return float4(float3(in.col * (1.0h + k * (0.30h * rib + mix(0.20h, 0.34h, in.across.z) * x - 0.07h - 0.16h * x * x))), 1.0);
}

// ---- the ground: close by dark wet earth and rotting leaves, seen only between the plants; further off the sheet of green itself
struct FieldGroundV { float4 at, n; };
struct FieldGroundO { float4 pos [[position]]; float3 w; float4 k, more; };          // more: how close the wood is, the gust there, how the green lies over (to the right, away)

vertex FieldGroundO field_ground_vs(uint i [[vertex_id]], const device FieldGroundV* V [[buffer(0)]], constant Cam& C [[buffer(1)]],
                                    constant FieldU& F [[buffer(5)]], constant Desk& D [[buffer(13)]], texture2d<float> T [[texture(7)]], texture2d<float> track [[texture(9)]]) {
  FieldGroundO o; o.w = V[i].at.xyz; o.k = float4(V[i].at.w, V[i].n.xyw); o.more = float4(V[i].n.z, field_gust(V[i].at.xz, 0.0, F, T), F.gust.w > 0.0 ? field_lying(V[i].at.xyz, C, D, F.gust.w, track) : float2(0.0)); o.pos = C.viewProj * float4(o.w, 1.0); return o;
}
fragment float4 field_ground_fs(FieldGroundO in [[stage_in]], constant Cam& C [[buffer(1)]], constant FieldU& F [[buffer(5)]], depth2d<float> shade [[texture(5)]],
                                constant AtmosS& A [[buffer(10)]], texture2d<float> SV [[texture(10)]], texture2d<float> T [[texture(7)]], texture2d<float> G [[texture(8)]]) {
  float far = in.k.z, leaves = sstep(6.0, 13.0, far);
  float4 a = T.sample(fieldTile, in.w.xz * 0.55), b = T.sample(fieldTile, in.w.zx * 2.3);
  // (laid out round our eye: so the blades stand upright in the picture, as long as their distance makes them)
  // (less its own coarse light and dark, which would show as bands where the tile repeats)
  float2 at = float2(in.k.y * 12.4, 2.7 * log(max(far, 1.0)) + in.k.x * 1.7), grain = G.sample(fieldGrain, at).xy;
  grain.x = saturate(grain.x - G.sample(fieldGrain, at, level(5)).x + 0.45);
  float3 mud = mix(float3(0.014, 0.017, 0.008), float3(0.040, 0.042, 0.018), b.x) * (0.5 + a.y);
  if (F.hours.w > 0.0) mud = mix(mud, mud * float3(1.35, 1.15, 0.9), F.hours.w);
  float3 col = mix(mud, field_green(saturate(in.k.x + (grain.y - 0.5) * 0.12)) * float3(1.08, 1.06, 1.10), leaves);
  if (F.hours.w > 0.0) col = mix(col, dot(col, float3(0.30, 0.50, 0.20)) * float3(1.34, 1.06, 0.42), 0.42 * F.hours.w * (0.25 + 0.75 * sstep(0.45, 0.80, in.k.x)) * leaves);
  col += float3(0.014, 0.006, 0.022) * sstep(18.0, 80.0, far);
  col = mix(col, float3(0.70, 0.74, 0.80), F.down.w * 0.5 * leaves);
  float open = mix(0.10, mix(0.10 + 1.05 * grain.x, 0.34 + 0.60 * grain.x, sstep(18.0, 60.0, far)), leaves) * (1.0 - 0.62 * in.k.w) * (0.88 + 0.24 * a.x) * field_beside(in.w, F);
  open *= 1.0 - in.more.x * (0.30 + 0.45 * sstep(0.3, 0.7, b.x * 0.4 + a.x * 0.6));          // (under the wood's edge it stands in its shade, wet)
  float into = saturate(dot(normalize(in.w - C.camPos.xyz), F.sun.xyz)); into *= into; into *= into;
  col = field_muted(col, F) * mix(1.0, 0.70, F.up.w * leaves * (1.0 - F.down.w));
  float3 sun = F.sunCol.rgb * field_sunlit(in.w, F, shade) * (saturate(F.sun.y) * 0.9 + float3(1.12, 1.26, 0.62) * 0.62 * (0.22 + 0.9 * into) * leaves);
  float3 seen = field_sheen((field_gilt(col, F) * sun + col * (F.up.rgb + field_low(float3(0.0, 1.0, 0.0), F) + field_beam(in.w.xz, C, F, T))) * open, col * open, in.more.y * leaves, in.more.zw * leaves, F);
  seen = field_air(seen + F.up.rgb * float3(0.0024, 0.0075, 0.0000) * (1.0 - leaves), in.w, C, F, A, SV);
  if (far > 20.0) seen = mix(field_mistCol(normalize(in.w - C.camPos.xyz), F, A, SV), seen, mix(1.0, field_veil(in.k.y, 0.0, C.camPos.w, F, T), sstep(20.0, 70.0, far)));
  return float4(seen, 1.0);
}
