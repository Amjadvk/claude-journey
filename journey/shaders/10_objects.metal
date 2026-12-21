// Mascot (felt plush), rocks / asteroids, and point sprites (fireflies, dust, bokeh).

// ------------------------------------------------------------------ mascot
struct MVert { float4 pos; float4 nrm; };   // pos.w = part: 0 body, 1-4 legs, 5-6 arms
struct MascotU {
  float4x4 model;
  float4 legPitch;  // per leg, + swings the foot forward
  float4 legSwing;  // per leg, sideways
  float4 eye;       // x open 0..1, y look x, z look y
  float4 extra;     // x brightness/fade
};
struct MOut { float4 pos [[position]]; float3 wpos; float3 wn; float3 lpos; float3 ln; float part; };

constant float LEGX[4] = {-0.37, -0.13, 0.13, 0.37};

vertex MOut mascot_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]],
                      constant Cam& C [[buffer(1)]], constant MascotU& U [[buffer(2)]]) {
  MVert m = V[vid];
  float3 p = m.pos.xyz, n = m.nrm.xyz;
  int part = int(m.pos.w + 0.5);
  if (part >= 1 && part <= 4) {
    int i = part - 1;
    float a = U.legPitch[i], b = U.legSwing[i];
    float ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b);
    float3 q = float3(p.x, p.y * ca + p.z * sa, -p.y * sa + p.z * ca);
    float3 qn = float3(n.x, n.y * ca + n.z * sa, -n.y * sa + n.z * ca);
    q = float3(q.x * cb - q.y * sb, q.x * sb + q.y * cb, q.z);
    qn = float3(qn.x * cb - qn.y * sb, qn.x * sb + qn.y * cb, qn.z);
    p = q + float3(LEGX[i], 0.07, 0.0);
    n = qn;
  }
  MOut o;
  float4 w = U.model * float4(p, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.wn = (U.model * float4(n, 0.0)).xyz;
  o.lpos = p;
  o.ln = n;
  o.part = float(part);
  return o;
}

fragment float4 mascot_fs(MOut in [[stage_in]], constant Cam& C [[buffer(1)]],
                          constant MascotU& U [[buffer(2)]], constant Rig& R [[buffer(3)]]) {
  float3 Ng = normalize(in.wn);
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 lp = in.lpos;
  int part = int(in.part + 0.5);

  // felt: two scales of fibre bumps bend the shading normal
  float3 fp = lp * 260.0;
  float3 pert = float3(vnoise3(fp), vnoise3(fp + 31.7), vnoise3(fp + 71.3)) - 0.5;
  float3 fp2 = lp * 38.0;
  float3 pert2 = float3(vnoise3(fp2 + 5.1), vnoise3(fp2 + 9.4), vnoise3(fp2 + 2.2)) - 0.5;
  float3 wp = (U.model * float4(pert * 0.6 + pert2 * 0.4, 0.0)).xyz;
  float3 N = normalize(Ng + normalize(wp + 1e-5) * 0.16);

  float mott = vnoise3(lp * 6.0) * 0.6 + vnoise3(lp * 24.0) * 0.4;
  float fleck = vnoise3(lp * 280.0);
  float3 albedo = float3(0.72, 0.20, 0.11) * (0.92 + 0.14 * mott) * (0.95 + 0.08 * fleck);
  float ao = 1.0;
  if (part == 0) {
    ao *= mix(0.42, 1.0, sstep(0.0, 0.15, lp.y));
    // stitched seam running around the body's sides
    float seam = abs(lp.z) < 0.29 ? exp(-pow((lp.y - 0.33) * 120.0, 2.0)) : 0.0;
    float stitch = step(0.5, fract(lp.x * 28.0 + lp.z * 28.0)) * seam;
    ao *= 1.0 - seam * 0.35;
    albedo = mix(albedo, albedo * 1.25 + 0.02, stitch * 0.5);
  } else if (part <= 4) {
    albedo *= 0.8;
    ao *= mix(0.3, 1.0, sstep(0.05, -0.1, lp.y));
  } else {
    ao *= 0.88;
  }

  // eyes on the front face
  float eyeM = 0.0, catchL = 0.0;
  if (part == 0 && in.ln.z > 0.5) {
    float open = U.eye.x;
    for (int k = 0; k < 2; k++) {
      float2 c = float2(k == 0 ? -0.2 : 0.2, 0.40) + U.eye.yz * float2(0.035, 0.03);
      float2 hs = float2(0.042, max(0.09 * open, 0.007));
      float r = min(0.03, hs.y);
      float2 q = abs(lp.xy - c) - hs + r;
      float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
      float aa = fwidth(d) * 1.2 + 1e-4;
      float e = 1.0 - sstep(-aa, aa, d);
      eyeM = max(eyeM, e);
      float2 cl = c + float2(-0.014, 0.042 * open);
      catchL = max(catchL, (1.0 - sstep(0.007, 0.013, length(lp.xy - cl))) * e * step(0.5, open));
    }
  }

  float3 col = litSurface(albedo, N, Ng, V, R, ao, 0.55);
  // fuzzy sheen: fibres light up at grazing angles
  float nv = saturate(dot(Ng, V));
  float fres = pow(1.0 - nv, 3.0);
  col += (R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz) + 0.35) + R.rimCol.rgb * 0.6) * fres * float3(1.0, 0.7, 0.58) * 0.3 * ao;

  if (eyeM > 0.0) {
    // eyes stay dark at every angle: no surface reflection, just a small fixed catchlight
    float3 base = float3(0.010, 0.007, 0.006) * (R.ambTop.rgb * 4.0 + R.keyCol.rgb);
    float3 eyeC = base + catchL * float3(0.32, 0.30, 0.30);
    col = mix(col, eyeC, eyeM);
  }
  if (U.extra.y > 0.0) {
    // lying under water (the koi pond): the caustic net slides over the body
    float cau = deep_caustic(in.wpos.xz * 1.1, C.camPos.w * 1.4) * saturate(N.y * 0.7 + 0.3) * U.extra.y;
    col += albedo * cau * (1.0 - eyeM);
  }
  col = applyFog(col, in.wpos, C, R) * U.extra.x;
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ rocks (boulder in the meadow, asteroids in space)
struct RVert { float4 pos; float4 nrm; };
struct RockU {
  float4x4 model;
  float4 contact;   // xyz mascot seat point, w radius (0 = none)
  float4 params;    // x moss, y lichen, z albedo scale, w seed
};
struct ROut { float4 pos [[position]]; float3 wpos; float3 wn; float3 lpos; float3 ln; };

vertex ROut rock_vs(const device RVert* V [[buffer(0)]], uint vid [[vertex_id]],
                    constant Cam& C [[buffer(1)]], constant RockU& U [[buffer(2)]]) {
  RVert v = V[vid];
  ROut o;
  float4 w = U.model * float4(v.pos.xyz, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.wn = (U.model * float4(v.nrm.xyz, 0.0)).xyz;
  o.lpos = v.pos.xyz;
  o.ln = v.nrm.xyz;
  return o;
}

fragment float4 rock_fs(ROut in [[stage_in]], constant Cam& C [[buffer(1)]],
                        constant RockU& U [[buffer(2)]], constant Rig& R [[buffer(3)]]) {
  float3 Ng = normalize(in.wn);
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 lp = in.lpos + U.params.w;
  float3 g = float3(fbm3(lp * 7.0, 3), fbm3(lp * 7.0 + 13.1, 3), fbm3(lp * 7.0 + 27.7, 3)) - 0.5;
  float3 g2 = float3(vnoise3(lp * 40.0), vnoise3(lp * 40.0 + 3.3), vnoise3(lp * 40.0 + 8.8)) - 0.5;
  float3 N = normalize(Ng + (U.model * float4(g * 0.9 + g2 * 0.35, 0.0)).xyz * 0.6);

  float tone = fbm3(lp * 3.0, 4);
  float3 albedo = mix(float3(0.05, 0.045, 0.04), float3(0.12, 0.105, 0.09), tone) * U.params.z;
  albedo *= 0.85 + 0.3 * vnoise3(lp * 30.0);
  float lich = sstep(0.6, 0.68, fbm3(lp * 9.0 + 3.0, 3)) * U.params.y;
  albedo = mix(albedo, float3(0.16, 0.16, 0.12), lich * 0.6);
  float mossK = sstep(0.35, 0.85, in.ln.y) * sstep(0.42, 0.62, fbm3(lp * 5.0 + 9.0, 4)) * U.params.x;
  albedo = mix(albedo, float3(0.035, 0.07, 0.02), mossK);

  float ao = mix(0.3, 1.0, sstep(-0.7, 0.15, in.ln.y * 0.5 + in.lpos.y * 0.6));
  if (U.contact.w > 0.0) {
    float d = distance(in.wpos.xz, U.contact.xz) / U.contact.w;
    float near = sstep(-0.25, 0.0, in.wpos.y - U.contact.y);
    ao *= mix(1.0, mix(0.25, 1.0, sstep(0.45, 1.25, d)), near);
  }
  float3 col = litSurface(albedo, N, Ng, V, R, ao, 0.25);
  float3 H = normalize(R.keyDir.xyz + V);
  col += R.keyCol.rgb * pow(saturate(dot(N, H)), 30.0) * 0.06 * ao;
  col = applyFog(col, in.wpos, C, R);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ point sprites
struct PtI { float4 pos; float4 col; };   // pos.w world size, col.w kind (0 firefly, 1 sun mote, 2 space dust)
struct PtOut { float4 pos [[position]]; float size [[point_size]]; float3 col; float soft; };

vertex PtOut pt_vs(const device PtI* P [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]]) {
  PtI p = P[vid];
  float t = C.camPos.w;
  float ph = hash2i(int2(int(vid), 7)) * 6.2831;
  int kind = int(p.col.w + 0.5);
  float3 w = p.pos.xyz;
  float inten = 1.0;
  if (kind == 0) {
    w += float3(sin(t * 0.31 + ph) * 0.6, sin(t * 0.53 + ph * 2.0) * 0.16 + sin(t * 1.7 + ph) * 0.04, cos(t * 0.27 + ph * 1.3) * 0.6);
    float bl = sin(t * (0.55 + 0.5 * hash2i(int2(int(vid), 3))) + ph);
    inten = pow(saturate(bl), 5.0) + 0.02;
    inten *= sstep(0.15, 0.6, C.sunDir.w + 0.35);
  } else if (kind == 1) {
    w += float3(C.p0.x, 0.0, C.p0.y) * t * 0.05 + float3(sin(t * 0.4 + ph), sin(t * 0.3 + ph * 1.7) * 0.5 + t * 0.01, cos(t * 0.35 + ph)) * 0.1;
    w.x = fmod(w.x + 404.0, 8.0) - 4.0;
    w.y = fmod(w.y - 0.3 + 300.0, 2.6) + 0.3 + C.p1.y * 0.0;
    w.z = -0.8 - fmod(-w.z - 0.8 + 400.0, 8.5);
    float3 vd = normalize(w - C.camPos.xyz);
    inten = (0.03 + 2.2 * pow(saturate(dot(vd, C.sunDir.xyz)), 10.0)) * (1.0 - C.sunDir.w);
  } else {
    w.x = fmod(w.x + t * 0.04 + 1010.0, 20.0) - 10.0;
    inten = 0.6 + 0.4 * sin(t * 0.7 + ph);
  }
  float4 clip = C.viewProj * float4(w, 1.0);
  float dist = max(clip.w, 0.05);
  float px = p.pos.w * C.viewport.z * C.viewport.y * 0.5 / dist;
  float coc = (kind != 0) ? saturate((2.2 - dist) / 1.6) * C.viewport.y * 0.012 : 0.0;
  float sz = clamp(px + coc, 1.6, 400.0);
  float energy = min(1.0, (px * px + 2.5) / (sz * sz));
  PtOut o;
  o.pos = clip;
  o.size = sz;
  o.col = p.col.rgb * inten * energy * (kind == 0 ? 1.0 : (1.0 + coc * 0.02));
  o.soft = coc > 2.0 ? 1.0 : 0.0;
  return o;
}

fragment float4 pt_fs(PtOut in [[stage_in]], float2 pc [[point_coord]]) {
  float r = length(pc * 2.0 - 1.0);
  float a = in.soft > 0.5 ? (1.0 - sstep(0.75, 1.0, r)) * (0.75 + 0.25 * r) : exp(-r * r * 5.0);
  return float4(in.col * a, 0.0);
}
