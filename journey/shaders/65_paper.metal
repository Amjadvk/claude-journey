// Clawper — Paper Valley: a deep box of cut paper sheets with a lamp behind them (Paper.swift).
//
// Every sheet and every moving part is a flat piece of paper at its own distance. Its outline is a page of distances to the
// cut edge, and a coarser page says how light or dark the paper is there (both made from drawings by PaperPress.swift), so
// edges stay sharp at any size. Each frame:
//   1. all pieces are drawn small, one slice for each sheet of the box: where is there paper (paper_shade_*)
//   2. for every sheet: how much of the lamp and of the room's light gets past the others to it (paper_light)
//   3. the picture: whole cells first, then the cells an edge runs through, back to front (paper_whole_fs, paper_edge_fs)
// "Art units": half the screen's height as seen from the resting eye, the same on every sheet. x right, y up.

constexpr sampler paper_near(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler paper_wrap(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));

struct paper_Part {
  float4 at;      // xy where its pin is on its sheet (art units), z distance from the eye, w size
  float4 turn;    // cos, sin, 1 or -1 when mirrored, w where on the fibre texture it was cut from
  float4 pin;     // xy the pin on its page (texels), z the page, w texels to an art unit
  float4 look;    // x its sheet in the light, y the kind of paper, z how solid it is in the light, w lighter or darker
  float4 page;    // x the last row of its drawing: below it the paper goes on as it is, y the light slice it throws its shadow from
};
struct paper_Cell { uint part; packed_short4 box; };     // left, top, right, bottom on the page, from the pin (texels)

struct paper_U {
  float4 view;       // x the resting eye's tan(half the view), y sheets, z thickness of the card (world), w seconds
  float4 region;     // xy the middle of what the light slices cover (art units), zw half its size
  float4 lamp;       // xy the lamp (world), z how far behind the glass, w its radius
  float4 lampCol;    // rgb, w how far its light reaches (world)
  float4 key;        // xy which way the light in the room comes from: how far a shadow is thrown (art units) for a gap that is wide open
  float4 keyCol;     // rgb, w how far the lamp is turned up
  float4 amb;        // rgb, w where across the sky the sun or the moon hangs (art units)
  float4 warm;       // rgb the light of windows and lanterns, w how many there are
  float4 info;       // x the first sheet behind the lamp, y windows on the desktop, z width / height of the screen, w how far in front of the eye the windows hang
  float4 seat;       // the mascot: xy the middle of its bottom (art units), z its width, w how much it is there
  float4 here;       // x how far along the box this screen looks (art units), y how far it is round the ring, z -1 when the valley is the other way round, w how brightly the stars shine
  float4 sits;       // the mascot: xy cos and sin of how far it is turned, z how steeply what it sits on is seen (its height over its depth)
  float4 sheet[16];  // (the last one: what stands close before a sheet, see paper_light) x distance, y 1 / half height there (world), z how much lamp light is let through
  float4 lights[16]; // xy (world), z distance, w power
  float4 paper[32];  // the colour of each kind of paper in full light, w of the first one: how far away the mascot is, of the second: how high the sun or the moon hangs, of the third: how brightly the nearest cut edges shine
  float4 glow[32];   // the lamp's light once through it
  float4 stuff[32];  // x how opaque, y how torn its edges are (0 cut clean), z its own light, w 0 none, 1 lit from inside, 2 light on water
};

// ------------------------------------------------------------------ the press: from a drawing to distances
struct paper_PressU { int2 from; int2 size; int stride; int page; int step; int pad; };

inline float paper_ink(const device uchar* D, int2 p, constant paper_PressU& U) {
  return float(D[p.y * U.stride + p.x]) * (1.0 / 255.0);
}
// how far the edge is from the middle of a texel that is covered this much, looking along g
inline float paper_edgeAt(float2 g, float a) {
  float2 q = abs(g);
  if (q.x < 1e-4 || q.y < 1e-4) return 0.5 - a;
  if (q.x < q.y) q = q.yx;
  float a1 = 0.5 * q.y / q.x;
  if (a < a1) return 0.5 * (q.x + q.y) - sqrt(2.0 * q.x * q.y * a);
  if (a < 1.0 - a1) return (0.5 - a) * q.x;
  return -0.5 * (q.x + q.y) + sqrt(2.0 * q.x * q.y * (1.0 - a));
}
// texels an edge runs through: the edge's direction and place; and every texel's first guess at the nearest one
kernel void paper_edges(const device uchar* D [[buffer(0)]], constant paper_PressU& U [[buffer(1)]],
                        texture2d<float, access::write> edge [[texture(0)]], texture2d<int, access::write> seed [[texture(1)]],
                        uint2 id [[thread_position_in_grid]]) {
  int2 p = U.from + int2(id), lim = int2(U.stride) - 1;
  float c[9];
  for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++) c[j * 3 + i] = paper_ink(D, clamp(p + int2(i - 1, j - 1), int2(0), lim), U);
  float a = c[4];
  bool on = (a > 0.002 && a < 0.955) || (a >= 0.955 && min(min(c[1], c[3]), min(c[5], c[7])) < 0.002)
         || (a <= 0.002 && max(max(c[1], c[3]), max(c[5], c[7])) > 0.955);
  float2 g = float2(c[2] + 1.414 * c[5] + c[8] - c[0] - 1.414 * c[3] - c[6], c[6] + 1.414 * c[7] + c[8] - c[0] - 1.414 * c[1] - c[2]);
  float l = length(g);
  float2 n = l > 1e-3 ? g / l : float2(0.0);
  float s = l > 1e-3 ? paper_edgeAt(n, a) : 0.0;
  edge.write(on ? float4(n, s * 0.5, l > 1e-3 ? 1.0 : a * 0.5) : float4(0.0), id);
  seed.write(on ? int4(0) : int4(100), id);
}
// distance from a texel, `v` away from an edge texel, to that little stretch of edge
inline float paper_toEdge(float2 v, float4 e) {
  if (e.w < 0.99) return max(0.0, length(v) - e.w);       // a sliver thinner than a texel
  float2 u = v - e.xy * (e.z * 2.0);
  float across = dot(u, e.xy), along = abs(dot(u, float2(-e.y, e.x)));
  return length(float2(across, max(along - 0.6, 0.0)));
}
kernel void paper_jump(texture2d<int> from [[texture(0)]], texture2d<int, access::write> to [[texture(1)]],
                       texture2d<float> edge [[texture(2)]], constant paper_PressU& U [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
  int2 p = int2(id), best = int2(100), lim = int2(from.get_width(), from.get_height()) - 1;
  float bd = 1e9;
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
    int2 q = p + int2(i, j) * U.step;
    if (any(q < 0) || any(q > lim)) continue;
    int2 s = from.read(uint2(q)).xy;
    if (s.x > 60) continue;
    int2 at = q + s;
    if (any(at < 0) || any(at > lim)) continue;
    float d = paper_toEdge(float2(p - at), edge.read(uint2(at)));
    if (d < bd) { bd = d; best = at - p; }
  }
  to.write(any(abs(best) > 60) ? int4(100) : int4(best, 0, 0), id);
}
// 0.5 on the cut, less inside the paper, more outside: 8 texels each way
kernel void paper_distance(const device uchar* D [[buffer(0)]], constant paper_PressU& U [[buffer(1)]],
                           texture2d<int> seed [[texture(0)]], texture2d<float> edge [[texture(1)]],
                           texture2d_array<float, access::write> page [[texture(2)]], uint2 id [[thread_position_in_grid]]) {
  int2 p = U.from + int2(id) + U.pad;      // the block was made a little larger all round
  if (any(int2(id) >= U.size) || any(p >= U.stride)) return;
  uint2 b = id + uint(U.pad);
  int2 s = seed.read(b).xy;
  bool in = paper_ink(D, p, U) > 0.5;
  float d = 8.0;
  if (s.x < 60) d = min(8.0, paper_toEdge(float2(-s), edge.read(uint2(int2(b) + s))));
  page.write(float4(0.5 + (in ? -d : d) * (1.0 / 16.0), 0.0, 0.0, 1.0), uint2(p), uint(U.page));
}
// how much of each 4 x 4 texels is paper (for the shadows)
kernel void paper_lace(const device uchar* D [[buffer(0)]], constant paper_PressU& U [[buffer(1)]],
                       texture2d_array<float, access::write> lace [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
  float a = 0.0;
  for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) a += paper_ink(D, int2(id) * 4 + int2(i, j), U);
  lace.write(float4(a / 16.0, 0.0, 0.0, 1.0), id, uint(U.page));
}
// The paper itself: its fibres were drawn in (from the drawing), tooth and cloudy thickness come from noise that repeats.
inline float paper_tile(float2 p, int n, uint salt) {     // value noise that repeats every n cells
  float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  int2 a = int2(i) % n, b = (int2(i) + 1) % n;
  float v00 = hash3i(int3(a.x, a.y, 0), salt), v10 = hash3i(int3(b.x, a.y, 0), salt), v01 = hash3i(int3(a.x, b.y, 0), salt), v11 = hash3i(int3(b.x, b.y, 0), salt);
  return mix(mix(v00, v10, u.x), mix(v01, v11, u.x), u.y);
}
inline float paper_height(const device uchar* D, int2 p, int n) {
  int2 q = ((p % n) + n) % n;
  float2 uv = (float2(q) + 0.5) / float(n);
  float fib = float(D[q.y * n + q.x]) * (1.0 / 255.0);
  float tooth = paper_tile(uv * 96.0, 96, 5u) * 0.6 + paper_tile(uv * 170.0, 170, 9u) * 0.4;
  float fine = paper_tile(uv * 340.0, 340, 3u);
  return fib * 0.9 + tooth * 1.0 + fine * 0.28;
}
kernel void paper_fibres(const device uchar* D [[buffer(0)]], texture2d<float, access::write> out [[texture(0)]],
                         uint2 id [[thread_position_in_grid]]) {
  int n = int(out.get_width());
  int2 p = int2(id);
  float2 uv = (float2(id) + 0.5) / float(n);
  float hx = paper_height(D, p + int2(1, 0), n) - paper_height(D, p - int2(1, 0), n);
  float hy = paper_height(D, p + int2(0, 1), n) - paper_height(D, p - int2(0, 1), n);
  float cloud = paper_tile(uv * 9.0, 9, 21u) * 0.35 + paper_tile(uv * 21.0, 21, 22u) * 0.35 + paper_tile(uv * 47.0, 47, 23u) * 0.3;
  float fib = float(D[id.y * uint(n) + id.x]) * (1.0 / 255.0);
  float2 g = clamp(float2(hx, -hy) * 0.8, -1.0, 1.0);       // y up
  out.write(float4(g * 0.5 + 0.5, paper_height(D, p, n) / 2.18, saturate(cloud * 0.85 + fib * 0.35)), id);
}

// ------------------------------------------------------------------ where a piece is
// x on this screen, of something that stands still in the valley: the short way round the ring
inline float paper_along(float x, constant paper_U& U) { x = x * U.here.z - U.here.x; return x - U.here.y * round(x / U.here.y); }
struct paper_Spot { float2 art; float2 tex; float2 local; };
inline paper_Spot paper_spot(uint vid, const device paper_Part* P, const device paper_Cell* K, thread uint& part) {
  const uint2 corner[6] = { uint2(0, 1), uint2(2, 1), uint2(2, 3), uint2(0, 1), uint2(2, 3), uint2(0, 3) };
  paper_Cell c = K[vid / 6];
  part = c.part;
  const device paper_Part& p = P[c.part];
  short4 b = short4(c.box);
  uint2 k = corner[vid % 6];
  float2 t = float2(b[k.x], b[k.y]);
  paper_Spot s;
  s.tex = p.pin.xy + t;
  s.tex.y = min(s.tex.y, p.page.x);
  s.local = float2(t.x, -t.y) / p.pin.w;
  float2 q = s.local * p.at.w * float2(p.turn.z, 1.0);
  s.art = p.at.xy + float2(q.x * p.turn.x - q.y * p.turn.y, q.x * p.turn.y + q.y * p.turn.x);
  return s;
}

// ------------------------------------------------------------------ 1. where there is paper, sheet by sheet, small
struct paper_SOut { float4 pos [[position]]; float2 uv; float solid [[flat]]; uint page [[flat]]; uint slice [[render_target_array_index]]; };
vertex paper_SOut paper_shade_vs(uint vid [[vertex_id]], const device paper_Part* P [[buffer(0)]], const device paper_Cell* K [[buffer(1)]],
                                 constant paper_U& U [[buffer(2)]]) {
  uint i;
  paper_Spot s = paper_spot(vid, P, K, i);
  paper_SOut o;
  o.pos = float4((s.art - U.region.xy) / U.region.zw, 0.0, 1.0);
  if (P[i].look.z <= 0.0) o.pos = float4(0.0, 0.0, -2.0, 1.0);     // tissue lets the light through: it throws no shadow
  o.uv = s.tex / 4096.0;
  o.page = uint(P[i].pin.z);
  o.solid = P[i].look.z;
  o.slice = uint(P[i].page.y);
  return o;
}
fragment float4 paper_shade_fs(paper_SOut in [[stage_in]], texture2d_array<float> lace [[texture(0)]]) {
  float a = lace.sample(paper_near, in.uv, in.page).r * in.solid;
  return float4(a, 0.0, 0.0, a);
}
fragment float4 paper_shade_whole_fs(paper_SOut in [[stage_in]]) { return float4(in.solid, 0.0, 0.0, in.solid); }

// The mascot stands in the light too: its outline, in its own widths from the middle of its foot (below 0 inside).
inline float paper_body(float2 p) {      // with its arms
  float2 q = abs(p - float2(0.0, 0.33)) - float2(0.40, 0.23);
  float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.10;
  float2 a = abs(float2(abs(p.x) - 0.55, p.y - 0.30)) - 0.05;
  return min(d, length(max(a, 0.0)) - 0.03);
}
// How far a spot is from the body and the legs lying before it, on the ground it sits on (which is seen very flat).
inline float paper_sits(float2 p, constant paper_U& U) {
  float2 g = float2(p.x, -p.y / U.sits.z), l = float2(g.x * U.sits.x - g.y * U.sits.y, g.x * U.sits.y + g.y * U.sits.x);
  float2 q = abs(l - float2(0.0, 0.12)) - float2(0.38, 0.28);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.09;
}
// How far a shadow is thrown over a gap (a share of U.key.xy). It soon grows no further: every shadow stays near what throws it,
// and turns the same way all over the box.
inline float paper_throw(float gap) { return 0.24 * (1.0 - exp(-gap * 1.8)); }

// each next size down, a little blurred, so no blocks show when it is stretched
kernel void paper_soften(texture2d_array<float> from [[texture(0)]], texture2d_array<float, access::write> to [[texture(1)]],
                         uint3 id [[thread_position_in_grid]]) {
  float2 tx = 1.0 / float2(from.get_width(), from.get_height()), uv = (float2(id.xy) * 2.0 + 1.0) * tx;
  float a = 0.0;
  for (int j = -1; j <= 1; j += 2) for (int i = -1; i <= 1; i += 2) a += from.sample(linClamp, uv + float2(i, j) * 0.75 * tx, id.z).r;
  to.write(float4(a * 0.25), id.xy, id.z);
}

// ------------------------------------------------------------------ 2. how much light gets to each sheet
// r: the room's light (shadows of what hangs in front), g: the lamp, b: windows and lanterns, a: how open it is around there
inline float paper_past(texture2d_array<float> S, float2 art, float r, uint k, constant paper_U& U) {
  float2 uv = (art - U.region.xy) / U.region.zw * float2(0.5, -0.5) + 0.5;
  float size = r / U.region.w * 0.5 * float(S.get_height());         // the blur's radius in texels
  float lod = max(0.0, log2(max(size, 1e-3)));
  float2 d = exp2(lod) * 0.6 / float2(S.get_width(), S.get_height());
  return 0.25 * (S.sample(paper_near, uv + d * float2(0.4, 1.0), k, level(lod)).r + S.sample(paper_near, uv + d * float2(-1.0, 0.4), k, level(lod)).r
               + S.sample(paper_near, uv + d * float2(-0.4, -1.0), k, level(lod)).r + S.sample(paper_near, uv + d * float2(1.0, -0.4), k, level(lod)).r);
}
kernel void paper_light(texture2d_array<float> S [[texture(0)]], texture2d_array<float, access::write> out [[texture(1)]],
                        constant paper_U& U [[buffer(2)]], constant Desk& D [[buffer(13)]], uint3 id [[thread_position_in_grid]]) {
  int i = int(id.z), behind = int(U.info.x);
  float2 uv = (float2(id.xy) + 0.5) / float2(out.get_width(), out.get_height());
  float2 art = U.region.xy + (uv - 0.5) * float2(2.0, -2.0) * U.region.zw;
  float Di = U.sheet[i].x;
  float2 w = art / U.sheet[i].y;                 // where that is in the box
  // the card is never quite flat: the gaps between the sheets vary, and the shadows with them
  float bend = 0.40 + 0.28 * vnoise((art + float2(U.here.x, 0.0)) * 1.7 + float(i) * 7.3);      // (and less than they are, so a shadow stays near what throws it)

  // the room's light, from in front: what hangs nearer throws its shadow, further off and softer the larger the gap
  bool close = i == 15;      // the slice of what stands close before a sheet: houses, the boat, the net
  float key = 1.0, open = 1.0, deep = i < 7 || close ? 1.0 : (i < 10 ? 0.86 : 0.75), blur = i < 7 || close ? 1.0 : 1.6;
  int first = close ? 5 : i - 1;
  for (int j = first; j >= max(0, first - 3); j--) {
    float gap = i == 14 ? 0.20 : (Di - U.sheet[j].x) * bend;      // (clouds hang close to the back wall)
    float much = (i == 4 || i == 5) && j > 2 ? 1.0 - 0.6 * smoothstep(-0.35, -0.50, art.y) : 1.0;      // (the tall palm's trunk would lie on the wave behind it as a black chip)
    key *= 1.0 - deep * much * paper_past(S, art + U.key.xy * paper_throw(gap), (0.004 + 0.017 * gap) * blur, uint(j), U);
  }
  if (i == 2 || (i > 5 && i < 11) || i == 13) {
    float gap = i < 8 ? 0.18 : i == 13 ? 0.10 : (Di - 8.1) * bend;
    float much = i == 2 || i == 13 ? 1.0 : i < 8 ? 1.0 - smoothstep(0.12, 0.28, art.y) : 0.6;      // (a lantern's would only blot the tips of the thin palms)
    key *= 1.0 - deep * much * paper_past(S, art + U.key.xy * paper_throw(gap), (0.005 + 0.017 * gap) * blur, 15, U);
    if (i < 8) open = 1.0 - 0.55 * paper_past(S, art, 0.022, 15, U);
    if (i == 13) open = 1.0 - 0.90 * paper_past(S, art, 0.020, 15, U);
  }
  // the mascot shades what stands behind it (what it sits on: see paper_face)
  if (i > 1 && i < 7 && U.seat.w > 0.01) {
    float2 p = (art - U.seat.xy) / U.seat.z, to = U.key.xy / U.seat.z;
    float gap = max(Di - 4.5, 0.0) * bend, soft = 0.08 + 0.10 * gap;
    key *= 1.0 - 0.70 * U.seat.w * (1.0 - smoothstep(-soft * 0.6, soft, paper_body(p + to * paper_throw(gap))));
  }
  // the windows on the desktop hang in front of it all, one more sheet
  int n = int(U.info.y);
  if (n > 0) {
    float away = 1.0 - exp((U.info.w - Di) * 0.3), soft = 0.014 + 0.050 * away;
    float2 q = art + U.key.xy * (0.06 + 0.14 * away);
    float2 at = float2(q.x / U.info.z, -q.y) * 0.5 + 0.5;
    for (int k = 0; k < n; k++) key *= 1.0 - 0.62 * (1.0 - smoothstep(-soft, soft, desk_edge(at, D.rects[k], D.info.w)));
  }
  // what stands close in front takes away light from all sides
  if (i > 0) {
    float gap = (Di - U.sheet[first].x) * bend * U.sheet[first].y;
    open *= 1.0 - 0.6 * paper_past(S, art, gap * 0.35, uint(first), U) - 0.25 * paper_past(S, art, gap * 1.1, uint(first), U);
  }
  // the lamp: from behind through the gaps, or on the front of the sheets that hang behind it
  float lamp = 1.0;
  if (i < behind || close) {
    for (int j = close ? 8 : i + 1; j < min(behind, (close ? 7 : i) + 6); j++) {
      float s = (U.sheet[j].x - Di) * bend / (U.lamp.z - Di);
      float2 q = (w + (U.lamp.xy - w) * s) * U.sheet[j].y;
      lamp *= 1.0 - (1.0 - U.sheet[j].z) * paper_past(S, q, U.lamp.w * s * U.sheet[j].y, uint(j), U);
    }
  } else {
    for (int j = i - 1; j >= behind; j--) {
      float s = (Di - U.sheet[j].x) * bend / (Di - U.lamp.z);
      float2 q = (w + (U.lamp.xy - w) * s) * U.sheet[j].y;
      lamp *= 1.0 - (1.0 - U.sheet[j].z) * paper_past(S, q, U.lamp.w * s * U.sheet[j].y, uint(j), U);
    }
  }
  float2 to = (U.lamp.xy - w) / U.lampCol.w;
  lamp /= 1.0 + dot(to, to);
  // warm light from windows and lanterns: on what stands behind them, and a little through what stands before them
  float warm = 0.0;
  for (int k = 0; k < int(U.warm.w); k++) {
    float4 l = U.lights[k];
    float3 d = float3(w - l.xy, Di - l.z);
    float r2 = dot(d.xy, d.xy) + d.z * d.z * 1.6;
    // (less than none: a house, whose light stays near its walls; a lantern's reaches the leaves around it)
    warm += abs(l.w) * (d.z > -0.05 || close ? 1.0 : 0.30) / (1.0 + r2 * (l.w < 0.0 ? 34.0 : 8.0)) * saturate(1.6 - r2 * (l.w < 0.0 ? 0.8 : 0.35));
  }
  out.write(float4(key, lamp, warm, open), id.xy, id.z);
}

// ------------------------------------------------------------------ 3. the picture
struct paper_Out {
  float4 pos [[position]];
  float2 uv;                    // on the page
  float2 light;                 // on the light slice
  float2 grain;                 // on the fibre texture
  float2 art;
  float2 wall;                  // how far the back of the card shows past its front (page)
  float2 turn [[flat]];         // the page's directions on the screen
  float px [[flat]];            // screen pixels to a texel
  float tone [[flat]];
  uint page [[flat]];
  uint slice [[flat]];
  uint kind [[flat]];
};
vertex paper_Out paper_vs(uint vid [[vertex_id]], const device paper_Part* P [[buffer(0)]], const device paper_Cell* K [[buffer(3)]],
                          constant Cam& C [[buffer(1)]], constant paper_U& U [[buffer(2)]]) {
  uint i;
  paper_Spot s = paper_spot(vid, P, K, i);
  const device paper_Part& p = P[i];
  float h = p.at.z * U.view.x;                     // half the view's height at that distance (world)
  float3 w = float3(s.art * h, -p.at.z);
  paper_Out o;
  o.pos = C.viewProj * float4(w, 1.0);
  o.uv = s.tex / 4096.0;
  o.art = s.art;
  o.light = (s.art - U.region.xy) / U.region.zw * float2(0.5, -0.5) + 0.5;
  o.grain = s.local * p.at.w * h * 0.62 + float2(p.turn.w, p.turn.w * 1.7);
  float2 ray = (w.xy - C.camPos.xy) / max(0.05, p.at.z + C.camPos.z);
  float2 d = ray * U.view.z * (p.look.x < 1.5 ? 0.5 : 1.0) / h * p.pin.w / p.at.w;      // the back face seen past the front, in texels, before the turn
  o.wall = float2((d.x * p.turn.x + d.y * p.turn.y) * p.turn.z, d.x * p.turn.y - d.y * p.turn.x) / 4096.0;
  o.turn = float2(p.turn.x, p.turn.y) * float2(p.turn.z, 1.0);
  o.px = p.at.w / p.pin.w * h / max(0.05, p.at.z + C.camPos.z) * C.viewport.z * C.viewport.y * 0.5;
  o.tone = p.look.w;
  o.page = uint(p.pin.z);
  o.slice = uint(p.look.x);
  o.kind = uint(p.look.y);
  return o;
}

// The paper's face at one point: its own colour in the room's light, its fibres standing out where the light grazes them,
// the lamp shining through it, and the warm light of windows near by. `thick`: how thick it is there (tissue).
inline float3 paper_face(paper_Out in, constant paper_U& U, texture2d_array<float> light, texture2d<float> grain, float tone, float4 g) {
  float4 L = light.sample(paper_near, in.light, in.slice);
  float4 stuff = U.stuff[in.kind];
  float2 n = g.xy * 2.0 - 1.0, near = U.lamp.xy * U.sheet[in.slice].y;
  float2 dir = U.key.xy / (length(U.key.xy) + 0.35);
  float relief = 1.0 + dot(n, dir) * 0.55 + (g.z - 0.5) * 0.22;
  float2 off = in.art - near;
  float pool = 1.0 / (1.0 + dot(off, off) * 0.10);
  float shade = exp2((tone + in.tone) * 0.95);
  float3 c = U.paper[in.kind].rgb, glow = U.glow[in.kind].rgb;
  if (in.kind == 14) {        // the back wall: one colour at the horizon, another overhead (dyed into the paper)
    float up = smoothstep(-0.05, 0.85, in.art.y);
    c = mix(c, U.paper[31].rgb, up); glow = mix(glow, U.glow[31].rgb, up);
    float2 from = in.art - float2(U.amb.w, U.paper[1].w);      // the paper is thinner round the sun and the moon
    glow *= 1.0 + 0.40 * exp(-dot(from, from) * 7.0);
  }
  c *= shade;
  float3 lit = c * (U.amb.rgb * L.a * (0.55 + 0.45 * L.r) + U.keyCol.rgb * L.r * pool * (0.45 + 0.55 * L.a)) * relief;
  lit += glow * shade * L.g * (0.82 + 0.34 * g.w) * (0.12 + 0.88 * L.r) * (0.50 + 0.50 * L.a);      // where a shadow falls the paper shines through less
  lit += (mix(c, float3(dot(c, float3(0.25, 0.65, 0.10))), 0.55) * 0.85 + 0.012) * U.warm.rgb * L.b * (0.85 + 0.3 * g.w);      // amber even on blue paper
  if (in.slice < 2 && U.seat.w > 0.01) {      // under the mascot: one shadow, dark right where it sits and soon gone, and a faint one on the side away from the light
    float2 p = (in.art - U.seat.xy) / U.seat.z;
    float d = max(0.0, paper_sits(p, U)), far = max(0.0, paper_sits(p + U.key.xy * float2(0.10, 0.03), U));
    lit *= 1.0 - U.seat.w * (0.62 * exp(-d * 11.0) + 0.30 * exp(-far * 2.4));
  }
  if (stuff.w > 0.5) {
    float own = stuff.z * (0.62 + 0.70 * g.w) * shade;
    if (stuff.w > 1.5) {      // light lying on the water: a path under the sun or the moon, broader the nearer it comes
      float x = (in.art.x - U.amb.w) / (0.08 + 0.20 * saturate(0.1 - in.art.y));
      own *= exp(-x * x) + 0.16 / (1.0 + x * x * 0.10);
      lit += U.warm.rgb * L.b * 0.9;
    }
    lit += U.glow[in.kind].rgb * own;
  }
  return lit;
}
fragment float4 paper_whole_fs(paper_Out in [[stage_in]], constant paper_U& U [[buffer(2)]], texture2d_array<float> light [[texture(1)]],
                               texture2d<float> grain [[texture(2)]], texture2d_array<float> tones [[texture(3)]]) {
  float tone = tones.sample(paper_near, in.uv, in.page).r * 2.0 - 1.0;
  return float4(paper_face(in, U, light, grain, tone, grain.sample(paper_wrap, in.grain)), 1.0);
}
fragment float4 paper_edge_fs(paper_Out in [[stage_in]], constant paper_U& U [[buffer(2)]], texture2d_array<float> page [[texture(0)]],
                              texture2d_array<float> light [[texture(1)]], texture2d<float> grain [[texture(2)]], texture2d_array<float> tones [[texture(3)]]) {
  float d = page.sample(paper_near, in.uv, in.page).r;
  float tone = tones.sample(paper_near, in.uv, in.page).r * 2.0 - 1.0;
  float4 g = grain.sample(paper_wrap, in.grain);
  float4 stuff = U.stuff[in.kind];
  if (stuff.y > 0.0) {
    // torn tissue: thin and full of fibres towards its edge, and light shines through it
    float out = (d - 0.5) * 16.0 + (g.w - 0.5) * 9.0 * stuff.y + (g.z - 0.5) * 5.0 * stuff.y;
    float a = 1.0 - smoothstep(-6.5 * stuff.y, 3.5 * stuff.y, out), thick = saturate(0.5 + 0.5 * tone);
    a *= stuff.x * (0.30 + 0.70 * thick) * (0.86 + 0.28 * g.w);
    if (a <= 0.003) return float4(0.0);
    return float4(paper_face(in, U, light, grain, tone * 0.5, g) * a, a);
  }
  float2 back = float2(page.sample(paper_near, in.uv + in.wall, in.page).r, page.sample(paper_near, in.uv + in.wall * 0.5, in.page).r);
  float k = 16.0 * in.px;
  float front = saturate(0.5 - (d - 0.5) * k), side = saturate(0.5 - (min(back.x, back.y) - 0.5) * k);
  float a = max(front, side);
  if (a <= 0.002) return float4(0.0);
  float3 col = paper_face(in, U, light, grain, tone, g);
  if (front < 0.999) {
    // the cut side of the card: pale where it faces the lamp
    float e = 2.5 / 4096.0;      // (from further off than a texel: next to the cut the page is not that exact, and the edge would flicker along its length)
    float2 at = in.uv + in.wall * 0.5;
    float2 q = float2(page.sample(paper_near, at + float2(e, 0), in.page).r - page.sample(paper_near, at - float2(e, 0), in.page).r,
                      page.sample(paper_near, at - float2(0, e), in.page).r - page.sample(paper_near, at + float2(0, e), in.page).r);
    q = normalize(q + 1e-5);
    float2 n = float2(q.x * in.turn.x - q.y * in.turn.y, q.x * in.turn.y + q.y * in.turn.x);
    float2 to = U.lamp.xy * U.sheet[in.slice].y - in.art;
    float face = saturate(dot(n, to) / (length(to) + 0.15) * 0.6 + 0.4);
    float3 c = mix(U.paper[in.kind].rgb, U.lampCol.rgb, in.slice < 3 ? 0.20 : 0.32);      // close by, a dark card's edge stays quiet
    float3 wall = c * U.keyCol.w * (0.25 + (in.slice < 2 ? 0.7 * U.paper[2].w : 1.5) * face * face / (1.0 + dot(to, to) * 0.4));
    col = mix(wall, col, front / a);
  }
  a *= stuff.x;
  return float4(col * a, a);
}

// ---- the threads things hang by, and the holes that make the stars
struct paper_Line { float4 from; float4 to; };      // xy art units, z distance, w width in pixels (from) and how bright (to)
struct paper_LOut { float4 pos [[position]]; float across; float half_ [[flat]]; float bright; };
vertex paper_LOut paper_line_vs(uint vid [[vertex_id]], uint i [[instance_id]], const device paper_Line* K [[buffer(0)]], constant Cam& C [[buffer(1)]],
                                constant paper_U& U [[buffer(2)]]) {
  paper_Line l = K[i];
  float h = l.from.z * U.view.x;
  float4 a = C.viewProj * float4(l.from.xy * h, -l.from.z, 1.0);
  float4 b = C.viewProj * float4(l.to.xy * h, -l.from.z, 1.0);
  float2 pa = a.xy / a.w * C.viewport.xy * 0.5, pb = b.xy / b.w * C.viewport.xy * 0.5;
  float2 d = normalize(pb - pa + float2(0.0, 1e-4)), n = float2(-d.y, d.x);
  float s = (vid & 1) ? 1.0 : -1.0, wide = l.from.w * max(1.0, C.viewport.y / 2160.0) * 0.5 + 1.0;
  float4 p = (vid >> 1) ? b : a;
  p.xy += n * s * wide * 2.0 / C.viewport.xy * p.w;
  if (a.w < 0.1) p = float4(0.0, 0.0, -2.0, 1.0);
  paper_LOut o;
  o.pos = p; o.across = s * wide; o.half_ = wide - 1.0; o.bright = l.to.w;
  return o;
}
fragment float4 paper_line_fs(paper_LOut in [[stage_in]], constant paper_U& U [[buffer(2)]]) {
  float a = saturate(in.half_ + 0.5 - abs(in.across));
  float3 c = (U.amb.rgb + U.keyCol.rgb * 0.6) * 0.40 + U.lampCol.rgb * 0.16;
  c *= 0.75 + 0.5 * saturate(0.5 + in.across / (in.half_ * 2.0 + 0.5));
  a *= in.bright;
  return float4(c * a, a);
}
struct paper_TOut { float4 pos [[position]]; float2 q; float r [[flat]]; float bright [[flat]]; };
vertex paper_TOut paper_star_vs(uint vid [[vertex_id]], uint i [[instance_id]], const device float4* K [[buffer(0)]], constant Cam& C [[buffer(1)]],
                                constant paper_U& U [[buffer(2)]]) {
  float4 s = K[i];       // xy art units, z radius in pixels at 4K, w its own number
  float D = U.sheet[int(U.view.y) - 1].x, h = D * U.view.x;
  s.x = paper_along(s.x, U);
  float4 p = C.viewProj * float4(s.xy * h, -D, 1.0);
  float2 c = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  float k = max(C.viewport.y / 2160.0, 0.45);
  paper_TOut o;
  o.r = s.z * k;
  o.q = c * (o.r * 4.0 + 2.0);
  p.xy += o.q * 2.0 / C.viewport.xy * p.w;
  o.bright = U.here.w * (0.72 + 0.28 * sin(U.view.w * (0.25 + 0.5 * s.w) + s.w * 40.0));
  // a little before the wall they are punched in: at the very same distance they would blink as the eye moves
  float4 q = C.viewProj * float4(s.xy * h, 0.05 - D, 1.0);
  p.z = q.z / q.w * p.w;
  o.pos = p;
  return o;
}
fragment float4 paper_star_fs(paper_TOut in [[stage_in]], constant paper_U& U [[buffer(2)]]) {
  float d = length(in.q);
  float hole = saturate(in.r + 0.5 - d);
  // the card's own thickness shades the upper left of the hole
  float rim = saturate(in.r + 0.5 - length(in.q - float2(0.16, -0.16) * in.r));
  float halo = exp(-d * d / (in.r * in.r * 3.2)) * 0.10;
  float3 c = float3(1.0, 0.90, 0.72) * (hole * mix(0.45, 1.0, rim) * 1.7 + halo) * in.bright;
  return float4(c, 0.0);
}

// ---- rain: silver threads hung through the box, with drops running down them
struct paper_ROut { float4 pos [[position]]; float across; float half_ [[flat]]; float down; float seed [[flat]]; float lit; };
vertex paper_ROut paper_rain_vs(uint vid [[vertex_id]], uint i [[instance_id]], const device float4* K [[buffer(0)]], constant Cam& C [[buffer(1)]],
                                constant paper_U& U [[buffer(2)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  float4 r = K[i];       // x and lower end (art units), distance, its own number
  float v = float(vid >> 1) * 0.125, y = mix(max(1.35, U.region.y + U.region.w * 1.2), r.y, v), h = r.z * U.view.x;
  float swing = 0.012 * sin(U.view.w * (0.7 + 0.5 * r.w) + r.w * 40.0) * v * v;
  float4 p = C.viewProj * float4((paper_along(r.x, U) + swing) * h, y * h, -r.z, 1.0);
  if (D.info.z > 0.5) p.x += stir_wind(desk_uv(p.xy / p.w, D), flow).x * 0.10 * v * v / (1.0 + 0.1 * r.z) * p.w;
  float wide = mix(0.95, 0.80, saturate((r.z - 5.0) / 8.0)) * max(1.0, C.viewport.y / 2160.0);
  float s = (vid & 1) ? 1.0 : -1.0;
  p.x += s * (wide + 1.0) * 2.0 / C.viewport.x * p.w;
  paper_ROut o;
  o.pos = p; o.across = s * (wide + 1.0); o.half_ = wide; o.down = y; o.seed = r.w; o.lit = saturate(1.25 - r.z * 0.045) * mix(0.55, 1.0, saturate(C.viewport.y / 2160.0));
  return o;
}
fragment float4 paper_rain_fs(paper_ROut in [[stage_in]], constant paper_U& U [[buffer(2)]]) {
  float a = saturate(in.half_ + 0.5 - abs(in.across));
  // drops on their way down, each with a short wet track above it; between them the thread hardly shows
  float q = fract(in.down * (1.5 + 0.9 * fract(in.seed * 5.3)) + U.view.w * (0.34 + 0.22 * in.seed) + in.seed * 7.0);
  float drop = smoothstep(0.0, 0.020, q) * exp(-q * 13.0);
  float3 c = (U.amb.rgb * 1.2 + U.keyCol.rgb * 0.5) * (0.42 + 1.1 * drop);
  a *= (0.10 + 0.50 * drop) * in.lit;
  return float4(c * a, a);
}

// ---- snow: dots punched out of white paper, tumbling down between the sheets
struct paper_FOut { float4 pos [[position]]; float2 q; float light [[flat]]; float px [[flat]]; };
vertex paper_FOut paper_flake_vs(uint vid [[vertex_id]], uint i [[instance_id]], const device float4* K [[buffer(0)]], constant Cam& C [[buffer(1)]],
                                 constant paper_U& U [[buffer(2)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]]) {
  float4 f = K[i];       // x, where in its fall it began, distance, its own number
  float t = U.view.w, h = f.z * U.view.x, n = f.w * 6.2832;
  float fall = fract(f.y + t * (0.030 + 0.018 * f.w));
  float2 at = float2(paper_along(f.x, U) + 0.05 * sin(t * (0.35 + 0.3 * f.w) + n * 5.0) + 0.02 * sin(t * 1.1 + n * 9.0), mix(max(1.25, U.region.y + U.region.w * 1.1), -1.25, fall));
  float r = (0.0085 + 0.0075 * fract(f.w * 37.0)), tilt = t * (0.8 + 0.9 * fract(f.w * 17.0)) + n * 3.0, turn = n * 7.0 + 0.4 * sin(t * 0.5 + n);
  float2 q = float2(vid & 1, vid >> 1) * 2.0 - 1.0, p = q * float2(1.0, max(0.22, abs(cos(tilt)))) * r;
  p = float2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn));
  float4 c = C.viewProj * float4(at * h + p, -f.z, 1.0);
  paper_FOut o;
  o.pos = stir_sweep(c, D, flow, 0.5);
  o.q = q; o.px = r * C.viewport.z * C.viewport.y * 0.5 / max(c.w, 0.1);
  o.light = 0.62 + 0.38 * cos(tilt + 0.6);
  return o;
}
fragment float4 paper_flake_fs(paper_FOut in [[stage_in]], constant paper_U& U [[buffer(2)]]) {
  float d = length(in.q), w = max(fwidth(d), 1e-3), a = saturate((1.0 - d) / w);
  float3 c = (U.amb.rgb + U.keyCol.rgb * in.light) * 0.80 + U.lampCol.rgb * 0.10;
  return float4(c * a, a);
}
