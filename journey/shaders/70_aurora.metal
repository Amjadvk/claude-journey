// Aurora Lake: polar night, a still lake, pine shores, low mist, a green-teal aurora mirrored in the water.
// Cam params: sunCol x aurora brightness relative to the rest (arriving), y red tops (strong storms / the
//   rare corona), z pink lower fringe
//             p0 x brightness, y aurora strength, z surge, w aurora clock
//             p1 xyz boat centre (on the water), w lantern intensity
//             p2 xyz lantern, w meteor progress (<0 none);  p3 meteor path (az0, el0, az1, el1)

inline float aurora_sq(float x) { return x * x; }

// ---- the aurora: a few curtains, sampled on stacked horizontal sheets
inline float aurora_rays(float x, float t, float k) {
  // phase-modulated sines: irregular vertical striations that drift slowly along the curtain
  float a = sin(x * 2.3 * k + 1.6 * sin(x * 0.53 + t * 0.21) + t * 0.13);
  float c = sin(x * 5.1 * k - 1.1 * sin(x * 0.71 - t * 0.17) - t * 0.09);
  float b = sin(x * 0.29 * k - t * 0.07 + 1.7 * sin(x * 0.11 - t * 0.04));
  float n = vnoise(float2(x * 1.3 * k + t * 0.08, k * 7.0));
  float r = 0.38 + 0.26 * a + 0.14 * c + 0.3 * n;
  return (0.15 + 0.85 * r * r) * (0.45 + 0.55 * b);
}
// One curtain: a vertical sheet standing on the wavy line z = Z + a1 sin(..) + a2 sin(..), from height h0
// upward, fading over H. The ray's horizontal track is intersected with the line by a few fixed-point steps;
// where the sheet turns edge-on to us (a fold) we look through more of it, so it glows brighter.
struct aurora_Curtain { float Z, a1, f1, s1, a2, f2, s2, ph, h0, H, rk, gain; };

constant aurora_Curtain aurora_CURTAINS[3] = {
  { -44.0, 15.0, 0.036, 0.030, 4.0, 0.12, 0.055, 0.0, 4.2, 20.0, 1.0, 1.0 },
  { -82.0, 14.0, 0.028, 0.022, 6.0, 0.08, 0.040, 2.0, 7.0, 30.0, 0.7, 0.5 },
  { -24.0, 5.0, 0.07, 0.025, 2.5, 0.19, 0.045, 4.0, 10.0, 10.0, 1.3, 0.28 } };

inline float3 aurora_curtain(float2 u, float tanEl, float t, constant aurora_Curtain& c, float2 pal) {
  if (u.y > -0.04) return float3(0.0);
  float r = c.Z / u.y;
  for (int i = 0; i < 5; i++) {
    float x = r * u.x;
    float z = c.Z + c.a1 * sin(x * c.f1 + t * c.s1 + c.ph) + c.a2 * sin(x * c.f2 - t * c.s2 + c.ph * 1.7);
    r = mix(r, z / u.y, 0.75);
  }
  if (r <= 0.0) return float3(0.0);
  float x = r * u.x;
  float h = r * tanEl;
  float tall = 0.55 + 0.9 * aurora_sq(0.5 + 0.5 * sin(x * 0.047 * c.rk + t * 0.01 + c.ph));
  float rel = (h - c.h0) / (c.H * tall);
  if (rel < -0.05 || rel > 3.0) return float3(0.0);
  float dz = c.a1 * c.f1 * cos(x * c.f1 + t * c.s1 + c.ph) + c.a2 * c.f2 * cos(x * c.f2 - t * c.s2 + c.ph * 1.7);
  float2 nrm = normalize(float2(-dz, 1.0));
  float face = 1.0 / max(abs(dot(nrm, u)), 0.3);
  float rp = max(rel, 0.0);
  float prof = sstep(-0.012, 0.03, rel) * (exp(-rp * 7.0) * 1.3 + exp(-rp * 1.7) * 0.35 + pal.x * 0.55 * exp(-rp * 0.8));
  float3 col = mix(float3(0.07, 0.42, 0.30), float3(0.11, 0.15, 0.36), sstep(0.1, 0.9, rel));
  // oxygen's deep red high up in strong displays, nitrogen's pink along the lower hem
  col = mix(col, float3(0.62, 0.08, 0.13), pal.x * sstep(0.12, 0.9, rel));
  col += float3(0.26, 0.05, 0.20) * pal.y * exp(-rp * 16.0);
  return col * (prof * face * aurora_rays(x + h * 0.06, t, c.rk) * c.gain);
}

inline float3 aurora_lights(float3 d, float t, float amt, float2 pal) {
  if (d.y < 0.01 || amt <= 0.001) return float3(0.0);
  float lh = length(d.xz);
  float2 u = d.xz / max(lh, 1e-4);
  float tanEl = d.y / max(lh, 1e-4);
  float3 acc = float3(0.0);
  for (int k = 0; k < 3; k++) acc += aurora_curtain(u, tanEl, t, aurora_CURTAINS[k], pal);
  return acc * (amt * 0.15);
}

// ---- the forest along the shores, as an elevation profile per azimuth
inline float aurora_pines(float az, float el, float base, float cw, float th0, float th1, float px, float seed) {
  float cov = 0.0;
  float ci = floor(az / cw);
  for (int k = -1; k <= 1; k++) {
    float c = ci + float(k);
    int2 hc = int2(int(c), int(seed));
    float h1 = hash2i(hc), h2 = hash2i(hc + int2(0, 31)), h3 = hash2i(hc + int2(0, 57));
    float cx = (c + 0.2 + 0.6 * h1) * cw;
    float th = mix(th0, th1, h2);
    float rel = (el - base) / th;                     // 0 at the foot, 1 at the tip
    if (rel < 0.0 || rel > 1.0) { if (rel < 0.0) cov = 1.0; continue; }
    float tier = 0.78 + 0.22 * fract(rel * 5.0 + h3);  // branch tiers
    float hwid = cw * (0.42 + 0.25 * h3) * (1.0 - rel) * tier;
    cov = max(cov, sstep(-px, px, hwid - abs(az - cx)));
  }
  return cov;
}

struct aurora_Shore { float far; float near; };

inline float aurora_farBase(float az) {
  return 0.008 + 0.016 * vnoise(float2(az * 3.0 + 3.0, 0.5)) + 0.006 * vnoise(float2(az * 11.0, 2.5));
}
inline float aurora_nearBase(float az) {
  // a forested headland on the left, a low point on the right
  float left = sstep(-0.30, -0.62, az);
  float right = sstep(0.62, 0.95, az) * 0.6;
  return 0.004 + (left + right) * (0.022 + 0.016 * vnoise(float2(az * 5.0, 7.0)));
}

inline aurora_Shore aurora_shore(float az, float el, float px) {
  aurora_Shore s;
  float fb = aurora_farBase(az);
  s.far = 0.0; s.near = 0.0;
  if (el > 0.12) return s;
  s.far = (el < fb) ? 1.0 : aurora_pines(az, el, fb - 0.002, 0.0060, 0.010, 0.026, px, 3.0);
  float nb = aurora_nearBase(az);
  float nearAmt = sstep(-0.26, -0.55, az) + sstep(0.58, 0.9, az) * 0.8;
  if (nearAmt > 0.001) {
    float c = (el < nb) ? 1.0 : aurora_pines(az, el, nb - 0.003, 0.014, 0.026 * nearAmt, 0.062 * nearAmt, px, 9.0);
    s.near = c * sstep(0.0, 0.3, nearAmt);
  }
  return s;
}

// ---- a slow meteor crossing the sky
inline float3 aurora_meteor(float az, float el, constant Cam& C, float px) {
  float p = C.p2.w;
  if (p < 0.0) return float3(0.0);
  float2 a = C.p3.xy, b = C.p3.zw;
  float2 head = mix(a, b, p);
  float2 dir = normalize(b - a);
  float len = 0.10 * sstep(0.0, 0.3, p);
  float2 q = float2(az, el) - head;
  float along = -dot(q, dir);
  float across = abs(q.x * dir.y - q.y * dir.x);
  if (along < -0.01 || along > len + 0.01) return float3(0.0);
  float w = px * 1.3 + 0.0006;
  float tail = saturate(1.0 - along / max(len, 1e-4));
  float m = exp(-aurora_sq(across / w)) * tail * tail * sstep(-0.004, 0.0, along);
  float env = sin(3.14159 * p);
  return float3(0.55, 0.75, 0.70) * m * env * 0.6;
}

// ---- the whole sky in one direction (also used for reflections)
inline float3 aurora_sky(float3 d, constant Cam& C, float px, float jitter, float starK) {
  float t = C.camPos.w;
  float amt = C.p0.y;
  float el = asin(clamp(d.y, -1.0, 1.0));
  float az = atan2(d.x, -d.z);
  float e = max(el, 0.0);
  // night sky: deep navy, a little lighter and greener near the horizon under the aurora
  float3 col = mix(float3(0.010, 0.016, 0.026), float3(0.0048, 0.0062, 0.016), sstep(0.0, 0.55, e));
  col += float3(0.004, 0.012, 0.010) * exp(-e * 7.0) * amt;
  float3 stars = starField(d, 95.0, t, 0.22, 3.0, px) + starField(d, 210.0, t, 0.08, 1.0, px);
  float3 au = aurora_lights(d, C.p0.w, amt, C.sunCol.yz) * C.sunCol.x;
  col += stars * sstep(0.01, 0.12, e) * starK / (1.0 + dot(au, float3(40.0)));
  col += au;
  col += aurora_meteor(az, el, C, px);
  // forest silhouettes with mist in front of the far shore
  aurora_Shore s = aurora_shore(az, el, px);
  float3 mistC = float3(0.016, 0.030, 0.031) * (0.55 + 0.45 * min(amt, 1.2));
  float3 farC = mix(float3(0.0035, 0.006, 0.007), mistC * 0.85, 0.45);
  col = mix(col, farC, s.far);
  // the cabin's window on the far shore
  float cabAz = 0.27;
  float cb = aurora_farBase(cabAz);
  float2 wq = float2((az - cabAz) / 0.0017, (el - cb - 0.0032) / 0.0012);
  float win = exp(-pow(abs(wq.x), 4.0) - pow(abs(wq.y), 4.0));
  float halo = exp(-dot(float2(az - cabAz, el - cb - 0.003), float2(az - cabAz, el - cb - 0.003)) / (0.007 * 0.007));
  col += float3(1.0, 0.62, 0.36) * (win * 0.9 + halo * 0.035) * (1.0 - s.near);
  float3 nearC = float3(0.0018, 0.0030, 0.0036);
  col = mix(col, nearC, s.near);
  return col;
}

// gentle swell + tiny ripples + rings spreading from the boat: height gradient of the lake
inline float2 aurora_waterGrad(float2 p, float t, float dist, float3 boat) {
  float2 g = float2(0.0);
  float fade = 1.0 / (1.0 + dist * 0.06);
  const float4 W[6] = { float4(0.83, 0.55, 0.0045, 0.35), float4(-0.62, 0.78, 0.0032, 0.52),
                        float4(0.30, -0.95, 0.0022, 0.81), float4(-0.95, -0.31, 0.0016, 1.21),
                        float4(0.55, 0.83, 0.0010, 1.93), float4(-0.20, 0.98, 0.0008, 2.71) };
  for (int i = 0; i < 6; i++) {
    float k = 1.4 * W[i].w * 2.2;
    float2 dir = W[i].xy;
    float ph = dot(dir, p) * k + t * (0.5 + 0.35 * float(i));
    float a = W[i].z * 0.5 * (i < 3 ? 1.0 : fade * fade);
    g += dir * (a * k * cos(ph));
  }
  // rings from the hull
  float2 q = p - boat.xz;
  float r = length(q);
  float ringA = 0.0045 * exp(-(r - 1.0) * 0.55) * sstep(0.8, 1.3, r) * fade;
  float kr = 7.5;
  g += (q / max(r, 1e-3)) * ringA * kr * cos(r * kr - t * 1.3);
  return g;
}

fragment float4 aurora_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 d = viewRay(in.ndc, C);
  float3 ro = C.camPos.xyz;
  float t = C.camPos.w;
  float px = C.viewport.w;
  float jitter = 0.5;
  float amt = C.p0.y;
  float3 mistC = float3(0.016, 0.030, 0.031) * (0.55 + 0.45 * min(amt, 1.2));
  float3 col;
  float mistH = 1.4;                    // mist scale height above the water
  float mistD = 0.020;                  // density at the water
  float wisp;
  if (d.y >= -0.0005) {
    col = aurora_sky(d, C, px, jitter, 1.0);
    float dy = max(d.y, 0.0025);
    float path = min(mistH / dy * exp(-ro.y / mistH), 420.0);
    float az = atan2(d.x, -d.z);
    wisp = path * mistD > 0.004 ? 0.55 + 0.9 * fbmN(float2(az * 9.0 + t * 0.006, asin(saturate(d.y)) * 60.0 - t * 0.01), 3) : 1.0;
    float m = 1.0 - exp(-path * mistD * wisp);
    col = mix(col, mistC, m * 0.85);
  } else {
    float s = -ro.y / d.y;
    float3 p = ro + d * s;
    float2 g = aurora_waterGrad(p.xz, t, s, C.p1.xyz);
    float3 n = normalize(float3(-g.x, 1.0, -g.y));
    float3 r = reflect(d, n);
    r.y = max(r.y, 0.0015);
    r = normalize(r);
    float cosI = saturate(dot(-d, n));
    float F = 0.05 + 0.95 * pow(1.0 - cosI, 5.0);
    float3 refl = aurora_sky(r, C, px * 1.3, jitter, 0.12);
    col = refl * F * 1.25 + float3(0.0008, 0.0022, 0.0028) * (1.0 - F);
    // the lantern glinting on the ripples
    float3 L = C.p2.xyz;
    float3 tl = normalize(L - p);
    float gl = saturate(dot(r, tl));
    col += float3(1.0, 0.60, 0.32) * C.p1.w * (pow(gl, 1800.0) * 0.9 + pow(gl, 160.0) * 0.06) * F * 2.5;
    // mist between us and the water
    float path = mistH / (-d.y) * (1.0 - exp(-ro.y / mistH)) * exp(0.0);
    path = min(path, 420.0);
    float az = atan2(d.x, -d.z);
    wisp = 0.55 + 0.9 * fbmN(float2(az * 9.0 + t * 0.006, -asin(saturate(-d.y)) * 60.0 - t * 0.01), 3);
    float m = 1.0 - exp(-path * mistD * wisp * 0.7);
    col = mix(col, mistC, m * 0.85);
  }
  return float4(col * C.p0.x, 1.0);
}

// ------------------------------------------------------------------ the rowboat (and its reflection)
struct aurora_Vert { float4 pos; float4 nrm; float4 uv; };
struct aurora_BoatU { float4x4 model; float4 info; float4 lamp; float4 amb; float4 rim; };
struct aurora_BOut { float4 pos [[position]]; float3 wpos; float3 wn; float4 uv; float mat; };

vertex aurora_BOut aurora_boat_vs(const device aurora_Vert* V [[buffer(0)]], uint vid [[vertex_id]],
                                  constant Cam& C [[buffer(1)]], constant aurora_BoatU& U [[buffer(2)]]) {
  aurora_Vert v = V[vid];
  float4 w = U.model * float4(v.pos.xyz, 1.0);
  float3 n = (U.model * float4(v.nrm.xyz, 0.0)).xyz;
  if (U.info.x > 0.5) { w.y = -w.y; n.y = -n.y; }
  aurora_BOut o;
  o.pos = C.viewProj * w;
  o.wpos = w.xyz;
  o.wn = n;
  o.uv = v.uv;
  o.mat = v.pos.w;
  return o;
}

fragment float4 aurora_boat_fs(aurora_BOut in [[stage_in]], constant Cam& C [[buffer(1)]],
                               constant aurora_BoatU& U [[buffer(2)]]) {
  bool mirror = U.info.x > 0.5;
  float wy = mirror ? -in.wpos.y : in.wpos.y;       // height above the water of the real point
  if (wy < 0.0) discard_fragment();
  float3 V = normalize(C.camPos.xyz - in.wpos);
  float3 N = normalize(in.wn);
  bool inner = false;
  if (dot(N, V) < 0.0) { N = -N; inner = true; }
  int mat = int(in.mat + 0.5);
  float3 alb;
  float glow = 0.0;
  if (mat == 0) {
    // clinker planks running along the hull
    float sa = abs(in.uv.y);
    float pk = pow(sa, 1.25) * 7.0;
    float pi = floor(pk);
    float fp = fract(pk);
    float seam = sstep(0.0, 0.07, fp) * sstep(1.0, 0.93, fp);
    float grain = vnoise(float2(in.uv.x * 34.0, pi * 7.3 + in.uv.y * 3.0));
    float tone = 0.85 + 0.3 * hash2i(int2(int(pi), inner ? 7 : 3));
    float3 wood = float3(0.22, 0.135, 0.08);
    float3 paint = float3(0.40, 0.43, 0.43);          // weathered slate-grey paint
    alb = (inner ? wood : paint) * tone * (0.82 + 0.3 * grain) * (0.55 + 0.45 * seam);
  } else if (mat == 1) {
    alb = float3(0.13, 0.08, 0.05) * (0.85 + 0.25 * vnoise(float2(in.uv.x * 60.0, in.uv.y)));
  } else if (mat == 2) {
    alb = float3(0.24, 0.15, 0.09) * (0.82 + 0.3 * vnoise(float2(in.uv.z * 30.0, in.uv.y * 90.0)));
  } else if (mat == 4) {
    alb = float3(0.025, 0.025, 0.028);
  } else {
    alb = float3(0.05);
    glow = 1.0;
  }
  float3 lp = U.lamp.xyz;
  if (mirror) lp.y = -lp.y;
  float3 Ld = lp - in.wpos;
  float dist = length(Ld);
  Ld /= max(dist, 1e-4);
  float att = U.lamp.w / (1.0 + dist * dist * 9.0);
  float ndl = saturate((dot(N, Ld) + 0.25) / 1.25);
  float3 warm = float3(1.0, 0.60, 0.32);
  float3 up = float3(0.0, mirror ? -1.0 : 1.0, 0.0);
  float sky = dot(N, up) * 0.5 + 0.5;
  float3 col = alb * (warm * att * ndl * 2.4 + U.amb.rgb * (0.55 + 0.45 * sky) * 5.0 + U.rim.rgb * 0.35 * (1.0 - sky));
  float3 rd = normalize(float3(0.1, mirror ? -0.55 : 0.55, -0.85));
  float nv = saturate(dot(N, V));
  float rimK = pow(1.0 - nv, 2.5) * saturate(dot(N, rd) * 0.7 + 0.3);
  col += U.rim.rgb * (rimK * (alb * 1.4 + 0.02) + alb * saturate(dot(N, rd)) * 0.5);
  // wet and dark just above the waterline
  col *= mix(0.55, 1.0, sstep(0.0, 0.035, wy));
  if (glow > 0.0) col = warm * 2.6 * U.lamp.w * (0.85 + 0.15 * nv);
  float fogD = distance(C.camPos.xyz, in.wpos);
  float3 mistC = float3(0.016, 0.030, 0.031) * (0.55 + 0.45 * min(C.p0.y, 1.2));
  col = mix(col, mistC, 1.0 - exp(-fogD * 0.012));
  col *= U.info.y * (mirror ? 0.45 : 1.0);
  return float4(col, 1.0);
}

// ------------------------------------------------------------------ lantern glow (instance 1 = its reflection)
struct aurora_GOut { float4 pos [[position]]; float2 q; float3 col; };

vertex aurora_GOut aurora_glow_vs(uint vid [[vertex_id]], uint iid [[instance_id]],
                                  constant Cam& C [[buffer(1)]], constant float4& G [[buffer(2)]]) {
  const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
  float2 c = corners[vid];
  float3 p = G.xyz;
  float inten = G.w;
  float2 sz = float2(0.26, 0.26);
  if (iid == 1) { p.y = -p.y; inten *= 0.28; sz = float2(0.15, 0.40); }
  p += normalize(C.camPos.xyz - p) * 0.12;
  float4 clip = C.viewProj * float4(p, 1.0);
  float aspect = C.viewport.x / C.viewport.y;
  clip.xy += c * sz * C.viewport.z * float2(1.0 / aspect, 1.0);
  aurora_GOut o;
  o.pos = clip;
  o.q = c;
  o.col = float3(1.0, 0.60, 0.32) * inten;
  return o;
}

fragment float4 aurora_glow_fs(aurora_GOut in [[stage_in]]) {
  float r2 = dot(in.q, in.q);
  float a = exp(-r2 * 7.0) * 0.30 + exp(-r2 * 40.0) * 0.5;
  return float4(in.col * a * (1.0 - sstep(0.8, 1.0, r2)), 0.0);
}
