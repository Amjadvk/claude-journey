// Clawper — Glowing Shore: what stands on the beach (palms, fishing net, boat, lantern), and the same again upside
// down for the mirror in the wet sand. The shapes are made in ShoreThings.swift.

struct shore_ThingV { float4 pos; float4 nrm; float4 more; };
struct shore_Place { float4x4 model; float4 more; };      // more: x where in its sway it is, y how much light reaches it, z how far it moves
// what is drawn: x 1 upright or -1 in the mirror, y the mirror's height, z wind 0…1; w seconds
struct shore_ThingOut { float4 pos [[position]]; float3 wpos; float3 n; float3 local; float4 more; float stuff [[flat]]; float thin; float light; float4 air; };
struct shore_ThingClip { float4 pos [[position]]; float clip [[clip_distance]] [1]; float3 wpos; float3 n; float3 local; float4 more; float stuff [[flat]]; float thin; float light; float4 air; };

// A dolphin swims with its whole back half: a wave runs down the body and grows toward the flukes. (more: x how far it is arched, z where in
// its beat it is, w how hard it beats)
inline void shore_swim(thread float3& p, thread float3& n, float4 more) {
  float k = saturate((0.55 - p.z) / 1.45), a = more.w * (0.012 + 0.125 * k * k), ph = more.z + 2.5 * p.z;
  float dy = a * 2.5 * cos(ph) - more.w * 0.172 * k * sin(ph) - 2.0 * more.x * p.z;
  p.y += a * sin(ph) - more.x * p.z * p.z;
  n = normalize(float3(n.x, n.y, n.z - dy * n.y));
}

inline shore_ThingOut shore_thing(shore_ThingV v, shore_Place P, constant Cam& C, float4 M, constant shore_Look& L, texture2d<float> airT) {
  float3 p = v.pos.xyz, vn = v.nrm.xyz;
  if (v.pos.w == 15.0) shore_swim(p, vn, P.more);            // (its more.y: below that height it is still in the wave, and drawn there)
  // the breeze: slow and never the same twice; tips of fronds move most and a little later than what carries them
  float ph = P.more.x + v.more.z;
  float gust = 0.55 + 0.45 * sin(M.w * 0.23 + P.more.x * 1.7);
  float s = sin(M.w * 0.9 + ph) * 0.6 + sin(M.w * 1.7 + ph * 1.9) * 0.28 + 0.5;
  float3 w = (P.model * float4(p, 1.0)).xyz;
  w += float3(-0.80, -0.22, 0.45) * (v.nrm.w * s * gust * M.z * P.more.z);
  float3 n = normalize((P.model * float4(vn, 0.0)).xyz);
  float thin = 1.0;
  if (v.more.w > 0.0) {
    // never thinner than a pixel and a half: thinner things fade instead
    float scale = length(P.model[0].xyz), r = v.more.w * scale;
    float least = 0.8 * C.viewport.w * max(dot(w - C.camPos.xyz, w - C.camPos.xyz), 0.01) / max(length(w - C.camPos.xyz), 0.1);
    float drawn = max(r, least);
    w += n * drawn;
    thin = sqrt(r / drawn);
  }
  shore_ThingOut o;
  o.wpos = w;
  o.n = n;
  o.local = p + vn * v.more.w;                                 // (a tube is kept as its middle line and how thick it is)
  o.more = v.more;
  o.stuff = v.pos.w;
  o.thin = thin;
  o.light = P.more.y;
  // far things take the colour of the air
  float3 far = w - C.camPos.xyz;
  float dist = length(far);
  o.air = float4(shore_air(normalize(float3(far.x, max(far.y * 0.9, 0.05 * dist), far.z)), airT, 2.0), 1.0 - exp(-dist * (0.0014 + 0.018 * L.rain.y) * mix(0.35, 1.35, 1.0 - L.hours.z)));
  o.pos = C.viewProj * float4(w.x, M.x > 0.0 ? w.y : 2.0 * M.y - w.y, w.z, 1.0);
  return o;
}
vertex shore_ThingOut shore_thing_vs(const device shore_ThingV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], const device shore_Place* P [[buffer(3)]],
                                     constant float4& M [[buffer(4)]], constant shore_Look& L [[buffer(2)]], texture2d<float> airT [[texture(5)]], uint vid [[vertex_id]], uint iid [[instance_id]]) {
  return shore_thing(V[vid], P[iid], C, M, L, airT);
}
vertex shore_ThingClip shore_thingMirror_vs(const device shore_ThingV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], const device shore_Place* P [[buffer(3)]],
                                            constant float4& M [[buffer(4)]], constant shore_Look& L [[buffer(2)]], texture2d<float> airT [[texture(5)]], uint vid [[vertex_id]], uint iid [[instance_id]]) {
  shore_ThingOut a = shore_thing(V[vid], P[iid], C, M, L, airT);
  shore_ThingClip o;
  o.pos = a.pos; o.wpos = a.wpos; o.n = a.n; o.local = a.local; o.more = a.more; o.stuff = a.stuff; o.thin = a.thin; o.light = a.light; o.air = a.air;
  o.pos.x *= SHORE_MARGIN;
  o.clip[0] = a.wpos.y - M.y;
  return o;
}

// weathered wood: long grain, a few darker cracks
inline float shore_wood(float2 at) {
  float g = vnoise(float2(at.x * 3.0, at.y * 90.0)) * 0.55 + vnoise(float2(at.x * 9.0 + 7.0, at.y * 210.0)) * 0.45;
  float crack = sstep(0.80, 0.93, vnoise(float2(at.x * 1.6 + 3.0, at.y * 46.0)));
  return (0.72 + 0.5 * g) * (1.0 - 0.55 * crack);
}

inline float3 shore_shown(float3 d, texture2d<float> P, float blur) { return shore_air(normalize(float3(d.x, abs(d.y) + 0.02, d.z)), P, blur); }
struct shore_ThingIn { float4 pos [[position]]; float3 wpos; float3 n; float3 local; float4 more; float stuff [[flat]]; float thin; float light; float4 air; };
fragment float4 shore_thing_fs(shore_ThingIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                               constant float4& Lamp [[buffer(5)]], texture2d<float> P [[texture(5)]]) {
  int stuff = int(in.stuff + 0.5);
  float3 toEye = C.camPos.xyz - in.wpos;
  float dist = length(toEye);
  float3 V = toEye / dist, N = normalize(in.n);
  float3 albedo = float3(0.2);
  float shine = 0.0, through = 0.0, cover = in.thin;
  float3 own = float3(0.0);
  float2 at = in.more.xy;
  if (stuff == 1) {                                           // a leaflet or its rib: thin, waxy, lets light through
    N = normalize(cross(dfdx(in.wpos), dfdy(in.wpos)));
    if (dot(N, V) < 0.0) N = -N;
    N = normalize(N + float3(0.0, 0.55, 0.0));
    albedo = mix(float3(0.115, 0.105, 0.035), float3(0.070, 0.125, 0.030), saturate(in.more.y)) * (0.85 + 0.3 * at.x);
    shine = 0.10; through = 0.75;
  } else if (stuff == 0) {                                    // a trunk: grey, ringed where fronds once grew
    float ring = fract(at.x * 5.5 + 0.12 * vnoise(at * 9.0));
    albedo = float3(0.23, 0.20, 0.165) * (0.66 + 0.34 * sstep(0.0, 0.22, ring)) * (0.8 + 0.4 * vnoise(float2(at.x * 24.0, at.y * 40.0)));
  } else if (stuff == 2) albedo = float3(0.17, 0.135, 0.10) * shore_wood(at);
  else if (stuff == 3) albedo = float3(0.26, 0.22, 0.16);
  else if (stuff == 4) albedo = float3(0.20, 0.19, 0.18) * (0.7 + 0.6 * vnoise3(in.local * 7.0));
  else if (stuff == 5) {                                      // the net: too fine to see its threads, so a veil with folds
    if (dot(N, V) < 0.0) N = -N;
    float2 k = abs(fract(at * 20.0) - 0.5);
    float bands = sstep(0.36, 0.48, max(k.x, k.y));
    albedo = float3(0.10, 0.115, 0.105);
    cover = (0.30 + 0.30 * bands) * mix(1.0, 1.7, 1.0 - abs(dot(N, V)));
    through = 0.8;
  } else if (stuff == 6 || stuff == 7) {                      // planks, sewn edge to edge, tarred outside and bare inside
    float rows = stuff == 6 ? at.y * 5.0 : at.y * 5.0, seam = abs(fract(rows) - 0.5);
    float line = sstep(0.462, 0.492, seam);
    float w = shore_wood(float2(at.x * 3.2 + floor(rows) * 1.7, at.y * 0.5));
    albedo = (stuff == 6 ? float3(0.24, 0.145, 0.085) : float3(0.34, 0.245, 0.16)) * w * (1.0 - 0.62 * line);
    // the coir stitches along each seam
    float st = sstep(0.36, 0.44, abs(fract(at.x * 46.0) - 0.5)) * sstep(0.40, 0.44, seam) * (1.0 - line);
    albedo = mix(albedo, float3(0.25, 0.20, 0.13), st * 0.55);
    shine = stuff == 6 ? 0.10 : 0.03;
  } else if (stuff == 8) albedo = mix(float3(0.045, 0.30, 0.32), float3(0.30, 0.22, 0.15), sstep(0.52, 0.72, vnoise(float2(at.x * 60.0, at.y * 7.0)) * 0.7 + 0.3 * vnoise(at * float2(210.0, 30.0))));
  else if (stuff == 9) {                                      // the lantern's brass, brown with age where no hand has rubbed it
    float worn = 0.25 + 0.55 * sstep(0.2, 0.8, 0.5 * vnoise3(in.local * float3(34.0, 60.0, 34.0)) + 0.3 * vnoise3(in.local * float3(120.0, 260.0, 120.0)) + 0.35 * saturate(N.y));
    albedo = mix(float3(0.060, 0.040, 0.026), float3(0.24, 0.145, 0.060), worn);
    own = mix(float3(0.22, 0.16, 0.11), float3(0.62, 0.42, 0.20), worn) * shore_shown(reflect(-V, N), P, mix(4.0, 2.5, worn)) * mix(0.35, 1.0, sstep(-0.5, 0.4, reflect(-V, N).y));
    shine = 0.5;
  } else if (stuff == 10) {                                   // its glass: what is behind shows through, the sky lies on it, and a small flame stands inside
    float2 v = V.xz / max(length(V.xz), 0.05), p = in.wpos.xz - L.lamp.xz;
    float on = dot(p, v), y = in.local.y - 0.108 - V.y / max(length(V.xz), 0.05) * on, off = abs(p.x * v.y - p.y * v.x), f = saturate(dot(N, V));
    float tall = saturate((y + 0.017) / 0.046), wide = 0.0085 * sqrt(tall) * (1.0 - tall) * 2.4 + 0.0004;
    float flame = sstep(wide, wide * 0.35, off) * step(0.001, tall) * step(tall, 0.999), halo = exp(-(off * off + 0.55 * y * y) * 1500.0);
    float3 R = reflect(-V, N);
    float edge = pow(1.0 - f, 3.0);
    own = shore_shown(float3(-V.x, 0.12, -V.z), P, 4.0) * (0.17 + 0.13 * f) * float3(0.86, 0.90, 0.84) + shore_shown(R, P, 3.0) * (0.05 + 0.40 * edge)
        + Lamp.w * (float3(1.0, 0.62, 0.24) * (3.4 * flame + 1.15 * halo + 0.16) + float3(1.0, 0.45, 0.13) * 0.30 * edge);
    albedo = float3(0.02);
    shine = 0.7;
  } else if (stuff == 11) albedo = float3(0.085, 0.075, 0.030);
  else if (stuff >= 12) {
    if (dot(N, V) < 0.0) N = -N;
    if (stuff == 12) {                                        // a ghost crab: sand-coloured, speckled, flushed at the joints
      float f = vnoise3(in.local * 420.0) * 0.5 + vnoise3(in.local * 150.0) * 0.5;
      albedo = mix(float3(0.42, 0.27, 0.15), float3(0.62, 0.47, 0.30), f) * (0.72 + 0.28 * sstep(0.015, 0.045, in.local.y));
      shine = 0.25;
    } else if (stuff == 13) {                                 // the turtle's shell: five plates down the middle, more at the sides
      // (no two plates alike: the lines between them wander, and each plate is a low dome with rings where it grew)
      float2 p = in.local.xz + 0.022 * (float2(vnoise(in.local.xz * 11.0), vnoise(in.local.xz * 11.0 + 5.0)) - 0.5);
      float sx = abs(p.x), mid = sstep(0.088, 0.082, sx);
      float rows = mix((p.y + 0.34) * 9.4 + 0.5, (p.y + 0.34) * 7.6, mid), f = fract(rows) - 0.5;
      float gap = min((0.5 - abs(f)) / 8.5, abs(sx - 0.085 - 0.014 * abs(f)));
      gap = min(gap, abs(sx - 0.215 + 0.25 * max(abs(p.y) - 0.1, 0.0)));
      float seam = sstep(0.007, 0.001, gap), dome = sstep(0.0, 0.040, gap);
      N = normalize(N + float3(sign(p.x) * (sx - (sx < 0.092 ? 0.0 : 0.15)) * 3.0, 0.0, f * 0.7) * (1.0 - 0.7 * dome));
      // (each plate has a tone of its own, paler in the middle, and faint lines that follow its outline)
      float own1 = hash2i(int2(int(floor(rows)) + 9, sx < 0.085 + 0.014 * abs(f) ? 1 : (p.x > 0.0 ? 2 : 3)));
      float grown = 0.5 + 0.5 * cos(gap * 620.0 + 2.0 * vnoise(p * 26.0));
      albedo = mix(float3(0.115, 0.108, 0.070), float3(0.190, 0.172, 0.112), 0.55 * dome + 0.45 * own1) * (0.90 + 0.10 * grown * dome) * (0.86 + 0.28 * vnoise(p * float2(46.0, 60.0))) * (1.0 - 0.58 * seam);
      albedo = mix(albedo, float3(0.36, 0.30, 0.21), 0.55 * sstep(0.50, 0.85, vnoise(p * 11.0 + 7.0)) * (0.4 + 0.6 * seam));   // dry sand on its back, most of it in the seams
      shine = 0.30;
    } else if (stuff == 14) {                                 // its skin: grey-olive, mottled
      // (the head is a part of its own: what is painted on it goes on where the neck ends, see turtleHead)
      bool head = in.stuff > 14.2;
      float3 p = in.local + (head ? float3(0.0, 0.10, 0.43) : float3(0.0));
      float scale = 1.0 - abs(2.0 * vnoise3(p * 74.0) - 1.0), blotch = 0.6 * vnoise3(p * 11.0) + 0.4 * vnoise3(p * 31.0);
      albedo = mix(float3(0.110, 0.108, 0.082), float3(0.205, 0.195, 0.145), sstep(0.25, 0.75, blotch)) * (1.0 - 0.38 * sstep(0.72, 0.98, scale));
      if (!head && abs(p.x) < 0.09 && p.z > 0.2) {            // the folds of its neck, darkest where it goes in under the shell
        float k = p.z + 0.10 * abs(p.x) + 0.006 * vnoise(p.xy * 60.0);
        albedo *= (1.0 - 0.26 * exp(-pow((k - 0.388) / 0.008, 2.0))) * mix(0.25, 1.0, sstep(0.315, 0.385, p.z));
      }
      shine = 0.22;
    } else if (stuff == 15) {                                 // a dolphin: dark back, grey side, pale belly, and wet all over
      float3 p = in.local;
      p.x = abs(p.x);
      cover = sstep(in.light - 0.02, in.light + 0.02, in.wpos.y);
      // (the cape dips under the fin, and the pale of the belly rises toward the flank behind the flipper)
      float back = sstep(-0.015, 0.065, p.y - 0.035 * cos(p.z * 5.2) + 0.02 * vnoise(p.zy * float2(9.0, 14.0)));
      float belly = sstep(-0.045, -0.115, p.y + 0.030 * sin(p.z * 6.0 + 0.6));
      albedo = mix(mix(float3(0.120, 0.135, 0.150), float3(0.030, 0.036, 0.044), back), float3(0.42, 0.41, 0.40), belly);
      albedo = mix(albedo, float3(0.036, 0.042, 0.050), max(max(sstep(-0.70, -0.90, p.z), sstep(0.17, 0.21, p.y) * step(p.z, 0.3)), sstep(0.13, 0.30, p.x)));    // (fins and flukes)
      // the line of the mouth, which turns up at its end, and the eye behind it
      float lips = -0.034 - 0.10 * (0.94 - p.z) + 0.55 * max(0.775 - p.z, 0.0) * max(0.775 - p.z, 0.0) * 6.0;
      float mouth = sstep(0.0075, 0.0020, abs(p.y - lips)) * sstep(0.675, 0.70, p.z);
      float2 eye = (p.zy - float2(0.628, -0.010)) / float2(0.021, 0.015);
      float lid = length(eye), seen = sstep(0.05, 0.07, p.x);
      albedo *= (1.0 - 0.80 * mouth) * (1.0 - 0.55 * seen * sstep(1.9, 1.1, lid));
      // The wet skin mirrors the sky; the water runs off it in films, which break the shine up along the body.
      float3 R = reflect(-V, N);
      float f = pow(1.0 - saturate(dot(N, V)), 5.0), film = vnoise3(p * float3(13.0, 13.0, 3.4) + 3.0) * 0.6 + 0.4 * vnoise3(p * float3(34.0, 34.0, 11.0));
      float wet = 0.35 + 1.1 * sstep(0.36, 0.66, film);
      float milk = pow(saturate(dot(R, normalize(float3(0.42, 0.74, -0.52)))), 26.0);
      own = shore_shown(R, P, 1.5) * (0.04 + 0.75 * f) * wet + L.hours.z * float3(0.34, 0.40, 0.50) * milk * sstep(0.38, 0.62, film);
      // the wave throws its light up at the belly and the undersides of the fins, in streaks where the water still clings
      own += L.glow.rgb * L.glow.w * (sstep(0.35, -0.9, N.y) * (0.010 + 0.045 * belly) * (0.3 + 1.2 * film) + 0.55 * f * sstep(0.45, -0.5, N.y) * sstep(0.42, 0.75, film));
      own *= 1.0 - 0.85 * seen * sstep(1.25, 0.8, lid);
      own += seen * 0.35 * L.hours.z * float3(0.6, 0.75, 1.0) * sstep(0.30, 0.10, length(eye - float2(0.25, 0.35)));
      shine = 0.8;
    } else if (stuff == 17) {                                 // a shell: ribs from the hinge outward, bands across
      float rib = 0.5 + 0.5 * cos(at.y * 6.2831 * 9.0), band = vnoise(float2(at.x * 7.0 + in.light * 25.0, 2.0));
      albedo = mix(float3(0.62, 0.52, 0.43), float3(0.55, 0.30, 0.20), 0.75 * band) * (0.62 + 0.38 * rib) * (0.75 + 0.25 * at.x);
      shine = 0.15;
    } else { albedo = float3(0.012); shine = 1.0; }
  }

  float day = 1.0 - L.hours.z;
  float ndl = dot(N, L.sun.xyz);
  float3 sun = L.sunCol.rgb * (saturate(ndl) + through * saturate(-ndl) * 0.55);
  float3 light = L.sky.rgb * mix(0.42, 1.0, N.y * 0.5 + 0.5) + sun;
  // the sea's light from below and from the right; the lantern close by
  float3 G = L.glow.rgb * L.glow.w;
  light += G * (stuff == 15 ? 0.12 : in.light) * (0.35 + 0.65 * saturate(dot(N, normalize(float3(0.8, -0.05, -0.55)))));
  // at night the open sky and the glowing sea draw a faint line round everything, and the lamp on the net lights what is near it
  light += L.hours.z * float3(0.030, 0.048, 0.080) * (0.35 + 0.65 * pow(1.0 - saturate(dot(N, V)), 2.0) + 0.5 * saturate(N.y));
  float3 far1 = L.netLamp.xyz - in.wpos;
  float fd = dot(far1, far1);
  if (fd < 400.0) light += float3(1.0, 0.54, 0.22) * L.netLamp.w * 4.5 * (0.35 + 0.65 * abs(dot(N, far1 / sqrt(fd)))) / (1.0 + fd * 0.45);
  float3 l = L.lamp.xyz - in.wpos;
  float d2 = dot(l, l);
  if (stuff != 10) light += float3(1.0, 0.56, 0.24) * L.lamp.w * 2.2 * saturate(dot(N, l / sqrt(d2)) * 0.85 + 0.15) / (0.06 + d2);
  if (stuff == 13 || stuff == 14) light = mix(light, float3(dot(light, float3(0.30, 0.45, 0.25))), 0.55);        // (old horn and skin: the blue light does not turn her blue)
  float3 col = albedo * light + own;
  float3 H = normalize(L.sun.xyz + V);
  col += L.sunCol.rgb * shine * pow(saturate(dot(N, H)), 40.0);
  if (stuff == 9 || stuff == 10) col += float3(1.0, 0.56, 0.24) * L.lamp.w * shine * 0.6 * pow(1.0 - saturate(dot(N, V)), 3.0);
  col = mix(col, in.air.rgb, in.air.a);
  // (thin or meshed ones cover only part of a pixel)
  return float4(col * L.rain.z, saturate(cover));
}

// ------------------------------------------------------------------ dolphins in the wave
// They are drawn first into a picture of their own, as they would be seen without the water: r light, g body, b its pale belly.
// Then the rows of the wave they swim in are drawn once more, and each pixel looks for them along its ray as the water bends it.
struct shore_Pod {
  float4 crop;        // which part of the view the picture shows: scale, shift
  float4 info;        // x the slot of their wave, y seconds since it broke at q = 8, z how long what they stirred is followed (s), w 1 while they are there, more (up to 2) while one leaves it
};
struct shore_PodV { float4 pos [[position]]; float3 wpos; float3 n; float3 local; float seen [[flat]]; float crest [[flat]]; };
inline float4 shore_podCrop(float4 c, constant shore_Pod& D) { return float4(c.xy * D.crop.xy + D.crop.zw * c.w, c.zw); }
vertex shore_PodV shore_pod_vs(const device shore_ThingV* V [[buffer(0)]], constant Cam& C [[buffer(1)]], constant shore_Pod& D [[buffer(2)]],
                               const device shore_Place* P [[buffer(3)]], uint vid [[vertex_id]], uint iid [[instance_id]]) {
  shore_PodV o;
  float3 p = V[vid].pos.xyz, n = V[vid].nrm.xyz;
  o.local = p;
  shore_swim(p, n, float4(0.0, P[iid].more.yzw));
  o.crest = P[iid].more.x;                                     // (what stands out above it is no longer in the water)
  o.wpos = (P[iid].model * float4(p, 1.0)).xyz;
  o.n = (P[iid].model * float4(n, 0.0)).xyz;
  o.seen = P[iid].more.y;
  o.pos = shore_podCrop(C.viewProj * float4(o.wpos, 1.0), D);
  return o;
}
fragment float4 shore_pod_fs(shore_PodV in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Pod& D [[buffer(2)]], texture2d<float> heapT [[texture(6)]]) {
  float3 V = normalize(C.camPos.xyz - in.wpos), N = normalize(in.n), p = in.local;
  float edge = 1.0 - abs(dot(N, V));
  // the water lights up in the thin layer that is dragged along: seen edge-on that is a bright line. It streams back over the skin,
  // brightest where the body parts the water and at the ends of its fins
  float run = heapT.sample(shoreOnce, float2(p.z * 0.55 + 1.1 * D.info.y, (p.y + p.x) * 0.9), level(1.0)).x;
  float beak = sstep(0.62, 0.93, p.z), fluke = sstep(-0.80, -0.98, p.z);
  float fin = max(sstep(0.20, 0.34, p.y) * sstep(0.35, 0.1, p.z), sstep(0.19, 0.34, abs(p.x)));
  float strand = heapT.sample(shoreOnce, float2(p.z * 0.35 + 1.1 * D.info.y, p.y * 2.6 + p.x), level(0.0)).y;
  float skin = edge * edge * (0.05 + 0.75 * run * run) + 0.45 * pow(edge, 5.0) * run + 0.16 * sstep(0.55, 0.95, strand) * sstep(0.5, -0.6, p.z);
  float light = skin * (0.8 + 1.0 * beak + 0.6 * fin + 0.4 * fluke) + 0.12 * beak * beak + (0.03 * fluke + 0.05 * fin) * run;
  float seen = in.seen * sstep(in.crest + 0.01, in.crest - 0.05, in.wpos.y);
  return float4(light * seen, seen, sstep(0.02, -0.12, p.y) * seen, 0.0);
}

// What they stir stays where they have been, and is wound up by the eddies that each stroke of the flukes sheds. `off`: where it
// left the body, from its middle (along the shore, up, and through the wave; m). Gives where it is now, w how bright.
constant float SHORE_BEATS[3] = { 1.45, 1.75, 1.60 };
inline float4 shore_stirred(int k, float ago, float3 off, bool flukes, constant shore_Pod& D, constant float4* Way) {
  float f = ago / D.info.z, at = f * 63.0;
  int a = clamp(int(at), 0, 62);
  float4 w0 = Way[k * 64 + a], w1 = Way[k * 64 + a + 1], w = mix(w0, w1, saturate(at - float(a)));
  if (flukes) {
    // each half beat leaves an eddy, turning the other way from the last
    float pace = 6.2831853 * SHORE_BEATS[k], ph = pace * (D.info.y - ago) - 2.4, v = max((w0.z - w1.z) * 63.0 / D.info.z, 0.5);
    float2 p = float2(0.0, 0.12 * sin(ph)) + off.xy * (1.0 + 0.9 * ago), sum = float2(0.0);
    float turn = floor(ph / 3.14159265);
    for (int j = -1; j <= 1; j++) {
      float n = turn + float(j), sgn = fmod(abs(n), 2.0) < 0.5 ? 1.0 : -1.0;
      float2 r = p - float2(((n + 0.5) * 3.14159265 - ph) / pace * v, 0.10 * sgn);
      float an = -sgn * 4.4 * ago * exp(-dot(r, r) * 15.0), c = cos(an), s = sin(an);
      sum += float2(r.x * c - r.y * s, r.x * s + r.y * c) - r;
    }
    p += sum;
    off.xy = p + float2(-0.95, 0.0);
  }
  // (the water in the face is drawn upward with all that is in it)
  return float4(w.x + off.z, w.y + off.y + 0.16 * ago * ago, -(w.z + off.x), w.w * sstep(1.0, 0.65, f));
}
struct shore_PodStir { float4 pos [[position]]; float2 at; float light; };
// first of all as threads of light: lines of water that were drawn past the flukes, the back fin and the flippers
constant int SHORE_THREAD = 80;
vertex shore_PodStir shore_podThread_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Pod& D [[buffer(2)]],
                                        constant float4* Way [[buffer(3)]]) {
  int k = int(iid) % 3, j = int(iid) / 3;
  float g = float(vid >> 1) / float(SHORE_THREAD - 1), ago = D.info.z * g * g * 0.4 + D.info.z * g * 0.6, then = D.info.y - ago;
  float h1 = hash2i(int2(j, k + 11)), h2 = hash2i(int2(j, k + 23)), h3 = hash2i(int2(j, k + 37));
  bool flukes = j < 11;
  float3 off = flukes ? float3(0.0, 0.11 * (h1 - 0.5), 0.40 * (h2 - 0.5)) : (j < 13 ? float3(-0.24, 0.34 - 0.05 * h1, 0.0) : float3(0.12, -0.24 + 0.04 * h1, j & 1 ? 0.26 : -0.26));
  off.xy += (float2(vnoise(float2(then * 2.3, h3 * 90.0)), vnoise(float2(then * 2.6 + 40.0, h3 * 90.0))) - 0.5) * (0.06 + 0.42 * ago);
  float4 p = shore_stirred(k, ago, off, flukes, D, Way), q = shore_stirred(k, ago + 0.012, off, flukes, D, Way);
  float4 c = C.viewProj * float4(p.xyz, 1.0), e = C.viewProj * float4(q.xyz, 1.0);
  float2 along = (e.xy / e.w - c.xy / c.w) * float2(C.viewport.x / C.viewport.y, 1.0), side = float2(-along.y, along.x) / max(length(along), 1e-5);
  float r = (0.012 + 0.030 * h3 * h3) * (1.0 + 2.6 * ago), least = 1.2 * C.viewport.w * c.w, drawn = max(r, least);
  float beads = sstep(0.25, 0.85, vnoise(float2(then * 7.0, h3 * 60.0 + 9.0)));       // (where it was torn harder)
  shore_PodStir o;
  o.at = float2(0.0, float(vid & 1) * 2.0 - 1.0);
  o.light = p.w * (r / drawn) * sstep(0.0, 0.05, ago) * exp(-ago * 2.0) / (1.0 + 2.0 * ago) * (0.10 + 0.90 * beads) * (flukes ? 0.42 : 0.36);
  c.xy += side * o.at.y * drawn * float2(C.viewport.y / C.viewport.x, 1.0) * C.viewport.z;
  o.pos = p.w > 0.0 ? shore_podCrop(c, D) : float4(NAN);
  return o;
}
// then as a faint cloud between them, and small sparks
vertex shore_PodStir shore_podStir_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Pod& D [[buffer(2)]],
                                      constant float4* Way [[buffer(3)]]) {
  shore_PodStir o;
  o.pos = float4(0.0, 0.0, -1.0, 0.0); o.at = float2(0.0); o.light = 0.0;
  int k = int(iid) % 3, i = int(iid) / 3;
  bool spark = i >= 240;
  int n = spark ? 460 : 240;
  if (spark) i -= 240;
  // one leaves every few milliseconds, and lives as long as what they stirred is followed
  float every = D.info.z / float(n), newest = floor(D.info.y / every), ago = D.info.y - (newest - float(i)) * every;
  int id = int(newest) - i + k * 7919 + (spark ? 50000 : 0);
  float h1 = hash2i(int2(id, 1)), h2 = hash2i(int2(id, 2)), h3 = hash2i(int2(id, 3)), h4 = hash2i(int2(id, 4)), h5 = hash2i(int2(id, 5));
  bool flukes = h1 < 0.74;
  float3 off = float3(0.10 * (h2 - 0.5), 0.15 * (h3 - 0.5), 0.45 * (h5 - 0.5));
  if (!flukes) off = float3(h1 < 0.88 ? float2(-0.22, 0.32 - 0.10 * h2) : float2(0.12, -0.24 + 0.08 * h2), off.z) + float3(h3 - 0.5, h4 - 0.5, 0.0) * (0.03 + 0.14 * ago);
  float4 p = shore_stirred(k, ago, off, flukes, D, Way);
  if (p.w <= 0.0) return o;
  float4 c = C.viewProj * float4(p.xyz, 1.0);
  float least = 1.1 * C.viewport.w * c.w, r = spark ? 0.003 + 0.007 * h4 * h4 : (0.035 + 0.05 * h4) * (1.0 + 1.3 * ago), drawn = max(r, least);
  o.at = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
  o.light = p.w * sstep(0.0, 0.04, ago) * exp(-ago * (spark ? 1.0 : 1.8) * (0.6 + 0.8 * h2)) * (spark ? 1.7 * (r * r) / (drawn * drawn) : (flukes ? 0.115 : 0.045));
  c.xy += o.at * drawn * float2(C.viewport.y / C.viewport.x, 1.0) * C.viewport.z;
  o.pos = shore_podCrop(c, D);
  return o;
}
fragment float4 shore_podStir_fs(shore_PodStir in [[stage_in]]) {
  float a = saturate(1.0 - dot(in.at, in.at));
  return float4(in.light * a * a, 0.0, 0.0, 0.0);
}

struct shore_PodIn { float4 pos [[position]]; float3 wpos; float3 n; float4 aux; float2 at; float behind; float right; };
inline shore_PodIn shore_podSkin(const device shore_Vert* V, uint vid, constant Cam& C, constant shore_U& U, const device shore_Wave* T, constant shore_Pod& D) {
  shore_Vert v = V[vid];
  shore_Wave w = T[int(D.info.x) * SHORE_NS + (int(vid) / int(U.grid.x)) * (SHORE_NS - 1) / (int(U.grid.y) - 1)];
  shore_PodIn o;
  o.wpos = v.pos.xyz; o.n = v.nrm.xyz; o.aux = v.aux; o.at = float2(v.pos.w, v.more.x);
  o.behind = w.a.y + 0.24 * w.a.z - v.nrm.w;                   // how far behind this skin of water they swim (m)
  o.right = sstep(3.0, 2.4, abs(v.nrm.w - w.a.y));             // (on their own wave only)
  o.pos = C.viewProj * float4(v.pos.xyz, 1.0);
  o.pos.z -= 0.00002 * o.pos.w;
  // (only the front of the wave, and only near where they are: nothing of them could be seen elsewhere)
  float2 far = abs(ndcToUV(shore_podCrop(o.pos, D).xy / max(o.pos.w, 0.1)) - 0.5);
  if (o.right <= 0.0 || v.aux.z < -0.5 || v.aux.z > 2.6 || v.aux.w < 0.08 || v.aux.y > 4.95 || max(far.x, far.y) > 1.1) o.pos = float4(NAN);
  return o;
}
vertex shore_PodIn shore_podIn_vs(const device shore_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant shore_U& U [[buffer(4)]],
                                  const device shore_Wave* T [[buffer(5)]], constant shore_Pod& D [[buffer(7)]]) {
  return shore_podSkin(V, vid, C, U, T, D);
}
// and once more upside down, for the wet sand
vertex shore_PodIn shore_podInMirror_vs(const device shore_Vert* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]], constant shore_U& U [[buffer(4)]],
                                        const device shore_Wave* T [[buffer(5)]], constant shore_Pod& D [[buffer(7)]]) {
  shore_PodIn o = shore_podSkin(V, vid, C, U, T, D);
  if (o.right > 0.0) {
    o.pos = C.viewProj * float4(o.wpos.x, 0.12 - o.wpos.y, o.wpos.z, 1.0);
    o.pos.x *= SHORE_MARGIN;
    o.pos.z -= 0.00002 * o.pos.w;
  }
  return o;
}
fragment float4 shore_podIn_fs(shore_PodIn in [[stage_in]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]], constant shore_Pod& D [[buffer(7)]],
                               texture2d<float> ripT [[texture(1)]], texture2d<float> pod [[texture(15)]]) {
  float ahead = in.aux.z, high = in.aux.w, t = C.camPos.w;
  float on = in.right * sstep(-0.35, 0.0, ahead) * sstep(2.4, 1.6, ahead) * sstep(0.10, 0.25, high) * sstep(4.8, 3.9, in.aux.y);
  // (the falling lip hides them)
  on *= 1.0 - sstep(2.0, 3.0, in.aux.y) * sstep(0.0, 0.22, ahead) * sstep(0.40, 0.16, ahead - shore_tip(in.aux.y));
  float3 V = normalize(C.camPos.xyz - in.wpos), N = normalize(in.n);
  if (dot(N, V) < 0.0) N = -N;
  float2 small = ripT.sample(shoreTile2, in.at * float2(0.40, 0.24) + float2(0.02, -0.11) * t).xy;
  N = normalize(N + float3(0.0, small.y, small.x) * 0.035);
  float nv = saturate(dot(N, V));
  float3 R = refract(-V, N, 0.76);
  float deep = max(in.behind, 0.06) / max(R.x, 0.30);
  float4 c = C.viewProj * float4(in.wpos + R * deep, 1.0);
  c = shore_podCrop(c, D);
  float2 uv = ndcToUV(c.xy / c.w);
  if (D.info.w > 1.0) {
    // (one that goes out through the crest must meet its other half there: toward the crest the water bends nothing)
    float4 s = shore_podCrop(C.viewProj * float4(in.wpos, 1.0), D);
    uv = mix(uv, ndcToUV(s.xy / s.w), (D.info.w - 1.0) * sstep(0.42, 0.90, in.wpos.y / max(high, 0.2)));
  }
  // (over the rounded top the water bends so much that a fin would be seen there a second time, by itself)
  on *= mix(sstep(0.72, 0.45, N.y) * sstep(1.02, 0.88, in.wpos.y / max(high, 0.2)), 1.0, saturate(D.info.w - 1.0));
  if (on <= 0.0 || any(uv < 0.0) || any(uv > 1.0)) return float4(0.0);
  float4 p = pod.sample(linClamp, uv, level(0.2 + 1.6 * saturate(deep - 0.35)));
  // (and the water between takes up some of the light and spreads it)
  p.r += 0.55 * pod.sample(linClamp, uv, level(3.6)).r + 0.35 * pod.sample(linClamp, uv, level(5.2)).r;
  float3 clear = exp(-deep * float3(1.6, 0.42, 0.34)) * (1.0 - pow(1.0 - nv, 5.0)) * on;
  float3 G = L.glow.rgb * L.glow.w;
  float3 light = mix(G * float3(0.5, 0.8, 0.95), G * float3(6.0, 2.6, 1.40), sstep(0.1, 1.1, p.r)) * p.r * clear;
  float cover = saturate(p.g) * 0.90 * clear.b;
  float3 body = (L.deep.rgb * 0.5 + G * (0.012 + 0.05 * p.b)) * cover;
  return float4((light + body) * L.rain.z, cover);
}

// ------------------------------------------------------------------ what a leaping dolphin flings about
// The ragged sheet of water it tears out of the crest (instances 0…), what streams off its fins, flukes and belly on the way (420…), and the
// splash it ends in: a crown of fingers and a column over it, and the mist that hangs there (900…). Each drop knows from its number when
// and where it leaves and how it flies.
struct shore_Fling { float4 from; float4 speed; float4 more; };      // ShoreFling in ShoreLife.swift
struct shore_FlingOut { float4 pos [[position]]; float2 at; float4 col [[flat]]; float3 look [[flat]]; };     // look: xy where in the mist, z 1 for mist
inline float3 shore_flown(constant shore_Fling& F, float u) { return F.from.xyz + F.speed.xyz * u - float3(0.0, 4.9 * u * u, 0.0); }
vertex shore_FlingOut shore_fling_vs(uint vid [[vertex_id]], uint iid [[instance_id]], constant Cam& C [[buffer(1)]], constant shore_Look& L [[buffer(2)]],
                                     constant shore_Fling& F [[buffer(3)]]) {
  shore_FlingOut o;
  o.pos = float4(0.0, 0.0, -1.0, 0.0); o.at = float2(0.0); o.col = float4(0.0); o.look = float3(0.0);
  int i = int(iid), n = i + int(F.more.x) * 4001;
  float h[8];
  for (int j = 0; j < 8; j++) h[j] = hash2i(int2(n, 60 + j));
  float u = F.from.w, air = F.speed.w, much = F.more.y, f, life, lit;
  float3 p, v;
  bool mist = false;
  // (the sheet and the crown are torn into fingers, some long and some short)
  float finger = floor(h[1] * 13.0), reach = 0.35 + 0.65 * hash2i(int2(int(finger), int(F.more.x) * 7 + (i < 420 ? 3 : 5)));
  float an = (finger + 0.5 + (h[2] - 0.5) * 0.70) / 13.0 * 6.2831853;
  float3 out = float3(cos(an), 0.0, sin(an));
  if (i < 420) {
    mist = i < 40;
    float left = mix(-0.17, 0.17, h[0]);
    f = u - left; life = mist ? 0.75 : 0.85;
    float3 c = shore_flown(F, left), way = normalize(F.speed.xyz - float3(0.0, 9.8 * left, 0.0));
    p = c + way * ((F.more.z - c.y) / max(way.y, 0.3)) + out * (0.10 + 0.07 * h[3]);
    float up = h[4] * h[4];
    v = out * (0.35 + 0.95 * h[5]) * reach + float3(0.0, 0.5 + 3.3 * up * reach, 0.0) * sqrt(much) + float3(F.speed.x, 0.0, F.speed.z) * (0.25 + 0.35 * up);
    if (mist) v *= 0.55;
    lit = 1.25;
  } else if (i < 900) {
    float left = 0.95 * air * pow(h[0], 1.7);
    f = u - left; life = 1.0;
    // from the tips and the trailing edges of its fins, and from the line of its belly
    float3 way = normalize(F.speed.xyz - float3(0.0, 9.8 * left, 0.0)), side = normalize(cross(way, float3(0.0, 1.0, 0.0))), top = cross(side, way);
    float s = h[2] < 0.5 ? -1.0 : 1.0, along, across, over;
    if (h[1] < 0.42) { along = -0.98; across = s * 0.26 * h[3]; over = 0.0; }
    else if (h[1] < 0.62) { along = 0.20 - 0.10 * h[3]; across = s * (0.14 + 0.18 * h[3]); over = -0.10 - 0.20 * h[3]; }
    else if (h[1] < 0.72) { along = -0.24; across = 0.0; over = 0.20 + 0.15 * h[3]; }
    else { along = 0.45 - 1.1 * h[3]; across = 0.03 * s; over = -0.17 + 0.09 * h[3]; }
    over -= 0.24 * along * along * sstep(0.0, 0.45, left);
    p = shore_flown(F, left) + way * along + side * across + top * over;
    v = (F.speed.xyz - float3(0.0, 9.8 * left, 0.0)) * mix(0.62, 0.92, h[4]) + (float3(h[5], h[6], h[7]) - 0.5) * 0.55;
    lit = 0.55;
  } else {
    mist = i < 1020;
    bool column = h[7] < 0.45;
    f = u - air - (column ? 0.05 + 0.30 * h[0] : 0.09 * h[0]); life = mist ? 1.9 : 1.6;
    p = shore_flown(F, air); p.y = 0.04;
    if (column) { p += out * 0.10 * h[3]; v = out * 0.55 * h[5] + float3(0.0, 1.6 + 4.6 * h[4] * sqrt(h[6]), 0.0) * sqrt(much); }
    else { p += out * (0.16 + 0.08 * h[3]); v = out * (0.7 + 1.5 * h[5]) * sqrt(reach) + float3(0.0, 1.0 + 3.9 * h[4] * reach, 0.0) * sqrt(much); }
    v += float3(F.speed.x, 0.0, F.speed.z) * 0.16;
    if (mist) v.y *= 1.15;
    lit = 1.5;
  }
  if (f <= 0.0 || f >= life) return o;
  // the air holds the small ones back
  float size = mix(0.0018, 0.0135, h[6] * h[6] * h[6] * h[6]), k = mist ? 3.2 : mix(1.3, 0.25, saturate(size / 0.007));
  float e = exp(-k * f), g = mist ? 1.6 : 9.8;
  p += v * (1.0 - e) / k; p.y -= g / k * (f - (1.0 - e) / k);
  v = v * e; v.y -= g / k * (1.0 - e);
  if (p.y < 0.0) return o;
  float age = f / life, clear = 1.0;
  if (i < 900 && !mist && u < air + 0.3) {
    // (none that would lie before the body like beads on it)
    float3 way = normalize(F.speed.xyz - float3(0.0, 9.8 * u, 0.0)), q = p - shore_flown(F, u), V = normalize(C.camPos.xyz - p);
    float at = dot(q, way);
    q -= way * at; q -= V * dot(q, V);
    q += cross(normalize(cross(way, float3(0.0, 1.0, 0.0))), way) * at * at * (0.05 + 0.23 * sstep(0.0, 0.45, u));
    clear = sstep(0.75, 1.15, length(q) / (0.19 * sqrt(max(1.0 - at * at, 0.02))));
  }
  float4 c = C.viewProj * float4(p, 1.0);
  if (c.w < 0.6) return o;
  float aspect = C.viewport.y / C.viewport.x, least = 0.80 * C.viewport.w * c.w, r = mist ? (0.07 + 0.13 * h[3]) * (0.7 + 2.0 * age) * (0.6 + 0.4 * much) : size, drawn = max(r, least);
  float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0, along = float2(1.0, 0.0);
  float longer = 1.0;
  if (!mist) {
    // (drawn out along its way, as the eye sees something that quick; thin threads while the water still hangs together)
    float4 b = C.viewProj * float4(p + v * 0.01, 1.0);
    float2 way = (b.xy / b.w - c.xy / c.w) * float2(1.0 / aspect, 1.0) * c.w / C.viewport.z;     // (m, across the view)
    float len = length(way);
    if (len > 1e-6) { along = way / len; longer = 1.0 + min(len * (1.1 + 1.6 * sstep(0.22, 0.0, f)) / drawn, 9.0); }
  }
  float2 at = along * corner.x * longer + float2(-along.y, along.x) * corner.y;
  c.xy += at * drawn * float2(aspect, 1.0) * C.viewport.z;
  c.z -= 0.0002 * c.w;
  o.pos = c;
  o.at = corner;
  o.look = float3(h[5], h[7] + 0.05 * f, mist ? 1.0 : 0.0);
  // it glows from having been torn, less and less, and catches the light of the sky
  float3 G = L.glow.rgb * L.glow.w, sky = L.sky.rgb * 1.3 + L.hours.z * float3(0.075, 0.105, 0.150);
  float hot = lit * exp(-f * (mist ? 2.6 : 1.9)) * (mist ? 0.60 : 0.30 + 2.6 * h[3] * h[3] * h[3]);
  float a = mist ? 0.26 * sstep(0.0, 0.10, age) * (1.0 - age) * (1.0 - age) : sstep(0.0, 0.03, f) * sstep(1.0, 0.70, age) * pow(r / drawn, 2.0) / sqrt(longer) * 2.3 * clear;
  o.col = float4((sky * (mist ? 0.55 : 1.4) + mix(G * float3(0.5, 0.8, 0.95), G * float3(5.0, 2.4, 1.35), saturate(hot * 0.8)) * hot) * L.rain.z, a * sstep(0.0, 0.5, L.hours.z));
  return o;
}
fragment float4 shore_fling_fs(shore_FlingOut in [[stage_in]], texture2d<float> heapT [[texture(6)]]) {
  float a = saturate(1.0 - dot(in.at, in.at));
  a *= a;
  if (in.look.z > 0.5) { float m = heapT.sample(shoreTile2, in.look.xy + in.at * 0.17).x; a *= 2.2 * m * m; }
  a = saturate(a * in.col.a);
  return float4(in.col.rgb * a, a * 0.6);
}
