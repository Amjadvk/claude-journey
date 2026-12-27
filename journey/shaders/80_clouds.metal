// The hot-air balloon and the sky it hangs in (place 5; the land below it is in 81 to 84_valley_*).
//   clouds_dome        the sky by day, evening and night; clouds_moon, clouds_starlight
//   clouds_balloon     cloth, wicker, leather, burner and lantern

struct CloudsU {
  float4 right, up, fwd;        // the view; w of right and up: the tangents of the half angles; w of fwd: time (s)
  float4 eye;                   // where we are (m); w what is left of the light while travelling into the dark
  float4 light;                 // toward the sun or the moon; w how high the sun stands
  float4 lightCol;              // its colour; w night 0…1
  float4 amb;                   // the night sky's own light
  float4 hor;                   // the colour of the night's horizon; w dusk 0…1
};

// ------------------------------------------------------------------ the sky
inline float3 clouds_dome(float3 d, constant CloudsU& U, constant AtmosS& A, texture2d<float> SV) {
  float night = U.lightCol.w;
  float h = max(d.y, 0.0);
  float3 c = float3(0.0);
  if (night < 0.999) {
    c = atmos_sky(float3(d.x, max(d.y, 0.004), d.z), A, SV);
    // we are high up: the air thins and the blue deepens overhead
    c *= mix(float3(1.0), float3(0.36, 0.55, 0.86), sstep(0.0, 0.55, h));
    // evening and dawn: rose rather than brass, and the pink belt opposite the sun
    float dusk = U.hor.w;
    c *= 1.0 + 4.6 * sstep(0.07, -0.13, U.light.w);        // the eye opens up as the sun goes
    float away = saturate(0.5 - 0.5 * dot(normalize(d.xz + 1e-5), normalize(A.sun.xz + 1e-5)));
    c *= mix(float3(1.0), float3(1.05, 0.93, 1.03), max(dusk, 0.6 * sstep(0.70, 0.25, U.light.w)));
    // the blue hour
    float blue = sstep(0.01, -0.07, U.light.w) * (1.0 - night);
    c += blue * mix(mix(float3(0.42, 0.17, 0.13), float3(0.13, 0.085, 0.17), sqrt(away)), float3(0.035, 0.060, 0.17), pow(sstep(-0.02, 0.45, h), 0.55));
    c += dusk * float3(0.16, 0.066, 0.072) * (0.35 + 0.65 * away) * exp(-pow((h - 0.10) / 0.13, 2.0));
    // The low sun's orange times the high air's blue would be brown: so the brightness stays as it is, and the colour goes from
    // burning orange at the horizon over rose to slate blue overhead, all of it within the part of the sky that is in view.
    float set = sstep(0.01, -0.07, U.light.w), low = max(dusk, set);
    if (low > 0.0) {
      float x = h + min(0.30 * (away - 0.32), 0.05) + 0.06 * set + 0.10 * sstep(0.4, 1.0, night);                 // (further up on the sun's side)
      float3 hue = mix(mix(float3(2.15, 0.56, 0.24), float3(1.76, 0.67, 0.70), sstep(0.02, 0.12, x)), float3(0.58, 0.99, 2.30), sstep(0.06, 0.27, x));
      c = mix(c, hue * dot(c, float3(0.3, 0.6, 0.1)) * mix(1.65 + 0.7 * set, 1.0, sstep(0.0, 0.22, h)), 0.88 * low);
    }
  }
  float3 n = mix(U.hor.rgb, U.amb.rgb * 0.55, pow(sstep(-0.02, 0.6, h), 0.6));
  return c * (1.0 - night * night) + n * night;
}

inline float3 clouds_ray(float2 ndc, constant CloudsU& U) {
  return normalize(U.fwd.xyz + U.right.xyz * (ndc.x * U.right.w) + U.up.xyz * (ndc.y * U.up.w));
}

constant float3 CLOUDS_MOON = float3(0.3326, 0.2010, -0.9214);
// how much of the stars there is to see toward d (night: how dark it is, alt: how far up into the dark the balloon has climbed)
inline float clouds_starlight(float3 d, float night, float alt) {
  return max(sstep(0.3, 1.0, night), alt * alt) * sstep(-0.005, 0.2, d.y);
}
inline float3 clouds_moon(float3 d, float phase, float px, constant CloudsU& U) {
  const float R = 0.0135;
  float mu = dot(d, CLOUDS_MOON);
  float a = acos(clamp(mu, -1.0, 1.0));
  float lit = 0.5 - 0.5 * cos(phase * 6.2831853);
  float3 c = float3(0.12, 0.155, 0.23) * (0.35 + 0.65 * lit) * (exp(-a * 13.0) * 0.55 + exp(-a * 60.0) * 0.8);
  if (a < R * 1.6) {
    // drawn round on the screen, not stretched toward the corner as a wide view would
    float3 p = d / dot(d, U.fwd.xyz) - CLOUDS_MOON / dot(CLOUDS_MOON, U.fwd.xyz);
    float2 q = float2(dot(p, U.right.xyz), dot(p, U.up.xyz)) / (R * 1.08);
    float r2 = dot(q, q);
    float3 n = float3(q, sqrt(saturate(1.0 - r2)));
    float sun = saturate(dot(n, float3(sin(phase * 6.2831853), 0.0, -cos(phase * 6.2831853))) * 3.0);
    float seas = sstep(0.42, 0.66, fbmN(q * 1.7 + 5.0, 4));
    float in1 = 1.0 - sstep(1.0 - 2.0 * px / R, 1.0, sqrt(r2));
    c = mix(c, float3(1.25, 1.22, 1.12) * (1.0 - 0.38 * seas) * (0.012 + sun) * (0.75 + 0.25 * n.z), in1);
  }
  return c;
}

// ------------------------------------------------------------------ the balloon
// pos.w material: 0 cloth, 1 wicker, 2 leather, 3 rope, 4 metal, 5 flame, 6 canvas, 7 the lantern's glass; nrm.w: how far up the cloth
struct CloudsObjU { float4x4 model; float4 params; };   // x burner, y which colours, z extra haze, w lantern
struct CloudsOut { float4 pos [[position]]; float3 wpos; float3 n; float3 lp; float3 ln; float mat [[flat]]; float up; };

constant float CLOUDS_MOUTH = 1.42;    // the mouth's height above the basket floor
constant float CLOUDS_GORES = 16.0;

inline CloudsOut clouds_place(MVert m, constant Cam& C, constant CloudsObjU& U) {
  CloudsOut o;
  if (int(m.pos.w + 0.5) == 5) {
    // the flame: longer the harder it burns, licking about
    float h = max(m.pos.y - 1.27, 0.0), b = U.params.x, t = C.camPos.w;
    m.pos.xz *= 0.45 + 0.55 * b;
    m.pos.xz += float2(sin(t * 19.0 + h * 22.0), cos(t * 23.0 + h * 17.0)) * 0.05 * h * (0.4 + b);
    m.pos.y = 1.27 + h * (0.30 + 0.75 * b) * (1.0 + 0.10 * sin(t * 31.0));
  }
  float4 w = U.model * float4(m.pos.xyz, 1.0);
  o.wpos = w.xyz;
  o.pos = C.viewProj * w;
  o.n = (U.model * float4(m.nrm.xyz, 0.0)).xyz;
  o.ln = m.nrm.xyz;
  o.lp = m.pos.xyz;
  o.mat = m.pos.w;
  o.up = m.nrm.w;
  return o;
}
vertex CloudsOut clouds_obj_vs(const device MVert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant CloudsObjU& U [[buffer(2)]]) {
  return clouds_place(V[vid], C, U);
}

// a soft line of half width w around d = 0, never thinner than the pixels can show
inline float clouds_line(float d, float w) {
  float px = fwidth(d);
  float k = max(w, px * 0.8);
  return (1.0 - sstep(k - px * 0.7, k + px * 0.7, abs(d))) * min(1.0, w / k);
}

// woven willow: x and y along the wall; returns the height's slope (xy) and how open it is to the light (z)
inline float3 clouds_weave(float2 p) {
  const float2 cell = float2(0.040, 0.0165);
  float2 q = p / cell;
  float row = floor(q.y);
  float over = cos(3.14159 * (q.x + row));                 // the withy passes in front of one stake and behind the next
  float fy = fract(q.y) - 0.5;
  float round = sqrt(saturate(1.0 - 3.6 * fy * fy));
  float h = round * (0.62 + 0.38 * over);
  float dx = -round * 0.38 * 3.14159 * sin(3.14159 * (q.x + row)) * 0.42;
  float dy = -3.6 * fy / max(round, 0.35) * (0.62 + 0.38 * over) * 0.55;
  float keep = 1.0 - sstep(0.35, 0.9, max(fwidth(q.x) * 2.0, fwidth(q.y)));
  return float3(dx * keep, dy * keep, mix(0.62, mix(0.30, 1.0, h), keep));
}

inline float4 clouds_balloon(CloudsOut in, bool front, constant Cam& C, constant CloudsObjU& U, constant Rig& R) {
  float3 N = normalize(in.n), V = normalize(C.camPos.xyz - in.wpos), L = C.sunDir.xyz;
  int mat = int(in.mat + 0.5);
  bool inside = mat == 0 && dot(N, V) < 0.0;
  float3 Lc = C.sunCol.rgb, lp = in.lp;
  float burn = U.params.x, lamp = U.params.w;
  float3 alb = float3(0.5), emis = float3(0.0);
  float ao = 1.0, gloss = 0.0, shine = 30.0;
  const float3 fire = float3(1.0, 0.50, 0.17);

  if (mat != 0) Lc = mix(Lc, float3(1.03, 1.0, 0.94) * dot(Lc, float3(0.30, 0.60, 0.10)), 0.50 * R.rimDir.w);
  if (mat == 0) {
    float phi = atan2(lp.z, lp.x);
    float gx = (phi / 6.2831853 + 0.5) * CLOUDS_GORES, g = floor(gx), f = gx - g;
    float u = in.up;
    // ours is teal and navy; the others are red, saffron, blue or plum
    const float3 A[5] = { float3(0.045, 0.21, 0.225), float3(0.45, 0.10, 0.07), float3(0.72, 0.36, 0.06), float3(0.06, 0.17, 0.42), float3(0.215, 0.072, 0.130) };
    const float3 B[5] = { float3(0.030, 0.050, 0.115), float3(0.20, 0.045, 0.05), float3(0.36, 0.10, 0.04), float3(0.03, 0.06, 0.20), float3(0.085, 0.030, 0.070) };
    const float3 D[5] = { float3(0.82, 0.40, 0.095), float3(0.85, 0.62, 0.30), float3(0.80, 0.70, 0.45), float3(0.85, 0.75, 0.40), float3(0.85, 0.50, 0.40) };
    int kind = clamp(int(U.params.y + 0.5), 0, 4);
    float3 cream = float3(0.80, 0.72, 0.58), teal = A[kind], navy = B[kind], saffron = D[kind];
    float tri = abs(f - 0.5) * 2.0;                          // 1 on the tapes, 0 in the middle of a gore
    float e = fwidth(u) * 0.8 + 1e-5;
    // (the seam between two colours melts over one pixel; measured round the axis, where the angle has no jump)
    float round2 = fmod(gx, 2.0), inOdd = 0.5 - min(abs(round2 - 1.5), 2.0 - abs(round2 - 1.5));
    float eg = CLOUDS_GORES / 6.2831853 * length(fwidth(lp.xz)) / max(length(lp.xz), 0.02) * 0.6 + 1e-5;
    alb = mix(cream, teal, sstep(-eg, eg, inOdd));
    // round the widest part: a navy band edged with points, a saffron zigzag in it
    float lo = u - (0.440 - 0.030 * tri), hi = u - (0.655 + 0.030 * tri);
    alb = mix(alb, saffron, sstep(-e, e, lo) * (1.0 - sstep(-e, e, hi)));
    alb = mix(alb, navy, sstep(-e, e, lo - 0.014) * (1.0 - sstep(-e, e, hi + 0.014)));
    float zig = abs(u - (0.548 + 0.040 * (tri - 0.5))) - 0.0135;
    alb = mix(alb, cream, 1.0 - sstep(-e, e, zig));
    // the crown, and the scoop that can take the heat
    alb = mix(alb, navy, sstep(-e, e, u - (0.905 - 0.035 * tri)));
    alb = mix(alb, float3(0.055, 0.050, 0.052), 1.0 - sstep(-e, e, u - 0.092));
    // each gore is sewn from panels; tapes run down the seams
    float rows = u * 22.0;
    float seam = clouds_line(fract(rows + 0.5) - 0.5, 0.035);
    float tape = clouds_line(min(f, 1.0 - f), 0.016);
    alb *= 1.0 - 0.20 * seam;
    alb = mix(alb, alb * 0.55 + 0.02, tape);
    // the cloth is never quite smooth: long soft folds along the pull, more of them beside the tapes
    float2 q = float2(gx * 5.0, u * 9.0);
    float w0 = vnoise(q), wx = vnoise(q + float2(0.35, 0.0)) - w0, wy = vnoise(q + float2(0.0, 0.35)) - w0;
    float3 T = normalize(float3(-lp.z, 0.0, lp.x));
    float3 tw = normalize((U.model * float4(T, 0.0)).xyz), bw = normalize(cross(N, tw));
    N = normalize(N + tw * wx * 0.34 * (0.4 + 0.6 * tri) + bw * wy * 0.14);
    if (inside) N = -N;
    ao = 1.0 - 0.10 * seam;
    // what the burner throws up inside shows through the cloth, all the way to the crown
    float3 b = lp - float3(0.0, CLOUDS_MOUTH - 0.05, 0.0);
    float near = 1.0 / (0.55 + dot(b, b) * 0.42);
    emis = (alb * 0.85 + alb * alb * 0.6) * fire * burn * near * (0.86 + 0.14 * w0) * (1.0 - 0.4 * tape) * (0.40 + 1.5 * C.sunDir.w);
    // and so does the sun: through one side, faintly through both
    float th = saturate(-dot(N, L));
    emis += alb * sqrt(alb) * Lc * (0.42 * th + 0.07);
  } else {
    if (!front && dot(N, V) < 0.0) N = -N;
    float2 wall = abs(in.ln.x) > abs(in.ln.z) ? float2(lp.z, lp.y) : float2(lp.x, lp.y);
    float3 tl = abs(in.ln.x) > abs(in.ln.z) ? float3(0.0, 0.0, 1.0) : float3(1.0, 0.0, 0.0);
    float3 tw = normalize((U.model * float4(tl, 0.0)).xyz), uw = normalize((U.model * float4(0.0, 1.0, 0.0, 0.0)).xyz);
    // inside the basket it gets dark toward the floor
    bool within = max(abs(lp.x), abs(lp.z)) < 0.43 && lp.y < 0.45;
    if (mat == 1) {
      float3 k = clouds_weave(wall);
      N = normalize(N - tw * k.x - uw * k.y);
      float tone = vnoise(float2(wall.x * 9.0, floor(lp.y / 0.0165) * 3.7));
      alb = mix(float3(0.30, 0.165, 0.070), float3(0.46, 0.28, 0.125), tone);
      ao = k.z;
      gloss = 0.10; shine = 18.0;
      // two darker courses, as basket makers like them
      float band = sstep(0.004, 0.0, abs(lp.y - 0.335) - 0.024) + sstep(0.004, 0.0, abs(lp.y - 0.115) - 0.016);
      alb = mix(alb, float3(0.15, 0.065, 0.030), 0.8 * band);
    } else if (mat == 2) {
      float grain = vnoise3(lp * 90.0);
      alb = float3(0.155, 0.072, 0.036) * (0.82 + 0.36 * grain);
      gloss = 0.32; shine = 22.0;
      // stitches along the padded rim
      if (lp.y > 0.44 && lp.y < 0.56) {
        float s = abs(fract(wall.x * 26.0) - 0.5);
        float st = clouds_line(lp.y - 0.462, 0.0035) * sstep(0.36, 0.30, s);
        alb = mix(alb, float3(0.62, 0.48, 0.30), st * 0.8);
      }
    } else if (mat == 3) {
      alb = float3(0.50, 0.40, 0.27);
    } else if (mat == 4) {
      alb = float3(0.115, 0.105, 0.10);
      gloss = 0.7; shine = 40.0;
    } else if (mat == 6) {
      alb = float3(0.26, 0.19, 0.115) * (0.85 + 0.3 * vnoise3(lp * 60.0));
    } else if (mat == 7) {
      alb = float3(0.25, 0.20, 0.12);
      emis = float3(1.0, 0.56, 0.20) * (0.10 + 3.4 * lamp);
    } else {
      // the flame: blue at its root, white hot, then gold
      float h = saturate((lp.y - 1.27) / 0.34);
      alb = float3(0.0);
      emis = mix(float3(0.5, 0.7, 1.6), mix(mix(float3(3.4, 1.9, 0.7), float3(4.2, 2.9, 1.5), C.sunDir.w), float3(3.2, 1.35, 0.35), h), sstep(0.0, 0.25, h)) * burn * mix(0.42, 1.6, C.sunDir.w);
      // its upper half is torn into tongues
      float torn = vnoise(float2(atan2(lp.z, abs(lp.x) - 0.04) * 1.7, lp.y * 13.0 - C.camPos.w * 9.0));
      if (burn < 0.02 || torn < 1.15 * (h - 0.34)) discard_fragment();
    }
    if (within) ao *= mix(0.22, 0.75, saturate(lp.y / 0.45));
    // light from the burner overhead, and from the lantern on its corner
    float3 bw = (U.model * float4(0.0, 1.35, 0.0, 1.0)).xyz - in.wpos, lw = (U.model * float4(0.60, 0.66, 0.34, 1.0)).xyz - in.wpos;
    float bd = dot(bw, bw), ld = dot(lw, lw);
    emis += alb * ao * fire * (burn * 0.9 * saturate(dot(N, bw) / sqrt(bd) * 0.7 + 0.3) / (0.25 + bd)
                             + lamp * 0.075 * saturate(dot(N, lw) / sqrt(ld) * 0.75 + 0.25) / (0.030 + ld));
  }

  float ndl = dot(N, L);
  float3 col = alb * (Lc * saturate(ndl) * 0.72 * sqrt(ao)
                    + R.keyCol.rgb * saturate(dot(N, R.keyDir.xyz) * 0.7 + 0.3) * 0.62 * ao
                    + mix(R.ambBot.rgb, R.ambTop.rgb, N.y * 0.5 + 0.5) * ao);
  float nv = saturate(dot(N, V));
  float edge = pow(1.0 - nv, 4.0) * saturate(dot(-V, L) * 0.6 + 0.4);
  col += Lc * edge * (alb * 0.8 + 0.02) * 0.45 * ao;
  if (gloss > 0.0) {
    float3 H = normalize(L + V);
    col += Lc * gloss * 0.16 * pow(saturate(dot(N, H)), shine) * ao;
    // the sky mirrored, faintly
    col += mix(R.ambBot.rgb, R.ambTop.rgb, saturate(reflect(-V, N).y * 0.5 + 0.5)) * gloss * 0.12 * (0.3 + pow(1.0 - nv, 3.0)) * ao;
  }
  col += emis;
  float dist = distance(C.camPos.xyz, in.wpos);
  col = mix(col, R.fog.rgb, saturate(1.0 - exp(-dist * R.fog.w) + U.params.z));
  col = mix(col, float3(0.0015, 0.002, 0.007), C.sunCol.w * 0.85);
  return float4(col, 1.0);
}

fragment float4 clouds_obj_fs(CloudsOut in [[stage_in]], bool front [[front_facing]], constant Cam& C [[buffer(1)]],
                              constant CloudsObjU& U [[buffer(2)]], constant Rig& R [[buffer(3)]]) {
  return clouds_balloon(in, front, C, U, R);
}
