// Studio backdrop for the app icon: a flat colour (undoing the post pass's vignette so it stays flat),
// a faint lift toward the top, and a soft contact shadow on the floor under the mascot.
// p0 = (colour before tone mapping, floor height)
fragment float4 studio_bg_fs(FSOut in [[stage_in]], constant Cam& C [[buffer(1)]]) {
  float3 d = viewRay(in.ndc, C);
  float3 col = C.p0.rgb;
  float2 uv = ndcToUV(in.ndc);
  float2 q = uv - 0.5;
  col /= 1.0 - dot(q, q) * 0.6;
  col *= 1.0 + 0.10 * (0.5 - uv.y);
  if (d.y < 0.0) {
    float s = (C.p0.w - C.camPos.y) / d.y;
    float3 p = C.camPos.xyz + d * s;
    float r = length((p.xz - float2(0.10, -0.16)) / float2(0.62, 0.34));   // cast back and to the right, away from the key light
    col *= 1.0 - 0.30 * exp(-r * r * 2.0) - 0.30 * exp(-r * r * 7.0);
    // a darker touch right under each foot
    for (int i = 0; i < 4; i++) {
      float2 f = float2(-0.37 + 0.2467 * float(i), 0.0);
      float2 dq = (p.xz - f - float2(0.02, -0.02)) / float2(0.11, 0.09);
      col *= 1.0 - 0.45 * exp(-dot(dq, dq));
    }
  }
  return float4(col, 1.0);
}
