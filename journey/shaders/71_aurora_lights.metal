// The northern lights as they are: thin sheets of glowing air a hundred kilometres up and several hundred long, standing on a
// winding line, seen from below. A sheet is drawn as what it is made of: thousands of upright beams side by side, each a soft
// bright thread as thick as the sheet. Where the line turns its edge to us more of them stand behind one another and it glows, and
// where it turns back it ends in single rays: there is no surface, so there is no edge that could look like glass.

struct aurora_Band {     // the same as AuroraBand in AuroraLights.swift
  float4 shape;          // x points, y beams, z how far the folds swing, w thickness (km)
  float4 look;           // x strength, y hem (km), z how tall, w how much the rays stand out
  float4 warm;           // x red tops, y pink hem, z violet, w how far a second sheet runs beside it (km)
  float4 phase;          // xyz of the folds, w how soft the lower edge is (km)
  float4 run;            // of the rays (0…1 along, along, along, change)
  float4 wave;           // a brightening that runs along it: x how far it has come (0…1), y how strong it is; z how wide a point is there (radians); w how far the corona has opened
};
struct aurora_LOut {
  float4 pos [[position]];
  float x;                         // across the beam, -1 … 1
  float h;                         // height above its foot (km)
  half4 beam [[flat]];             // x how tall, y how soft its foot is, z rose under the hem, w how far up the strip ends
  half4 tint [[flat]];             // brightness; x of all, y violet, z red
};
constant float AURORA_BEAM = 2.3;      // a beam is drawn this many times its thickness to either side

// The line the curtain stands on: smooth through its points (x, z in km, s a length that counts less far away, w strength),
// with folds that wander along it. Tight ones lean over like an S.
inline float4 aurora_line(float u, const device float4* P, constant aurora_Band& B) {
  int n = int(B.shape.x), i = clamp(int(u), 0, n - 4);
  float f = u - float(i);
  float4 a = P[i], b = P[i + 1], c = P[i + 2], d = P[i + 3];
  float4 p = 0.5 * (2.0 * b + (c - a) * f + (2.0 * a - 5.0 * b + 4.0 * c - d) * f * f + (3.0 * b - a - 3.0 * c + d) * f * f * f);
  float4 v = 0.5 * ((c - a) + 2.0 * (2.0 * a - 5.0 * b + 4.0 * c - d) * f + 3.0 * (3.0 * b - a - 3.0 * c + d) * f * f);
  float2 T = normalize(v.xy + 1e-5), N = float2(-T.y, T.x);
  float s = p.z, k = pow(clamp(length(p.xy) / 300.0, 0.12, 8.0), 0.8) * B.shape.z;
  float swell = 0.55 + 0.45 * sin(s * 0.0137 + 2.0);                 // folds come in groups
  swell *= mix(0.35, 1.0, sstep(180.0, 480.0, length(p.xy)));        // overhead small ones would show as a row of bars
  p.xy += k * (N * (17.0 * sin(s * 0.040 + B.phase.x) + 8.5 * swell * sin(s * 0.105 - B.phase.y) + 2.4 * swell * sin(s * 0.27 + B.phase.z))
             + T * (4.4 * swell * sin(s * 0.210 - 2.0 * B.phase.y + 0.9) + 0.7 * swell * sin(s * 0.54 + 2.0 * B.phase.z + 1.2)));
  return p;
}

// `iid`: which beam; those past the first B.shape.y belong to the second, fainter sheet that comes and goes beside the first
vertex aurora_LOut aurora_lights_vs(uint vid [[vertex_id]], uint iid [[instance_id]], const device float4* P [[buffer(0)]],
                                    constant aurora_U& U [[buffer(1)]], constant aurora_Band& B [[buffer(2)]],
                                    texture2d<float> rays [[texture(0)]]) {
  uint beams = uint(B.shape.y);
  float beside = iid >= beams ? 1.0 : 0.0;
  if (beside > 0.0) { iid -= beams; beams /= 2; }
  float span = B.shape.x - 3.0, step = span / float(beams), ends = (float(iid) + 0.5) / float(beams), u = ends * span;
  float4 p = aurora_line(u, P, B), q = aurora_line(min(u + step, span - 1e-3), P, B);
  float2 along = q.xy - p.xy;
  float long1 = max(length(along), 1e-3), ds = max(abs(q.z - p.z), 1e-3);
  float2 N = float2(-along.y, along.x) / long1;
  float r = length(p.xy), k = pow(clamp(r / 300.0, 0.2, 8.0), 0.8);
  p.xy += N * (beside * B.warm.w * k * sin(p.z * 0.031 + 1.3 + B.phase.x));

  // as thick as the sheet, but never thinner than the picture can show, nor than the gap to the next one
  float3 foot = float3(p.x, B.look.y, p.y);
  float dist = length(foot);
  float c = abs(dot(N, foot.xz)) / dist;
  float thick = max(sqrt(aurora_sq(B.shape.w * k) + aurora_sq(0.80 * B.wave.z * dist)), 0.62 * long1 * c);

  float x = p.z * (1.0 / 1024.0), row = beside * 0.37 + B.run.w;
  float near = sstep(520.0, 230.0, r);
  float lod = log2(max(ds, thick / k * 0.4) * 3.4);
  float4 a = rays.sample(auroraRound, float2(x * 1.7 + B.run.x, row), level(max(lod, 0.0))),
         b = rays.sample(auroraRound, float2(x * 0.83 - B.run.y, row + 0.31), level(max(lod - 1.0, 0.0)));
  float fine = a.r * 0.6 + b.r * 0.6, mid = a.g * 0.55 + b.g * 0.75;
  float slow = b.b * 0.6 + rays.sample(auroraRound, float2(x * 0.9 + B.run.z, 0.6 + B.run.w), level(0.0)).a * 0.7;
  // no two stand quite in line: where the sheet turns its edge to us, overhead above all, it frays: a few faint soft rays stand well outside the rest
  float astray = hash2i(int2(int(iid), 3)), stray = -log(max(1.0 - abs(astray * 2.0 - 1.0), 0.02)) * sstep(0.62, 0.12, c) * mix(1.3, 1.0, near) * B.look.w;
  p.xy += N * (((fine - 0.45) * 3.4 + (astray < 0.5 ? -3.6 : 3.6) * stray) * k);
  thick *= 1.0 + 0.55 * stray;
  float ray = mix(0.62, (0.26 + 0.95 * mid) * (0.62 + 0.78 * fine), B.look.w);
  float glow = sstep(0.30, 0.92, slow);
  // the nearest part would fill the top of the picture with green alone: its rays are shorter, so that they end inside it
  float tall = B.look.z * (1.0 - 0.45 * min(stray, 1.4) * hash2i(int2(int(iid), 8))) * (0.50 + 0.80 * mid * B.look.w + 0.35 * glow) * mix(1.0, 0.42, near);
  float lit = 1.0 + B.wave.y * sstep(B.wave.x + 0.10, B.wave.x - 0.10, ends) * (0.45 + 1.1 * exp(-aurora_sq((ends - B.wave.x + 0.06) / 0.16)));
  float amp = max(p.w, 0.0) * sstep(0.0, 0.05, ends) * sstep(1.0, 0.95, ends) * lit * B.look.x;
  // seen edge-on more and more of them stand behind one another: a little less from each, or the turns would burn
  amp *= (c * c + 0.003) / (c * c + 0.055) * long1 / (thick * 2.507) * ray * (0.10 + 0.90 * glow);
  amp *= mix(1.0, 0.42, beside) * (1.0 - B.wave.w * sstep(560.0, 380.0, r));       // (the fold overhead makes room for the corona)

  float base = 5.0 * (slow - 0.6) + 1.6 * (mid - 0.5) * B.look.w;            // some reach lower than others
  float low = -10.0 - B.phase.w, high = min(B.look.z * mix(215.0, 120.0, near), 205.0 * tall), hh = (vid & 1) ? high : low;
  float side = float(vid >> 1) * 2.0 - 1.0;
  aurora_LOut o;
  float3 at = float3(p.x, B.look.y + base + hh, p.y);
  at.xz += float2(-p.y, p.x) / max(r, 1.0) * (side * AURORA_BEAM * thick);
  o.pos = U.sky * float4(at, 0.0);
  o.pos.z = o.pos.w * 0.5;
  o.x = side; o.h = hh;
  o.beam = half4(tall, 5.0 * (1.0 - glow) + B.phase.w, B.warm.y * glow * glow * 0.46, high);
  o.tint = half4(amp, 0.40 * B.warm.z, B.warm.x, 0.0);
  if (amp < 1e-5) o.pos = float4(9.0, 9.0, 9.0, 1.0);
  return o;
}

fragment half4 aurora_lights_fs(aurora_LOut in [[stage_in]], constant aurora_Band& B [[buffer(2)]]) {
  half h = half(in.h), soft = in.beam.y, q = max(h, 0.0h) / in.beam.x, w = half(B.phase.w), x = half(in.x * AURORA_BEAM);
  half across = max(exp(x * x * -0.5h) - 0.071h, 0.0h);
  half rise = smoothstep(-2.4h - soft, 2.0h + w, h);              // crisp where it is strong, soft where it is faint
  half veil = exp(q * (-1.0h / 66.0h)), body = veil * veil, hem = body * body; hem *= hem;
  half top = 1.0h - smoothstep(in.beam.w * 0.48h, in.beam.w, h);    // gone before the strip ends
  // oxygen's green, whiter where it is dense; violet where the tops still catch the sun; oxygen's deep red highest of all
  half3 col = half3(0.324h, 0.90h, 0.45h) * hem + half3(0.029h, 0.475h, 0.209h) * body + half3(0.009h, 0.051h, 0.072h) * veil;
  half high = exp(q * (-1.0h / 83.0h));
  col += half3(0.23h, 0.085h, 0.58h) * (in.tint.y * smoothstep(8.0h, 52.0h, q) * high) + half3(0.70h, 0.055h, 0.12h) * (in.tint.z * smoothstep(34.0h, 105.0h, q) * high);
  // nitrogen's rose, a thin line right under the brightest stretches of the hem
  half r = (h + 3.0h) / (2.3h + 0.4h * w);
  col = col * rise + half3(0.95h, 0.13h, 0.42h) * (in.beam.z * exp(-min(r * r, 60.0h)));
  return half4(col * (across * top * in.tint.x), 1.0h);
}

// ------------------------------------------------------------------ the corona
// Once in a long while the lights stand right over us, and we look up along their rays: all of them run to one point, like the ribs of a crown.
// Dark crimson high up, near that point, through a little rose to green at their feet.
struct aurora_Crown { float4 at; float4 look; };      // at: xyz the point they run to, w how far it has opened; look: xy of the rays along / changing (0…1), z its breath, w how wide a point of the picture is
struct aurora_KOut { float4 pos [[position]]; float2 across; float up; half bright [[flat]]; half rose [[flat]]; };
vertex aurora_KOut aurora_crown_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant aurora_U& U [[buffer(1)]], constant aurora_Crown& K [[buffer(2)]],
                                   texture2d<float> rays [[texture(0)]]) {
  float x = (float(iid) + 0.5) / 1500.0, open = K.at.w;
  // (whole turns of the picture of the rays, so the ring closes)
  float4 a = rays.sample(auroraRound, float2(x + K.look.x, 0.13 + K.look.y), level(0.6)), b = rays.sample(auroraRound, float2(x * 2.0 - K.look.x, 0.71 - K.look.y), level(1.4));
  float fine = a.r * 0.75 + b.r * 0.45, mid = a.g * 0.6 + b.g * 0.7, slow = b.b * 0.55 + a.b * 0.55;
  float turn = x * 6.2831853;
  float3 V = K.at.xyz, R = normalize(cross(V, float3(0, 1, 0))), W = cross(R, V);
  float3 o3 = R * cos(turn) + W * sin(turn);
  // its rays are of very uneven length; to the sides they reach further, below they end over the hills
  float reach = 0.84 * (0.19 + 0.46 * slow + 0.12 * mid + 0.13 * fine) * (1.0 + 0.55 * aurora_sq(cos(turn)));
  reach *= mix(0.30, 1.0, open) * (1.0 + 0.05 * sin(K.look.z + slow * 5.0));
  float tip = 0.012 + 0.09 * a.b, r = (vid & 1) ? tip : tip + reach;
  float wide = max(sin(r) * 6.2831853 / 1500.0 * 0.95, 0.75 * K.look.w);
  float side = float(vid >> 1) * 2.0 - 1.0;
  float3 d = V * cos(r) + o3 * sin(r) + cross(V, o3) * (side * wide * 2.3);
  aurora_KOut o;
  o.pos = U.sky * float4(d, 0.0);
  o.pos.z = o.pos.w * 0.5;
  o.across = float2(side * wide, wide);
  o.up = float(vid & 1);
  float gaps = sstep(0.26, 0.62, slow);
  o.bright = half(open * 0.165 * (0.10 + 1.35 * mid) * (0.25 + 1.30 * fine) * (0.06 + 0.94 * gaps) * (1.0 + 0.16 * sin(K.look.z * 2.0 + turn * 3.0)));
  o.rose = half(0.6 + 0.8 * mid);
  return o;
}
fragment half4 aurora_crown_fs(aurora_KOut in [[stage_in]]) {
  half x = half(in.across.x / in.across.y * 2.3), u = half(in.up);                // u: 0 at its foot, 1 where they all meet
  half line = max(exp(x * x * -0.5h) - 0.071h, 0.0h) * smoothstep(0.0h, 0.26h, u) * smoothstep(1.0h, 0.80h, u);
  half foot = exp((u - 0.13h) * (u - 0.13h) * -60.0h), low = exp(-(u - 0.31h) * (u - 0.31h) * 60.0h), high = smoothstep(0.24h, 0.58h, u);
  half3 col = half3(0.17h, 1.15h, 0.55h) * foot + half3(0.34h, 0.105h, 0.155h) * (low * in.rose) + half3(0.30h, 0.0115h, 0.030h) * (high * (1.0h - 0.55h * smoothstep(0.45h, 0.95h, u)));
  return half4(col * (line * in.bright), 1.0h);
}
