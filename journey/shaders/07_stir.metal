// Clawper — the air between the glass of the screen and the scene. The pointer and the windows push it: a small fluid,
// solved each frame on a coarse grid (Stir.swift). Windows are solid in it, so it streams round them and curls up behind
// one that is dragged. Every place can read it: grass leans with it, mist and dust drift along it, plankton lights up.

struct Desk {          // the same as DeskU in Desk.swift
  float4 pointer;      // xy where (0…1 from the top left), z over the open desktop 0…1, w how much it moved lately 0…1
  float4 motion;       // xy its speed (screen heights a second, y down), zw how far the view leans after it (-1…1)
  float4 info;         // x windows, y touches, z 1 while the air is moving, w screen width / height
  float4 screen;       // xy the screen being drawn (0 0 the main one), z time
  float4 rects[12];    // left, top, right, bottom
  float4 moves[12];    // xy speed, z being moved 0…1, w age (s)
  float4 touches[16];  // xy where, z age (s), w force 0…1
};
// What every scene pass finds bound (vertex and fragment): Desk at buffer 13, the air's speed at texture 13, what it
// carries at texture 14. Compute passes bind them with shared.stir.bind(encoder).

constexpr sampler stirZero(filter::linear, address::clamp_to_zero);

// where a point of this screen (-1…1, up positive) is on the main screen (0…1 from the top left)
inline float2 desk_uv(float2 ndc, constant Desk& D) { return float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5) + D.screen.xy; }
// the air's speed there: screen heights a second, right and UP positive
inline float2 stir_wind(float2 uv, texture2d<float> flow) { return flow.sample(stirZero, uv, level(0)).xy * float2(1.0, -1.0); }
// x: freshly stirred, drifting with the air and gone in a few seconds; y: wiped, stays where it was and closes slowly
inline float2 stir_trail(float2 uv, texture2d<float> dye) { return dye.sample(stirZero, uv, level(0)).xy; }

// Sweeps something small that drifts in front of us (its place on screen) along with the air there: snow, petals, dust.
inline float4 stir_sweep(float4 clip, constant Desk& D, texture2d<float> flow, float seconds) {
  if (D.info.z < 0.5 || clip.w <= 0.0) return clip;
  float2 w = stir_wind(desk_uv(clip.xy / clip.w, D), flow);
  w *= seconds / ((1.0 + 0.5 * length(w)) * (1.0 + 0.06 * clip.w));      // what is further away less
  clip.xy += w * float2(2.0 / D.info.w, 2.0) * clip.w;
  return clip;
}

// distance (screen heights) from a window's edge, negative inside
inline float desk_edge(float2 uv, float4 r, float aspect) {
  float2 c = (r.xy + r.zw) * 0.5, h = (r.zw - r.xy) * 0.5;
  float2 q = (abs(uv - c) - h) * float2(aspect, 1.0);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

// The small eddies left behind where the air or the water was stirred, too fine for the grid it is solved on: speed (heights a
// second, down positive) at q (heights). `wake`: how freshly stirred it is there.
inline float2 stir_eddies(float2 q, float time, float wake) {
  float3 a = float3(q * 11.0, time * 0.45), b = float3(q * 23.0 + 7.0, time * 0.7);
  const float2 o = float2(0.25, 0.0);
  float2 v = float2(vnoise3(a + o.yxy) - vnoise3(a - o.yxy), vnoise3(a - o.xyy) - vnoise3(a + o.xyy)) * 0.55
           + float2(vnoise3(b + o.yxy) - vnoise3(b - o.yxy), vnoise3(b - o.xyy) - vnoise3(b + o.xyy)) * 0.40;
  return v * wake;
}

struct StirU {
  float4 size;        // xy grid, z seconds, w screen width / height
  float4 point;       // xy the pointer, zw a frame ago
  float4 push;        // xy its speed, z how strongly it pushes, w how wide (heights)
  float4 point2;      // the same for the scene's own mover (the mascot in flight)
  float4 push2;
  float4 fade;        // what is left after this step: x speed, y stirred, z wiped; w swirl
  float4 spare;       // something seen through still water, such as the glass round the mascot: xy where, z its radius (heights), w how much less the view bends there
  float4 info;        // x windows, y time, z how much of the folds is left before everything comes to rest, w how far the pointer has travelled (heights)
  float4 rects[12];
  float4 moves[12];
};

// smoother than bilinear, so nothing blurs away as it is carried along
inline float4 stir_cubic(texture2d<float> T, float2 uv) {
  float2 sz = float2(T.get_width(), T.get_height());
  float2 p = uv * sz - 0.5, f = fract(p), i = floor(p);
  float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
  float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
  float2 w12 = w1 + w2;
  float2 t0 = (i - 0.5) / sz, t12 = (i + 0.5 + w2 / w12) / sz, t3 = (i + 2.5) / sz;
  float4 s = float4(0.0);
  s += T.sample(linClamp, float2(t12.x, t0.y)) * w12.x * w0.y;
  s += T.sample(linClamp, float2(t0.x, t12.y)) * w0.x * w12.y;
  s += T.sample(linClamp, float2(t12.x, t12.y)) * w12.x * w12.y;
  s += T.sample(linClamp, float2(t3.x, t12.y)) * w3.x * w12.y;
  s += T.sample(linClamp, float2(t12.x, t3.y)) * w12.x * w3.y;
  return s / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
}
inline float stir_brush(float2 uv, constant StirU& U, float4 point, float wide) {
  float2 k = float2(U.size.w, 1.0);
  float2 pa = (uv - point.zw) * k, ba = (point.xy - point.zw) * k;
  float h = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-8));
  float2 d = pa - ba * h;
  return exp(-dot(d, d) / (wide * wide));
}

kernel void stir_zero(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  out.write(float4(0.0), id);
}
inline float stir_curl(texture2d<float> flow, float2 uv, float2 tx) {
  return flow.sample(linClamp, uv + float2(tx.x, 0)).y - flow.sample(linClamp, uv - float2(tx.x, 0)).y
       - flow.sample(linClamp, uv + float2(0, tx.y)).x + flow.sample(linClamp, uv - float2(0, tx.y)).x;
}
// carry the air along, then push it
kernel void stir_push(texture2d<float> flow [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                      constant StirU& U [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / U.size.xy, tx = 1.0 / U.size.xy;
  float2 v = flow.sample(linClamp, uv).xy, from = uv - v * U.size.z * float2(1.0 / U.size.w, 1.0);
  // a touch of its surroundings each time: air is thick at this size, and nothing finer than the grid may build up
  float2 w = flow.sample(linClamp, from).xy;
  float2 round = flow.sample(linClamp, from + float2(tx.x, 0)).xy + flow.sample(linClamp, from - float2(tx.x, 0)).xy
               + flow.sample(linClamp, from + float2(0, tx.y)).xy + flow.sample(linClamp, from - float2(0, tx.y)).xy;
  w = mix(w, round * 0.25, 0.06) * U.fade.x;
  // keep the large curls turning, which the coarse grid would smooth away
  float c = stir_curl(flow, uv, tx);
  float2 g = float2(abs(stir_curl(flow, uv + float2(tx.x, 0), tx)) - abs(stir_curl(flow, uv - float2(tx.x, 0), tx)),
                    abs(stir_curl(flow, uv + float2(0, tx.y), tx)) - abs(stir_curl(flow, uv - float2(0, tx.y), tx)));
  w += float2(g.y, -g.x) / (length(g) + 0.1) * c * U.fade.w * U.size.z;
  w = mix(w, U.push.xy, stir_brush(uv, U, U.point, U.push.w) * U.push.z);
  if (U.push2.z > 0.0) w = mix(w, U.push2.xy, stir_brush(uv, U, U.point2, U.push2.w) * U.push2.z);
  int n = int(U.info.x);
  for (int i = 0; i < n; i++) {
    float e = desk_edge(uv, U.rects[i], U.size.w);
    w = mix(w, U.moves[i].xy * U.moves[i].z, sstep(0.006, -0.006, e));
  }
  float l = length(w);
  out.write(float4(l > 5.0 ? w * (5.0 / l) : w, 0.0, 0.0), id);
}
kernel void stir_div(texture2d<float> flow [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                     uint2 id [[thread_position_in_grid]]) {
  int2 s = int2(flow.get_width(), flow.get_height()) - 1, i = int2(id);
  float l = flow.read(uint2(clamp(i - int2(1, 0), int2(0), s))).x, r = flow.read(uint2(clamp(i + int2(1, 0), int2(0), s))).x;
  float u = flow.read(uint2(clamp(i - int2(0, 1), int2(0), s))).y, d = flow.read(uint2(clamp(i + int2(0, 1), int2(0), s))).y;
  out.write(float4(0.0, (r - l + d - u) * 0.5, 0.0, 0.0), id);        // x pressure, y how much flows out
}
kernel void stir_solve(texture2d<float> p [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                       uint2 id [[thread_position_in_grid]]) {
  int2 s = int2(p.get_width(), p.get_height()) - 1, i = int2(id);
  float a = p.read(uint2(clamp(i - int2(1, 0), int2(0), s))).x + p.read(uint2(clamp(i + int2(1, 0), int2(0), s))).x
          + p.read(uint2(clamp(i - int2(0, 1), int2(0), s))).x + p.read(uint2(clamp(i + int2(0, 1), int2(0), s))).x;
  float d = p.read(id).y;
  bool rim = any(i == 0) || any(i == s);        // open at the screen's edges
  out.write(float4(rim ? 0.0 : (a - d) * 0.25, d, 0.0, 0.0), id);
}
kernel void stir_flow(texture2d<float> flow [[texture(0)]], texture2d<float> p [[texture(1)]],
                      texture2d<float, access::write> out [[texture(2)]], uint2 id [[thread_position_in_grid]]) {
  int2 s = int2(p.get_width(), p.get_height()) - 1, i = int2(id);
  float2 g = float2(p.read(uint2(clamp(i + int2(1, 0), int2(0), s))).x - p.read(uint2(clamp(i - int2(1, 0), int2(0), s))).x,
                    p.read(uint2(clamp(i + int2(0, 1), int2(0), s))).x - p.read(uint2(clamp(i - int2(0, 1), int2(0), s))).x) * 0.5;
  out.write(float4(flow.read(id).xy - g, 0.0, 0.0), id);
}
// what the air carries (x), and what was wiped (y)
kernel void stir_dye(texture2d<float> dye [[texture(0)]], texture2d<float> flow [[texture(1)]],
                     texture2d<float, access::write> out [[texture(2)]], constant StirU& U [[buffer(0)]],
                     uint2 id [[thread_position_in_grid]]) {
  float2 uv = (float2(id) + 0.5) / float2(dye.get_width(), dye.get_height());
  float2 v = flow.sample(linClamp, uv).xy;
  float moved = max(0.0, stir_cubic(dye, uv - v * U.size.z * float2(1.0 / U.size.w, 1.0)).x) * U.fade.y;
  float wiped = dye.read(id).y * U.fade.z;
  float speed = saturate(length(U.push.xy) * 0.9);
  moved = max(moved, stir_brush(uv, U, U.point, U.push.w * 0.55) * speed * U.push.z);
  if (U.push2.z > 0.0) moved = max(moved, stir_brush(uv, U, U.point2, U.push2.w * 0.8) * saturate(length(U.push2.xy)) * U.push2.z);
  wiped = max(wiped, sstep(0.18, 0.75, stir_brush(uv, U, U.point, U.push.w * 0.9)) * min(1.0, speed * 4.0) * U.push.z);
  int n = int(U.info.x);
  for (int i = 0; i < n; i++) {
    float e = desk_edge(uv, U.rects[i], U.size.w);
    float k = saturate(length(U.moves[i].xy) * 0.7) * U.moves[i].z;
    moved = max(moved, k * exp(-max(e, 0.0) * 60.0) * step(-0.03, e));
    wiped = max(wiped, sstep(0.004, -0.004, e) * U.moves[i].z);
  }
  out.write(float4(min(moved, 1.0), min(wiped, 1.0), 0.0, 0.0), id);
}

// Clear water that is stirred is never quite even: slightly warmer and colder water folds into it, and light passing
// through the folds is bent. `fold` is that unevenness (-1…1). Moving water makes it and carries it along, and the small eddies
// it leaves behind (finer than the grid the water is solved on) wind it up into curls.
kernel void stir_fold(texture2d<float> fold [[texture(0)]], texture2d<float> flow [[texture(1)]],
                      texture2d<float> dye [[texture(2)]], texture2d<float, access::write> out [[texture(3)]], constant StirU& U [[buffer(0)]],
                      uint2 id [[thread_position_in_grid]]) {
  float2 sz = float2(fold.get_width(), fold.get_height()), uv = (float2(id) + 0.5) / sz, tx = 1.5 / sz;
  float2 v = flow.sample(linClamp, uv).xy, q = uv * float2(U.size.w, 1.0);
  // where it was stirred a moment ago, and a little round that
  float speed = length(v), wake = dye.sample(linClamp, uv).x;
  const float2 ro = float2(0.035 / U.size.w, 0.035);
  wake = saturate(wake * 0.5 + 0.35 * (dye.sample(linClamp, uv + ro).x + dye.sample(linClamp, uv - ro).x
                                     + dye.sample(linClamp, uv + ro * float2(1, -1)).x + dye.sample(linClamp, uv - ro * float2(1, -1)).x));
  v = v * 0.12 + stir_eddies(q, U.info.y, min(1.0, wake * 1.5));
  // (carried along slowly: a quick stroke would draw the folds out into stripes along its way)
  float2 from = uv - v * U.size.z * float2(1.0 / U.size.w, 1.0);
  float f = stir_cubic(fold, from).x;
  float round = (fold.sample(linClamp, from + float2(tx.x, tx.y)).x + fold.sample(linClamp, from + float2(-tx.x, tx.y)).x
               + fold.sample(linClamp, from + float2(tx.x, -tx.y)).x + fold.sample(linClamp, from - float2(tx.x, tx.y)).x) * 0.25;
  f = mix(f, round, 1.0 - exp(-U.size.z * 9.0)) * exp(-U.size.z * 0.95);
  // new folds where it is pushed, and a few wherever it runs
  float n = (vnoise3(float3(q * 13.0, U.info.y * 0.7)) + 0.45 * vnoise3(float3(q * 27.0 + 9.0, U.info.y * 1.1)) - 0.725) * 2.4;
  float b = 0.0;
  if (U.push2.z > 0.0) b += stir_brush(uv, U, U.point2, U.push2.w) * min(1.0, length(U.push2.xy)) * U.push2.z * 10.0;
  for (int i = 0; i < int(U.info.x); i++)
    b += exp(-abs(desk_edge(uv, U.rects[i], U.size.w)) * 30.0) * min(1.0, length(U.moves[i].xy)) * U.moves[i].z * 9.0;
  b += saturate(speed * 0.8 - 0.03) * 1.6 + wake * wake * 10.0;
  f = clamp(f + n * b * U.size.z, -1.0, 1.0);
  // behind the pointer the water rolls up into curls, one to the left, one to the right, and so on all along its way
  float2 k = float2(U.size.w, 1.0), way = (U.point.xy - U.point.zw) * k;
  float len = length(way);
  if (len > 1e-5) {
    float2 along = way / len, d = q - U.point.zw * k;
    float x = dot(d, along), y = dot(d, float2(-along.y, along.x)), past = x - clamp(x, 0.0, len);
    float beat = (U.info.w - len + clamp(x, 0.0, len)) / 0.042 + 0.5 * vnoise(q * 9.0), side = fract(beat * 0.5) < 0.5 ? 1.0 : -1.0;
    float at = y - side * (0.020 + 0.014 * vnoise(q * 7.0 + 31.0)), pulse = sin(3.14159 * fract(beat));
    float curl = exp(-(at * at + past * past) / (0.017 * 0.017)) * pulse * pulse;
    f = mix(f, side, curl * (1.0 - exp(-len * 90.0)) * min(1.0, length(U.push.xy) * 1.6) * U.push.z);
  }
  out.write(float4(f, 0.0, 0.0, 0.0), id);
}
// how the folds bend the view: xy how far to look aside (share of the picture), z light gathered (+) or spread (-)
kernel void stir_lens(texture2d<float> fold [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                      constant StirU& U [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 sz = float2(fold.get_width(), fold.get_height()), uv = (float2(id) + 0.5) / sz;
  // The slope and the hollow of the folds, softened over a bell about a fortieth of the screen's height wide: rounded
  // bends and nothing finer.
  const float wide = 3.6, gap = 2.5, bend = 0.0030;  // in cells; how strongly a slope bends the view
  float2 g = float2(0.0);
  float3 tight = float3(0.0);                        // xx, yy, xy
  float sum = 0.0;
  for (int y = -3; y <= 3; y++) for (int x = -3; x <= 3; x++) {
    float2 o = float2(x, y) * gap / wide;
    float w = exp(-0.5 * dot(o, o)), f = fold.sample(linClamp, uv + float2(x, y) * gap / sz).x * w;
    sum += w;
    g += f * o;
    tight += f * float3(o.x * o.x - 1.0, o.y * o.y - 1.0, o.x * o.y);
  }
  float h = wide / sz.y;                             // the bell's width in heights
  g /= sum * h; tight *= bend / (sum * h * h);
  // Bent, never torn: where the folds are so tight that the view would turn over on itself they bend it less.
  float t2 = tight.x * tight.x + tight.y * tight.y + 2.0 * tight.z * tight.z;
  float2 d = g * bend / sqrt(1.0 + 5.0 * t2);
  float most = 0.0125 * min(U.size.w, 1.0);          // in heights, less on upright screens
  d *= most / sqrt(most * most + dot(d, d));
  float2 edge = min(uv, 1.0 - uv) * float2(U.size.w, 1.0);
  float in = sstep(0.0, 0.05, min(edge.x, edge.y)) * U.info.z;
  float2 sp = (uv - U.spare.xy) * float2(U.size.w, 1.0);
  in *= 1.0 - U.spare.w * sstep(1.6, 1.0, length(sp) / max(U.spare.z, 1e-3));
  float light = -(tight.x + tight.y) * 0.22;         // broad and soft, a few percent
  light /= sqrt(1.0 + light * light / (0.07 * 0.07));
  out.write(float4(d * float2(1.0 / U.size.w, 1.0), light, 0.0) * in, id);
}

// at rest: what was wiped goes on closing, and nothing else moves
kernel void stir_rest(texture2d<float> dye [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                      constant StirU& U [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
  float2 d = dye.read(id).xy * U.fade.yz;
  out.write(float4(d.x, max(0.0, d.y - U.size.z * 0.004), 0.0, 0.0), id);
}

// testing (air=1 in a shot): the air over the picture. Green blows right, red left, blue up, dark blue down; white is
// freshly stirred, yellow wiped; magenta lines are where the windows' edges are.
fragment float4 stir_show_fs(FSOut in [[stage_in]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]],
                             texture2d<float> dye [[texture(14)]]) {
  float2 uv = desk_uv(in.ndc, D), w = stir_wind(uv, flow), t = stir_trail(uv, dye);
  float3 c = float3(max(-w.x, 0.0), max(w.x, 0.0), max(w.y, 0.0) + 0.3 * max(-w.y, 0.0)) * 0.8 + t.x * 0.35 + float3(0.3, 0.25, 0.0) * t.y;
  for (int i = 0; i < int(D.info.x); i++) c += float3(1.0, 0.0, 1.0) * sstep(0.003, 0.0015, abs(desk_edge(uv, D.rects[i], D.info.w)));
  if (any(isnan(c)) || any(isinf(c))) c = float3(9.0, 0.0, 0.0);
  return float4(c, 1.0);
}
