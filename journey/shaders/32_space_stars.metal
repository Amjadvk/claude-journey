// The real stars in Deep Space (see Stars.swift): behind the planet, thinned out by its rings, its air or the nebula.
// StarU.more.z: 0 the ringed giant (30_space), 1 planetrise, 2 the nebula, 3 inside the rings (31_space_alt)
vertex StarOut space_star_vs(uint vid [[vertex_id]], const device StarP* S [[buffer(0)]], constant Cam& C [[buffer(1)]],
                             constant StarU& U [[buffer(2)]], texture2d<float> neb [[texture(0)]]) {
  float3 w = star_turn(S[vid].dir.xyz, U), ro = C.camPos.xyz;
  float see = star_past(w, U);
  int kind = int(U.more.z);
  if (kind == 1) {                              // low over the edge of the planet they sink into its air
    float b = dot(w, U.ball.xyz);
    if (b > 0.0) see *= sstep(0.02, 0.50, sqrt(max(dot(U.ball.xyz, U.ball.xyz) - b * b, 0.0)) - U.ball.w);
  } else if (kind == 2) {
    see *= neb.sample(linWrap, spx_lonlatUV(w), level(0)).a;
  } else {                                      // the rings let a little through
    float3 A = normalize(C.p1.xyz), P = C.p0.xyz;
    float R = C.p0.w, dn = dot(w, A), tr = abs(dn) > 1e-5 ? dot(P - ro, A) / dn : -1.0;
    float2 rr = (kind == 0 ? C.p2.yz : C.p2.xy) * R;
    if (tr > 0.0) { float r = length(ro + w * tr - P); if (r > rr.x && r < rr.y) see *= 0.12; }
    if (kind == 0 && C.p3.y >= 0.0) {
      float4 m = space_moon(C.p3.y, P, R);
      if (sphere(ro, w, m.xyz, m.w).x > 0.0) see = 0.0;
    }
  }
  return star_point(w, S[vid], see, C.camPos.w, C, U);
}
