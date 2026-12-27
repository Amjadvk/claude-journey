// Rainy window: what drives past (RainCars.swift). Each car is drawn into a small picture of its own, in the light of the town: the hour's sky
// on its wet paint, the lamps it passes, its own lamps; under it its shadow and what the wet road mirrors of it.
// Measures are the car's own: x forward, y up from the road, z to its right, in metres.

struct RainCOut { float4 pos [[position]]; float3 w; float3 l; float3 n; float3 ln; float2 c; float2 uv; float part [[flat]]; float mirror [[flat]]; };

inline float3 rain_carWorld(float3 l, constant RainCar& R) { return R.at.xyz + R.fwd.xyz * l.x + R.up.xyz * l.y + cross(R.fwd.xyz, R.up.xyz) * l.z; }
inline float3 rain_carTurn(float3 l, constant RainCar& R) { return R.fwd.xyz * l.x + R.up.xyz * l.y + cross(R.fwd.xyz, R.up.xyz) * l.z; }

// instance 0: upside down in the wet road; 1: the car itself
vertex RainCOut rain_car_vs(const device RainV* V [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]], constant RainCar& R [[buffer(1)]]) {
  RainV v = V[vid];
  float3 p = v.pos.xyz, n = v.nrm.xyz; float part = v.pos.w;
  RainCOut o; o.ln = n; o.uv = v.uv.zw;
  if (part == 2.0) {
    // a wheel rolls as far as the car has come, and the front ones steer
    float r = abs(v.nrm.w), a = -R.fwd.w / r, c = cos(a), s = sin(a); float3 m = float3(v.uv.xy, 0.0), q = p - m;
    q.xy = float2(q.x * c - q.y * s, q.x * s + q.y * c); n.xy = float2(n.x * c - n.y * s, n.x * s + n.y * c);
    if (v.nrm.w > 0.0) { float t = R.up.w, ct = cos(t), st = sin(t), z0 = p.z > 0.0 ? 0.6 : -0.6; if (abs(p.z) < 0.2) z0 = 0.0; q.z -= z0; q.xz = float2(q.x * ct - q.z * st, q.x * st + q.z * ct); q.z += z0; n.xz = float2(n.x * ct - n.z * st, n.x * st + n.z * ct); }
    p = q + m;
  } else p.y += R.sway.z + p.z * R.sway.x + p.x * R.sway.y;
  o.l = p;
  float up = iid == 0 ? -1.0 : 1.0;
  if (iid == 0) p.z += (vnoise(float2(p.y * 7.0 + R.look.z * 1.3, p.x * 2.0)) - 0.5) * 0.16 * saturate(p.y);      // (the road is not flat, and rain falls on it)
  o.w = rain_carWorld(float3(p.x, p.y * up, p.z), R); o.n = rain_carTurn(n, R); o.part = part; o.mirror = iid == 0 ? 1.0 : 0.0;
  float w = -o.w.z;
  o.c = o.w.xy / w;
  o.pos = float4((o.w.xy - R.view.xy * w) / R.view.zw, (w - 4.0) * 0.5 + (iid == 0 ? 0.5 * w : 0.0), w);
  return o;
}

// ------------------------------------------------------------------ windows: how far a point of a wall is from the glass (below 0: in it)
inline float rain_rmax(float a, float b, float r) { float2 q = float2(a, b) + r; return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r; }
// side: which wall. 0 left or right, 1 front, 2 back
inline float rain_window(int kind, int side, float3 l) {
  float az = abs(l.z);
  if (kind == 0) {
    float y = l.y + 0.045 * (l.x + 0.2) * (l.x + 0.2) + 0.09 * l.z * l.z, k = clamp((y - 0.88) / 0.66, 0.0, 1.15);
    if (side == 0) {
      float d = rain_rmax(max(y - 1.420, 0.985 - y), max(l.x - (mix(0.90, 0.36, k) - 0.150), mix(-1.28, -0.82, k * k * 0.5 + k * 0.5) + 0.200 - l.x) * 0.85, 0.075);
      return max(d, max(0.036 - abs(l.x + 0.20), 0.011 - abs(l.x - 0.42)));
    }
    if (side == 1) return rain_rmax(max(y - 1.415, 0.990 - y), az - (mix(0.715, 0.575, k) - 0.105), 0.07);
    return rain_rmax(max(y - 1.390, 1.040 - y), az - 0.42, 0.08);
  }
  if (kind == 2) {
    if (side == 0) {
      if (l.z < 0.0 && l.x > 2.98) return rain_rmax(abs(l.y - 1.72) - 0.56, abs(l.x - 3.38) - 0.27, 0.05);          // the door
      float x = (l.x + 3.62) / 0.82, i = clamp(floor(x), 0.0, 7.0);
      return rain_rmax(abs(l.y - 1.93) - 0.375, abs(l.x + 3.62 - (i + 0.5) * 0.82) - 0.365, 0.05);
    }
    if (side == 1) return rain_rmax(abs(l.y - 1.95) - 0.45, abs(az - 0.525) - 0.485, 0.09);
    return rain_rmax(abs(l.y - 1.95) - 0.30, az - 0.80, 0.08);
  }
  return 1.0;
}

// what surrounds it, as its wet paint mirrors it: the road, dark hillsides and houses, above them the sky of the hour
inline float3 rain_around(float3 r, float soft, constant RainU& U) {
  float edge = 0.20 + 0.10 * (vnoise(float2(atan2(r.x, -r.z) * 3.5, 4.0)) - 0.5) + 0.05 * (vnoise(float2(atan2(r.x, -r.z) * 11.0, 9.0)) - 0.5);
  float3 low = U.amb.rgb * mix(float3(0.10, 0.10, 0.095), float3(0.075, 0.100, 0.050), sstep(-0.15, 0.05, r.y)) + U.skyLo.rgb * 0.05;
  return mix(low, rain_skyAt(0.30 * r.y, U) * (0.85 + 0.25 * r.y), sstep(edge - 0.05 - soft, edge + 0.05 + soft, r.y));
}

// through its glass: seats, heads, and the light of the windows on the other side. p, v in the car's own measures
inline float3 rain_through(int kind, float3 p, float3 v, constant RainCar& R, constant RainU& U) {
  bool big = kind == 2;
  float3 lo = big ? float3(-3.95, 0.9, -1.10) : float3(-1.22, 0.55, -0.66), hi = big ? float3(3.90, 2.70, 1.10) : float3(0.84, 1.46, 0.66);
  float3 d = float3(abs(v.x) < 1e-4 ? 1e-4 : v.x, abs(v.y) < 1e-4 ? 1e-4 : v.y, abs(v.z) < 1e-4 ? 1e-4 : v.z), e = (mix(lo, hi, step(0.0, d)) - p) / d;
  float t = max(min(e.x, min(e.y, e.z)), 0.0); float3 q = p + d * t;
  float lit = R.look.w; bool wall = e.y > min(e.x, e.z);
  int side = e.z < e.x ? 0 : d.x > 0.0 ? 1 : 2;
  float3 warm = float3(1.0, 0.68, 0.34) * (big ? sstep(4.6, 1.2, q.x) * 0.75 + 0.25 : 1.0);       // (by the driver it is kept dark)
  float3 in = U.amb.rgb * (wall ? 0.045 : q.y > 1.2 ? 0.060 : 0.025) + warm * lit * (q.y > (big ? 2.55 : 1.4) ? 1.5 : wall ? 0.66 : 0.26);
  float open = wall ? sstep(0.02, -0.02, rain_window(kind, side, q)) : 0.0;
  float3 c = mix(in, rain_around(rain_carTurn(d, R), 0.05, U) * 0.62, open * (1.0 - 0.25 * lit));
  // who sits there: rows along both sides, then across
  float who = 0.0;
  for (int i = 0; i < 2; i++) {
    float z = (i == 0) == (d.z > 0.0) ? -0.34 : 0.34; if (big) z *= 1.75;
    float s = (z - p.z) / d.z; if (s < 0.0 || s > t) continue;
    float2 a = (p + d * s).xy; float pitch = big ? 0.82 : 0.90, x = big ? (a.x + 3.40) / pitch : (a.x + 1.02) / pitch, n = floor(x), f = (x - n - 0.5) * pitch, h = hash3i(int3(int(n), i + 7, int(R.look.y * 991.0)), 5u);
    float top = big ? 1.62 : 1.08, last = big ? 8.0 : 2.0;
    if (n < 0.0 || n >= last) continue;
    bool driver = !big && n == 1.0 && z > 0.0;
    who = max(who, sstep(0.015, -0.015, rain_rmax(abs(f + 0.12) - 0.075, a.y - top, 0.06)));
    if (h < 0.55 || driver) { float2 g = a - float2(a.x - f + 0.05, top + 0.13); who = max(who, max(sstep(0.012, -0.012, length(g * float2(1.0, 0.86)) - 0.105), sstep(0.015, -0.015, rain_rmax(abs(g.x + 0.01) - 0.13, g.y + 0.17, 0.10)))); }
  }
  if (!big) for (int i = 0; i < 2; i++) {
    float x = (i == 0) == (d.x > 0.0) ? -0.78 : 0.06, s = (x - p.x) / d.x; if (s < 0.0 || s > t) continue;
    float2 a = (p + d * s).zy; float z = abs(a.x) - 0.33; bool front = x > 0.0;
    who = max(who, sstep(0.015, -0.015, rain_rmax(front ? abs(z) - 0.22 : abs(a.x) - 0.58, a.y - 1.08, 0.07)));
    float h = hash3i(int3(front ? 1 : 0, a.x > 0.0 ? 3 : 5, int(R.look.y * 991.0)), 5u);
    if ((front && a.x > 0.0) || h < 0.45) who = max(who, max(sstep(0.012, -0.012, length(float2(z, a.y - 1.22) * float2(1.0, 0.86)) - 0.100), sstep(0.015, -0.015, rain_rmax(abs(z) - 0.19, a.y - 1.08, 0.09))));
  }
  return mix(c, U.amb.rgb * 0.016 + warm * lit * 0.040, who * 0.96);
}

// how dark it is on the road under it (g: metres from its middle, forward and to its right; size: half its length and width, where its axles are)
inline float rain_carShade(float2 g, constant RainCar& R, float4 size) {
  float wide = R.look.x > 0.5 && R.look.x < 1.5 ? mix(size.y, 0.34, sstep(0.3, 1.3, g.x)) : size.y;       // (the rickshaw has a narrow nose)
  float2 q = abs(g) - float2(size.x, wide) + float2(0.30, 0.14);
  float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0), a = 0.86 * sstep(0.62, -0.22, d) * sstep(0.95, 0.2, d);
  return max(a, 0.93 * sstep(0.16, 0.0, length(float2(max(min(abs(g.x - size.z), abs(g.x - size.w)) - 0.10, 0.0), max(abs(g.y) - wide + 0.10, 0.0)))));       // (darkest where the tyres stand)
}

// ------------------------------------------------------------------ the car
// (nothing is thrown away or blended here but the rickshaw's windscreen: then the GPU finds out by itself what is in front, and works out only that)
fragment float4 rain_car_fs(RainCOut in [[stage_in]], constant RainCar& R [[buffer(1)]], constant RainU& U [[buffer(2)]], constant float4& size [[buffer(3)]], texture2d<float> dist [[texture(2)]]) {
  float3 p = in.w, l = in.l, ln = normalize(in.ln), N = normalize(in.n), V = normalize(-p);
  int m = int(in.part + 0.5), kind = int(R.look.x + 0.5);
  float w = -p.z, hide = rain_covered(in.c, w, dist), flip = in.mirror;
  if (hide > 0.995) return float4(0.0);
  float keep = (1.0 - hide) * R.at.w, wetness = 0.0, shade = 0.0;
  if (flip > 0.5) {
    // in the wet road: only where there is road, best in the puddles, weaker the higher up on the car it is
    float3 g = p * (dot(R.at.xyz, R.up.xyz) / dot(p, R.up.xyz)), d = g - R.at.xyz; float2 at = float2(dot(d, R.fwd.xyz), dot(d, cross(R.fwd.xyz, R.up.xyz)));
    float nvr = saturate(dot(R.up.xyz, normalize(-g)));
    wetness = sstep(-1.75, -1.25, at.y) * sstep(4.8, 4.2, at.y) * (0.45 + 0.55 * sstep(0.35, 0.65, vnoise(g.xz * float2(0.9, 0.7) + 4.0))) * (0.12 + 0.88 * pow(1.0 - nvr, 3.0)) * exp(-l.y * 0.55) * 0.85;
    shade = rain_carShade(at, R, size) * (1.0 - 0.75 * rain_haze(g));
    if (wetness < 0.012) return float4(0.0, 0.0, 0.0, shade * keep);
    V = normalize(V - 2.0 * dot(V, R.up.xyz) * R.up.xyz);         // (seen from under the road)
  }
  float px = length(fwidth(l)) * 0.60 + 1e-4, own = R.look.y, curl = length(fwidth(N));       // (curl: how much it bends within one point: thin rods must not glitter)
  if (dot(N, V) < 0.0) N = m == 11 || m == 6 ? -N : normalize(N - 1.02 * dot(N, V) * V);
  float3 alb = float3(0.2), glow = float3(0.0), inside = float3(0.0);
  float ao = 1.0, coat = 0.0, rough = 0.40, metal = 0.0, pane = 0.0, alpha = 1.0;
  float mud = sstep(0.62, 0.20, l.y + 0.16 * (vnoise(l.xz * 6.0 + l.y * 4.0) - 0.5)) * 0.55;
  float low = mix(0.42, 1.0, sstep(0.05, 0.75, l.y));
  if (m == 0) {
    coat = 1.0; ao = low;
    int side = abs(ln.z) > abs(ln.x) ? 0 : ln.x > 0.0 ? 1 : 2;
    float az = abs(l.z), d = 1.0, seam = 1.0, trim = 0.0, black = 0.0, bars = 0.0;
    alb = R.paint.rgb;
    if (kind == 0) {
      bool roof = l.y > 0.93;
      float y = l.y + 0.045 * (l.x + 0.2) * (l.x + 0.2) + 0.09 * l.z * l.z;
      if (R.paint.w > 0.5) alb = mix(alb, R.paint.w > 1.5 ? float3(0.62, 0.58, 0.48) : float3(0.66, 0.40, 0.035), sstep(px, -px, max(0.962 - y, abs(l.x + 0.19) - 1.20 + 0.55 * (y - 0.93))));      // a cream roof, or the yellow one of a taxi
      if (roof) d = max(rain_window(0, side, l), (ln.y - 0.74) * 0.22);
      if (side == 0 && az > 0.45) {
        // doors: two on each side, the rear one cut round by its fender
        float rear = length(float2(l.x + 1.24, l.y - 0.335)) - 0.56;
        float door = max(max(abs(l.x + 0.20) - 0.76, 0.34 - l.y), max(y - 1.47, -rear));
        seam = min(abs(door), max(abs(l.x + 0.20), max(0.34 - l.y, y - 0.97)));
        trim = sstep(px, -px, max(abs(l.y - 0.815 + 0.012 * l.x * l.x) - 0.009, abs(l.x) - 1.75));
      }
      // the lids of bonnet and boot, as they lie between the fenders
      if (ln.y > 0.55 && az < 0.60) { float e = l.x > 0.0 ? rain_rmax(az - 0.47 + 0.05 * (l.x - 0.9), abs(l.x - 1.38) - 0.46, 0.10) : rain_rmax(az - 0.45, abs(l.x + 1.66) - 0.30, 0.10); if (y < 1.0) seam = min(seam, abs(e)); }
      if (side == 1 && l.x > 1.7) {
        // the grille: a wide mouth, chrome bars with the dark behind them
        float g = rain_rmax(abs(l.y - 0.655) - 0.105, az - 0.40 + 0.30 * abs(l.y - 0.655), 0.07), b = abs(fract((l.y - 0.55) / 0.042) - 0.5) * 0.042;
        float in_ = sstep(px, -px, g); black = in_; trim = max(trim * (1.0 - in_), max(in_ * mix(0.55, sstep(0.013 + px, 0.013 - px, b), saturate(0.012 / px)), sstep(0.016 + px, 0.016 - px, abs(g))));
      }
    } else if (kind == 2) {
      float3 top = R.paint.w > 1.5 ? float3(0.60, 0.62, 0.60) : float3(0.62, 0.53, 0.33);
      alb = mix(alb, top, sstep(1.42 - px, 1.42 + px, l.y));
      alb = mix(alb, R.paint.rgb, sstep(px, -px, abs(l.y - 2.42) - 0.045)); alb = mix(alb, top, sstep(px, -px, abs(l.y - 1.18) - 0.030));
      if (l.y > 1.0) d = max(rain_window(2, side, l), (ln.y - 0.72) * 0.25);
      if (side == 0) {
        seam = min(abs(fract((l.x + 0.1) / 1.64) - 0.5) * 1.64 + step(1.36, l.y), l.z < 0.0 ? abs(rain_rmax(abs(l.y - 1.40) - 0.92, abs(l.x - 3.38) - 0.36, 0.04)) : 1.0);
        if (l.x < 2.9 && d < 0.05) {
          // no glass in these: tin shutters, let down as far as each of them wants, and bars to hold on to
          float i = clamp(floor((l.x + 3.62) / 0.82), 0.0, 7.0), h = hash3i(int3(int(i), l.z > 0.0 ? 1 : 2, int(own * 991.0)), 5u), down = 2.305 - 0.75 * (0.08 + 0.80 * h * h);
          float shut = sstep(down - px, down + px, l.y) * sstep(px, -px, d), bar = 1.0;
          for (int b = 0; b < 3; b++) bar = min(bar, abs(l.y - 1.68 - 0.13 * float(b)) - 0.010);
          float3 tin = mix(float3(0.16, 0.24, 0.27), float3(0.30, 0.27, 0.22), step(0.5, fract(h * 7.0))) * (0.8 + 0.2 * sin(l.y * 130.0) * saturate(0.012 / px));
          alb = mix(alb, tin, shut); coat = mix(coat, 0.3, shut); d = max(d, l.y - down); bars = sstep(px, -px, bar) * 0.85;
        }
      }
      if (side == 1) {
        float g = rain_rmax(abs(l.y - 0.98) - 0.17, az - 0.50, 0.05); black = sstep(px, -px, g); trim = black * sstep(0.014 + px, 0.014 - px, abs(fract(l.y / 0.068) - 0.5) * 0.068) * 0.7;
        float sign = sstep(px, -px, rain_rmax(abs(l.y - 2.565) - 0.085, az - 0.55, 0.03)); black = max(black, sign); glow += float3(1.0, 0.62, 0.22) * sign * R.look.w * 0.09 * (0.7 + 0.3 * vnoise(float2(l.z * 9.0, 2.0)));
      }
    } else {
      // the rickshaw: dark below, a light line along its waist
      trim = 0.0; float line = sstep(px, -px, abs(l.y - 0.80) - 0.014) * step(0.50, az) * step(l.x, 0.1);
      alb = mix(alb, float3(0.60, 0.40, 0.05), line);
      if (side == 1 && l.x > 0.9) { float g = rain_rmax(abs(l.y - 0.64) - 0.035, az - 0.16, 0.02); black = sstep(px, -px, g); }
      float in_ = sstep(0.0, -0.06, max(abs(l.x) - 1.20, az - 0.57)) * step(0.38, l.y); ao *= mix(1.0, 0.45, in_);
    }
    // under its fenders it is dark
    float2 ax = kind == 0 ? float2(1.24, -1.24) : kind == 1 ? float2(1.00, -0.86) : float2(2.45, -1.95); float wr = kind == 0 ? 0.375 : kind == 1 ? 0.262 : 0.535, wy = kind == 0 ? 0.335 : kind == 1 ? 0.225 : 0.46;
    float hole = min(length(float2(l.x - ax.x, l.y - wy)), length(float2(l.x - ax.y, l.y - wy))) - wr;
    if (abs(ln.z) < 0.6 || hole < 0.0) ao *= mix(0.10, 1.0, sstep(-0.01, 0.045, hole));
    alb = mix(alb, float3(0.012), sstep(0.0055 + px, 0.0055 - px * 0.5, seam) * min(1.0, 0.009 / px) * 0.85);
    alb = mix(alb, float3(0.014, 0.014, 0.015), black); coat *= 1.0 - 0.7 * black;
    metal = trim;
    if (d < 0.045 && kind != 1) {
      // its rubber, a bright frame round it, then the pane
      float rub = sstep(0.018 + px, 0.018 - px, d); metal = max(metal * (1.0 - rub), kind == 0 ? sstep(0.040 + px, 0.040 - px, d) * (1.0 - rub) : 0.0);
      alb = mix(alb, float3(0.012), rub); coat = mix(coat, 0.4, rub);
      pane = sstep(px, -px, d);
      if (pane > 0.0) {
        float3 v = float3(dot(-V, R.fwd.xyz), dot(-V, R.up.xyz), dot(-V, cross(R.fwd.xyz, R.up.xyz)));
        inside = rain_through(kind, l, v, R, U) * (1.0 - bars);
        if (side == 1) {
          // wipers: two arms that sweep together; where they have just been the glass is clear
          float t = R.look.z * 2.6, a = 0.15 + 1.25 * (0.5 - 0.5 * cos(t)), y0 = kind == 0 ? 0.965 : 1.50, long_ = kind == 0 ? 0.40 : 0.62, zz = kind == 0 ? 0.27 : 0.42; float arm = 1.0;
          for (int k = 0; k < 2; k++) { float2 q = float2(l.z - (k == 0 ? -zz * 0.35 : zz * 1.45), l.y - y0) , dir = float2(-cos(a), sin(a)); float h = clamp(dot(q, dir), 0.0, long_); arm = min(arm, length(q - dir * h) - 0.006 - 0.004 * step(0.12, h)); }
          inside = mix(inside, float3(0.004), sstep(px, -px, arm) * min(1.0, 0.012 / px + 0.3));
        }
      }
    }
    alb = mix(alb, float3(0.115, 0.075, 0.045), mud * (1.0 - pane)); coat *= 1.0 - 0.6 * mud; metal *= 1.0 - 0.6 * mud;
  } else if (m == 1) { metal = 1.0; ao = low; }
  else if (m == 2) {
    float r = in.uv.x, wr = kind == 0 ? 0.325 : kind == 1 ? 0.225 : 0.46, k = r / wr;       // tyre, rim, a hub cap that shows that it turns
    alb = float3(0.020, 0.020, 0.021); rough = 0.55; coat = 0.25; ao = mix(0.35, 1.0, sstep(0.0, 0.5, l.y));
    if (k < 0.615) { alb = kind == 0 ? mix(float3(0.42, 0.39, 0.33), float3(0.30), step(k, 0.4)) : kind == 1 ? float3(0.30, 0.29, 0.27) : float3(0.22, 0.045, 0.035); coat = 0.6;
      float hole = length(float2(k - 0.47, (fract(in.uv.y / 6.2831853 * 8.0) - 0.5) * 0.36)) - 0.045; alb *= mix(1.0, 0.12, sstep(0.02, -0.02, hole)); metal = kind == 0 ? sstep(0.36, 0.33, k) : 0.0; }
    alb = mix(alb, float3(0.115, 0.075, 0.045), 0.30 * step(0.6, k)); ao *= sstep(-0.02, 0.10, abs(ln.z)) * 0.5 + 0.5;
  } else if (m == 3) {
    float on = R.lamp2.z, f = saturate(dot(N, V)); alb = float3(0.55); coat = 1.0;
    float rib = 0.85 + 0.15 * sin(l.z * 260.0) * saturate(0.010 / px);
    glow = float3(1.0, 0.86, 0.62) * on * rib * (0.35 + 5.5 * pow(saturate(dot(R.fwd.xyz, V)), 3.0)) * (0.5 + 0.5 * f);
  } else if (m == 4) { alb = float3(0.42, 0.018, 0.012); coat = 1.0; glow = float3(1.0, 0.055, 0.020) * (0.16 + 1.5 * R.lamp2.z) * saturate(0.3 - dot(R.fwd.xyz, V)); }
  else if (m == 5) { alb = float3(0.018); coat = 0.5; ao = low; }
  else if (m == 6) { alb = float3(0.60, 0.58, 0.50) * (1.0 - 0.4 * mud); coat = 0.3; }
  else if (m == 7) {
    // canvas, wet, over its bars; from inside it is dark
    float3 c = float3(-0.30, 1.25, 0.0) - l; float out_ = sstep(0.05, -0.05, dot(ln, normalize(c))); alb = mix(float3(0.10, 0.075, 0.030), float3(0.62, 0.365, 0.025), out_) * (0.88 + 0.12 * cos((l.x + 0.36) * 17.0)); ao = mix(0.30, 1.0, out_); coat = 0.45 * out_; rough = 0.45;
    float hem = sstep(0.030 + px, 0.030 - px, l.y - 0.965); alb = mix(alb, float3(0.02), hem);
  } else if (m == 8) { alb = float3(0.20, 0.040, 0.030); ao = 0.34; coat = 0.25; }
  else if (m == 9) { alb = l.y > 0.85 ? float3(0.36, 0.27, 0.15) : float3(0.12, 0.11, 0.10); ao = 0.42; }
  else if (m == 10) { alb = l.y > 1.415 - 0.25 * (l.x - 0.10) || (l.x < 0.03 && l.y > 1.31) ? float3(0.012) : float3(0.24, 0.125, 0.070); ao = 0.50; }
  else if (m == 11) { alpha = 0.0; coat = 1.0; alb = float3(0.0); }
  else if (m == 12) { alb = float3(0.60, 0.22, 0.02); coat = 1.0; }
  else if (m == 13) { alb = float3(0.10, 0.17, 0.26) * (0.85 + 0.3 * vnoise(l.xz * 3.0)); coat = 0.55; rough = 0.35; float rope = min(abs(fract(l.x / 0.62 + 0.12 * l.z) - 0.5) * 0.62, abs(l.z - 0.22 * sin(l.x * 3.0))); alb = mix(alb, float3(0.33, 0.25, 0.13), sstep(0.014 + px, 0.014 - px, rope)); ao = mix(0.5, 1.0, sstep(2.70, 2.92, l.y)); }
  else { alb = float3(0.045); ao = low; coat = 0.2; }

  // the sky's light, as on the town
  float up = saturate(0.5 + 0.5 * N.y), light = mix(0.30, 1.0, up) * (0.82 + 0.25 * saturate(dot(N, normalize(float3(0.6, 0.5, 0.5)))));
  float haze = rain_haze(p), nv = saturate(dot(N, V));
  float3 c = U.amb.rgb * alb * light * ao * (1.0 - metal);
  // the wet skin mirrors what is round it
  float3 r = reflect(-V, N);
  if (ln.y > 0.3) r = normalize(r + float3(vnoise(l.xz * 34.0) - 0.5, 0.0, vnoise(l.zx * 34.0 + 9.0) - 0.5) * 0.10 * saturate(0.03 / px));       // (drops stand on it)
  float fr = 0.045 + 0.955 * pow(1.0 - nv, 5.0); float3 env = rain_around(r, m == 1 ? 0.02 : 0.05, U) * mix(0.35, 1.0, ao);
  if (pane > 0.0) c = mix(c, inside, pane);
  c = c * (1.0 - fr * max(coat, pane)) + env * mix(fr * max(coat, pane), 0.62, metal);
  // the low sun on it
  if (U.sun.w > 0.0) { float3 s = normalize(float3(U.sunDir.xy, -1.0)); c += U.sun.rgb * U.sun.w * (alb * saturate(dot(N, s)) * 0.30 * (1.0 - metal) + max(coat, metal) * min(rain_ggx(N, V, s, max(0.16, min(curl * 0.7, 0.8)), 0.05), 6.0) * 0.30 / (1.0 + 5.0 * curl)); }
  // lamps it passes
  for (int i = 0; i < 4; i++) {
    float3 d = R.near[i * 2].xyz - p, e = R.near[i * 2 + 1].rgb; if (e.r + e.b < 0.01) continue;
    float d2 = dot(d, d), nl; float3 L = d * rsqrt(d2); nl = dot(N, L);
    float sp = nl > 0.0 ? min(rain_ggx(N, V, L, max(rough * 0.55, min(curl * 0.7, 0.8)), 0.05), 9.0) * max(max(coat, pane), metal) / (1.0 + 5.0 * curl) : 0.0;
    c += e / (d2 + 0.35) * (alb * ao * saturate(nl * 0.85 + 0.15) * 0.32 * (1.0 - pane) * (1.0 - metal) + sp * 0.75);
  }
  c += glow * (flip > 0.5 ? 0.10 : 1.0);         // (the road draws the lamps out long: rain_carGlow)
  if (m == 11) { alpha = fr * 0.9 + 0.05; c = env * fr; }
  // the air between us
  float2 q = in.c; float3 far = rain_townLight(float4(0.0, 0.0, 0.0, haze * 0.86), float3(0.0), q, U);
  c = c * (1.0 - haze) + far * alpha;
  if (flip > 0.5) { c *= wetness * 0.92; alpha = wetness + shade * (1.0 - wetness); }
  else if (m != 11) alpha = 1.0;
  return float4(c * keep, alpha * keep);
}

// ------------------------------------------------------------------ the shade under it
struct RainCShade { float4 pos [[position]]; float3 l; float2 c; float w; };
vertex RainCShade rain_carshade_vs(uint vid [[vertex_id]], constant RainCar& R [[buffer(1)]], constant float4& size [[buffer(3)]]) {
  float2 k = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  RainCShade o; o.l = float3(k.x * (size.x + 0.9), 0.0, k.y * (size.y + 0.9));
  float3 p = rain_carWorld(o.l, R); o.w = -p.z; o.c = p.xy / o.w;
  o.pos = float4((p.xy - R.view.xy * o.w) / R.view.zw, 0.5 * o.w, o.w);
  return o;
}
fragment float4 rain_carshade_fs(RainCShade in [[stage_in]], constant RainCar& R [[buffer(1)]], constant float4& size [[buffer(3)]], texture2d<float> dist [[texture(2)]]) {
  float3 p = rain_carWorld(in.l, R);          // (worked out here: over so large a square the corners' own places do not blend right)
  return float4(0.0, 0.0, 0.0, rain_carShade(in.l.xz, R, size) * (1.0 - rain_covered(p.xy / -p.z, -p.z, dist)) * (1.0 - 0.75 * rain_haze(p)) * R.at.w);
}

// ------------------------------------------------------------------ soft, for the misted pane and the half clear one
struct RainCSoft { float4 pos [[position]]; float2 c; };
vertex RainCSoft rain_carsoft_vs(uint vid [[vertex_id]], constant RainCar& R [[buffer(1)]], constant float4& how [[buffer(3)]]) {
  float2 k = float2(float(vid & 1) * 2.0 - 1.0, float(vid >> 1) * 2.0 - 1.0);
  RainCSoft o; o.c = R.view.xy + k * (R.view.zw + how.x);
  o.pos = float4((o.c - RAIN_MID) / RAIN_HALF, 0.0, 1.0);
  return o;
}
fragment float4 rain_carsoft_fs(RainCSoft in [[stage_in]], constant RainCar& R [[buffer(1)]], constant float4& how [[buffer(3)]], texture2d<float> car [[texture(0)]]) {      // how: x radius (tangents), y the level to read
  constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_zero);
  float4 sum = float4(0.0);
  for (int i = 0; i < 28; i++) {
    float r = sqrt((float(i) + 0.5) / 28.0) * how.x, t = float(i) * 2.399963; float2 k = (in.c + float2(cos(t), sin(t)) * r - R.view.xy) / R.view.zw;
    float4 x = car.sample(s, float2(k.x, -k.y) * 0.5 + 0.5, level(how.y)); sum += float4(min(x.rgb, 1.2 * x.a), x.a);          // (the lamps themselves come as discs)
  }
  return sum / 28.0;
}
