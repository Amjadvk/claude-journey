// Post: bloom, blend between two places while travelling, filmic tone mapping, vignette, grain.
struct PostU { float4 a; float4 b; float4 c; };

inline float3 pick(texture2d<float> A, texture2d<float> B, float2 uv, float m) {
  if (m <= 0.0) return A.sample(linClamp, uv).rgb;
  float3 b = B.sample(linClamp, uv).rgb;
  if (m >= 1.0) return b;
  return mix(A.sample(linClamp, uv).rgb, b, m);
}

// a.xy source texel size, a.z mix, a.w threshold (<0 = plain downsample)
fragment float4 bloom_down_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                              constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 ts = U.a.xy;
  float3 c = pick(A, B, uv + ts * float2(-1, -1), U.a.z) + pick(A, B, uv + ts * float2(1, -1), U.a.z)
           + pick(A, B, uv + ts * float2(-1, 1), U.a.z) + pick(A, B, uv + ts * float2(1, 1), U.a.z);
  c *= 0.25;
  if (U.a.w >= 0.0) {
    float l = max(c.r, max(c.g, c.b));
    c *= sstep(U.a.w, U.a.w * 2.5 + 0.4, l);
    c = min(c, float3(50.0));
  }
  return float4(c, 1.0);
}

// a.xy step (direction * texel)
fragment float4 blur_fs(FSOut in [[stage_in]], texture2d<float> S [[texture(0)]], constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 st = U.a.xy;
  float3 c = S.sample(linClamp, uv).rgb * 0.2270;
  c += (S.sample(linClamp, uv + st * 1.3846).rgb + S.sample(linClamp, uv - st * 1.3846).rgb) * 0.3162;
  c += (S.sample(linClamp, uv + st * 3.2308).rgb + S.sample(linClamp, uv - st * 3.2308).rgb) * 0.0703;
  return float4(c, 1.0);
}

// a.x mix, a.y exposure, a.z time, a.w bloom strength; b.x fade-to-black, b.y caption alpha;
// c = caption rectangle in UV (x, y, w, h)
fragment float4 composite_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                             texture2d<float> b1 [[texture(2)]], texture2d<float> b2 [[texture(3)]],
                             texture2d<float> cap [[texture(4)]], constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float3 c = pick(A, B, uv, U.a.x);
  float3 bl = b1.sample(linClamp, uv).rgb * 0.55 + b2.sample(linClamp, uv).rgb * 0.9;
  c += bl * U.a.w;
  c *= U.a.y;
  // ACES filmic curve (Narkowicz fit)
  c = saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));
  // gentle cool lift in the shadows, soft vignette
  c += float3(0.004, 0.006, 0.011) * (1.0 - c);
  float2 q = uv - 0.5;
  c *= 1.0 - dot(q, q) * 0.6;
  // the place name, softly, in the bottom-left corner after arriving
  if (U.b.y > 0.0) {
    float2 cu = (uv - U.c.xy) / U.c.zw;
    if (all(cu >= 0.0) && all(cu <= 1.0)) {
      float4 t = cap.sample(linClamp, cu);
      c = c * (1.0 - t.a * U.b.y) + t.rgb * float3(0.96, 0.93, 0.88) * U.b.y;
    }
  }
  // film grain + dither (changes every frame, too fine to notice as noise)
  int2 px = int2(in.pos.xy);
  int f = int(fmod(U.a.z * 60.0, 997.0));
  float n = hash2i(px + int2(f * 131, f * 71)) + hash2i(px + int2(913, 71 + f)) - 1.0;
  c += n * (0.006 + 0.012 * sqrt(c));
  c *= U.b.x;
  return float4(c, 1.0);
}
