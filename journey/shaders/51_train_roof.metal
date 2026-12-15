// The night train from its roof: the carriages (warm windows, dark roofs catching the moon), and the
// background — the moonlit valley from 50_train.metal's train_outside, a tunnel on arrival, rain gathering on
// the glass when leaving, and now and then a shower of shooting stars.
// Cam: p0.w = window glow; p1 = (train z, unused, rain, blur); p2 = (moon level, tunnel-lamp light, 0, town lights);
//      p3 = mascot base xyz, w = shooting-star progress (or < 0); sunDir.xyz = toward the moon, w = tunnel darkness.
// Buffer 2 (train_X): flags.y = the tunnel mouth's z (or < -1e4 when there is no tunnel).
constant float TROOF_CX = 0.6;
constant float TROOF_HW = 1.42;
constant float TROOF_TOP = 2.62;
constant float TROOF_LEN = 19.4;

struct troof_Out { float4 pos [[position]]; float3 wpos; float3 n; float part; float lz; float car; };

// The line runs straight: the landscape streams straight past, so a curved train would seem to slide
// sideways through it. (A bend start far away keeps the carriages straight.)
constant float TROOF_BEND0 = 1.0e6;
constant float TROOF_BENDR = 95.0;
inline float3 troof_bend(float3 p, thread float3& n) {
  float s = p.z - TROOF_BEND0;
  if (s <= 0.0) return p;
  float th = s / TROOF_BENDR;
  float c = cos(th), sn = sin(th);
  float3 q = float3(TROOF_CX - TROOF_BENDR * (1.0 - c), p.y, TROOF_BEND0 + TROOF_BENDR * sn);
  q += float3(c, 0.0, sn) * (p.x - TROOF_CX);
  n = float3(n.x * c - n.z * sn, n.y, n.x * sn + n.z * c);
  return q;
}

vertex troof_Out troof_car_vs(const device MVert* Vb [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  MVert v = Vb[vid];
  troof_Out o;
  float3 n = v.nrm.xyz;
  float3 p = troof_bend(v.pos.xyz, n);
  o.wpos = p;
  o.pos = C.viewProj * float4(p, 1.0);
  o.n = n;
  o.part = v.pos.w;
  o.lz = v.pos.z - v.nrm.w;
  o.car = v.nrm.w;
  return o;
}

inline float3 troof_hor(float3 rd, constant Cam& C, constant train_X& X) {
  float3 M = C.sunDir.xyz;
  float3 hor = mix(float3(0.026, 0.040, 0.078), float3(0.05, 0.065, 0.10), pow(saturate(dot(normalize(float3(rd.x, 0.0, rd.z) + 1e-4), M)), 4.0) * C.p2.x);
  return train_tod(hor, float3(0.10, 0.13, 0.20), float3(0.22, 0.235, 0.25), X);
}

fragment float4 troof_car_fs(troof_Out in [[stage_in]], constant Cam& C [[buffer(1)]], constant train_X& X [[buffer(2)]],
                             constant Rig& R [[buffer(3)]]) {
  float3 P = in.wpos;
  float3 N = normalize(in.n);
  float3 V = normalize(C.camPos.xyz - P);
  float dist = distance(C.camPos.xyz, P);
  float winI = C.p0.w;
  float dayK = X.tod.x;
  int part = int(in.part + 0.5);
  float3 alb;
  float gloss = 0.0;
  float3 emit = float3(0.0);
  if (part == 2) {
    alb = float3(0.012, 0.012, 0.013);                               // gangway bellows
  } else if (part == 1) {
    alb = float3(0.05, 0.052, 0.055); gloss = 0.3;                   // roof vents
  } else if (P.y > TROOF_TOP - 0.3 || N.y > 0.6) {
    // the roof: dark grey sheet metal with lengthwise ribs, a little weathered
    float rib = 0.5 + 0.5 * cos((P.x - TROOF_CX) * 6.2831 / 0.42);
    float grime = vnoise(float2(P.x * 3.0, in.lz * 0.6)) * 0.5 + vnoise(float2(P.x * 11.0, in.lz * 3.0)) * 0.5;
    alb = float3(0.085, 0.080, 0.075) * (0.75 + 0.35 * grime) * (0.9 + 0.1 * rib);
    // panel seams across the roof every 1.25 m, and a rain gutter along each edge
    float sz = in.lz - round(in.lz / 1.25) * 1.25;
    float pxs = max(fwidth(in.lz), 0.002);
    alb *= 1.0 - 0.45 * (1.0 - sstep(0.012, 0.012 + pxs * 1.5, abs(sz)));
    float edge = abs(P.x - TROOF_CX);
    alb *= 1.0 - 0.5 * sstep(TROOF_HW - 0.42, TROOF_HW - 0.38, edge) * (1.0 - sstep(TROOF_HW - 0.34, TROOF_HW - 0.30, edge));
    gloss = 0.55 * (0.7 + 0.3 * rib);
    N = normalize(N + float3(0.04 * sin((P.x - TROOF_CX) * 6.2831 / 0.42), 0.0, 0.0));
  } else {
    // the sides: deep blue paint with a cream band, a row of windows lit from inside
    alb = float3(0.020, 0.040, 0.075);
    float band = sstep(0.86, 0.88, P.y) * (1.0 - sstep(0.96, 0.98, P.y)) + sstep(2.0, 2.02, P.y) * (1.0 - sstep(2.07, 2.09, P.y));
    alb = mix(alb, float3(0.30, 0.27, 0.20), band);
    gloss = 0.25;
    float wz = in.lz - (floor(in.lz / 2.3) * 2.3 + 1.15);
    float inWin = (1.0 - sstep(0.72, 0.76, abs(wz))) * sstep(1.04, 1.08, P.y) * (1.0 - sstep(1.82, 1.86, P.y)) * (1.0 - sstep(7.9, 8.1, abs(in.lz)));
    if (inWin > 0.0) {
      int wi = int(floor(in.lz / 2.3)) + int(in.car * 0.37) * 11;
      float occ = hash2i(int2(wi, 41));
      float on = occ < 0.85 ? 1.0 : 0.15;                               // a few compartments dark
      float curtain = sstep(0.45, 0.75, hash2i(int2(wi, 42))) * 0.45;
      float3 room = float3(1.0, 0.70, 0.42) * (0.55 + 0.45 * occ) * on * (1.0 - curtain * sstep(1.25, 1.8, P.y));
      float3 glass = train_tod(float3(0.004, 0.006, 0.010), float3(0.03, 0.04, 0.06), float3(0.06, 0.07, 0.08), X);
      emit = room * winI * 0.55 * inWin;
      alb = mix(alb, glass, inWin);
      gloss = mix(gloss, 0.9, inWin);
    }
  }
  float3 L = R.keyDir.xyz;
  float3 col = alb * (R.keyCol.rgb * saturate(dot(N, L) * 0.8 + 0.2) + mix(R.ambBot.rgb, R.ambTop.rgb, N.y * 0.5 + 0.5));
  col += alb * R.rimCol.rgb * saturate(dot(N, R.rimDir.xyz)) * 0.8;
  // the moon (and the sky) glinting along the roof
  float3 H = normalize(C.sunDir.xyz + V);
  col += C.sunCol.rgb * C.p2.x * pow(saturate(dot(N, H)), 60.0) * gloss * 0.9;
  float3 Rv = reflect(-V, N);
  col += troof_hor(Rv, C, X) * gloss * 0.12 * pow(1.0 - saturate(dot(N, V)), 3.0);
  col *= 1.0 - 0.92 * C.sunDir.w * (1.0 - C.p2.y);   // dark in the tunnel unless a lamp is passing
  col += emit;
  // the far carriages fade into the night
  col = mix(col, troof_hor(-V, C, X) * 0.8, (1.0 - exp(-dist * 0.012)) * (1.0 - C.sunDir.w));
  return float4(col, 1.0);
}

fragment float4 troof_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant train_X& X [[buffer(2)]]) {
  float t = C.camPos.w;
  float3 rd = viewRay(in.ndc, C);
  float3 ro = C.camPos.xyz;
  float rain = C.p1.z, blur = C.p1.w;
  // rain gathering on the glass as we leave (the whole view becomes the wet window of the next place)
  float4 rn = float4(0.0);
  if (rain > 0.001) {
    float aspect = C.viewport.x / C.viewport.y;
    rn = train_rain(float2(in.ndc.x * aspect * 0.6 + 3.0, 0.94 + in.ndc.y * 0.6), t, rain);
    if (rn.z > 0.0) {
      float3 rt = normalize(cross(rd, float3(0.0, 1.0, 0.0)));
      float3 up = cross(rt, rd);
      rd = normalize(rd - (rt * rn.x + up * rn.y) * 0.035 * rn.z);
    }
  }
  float3 col;
  float portal = X.flags.y;
  bool tunnel = false;
  if (portal > -1e4) {
    // the tunnel: a vault around the train, behind the mouth at z = portal
    float2 o = ro.xy - float2(0.6, 0.9);
    float2 d = rd.xy;
    float a = max(dot(d, d), 1e-5), b = dot(o, d), c = dot(o, o) - 3.7 * 3.7;
    float s = (-b + sqrt(max(b * b - a * c, 0.0))) / a;
    float3 h = ro + rd * s;
    if (h.z < portal) {
      tunnel = true;
      float zw = h.z + C.p1.x;
      float th = atan2(h.y - 0.9, h.x - 0.6);
      float n = fbmN(float2(zw * 0.15, th * 6.0), 3);
      float dz = zw - round(zw / 30.0) * 30.0;
      float dth = (th - 2.3) * 3.7;
      float glow = 1.0 / (1.0 + (dz * dz + dth * dth * 2.0) * 0.3);
      col = float3(0.008, 0.008, 0.009) * (0.6 + 0.6 * n) + float3(1.0, 0.8, 0.58) * glow * 0.12;
      float lampHit = sstep(0.25, 0.12, abs(dth)) * sstep(0.5, 0.2, abs(dz));
      col += float3(1.0, 0.86, 0.66) * lampHit * 4.0;
      // the carriages' windows light the lower walls warmly
      col += float3(1.0, 0.7, 0.42) * 0.025 * C.p0.w * sstep(0.5, -1.0, h.y) * (0.6 + 0.4 * n);
      // daylight / moonlight spilling in near the mouth
      col += troof_hor(float3(-0.5, 0.1, 0.8), C, X) * 0.6 * exp(-(portal - h.z) / 6.0);
    }
  }
  if (!tunnel) {
    // the far side of the line looks much like this one; the sky (stars, moon) uses the true direction
    float el = rd.y / max(length(rd.xz), 1e-4);
    float3 rdm = float3(-max(abs(rd.x), 0.03), rd.y, rd.z);
    float skyK = sstep(0.115, 0.14, el);
    col = skyK < 1.0 ? train_outside(ro, rdm, C, X, blur) : float3(0.0);
    if (skyK > 0.0) col = mix(col, train_sky(rd, C, X, blur), skyK);
    if (C.p3.w >= 0.0) col += meteorShower(rd, C.p3.w, C.viewport.w, -0.85, 1.2, 0.14, 0.14) * (1.0 - blur);
  }
  if (rain > 0.001) {
    float lower = sstep(-0.1, 0.7, -rn.y);
    col = col * (1.0 + 0.15 * rn.z) * (1.0 - rn.w * 0.12 * lower);
    col = mix(col, col * 0.75 + float3(0.010, 0.013, 0.019), rain * 0.35);
    col *= 1.0 - 0.25 * rain * X.tod.x;
  }
  return float4(col, 1.0);
}
