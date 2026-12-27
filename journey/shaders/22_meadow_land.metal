// The country round the hill: a valley with fields, hedges and woods, a village, a pond and a stream, and hills behind hills.
// It is far enough never to shift against itself, so it is walked over once at start-up (meadow_land_cs, one column of the
// picture at a time, outward from the eye) and kept as a strip all round the horizon: what is there, which way it faces and
// how far off it is. Each frame only lights it and lays the hour's air over it.

constant float MEADOW_AZ = 2.0;                 // the strip covers bearings -2…2
constant float MEADOW_EL0 = -0.135, MEADOW_EL1 = 0.105;

inline float meadow_crown(float2 xz) {          // the hill we are on, falling away (= MeadowWorld.crown)
  float s = max(length(xz) - 9.0, 0.0) / 32.0;
  return -12.0 * (1.0 - exp(-s * s));
}
inline float meadow_landHeight(float2 p) {
  float r = length(p);
  float h = meadow_crown(p);
  float n = vnoise(p / 310.0 + 3.7) * 0.62 + vnoise(p / 128.0 + 9.1) * 0.28 + vnoise(p / 47.0) * 0.10;
  h += sstep(170.0, 760.0, r) * (74.0 * n * n - 8.0) + (n - 0.5) * 2.0;
  float m = vnoise(p / 1150.0 + 1.3) * 0.6 + vnoise(p / 430.0 + 5.0) * 0.28 + vnoise(p / 170.0) * 0.12;
  h += sstep(1000.0, 2900.0, r) * 330.0 * m * m;
  return h;
}
// water: 1 inside. A pond below us toward the evening sun, and the stream that leaves it
inline float meadow_water(float2 p) {
  float2 q = (p - float2(46.0, -205.0)) / float2(58.0, 25.0);
  float pond = length(q) + 0.22 * (vnoise(p / 13.0) - 0.5);
  float cx = 46.0 - (p.y + 205.0) * -0.16 + 34.0 * sin((p.y + 205.0) / 62.0) + 12.0 * sin(p.y / 23.0);
  float stream = abs(p.x - cx) / (3.2 + 0.010 * abs(p.y));
  float s = (p.y < -205.0 && p.y > -330.0) ? sstep(1.15, 0.9, stream) : 0.0;
  return max(sstep(1.04, 0.98, pond), s);
}
struct MeadowField { float2 id; float edge; };
inline MeadowField meadow_field(float2 p) {
  float2 w = p + 26.0 * (float2(vnoise(p / 140.0), vnoise(p / 140.0 + 40.0)) - 0.5);
  float2 q = float2(w.x * 0.92 + w.y * 0.39, w.y * 0.92 - w.x * 0.39) / float2(88.0, 54.0);
  q.x += 0.37 * floor(q.y);
  float2 f = fract(q), e = min(f, 1.0 - f) * float2(88.0, 54.0);
  MeadowField F;
  F.id = floor(q);
  F.edge = min(e.x, e.y);
  return F;
}
inline float meadow_woods(float2 p) {
  float r = length(p);
  float forest = sstep(0.56, 0.64, vnoise(p / 105.0 + 13.0) * 0.72 + vnoise(p / 38.0 + 2.0) * 0.28 + 0.07 * sstep(260.0, 1100.0, r)) * sstep(170.0, 260.0, r);
  float hedge = (meadow_field(p).edge < 4.0 ? 0.55 : 0.030) * sstep(125.0, 175.0, r);
  float village = sstep(75.0, 40.0, length(p - float2(-42.0, -285.0)));
  float open = sstep(1.5, 2.3, length((p - float2(46.0, -190.0)) / float2(58.0, 42.0)));
  return max(forest * 0.96, mix(hedge, 0.36, village)) * open;
}

// The trees near enough to be looked at, seen from the side: a crown of leafy boughs with the sky between them, a trunk that
// forks into it, bushes round its foot. q: metres right of the trunk and up from the ground; returns 0 nothing, 1 leaves, 2 wood.
constant float MEADOW_NEAR = 430.0;
struct MeadowLeaf { float3 n; float light; };     // n: right, up, toward us
struct MeadowTree { float2 size; int2 id; float3 bough[19]; float lift[19]; int count; };     // boughs near this column: middle, reach; how far to the front
inline void meadow_treeColumn(float x, float R, float H, int2 id, thread MeadowTree& T) {
  T.size = float2(R, H); T.id = id; T.count = 0;
  float turn = hash2i(id) * 6.28;
  for (int k = 0; k < 19; k++) {
    float a = hash2i(id + 41 * k + 3), b = hash2i(id + 53 * k + 9), c = hash2i(id + 67 * k + 21);
    float3 o;
    if (k < 16) {
      float out = sqrt((float(k) + 0.6 * a) / 16.0) * 0.82, an = float(k) * 2.39996 + turn;
      o = float3(cos(an) * out * R, H * (0.60 + 0.36 * sin(an) * out + 0.10 * (b - 0.5)), R * (0.24 + 0.16 * c));
      o.x *= 1.0 - 0.35 * sstep(0.62, 1.0, o.y / H);
    } else o = float3((a * 2.0 - 1.0) * R * 0.8, 0.25, 0.6 + 0.9 * b);
    if (abs(x - o.x) > o.z + 0.85) continue;
    T.bough[T.count] = o; T.lift[T.count] = (c - 0.5) * R * 0.9; T.count++;
  }
}
inline int meadow_treeAt(float2 q, thread const MeadowTree& T, thread MeadowLeaf& L) {
  float R = T.size.x, H = T.size.y, y = q.y / H, best = -1e3;
  if (T.count > 0) {
    float2 s = q + float2(hash2i(T.id + 5) * 90.0, 0.0);
    float n1 = vnoise(s) - 0.5, n2 = vnoise(s * 2.9 + 7.0) - 0.5, n3 = vnoise(s * 7.5 + 3.0) - 0.5;
    float ragged = 0.62 * n1 + 0.62 * n2 + 0.42 * n3;
    for (int k = 0; k < T.count; k++) {
      float r = T.bough[k].z;
      float2 o = q - T.bough[k].xy;
      float edge = r + ragged * min(1.0, r) - length(o);
      if (edge <= 0.0) continue;
      float z = sqrt(max(0.0, r * r - dot(o, o)));
      if (z + T.lift[k] <= best) continue;
      best = z + T.lift[k];
      L.n = normalize(float3(o / r + float2(n2, n3) * 0.9, max(z, 0.25 * r) / r));
      L.light = (0.50 + 0.50 * sstep(-0.75, 0.8, o.y / r)) * (0.62 + 0.38 * sstep(0.0, 0.5, edge)) * (0.90 + 0.9 * n2 + 0.8 * n3) * (0.55 + 0.45 * sstep(0.20, 0.85, y));
    }
  }
  if (best > -1e2) return 1;
  float bow = 0.10 * R * sin(y * 4.0 + hash2i(T.id) * 6.0);
  L.n = float3(0.0, 0.2, 1.0); L.light = 0.6;
  if (y > 0.0 && y < 0.72 && abs(q.x - bow) < R * 0.052 * (1.25 - 1.3 * y)) return 2;
  for (int k = 0; k < 3; k++) {
    float side = k == 1 ? -1.0 : 1.0, up = y - 0.20 - 0.10 * float(k);
    if (up > 0.0 && up < 0.35 && abs(q.x - bow - side * up * H * (0.55 + 0.2 * float(k))) < R * 0.026) return 2;
  }
  return 0;
}

kernel void meadow_land_cs(texture2d<float, access::write> A [[texture(0)]], texture2d<float, access::write> B [[texture(1)]],
                           constant float4& U [[buffer(0)]], uint gid [[thread_position_in_grid]]) {
  int rows = int(A.get_height());
  float az = -MEADOW_AZ + (U.x + float(gid) + 0.5) / U.y * 2.0 * MEADOW_AZ;
  float2 dir = float2(sin(az), -cos(az));
  float eye = U.z;
  int row = 0;                                   // the lowest one still open
  float edge = 0.0; int highest = -1; float4 lastA = 0.0;    // the skyline: how much of its row it covers
  uint done[48];                                 // which rows are filled: under a crown one sees through to what lies behind it
  for (int i = 0; i < 48; i++) done[i] = 0;
  float r = 48.0;
  while (r < 5200.0 && row < rows) {
    float2 p = dir * r;
    float dr = length(p - float2(-42.0, -285.0)) < 82.0 ? 0.22 : max(0.35, r * 0.0032);       // (finely among the roofs)
    float water = r < 700.0 ? meadow_water(p) : 0.0;
    float ground = meadow_landHeight(p) - 0.6 * sstep(0.05, 0.5, water);       // (the bank slopes down to it, or a spit would end as a block)
    float y = ground, under = -100.0;
    int kind = 0;                                // 0 land, 1 tree, 3 house, 4 water
    float3 tree = float3(0.0); float2 size = float2(1.0); float own = 0.0;
    float wallAt = 0.0, bays = 1.0, bay = 1.0;               // a house: where along its wall we meet it (in windows), how many there are, how wide each (m)
    float4 beside[3]; int2 whose[3]; int trees = 0;           // near trees we pass on this step: how far to the side, width, height, foot
    if (water > 0.5) kind = 4;
    if (r > 62.0) {
      const float cell = 9.5;
      float2 c0 = floor(p / cell);
      for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 c = c0 + float2(i, j);
        int2 ci = int2(c);
        float h1 = hash2i(ci), h2 = hash2i(ci + 311), h3 = hash2i(ci + 877);
        float2 at = (c + 0.2 + 0.6 * float2(h2, h3)) * cell;
        if (h1 > meadow_woods(at) || meadow_water(at) > 0.1) continue;
        bool near = length(at) < MEADOW_NEAR;          // (the tree's own distance, over water too: every column must see the same tree)
        float R = 2.6 + 3.6 * h3, H = (5.0 + 7.0 * h2) * (near && fract(h1 * 53.0) > 0.8 ? 1.3 : 1.0);
        if (!near) { R += 1.6; H = 5.5 + 4.5 * h2; }
        if (near) {
          float along = dot(at - p, dir), side = dot(p - at, float2(cos(az), sin(az)));
          if (along >= 0.0 && along < dr && abs(side) < R * 1.25 && trees < 3) { beside[trees] = float4(side, R, H, meadow_landHeight(at) - 0.3); whose[trees] = ci; trees++; }
          continue;
        }
        float2 q = (p - at) / R;
        if (dot(q, q) >= 1.0 || kind == 4) continue;
        // a crown is a heap of boughs, each a round of its own
        float up = 0.0;
        for (int k = 0; k < 6; k++) {
          float an = float(k) * 1.2566 + h1 * 40.0, out = k == 0 ? 0.0 : 0.38 + 0.22 * hash2i(ci + 13 * k);
          float rr = k == 0 ? 0.62 : 0.34 + 0.12 * hash2i(ci + 29 * k);
          float2 o = q - float2(cos(an), sin(an)) * out;
          float in = rr * rr - dot(o, o);
          if (in > 0.0) up = max(up, (k == 0 ? 0.52 : 0.26 + 0.30 * hash2i(ci + 37 * k)) + sqrt(in) * 0.80);
        }
        if (up <= 0.0) continue;
        float top = ground + H * up + 0.9 * (vnoise(p * 1.1) - 0.5) + 0.6 * (vnoise(p * 2.7) - 0.5) + 0.55 * (vnoise(p * 6.5) - 0.5);
        // the crown is round below as well, and stands on its trunk
        float r2 = dot(q, q), foot = r2 < 0.012 ? -100.0 : ground + H * (0.17 + 0.05 * h2 + 0.26 * r2) + 1.6 * (vnoise(p * 0.9 + 30.0) - 0.5);
        if (top > y) { y = top; kind = 1; under = foot; tree = float3(at.x, ground, at.y); size = float2(R, H); own = h1 * 17.0 - floor(h1 * 17.0); }
      }
      // the village: gabled roofs among its trees, and a few farms on their own
      float2 vc = floor(p / 17.0);
      int2 vi = int2(vc);
      float2 hc = (vc + 0.2 + 0.6 * float2(hash2i(vi + 51), hash2i(vi + 52))) * 17.0;
      float village = sstep(78.0, 42.0, length(hc - float2(-42.0, -285.0)));
      // (none in the woods or behind them: a scrap of roof between the crowns looks like a mistake)
      float hidden = meadow_woods(hc);
      if (hidden < 0.5) for (int k = 1; k < 5; k++) hidden = max(hidden, meadow_woods(hc * (1.0 - 9.0 * float(k) / length(hc))));
      if (kind != 4 && hidden < (village > 0.0 ? 0.58 : 0.30) && hash2i(vi + 50) < max(village * 0.52, hash2i(vi + 60) < 0.022 && r < 900.0 && length((hc - float2(46.0, -190.0)) / float2(75.0, 60.0)) > 1.6 ? 1.0 : 0.0) && meadow_water(hc) < 0.1) {
        float t = hash2i(vi + 53) * 3.14;
        float2 q = p - hc, e = float2(q.x * cos(t) + q.y * sin(t), q.y * cos(t) - q.x * sin(t));
        float2 hs = float2(2.5 + 3.4 * hash2i(vi + 54) * hash2i(vi + 57), 2.1 + 0.9 * hash2i(vi + 56));
        float eaves = 2.1 + 1.5 * hash2i(vi + 58);
        if (abs(e.x) < hs.x && abs(e.y) < hs.y) {
          float roof = ground + eaves + 0.1 + (1.0 - abs(e.y) / hs.y) * hs.y * (0.85 + 0.3 * hash2i(vi + 59));
          if (roof > y - 1.5) { y = roof; kind = 3; size = float2(sign(e.y) * -sin(t), sign(e.y) * cos(t)); own = hash2i(vi + 55); tree = float3(e.x + 7.0 * own, ground, eaves);
            bool end = abs(e.x) > hs.x - 0.35;
            float half_ = end ? hs.y : hs.x;
            bays = max(1.0, floor(half_ * 2.0 / 2.2)); bay = half_ * 2.0 / bays; wallAt = ((end ? e.y : e.x) / half_ * 0.5 + 0.5) * bays + (end ? 20.0 : 0.0);
          }
        }
      }
    }
    // the ground first, then what stands on it
    for (int pass = kind == 1 || kind == 3 ? 0 : 1; pass < 2; pass++) {
    int what = pass == 0 ? 0 : kind;
    float el = atan(((pass == 0 ? ground : y) - eye) / r), lo = what == 1 ? atan((under - eye) / r) : -1.0;
    float reach = (el - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0) * float(rows);
    int to = min(rows - 1, int(floor(reach)));
    if (to == highest) edge = max(edge, fract(reach));
    for (int row_ = max(row, int((lo - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0) * float(rows))); row_ <= to; row_++) {
      if (done[row_ >> 5] & (1u << (row_ & 31))) continue;
      done[row_ >> 5] |= 1u << (row_ & 31);
      float e = MEADOW_EL0 + (float(row_) + 0.5) / float(rows) * (MEADOW_EL1 - MEADOW_EL0);
      float yy = eye + r * tan(e);
      float3 alb, n = float3(0.0, 1.0, 0.0);
      float special = 0.0;
      if (what == 1) {
        // the leaves of one crown: round, darker below, broken up by its boughs
        float up = clamp((yy - tree.y) / size.y, 0.0, 1.0);
        float2 out = (p - tree.xz) / size.x;
        float2 face = -dir * 0.75 + out * 0.9;
        n = normalize(float3(face.x, (up - 0.45) * 2.2, face.y));
        float2 leaf = float2(az * r, yy);
        float br = vnoise(leaf * 0.8) * 0.42 + vnoise(leaf * 2.3) * 0.28 + vnoise(leaf * 6.0) * 0.30;
        br = saturate(br * 2.0 - 0.5);
        alb = mix(float3(0.050, 0.085, 0.034), float3(0.125, 0.150, 0.048), own * 0.6 + br * 0.4) * (0.40 + 0.95 * br) * (0.26 + 0.90 * sstep(0.12, 0.9, up));
        if (up < 0.16) alb = float3(0.035, 0.030, 0.022);
        special = 0.25;
      } else if (what == 3) {
        bool wall = yy < tree.y + tree.z;
        if (wall) {
          n = float3(-dir.x, 0.0, -dir.y);
          float up = yy - tree.y;
          alb = mix(float3(0.42, 0.38, 0.32), float3(0.46, 0.33, 0.23), own) * mix(0.55, 1.0, sstep(0.0, 1.3, up));
          alb *= mix(0.48, 1.0, sstep(0.10, 0.55, tree.z - up));                            // the eaves' shadow
          // each in the middle of its stretch of wall, so that none sits on a corner; not every room has one
          float win = step(abs(fract(wallAt) - 0.5) * bay, 0.40) * step(0.95, up) * step(up, 1.95) * step(up, tree.z - 0.45);
          win *= step(0.40, hash2i(int2(int(floor(wallAt)) + 40, int(own * 997.0))));
          // bushes at the foot of the wall
          float bush = 1.35 * vnoise(float2(wallAt * bay * 0.55 + own * 90.0, own * 7.0)) - 0.25 + 0.35 * vnoise(float2(wallAt * bay * 2.6, up * 2.6));
          if (up < bush) { alb = float3(0.070, 0.105, 0.040) * (0.45 + 0.75 * up / max(bush, 0.1)); win = 0.0; special = 0.25; }
          alb = mix(alb, float3(0.0, 0.0, 0.7), win);          // (this blue says: a window)
        } else {
          n = normalize(float3(size.x, 1.15, size.y));
          alb = mix(float3(0.30, 0.105, 0.060), float3(0.17, 0.115, 0.085), own) * (0.85 + 0.3 * vnoise(float2(tree.x, yy) * 3.0)) * mix(0.55, 1.0, sstep(0.05, 0.30, yy - tree.y - tree.z));
        }
      } else if (what == 4) {
        // what stands on the far bank lies upside down in it: how far that is, and how high it reaches
        float dark = 0.0;
        for (int k = 1; k < 26; k++) {
          float2 s = p + dir * float(k) * 2.2;
          if (meadow_water(s) > 0.5) continue;
          float high = 0.8 + 7.0 * sstep(0.02, 0.5, max(meadow_woods(s), max(meadow_woods(s + dir * 9.0), meadow_woods(s + dir * 20.0))));
          dark = sstep(1.25, 0.75, float(k) * 2.2 * (eye - y) / r / high * (0.8 + 0.4 * vnoise(float2(az * 260.0, 3.0))));
          break;
        }
        alb = float3(dark);
        special = 1.0;
      } else {
        MeadowField F = meadow_field(p);
        float k = hash2i(int2(F.id) + 7), l = hash2i(int2(F.id) + 19);
        alb = k < 0.42 ? float3(0.105, 0.175, 0.050) : k < 0.70 ? float3(0.165, 0.210, 0.066) : k < 0.90 ? float3(0.300, 0.265, 0.105) : float3(0.215, 0.215, 0.085);
        alb *= 0.85 + 0.3 * l;
        alb *= 0.86 + 0.28 * vnoise(p * float2(0.05, 0.16));
        // rough grass where nobody ploughs: near us and on the heights
        alb = mix(alb, float3(0.120, 0.150, 0.055), max(sstep(120.0, 75.0, r), sstep(18.0, 45.0, ground)));
        alb *= 0.90 + 0.20 * sstep(0.35, 0.65, vnoise(p * 0.9));
        // the shade under the trees, and the reeds along the water
        float wood = meadow_woods(p);
        alb *= mix(1.0, 0.55, sstep(0.05, 0.6, wood));
        // (no field shines out between the crowns of a wood)
        alb = mix(alb, float3(0.040, 0.055, 0.024), sstep(0.60, 0.85, max(wood, max(meadow_woods(p - dir * 10.0), meadow_woods(p - dir * 22.0)))));
        float bank = max(meadow_water(p + dir * 5.0), meadow_water(p - dir * 3.0));
        alb = mix(alb, float3(0.075, 0.115, 0.040), bank * 0.7);
        const float e1 = 4.0;
        n = normalize(float3(meadow_landHeight(p - float2(e1, 0.0)) - meadow_landHeight(p + float2(e1, 0.0)), 2.0 * e1,
                             meadow_landHeight(p - float2(0.0, e1)) - meadow_landHeight(p + float2(0.0, e1))));
      }
      uint2 at = uint2(gid, uint(rows - 1 - row_));
      float4 a = float4(sqrt(saturate(alb)), 1.0), b = float4(n.x * 0.5 + 0.5, n.z * 0.5 + 0.5, log(r / 40.0) / 5.0, special);
      A.write(a, at);
      B.write(b, at);
      if (row_ > highest) { highest = row_; edge = fract(reach); lastA = a; }
    }
    }
    for (int k = 0; k < trees; k++) {
      float4 b = beside[k];
      float own = hash2i(whose[k] + 71);
      MeadowTree tree_;
      meadow_treeColumn(b.x, b.y, b.z, whose[k], tree_);
      int lo = max(row, int((atan((b.w - eye) / r) - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0) * float(rows)));
      int hi = min(rows - 1, int((atan((b.w + b.z * 1.12 - eye) / r) - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0) * float(rows)));
      for (int i = lo; i <= hi; i++) {
        if (done[i >> 5] & (1u << (i & 31))) continue;
        float up = eye + r * tan(MEADOW_EL0 + (float(i) + 0.5) / float(rows) * (MEADOW_EL1 - MEADOW_EL0)) - b.w;
        MeadowLeaf L;
        int hit = meadow_treeAt(float2(b.x, up), tree_, L);
        if (hit == 0) continue;
        done[i >> 5] |= 1u << (i & 31);
        float3 alb = hit == 2 ? float3(0.040, 0.034, 0.028) : mix(float3(0.060, 0.098, 0.040), float3(0.135, 0.155, 0.050), own) * saturate(L.light) * 1.15;
        float2 n = float2(cos(az), sin(az)) * L.n.x - dir * L.n.z;
        uint2 at = uint2(gid, uint(rows - 1 - i));
        float4 a = float4(sqrt(saturate(alb)), 1.0);
        A.write(a, at);
        B.write(float4(n * 0.5 + 0.5, log(r / 40.0) / 5.0, 0.25), at);
        if (i > highest) { highest = i; edge = 1.0; lastA = a; }
      }
    }
    while (row < rows && (done[row >> 5] & (1u << (row & 31)))) row++;
    r += dr;
  }
  if (highest >= 0) A.write(float4(lastA.rgb, edge), uint2(gid, uint(rows - 1 - highest)));
  // the sky above: the last colours carried on, so that the edge has no dark fringe
  for (; row < rows; row++) {
    if (done[row >> 5] & (1u << (row & 31))) continue;
    uint2 at = uint2(gid, uint(rows - 1 - row));
    A.write(float4(0.25, 0.28, 0.22, 0.0), at);
    B.write(float4(0.5, 0.5, 0.95, 0.0), at);
  }
}
// two by two texels of the walk make one of the strip
kernel void meadow_land_fold(texture2d<float, access::read> A [[texture(0)]], texture2d<float, access::read> B [[texture(1)]],
                             texture2d<float, access::write> OA [[texture(2)]], texture2d<float, access::write> OB [[texture(3)]],
                             constant float4& U [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
  float4 a = 0.0, b = 0.0;
  for (uint k = 0; k < 4; k++) {
    uint2 at = gid * 2 + uint2(k & 1, k >> 1);
    float4 s = A.read(at);
    a += float4(s.rgb * s.a, s.a);
    b += B.read(at) * max(s.a, 0.001);
  }
  float w = max(a.a, 0.004);
  uint2 to = gid + uint2(uint(U.x) / 2, 0);
  OA.write(float4(a.a > 0.0 ? a.rgb / a.a : float3(0.26), a.a * 0.25), to);
  OB.write(b / w, to);
}

constexpr sampler meadowLandS(filter::linear, mip_filter::linear, address::clamp_to_edge);
// The land toward d over the sky behind it. LA, LB: the strip; HZ: the horizon's colour.
inline float3 meadow_land(float3 col, float3 d, constant Cam& C, constant MeadowS& S, constant AtmosS& AS, texture2d<float> LA, texture2d<float> LB, texture2d<float> HZ) {
  float el = asin(clamp(d.y, -1.0, 1.0)), az = atan2(d.x, -d.z);
  float2 uv = float2((az + MEADOW_AZ) / (2.0 * MEADOW_AZ), 1.0 - (el - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0));
  if (uv.y < 0.0 || abs(az) > MEADOW_AZ) return col;
  float fine = max(0.0, log2(C.viewport.w * 8192.0 / (2.0 * MEADOW_AZ)));      // (its texels are about a pixel at full size)
  float4 a = LA.sample(meadowLandS, uv, level(fine));
  if (a.a < 0.003) return col;
  float4 b = LB.sample(meadowLandS, uv, level(fine));
  float3 alb = a.rgb * a.rgb;
  float dist = 40.0 * exp(b.z * 5.0);
  float2 p = float2(d.x, d.z) / max(length(d.xz), 1e-4) * dist;
  float y = C.camPos.y + dist * tan(el);
  float3 n = float3(b.x * 2.0 - 1.0, 0.0, b.y * 2.0 - 1.0);
  n.y = sqrt(saturate(1.0 - dot(n.xz, n.xz)));
  float3 L = C.sunDir.xyz;
  float day = C.p3.x, nt = C.p3.y;
  // (the water's edge is read a little coarser, so that it runs into the bank over two or three pixels)
  float wet = b.w > 0.2 ? LB.sample(meadowLandS, uv, level(fine + 1.3)).a : 0.0;
  float tree = sstep(0.12, 0.25, b.w) * sstep(0.40, 0.27, b.w), water = sstep(0.45, 0.95, wet), glass = sstep(0.12, 0.40, a.b - a.r);
  alb = mix(alb, float3(0.05), glass);
  alb.b = min(alb.b, alb.g);                                                  // (what blue is left at a window's edge)
  alb = mix(alb, float3(0.075, 0.095, 0.040), sstep(0.29, 0.50, max(b.w, wet)));       // the bank: here the picture holds the water's reflections
  // the season on it
  float snowy = S.a.z * mix(sstep(0.35, 0.8, n.y), 0.8 * sstep(0.30, 0.90, n.y + 1.6 * (a.g - 0.27)), tree) * (1.0 - water);
  alb = mix(alb, mix(alb * float3(1.25, 0.95, 0.72), float3(0.26, 0.20, 0.10), 0.35), S.a.y * (1.0 - tree * 0.6) * (1.0 - water));
  alb = mix(alb, float3(0.30, 0.135, 0.045) * (0.5 + 3.0 * alb.g), S.c.z * tree * 0.75);
  alb = mix(alb, float3(0.115, 0.095, 0.075) * (0.25 + 9.0 * alb.g), S.c.x * tree * 0.8);
  alb = mix(alb, float3(0.62, 0.66, 0.72), snowy * 0.85);
  float shade = meadow_cloudlight(p * 0.22, C);
  float wrap = saturate(dot(n, L) * 0.75 + 0.25);
  float vl = saturate(dot(d, L));
  float3 amb = AS.sun.w > 0.001 ? mix(float3(0.10, 0.10, 0.15), float3(0.28, 0.30, 0.34), day) : float3(0.10, 0.09, 0.15);
  amb = mix(amb, float3(0.035, 0.048, 0.085), nt);
  float3 lit = alb * (C.sunCol.rgb * shade * (wrap * 0.75 + 0.35 * vl * vl * vl) + amb);
  if (water > 0.0) {
    // the sky lying in the water, drawn out along it, and the sun's path on small ripples
    // (where on the water one looks comes from the ray: the picture knows its distance only in steps). A ripple finer than a pixel
    // fades away.
    float far = (C.camPos.y + 12.6) / max(-d.y, 0.02), px = far * far / 14.0 * C.viewport.w;
    float2 w = d.xz / length(d.xz) * far;
    float rip = (vnoise(float2(w.x * 0.10, w.y * 0.30 - C.camPos.w * 0.16)) - 0.5) * 0.62 / (1.0 + 0.10 * px * px)
              + (vnoise(float2(w.x * 0.24 + 9.0, w.y * 0.62 + C.camPos.w * 0.21)) - 0.5) * 0.44 / (1.0 + 0.40 * px * px);
    float3 sky = meadow_horizon(normalize(float3(d.x, 0.0, d.z)), HZ) * (mix(float3(0.62), float3(0.36, 0.47, 0.60), day) + 0.36 * rip);
    sky = mix(sky, float3(0.055, 0.080, 0.035) * (C.sunCol.rgb * 0.5 + amb * 1.4), saturate(a.r * a.r + 0.5 * rip * a.r) * 0.80);
    float2 sh = normalize(L.xz), dh = normalize(d.xz);
    float path = pow(saturate(dot(sh, dh)), 90.0);
    float glint = sstep(-0.12, 0.34, rip);
    sky += C.sunCol.rgb * path * (0.20 + 1.05 * glint * glint) * (1.0 - 0.6 * day);
    lit = mix(lit, sky, water);
  }
  lit += float3(1.5, 0.72, 0.25) * glass * sstep(0.25, 0.8, nt + 0.55 * saturate(1.0 - day - nt)) * 0.9;
  // the air: each ridge paler than the one before it, and mist lying in the hollows
  float3 air = meadow_horizon(d, HZ) * (1.0 - 0.36 * C.sunCol.w);      // (under a grey deck the sky down there is darker, see meadow_softSky)
  float f = 1.0 - exp(-dist * (0.00095 - 0.00022 * day + 0.0011 * C.sunCol.w + 0.0009 * S.c.y + 0.0007 * nt));
  f = max(f, 0.10);
  float low = exp(-max(y + 13.0, 0.0) / (5.0 + 9.0 * C.p2.w)) * sstep(60.0, 260.0, dist);
  f = 1.0 - (1.0 - f) * (1.0 - saturate(low * (0.26 + 0.72 * C.p2.w)) * (0.72 + 0.28 * vnoise(float2(az * 14.0 - C.camPos.w * 0.006, y * 0.12))));
  return mix(col, mix(lit, air * mix(0.86, 0.97, sstep(200.0, 2500.0, dist)), f), a.a);
}

// The real stars over the meadow (Stars.swift): how much of one toward d gets past the clouds and the far country
inline float meadow_pastAll(float3 d, float2 uv, constant Cam& C, texture2d<float> SKY, texture2d<float> LA) {
  float soft = SKY.sample(linClamp, uv, level(0.0)).a;
  float see = meadow_starlight(d, soft / max(1.0 - 0.92 * C.sunCol.w, 0.08), C) * soft;
  if (d.y < 0.105) {
    float el = asin(clamp(d.y, -1.0, 1.0)), az = atan2(d.x, -d.z);
    float2 at = float2((az + MEADOW_AZ) / (2.0 * MEADOW_AZ), 1.0 - (el - MEADOW_EL0) / (MEADOW_EL1 - MEADOW_EL0));
    if (at.y >= 0.0) see *= 1.0 - LA.sample(meadowLandS, at, level(max(0.0, log2(C.viewport.w * 8192.0 / (2.0 * MEADOW_AZ))))).a;
  }
  return see;
}
vertex StarOut meadow_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]], constant StarU& U [[buffer(2)]],
                              texture2d<float> SKY [[texture(8)]], texture2d<float> LA [[texture(4)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U);
  float4 c = C.viewProj * float4(C.camPos.xyz + w * 100.0, 1.0);
  if (w.y < 0.004 || c.w < 1.0 || abs(c.x) > c.w * 1.05 || abs(c.y) > c.w * 1.05) return star_none();
  float see = meadow_pastAll(w, ndcToUV(c.xy / c.w), C, SKY, LA);
  return see < 0.002 ? star_none() : star_point(w, S[vid], see, C.camPos.w, C, U);
}

// A shower of shooting stars, p = progress through its 70 seconds. All of them come from one spot high on the left, each gone
// in about a second: a small bright head and a fine tail that thins out to nothing.
inline float3 meadow_meteors(float3 d, float p, float px) {
  float3 sum = float3(0.0);
  float el = asin(clamp(d.y, -1.0, 1.0));
  if (el < 0.02) return sum;
  float2 at = float2(atan2(d.x, -d.z) * cos(el), el);
  for (int i = 0; i < 34; i++) {
    float h1 = hash2i(int2(i, 611)), h2 = hash2i(int2(i, 612)), h3 = hash2i(int2(i, 613)), h4 = hash2i(int2(i, 614));
    float u = (p - (0.02 + 0.93 * (float(i) + h1) / 34.0)) / (0.011 + 0.008 * h4);
    if (u < 0.0 || u > 1.0) continue;
    float2 from = float2(-0.42 + 0.85 * h2, 0.17 + 0.10 * h3);
    float2 way = normalize(from - float2(-0.95, 0.62));
    float len = 0.10 + 0.14 * h1 * h1;
    float2 head = from + way * len * u, q = at - head;
    float back = -dot(q, way), tail = len * min(u, 0.65) + 1e-4;
    float k = saturate(1.0 - back / tail);                                   // 1 at the head, 0 at the end of the tail
    float off = length(q + way * clamp(back, 0.0, tail));
    float w = max(px * (0.55 + 0.65 * k), 0.0009 * k);
    float shine = sstep(0.0, 0.2, u) * (1.0 - sstep(0.6, 1.0, u)) * (0.45 + 0.75 * h3 * h3);
    sum += mix(float3(0.55, 0.72, 1.0), float3(1.0, 0.97, 0.90), k * k) * exp(-off * off / (w * w)) * k * k * shine * 2.6;
  }
  return sum;
}

fragment float4 meadow_sky_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant MeadowS& S [[buffer(4)]], constant AtmosS& A [[buffer(10)]],
                              texture2d<float> SKY [[texture(8)]], texture2d<float> HZ [[texture(9)]],
                              texture2d<float> LA [[texture(4)]], texture2d<float> LB [[texture(5)]],
                              constant StarU& SU [[buffer(6)]], texture2d<float> band [[texture(6)]]) {
  float3 d = viewRay(in.ndc, C);
  float h = d.y;
  float4 soft = vc_read(SKY, ndcToUV(in.ndc));
  float3 col = soft.rgb;
  float oc = C.sunCol.w;
  if (soft.a > 0.002) {
    col += meadow_beyond(d, soft.a / max(1.0 - 0.92 * oc, 0.08), C, A, band, SU) * soft.a;
    // the moon in tonight's phase: clouds veil it
    float moonK = C.p3.y * (1.0 - C.sunDir.w);
    if (moonK > 0.001 && dot(d, MEADOW_MOON) > 0.9997) {
      float3 r3 = normalize(cross(MEADOW_MOON, float3(0.0, 1.0, 0.0))), u3 = cross(r3, MEADOW_MOON);
      float2 q = float2(dot(d, r3), dot(d, u3)) / MEADOW_MOON_R;
      float r = length(q), px = C.viewport.w / MEADOW_MOON_R, a = C.p2.y * 2.0 * M_PI_F;
      if (r < 1.0 + px) {
        q = float2(q.x * 0.94 - q.y * 0.34, q.y * 0.94 + q.x * 0.34);            // (it hangs a little askew)
        float3 n = float3(q, sqrt(saturate(1.0 - r * r)));
        float sun = sstep(-0.04, 0.22, dot(n, float3(sin(a), 0.0, -cos(a))));
        float seas = sstep(0.42, 0.66, fbmN(q * 1.7 + 4.0, 4)), rays = 0.92 + 0.16 * fbmN(q * 7.0 + 9.0, 3);
        float3 lit = float3(0.98, 0.95, 0.86) * (1.0 - 0.42 * seas) * rays * (0.72 + 0.28 * n.z) * sun;
        float open = soft.a / max(1.0 - 0.92 * oc, 0.08);
        col = mix(col, soft.rgb + float3(0.008, 0.010, 0.014) + lit, sstep(1.0 + px, 1.0 - px, r) * moonK * sstep(0.02, 0.95, open) * (1.0 - oc * 0.9));
      }
    }
  }
  // a meteor shower some night (p2.z - 2 = its progress)
  if (C.p2.z >= 2.0) col += meadow_meteors(d, C.p2.z - 2.0, C.viewport.w) * soft.a * soft.a;
  if (h < 0.105) col = meadow_land(col, d, C, S, A, LA, LB, HZ);
  // (only on a trip do we look this high: bright cloud all over the screen would dazzle)
  if (h > 0.40) col *= 1.0 - 0.55 * sstep(0.40, 0.72, h) * sstep(0.15, 0.75, dot(col, float3(0.3, 0.6, 0.1)));
  return float4(col, 1.0);
}
