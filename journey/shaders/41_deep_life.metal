// The deep sea, alive: where every fish, jellyfish, strand of kelp, speck and bubble is, moved on once a frame (DeepLife.swift).
// They all feel the same water: the flow the pointer and the windows push around (07_stir). Fish see the pointer itself too.

struct deep_Life {
  float4 time;      // x now, y seconds of one step, z how many steps, w 1: start everything where it belongs
  float4 eye;       // xyz, w tan of half the view's height
  float4 right;     // xyz, w width / height
  float4 up;        // xyz, w how interesting a resting pointer has become 0…1
  float4 fwd;       // xyz, w how much the pointer counts (over the open sea) 0…1
  float4 pointer;   // xy where on screen (heights from the middle, up positive), zw its speed (heights a second)
  float4 ball;      // the mascot's glass ball: xy where (heights from the bottom left), z radius, w how far away
  float4 info;      // x bubbles let loose now, y the first one's place in the buffer, z how many fish, w whether they need to keep out of each other's way 0…1
  float4 more;      // x the time the stirred water goes by (stir_eddies), y night 0…1
};
struct deep_Spawn { float4 at; float4 go; };   // at: xy where (heights, from the bottom left), z radius, w how far away; go: xy speed, z seed, w life (s)

// where something is on screen: heights from the middle, and how far away
inline float3 deep_seen(float3 p, constant deep_Life& U) {
  float3 v = p - U.eye.xyz;
  float z = max(dot(v, U.fwd.xyz), 0.3);
  return float3(dot(v, U.right.xyz), dot(v, U.up.xyz), z * 2.0 * U.eye.w) / float3(z * 2.0 * U.eye.w, z * 2.0 * U.eye.w, 2.0 * U.eye.w);
}
// the water at a place on the main screen, right and up positive: what flows there and the small eddies in it
inline float2 deep_water_at(float2 uv, constant deep_Life& U, texture2d<float> flow, texture2d<float> dye, thread float& wake) {
  wake = dye.sample(stirZero, uv, level(0)).x;
  float2 w = stir_wind(uv, flow);
  if (wake > 0.01) w += stir_eddies(uv * float2(U.right.w, 1.0), U.more.x, wake) * float2(1.0, -1.0);
  return w;
}
inline float2 deep_uv(float2 q, constant deep_Life& U) { return float2(q.x / U.right.w + 0.5, 0.5 - q.y); }
// a push across the screen (heights) as one in the world, for something that far away
inline float3 deep_across(float2 d, float z, constant deep_Life& U) { return (U.right.xyz * d.x + U.up.xyz * d.y) * z * 2.0 * U.eye.w; }

// ------------------------------------------------------------------ fish
// Each has a place in its school that wanders along as it always did, and swims to be there: it turns with its head first,
// at the rate a fish of its size can, and never moves any other way than forward.
kernel void deep_swim(device deep_Swim* S [[buffer(0)]], const device deep_Fish* F [[buffer(1)]], constant deep_Life& U [[buffer(2)]],
                      constant deep_School* K [[buffer(3)]], constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]],
                      uint id [[thread_position_in_grid]]) {
  deep_Fish f = F[id];
  constant deep_School& sc = K[int(f.info.x + 0.5)];
  float t = U.time.x, dt = U.time.y;
  float size = f.off.w;
  float3 slot = deep_slot(sc, f, t);
  float3 slotV = (deep_slot(sc, f, t + 0.2) - deep_slot(sc, f, t - 0.2)) / 0.4;
  float cruise = max(length(slotV), 0.05);
  deep_Swim s = S[id];
  if (U.time.w > 0.5 || distance(s.pos.xyz, slot) > 26.0) {
    s.pos = float4(slot, f.info.y * 3.0); s.vel = float4(slotV, 0.0); s.turn = float4(0.0, 0.0, 0.0, 1.0); s.body = float4(0.0);
    S[id] = s;
    return;
  }
  int i0 = int(sc.radii.w + 0.5), n = int(sc.motion.w + 0.5);
  float h1 = hash2i(int2(int(id), 501)), h2 = hash2i(int2(id, 502)), h3 = hash2i(int2(id, 503)), h4 = hash2i(int2(id, 504));
  // how quick it is: small fish flick away, large ones give way
  float big = sstep(0.36, 0.9, size), huge = sstep(1.0, 2.5, size);
  float burst = mix(mix(1.5 + 4.2 * size, 1.15, big), 0.55, huge) * (0.8 + 0.4 * h4);
  float turnCalm = mix(mix(1.5, 0.7, big), 0.22, huge), turnFast = mix(mix(9.0, 2.6, big), 0.4, huge);
  float quick = mix(mix(20.0, 7.0, big), 2.0, huge);
  float3 h = normalize(s.vel.xyz);
  float speed = length(s.vel.xyz);

  // room to its neighbours
  float3 room = float3(0.0);
  if (U.info.w > 0.0) for (int i = i0; i < i0 + n; i++) {        // (at rest each has its own place anyway)
    float3 d = s.pos.xyz - S[i].pos.xyz;
    float l2 = dot(d, d), r = size * 1.45;
    if (l2 < r * r && i != int(id)) { float l = sqrt(l2) + 1e-4; room += d / l * (1.0 - l / r); }
  }
  room *= U.info.w;

  int steps = int(U.time.z + 0.5);
  for (int k = 0; k < steps; k++) {
    float3 q = deep_seen(s.pos.xyz, U);
    float near = exp(-max(q.z - 9.0, 0.0) * 0.055);          // what is far away hardly minds
    // the pointer
    float2 d = q.xy - U.pointer.xy, pv = U.pointer.zw;
    float dist = length(d) + 1e-4, sp = length(pv);
    float R = (mix(0.05, 0.165, saturate(sp * 5.0)) + 0.15 * saturate((sp - 0.4) / 1.3)) * near * mix(1.0, 1.3, huge);
    float threat = U.fwd.w * sstep(R, R * 0.45, dist);
    float2 away = d / dist;
    if (sp > 0.05) {
      // out of its way rather than ahead of it
      float2 g = pv / sp, side = d - g * dot(d, g);
      float ahead = saturate(dot(d / dist, g) * 1.5) * saturate(sp * 1.5);
      side = length(side) > 0.004 ? normalize(side) : float2(-g.y, g.x) * (h1 < 0.5 ? 1.0 : -1.0);
      away = normalize(mix(away, side, ahead * 0.75) + 1e-5);
    }
    // windows on the move
    float2 uv = deep_uv(q.xy, U);
    for (int i = 0; i < int(D.info.x); i++) {
      float ws = length(D.moves[i].xy) * D.moves[i].z;
      if (ws < 0.03) continue;
      float e = desk_edge(uv, D.rects[i], U.right.w), Rw = (0.07 + 0.12 * saturate(ws)) * near;
      float tw = sstep(Rw, 0.0, max(e, 0.0)) * saturate(ws * 5.0);
      if (tw <= threat) continue;
      threat = tw;
      float2 c = clamp(uv, D.rects[i].xy, D.rects[i].zw), o = (uv - c) * float2(U.right.w, -1.0);
      float2 g = D.moves[i].xy * float2(1.0, -1.0);
      away = normalize((length(o) > 1e-4 ? normalize(o) : float2(0.0)) + g / max(length(g), 0.01) * 0.6 + 1e-5);
    }
    float fear = s.vel.w;
    fear = threat > fear ? fear + (threat - fear) * min(1.0, dt * 16.0) : max(threat, fear * exp(-dt * mix(1.3, 0.7, big)));

    // where it wants to go: its place in the school, or round a pointer that has been lying still for a while
    float3 err = slot - s.pos.xyz, go = slotV;
    float cur = U.up.w * step(h3, 0.55) * sstep(0.34, 0.24, dist) * near * (1.0 - big);
    if (cur > 0.0) {
      float2 ring = U.pointer.xy + d / dist * (0.075 + 0.07 * h2);
      float2 tang = float2(-d.y, d.x) / dist;
      err = mix(err, deep_across(ring - q.xy, q.z, U), cur);
      go = mix(go, deep_across(tang * 0.05, q.z, U), cur);
    }
    float3 want = err + go * 1.3 + room * size * 1.5;
    want.y += max(0.0, -4.1 - s.pos.y) * 2.0;
    float far = length(err);
    float3 dir = normalize(want + h * 0.02);
    float pace = clamp(length(go) + dot(err, h) * 0.8, cruise * 0.45, cruise * (1.6 + 1.2 * sstep(0.5, 2.5, far)));
    // each turns off its own way
    float a = (h1 - 0.5) * 1.7, ca = cos(a), sa = sin(a);
    away = float2(away.x * ca - away.y * sa, (away.x * sa + away.y * ca) * 0.75);
    float3 flee = normalize(U.right.xyz * away.x + U.up.xyz * away.y + U.fwd.xyz * (h2 - 0.42) * 0.9 + h * 0.35);
    dir = normalize(mix(dir, flee, sstep(0.04, 0.45, threat)) + h * fear * (1.0 - threat) * 0.8 + room * fear * 0.9);
    pace = mix(pace, burst, max(threat, fear * 0.75));
    // fish hardly ever stand on their heads: steep only where we see them from the side
    float level = 0.12 + 0.5 * abs(dot(dir, U.right.xyz));
    dir.y = clamp(dir.y, -level, level);
    dir = normalize(dir);

    // turn: head first, as fast as it can and no faster
    float3 ax = cross(h, dir);
    float sn = length(ax), ang = atan2(sn, dot(h, dir));
    ax = sn > 1e-3 ? ax / sn : float3(0.0, 1.0, 0.0);
    float3 w = ax * min(ang * mix(2.2, 9.0, fear), mix(turnCalm, turnFast, max(fear, threat)));
    s.turn.xyz += (w - s.turn.xyz) * (1.0 - exp(-dt * quick));
    h = normalize(h + cross(s.turn.xyz, h) * dt);
    float dv = pace - speed;
    speed += clamp(dv, -dt * burst * 1.6, dt * burst * mix(7.0, 1.5, big));
    // the water itself carries it a little
    float2 fl = stir_wind(uv, flow);
    s.pos.xyz += h * speed * dt + deep_across(fl / (1.0 + length(fl)), q.z, U) * 0.05 * near * (1.0 - big * 0.7) * dt;

    // tail beats: quick and wide in a burst
    float beat = clamp(0.55 + 0.45 * speed / cruise, 0.5, mix(3.4, 1.8, big));
    s.pos.w += sc.extra.x * (0.85 + 0.3 * f.info.z) * beat * dt;
    float wide = 0.85 + 0.75 * saturate((speed / cruise - 1.0) * 0.4);
    s.turn.w += (wide - s.turn.w) * (1.0 - exp(-dt * 10.0));
    float bend = clamp(s.turn.y * size / max(speed, 0.2 * burst) * 1.3, -1.15, 1.15);
    s.body.x += (bend - s.body.x) * (1.0 - exp(-dt * 14.0));
    s.body.y += (clamp(s.turn.y * 0.10, -0.5, 0.5) - s.body.y) * (1.0 - exp(-dt * 7.0));
    s.vel = float4(h * speed, fear);
  }
  if (any(isnan(s.pos)) || any(isnan(s.vel))) { s.pos = float4(slot, 0.0); s.vel = float4(slotV, 0.0); s.turn = float4(0.0); s.body = float4(0.0); }
  S[id] = s;
}

// ------------------------------------------------------------------ jellyfish
kernel void deep_float(device deep_Drift* S [[buffer(0)]], const device deep_Jelly* J [[buffer(1)]], constant deep_Life& U [[buffer(2)]],
                       constant deep_Way* Y [[buffer(4)]],
                       constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]], uint id [[thread_position_in_grid]]) {
  deep_Jelly j = J[id];
  deep_Drift s = S[id];
  float dt = U.time.y, ph = j.info.y;
  float3 c = Y[id].at.xyz;
  float2 tl = Y[id].lean.xy;
  s.home = Y[id].at;
  if (U.time.w > 0.5) {
    for (int i = 0; i < 5; i++) s.at[i] = float4(0.0);
    s.vel = float4(0.0); s.tilt = float4(tl, 0.0, 0.0);
    s.pump = float4(fract(U.time.x * 0.25 + ph * 0.159), 0.0, 0.0, 0.0);
    S[id] = s;
    return;
  }
  float len = j.info.w * j.pos.w * deep_forward(j) * 2.8;
  for (int k = 0; k < int(U.time.z + 0.5); k++) {
    float3 q = deep_seen(c + s.at[0].xyz, U);
    float near = 1.0 / (1.0 + 0.07 * max(q.z - 5.0, 0.0));
    float2 w = stir_wind(deep_uv(q.xy, U), flow);
    float3 push = deep_across(w / (1.0 + 0.5 * length(w)), q.z, U) * 0.20 * near;
    // the pointer coming close startles it: it pumps hard, away
    float2 d = q.xy - U.pointer.xy;
    float dist = length(d) + 1e-4, sp = length(U.pointer.zw);
    float fright = U.fwd.w * sstep(0.20, 0.06, dist) * saturate(sp * 3.0) * near;
    s.pump.y = max(fright, s.pump.y * exp(-dt * 0.45));
    float2 aw = d / dist * s.pump.y * U.fwd.w * sstep(0.45, 0.15, dist);
    float con = deep_squeeze(s.pump.x);
    float3 acc = (push - s.vel.xyz) * 0.9 - s.at[0].xyz * 0.10 + deep_across(aw, q.z, U) * 0.16 * (0.3 + con);
    s.vel.xyz += acc * dt;
    s.at[0].xyz += s.vel.xyz * dt;
    // arms and tentacles: every part follows the one above it, and feels the water where it is itself
    for (int i = 1; i < 5; i++) {
      float3 p = c + s.at[i].xyz + float3(sin(tl.x), -cos(tl.x), 0.0) * len * float(i) * 0.25;
      float3 qi = deep_seen(p, U);
      float2 wi = stir_wind(deep_uv(qi.xy, U), flow);
      s.at[i].xyz += ((s.at[i - 1].xyz - s.at[i].xyz) * 2.6 + deep_across(wi / (1.0 + 0.5 * length(wi)), q.z, U) * 0.26 * near) * dt;
    }
    // it leans into its way, and rocks back
    float2 lean = tl + clamp(float2(-s.vel.x, s.vel.z) * 0.9, -0.7, 0.7);
    s.tilt.zw += ((lean - s.tilt.xy) * 5.0 - s.tilt.zw * 1.6) * dt;
    s.tilt.xy += s.tilt.zw * dt;
    s.pump.x = fract(s.pump.x + (0.2 + 0.1 * fract(ph * 0.37)) * (1.0 + 2.4 * s.pump.y + 0.9 * Y[id].lean.z) * dt);
  }
  S[id] = s;
}

// ------------------------------------------------------------------ kelp: a stalk that leans with the push and rights itself
// Floats along the stalk pull every joint upright, and its stiffness ties each to the one below AND the one above. (A chain
// in which each only follows the one below is a whip: the swing grows on its way up, and the tip goes on falling long after
// the push has ended.)
kernel void deep_sway(device float4* S [[buffer(0)]], const device deep_Kelp* K [[buffer(1)]], constant deep_Life& U [[buffer(2)]],
                      constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]], uint id [[thread_position_in_grid]]) {
  deep_Kelp k = K[id];
  device float4* s = S + id * DEEP_JOINTS;      // xy how far it leans (x, z), zw how fast
  float dt = U.time.y;
  if (U.time.w > 0.5) { for (int i = 0; i < DEEP_JOINTS; i++) s[i] = float4(0.0); return; }
  float3 q0 = deep_seen(k.pos.xyz + float3(0.0, k.pos.w * 0.5, 0.0), U);
  float near = 1.0 / (1.0 + 0.05 * max(q0.z - 7.0, 0.0));
  for (int st = 0; st < int(U.time.z + 0.5); st++) {
    float2 below = float2(0.0);                                    // the slope of the stalk under this joint
    for (int i = 0; i < DEEP_JOINTS; i++) {
      float f = float(i + 1) / float(DEEP_JOINTS);
      float4 j = s[i];
      float2 slope = j.xy / f, above = i < DEEP_JOINTS - 1 ? s[i + 1].xy / (f + 1.0 / float(DEEP_JOINTS)) : slope;
      float3 p = deep_stipe(k, f, U.time.x) + float3(j.x, 0.0, j.y);
      float3 q = deep_seen(p, U);
      float2 w = stir_wind(deep_uv(q.xy, U), flow);
      w /= 1.0 + 0.5 * length(w);
      float2 a = -j.xy * 2.6 + (below + above - 2.0 * slope) * f * 16.0 - j.zw * 2.8 + float2(w.x, w.y * 0.35) * min(q.z, 14.0) * 1.5 * near * f;
      j.zw += a * dt;
      j.xy += j.zw * dt;
      // however hard the push, no joint folds
      float most = 0.42 * k.pos.w * f, l = length(j.xy);
      if (l > most) { j.xy *= most / l; j.zw *= 0.9; }
      s[i] = j;
      below = j.xy / f;
    }
  }
}

// ------------------------------------------------------------------ marine snow: carried along, and slowly back to its own way
kernel void deep_carry(device float4* S [[buffer(0)]], constant deep_Life& U [[buffer(2)]], texture2d<float> flow [[texture(13)]],
                       texture2d<float> dye [[texture(14)]], uint id [[thread_position_in_grid]]) {
  float4 s = S[id];            // xy how far it was carried (heights on screen), z how stirred the water is there
  if (U.time.w > 0.5) { S[id] = float4(0.0); return; }
  float3 q = deep_seen(deep_snowAt(int(id), U.time.x), U);
  float k = 0.75 / (1.0 + 0.07 * q.z) * (0.75 + 0.5 * hash2i(int2(int(id), 107)));
  for (int i = 0; i < int(U.time.z + 0.5); i++) {
    float wake;
    float2 w = deep_water_at(deep_uv(q.xy + s.xy, U), U, flow, dye, wake);
    s.xy += w * k * U.time.y;
    s.xy *= exp(-U.time.y * 0.3);
    s.z += (min(max(length(w), wake * 0.7), 1.0) - s.z) * (1.0 - exp(-U.time.y * 5.0));
  }
  S[id] = s;
}

// ------------------------------------------------------------------ bubbles of air
struct deep_Air { float4 at; float4 go; float4 more; };
// at: xy where (heights from the bottom left), z radius, w age (below 0: none); go: xy speed, z its swing, w how far away
// more: x flattened, y how fast that changes, z its life (s), w seed
kernel void deep_rise(device deep_Air* B [[buffer(0)]], const device deep_Spawn* N [[buffer(1)]], constant deep_Life& U [[buffer(2)]],
                      constant Desk& D [[buffer(13)]], texture2d<float> flow [[texture(13)]], texture2d<float> dye [[texture(14)]],
                      uint id [[thread_position_in_grid]]) {
  deep_Air b = B[id];
  int fresh = (int(id) - int(U.info.y + 0.5) + DEEP_AIR) % DEEP_AIR;
  if (U.time.w > 0.5) { b.at = float4(0.0, 0.0, 0.0, -1.0); b.go = float4(0.0); b.more = float4(0.0); }
  if (fresh < int(U.info.x + 0.5)) {
    deep_Spawn n = N[fresh];
    b.at = float4(n.at.xyz, 0.0); b.go = float4(n.go.xy, n.go.z * 6.283, n.at.w); b.more = float4(0.0, 0.0, n.go.w, n.go.z);
  }
  if (b.at.w < 0.0) { B[id] = b; return; }
  float dt = U.time.y, A = U.right.w;
  for (int k = 0; k < int(U.time.z + 0.5); k++) {
    float r = b.at.z, seed = b.more.w, large = sstep(0.0025, 0.0085, r);
    b.at.w += dt;
    // it sets off slowly, grows a little as the water above gets less, and rises faster and faster; far ones look slower
    float scale = 3.0 / max(b.go.w, 3.0);
    float up = (0.085 + 0.17 * large + 0.05 * seed) * (0.3 + 1.25 * sstep(0.0, 4.5, b.at.w)) * mix(scale, 1.0, 0.25);
    b.at.z *= 1.0 + 0.035 * dt;
    b.go.z += (5.5 + 4.0 * seed) * dt;
    float2 want = float2(sin(b.go.z) * up * mix(0.35, 0.62, large), up * (1.0 + 0.18 * cos(b.go.z * 2.0)));
    float2 uv = float2(b.at.x / A, 1.0 - b.at.y);
    float wake;
    float2 w = deep_water_at(uv, U, flow, dye, wake);
    want += w * 0.9;
    float2 was = b.go.xy;
    b.go.xy += (want - b.go.xy) * (1.0 - exp(-dt * mix(9.0, 4.0, large)));
    // the others: they touch and roll past each other
    for (int i = 0; i < DEEP_AIR; i++) {
      if (i == int(id) || B[i].at.w < 0.0) continue;
      float2 d = b.at.xy - B[i].at.xy;
      float l = length(d) + 1e-5, gap = r + B[i].at.z;
      if (l < gap && abs(B[i].go.w - b.go.w) < 2.0) { d /= l; b.at.xy += d * (gap - l) * 0.35; b.go.xy += d * (gap - l) * 6.0; }
    }
    b.at.xy += b.go.xy * dt;
    float pressed = 0.0;
    // the mascot's ball is a round wall to those in front of it: up along the glass, and free at the top. (Those let loose
    // behind it stay behind, seen through the glass.)
    float2 bd = b.at.xy - U.ball.xy;
    float bl = length(bd) + 1e-5, wall = U.ball.z + r;
    if (bl < wall && b.go.w < U.ball.w) {
      float2 n = bd / bl;
      b.at.xy += n * min(wall - bl, 0.9 * dt);                      // (never a jump, even when the ball swings into it)
      float in = dot(b.go.xy, n);
      if (in < 0.0) b.go.xy -= n * in;
      b.go.x += (seed < 0.5 ? -1.0 : 1.0) * 0.5 * sstep(-0.93, -1.0, n.y) * dt;       // none stays balanced on the lowest point
    }
    // windows are walls: up along their sides, along under their bottom edge, and free at the corner
    for (int i = 0; i < int(D.info.x); i++) {
      float4 R = D.rects[i];
      uv = float2(b.at.x / A, 1.0 - b.at.y);
      float e = desk_edge(uv, R, A);
      if (e > r) continue;
      float2 lo = float2(R.x * A, 1.0 - R.w), hi = float2(R.z * A, 1.0 - R.y), c = clamp(b.at.xy, lo, hi), n;
      if (e > 0.0) n = (b.at.xy - c) / max(e, 1e-5);
      else {
        float4 in = float4(b.at.x - lo.x, hi.x - b.at.x, b.at.y - lo.y, hi.y - b.at.y);
        float m = min(min(in.x, in.y), min(in.z, in.w));
        n = m == in.x ? float2(-1, 0) : m == in.y ? float2(1, 0) : m == in.z ? float2(0, -1) : float2(0, 1);
        if (e < -0.05) { b.at.w = -1.0; break; }                         // covered by the window: nobody sees it any more
      }
      b.at.xy += n * (r - e);
      float2 mv = D.moves[i].xy * float2(1.0, -1.0) * D.moves[i].z;
      float in = dot(b.go.xy - mv, n);
      if (in < 0.0) b.go.xy -= n * in;
      if (n.y < -0.5) {
        // under the bottom edge: slowly along it to the nearer corner, all the quicker the closer it is
        float mid = (lo.x + hi.x) * 0.5, half_ = (hi.x - lo.x) * 0.5, x = (b.at.x - mid) / max(half_, 1e-3);
        float slide = (x + (seed - 0.5) * 0.5 > 0.0 ? 1.0 : -1.0) * (0.035 + 0.07 * x * x) * (0.6 + 0.8 * large);
        b.go.x += (slide + mv.x + w.x * 0.5 - b.go.x) * (1.0 - exp(-dt * 7.0));
        pressed = large;
      }
    }
    if (b.at.w < 0.0) break;
    // large ones flatten as they speed up, and wobble when they are knocked about
    // against the underside of a window they spread out
    float knock = length(b.go.xy - was) * (1.0 - pressed);
    float flat_ = max(large * saturate(length(b.go.xy) * 1.6) * 0.34, pressed * 0.36);
    b.more.y += ((flat_ - b.more.x) * 160.0 - b.more.y * (4.0 + 14.0 * pressed) + knock * 16.0 * large) * dt;
    b.more.x = clamp(b.more.x + b.more.y * dt, -0.16, 0.42);
    if (b.at.y > 1.0 + 2.0 * r || b.at.w > b.more.z || abs(b.at.x - A * 0.5) > A * 0.5 + 0.1) { b.at.w = -1.0; break; }
  }
  if (any(isnan(b.at)) || any(isnan(b.go)) || any(isnan(b.more))) b.at.w = -1.0;
  B[id] = b;
}

struct deep_AirOut { float4 pos [[position]]; float2 q; float3 view; float r [[flat]]; float k [[flat]]; float turn [[flat]]; };
vertex deep_AirOut deep_air_vs(const device deep_Air* B [[buffer(4)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                               constant Cam& C [[buffer(1)]], constant Desk& D [[buffer(13)]]) {
  deep_Air b = B[iid];
  deep_AirOut o;
  o.pos = float4(3.0, 3.0, 0.5, 1.0); o.q = float2(0.0); o.view = float3(0.0); o.r = 1.0; o.k = 0.0; o.turn = 0.0;
  if (b.at.w < 0.0) return o;
  float A = D.info.w, H = C.viewport.y;
  float2 co = float2(vid & 1, vid >> 1) * 2.0 - 1.0;
  float px = b.at.z * H, R = max(px, 1.4);
  // flat across its way up, tipping with its swing
  float turn = clamp(-b.go.x * 1.6, -0.6, 0.6);
  float wide = 1.0 + b.more.x * 0.6, tall = 1.0 / (wide * wide);
  tall = mix(tall, 1.0 - 0.3 * b.more.x, 0.4);
  float2 p = co * (R + 1.5) / R * float2(wide, tall) * R / H;
  p = float2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn));
  float2 at = float2((b.at.x + p.x) / A - D.screen.x, b.at.y + p.y + D.screen.y) * 2.0 - 1.0;
  float z = max(b.go.w, 0.6);
  o.pos = float4(at, (400.0 * (z - 0.05)) / (399.95 * z), 1.0);
  o.q = co * (R + 1.5) / R;
  o.view = viewRay(at, C);
  o.r = R;
  o.k = min(1.0, px * px / (R * R)) * sstep(0.0, 0.12, b.at.w) * (1.0 - sstep(b.more.z - 0.8, b.more.z, b.at.w)) * exp(-max(z - 3.0, 0.0) * 0.07) * (1.0 - C.p0.y);
  o.turn = turn;
  return o;
}
// Air under water is a mirror near its edge (light can't get out of the water at that angle) and nearly clear in the middle.
// The bright water above shows in the upper third of the rim, the sides are lost in the water round it, the belly is in
// shadow with one faint glint low down, where the light comes out again. The smallest are just soft beads with a light on top.
// In the dark only the crescent would be left, a loose arc: there the ring closes faintly all the way round and the body is a
// little lighter than the water behind it, from the blue above that gathers in it, so each still looks like a ball.
fragment float4 deep_air_fs(deep_AirOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float r2 = dot(in.q, in.q), r = sqrt(r2);
  float edge = saturate((1.0 - r) * in.r + 0.5);
  if (edge * in.k <= 0.002) discard_fragment();
  float2 q = in.q / max(r, 1.0);
  float nz = sqrt(max(1.0 - dot(q, q), 0.0));
  float3 F = in.view, X = normalize(cross(F, float3(0.0, 1.0, 0.0))), Y = cross(X, F);
  float2 n2 = float2(q.x * cos(in.turn) - q.y * sin(in.turn), q.x * sin(in.turn) + q.y * cos(in.turn));
  float3 N = X * n2.x + Y * n2.y - F * nz, L = C.sunDir.xyz;
  float3 R = reflect(F, N);
  float mirror = sstep(0.50, 0.90, r), up = sstep(-0.15, 0.80, n2.y);
  float sky = sstep(-0.1, 0.95, R.y);
  float3 env = deep_waterK(C, R, C.p0.x * 0.75) * 1.5 + C.sunCol.rgb * (sky * sky * 0.75 + pow(saturate(dot(R, L)), 14.0) * 2.4);
  // the light from above in a crescent that thins out down the sides, and once more, small and faint, through the far side
  float night = C.p3.z, crescent = mirror * (0.24 + 0.76 * up) * (1.0 + 0.15 * night);
  float3 above = deep_waterK(C, float3(0.0, 1.0, 0.0), C.p0.x);
  float2 low = (n2 - float2(-0.10, -0.66)) * float2(1.0, 1.7);
  float glint = exp(-dot(low, low) * 14.0) * (1.0 - sstep(0.86, 0.98, r));
  // straight through: the water behind, drawn together, and darker toward the belly
  float3 thru = deep_waterK(C, normalize(F + (X * n2.x + Y * n2.y) * r2 * 1.1), C.p0.x);
  float belly = sstep(0.35, -0.75, n2.y) * (0.35 + 0.65 * r2);
  float3 col = mix(thru * (1.0 - 0.6 * belly), env, crescent) + C.sunCol.rgb * glint * 0.55;
  float a = mix(0.10 + 0.34 * belly, 0.90, crescent) + 0.12 * glint;
  float ring = r2 * r2 * r2 * r2 * night;
  col = mix(col, above * (0.62 + 0.55 * r2 - 0.35 * belly) + C.sunCol.rgb * (0.05 + 0.75 * glint), night * 0.8 * (1.0 - crescent));
  col += (above * 0.45 + C.sunCol.rgb * 0.24) * ring * (1.0 - 0.3 * up) + C.sunCol.rgb * night * crescent * up * 0.8;
  a = max(a, night * (0.40 + 0.40 * ring));
  // a bead: too small to show all that
  float bead = 1.0 - sstep(4.0, 11.0, in.r);
  if (bead > 0.0) {
    float2 hi = n2 - float2(-0.12, 0.36);
    float spot = exp(-dot(hi, hi) * 7.0), body = 1.0 - sstep(0.35, 1.0, r);
    float3 lit = C.sunCol.rgb * (0.30 + 1.05 * spot) * (1.0 + 0.9 * night) + mix(thru, above, night);
    col = mix(col, lit, bead);
    a = mix(a, body * (0.24 + 0.38 * spot + 0.22 * night), bead);
  }
  // the lamp catches the side of those that pass it
  float3 V = C.p1.xyz - (C.camPos.xyz + F * length(C.p1.xyz - C.camPos.xyz));
  col += float3(1.0, 0.66, 0.42) * C.p0.z * mirror * saturate(dot(N, normalize(V))) * 0.4 / (1.0 + dot(V, V) * mix(22.0, 9.0, night));
  a *= edge * in.k;
  return float4(col * a, a);
}
