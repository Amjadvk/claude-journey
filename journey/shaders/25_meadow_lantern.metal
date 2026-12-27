// The star lantern of a Kerala Christmas (MeadowLantern.swift): folded paper over bamboo strips with a bulb inside, on a
// bamboo pole, tassels of cut paper below. It turns slowly on its cord and swings with the wind.
struct MeadowLampV { float4 pos; float4 nrm; float4 uv; };   // pos w: 0 pole, 1 cord, 2 paper, 3 tassel; nrm w: which strip; uv: along, across, tint, length down the strip
struct MeadowLampU { float4 base; float4 hang; float4 turn; };  // the pole's foot; where the cord is tied, w how far below the middle of the star is; turn: cos/sin of its twist, swing right and forward
struct MeadowLampOut { float4 pos [[position]]; float3 wpos; float3 n; float4 uv; float kind [[flat]]; float3 lp; };

vertex MeadowLampOut meadow_lamp_vs(const device MeadowLampV* V [[buffer(0)]], uint vid [[vertex_id]], constant Cam& C [[buffer(1)]],
                                    constant MeadowLampU& U [[buffer(2)]]) {
  MeadowLampV v = V[vid];
  MeadowLampOut o;
  float3 p = v.pos.xyz, n = v.nrm.xyz;
  float t = C.camPos.w;
  o.lp = p + float3(0.0, U.hang.w, 0.0);                        // from the middle of the star
  if (v.pos.w > 0.5) {
    if (v.pos.w > 2.5) {
      // paper strips: held at the top, more and more free below
      float s = v.uv.w, k = v.nrm.w;
      float w = C.p0.z;
      p.x += s * s * (0.9 * w * (0.35 + 0.65 * meadow_gust(U.base.xz, C)) + 0.35 * sin(t * (1.3 + 0.2 * fract(k * 7.1)) - s * 7.0 + k) * (0.4 + w));
      p.z += s * s * 0.5 * sin(t * 1.1 + k * 3.0 - s * 5.0);
      p.y += s * s * s * 0.5 * w;
    }
    float c = U.turn.x, sn = U.turn.y;
    p = float3(p.x * c + p.z * sn, p.y, p.z * c - p.x * sn);
    n = float3(n.x * c + n.z * sn, n.y, n.z * c - n.x * sn);
    p.x -= p.y * U.turn.z; p.z -= p.y * U.turn.w;
    p += U.hang.xyz;
  } else p += U.base.xyz;
  o.pos = C.viewProj * float4(p, 1.0);
  if (v.pos.w == 1.0) {   // the cord never thinner than a pixel and a half
    float wide = max(0.004, 0.8 * o.pos.w / (C.viewport.z * C.viewport.y * 0.5));
    p += normalize(cross(float3(0.0, 1.0, 0.0), p - C.camPos.xyz)) * v.uv.y * wide;
    o.pos = C.viewProj * float4(p, 1.0);
  }
  o.wpos = p; o.n = n; o.uv = v.uv; o.kind = v.pos.w;
  return o;
}
fragment float4 meadow_lamp_fs(MeadowLampOut in [[stage_in]], constant Cam& C [[buffer(1)]], constant Rig& R [[buffer(3)]],
                               constant MeadowS& S [[buffer(4)]], constant AtmosS& A [[buffer(10)]], texture2d<float> HZ [[texture(9)]]) {
  float3 V = normalize(C.camPos.xyz - in.wpos), L = C.sunDir.xyz, N = normalize(in.n);
  if (dot(N, V) < 0.0) N = -N;
  float glow = S.lamp.w;
  float3 sky = mix(R.ambBot.rgb + R.ambTop.rgb * 0.35, R.ambTop.rgb, N.y * 0.5 + 0.5);
  float3 col;
  if (in.kind < 0.5) {
    // bamboo: pale rings where the joints are, darker below them
    float joint = fract(in.uv.x * 3.4), ring = sstep(0.035, 0.0, abs(joint - 0.5));
    float3 alb = mix(float3(0.150, 0.135, 0.055), float3(0.210, 0.165, 0.080), vnoise(float2(in.uv.x * 2.0, in.uv.y * 9.0)));
    alb *= (0.80 + 0.35 * vnoise(float2(in.uv.x * 5.0, in.uv.y * 40.0))) * mix(1.0, 0.62, sstep(0.56, 0.50, joint) * sstep(0.36, 0.50, joint));
    alb = mix(alb, float3(0.30, 0.26, 0.16), ring * 0.7);
    float key = saturate(dot(N, R.keyDir.xyz) * 0.6 + 0.4);
    float nv = 1.0 - saturate(dot(N, V));
    col = alb * (C.sunCol.rgb * (saturate(dot(N, L)) + 0.5 * nv * nv * nv) + sky * 1.4 + R.keyCol.rgb * key * 0.35);
    float3 l = S.lamp.xyz - in.wpos;
    col += alb * meadow_lamp(in.wpos, S) * saturate(dot(N, normalize(l)) * 0.6 + 0.4) * 1.5;
  } else if (in.kind < 1.5) {
    col = float3(0.035, 0.030, 0.025) * (sky * 1.5 + C.sunCol.rgb * 0.3);
  } else if (in.kind < 2.5) {
    // a facet between the middle (uv 0,0), the point of an arm (1,0) and the notch beside it (0,1)
    float a = in.uv.x, b = in.uv.y, m = 1.0 - a - b;
    float r = length(in.lp.xy) / 0.36;
    float px = fwidth(b) + 1e-4;
    float gold = sstep(0.40, 0.40 - fwidth(a + b * 0.9) * 1.5, a + b * 0.90);        // a smaller star of golden paper laid over the red one
    float3 paper = mix(float3(0.66, 0.060, 0.040), float3(0.88, 0.50, 0.13), gold);
    float fibre = 0.86 + 0.20 * vnoise(in.lp.xy * 85.0) + 0.10 * vnoise(in.lp.xy * float2(260.0, 40.0));
    paper *= fibre;
    // the strips it is folded over, seen through it, and the glued edges
    float frame = max(sstep(0.030 + px, 0.012, b), sstep(0.050 + px, 0.018, m) * 0.7);
    // small holes punched along each arm let the bulb itself be seen
    float hole = 0.0;
    for (int i = 0; i < 3; i++) {
      float at = 0.47 + 0.135 * float(i), rad = 0.030 - 0.006 * float(i);
      hole = max(hole, sstep(rad + px, rad - px, length(float2(a - at, (b - (1.0 - at) * 0.34) * 0.75))));
    }
    float bulb = 0.16 + 1.7 * exp(-r * r * 7.0) + 0.55 * exp(-r * 2.2);
    float3 warm = float3(1.0, 0.66, 0.34);
    col = paper * (C.sunCol.rgb * (saturate(dot(N, L)) * 0.8 + 0.34 * saturate(-dot(N, L) + 0.3)) + sky * 1.35 + R.keyCol.rgb * 0.30 * saturate(dot(N, R.keyDir.xyz)));
    col += paper * (0.35 + 0.65 * paper) * warm * glow * bulb * 3.6 * mix(1.0, 0.45, frame) * (0.75 + 0.25 * saturate(N.z + 0.4));
    col *= 1.0 - 0.35 * frame;
    col = mix(col, warm * (glow * 4.5 + 0.02) + sky * 0.2, hole);
  } else {
    float3 paper = in.uv.z < 0.5 ? float3(0.62, 0.065, 0.045) : in.uv.z < 1.5 ? float3(0.82, 0.48, 0.13) : float3(0.74, 0.66, 0.50);
    float near = exp(-in.uv.w * 5.0);
    col = paper * (C.sunCol.rgb * (0.22 + 0.35 * saturate(dot(-V, L))) + sky * 1.4 + R.keyCol.rgb * 0.18);
    col += paper * float3(1.0, 0.6, 0.3) * glow * (0.16 + 1.5 * near);
    col *= 0.80 + 0.30 * abs(in.uv.y);
  }
  return float4(meadowFog(col, in.wpos, C, A, HZ), 1.0);
}
