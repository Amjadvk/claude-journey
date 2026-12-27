// Clawper — rain on your windows (SettleRain.swift): the film of water round a window, drops, crowns.
//
// Water is seen by what it does to the light: a drop shows the sky at its lower side and the ground at its upper one, gathers a
// bright line along its rim and has one small soft highlight. It is painted over the scene with little of its own.

struct SettleWet { float4 at; float4 look; float4 more; };   // xy where, z radius, w kind; which way it goes, how long, how much; seed, age
struct SettleFilm { float4 rect; float4 data; float4 box; }; // the window: left bottom right top; heights: first, how many, points between, how full; this piece of it

// Z: the pane of glass the water is on (Rainy Window), see SettlePane
inline float4 settle_rain_clip(float2 p, constant SettleFrame& F, constant float4& Z) {
  float4 c = settle_clip(float3(p, 0.0), F);
  if (Z.w > 0.5) c.z = clamp(Z.x + Z.y * c.x + Z.z * c.y - 2e-5, 0.0, 1.0);
  return c;
}
// Light in a drop: q -1 … 1 across it, y up. rgb what it adds, a how much of the scene it hides.
inline float4 settle_rain_water(float2 q, constant SettleLight& L, bool pane) {
  float r = length(q);
  float3 sky = L.ambTop.rgb * 1.25 + L.keyCol.rgb * 0.22 + L.rimCol.rgb * 0.10, low = L.ambBot.rgb * 0.45 + L.ambTop.rgb * 0.12;
  if (pane) { sky = mix(L.rimCol.rgb, float3(dot(L.rimCol.rgb, float3(0.33))), 0.6) * 0.42 + L.ambTop.rgb * 0.40; low = L.ambTop.rgb * 0.20; }
  float3 c = mix(sky, low, sstep(-0.75, 0.65, q.y));                                   // the world upside down
  c *= 1.0 - 0.45 * sstep(0.62, 1.0, r) * (1.0 - sstep(-0.2, -0.9, q.y));                // the rim turns away
  c += sky * 0.55 * sstep(0.60, 0.92, r) * saturate(q.y - 0.25);                        // and mirrors the sky along the top
  float2 h = q - normalize(L.keyDir.xy + float2(-0.15, 0.6)) * 0.42;
  c += (sky * 0.9 + L.keyCol.rgb * 0.30) * exp(-dot(h, h) * 14.0);
  return float4(c, mix(0.50, 0.80, sstep(0.2, 1.0, r)));
}

// ------------------------------------------------------------------ the film round a window
struct SettleFilmOut { float4 pos [[position]]; float2 q; uint id [[flat]]; };
vertex SettleFilmOut settle_rain_film_vs(const device SettleFilm* W [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                         constant SettleFrame& F [[buffer(1)]], constant float4& Z [[buffer(3)]]) {
  const device SettleFilm& f = W[iid];
  SettleFilmOut o;
  o.q = float2((vid & 1) ? f.box.z : f.box.x, (vid & 2) ? f.box.w : f.box.y);
  o.id = iid;
  o.pos = settle_rain_clip(o.q + f.rect.xy, F, Z);
  return o;
}
fragment half4 settle_rain_film_fs(SettleFilmOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                                   constant float4& Z [[buffer(3)]], const device float* H [[buffer(4)]], const device SettleFilm* W [[buffer(5)]]) {
  const device SettleFilm& f = W[in.id];
  float2 p = in.q, size = f.rect.zw - f.rect.xy;
  // how far outside the window's round outline
  float2 c = abs(p - size * 0.5) - size * 0.5 + 17.0;
  float d = length(max(c, 0.0)) + min(max(c.x, c.y), 0.0) - 17.0;
  float2 out = c.x > 0.0 && c.y > 0.0 ? normalize(c) : c.x > c.y ? float2(1.0, 0.0) : float2(0.0, 1.0);
  out *= sign(p - size * 0.5);
  float px = 1.0 / F.size.z, full = f.data.w;
  // on top what the waves say, on the sides and below a thin skin that creeps down
  float u = clamp(p.x / f.data.z, 0.0, f.data.y - 1.001); int i = int(u);
  const device float* h = H + int(f.data.x);
  float a = h[i], b = h[min(i + 1, int(f.data.y) - 1)], k = u - float(i), top = mix(a, b, k * k * (3.0 - 2.0 * k));
  float skin = (0.55 + 1.5 * vnoise(float2(p.y * 0.055 + F.size.w * 0.9, p.x > size.x * 0.5 ? 3.0 : 8.0))) * full;
  float under = 0.75 * vnoise(float2(p.x * 0.06, 5.0 + F.size.w * 0.07)) * full;
  float up = saturate(out.y);
  float thick = out.y > 0.0 ? mix(skin, top, up * up) : mix(skin, under, -out.y);
  if (Z.w > 0.5) thick = top * sstep(0.75, 1.0, out.y);
  float2 g = p + f.rect.xy;
  // spray: a breath of mist where the drops burst
  float mist = 0.0;
  if (Z.w < 0.5 && out.y > 0.5 && d > 0.0) mist = 0.26 * full * F.more.x * exp(-d * 0.20) * sstep(16.0, 9.0, d) * (0.35 + 1.1 * vnoise(float2(g.x * 0.035 + F.size.w * 0.35, d * 0.06 - F.size.w * 0.5))) * sstep(0.0, 12.0, min(p.x, size.x - p.x));
  float3 sky = L.ambTop.rgb * 1.2 + L.keyCol.rgb * 0.25;
  // in the dark both are dark too: neither may ever read as a bright outline round the window
  float night = 1.0 - sstep(0.10, 0.45, dot(sky, float3(0.3, 0.6, 0.1)));
  mist *= mix(1.0, 0.45, night);
  float line = min(1.0, thick / (0.9 * px)); thick = max(thick, 0.9 * px);
  float cover = saturate((thick - d) / px + 0.5) * line * sstep(0.03, 0.22, thick * line);
  float4 w = settle_rain_water(float2(0.0, mix(-0.9, 0.95, saturate(d / thick))) * float2(1.0, up) + float2(out.x * 0.6, 0.0), L, Z.w > 0.5);
  w.rgb = w.rgb * 0.72 + sky * 0.24 * sstep(0.35, 1.0, d / thick) * up;
  w.a *= 0.85;
  float grey = dot(w.rgb, float3(0.3, 0.6, 0.1));
  w.rgb = mix(w.rgb, float3(grey), 0.45 * night) * mix(1.0, 0.45, night);
  cover *= F.more.x;
  return half4(half3(w.rgb * cover + sky * mist * (1.0 - cover)), half(w.a * cover + mist * (1.0 - cover)));
}

// ------------------------------------------------------------------ drops, falling rain, crowns
struct SettleWetOut { float4 pos [[position]]; float2 q; float4 at [[flat]]; float4 look [[flat]]; float2 more [[flat]]; };
vertex SettleWetOut settle_rain_drop_vs(const device SettleWet* D [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                        constant SettleFrame& F [[buffer(1)]], constant float4& Z [[buffer(3)]]) {
  SettleWet d = D[iid];
  int kind = int(d.at.w + 0.5);
  float px = 1.0 / F.size.z, r = max(d.at.z, 0.8 * px), thin = d.at.z / r;
  float4 box = float4(-1.5, 1.5, -1.5, 1.5) * r;                                         // across, and along the way it goes
  float2 y = -d.look.xy, x = float2(y.y, -y.x);
  if (kind == 0) box.zw *= d.look.z;
  if (kind == 1) box = float4(-1.6 * r, 1.6 * r, 0.0, d.look.z);
  if (kind == 2) box = float4(-1.5 * r, 1.5 * r, -0.4 * r, 1.5 * r);
  if (kind == 3) box = float4(-1.6 * r, 1.6 * r, -1.6 * r, (5.0 + 5.0 * d.look.z) * r);
  if (kind == 4) box = float4(-2.0 * r, 2.0 * r, -2.6 * r, 1.0);
  SettleWetOut o;
  o.q = float2((vid & 1) ? box.y : box.x, (vid & 2) ? box.w : box.z);
  o.at = float4(r, thin, float(kind), px);
  o.look = d.look; o.more = d.more.xy;
  o.pos = settle_rain_clip(d.at.xy + x * o.q.x + y * o.q.y, F, Z);
  return o;
}
fragment half4 settle_rain_drop_fs(SettleWetOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]], constant float4& Z [[buffer(3)]]) {
  int kind = int(in.at.z + 0.5);
  float r = in.at.x, px = in.at.w, much = in.look.w * F.more.x;
  float2 q = in.q;
  bool pane = Z.w > 0.5;
  float3 sky = L.ambTop.rgb * 1.2 + L.keyCol.rgb * 0.25 + L.rimCol.rgb * 0.15;
  if (kind == 1) {
    // rain on its way down: a soft thread
    float a = exp(-q.x * q.x / (r * r) * 1.4) * sstep(0.0, 0.12, q.y / in.look.z) * sstep(1.0, 0.25, q.y / in.look.z) * 0.30 * much * in.at.y;
    return half4(half3(sky * a), half(a));
  }
  if (kind == 2) {
    // a crown: a thin sheet thrown up in a ring that opens, frays into a few jets and sinks back. No two alike, and never an outline:
    // the water is thickest at its foot and thins out upward.
    float t = in.more.y, own = fract(in.more.x * 0.731), wide = r * (0.35 + 0.65 * sqrt(t)) * mix(0.75, 1.15, own);
    float high = r * mix(1.45, 0.75, fract(in.more.x * 3.17)) * sin(3.14159 * min(t * 0.92 + 0.12, 1.0));
    float x = (q.x - q.y * 0.35 * (own - 0.5)) / (wide * (1.0 + 0.30 * saturate(q.y / max(high, 0.1))));
    float jets = vnoise(float2(x * 2.7 + in.more.x, in.more.x)), fine = vnoise(float2(x * 6.5 + in.more.x, in.more.x + 7.0));
    float top = high * (0.25 + 0.55 * jets * jets + 0.35 * jets * fine + 0.30 * x * x);
    float soft = max(2.0 * px, top * 0.75);
    float a = sstep(1.12, 0.72, abs(x)) * sstep(top + px, top - soft, q.y) * saturate(q.y / px + 1.0);
    a *= mix(0.62, 0.42, saturate(q.y / max(high, 0.1))) * (1.0 - t * t) * much;
    return half4(half3(sky * a * 1.05), half(a * 0.85));
  }
  if (kind == 4) {
    // a hanging drop: flat on the edge at first, then round and heavy, with a neck as it lets go
    float k = in.look.z, down = r * mix(0.60, 2.15, k * k), neck = sstep(0.78, 1.0, k);
    float y = -q.y;
    float mid = max(down - r, 0.0), s = (y - mid) / max(down - mid, 0.1);
    float w = r * sqrt(max(1.0 - s * s, 0.0));                                            // its round belly
    if (y < mid) w = r * mix(0.66 - 0.26 * neck, 1.0, sstep(0.0, 1.0, y / max(mid, 0.1)));  // and its waist
    w += r * 0.40 * exp(-max(y, 0.0) / (r * 0.35)) * (y < down ? 1.0 : 0.0);               // where it clings
    float a = saturate((w - abs(q.x)) / px + 0.5) * saturate((down - y) / px + 0.5);
    float4 c = settle_rain_water(float2(q.x / max(w, 0.3), clamp(1.0 - 2.0 * y / max(down, 0.3), -1.0, 1.0) * 0.95), L, pane);
    a *= much * in.at.y;
    return half4(half3(c.rgb * a), half(c.a * a));
  }
  if (kind == 5) {
    // one that stands on the edge: a dome
    float2 n = float2(q.x / 1.12, q.y * (q.y > 0.0 ? 1.12 : 1.0)) / r;
    n.x *= 1.0 + 0.10 * (vnoise(float2(in.more.x, 1.0)) - 0.5);
    float a = saturate((1.0 - length(n)) * r / px + 0.5) * much * in.at.y;
    float4 c = settle_rain_water(clamp(n, -1.0, 1.0), L, pane);
    return half4(half3(c.rgb * a), half(c.a * a));
  }
  if (kind == 3) {
    // a drop running down: round in front, drawn out behind, and the wet track it leaves
    float tail = q.y > 0.0 ? 1.0 + 0.9 * (in.look.z - 1.0) * saturate(q.y / r) + 0.25 : 1.0;
    float2 n = float2(q.x, q.y / tail) / r;
    n.x *= 1.0 + 0.35 * saturate(n.y);
    float d = 1.0 - length(n), a = saturate(d * r / px + 0.5);
    float4 c = settle_rain_water(clamp(n, -1.0, 1.0), L, pane);
    float track = q.y > 0.0 ? saturate((r * 0.42 - abs(q.x)) / px + 0.5) * exp(-q.y / (r * 4.5)) * sstep((5.0 + 5.0 * in.look.z) * r, 2.0 * r, q.y) * 0.35 : 0.0;
    float k = max(a, 0.0) * much; track *= much * (1.0 - a);
    return half4(half3(c.rgb * k + sky * (pane ? 0.35 : 0.8) * track), half(c.a * k + track * 0.6));
  }
  float2 n = float2(q.x, q.y / in.look.z) / r;
  float a = saturate((1.0 - length(n)) * r / px + 0.5) * much * in.at.y / sqrt(in.look.z);
  // (its light stays where it is, whichever way it flies)
  float2 y = -in.look.xy, x = float2(y.y, -y.x), s = x * n.x + y * n.y;
  float4 c = settle_rain_water(clamp(s, -1.0, 1.0), L, pane);
  a *= 0.78;
  return half4(half3(c.rgb * a * 0.88), half(c.a * a));
}
