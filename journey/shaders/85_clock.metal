// Clawper — Clockwork: the metal of a watch and the room it mirrors. Everything is shaded in the watch's own frame (see
// ClockParts.swift): x to 3 o'clock, y to 12, z up out of the dial.
//
// Metal shows no colour of its own, only what it reflects, so that is where the work goes: one large window, worked out
// exactly for every finish (clock_window); a blurred studio around it (clock_studio); and a map of the watch seen from
// above, which tells where a mirror ray meets another part instead of the room (clock_above).

struct clock_Light { float4 at, u, v, away, col; };
struct clock_U {
  float4x4 clip;
  float4 eye, info;             // the camera, w time; x the hairspring's turn, y glow of the luminous paint, z how much night it is, w size of a pixel at distance 1
  float4 sky, lamp, fill;       // how much light is on the studio: from its side windows, from its lamp, always; fill.w size of the enamel's stars
  float4 turn[3];               // the studio as it lies while the watch is tilted in the hand
  float4 seat;                  // the middle of the mascot's body, w 1 while it sits there
  float4 body;                  // half its width and depth, its height, and how high its middle is
  float4 sit;                   // xy the way its width runs, zw how far its shadow falls for each unit of height
  clock_Light window, second;
  float4 ring;                  // xy how far the gongs swing out, z how far the view has sunk into the enamel's night, w how light it is (arriving)
  float4 bug;                   // the ladybird's middle, w its half length (0: not there)
};
struct clock_Vert { float4 pos, nrm, uv; };
struct clock_Metal { float4 col, how; };        // col.w the finish; how: roughness along and across the grain, depth of the scratches
struct clock_Out {
  float4 pos [[position]];
  float3 p, n;
  float4 uv;
  float2 turn [[flat]];
  int mat [[flat]];
};

// the same order as ClockMat in ClockMesh.swift
enum clock_Mat { CM_POLISH, CM_STRIPES, CM_SATIN, CM_PERLAGE, CM_BRASS, CM_BRASSP, CM_SNAIL, CM_GOLD, CM_BLUED, CM_RUBY, CM_ENAMEL, CM_MOON, CM_LUME,
                 CM_RING, CM_DARK, CM_SPRING, CM_BLUEDS, CM_GOLDS, CM_PRINT, CM_BENCH, CM_BRASSE, CM_BLACKP, CM_GONG, CM_FLOOR, CM_CASE, CM_SILVER, CM_BUGRED, CM_BUGBLACK, CM_BUGWING, CM_STAR, CM_GLASS, CM_LACQUER };
enum clock_Finish { CF_POLISHED, CF_STRIPES, CF_STRAIGHT, CF_PERLAGE, CF_TURNED, CF_SNAIL };

constant float clock_reach = 13.2;              // the map from above goes this far from the middle

// ------------------------------------------------------------------------------------------------ where the parts are
inline void clock_place(clock_Vert v, constant clock_U& U, constant float4* parts, thread float3& p, thread float3& n) {
  p = v.pos.xyz; n = v.nrm.xyz;
  if (int(v.nrm.w + 0.5) == CM_SPRING) {
    // the hairspring is stored unrolled: its inner end turns with the balance, its outer end is held, so the coils close and open
    float s = p.x, a = 10.0 * 6.2831853 * s + U.info.x * (1.0 - s) + 1.0;
    float r = mix(0.36, 1.72, s) * (1.0 - U.info.x * 0.018 * sin(3.14159 * s));
    float2 d = float2(cos(a), sin(a));
    p = float3(d * (r + p.y * 0.016), p.z);
    n = float3(d * n.x, n.z);
  } else if (int(v.nrm.w + 0.5) == CM_GONG) {
    // a struck gong swings like a tongue, held at the block, in a few waves
    float s = v.uv.z, a = v.uv.w < 1.5 ? U.ring.x : U.ring.y, wave = sin(s * 23.0) * smoothstep(0.0, 0.06, s);
    p.xy *= 1.0 + 0.10 * a * wave; p.z += 0.7 * a * wave;
    n = normalize(n + float3(normalize(p.xy), 0.6) * (a * wave * 7.0));
  }
  else if (int(v.nrm.w + 0.5) == CM_STAR) p.xy -= v.uv.xy * (1.0 - U.fill.w);        // (uv: from the star's own middle)
  float4 T = parts[int(v.pos.w + 0.5)];
  p = float3(T.xy + float2(p.x * T.z - p.y * T.w, p.x * T.w + p.y * T.z), p.z);
  n = float3(n.x * T.z - n.y * T.w, n.x * T.w + n.y * T.z, n.z);
}

vertex clock_Out clock_vs(const device clock_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant clock_U& U [[buffer(2)]],
                          constant float4* parts [[buffer(3)]]) {
  clock_Vert v = V[vid];
  clock_Out o;
  clock_place(v, U, parts, o.p, o.n);
  o.mat = int(v.nrm.w + 0.5);
  o.uv = v.uv;
  o.turn = parts[int(v.pos.w + 0.5)].zw;
  o.pos = U.clip * float4(o.p, 1.0);
  return o;
}

// ------------------------------------------------------------------------------------------------ the map from above
// Which layer covers a spot: r the wheels, g the bridges, b what stands on the bridges and the ring, a the hands.
struct clock_MapOut { float4 pos [[position]]; float z; int part [[flat]]; };
vertex clock_MapOut clock_map_vs(const device clock_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant clock_U& U [[buffer(2)]],
                                 constant float4* parts [[buffer(3)]]) {
  clock_Vert v = V[vid];
  float3 p, n;
  clock_place(v, U, parts, p, n);
  clock_MapOut o;
  o.pos = float4(p.xy / clock_reach, 0.5, 1.0);
  o.z = p.z;
  o.part = int(v.pos.w + 0.5);
  return o;
}
fragment float4 clock_map_fs(clock_MapOut in [[stage_in]]) {
  if (in.z > 3.61) return float4(0, 0, 0, 1);
  if (in.z < 0.06) return float4(0.0);
  return in.z < 1.24 ? float4(1, 0, 0, 0) : in.z < 1.96 ? float4(0, 1, 0, 0) : float4(0, 0, 1, 0);
}
// Each smaller copy of the map is a soft blur of the one before, so shadows stay round however wide they are.
kernel void clock_map_shrink(texture2d<float> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], uint2 id [[thread_position_in_grid]]) {
  if (id.x >= dst.get_width() || id.y >= dst.get_height()) return;
  constexpr sampler s(filter::linear, address::clamp_to_edge);
  float2 px = 1.0 / float2(src.get_width(), src.get_height()), uv = (float2(id) * 2.0 + 1.0) * px;
  float4 c = 0.0;
  for (int k = 0; k < 4; k++) c += src.sample(s, uv + (float2(k & 1, k >> 1) * 2.0 - 1.0) * 0.95 * px);
  dst.write(c * 0.25, id);
}

// ------------------------------------------------------------------------------------------------ the studio
inline float clock_pane(float2 a, float2 c, float2 h, float soft) {
  float2 d = abs(a - c) - h;
  return sstep(soft, -soft, d.x) * sstep(soft, -soft, d.y);
}
// A dark workshop with tall windows on the left, a white card by the camera and a lamp on the right. r: daylight,
// g: lamplight, b: what never goes away. The big window is not in here (clock_window).
inline float3 clock_studio(float3 d) {
  float2 a = float2(atan2(d.x, d.y), asin(clamp(d.z, -1.0, 1.0)));      // from the back, right positive; up
  float up = a.y;
  float3 c = float3(0.0);
  // the side windows, each of two panes, and their light on the wall and ceiling
  for (int k = 0; k < 2; k++) {
    float x = -0.86 - float(k) * 0.52;
    c.r += (clock_pane(a, float2(x, 0.24), float2(0.17, 0.52), 0.03) - clock_pane(a, float2(x, 0.24), float2(0.012, 0.6), 0.01)
            - clock_pane(a, float2(x, 0.36), float2(0.2, 0.014), 0.01)) * (k == 0 ? 1.7 : 1.2);
  }
  float2 q = a - float2(-1.1, 0.3);
  c.r += 0.22 * exp(-dot(q * float2(1.1, 1.3), q * float2(1.1, 1.3)));
  c.r += 0.10 * sstep(0.5, 1.5, up);
  // the white card that lights the edges turned towards us
  float2 f = float2(3.14159 - abs(a.x), up);
  c.r += 0.85 * clock_pane(f, float2(0.0, 0.66), float2(0.75, 0.30), 0.14);
  // a pale far wall, just above the bench
  c.r += 0.55 * exp(-pow((up - 0.12) * 6.5, 2.0)) * (0.55 + 0.45 * cos(a.x * 5.0 + 0.6));
  // the lamp: a bright shade and the warm wall round it
  float2 l = a - float2(0.98, 0.24);
  c.g += 5.0 * sstep(0.17, 0.12, length(l * float2(1.0, 1.25))) + 0.9 * exp(-dot(l, l) * 9.0) + 0.16 * exp(-dot(l, l) * 1.6);
  // walls, ceiling and bench
  c.b += mix(0.035, 0.10, sstep(-0.3, 1.2, up)) + 0.05 * exp(-pow((up - 0.02) * 7.0, 2.0));
  return max(c, 0.0) * mix(0.35, 1.0, sstep(-0.10, 0.04, up));
}

inline float3 clock_face(uint face, float2 q) {
  switch (face) {
    case 0: return float3(1.0, -q.y, -q.x);
    case 1: return float3(-1.0, -q.y, q.x);
    case 2: return float3(q.x, 1.0, q.y);
    case 3: return float3(q.x, -1.0, -q.y);
    case 4: return float3(q.x, -q.y, 1.0);
    default: return float3(-q.x, -q.y, -1.0);
  }
}
// The studio as rougher and rougher metal shows it, one level each.
kernel void clock_room_bake(texture2d_array<float, access::write> out [[texture(0)]], constant float& rough [[buffer(0)]], constant uint3& from [[buffer(9)]],
                            uint3 at [[thread_position_in_grid]]) {
  uint3 id = at + from;                          // (painted a slice at a time)
  float size = float(out.get_width());
  if (id.x >= out.get_width() || id.y >= out.get_height()) return;
  float3 n = normalize(clock_face(id.z, (float2(id.xy) + 0.5) / size * 2.0 - 1.0));
  float3 t = normalize(cross(n, abs(n.z) < 0.7 ? float3(0, 0, 1) : float3(1, 0, 0))), b = cross(n, t);
  float3 sum = 0.0; float w = 0.0;
  const int N = 160;
  for (int i = 0; i < N; i++) {
    float u = (float(i) + 0.5) / float(N), a = float(i) * 2.3999632;
    float r = rough * sqrt(-2.0 * log(1.0 - u * 0.995));
    float3 h = normalize(n + t * (r * cos(a)) + b * (r * sin(a))), d = 2.0 * dot(n, h) * h - n;
    float k = max(dot(n, d), 0.0);
    sum += clock_studio(d) * k; w += k;
  }
  out.write(float4(sum / max(w, 1e-3), 1.0), id.xy, id.z);
}

// ------------------------------------------------------------------------------------------------ the big window
// How much of a blurred spot lies between -1 and 1: q its middle, s its spread.
inline float clock_span(float q, float s) {
  float k = 1.7 / s;
  return 1.0 / (1.0 + exp(clamp(-(1.0 - q) * k, -40.0, 40.0))) - 1.0 / (1.0 + exp(clamp((1.0 + q) * k, -40.0, 40.0)));
}
// A rectangular window at its true distance, mirrored in metal whose grain runs along t: the mirror ray is followed to
// the window, and the roughness, small along the grain and large across it, is carried along to there as a stretched blur.
inline float clock_window(float3 P, float3 V, float3 n, float3 R, float3 t, float3 b, float st, float sb, constant clock_Light& L) {
  float3 W = L.away.xyz;
  float den = dot(R, W);
  if (den < 0.03) return 0.0;
  float far = dot(L.at.xyz - P, W) / den;
  float3 h = P + R * far - L.at.xyz;
  float vn = dot(V, n);
  float3 dt = 2.0 * (vn * t + dot(V, t) * n), db = 2.0 * (vn * b + dot(V, b) * n);
  dt = (dt - R * (dot(dt, W) / den)) * (far * st);
  db = (db - R * (dot(db, W) / den)) * (far * sb);
  float3 lu = L.u.xyz * L.u.w, lv = L.v.xyz * L.v.w;
  float2 q = float2(dot(h, lu), dot(h, lv)), a = float2(dot(dt, lu), dot(dt, lv)), c = float2(dot(db, lu), dot(db, lv));
  float sx = a.x * a.x + c.x * c.x + 4e-4, sy = a.y * a.y + c.y * c.y + 4e-4, sz = a.x * a.y + c.x * c.y;
  // first how much falls within the window's width, then, of that, within its height
  const float third = 0.333;
  float k = sz / sx, my = q.y + k * (q.x * third / (sx + third) - q.x), vy = max(sy - sz * k + k * k * sx * third / (sx + third), 4e-4);
  float wx = sqrt(sx), wy = sqrt(vy);
  int kind = int(L.col.w + 0.5);
  if (kind == 3) {                              // a round one
    float2 e = float2(q.x / sqrt(1.0 + sx), my / sqrt(1.0 + vy));
    float near = length(e), soft = 0.04 + 0.55 * sqrt(max(sx, vy) / (1.0 + max(sx, vy)));
    return sstep(1.0 + soft, 1.0 - soft, near) / sqrt((1.0 + sx) * (1.0 + vy));
  }
  float x = clock_span(q.x, wx), y = clock_span(my, wy);
  if (kind == 1) {                              // its glazing bars, where the metal is smooth enough to show them
    if (wx < 0.3) x -= clock_span(q.x * 28.0, wx * 28.0);
    if (wy < 0.3) y -= clock_span((my - 0.33) * 34.0, wy * 34.0);
  } else if (kind == 2) {                       // half open blinds: slats of light, blurred as the metal blurs them
    float w = 20.0, k1 = exp(-0.5 * w * w * vy);
    y *= 0.72 + 0.40 * k1 * cos(my * w);
  }
  return max(x * y, 0.0);
}

// ------------------------------------------------------------------------------------------------ finishes
// How a flat face was worked: which way its scratches run, how the tool dished it, where to look up the scratches (along
// and across them), how many of the texture's lines there are to a unit, and how far the edge of the tool's next pass is.
struct clock_Grain { float2 dir, lean, uv; float fine, seam; };

// Geneva stripes: a turning disc drawn along in straight passes leaves arcs.
inline clock_Grain clock_stripes(float2 p) {
  const float W = 0.92;
  const float2 A = float2(0.42, 0.90752), C = float2(0.90752, -0.42);
  float x = dot(p, C) / W, i = floor(x), s = x - i - 0.5, a = s * 1.1;
  clock_Grain g;
  g.dir = C * cos(a) + A * sin(a);
  g.lean = C * (s * 0.05);
  g.uv = float2(s * W * 0.4 + i * 0.37, (dot(p, A) - W * 0.58 * cos(a)) * 0.25 + i * 0.619);
  g.fine = 128.0; g.seam = (0.5 - abs(s)) * W;
  return g;
}
inline clock_Grain clock_turned(float2 p) {
  float r = length(p) + 1e-4;
  clock_Grain g;
  g.dir = float2(-p.y, p.x) / r; g.lean = 0.0;
  g.uv = float2(atan2(p.y, p.x) * 0.477465, r * 0.25);
  g.fine = 128.0; g.seam = 1.0;
  return g;
}
// Snailing: fine curved rays, as on the winding wheels.
inline clock_Grain clock_snail(float2 p) {
  const float ca = 0.60, sa = 0.80;
  float r = length(p) + 1e-4;
  float2 o = p / r;
  clock_Grain g;
  g.dir = float2(-o.y, o.x) * ca + o * sa; g.lean = 0.0;
  g.uv = float2(r * 0.3, (atan2(p.y, p.x) - ca / sa * log(r)) * 0.159155 * 5.0);
  g.fine = 2560.0 / (6.2831853 * r * sa); g.seam = 1.0;
  return g;
}

// Perlage, baked once as a repeating piece (clock_spots_bake): small spots, turned halfway over one another, not quite in order
// and no two quite alike. A spot has no outline: its edge shows only because the circles of its scratches meet other circles there.
constant float2 clock_spot_gap = float2(0.27, 0.235);
constant int clock_spot_n = 16;                 // spots along the piece, and rows of them
kernel void clock_spots_bake(texture2d<float, access::write> out [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;                       // (painted a slice at a time)
  float2 tile = clock_spot_gap * float(clock_spot_n);
  const float R = 0.285;
  float4 sum = 0.0;
  for (int k = 0; k < 9; k++) {
    float2 p = (float2(id) + (float2(k % 3, k / 3) + 0.5) / 3.0) / float2(out.get_width(), out.get_height()) * tile, q = p / clock_spot_gap;
    int2 c0 = int2(floor(q));
    float2 e = float2(0.1); float deep = 1.0, best = -1e3; uint name = 0;
    for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
      int2 c = c0 + int2(i, j), w = (c + 4 * clock_spot_n) % clock_spot_n;
      float2 r = float2(hash2i(w), hash2i(w + 57)) - 0.5;
      float2 o = p - (float2(c) + float2((c.y & 1) ? 0.75 : 0.25, 0.5) + r * 0.22) * clock_spot_gap;
      if (length(o) < R * (0.96 + 0.08 * hash2i(w + 19)) && float(j * 8 + i) + 15.0 * hash2i(w + 171) > best) { best = float(j * 8 + i) + 15.0 * hash2i(w + 171); e = o; deep = 0.5 + hash2i(w + 113); name = uint(w.y * clock_spot_n + w.x); }
    }
    float r = length(e) + 1e-4, a = atan2(e.y, e.x);
    // the scratches: circles that come and go along the way round
    float2 l = float2(r * 95.0, a * 1.3 + float(name) * 7.1);
    float line = (vnoise(l) - 0.5) * 0.10 + (vnoise(l * float2(0.4, 1.0) + 31.0) - 0.5) * 0.08;
    float lip = 0.03 * sstep(R - 0.022, R - 0.004, r) * saturate(0.4 + e.y / r);
    float2 lean = e / r * (line * 0.6 - 0.020 * deep * r / R + lip);
    float2 d = float2(-e.y, e.x) / r;
    sum += float4(lean * 4.0, d.x * d.x - d.y * d.y, 2.0 * d.x * d.y);
  }
  out.write(clamp(sum / 9.0, -1.0, 1.0), id);
}

// ------------------------------------------------------------------------------------------------ what stands above
constexpr sampler clock_soft(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler clock_map(filter::linear, mip_filter::linear, address::clamp_to_zero);
constexpr sampler clock_tile(filter::linear, mip_filter::linear, address::repeat);

// Something round that the mirror ray may meet.
inline void clock_egg(float3 P, float3 R, float rough, float3 at, float3 size, float there, float3 tint, thread float3& seen, thread float& open) {
  float3 o = (P - at) / size, d = normalize(R / size);
  float along = -dot(o, d), near = length(o + d * max(along, 0.0));
  float c = sstep(1.12 + rough * 3.0, 0.90 - rough * 1.5, near) * there * step(0.0, along) * 0.85;
  seen = mix(seen, tint, c);
  open *= 1.0 - c;
}

// Follows a mirror ray up through the layers of the watch. Returns the light of the parts it meets and, in w, how much
// of the room it still sees. `rough` widens the ray into a cone; the map's blurred copies give soft edges.
inline float4 clock_above(float3 P, float3 R, float rough, float3 lit, constant clock_U& U, texture2d<float> above) {
  const float heights[4] = { 0.5, 1.38, 2.12, 3.86 };
  const float3 tints[4] = { float3(0.62, 0.50, 0.33), float3(0.55, 0.56, 0.58), float3(0.50, 0.50, 0.52), float3(0.10, 0.13, 0.30) };
  float up = max(R.z, 0.14);
  float2 go = R.xy / up;
  float3 seen = 0.0; float open = 1.0;
  float wide = (rough * 1.9 + 0.05) / up * float(above.get_width()) / (2.0 * clock_reach);
  for (int k = 0; k < 4; k++) {
    float h = heights[k] - P.z;
    // the bridges and the ring are thick: from beside them, their walls are met higher up
    if (k == 1 && P.z > 1.2 && P.z < 1.8) h = 0.22;
    if (k == 2 && P.z > 1.95) h = 3.4 - P.z;
    if (h < 0.03) continue;
    float2 q = P.xy + go * h;
    float c = above.sample(clock_map, float2(0.5 + q.x / (2.0 * clock_reach), 0.5 - q.y / (2.0 * clock_reach)), level(log2(max(h * wide, 2.4))))[k];      // (never the sharpest copy: its cells would show in the enamel)
    c *= 0.96;
    seen += tints[k] * lit * (open * c);
    open *= 1.0 - c;
  }
  // the mascot and the ladybird, as soft eggs
  if (U.seat.w > 0.01 && P.z < U.seat.z + 0.8) clock_egg(P, R, rough, U.seat.xyz, float3(U.body.xy * 1.08, 0.92 * U.body.w), U.seat.w, float3(0.40, 0.27, 0.21) * lit, seen, open);
  if (U.bug.w > 0.01) clock_egg(P, R, rough, U.bug.xyz, float3(1.0, 1.0, 0.40) * U.bug.w, exp(-max(U.bug.z - 2.06, 0.0) * 1.5), float3(0.35, 0.03, 0.02) * lit, seen, open);
  return float4(seen, open);
}

// How much light the mascot leaves for the metal it sits on: dark and close where it touches, and a softer shadow that falls away
// from the window, wider the further it falls.
inline float clock_sat_on(float3 P, constant clock_U& U) {
  float down = U.seat.z - U.body.w - P.z;
  if (U.seat.w < 0.01 || down < -0.08) return 1.0;
  down = max(down, 0.0);
  float2 o = P.xy - U.seat.xy, side = U.sit.xy, front = float2(side.y, -side.x);
  float2 p = float2(dot(o, side), dot(o, front)), go = float2(dot(U.sit.zw, side), dot(U.sit.zw, front));
  float2 d0 = abs(p) - U.body.xy;
  float touch = length(max(d0, 0.0)) + min(max(d0.x, d0.y), 0.0);
  float s = clamp(dot(p, go) / max(dot(go, go), 1e-3), down, down + U.body.z);
  float2 d1 = abs(p - go * s) - U.body.xy;
  float cast_ = length(max(d1, 0.0)) + min(max(d1.x, d1.y), 0.0), soft = 0.10 + 0.20 * s;
  float k = 0.90 * exp(-max(touch, 0.0) * 3.0) * exp(-down * 1.6), c = 0.93 * sstep(soft, -soft, cast_) / (1.0 + 0.22 * s);
  return 1.0 - U.seat.w * (1.0 - (1.0 - k) * (1.0 - c));
}

// ------------------------------------------------------------------------------------------------ the desk
constant float clock_desk_reach = 64.0;
struct clock_DeskOut { float4 pos [[position]]; float z; };
vertex clock_DeskOut clock_desk_map_vs(const device clock_Vert* V [[buffer(0)]], uint vid [[vertex_id]]) {
  clock_Vert v = V[vid];
  clock_DeskOut o;
  o.pos = float4(int(v.pos.w + 0.5) == 0 ? v.pos.xy / clock_desk_reach : float2(9.0), 0.5, 1.0); o.z = v.pos.z;
  return o;
}
fragment float4 clock_desk_map_fs(clock_DeskOut in [[stage_in]]) { return in.z > -2.55 ? 1.0 : 0.0; }

// The leather the watch lies on: a fine soft grain, the light of the window's panes lying across it on both sides of the watch,
// and the shadow of whatever stands there (seen from above once, and blurred).
inline float3 clock_leather(float3 P, float3 V, float px, constant clock_U& U, texturecube<float> room, texture2d<float> desk) {
  float2 p = P.xy;
  // pebbled leather: small cushions with creases where two of them meet
  float2 q = p * 3.6, d1 = 0.0, d2 = 0.0; float m1 = 9.0, m2 = 9.0;
  q += 0.30 * float2(vnoise(p * 1.3), vnoise(p * 1.3 + 9.0));
  int2 id = int2(floor(q));
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
    int2 c = id + int2(i, j);
    float2 d = float2(c) + 0.5 + 0.8 * (float2(hash2i(c), hash2i(c + 71)) - 0.5) - q; float m = dot(d, d);
    if (m < m1) { m2 = m1; d2 = d1; m1 = m; d1 = d; } else if (m < m2) { m2 = m; d2 = d; }
  }
  float fine = sstep(0.12, 0.04, px), rim = sqrt(m2) - sqrt(m1), crease = sstep(0.55, 0.0, rim) * fine;
  float3 n = normalize(float3((d2 / sqrt(m2) - d1 / sqrt(m1)) * (0.17 * crease), 1.0));
  float2 uv = float2(p.x, -p.y) / (2.0 * clock_desk_reach) + 0.5, to = float2(-0.45, 0.80) / (2.0 * clock_desk_reach) * float2(1.0, -1.0);
  float touch = desk.sample(clock_map, uv, level(3.6)).r, cast_ = desk.sample(clock_map, uv + to * 1.6, level(4.2)).r, wide = desk.sample(clock_map, uv + to * 5.0, level(6.0)).r;
  float dark = (1.0 - 0.75 * touch) * (1.0 - 0.60 * cast_) * (1.0 - 0.55 * wide);
  // two tall panes of light on either side
  q = float2(abs(p.x) - 29.0, p.y + 1.0);
  q = float2(q.x * 0.90 + q.y * 0.44, q.y * 0.90 - q.x * 0.44);
  float lit = 0.0;
  for (int k = 0; k < 2; k++) lit += clock_pane(q, float2(-5.6 + 11.2 * float(k), 0.0), float2(4.9, 30.0), 1.1);
  lit *= 1.0 - 0.8 * clock_pane(q, float2(0.0, 3.0), float2(20.0, 0.35), 1.0);
  float3 sun = normalize(float3(-0.45, 0.80, 0.62));
  float key = saturate(dot(n, sun)) / 0.62;
  float3 light = U.window.col.rgb * (0.05 + 0.42 * lit) * key + U.sky.rgb * 0.30 + U.lamp.rgb * (0.16 + 0.55 * U.info.z) + U.fill.rgb * 0.24;
  float3 c = float3(0.074, 0.046, 0.033) * (1.0 - 0.22 * crease * crease) * (0.90 + 0.2 * vnoise(p * 0.8)) * light;
  c *= mix(0.36, 1.0, sstep(15.0, 27.0, abs(p.x)));      // darker round the watch
  float3x3 turn = float3x3(U.turn[0].xyz, U.turn[1].xyz, U.turn[2].xyz);
  float3 R = reflect(-V, n);
  float3 sheen = room.sample(clock_soft, turn * R, level(4.6)).rgb;
  c += (sheen.r * U.sky.rgb + sheen.g * U.lamp.rgb + sheen.b * U.fill.rgb + U.window.col.rgb * lit * 0.30 * pow(saturate(dot(R, sun)), 6.0))
     * (0.030 + 0.25 * pow(1.0 - saturate(dot(n, V)), 5.0));
  return c * dark;
}

// ------------------------------------------------------------------------------------------------ the moon's face
// As an engraver cuts it: the seas laid a step deeper, the craters as small ringed bowls. q: from its middle to its rim is 1.
// x: how high the gold is there, y: how much of a sea it is.
inline float2 clock_moonface(float2 q, float soft) {
  const float4 seas[9] = { float4(-0.30, 0.46, 0.27, 0.23), float4(0.24, 0.42, 0.17, 0.15), float4(0.42, 0.14, 0.22, 0.17), float4(0.74, 0.30, 0.08, 0.12), float4(0.64, -0.12, 0.10, 0.17),
                           float4(0.42, -0.25, 0.08, 0.08), float4(-0.60, 0.16, 0.18, 0.30), float4(-0.22, -0.27, 0.22, 0.14), float4(-0.54, -0.38, 0.10, 0.10) };
  const float3 pits[12] = { float3(-0.10, -0.68, 0.085), float3(-0.27, 0.13, 0.065), float3(-0.56, 0.10, 0.045), float3(0.17, -0.50, 0.070), float3(0.36, -0.62, 0.055), float3(-0.38, -0.66, 0.050),
                            float3(0.08, -0.82, 0.045), float3(0.05, -0.14, 0.055), float3(0.12, -0.31, 0.045), float3(-0.10, 0.78, 0.050), float3(0.52, 0.66, 0.050), float3(0.62, -0.45, 0.050) };
  float d = 1.0;
  for (int k = 0; k < 9; k++) {
    float e = (length((q - seas[k].xy) / seas[k].zw) - 1.0) * min(seas[k].z, seas[k].w), h = saturate(0.5 + 0.5 * (d - e) / 0.07);
    d = mix(d, e, h) - 0.07 * h * (1.0 - h);
  }
  d += (vnoise(q * 9.0 + 4.0) - 0.5) * 0.075;
  float sea = sstep(soft, -soft, d), high = -0.020 * sea;
  for (int k = 0; k < 12; k++) {
    float r = length(q - pits[k].xy) / pits[k].z, w = max(0.22, soft / pits[k].z), ring = (r - 1.0) / w;
    high += pits[k].z * (0.20 * exp(-ring * ring) - 0.16 * sstep(1.0, 0.2, r)) * min(1.0, 0.22 / w);
    sea *= sstep(0.95, 1.25, r);
  }
  return float2(high, sea);
}
// Drawn once: which way the gold leans there (xy), and how dark it is (z): the seas are hatched with fine lines.
kernel void clock_moon_bake(texture2d<float, access::write> out [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  float2 q = (float2(id) + 0.5) / float2(out.get_width(), out.get_height()) * 2.0 - 1.0; q.y = -q.y;
  const float e = 0.006, soft = 0.012;
  float2 here = clock_moonface(q, soft), up = float2(clock_moonface(q + float2(e, 0.0), soft).x, clock_moonface(q + float2(0.0, e), soft).x) - here.x;
  out.write(float4(clamp(up / e * 0.8, -1.0, 1.0), here.y * (0.42 + 0.13 * cos(q.y * 150.0)), 0.0), id);
}

// ------------------------------------------------------------------------------------------------ all of it together
inline float3 clock_shade(clock_Out in, constant clock_U& U, constant clock_Metal* mats, texturecube<float> room, texture2d<float> brush,
                          texture2d<float> above, texture2d<float> spots, texture2d<float> desk, texture2d<float> moon) {
  constant clock_Metal& M = mats[in.mat];
  float3 P = in.p, V = U.eye.xyz - P, n = normalize(in.n);
  float far = length(V), px = far * U.info.w;
  V /= far;
  if (in.mat == CM_BENCH) return clock_leather(P, V, px, U, room, desk) * (1.0 - U.ring.z);
  int finish = int(M.col.w + 0.5);
  float st = M.how.x, sb = M.how.y, ridge = 1.0;
  float3 t;
  if (finish != CF_POLISHED && in.uv.z < -0.5 && n.z > 0.95) {
    float2 slope = n.xy / n.z, dir, lean;
    if (finish == CF_PERLAGE) {
      float4 q = spots.sample(clock_tile, P.xy / (clock_spot_gap * float(clock_spot_n)), level(log2(max(px * 237.0, 1.0))));
      float same = length(q.zw);                // near 0 where many spots share a pixel: plain satin
      dir = normalize(q.z >= 0.0 ? float2(same + q.z, q.w) : float2(q.w, same - q.z) + 1e-5);
      lean = q.xy * 0.25;
      st = mix(sb, st, same);
    } else {
      clock_Grain g;
      switch (finish) {
        case CF_STRIPES: g = clock_stripes(P.xy); break;
        case CF_TURNED: g = clock_turned(in.uv.xy); break;
        case CF_SNAIL: g = clock_snail(in.uv.xy); break;
        default: g.dir = float2(1, 0); g.lean = 0.0; g.uv = in.uv.xy * 0.25; g.fine = 128.0; g.seam = 1.0;
      }
      float line = brush.sample(clock_tile, g.uv, level(log2(max(px * g.fine, 1.0)))).r - 0.5;
      lean = g.lean + float2(-g.dir.y, g.dir.x) * (line * M.how.z); dir = g.dir;
      if (finish >= CF_TURNED || finish == CF_STRAIGHT) {    // these turn with their part
        dir = float2(dir.x * in.turn.x - dir.y * in.turn.y, dir.x * in.turn.y + dir.y * in.turn.x);
        lean = float2(lean.x * in.turn.x - lean.y * in.turn.y, lean.x * in.turn.y + lean.y * in.turn.x);
      }
      ridge = sstep(0.0, 0.006 + px * 1.6, g.seam);
    }
    n = normalize(float3(lean + slope, 1.0));
    t = normalize(float3(dir, 0.0) - n * dot(dir, n.xy));
  } else {
    t = normalize(float3(-n.y, n.x, 0.0) + float3(1e-4, 0.0, 0.0));
  }
  float dark = 0.0;
  if (in.mat == CM_MOON) {
    float2 q = in.uv.xy * (in.uv.w / 0.62);
    float4 face = moon.sample(clock_soft, float2(q.x, -q.y) * 0.5 + 0.5, level(log2(max(px * 826.0, 1.0))));
    float2 up = face.xy * in.uv.w; dark = face.z;
    n = normalize(n - float3(up.x * in.turn.x - up.y * in.turn.y, up.x * in.turn.y + up.y * in.turn.x, 0.0));
  }
  float3 b = cross(n, t);
  // where the surface bends within a pixel its highlight widens, which keeps small edges from sparkling
  float3 dx = dfdx(in.n), dy = dfdy(in.n);
  float bend = min(0.3 * (dot(dx, dx) + dot(dy, dy)), 0.05);
  st = sqrt(st * st + bend); sb = sqrt(sb * sb + bend);
  float3 R = reflect(-V, n);
  float3x3 turn = float3x3(U.turn[0].xyz, U.turn[1].xyz, U.turn[2].xyz);
  float3 g;
  if (sb > st * 1.6) {                          // brushed: a fan of mirrors, side by side across the grain
    float lod = clamp(log2(max(st * 1.4, sb * 0.5) * 50.0), 0.0, 6.0);
    g = room.sample(clock_soft, turn * R, level(lod)).rgb * 0.44;
    for (int k = -1; k <= 1; k += 2) g += room.sample(clock_soft, turn * reflect(-V, normalize(n + b * (sb * 1.15 * float(k)))), level(lod)).rgb * 0.28;
  } else {
    g = room.sample(clock_soft, turn * R, level(clamp(log2(sqrt(st * sb) * 50.0), 0.0, 6.0))).rgb;
  }
  float3 L = g.r * U.sky.rgb + g.g * U.lamp.rgb + g.b * U.fill.rgb;
  L += U.window.col.rgb * clock_window(P, V, n, R, t, b, st, sb, U.window);
  L += U.second.col.rgb * clock_window(P, V, n, R, t, b, st, sb, U.second);
  float3 lit = U.sky.rgb * 0.16 + U.lamp.rgb * 0.10 + U.fill.rgb * 0.10 + U.window.col.rgb * 0.035;
  float4 over = clock_above(P, R, sqrt(st * sb), lit, U, above);
  float nv = saturate(dot(n, V));
  float3 col = M.col.rgb;
  // by moonlight blued steel is all but black
  if (in.mat == CM_BLUED || in.mat == CM_BLUEDS || in.mat == CM_SPRING) col = mix(col, float3(0.075, 0.10, 0.155), 0.85 * U.info.z);
  float3 F = col + (1.0 - col) * pow(1.0 - nv, 5.0);
  float3 c = (min(L, 4.0) * over.w + over.rgb) * F;
  c = mix(col * lit * over.w * 1.2, c, ridge);

  // what is not metal
  float3 from = normalize(U.window.at.xyz - P);
  float3 soak = U.window.col.rgb * (saturate(dot(n, from) * 0.7 + 0.3) * 0.20) + U.sky.rgb * 0.24 + U.lamp.rgb * 0.12 + U.fill.rgb * 0.12;
  switch (in.mat) {
    case CM_LUME: {
      // a bed of paint, a little higher in its middle, with the grain of the powder in it
      float dome = in.uv.z < -0.5 ? 1.0 : sqrt(max(1.0 - 0.75 * in.uv.z * in.uv.z, 0.0));
      float grain = 1.0 + (0.10 * (vnoise(in.uv.xy * 36.0) - 0.5) + 0.03 * (vnoise(in.uv.xy * 11.0 + 9.0) - 0.5)) * sstep(0.03, 0.012, px);
      c = (c * 0.35 + float3(0.74, 0.72, 0.61) * soak * (0.72 + 0.28 * dome)) * grain;
      c += float3(0.62, 0.88, 0.75) * (U.info.y * (0.45 + 0.55 * dome) * (2.0 * grain - 1.0));
      break; }
    case CM_PRINT: c = c * 0.35 + float3(0.62, 0.61, 0.56) * soak; break;
    case CM_ENAMEL: {
      // aventurine: deep blue glass full of copper flakes, too fine to see until one is very near
      float shade = 0.5 + 0.5 * over.w;
      c = c * (1.0 - 0.8 * U.ring.z) + float3(0.006, 0.024, 0.15) * soak * shade * (1.0 - 0.93 * U.ring.z);
      float flakes = 0.0;
      for (int k = 0; k < 2; k++) {
        float cell = k == 0 ? 0.075 : 0.034;
        float2 q = in.uv.xy / cell + float(k) * 17.3; int2 id = int2(floor(q));
        // as the view comes near they stay as small as stars, and go out one by one
        float h = hash2i(id), r = min(cell * (0.07 + 0.10 * hash2i(id + 91)), px * (1.1 + 1.3 * hash2i(id + 53)));
        float2 o = (fract(q) - 0.5 - 0.6 * (float2(hash2i(id + 7), hash2i(id + 31)) - 0.5)) * cell;
        flakes += step(h, 0.5) * sstep(r + px * 0.6, max(r - px * 0.6, 0.0), length(o)) * sstep(0.9, 1.7, r / px) * (0.3 + 2.2 * h) * sstep(0.0, 0.25, 1.25 * hash2i(id + 5) + 0.02 - U.ring.z);
      }
      c += float3(1.0, 0.72, 0.42) * flakes * soak * 0.9;
      break; }
    case CM_MOON: {
      c = c * (0.85 - 0.75 * dark) + float3(0.86, 0.72, 0.46) * soak * (0.55 + 0.45 * saturate(dot(n, from) * 1.5)) * (1.35 - 1.30 * dark) * (0.55 + 0.45 * over.w);
      break; }
    case CM_GOLD: c += M.col.rgb * soak * 0.10; break;
    case CM_STAR: c = (c + M.col.rgb * soak * 0.30) * (1.0 - U.ring.z); break;
    case CM_GONG: c += M.col.rgb * soak * 0.42; break;
    case CM_BUGRED: {
      float2 q = float2(abs(in.uv.x), in.uv.y);
      float2 spots[4] = { float2(0.0, 0.58), float2(0.46, 0.22), float2(0.26, -0.34), float2(0.60, -0.50) };
      float ink = 0.0;
      for (int k = 0; k < 4; k++) ink = max(ink, sstep(0.19, 0.165, length(q - spots[k])));
      ink = max(ink, sstep(0.028, 0.012, q.x));
      c = c * 0.9 + mix(float3(0.80, 0.045, 0.02), float3(0.01), ink) * soak * 1.6;
      break; }
    case CM_BUGBLACK: c += float3(0.010, 0.010, 0.012) * soak; break;
    case CM_BUGWING: c = c * 0.5 + float3(0.20, 0.15, 0.10) * soak * 0.7; break;
    case CM_RUBY: {
      // a ruby is lit from within: the light gathers on the side away from the window
      float2 o = normalize(in.uv.xy + 1e-4);
      float glow = saturate(0.5 - 0.5 * dot(o, normalize(from.xy + 1e-3)));
      c += float3(0.95, 0.020, 0.075) * soak * (0.25 + 1.5 * glow * glow) * (0.3 + 0.7 * over.w);
      break; }
    default: break;
  }
  // what lies deep in the watch gets less light, least of all close to the bridges and under the wheels
  if (P.z < 1.25) {
    float4 roof = above.sample(clock_map, float2(0.5 + P.x / (2.0 * clock_reach), 0.5 - P.y / (2.0 * clock_reach)), level(P.z < 0.06 ? 4.6 : 5.0));
    c *= (1.0 - 0.62 * roof.g) * (1.0 - 0.35 * roof.b) * (P.z < 0.06 ? 1.0 - 0.45 * roof.r : 1.0);
  }
  c *= clock_sat_on(P, U);
  c *= 1.0 - 0.97 * sstep(0.35, 1.0, U.ring.z);
  return min(c, 6.0);
}
fragment float4 clock_fs(clock_Out in [[stage_in]], constant clock_U& U [[buffer(2)]], constant clock_Metal* mats [[buffer(4)]],
                         texturecube<float> room [[texture(0)]], texture2d<float> brush [[texture(1)]], texture2d<float> above [[texture(2)]],
                         texture2d<float> spots [[texture(3)]], texture2d<float> desk [[texture(4)]], texture2d<float> moon [[texture(5)]]) {
  return float4(clock_shade(in, U, mats, room, brush, above, spots, desk, moon), 1.0);
}
// While leaving: a hand that the view passes close by on its way down melts away. (Apart, because a shader that may drop
// pixels keeps the graphics chip from skipping what is hidden.)
fragment float4 clock_melt_fs(clock_Out in [[stage_in]], constant clock_U& U [[buffer(2)]], constant clock_Metal* mats [[buffer(4)]],
                              texturecube<float> room [[texture(0)]], texture2d<float> brush [[texture(1)]], texture2d<float> above [[texture(2)]],
                              texture2d<float> spots [[texture(3)]], texture2d<float> desk [[texture(4)]], texture2d<float> moon [[texture(5)]]) {
  float far = length(U.eye.xyz - in.p);
  if (far < 2.6 && in.p.z > 2.0 && fract(52.9829189 * fract(dot(floor(in.pos.xy), float2(0.06711056, 0.00583715)))) > sstep(1.5, 2.6, far)) discard_fragment();
  return float4(clock_shade(in, U, mats, room, brush, above, spots, desk, moon), 1.0);
}

// ------------------------------------------------------------------------------------------------ the mascot on its seat
// The shadow of the hands on its felt: from every spot back along the light to where the hands turn, on the map seen from above.
fragment float4 clock_shade_fs(MOut in [[stage_in]], constant clock_U& U [[buffer(5)]], constant float4x4& back [[buffer(6)]], texture2d<float> above [[texture(2)]]) {
  float3 p = (back * float4(in.wpos, 1.0)).xyz;
  float h = max(4.1 - p.z, 0.0);
  float2 q = (p.xy - U.sit.zw * h) / (2.0 * clock_reach);
  float dark = above.sample(clock_map, float2(0.5 + q.x, 0.5 - q.y), level(0.8 + 0.7 * min(h, 2.5))).a;
  return float4(0.0, 0.0, 0.0, 0.70 * dark);
}

// ------------------------------------------------------------------------------------------------ the visitor
vertex clock_Out clock_bug_vs(const device clock_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant clock_U& U [[buffer(2)]],
                              constant float4x4* parts [[buffer(3)]]) {
  clock_Vert v = V[vid];
  constant float4x4& M = parts[int(v.pos.w + 0.5)];
  clock_Out o;
  o.p = (M * float4(v.pos.xyz, 1.0)).xyz;
  o.n = normalize((M * float4(v.nrm.xyz, 0.0)).xyz);
  o.mat = int(v.nrm.w + 0.5); o.uv = v.uv; o.turn = float2(1, 0);
  o.pos = U.clip * float4(o.p, 1.0);
  return o;
}

// ------------------------------------------------------------------------------------------------ dust in the light
struct clock_DustOut { float4 pos [[position]]; float2 q; float3 col [[flat]]; };
vertex clock_DustOut clock_dust_vs(uint vid [[vertex_id]], uint id [[instance_id]], constant Cam& C [[buffer(1)]], constant clock_U& U [[buffer(2)]],
                                   constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  float4 h = float4(hash3i(int3(id, 1, 0), 3u), hash3i(int3(id, 2, 0), 3u), hash3i(int3(id, 3, 0), 3u), hash3i(int3(id, 4, 0), 3u));
  float t = U.eye.w;
  // they sink slowly in the still air and wander; each comes back at the top
  float life = fract(h.z - t * (0.006 + 0.006 * h.w));
  float3 p = float3((h.x - 0.55) * 24.0, (h.y - 0.45) * 17.0, 2.6 + 9.0 * life);
  p.xy += float2(sin(t * 0.11 + h.w * 40.0), cos(t * 0.09 + h.x * 40.0)) * 0.7;
  float4 clip = stir_sweep(U.clip * float4(p, 1.0), D, flow, 0.9);
  // only those in the beam of the window light up
  float3 beam = normalize(U.window.at.xyz - float3(-1.0, 1.5, 2.0));
  float3 o = p - float3(-1.0, 1.5, 2.0); o -= beam * dot(o, beam);
  float lit = exp(-dot(o, o) * 0.022) * sstep(0.0, 0.15, life) * sstep(1.0, 0.85, life) * (0.55 + 0.45 * sin(t * (0.3 + 0.5 * h.w) + h.y * 50.0));
  float size = (1.0 + 1.6 * h.w * h.w) * C.viewport.y / 1080.0;
  clock_DustOut v;
  v.q = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  clip.xy += v.q * size * 2.0 / C.viewport.xy * clip.w;
  v.pos = clip;
  v.col = (U.window.col.rgb + 0.15 * U.sky.rgb) * (0.13 * lit * (1.0 - U.ring.z));
  return v;
}
fragment float4 clock_dust_fs(clock_DustOut in [[stage_in]]) {
  float k = saturate(1.0 - dot(in.q, in.q));
  return float4(in.col * k * k, 0.0);
}

// The night sky into which the enamel turns as one leaves.
fragment float4 clock_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant clock_U& U [[buffer(2)]]) {
  float3 d = viewRay(in.ndc, C);
  float3 s = starField(d, 90.0, C.camPos.w, 0.10, 1.2, C.viewport.w) + starField(d, 170.0, C.camPos.w, 0.12, 0.5, C.viewport.w);
  return float4((s + float3(0.0020, 0.0032, 0.0075)) * sstep(0.25, 1.0, U.ring.z), 0.0);
}

fragment float4 clock_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant clock_U& U [[buffer(2)]]) {
  float3 d = viewRay(in.ndc, C);
  return float4(U.fill.rgb * mix(0.02, 0.10, sstep(-0.6, 0.4, d.y)), 1.0);
}
