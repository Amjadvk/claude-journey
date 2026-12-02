// Deep space: a baked nebula / galaxy panorama, live stars, and a ringed gas giant.
// Cam params: p0 = planet centre xyz, w radius; p1 = planet axis xyz, w spin angle;
//             p2 = (nebula yaw, ring inner, ring outer, 0)

inline float3 nebula(float3 d) {
  float3 p = d * 2.1;
  float3 q = float3(fbm3(p + 1.7, 4), fbm3(p + 9.2, 4), fbm3(p + 4.1, 4));
  float n = fbm3(p * 1.7 + q * 2.0, 6);
  float n2 = fbm3(p * 3.4 + q * 2.6 + 7.7, 5);
  float3 bandN = normalize(float3(0.32, 0.86, 0.40));
  float bd = dot(d, bandN);
  float band = exp(-bd * bd * 10.0);
  float core = pow(saturate(dot(d, normalize(float3(-0.55, 0.12, -0.83)))), 6.0);

  float em = pow(saturate(n - 0.42) * 2.0, 2.0);
  float3 teal = float3(0.05, 0.30, 0.42), magenta = float3(0.42, 0.07, 0.36), violet = float3(0.16, 0.10, 0.42);
  float3 col = mix(teal, magenta, sstep(0.38, 0.66, q.x));
  col = mix(col, violet, sstep(0.45, 0.7, q.z) * 0.6);
  col *= em * (0.5 + 1.6 * band + 2.4 * core);
  col += float3(0.9, 0.42, 0.16) * pow(saturate(n2 - 0.52) * 2.2, 3.0) * (band * 0.8 + core * 2.5);
  // diffuse glow of unresolved stars along the galactic band
  col += float3(0.06, 0.06, 0.09) * band * (0.35 + 0.65 * n2);
  // dark dust lanes
  float dust = sstep(0.48, 0.74, fbm3(p * 4.2 + q * 3.0 + 3.3, 5)) * saturate(band * 1.4 + core);
  col *= 1.0 - dust * 0.85;
  // a small distant spiral galaxy
  float3 gdir = normalize(float3(-0.75, 0.42, -0.5));
  float3 gu = normalize(cross(gdir, float3(0.2, 1.0, 0.1)));
  float3 gv = cross(gdir, gu);
  float2 gp = float2(dot(d, gu), dot(d, gv)) / 0.035;
  gp = float2(gp.x, gp.y * 2.4);
  float gr = length(gp);
  if (gr < 3.0) {
    float ang = atan2(gp.y, gp.x);
    float arm = 0.5 + 0.5 * cos(2.0 * ang - gr * 3.2);
    float g = exp(-gr * 1.6) * (0.5 + 0.8 * arm) + exp(-gr * gr * 12.0) * 2.0;
    col += float3(0.75, 0.70, 0.95) * g * 0.45;
  }
  return col * 0.5;
}

fragment float4 neb_bake_fs(FSOut in [[stage_in]]) {
  float2 uv = ndcToUV(in.ndc);
  float lon = (uv.x - 0.5) * 6.2831853;
  float lat = (0.5 - uv.y) * 3.1415927;
  float3 d = float3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat));
  return float4(nebula(d), 1.0);
}

inline float2 sphere(float3 ro, float3 rd, float3 c, float r) {
  float3 oc = ro - c;
  float b = dot(oc, rd);
  float k = dot(oc, oc) - r * r;
  float h = b * b - k;
  if (h < 0.0) return float2(-1.0);
  h = sqrt(h);
  return float2(-b - h, -b + h);
}


// a rare, faint shooting star crossing far behind everything (screen space, two independent slots)
inline float3 shootingStars(float2 ndc, float t, float4 vp) {
  float aspect = vp.x / vp.y;
  float2 p = ndc * float2(aspect, 1.0);
  float px = 2.0 / vp.y;
  float3 acc = float3(0.0);
  for (int k = 0; k < 2; k++) {
    float P = k == 0 ? 47.0 : 71.0;
    float u = t / P + float(k) * 0.37;
    float seg = floor(u);
    float dur = 1.1 + 0.6 * hash2i(int2(int(seg), 40 + k));
    float lt = (u - seg) * P;
    if (lt > dur || hash2i(int2(int(seg), 10 + k)) > 0.55) continue;
    float h1 = hash2i(int2(int(seg), 20 + k)), h2 = hash2i(int2(int(seg), 30 + k)), h3 = hash2i(int2(int(seg), 50 + k));
    float2 s = float2(mix(-0.9, 0.5, h1) * aspect, mix(0.2, 0.9, h2));
    float ang = mix(-2.7, -2.2, h3);
    if (h1 < 0.4) ang = mix(-0.95, -0.45, h3);
    float2 dir = float2(cos(ang), sin(ang));
    float prog = lt / dur;
    float2 head = s + dir * prog * 0.75;
    float tail = 0.22 * sin(min(prog * 1.6, 1.0) * 1.5708);
    float2 v = p - (head - dir * tail);
    float along = dot(v, dir);
    float perp = abs(v.x * dir.y - v.y * dir.x);
    if (along < 0.0 || along > tail + px) continue;
    float a = along / max(tail, 1e-4);
    float w = px * (0.6 + 0.8 * a);
    float fade = sstep(0.0, 0.08, prog) * (1.0 - sstep(0.7, 1.0, prog));
    acc += float3(0.9, 0.95, 1.1) * exp(-perp * perp / (w * w)) * a * a * fade * 2.2;
  }
  return acc;
}

// ---- rare moments (Cam p3 = comet progress, moon-transit progress; < 0 when not happening)
// A slow comet high in the upper left, its faint tail streaming away from the star.
inline float3 space_comet(float3 d, float pr, float3 L, float px) {
  float3 A = normalize(float3(-0.66, 0.42, -1.0)), B = normalize(float3(-0.2, 0.3, -1.0));
  float3 H = normalize(mix(A, B, pr));
  float c = dot(d, H);
  if (c < 0.97) return float3(0.0);
  float3 v = d - H * c;
  float3 tl = -L + H * dot(L, H);
  float3 td = tl / max(length(tl), 1e-4);
  float along = dot(v, td);
  float perp = length(v - td * along);
  float r2 = dot(v, v);
  float head = exp(-r2 / (px * px * 2.2)) * 1.4 + exp(-r2 / (0.004 * 0.004)) * 0.10;
  float tail = 0.0;
  float len = 0.17;
  if (along > 0.0 && along < len) {
    float a = along / len;
    float w = 0.0018 + 0.014 * a;               // the dust tail widens as it trails off
    tail = exp(-perp * perp / (w * w)) * pow(1.0 - a, 1.7) * 0.16;
    float wi = 0.0012 + 0.003 * a;              // a thin, straight, bluer ion tail
    tail += exp(-perp * perp / (wi * wi)) * pow(1.0 - a, 1.2) * 0.07;
  }
  float fade = sstep(0.0, 0.12, pr) * (1.0 - sstep(0.85, 1.0, pr));
  return (float3(0.85, 0.92, 1.05) * head + float3(0.62, 0.74, 0.98) * tail) * fade;
}

// A small moon gliding across the face of the ringed planet.
inline float4 space_moon(float pr, float3 P, float R) {
  float3 dp = normalize(P);
  float3 X = normalize(cross(dp, float3(0.0, 1.0, 0.0)));
  float3 Y = cross(X, dp);
  float3 O = dp * (length(P) - 1.7 * R);
  return float4(O + X * mix(-1.25, 1.25, pr) * R + Y * (0.22 + 0.1 * pr) * R, 0.42);
}

fragment float4 space_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]], texture2d<float> neb [[texture(0)]]) {
  float t = C.camPos.w;
  float3 ro = C.camPos.xyz;
  float3 d = viewRay(in.ndc, C);
  float3 L = C.sunDir.xyz;

  float cy = cos(C.p2.x), sy = sin(C.p2.x);
  float3 dr = float3(d.x * cy - d.z * sy, d.y, d.x * sy + d.z * cy);
  float2 uv = float2(atan2(dr.x, -dr.z) / 6.2831853 + 0.5, 0.5 - asin(clamp(dr.y, -1.0, 1.0)) / 3.1415927);
  float3 col = neb.sample(linWrap, uv).rgb;
  col += starField(dr, 110.0, t, 0.24, 12.0, C.viewport.w);
  col += starField(dr, 260.0, t, 0.06, 2.5, C.viewport.w);
  col += starField(dr, 520.0, t, 0.03, 0.8, C.viewport.w) * 0.6;
  col += shootingStars(in.ndc, t, C.viewport);
  if (C.p3.x >= 0.0) col += space_comet(d, C.p3.x, C.sunDir.xyz, C.viewport.w);

  // the star lighting this system, far off to the left
  float mu = dot(d, L);
  col += float3(2.4, 2.1, 1.7) * pow(saturate(mu), 900.0) * 30.0 + float3(0.5, 0.42, 0.34) * pow(saturate(mu), 40.0) * 0.4;

  float3 P = C.p0.xyz;
  float R = C.p0.w;
  float3 A = normalize(C.p1.xyz);
  float2 hs = sphere(ro, d, P, R);
  float tPlanet = hs.x > 0.0 ? hs.x : 1e9;
  float4 moon = float4(0.0, 0.0, 0.0, -1.0);
  float tMoon = 1e9;
  if (C.p3.y >= 0.0) {
    moon = space_moon(C.p3.y, P, R);
    float2 hm = sphere(ro, d, moon.xyz, moon.w);
    if (hm.x > 0.0) tMoon = hm.x;
  }

  // ring plane hit
  float rIn = C.p2.y * R, rOut = C.p2.z * R;
  float denom = dot(d, A);
  float tr = abs(denom) > 1e-5 ? dot(P - ro, A) / denom : -1.0;
  float ringA = 0.0;
  float3 ringC = float3(0.0);
  if (tr > 0.0) {
    float3 hp = ro + d * tr;
    float r = length(hp - P);
    if (r > rIn && r < rOut) {
      float rr = (r - rIn) / (rOut - rIn);
      float bands = 0.35 + 0.65 * fbmN(float2(rr * 55.0, 0.5), 4) * (0.6 + 0.4 * vnoise(float2(rr * 230.0, 2.0)));
      float dens = bands * sstep(0.0, 0.06, rr) * (1.0 - sstep(0.88, 1.0, rr)) * (1.0 - 0.75 * sstep(0.47, 0.5, rr) * (1.0 - sstep(0.52, 0.55, rr)));
      float2 sh = sphere(hp, L, P, R);
      float lit = sh.x > 0.0 ? 0.04 : 1.0;
      ringC = float3(0.62, 0.58, 0.55) * C.sunCol.rgb * (0.25 + 0.75 * abs(dot(A, L))) * lit * 0.55 * (0.7 + 0.3 * vnoise(float2(rr * 300.0, 0.0)));
      ringA = saturate(dens * 0.9);
    }
  }

  if (hs.x > 0.0) {
    float3 hp = ro + d * hs.x;
    float3 n = normalize(hp - P);
    float lat = dot(n, A);
    float sp = C.p1.w;
    float3 nr = float3(n.x * cos(sp) - n.z * sin(sp), n.y, n.x * sin(sp) + n.z * cos(sp));
    float turb = fbm3(nr * 3.0 + float3(0.0, lat * 4.0, 0.0), 5);
    float bands = sin(lat * 34.0 + turb * 2.6) * 0.5 + 0.5;
    bands = mix(bands, sin(lat * 90.0 + turb * 5.0) * 0.5 + 0.5, 0.3);
    float fine = vnoise(float2(lat * 140.0 + turb * 8.0, 0.0));
    float3 c1 = float3(0.05, 0.08, 0.15), c2 = float3(0.17, 0.22, 0.30), c3 = float3(0.36, 0.26, 0.24);
    float3 alb = mix(c1, c2, bands);
    alb = mix(alb, c3, sstep(0.55, 0.8, turb) * 0.6);
    alb *= 0.85 + 0.3 * fine;
    float ndl = dot(n, L);
    float day = sstep(-0.08, 0.35, ndl);
    float3 pc = alb * C.sunCol.rgb * pow(saturate(ndl), 1.3) * 0.42 + alb * float3(0.004, 0.006, 0.012);
    // ring shadow across the planet
    float dl = dot(L, A);
    if (abs(dl) > 1e-4) {
      float ts = dot(P - hp, A) / dl;
      if (ts > 0.0) {
        float rs = length(hp + L * ts - P);
        if (rs > rIn && rs < rOut) pc *= 0.35;
      }
    }
    // the transiting moon's small shadow
    if (moon.w > 0.0) {
      float3 mo = moon.xyz - hp;
      float b = dot(mo, L);
      if (b > 0.0) {
        float dm = length(mo - L * b);
        pc *= 1.0 - 0.85 * (1.0 - sstep(moon.w * 0.8, moon.w * 1.25, dm));
      }
    }
    float fres = pow(1.0 - saturate(dot(n, -d)), 2.5);
    pc += float3(0.25, 0.5, 1.0) * fres * day * 0.6;
    col = pc;
  } else {
    float3 oc = ro - P;
    float b = dot(oc, d);
    float closest = sqrt(max(dot(oc, oc) - b * b, 0.0));
    if (b < 0.0) {
      float hgt = (closest - R) / R;
      float3 cp = normalize(oc - d * b);
      float lit = sstep(-0.2, 0.5, dot(cp, L));
      col += float3(0.22, 0.45, 1.0) * exp(-max(hgt, 0.0) * 28.0) * lit * 0.9;
    }
  }
  if (tMoon < tPlanet) {
    float3 hp = ro + d * tMoon;
    float3 n = normalize(hp - moon.xyz);
    float crat = fbm3(n * 6.0 + 2.0, 4);
    float3 alb = float3(0.15, 0.145, 0.14) * (0.7 + 0.5 * crat);
    float fade = sstep(0.0, 0.06, C.p3.y) * (1.0 - sstep(0.94, 1.0, C.p3.y));
    float3 mc = alb * C.sunCol.rgb * pow(saturate(dot(n, L)), 1.2) * 0.5 + alb * float3(0.02, 0.025, 0.04);
    float edge = sstep(0.0, 0.25, dot(n, -d));     // soften the limb a touch
    col = mix(col, mc, fade * edge);
  }
  if (ringA > 0.0 && tr < min(tPlanet, tMoon)) col = mix(col, ringC, ringA);
  return float4(col, 1.0);
}
