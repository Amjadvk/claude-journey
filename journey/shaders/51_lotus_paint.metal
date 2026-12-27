// Koi Pond: what is painted once, when we first come here: a tile of noise, the bed of round stones, the coats of the koi.

inline float lotus_corner(int2 a, int n, int salt) { int2 q = (a % n + n) % n; return hash2i(q + int2(salt * 131, salt * 57)); }
inline float lotus_tn(float2 p, int n, int salt) {          // noise that repeats after n cells
  float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  int2 a = int2(i);
  return mix(mix(lotus_corner(a, n, salt), lotus_corner(a + int2(1, 0), n, salt), u.x), mix(lotus_corner(a + int2(0, 1), n, salt), lotus_corner(a + int2(1, 1), n, salt), u.x), u.y);
}
inline float lotus_tfbm(float2 uv, int n, int oct, int salt) {
  float s = 0.0, a = 0.5, k = 0.0;
  for (int i = 0; i < oct; i++) { s += a * lotus_tn(uv * float(n), n, salt + i); k += a; a *= 0.5; n *= 2; }
  return s / k;
}
kernel void lotus_noise_cs(texture2d<float, access::write> out [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  float2 uv = (float2(id) + 0.5) / float(out.get_width());
  float a = lotus_tfbm(uv, 4, 6, 1), b = lotus_tfbm(uv, 5, 5, 11);
  out.write(float4(saturate((a - 0.5) * 1.7 + 0.5), saturate((b - 0.5) * 1.7 + 0.5), lotus_tfbm(uv, 24, 4, 21), lotus_tfbm(uv, 96, 2, 31)), id);
}

// ------------------------------------------------------------------ the bed
constant int LOTUS_HEAPS = 5;
constant int LOTUS_CELLS[5] = {6, 10, 17, 31, 58};
constant float LOTUS_STONE[5] = {0.155, 0.098, 0.060, 0.034, 0.018};     // about how large (radius, m)
constant float LOTUS_OFTEN[5] = {0.55, 0.70, 0.85, 0.95, 1.0};
constant float LOTUS_TILE = 3.4;
// the topmost stone at p (m): x how high its surface is (m), y its number, zw where on it we are (-1…1)
inline float4 lotus_stones(float2 p) {
  float4 best = float4(0.004 * lotus_tfbm(p / LOTUS_TILE, 40, 3, 71), -1.0, 0.0, 0.0);
  for (int k = 0; k < LOTUS_HEAPS; k++) {
    int n = LOTUS_CELLS[k];
    float cell = LOTUS_TILE / float(n);
    int2 c = int2(floor(p / cell));
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
      int2 q = c + int2(i, j), w = ((q % n) + n) % n + int2(k * 977, k * 313);
      if (hash2i(w + 5) > LOTUS_OFTEN[k]) continue;
      float2 at = (float2(q) + 0.5 + 0.72 * (float2(hash2i(w), hash2i(w + 17)) - 0.5)) * cell;
      float R = LOTUS_STONE[k] * (0.72 + 0.62 * hash2i(w + 29)), an = hash2i(w + 41) * 6.283;
      float2 d = lotus_rot(an) * (p - at) / R;
      d.y /= 0.62 + 0.36 * hash2i(w + 53);
      float th = atan2(d.y, d.x);
      float r = length(d) * (1.0 + 0.07 * sin(2.0 * th + an) + 0.05 * sin(3.0 * th + an * 3.0) + 0.02 * sin(5.0 * th + an * 7.0));
      if (r >= 1.0) continue;
      float flat = 0.42 + 0.30 * hash2i(w + 67);
      float2 lean = (float2(hash2i(w + 71), hash2i(w + 73)) - 0.5) * 0.30;
      float dome = pow(1.0 - pow(r, 2.5), 0.52);
      float h = R * flat * dome * (1.0 + dot(d, lean)) + R * 0.16 * (hash2i(w + 79) - 0.25) + (k == 0 ? 0.0 : 0.008);
      if (h > best.x) best = float4(h, float(hmix(uint(w.x * 7349 + w.y * 9151 + k * 31)) & 0xffffu), d);
    }
  }
  return best;
}
kernel void lotus_heap_cs(texture2d<float, access::write> out [[texture(0)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  out.write(lotus_stones((float2(id) + 0.5) / float(out.get_width()) * LOTUS_TILE), id);
}
inline float lotus_high(texture2d<float, access::sample> heap, uint2 id, int2 o) { int n = int(heap.get_width()); return heap.read(uint2(((int2(id) + o) % n + n) % n)).x; }
// colour (a: height, 0…1 over 16 cm) and shape (rg slope, b light that reaches it from above, a how polished)
kernel void lotus_bed_cs(texture2d<float, access::sample> heap [[texture(0)]], texture2d<float, access::write> colour [[texture(1)]],
                         texture2d<float, access::write> form [[texture(2)]], texture2d<float> noise [[texture(3)]], constant uint3& from [[buffer(9)]], uint2 at [[thread_position_in_grid]]) {
  uint2 id = at + from.xy;
  int n = int(heap.get_width());
  float mm = LOTUS_TILE / float(n);
  float4 me = heap.read(id);
  float2 uv = (float2(id) + 0.5) / float(n);
  float g1 = noise.sample(lotusTile, uv * 7.0, level(0)).b, g2 = noise.sample(lotusTile, uv * 9.0 + 0.3, level(0)).a, m1 = noise.sample(lotusTile, uv * 5.0, level(0)).r;
  float2 s = float2(lotus_high(heap, id, int2(1, 0)) - lotus_high(heap, id, int2(-1, 0)), lotus_high(heap, id, int2(0, 1)) - lotus_high(heap, id, int2(0, -1))) / (2.0 * mm);
  s = s / max(1.0, length(s) / 2.6);
  // how much of the sky a spot sees past its neighbours
  float open = 0.0;
  for (int i = 0; i < 14; i++) {
    float a = float(i) * 0.4488 + 0.2, most = 0.0;
    for (int k = 1; k <= 6; k++) {
      float r = 0.005 * float(k) * float(k) * 0.55 + 0.003;
      float h = lotus_high(heap, id, int2(round(float2(cos(a), sin(a)) * r / mm))) - me.x;
      most = max(most, h / sqrt(h * h + r * r));
    }
    open += 1.0 - most;
  }
  open /= 14.0;
  int k = int(me.y);
  float3 col; float gloss;
  if (k < 0) { col = mix(float3(0.120, 0.095, 0.060), float3(0.190, 0.155, 0.105), g1) * (0.7 + 0.6 * g2); gloss = 0.1; }
  else {
    float a = hash2i(int2(k, 1)), b = hash2i(int2(k, 2)), c = hash2i(int2(k, 3));
    const float3 stone[8] = { float3(0.070, 0.082, 0.090), float3(0.110, 0.084, 0.060), float3(0.092, 0.098, 0.070), float3(0.052, 0.054, 0.058),
                              float3(0.215, 0.170, 0.112), float3(0.235, 0.228, 0.200), float3(0.155, 0.082, 0.052), float3(0.128, 0.128, 0.122) };
    col = stone[min(int(a * 8.0), 7)] * (0.52 + 0.42 * b);
    // mottled, sometimes banded or shot through with a pale vein
    float2 d = me.zw;
    float wob = (g1 - 0.5) * 0.9 + (m1 - 0.5) * 0.6;
    col *= 0.78 + 0.44 * sstep(0.30, 0.72, g1 * 0.65 + g2 * 0.35);
    if (c < 0.30) col *= 0.80 + 0.42 * sstep(0.2, 0.8, 0.5 + 0.5 * sin((d.x * cos(b * 6.0) + d.y * sin(b * 6.0) + wob * 0.35) * (6.0 + 6.0 * b)));
    else if (c < 0.42) col = mix(col, float3(0.36, 0.34, 0.29), 0.75 * sstep(0.045, 0.012, abs(d.x * 0.8 + d.y * 0.5 + wob * 0.30 - 0.1)));
    else if (c > 0.80) col = mix(col, col * 2.1 + 0.02, sstep(0.60, 0.72, g2) * 0.65);
    gloss = 0.45 + 0.4 * b;
  }
  // a film of green and fine silt where it lies still
  float film = sstep(0.42, 0.80, m1) * 0.45 + 0.25 * sstep(0.55, 0.2, open);
  col = mix(col, float3(0.070, 0.080, 0.028) * (0.6 + 0.8 * g1), film * 0.55);
  float silt = sstep(0.62, 0.80, open) * sstep(0.50, 0.72, noise.sample(lotusTile, uv * 4.0 + 0.6, level(0)).g);
  col = mix(col, float3(0.185, 0.155, 0.105) * (0.75 + 0.5 * g2), silt * 0.35); gloss *= 1.0 - 0.7 * silt;
  s += (float2(noise.sample(lotusTile, uv * 9.0 + float2(0.004, 0.3), level(0)).b, noise.sample(lotusTile, uv * 9.0 + float2(0.3, 0.004), level(0)).b) - 0.5) * 0.28;
  colour.write(float4(sqrt(col), saturate(me.x / 0.16)), id);
  form.write(float4(s / 6.0 + 0.5, open, gloss), id);
}

// ------------------------------------------------------------------ the coats of the koi: x from nose to tail, y once round (0.5 the back)
struct LotusCoat { float4 base, red, ink, k; };             // rgb; k: x kind, y seed, z metal, w how much red
inline float lotus_patch(float3 p, float seed) { return fbm3(p + seed * float3(7.3, 3.1, 5.7), 3); }
kernel void lotus_coat_cs(texture2d_array<float, access::write> out [[texture(0)]], constant LotusCoat* coats [[buffer(0)]], constant uint3& from [[buffer(9)]], uint3 slot [[thread_position_in_grid]]) {
  uint3 id = slot + from;
  LotusCoat K = coats[id.z];
  float2 uv = (float2(id.xy) + 0.5) / float2(out.get_width(), out.get_height());
  float s = uv.x, an = (uv.y - 0.5) * 6.2831853, up = cos(an);
  // the net of scales: rows round the body, every other one half a scale on
  float rows = 54.0, round = 38.0;
  float2 q = float2(s * rows, uv.y * round);
  float2 best = float2(0.0), rel = float2(0.0); float near = 9.0;
  for (int j = -1; j <= 0; j++) {                            // a scale lies over the next one behind it, half its width to the side: their hind edges make a net of diamonds
    float row = floor(q.x) + float(j), off = fmod(row + 2.0, 2.0) * 0.5;
    float c = floor(q.y - off) + 0.5 + off;
    float2 d = float2(q.x - row, q.y - c);
    float r = length(d * float2(0.61, 1.62));
    if (r < 1.0 && near > 8.0) { near = r; best = float2(row + 0.8, c); rel = d; }
  }
  if (near > 8.0) { near = 1.0; best = floor(q) + 0.5; rel = q - best; }
  float scaled = sstep(0.175, 0.260, s) * sstep(-0.75, 0.10, up) * (1.0 - 0.75 * sstep(0.70, 0.95, s));
  float rim = sstep(0.62, 0.98, near);
  // the edge of a patch is a clean line; here and there it follows single scales
  float2 sc = mix(uv, float2(best.x / rows, best.y / round), 0.60 * scaled * sstep(0.60, 0.72, vnoise3(float3(uv * float2(9.0, 7.0), K.k.y))));
  float a2 = (sc.y - 0.5) * 6.2831853;
  float3 at = float3(sc.x * 3.6, cos(a2) * 0.62, sin(a2) * 0.62);
  int kind = int(K.k.x + 0.5);
  float3 col = K.base.rgb;
  float metal = K.k.z;
  float red = 0.0, ink = 0.0;
  float body = sstep(-0.45, 0.20, up + 0.35 * (lotus_patch(at * 1.6, K.k.y + 9.0) - 0.5));
  if (kind <= 2) {                                           // white with red; with some ink; black with both
    float n = lotus_patch(at * float3(1.15, 1.3, 1.3), K.k.y);
    float cut = 0.60 - 0.22 * K.k.w;
    red = sstep(cut - 0.012, cut + 0.012, n) * body * sstep(0.035, 0.060, s) * (1.0 - sstep(0.93, 0.96, s));
    if (kind == 1) { float m = lotus_patch(at * 2.7 + 3.0, K.k.y); ink = sstep(0.660, 0.680, m) * sstep(0.10, 0.45, up) * sstep(0.18, 0.24, s); }
    if (kind == 2) { float m = lotus_patch(at * 1.25 + 11.0, K.k.y + 2.0); ink = sstep(0.49, 0.515, m); red *= 1.0 - ink; }
  } else if (kind == 3) {                                    // one red sun on its head
    float2 h = float2((s - 0.118) / 0.052, an / 0.80);
    red = sstep(1.05, 0.93, length(h) + 0.05 * sin(5.0 * atan2(h.y, h.x) + K.k.y));
  } else if (kind == 4) {                                    // asagi: a blue-grey net, red below and on the cheeks
    float light = sstep(0.42, 0.86, near);
    col = mix(K.base.rgb, K.ink.rgb, light * scaled);
    col = mix(col, float3(0.62, 0.62, 0.56), sstep(0.20, 0.12, s) * 0.80);
    red = sstep(0.24, 0.02, up + 0.5 * (lotus_patch(at * 2.2, K.k.y) - 0.5)) * sstep(-0.80, -0.40, up);
  }
  float depth = 0.80 + 0.40 * vnoise3(at * 6.0 + 3.0);
  col = mix(col, K.red.rgb * mix(depth, 1.0, 0.4), red);
  col = mix(col, (kind == 4 ? float3(0.012) : K.ink.rgb) * depth, kind == 4 ? 0.0 : ink);
  // each scale: a lighter pocket, a fine dark rim behind it
  float shadeK = kind == 4 ? 0.25 : (metal > 0.5 ? 0.24 : 0.09) + 0.13 * red;
  col *= 1.0 - scaled * shadeK * rim + scaled * 0.05 * sstep(0.55, 0.1, near);
  // the head: bone under thin skin, nostrils, the line of the gill cover, the mouth
  float gill = abs(s - (0.168 + 0.024 * (1.0 - up * up))) / 0.0045;                 // (a curve on each cheek; the neck has none)
  col *= 1.0 - 0.42 * sstep(1.6, 0.2, gill) * sstep(0.80, 0.40, up) * sstep(-0.95, -0.40, up);
  for (int k = -1; k <= 1; k += 2) {
    float2 nose = float2((s - 0.046) / 0.0065, (an - float(k) * 0.62) / 0.10);
    col *= 1.0 - 0.8 * sstep(1.2, 0.5, length(nose));
    float2 eye = float2((s - 0.092) / 0.0165, (an - float(k) * 1.36) / 0.235);
    float r = length(eye);
    col = mix(col, float3(0.40, 0.30, 0.13) * (metal > 0.5 ? 1.2 : 0.8), sstep(1.08, 0.94, r));
    col = mix(col, float3(0.004), sstep(0.66, 0.56, r));
    if (r > 1.0) col *= 1.0 - 0.35 * sstep(1.35, 1.0, r);
  }
  col = mix(col, mix(col, float3(0.70, 0.45, 0.36), 0.5), sstep(0.022, 0.006, s));
  // pale below; the back a little deeper
  if (kind != 2 && kind != 4) col = mix(col, float3(0.82, 0.78, 0.70) * (metal > 0.5 ? K.base.rgb * 1.2 : float3(1.0)), sstep(-0.2, -0.85, up) * 0.8);
  out.write(float4(sqrt(saturate(col)), 1.0 - 0.55 * scaled * rim), id.xy, id.z);
}
