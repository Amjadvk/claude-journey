// Clawper — a small bird on your windows (SettleBird.swift). Its round body is one soft shape, worked out for each pixel: chest, neck
// and head flow into each other however it turns, bends or fluffs up. Wings and tail are fans of single feathers, the same ones
// folded on its back and spread in the air.
//
// Its own measures are points at its usual size, from the middle of the body: x to its left, y up, z ahead.

struct SettleBird {
  float4 at;        // xyz the middle of the body on the screen (points), w how large (1 as usual)
  float4 side;      // the body's own axes on the screen; w how fluffed up it is, 0…1
  float4 up;        // w the height of the edge it stands on
  float4 ahead;     // w which bird: 0 robin, 1 tree sparrow, 2 blue tit
  float4 head;      // xyz the middle of the head, from the middle of the body, along the screen's axes; w how far the bill is open (radians)
  float4 headSide;  // the head's axes; w how far the eyes are closed
  float4 headUp;    // w how much of the bird is there
  float4 headAhead; // w which wing is lifted: 1 left, -1 right, 0 both
  float4 wing;      // x left, y right wing: 1 open … 0 folded; z how far they hang, w how far they are lifted off the back
  float4 beat;      // the angle of the stroke, x left, y right; z how much the tips lag, w how far a wing turns while one picture is taken
  float4 tail;      // x its angle up, y spread 0…1, z to the side, w how far the wings are turned for braking
};

inline float settle_bird_round(float3 p, float3 r) { float a = length(p / r), b = length(p / (r * r)); return a * (a - 1.0) / max(b, 1e-4); }
inline float settle_bird_join(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
constant float3 SETTLE_BIRD_EYE = float3(6.75, 1.2, 5.7);

// chest and rump, without the legs; f: how fluffed up
inline float settle_bird_trunk(float3 b, float f) {
  float d = settle_bird_round(b - float3(0.0, -0.4 * f, -0.5), float3(12.6, 12.3, 16.2) + f * float3(2.8, 2.9, 1.8));
  d = settle_bird_join(d, length(b - float3(0.0, -0.8, 4.6)) - (12.6 + 2.2 * f), 5.0);
  return settle_bird_join(d, settle_bird_round(b - float3(0.0, 1.2, -14.0), float3(5.6, 4.8, 9.0) + f), 7.0);
}
struct SettleBirdBits { float body, head, bill, eye, face; };
// p: from the middle of the body, along the screen's axes
inline SettleBirdBits settle_bird_bits(float3 p, constant SettleBird& U) {
  float3 b = float3(dot(p, U.side.xyz), dot(p, U.up.xyz), dot(p, U.ahead.xyz)), h = p - U.head.xyz;
  h = float3(dot(h, U.headSide.xyz), dot(h, U.headUp.xyz), dot(h, U.headAhead.xyz));
  b.x = abs(b.x); h.x = abs(h.x);
  float f = U.side.w;
  SettleBirdBits o;
  o.body = settle_bird_join(settle_bird_trunk(b, f), settle_bird_round(b - float3(4.6, -9.6, -1.2), float3(3.4, 4.8, 4.0) + 0.7 * f), 3.0);
  o.head = settle_bird_round(h, float3(9.6, 9.0, 9.9) + 1.0 * f);
  o.head = settle_bird_join(o.head, length(h - float3(0.0, -5.0, 3.6)) - 3.6, 4.0);
  // the bill: two halves on a hinge
  float s = sin(U.head.w * 0.5), c = cos(U.head.w * 0.5), stout = U.ahead.w == 1.0 ? 1.0 : 0.0;
  float3 q = h - float3(0.0, -1.0, 7.6 + 0.8 * f), a = float3(q.x, q.y * c - q.z * s, q.z * c + q.y * s), z = float3(q.x, q.y * c + q.z * s, q.z * c - q.y * s);
  float len = U.ahead.w == 0.0 ? 6.6 : U.ahead.w == 1.0 ? 5.6 : 4.6;
  o.bill = min(settle_bird_round(a - float3(0.0, 0.35, 0.4), float3(1.7 + 0.8 * stout, 1.35 + 0.7 * stout, len)),
               settle_bird_round(z - float3(0.0, -0.45, 0.0), float3(1.4 + 0.7 * stout, 0.95 + 0.5 * stout, len * 0.9)));
  o.eye = length(h - SETTLE_BIRD_EYE * (1.0 + 0.10 * f)) - (2.2 - 0.75 * U.headSide.w);
  o.face = sstep(-1.0, 6.0, h.z);
  return o;
}
inline float settle_bird_skin(SettleBirdBits o, constant SettleBird& U) { return settle_bird_join(o.body, o.head, mix(6.0 + 3.0 * U.side.w, 2.5, o.face)); }      // (the down of the breast never closes over the face)
inline float settle_bird_shape(float3 p, constant SettleBird& U) {
  SettleBirdBits o = settle_bird_bits(p, U);
  return min(settle_bird_skin(o, U), min(o.bill, o.eye));
}

// ------------------------------------------------------------------ its colours
struct SettleBirdCoat { float3 back, wing, dark, pale, belly; };
constant SettleBirdCoat SETTLE_BIRD_COAT[3] = {
  { float3(0.155, 0.118, 0.070), float3(0.125, 0.088, 0.050), float3(0.060, 0.043, 0.028), float3(0.27, 0.205, 0.125), float3(0.62, 0.57, 0.48) },
  { float3(0.200, 0.120, 0.062), float3(0.185, 0.095, 0.042), float3(0.036, 0.026, 0.020), float3(0.42, 0.31, 0.19), float3(0.50, 0.45, 0.37) },
  { float3(0.165, 0.205, 0.085), float3(0.060, 0.130, 0.270), float3(0.026, 0.042, 0.085), float3(0.20, 0.28, 0.38), float3(0.57, 0.40, 0.100) },
};
// the plumage at a point of the body (b) or head (h); k: 1 on the head, 0 on the body
inline float3 settle_bird_plumage(float3 b, float3 h, float k, int kind) {
  SettleBirdCoat C = SETTLE_BIRD_COAT[kind];
  float bx = abs(b.x), hx = abs(h.x);
  // under and over: a soft line along the flank
  float under = sstep(1.5, -6.0, b.y - 0.10 * b.z);
  float3 body = mix(C.back, C.belly, under), head = C.back;
  if (kind == 0) {
    // robin: a warm face and breast with a rim of blue grey, white below
    float3 warm = float3(0.55, 0.160, 0.032), grey = float3(0.27, 0.29, 0.31);
    float mb = b.z - 0.5 - 0.62 * max(-b.y - 1.5, 0.0) - 0.20 * max(b.y, 0.0) - 0.16 * bx, mh = h.z * 0.80 - h.y * 0.52 + 2.6 - 0.10 * hx;
    body = mix(mix(body, float3(0.36, 0.25, 0.13), under * sstep(3.0, 10.0, bx) * 0.7), grey, sstep(-3.4, -0.4, mb) * 0.75 * sstep(-7.0, 0.0, b.y));
    body = mix(body, warm, sstep(-0.7, 1.3, mb));
    head = mix(mix(C.back, grey, sstep(-2.6, -0.2, mh) * 0.7), warm, sstep(-0.3, 1.3, mh));
  } else if (kind == 1) {
    // tree sparrow: a chestnut cap, white cheeks with a dark spot, a small black bib
    float3 cap = float3(0.215, 0.075, 0.030), white = float3(0.60, 0.56, 0.49), black = float3(0.022, 0.018, 0.016);
    body = mix(body, C.belly * 0.80, sstep(-2.0, 6.0, b.z) * 0.6);
    float streak = vnoise(float2(b.x * 0.62, b.z * 0.10 + 3.0));
    body = mix(body, C.dark, sstep(0.52, 0.74, streak) * sstep(0.0, 5.0, b.y) * 0.75);
    head = mix(white, C.belly, sstep(-2.0, -6.5, h.y) * 0.5);
    head = mix(head, C.back, sstep(-3.0, -6.5, h.z) * sstep(-6.0, 0.0, h.y));
    head = mix(head, cap, sstep(3.1, 4.5, h.y + 0.10 * abs(h.z)));
    head = mix(head, black, 0.85 * sstep(1.25, 0.55, length((float2(h.y, h.z) - float2(-1.8, -0.8)) / float2(2.2, 2.0))) * sstep(4.0, 6.0, hx));
    head = mix(head, black, sstep(1.15, 0.7, length((h - float3(0.0, -6.5, 6.0)) / float3(3.6, 4.6, 5.0))));
    head = mix(head, black, 0.75 * sstep(1.2, 0.6, length((float3(hx, h.yz) - float3(4.0, 0.3, 7.6)) / float3(3.6, 1.5, 3.0))));
  } else {
    // blue tit: a blue cap in a ring of white, a dark line through the eye, yellow below
    float3 blue = float3(0.075, 0.185, 0.44), white = float3(0.70, 0.71, 0.70), navy = float3(0.020, 0.032, 0.080);
    body = mix(C.back, C.belly, sstep(4.5, -2.5, b.y - 0.35 * b.z));
    head = mix(white, navy, sstep(1.5, 0.7, abs(h.y - 1.4 - 0.10 * (h.z - 5.0))) * sstep(1.5, 3.5, hx) * 0.95);
    head = mix(head, navy, max(sstep(-4.6, -6.4, h.z - 0.25 * h.y), sstep(1.3, 0.8, length((h - float3(0.0, -6.6, 5.4)) / float3(4.0, 3.4, 5.0)))));
    head = mix(head, blue, sstep(1.05, 0.85, length((float2(h.x, h.z) - float2(0.0, -0.5)) / float2(7.0, 7.6))) * sstep(3.2, 4.6, h.y));
  }
  return mix(body, head, k);
}

// ------------------------------------------------------------------ body, head, bill and eyes
struct SettleBirdBodyOut { float4 pos [[position]]; float2 q [[sample_no_perspective]]; };      // (each sample by itself: bill and eyes are only a few pixels large)
vertex SettleBirdBodyOut settle_bird_body_vs(uint vid [[vertex_id]], constant SettleFrame& F [[buffer(1)]], constant SettleBird& U [[buffer(3)]]) {
  float2 s = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0), mid = U.head.xy * 0.42;
  SettleBirdBodyOut o;
  o.q = mid + s * 33.0;
  o.pos = settle_clip(float3(U.at.xy + o.q * U.at.w, U.at.z), F);
  return o;
}
struct SettleBirdPixel { float4 col [[color(0)]]; float depth [[depth(any)]]; };
inline float settle_bird_depth(float z) { return clamp(0.010 - z * 1e-5, 0.0001, 0.019); }

fragment SettleBirdPixel settle_bird_body_fs(SettleBirdBodyOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]],
                                             constant SettleBird& U [[buffer(3)]]) {
  float px = 1.0 / (F.size.z * U.at.w);                        // a pixel in its own measure
  float3 p = float3(in.q, 32.0), best = p;
  float near = 1e3;
  bool hit = false;
  for (int i = 0; i < 44; i++) {
    float d = settle_bird_shape(p, U);
    if (d < near) { near = d; best = p; }
    if (d < 0.04) { hit = true; break; }
    p.z -= max(d * 0.9, 0.12);
    if (p.z < -34.0) break;
  }
  // down stands off the skin a little: the outline is soft, a bill or an eye is not
  SettleBirdBits o = settle_bird_bits(best, U);
  float skin = settle_bird_skin(o, U);
  bool bill = o.bill < skin && o.bill <= o.eye, eye = o.eye < skin && !bill;
  float soft = bill || eye ? px : max(1.35 * px, 0.55);
  float k = hit ? 1.0 : sstep(soft, 0.0, near);
  if (k < 0.01) discard_fragment();
  k *= U.headUp.w * F.more.x;
  p = best;
  const float2 e = float2(0.12, -0.12);
  float3 N = normalize(e.xyy * settle_bird_shape(p + e.xyy, U) + e.yyx * settle_bird_shape(p + e.yyx, U) + e.yxy * settle_bird_shape(p + e.yxy, U) + e.xxx * settle_bird_shape(p + e.xxx, U));
  float3 b = float3(dot(p, U.side.xyz), dot(p, U.up.xyz), dot(p, U.ahead.xyz)), h = p - U.head.xyz;
  h = float3(dot(h, U.headSide.xyz), dot(h, U.headUp.xyz), dot(h, U.headAhead.xyz));
  int kind = int(U.ahead.w + 0.5);
  float up = U.at.y + p.y * U.at.w - U.up.w, reach = 26.0 * U.at.w;
  // folds between head, chest and thighs see less of the sky; the head and the wings keep the light off what is under them
  float ao = saturate(0.45 + 0.55 * settle_bird_shape(p + N * 3.5, U) / 3.5) * saturate(0.55 + 0.45 * settle_bird_shape(p + N * 8.0, U) / 8.0);
  float shade = 1.0;
  for (int i = 1; i <= 5; i++) { float t = float(i) * 2.6; shade = min(shade, 0.5 + 0.5 * settle_bird_shape(p + N * 0.8 + L.keyDir.xyz * t, U) / (0.42 * t)); }
  ao *= mix(0.62, 1.0, sstep(0.0, 1.0, saturate(shade)));

  float3 col;
  if (eye) {
    // a dark bead with the sky in it; the lids meet a little above its middle, the lower one does most of the way
    float3 q = (float3(abs(h.x), h.yz) - SETTLE_BIRD_EYE * (1.0 + 0.10 * U.side.w)) / 2.2;
    float lid = U.headSide.w, slit = 0.10 - 0.25 * q.z * q.z, closed = sstep(-0.05, 0.40, max(mix(-1.5, slit - 0.10, lid) - q.y, q.y - mix(1.5, slit + 0.10, lid)));
    float3 R = reflect(float3(0.0, 0.0, -1.0), N), up3 = mix(L.ambBot.rgb, L.ambTop.rgb, R.y * 0.5 + 0.5);
    float spark = sstep(0.955, 0.985, dot(N, normalize(float3(L.keyDir.xy * 0.34 + float2(0.0, 0.30), 0.80))));
    col = float3(0.010, 0.008, 0.007) * (L.keyCol.rgb + L.ambTop.rgb) + up3 * (0.030 + 0.08 * pow(1.0 - saturate(N.z), 3.0)) + (L.keyCol.rgb * 0.5 + L.ambTop.rgb * 0.45 + L.rimCol.rgb * 0.1) * spark * 0.9;
    float3 fold = settle_bird_plumage(b, float3(h.x, h.y - 1.0, h.z), 1.0, kind) * 0.75;
    col = mix(col, settle_lit(fold, N, up, reach, L) * ao, closed);
  } else if (bill) {
    float3 c = kind == 0 ? float3(0.050, 0.036, 0.028) : float3(0.036, 0.034, 0.036);
    col = settle_lit(mix(c, c * 1.9 + 0.02, sstep(0.0, -1.6, h.y + 1.0)), N, up, reach, L) * mix(0.8, 1.0, ao);
    float3 H = normalize(L.keyDir.xyz + float3(0.0, 0.0, 1.0));
    col += (L.keyCol.rgb * 0.10 + L.ambTop.rgb * 0.06) * pow(saturate(dot(N, H)), 14.0);
  } else {
    float part = saturate(0.5 + (o.body - o.head) / 5.0);
    part = part * part * (3.0 - 2.0 * part);
    float3 c = settle_bird_plumage(b, h, part, kind);
    // small soft feathers, longer than wide, lying toward the tail; too fine ones are left out
    const float3 lie = float3(0.62, 0.62, 0.30);
    float n1 = mix(vnoise3(b * lie + 5.0), vnoise3(h * lie + 5.0), part), n2 = mix(vnoise3(b * lie * 2.3 + 11.0), vnoise3(h * lie * 2.3 + 11.0), part), fine = sstep(1.4, 0.5, px * 1.5);
    float down = (n1 - 0.5) + (n2 - 0.5) * 0.7 * fine;
    c *= 1.0 + 0.24 * down * (0.8 + 0.6 * U.side.w);
    // a pale ring round the eye, and shade where the down parts round it
    float ring = length(float3(abs(h.x), h.yz) - SETTLE_BIRD_EYE);
    if (part > 0.5) c = mix(c, c * (kind == 0 ? 1.25 : 1.05), sstep(3.6, 2.9, ring));
    N = normalize(N + 0.20 * float3(n1 - 0.5, n2 - 0.5, 0.0));
    col = settle_lit(c, N, up, reach, L) * ao * mix(0.70, 1.06, N.y * 0.5 + 0.5);
    // the ends of the down let light through all along the outline
    float edge = pow(1.0 - saturate(N.z), 2.5);
    col += (c * 0.8 + 0.02) * edge * (L.ambTop.rgb * 0.30 + L.rimCol.rgb * 0.22 * saturate(dot(N, L.rimDir.xyz) + 0.5)) * ao;
  }
  SettleBirdPixel r;
  r.col = float4(col * k, k);
  r.depth = settle_bird_depth(U.at.z + p.z * U.at.w);
  return r;
}

// ------------------------------------------------------------------ wings and tail, feather by feather
// Where a feather grows and how it lies: xy its root, z its direction, w its length. In the spread wing x runs outward from the
// shoulder and y ahead; in the folded one x runs back along the body from its middle, and y up its side.
struct SettleBirdFeather { float2 a; float2 da; float2 b; float2 db; float wide, lift; int row; float t; };
constant int SETTLE_BIRD_QUILLS = 37;        // in one wing (the same in SettleBird.swift)
inline float2 settle_bird_dir(float a) { return float2(cos(a), sin(a)); }
inline SettleBirdFeather settle_bird_quill(int i) {
  SettleBirdFeather f;
  if (i < 9) {                      // the long ones of the hand, from the tip inward
    float t = float(i) / 8.0;
    f.a = mix(float2(29.5, 5.0), float2(20.0, 5.0), t); f.da = settle_bird_dir(-mix(0.20, 1.40, pow(t, 0.8))) * mix(25.0, 19.0, t) * (i == 0 ? 0.86 : 1.0);
    f.b = mix(float2(-1.0, -3.4), float2(1.0, -1.6), t); f.db = settle_bird_dir(mix(0.17, 0.10, t)) * mix(21.5, 15.0, t);
    f.wide = 2.5; f.lift = 0.0 + 0.05 * float(i); f.row = 0; f.t = t;
  } else if (i < 15) {              // of the arm
    float t = float(i - 9) / 5.0;
    f.a = mix(float2(18.8, 4.6), float2(8.0, 0.0), t); f.da = settle_bird_dir(-mix(1.45, 1.74, t)) * mix(18.5, 16.5, t);
    f.b = mix(float2(0.0, -2.2), float2(-1.0, 2.6), t); f.db = settle_bird_dir(mix(0.10, 0.06, t)) * mix(15.5, 14.0, t);
    f.wide = 2.7; f.lift = 0.5 + 0.06 * float(i - 9); f.row = 1; f.t = t;
  } else if (i < 18) {              // the three next to the body
    float t = float(i - 15) / 2.0;
    f.a = mix(float2(7.0, 0.0), float2(3.0, 0.5), t); f.da = settle_bird_dir(-mix(1.76, 1.95, t)) * mix(15.0, 12.0, t);
    f.b = mix(float2(-2.0, 3.6), float2(-2.5, 7.0), t); f.db = settle_bird_dir(mix(0.03, -0.10, t)) * mix(13.5, 10.5, t);
    f.wide = 2.9; f.lift = 0.9 + 0.08 * float(i - 15); f.row = 1; f.t = 1.0;
  } else if (i < 27) {              // the row that covers their roots
    float t = float(i - 18) / 8.0;
    f.a = mix(float2(28.5, 6.4), float2(5.0, 2.4), t); f.da = settle_bird_dir(-mix(0.55, 1.80, sqrt(t))) * mix(8.0, 9.0, t);
    f.b = mix(float2(-5.5, -4.2), float2(-5.5, 5.8), t); f.db = settle_bird_dir(mix(0.12, 0.0, t)) * mix(8.0, 7.6, t);
    f.wide = 2.3; f.lift = 1.2 + 0.04 * float(i - 18); f.row = 2; f.t = t;
  } else if (i < 33) {              // a shorter row over that
    float t = float(i - 27) / 5.0;
    f.a = mix(float2(23.0, 7.4), float2(4.0, 3.6), t); f.da = settle_bird_dir(-mix(1.2, 1.75, t)) * 6.6;
    f.b = mix(float2(-8.2, -3.6), float2(-8.0, 5.4), t); f.db = settle_bird_dir(mix(0.10, 0.0, t)) * 5.8;
    f.wide = 2.9; f.lift = 1.6 + 0.05 * float(i - 27); f.row = 3; f.t = t;
  } else {                          // and the small ones along the front edge
    float t = float(i - 33) / 3.0;
    f.a = mix(float2(21.5, 9.6), float2(3.5, 5.6), t); f.da = settle_bird_dir(-mix(1.25, 1.65, t)) * 6.4;
    f.b = mix(float2(-11.0, -2.6), float2(-10.4, 4.6), t); f.db = settle_bird_dir(0.05) * 5.6;
    f.wide = 3.9; f.lift = 1.9 + 0.05 * float(i - 33); f.row = 4; f.t = t;
  }
  return f;
}
// A point of the wing's sheet on the bird: q in the spread wing, r in the folded one; out: how far it lies above the ones below.
inline float3 settle_bird_wing_at(float2 q, float2 r, float lift, float s, float open, float turn, constant SettleBird& U) {
  // spread: hinged at the shoulder, the tips trail behind the stroke, the front edge turned down to brake or pull
  float bend = turn + U.beat.z * q.x * q.x / 1600.0 - 0.10 * q.x / 30.0, c = cos(bend), n = sin(bend), tw = U.tail.w, cv = -0.020 * (q.y - 2.0) * (q.y - 2.0) * 0.35;
  float v = q.y * cos(tw), w = q.y * sin(tw) + cv + 0.10 * lift;
  float3 a = float3(4.6 + q.x * c - w * n, 5.6 + q.x * n + w * c, 6.0 + v);
  float raise = U.wing.w * saturate(1.0 + s * U.headAhead.w);
  // folded: laid on the side of the body, however round that is just now
  float hang = U.wing.z, z = -r.x, y = r.y + 1.0 - hang * (0.5 + 0.5 * saturate((8.0 - z) / 24.0)) * 5.0;
  float3 b = float3(16.5, y, z);
  if (open < 0.99) for (int i = 0; i < 6; i++) b.x -= (settle_bird_trunk(b, U.side.w) - 0.35 - 0.16 * lift) * 0.95;
  b.x = max(b.x, 2.2 + 0.16 * lift) + raise * (3.0 + 0.55 * max(4.0 - z, 0.0));
  b.y += raise * 2.0;
  float3 p = mix(b, a, open);
  p.x *= s;
  return p;
}
struct SettleBirdQuillOut { float4 pos [[position]]; float3 n; float2 q; float up; float4 look [[flat]]; float4 more [[flat]]; };
struct SettleBirdPart { float4 a; };      // x side (1 left, -1 right, 0 the tail), y its share of the picture, z how the blur is shared out (copies), w 1: from the last feather to the first

vertex SettleBirdQuillOut settle_bird_quill_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant SettleFrame& F [[buffer(1)]],
                                               constant SettleBird& U [[buffer(3)]], constant SettleBirdPart& P [[buffer(4)]]) {
  float s = float(vid / 2) / 7.0, w = (vid & 1) ? 1.0 : -1.0;
  float3 p[3]; float wide, len; float4 look, more = float4(0.0);
  const float e = 0.05;
  if (P.a.x == 0.0) {
    int i = int(iid) < 5 ? int(iid) : 14 - int(iid);        // from both sides to the middle ones, which lie on top
    float t = (float(i) - 4.5) / 4.5, sp = U.tail.y, a = t * mix(0.075, 0.62, sp) + U.tail.z, el = U.tail.x - abs(t) * 0.05;
    wide = 2.0 + 0.4 * sp; len = 20.0 * (1.0 - 0.07 * abs(t) * sp + 0.05 * abs(t));
    float3 d = float3(sin(a), 0.0, -cos(a)), across = float3(cos(a), 0.0, sin(a));
    for (int k = 0; k < 3; k++) {
      float ss = s + (k == 1 ? e : 0.0), ww = w + (k == 2 ? e : 0.0);
      float3 q = float3(t * 1.6, 0.0, 0.0) + d * (ss * len) + across * (ww * wide * mix(0.55, 1.0, sstep(0.0, 0.5, ss)));
      q.y += -abs(t) * 0.55 - 0.02 * q.x * q.x * sp + 0.004 * q.z * q.z * sp;
      p[k] = float3(q.x, 1.6 + q.y * cos(el) - q.z * sin(el), -17.0 + q.z * cos(el) + q.y * sin(el));
    }
    look = float4(5.0, abs(t), 0.0, 1.0);
  } else {
    int copies = int(P.a.z), one = int(iid) % SETTLE_BIRD_QUILLS, copy = int(iid) / SETTLE_BIRD_QUILLS;
    if (P.a.w > 0.5) one = SETTLE_BIRD_QUILLS - 1 - one;
    SettleBirdFeather f = settle_bird_quill(one);
    float open = P.a.x > 0.0 ? U.wing.x : U.wing.y, turn = (P.a.x > 0.0 ? U.beat.x : U.beat.y) + (copies > 1 ? (float(copy) / float(copies - 1) - 0.5) * U.beat.w : 0.0);
    wide = f.wide * mix(0.86, 1.08, open); len = mix(length(f.db), length(f.da), open);
    float2 da = f.da, ca = float2(-da.y, da.x) / length(da), db = f.db, cb = float2(db.y, -db.x) / length(db);
    for (int k = 0; k < 3; k++) {
      float ss = s + (k == 1 ? e : 0.0), ww = (w + (k == 2 ? e : 0.0)) * wide * mix(0.7, 1.0, sstep(0.0, 0.35, ss));
      p[k] = settle_bird_wing_at(f.a + da * ss + ca * ww, f.b + db * ss + cb * ww, f.lift, P.a.x, open, turn, U);
    }
    look = float4(float(f.row), f.t, open, 1.0);
  }
  float3 n = normalize(cross(p[1] - p[0], p[2] - p[0]) + float3(0.0, 1e-5, 0.0));
  // the outer side, whichever way it was wound
  if (P.a.x == 0.0) n *= sign(n.y + 1e-4); else if (P.a.x > 0.0) n = -n;
  SettleBirdQuillOut o;
  float3 q = U.side.xyz * p[0].x + U.up.xyz * p[0].y + U.ahead.xyz * p[0].z, at = U.at.xyz + q * U.at.w;
  o.pos = settle_clip(at, F);
  o.n = U.side.xyz * n.x + U.up.xyz * n.y + U.ahead.xyz * n.z;
  o.q = float2(w * wide, s * len);
  o.up = at.y - U.up.w;
  o.look = look;
  more = float4(wide, len, P.a.y * U.headUp.w * F.more.x, U.at.w);
  o.more = more;
  return o;
}
fragment float4 settle_bird_quill_fs(SettleBirdQuillOut in [[stage_in]], constant SettleFrame& F [[buffer(1)]], constant SettleLight& L [[buffer(2)]], constant SettleBird& U [[buffer(3)]]) {
  float wide = in.more.x, len = in.more.y, s = in.q.y / len, px = 1.0 / (F.size.z * in.more.w);
  int row = int(in.look.x + 0.5), kind = int(U.ahead.w + 0.5);
  // a long blade with a round tip
  float blunt = row == 0 ? 2.2 : 1.3, w = wide * mix(0.7, 1.0, sstep(0.0, 0.35, s));
  float d = w - length(float2(in.q.x, max(in.q.y - (len - wide * blunt), 0.0) / blunt));
  float k = settle_cover(d) * in.more.z;
  // (on a folded wing the small ones in front rise softly out of the breast's plumage)
  if (row >= 3 && row < 5) k *= mix(sstep(row == 4 ? 0.25 : 0.0, row == 4 ? 0.95 : 0.35, s), 1.0, in.look.z);
  if (k < 0.004) discard_fragment();
  float3 N = normalize(in.n);
  bool inner = N.z < 0.0;                          // we look at its underside
  if (inner) N = -N;
  SettleBirdCoat C = SETTLE_BIRD_COAT[kind];
  // darker along the middle, paler at the rim, as far as a rim can be seen at this size
  float rim = sstep(0.95, 0.25, d) * sstep(1.3, 0.35, px), core = sstep(0.2, 1.4, d);
  float3 c, pale = C.pale;
  if (row <= 1) c = mix(C.wing, C.dark, 0.45 * core + (row == 0 ? 0.25 : 0.0));
  else if (row == 5) c = kind == 2 ? mix(C.wing, C.dark, 0.3 * core) : mix(C.back, C.dark, 0.35 + 0.3 * core);
  else c = mix(row == 2 ? C.wing : C.back, C.dark, (kind == 1 ? 0.55 : 0.25) * core);
  float bar = 0.0;
  if (row == 2) bar = kind == 0 ? 0.35 : 0.9; else if (row == 3) bar = kind == 1 ? 0.95 : 0.15;
  if (kind == 1 && row == 4) c = float3(0.215, 0.080, 0.032);
  if (kind == 2 && row >= 3 && row < 5) c = mix(float3(0.075, 0.185, 0.42), C.dark, 0.2 * core);
  c = mix(c, pale, rim * (row == 5 ? 0.35 : 0.6));
  if (bar > 0.0) c = mix(c, kind == 0 ? float3(0.40, 0.29, 0.16) : float3(0.56, 0.53, 0.46), bar * sstep(2.6, 1.0, len - in.q.y));
  if (inner) c = mix(c, float3(0.36, 0.34, 0.31), 0.55);
  // each lies on the next: its root and one side are in the shade of the one above
  float lie = mix(1.0, 0.62 + 0.38 * sstep(0.0, 0.45, s), row < 5 ? 0.8 : 0.4);
  float reach = 26.0 * in.more.w, open = row == 5 ? U.tail.y * 0.6 : in.look.z;
  float3 solid = settle_lit(c, N, in.up, reach, L), thin = settle_thin(c, sqrt(c) * c * 1.6 + c * 0.5, N, in.up, reach, L);
  float3 col = mix(solid * lie, thin * mix(1.0, lie, 0.5), open);
  return float4(col * k, k);
}

// ------------------------------------------------------------------ legs and toes
struct SettleBirdLimb { float4 a, b; };      // from, to: xyz in points, w how thick there
struct SettleBirdLimbOut { float4 pos [[position]]; float3 q; float2 ends [[flat]]; float2 thick [[flat]]; float2 up; float2 d [[flat]]; float k; };
vertex SettleBirdLimbOut settle_bird_limb_vs(const device SettleBirdLimb* H [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                             constant SettleFrame& F [[buffer(1)]], constant SettleBird& U [[buffer(3)]]) {
  SettleBirdLimb h = H[iid];
  bool end = (vid & 2) != 0;
  float side = (vid & 1) ? 1.0 : -1.0, ha, hb, px = F.size.z;
  float ka = settle_line(h.a.w, F, ha), kb = settle_line(h.b.w, F, hb), most = max(ha, hb) + 1.0;
  float2 d = h.b.xy - h.a.xy;
  float len = length(d); d = len > 1e-4 ? d / len : float2(1.0, 0.0);
  float past = end ? len * px + most : -most;
  SettleBirdLimbOut o;
  float2 at = h.a.xy + d * past / px + float2(-d.y, d.x) * side * most / px;
  o.pos = settle_clip(float3(at, end ? h.b.z : h.a.z), F);
  o.q = float3(side * most, past, 0.0);
  o.ends = float2(0.0, max(len * px, 1e-3)); o.thick = float2(ha, hb);
  o.up = float2(at.y - U.up.w, 0.0); o.d = d;
  o.k = (end ? kb : ka) * U.headUp.w * F.more.x;
  return o;
}
fragment float4 settle_bird_limb_fs(SettleBirdLimbOut in [[stage_in]], constant SettleLight& L [[buffer(2)]], constant SettleBird& U [[buffer(3)]]) {
  float t = saturate(in.q.y / in.ends.y), r = mix(in.thick.x, in.thick.y, t), d = length(float2(in.q.x, in.q.y - clamp(in.q.y, 0.0, in.ends.y)));
  float k = saturate(r - d + 0.5) * in.k;
  float a = clamp(in.q.x / max(r, 0.5), -1.0, 1.0);
  float3 N = normalize(float3(-in.d.y * a, in.d.x * a, sqrt(max(1.0 - a * a, 0.05))));
  if (in.d.x < 0.0) N.y = -N.y;
  int kind = int(U.ahead.w + 0.5);
  float3 c = kind == 0 ? float3(0.115, 0.062, 0.040) : kind == 1 ? float3(0.24, 0.135, 0.090) : float3(0.055, 0.068, 0.095);
  float3 col = settle_lit(c, N, in.up.x, 26.0 * U.at.w, L) * mix(0.55, 1.0, sstep(12.0, 5.0, in.up.x / U.at.w));
  return float4(col * k, k);
}
