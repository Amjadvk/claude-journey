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

// a.x mix, a.y exposure, a.z time, a.w bloom strength; b.x fade-to-black, b.y caption alpha, b.z sharpen, b.w grain;
// c = caption rectangle in UV (x, y, w, h)
fragment float4 composite_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                             texture2d<float> b1 [[texture(2)]], texture2d<float> b2 [[texture(3)]],
                             texture2d<float> cap [[texture(4)]], constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float3 c = pick(A, B, uv, U.a.x);
  if (U.b.z > 0.0) {
    // drawn below full resolution (dynamic resolution): a light contrast-adaptive sharpen of the upscale,
    // held inside the neighbours' range so bright edges don't ring
    float2 tx = 1.0 / float2(A.get_width(), A.get_height());
    float3 n = pick(A, B, uv + float2(0, -tx.y), U.a.x), s = pick(A, B, uv + float2(0, tx.y), U.a.x);
    float3 e = pick(A, B, uv + float2(tx.x, 0), U.a.x), w = pick(A, B, uv + float2(-tx.x, 0), U.a.x);
    float3 mn = min(c, min(min(n, s), min(e, w))), mx = max(c, max(max(n, s), max(e, w)));
    c = clamp(c + (c - (n + s + e + w) * 0.25) * U.b.z * 2.0, mn, mx);
  }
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
  c += n * (0.006 + 0.012 * sqrt(c)) * U.b.w;
  c *= U.b.x;
  return float4(c, 1.0);
}

// ---- temporal anti-aliasing
// Each frame is drawn shifted by a different sub-pixel offset (a.xy, in scene pixels, x right / y down) and
// blended into the history (texture 1), so detail finer than a pixel averages out over ~10 frames instead of
// crawling from pixel to pixel. The camera of a place that uses it holds still, so the history is read at the
// same spot; anything that moves is kept sharp by clipping the history to the range of the new frame's 3×3
// neighbourhood (in YCoCg, around its mean ± its spread). Blending happens on a gently compressed copy of the
// colour (c / (1 + max c)), so one bright speck can't flicker the whole pixel.
// a.z share of the new frame (1 = no history yet), a.w sharpness of the resampling filter; b.x clip box size,
// b.yz the motion that starts and completes the bigger share of the new frame, b.w that share
inline float3 taa_in(float3 c) { c = clamp(c, 0.0, 60000.0); return c / (1.0 + max(c.r, max(c.g, c.b))); }
inline float3 taa_out(float3 c) { return c / max(1.0 - max(c.r, max(c.g, c.b)), 1.0 / 60000.0); }
inline float3 to_ycocg(float3 c) { return float3(dot(c, float3(0.25, 0.5, 0.25)), dot(c, float3(0.5, 0.0, -0.5)), dot(c, float3(-0.25, 0.5, -0.25))); }
inline float3 from_ycocg(float3 c) { return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z); }

fragment float4 taa_fs(FSOut in [[stage_in]], texture2d<float> C [[texture(0)]], texture2d<float> H [[texture(1)]],
                       constant PostU& U [[buffer(0)]]) {
  int2 p = int2(in.pos.xy);
  int2 hi = int2(C.get_width(), C.get_height()) - 1;
  float3 m1 = 0.0, m2 = 0.0, sum = 0.0;
  float wsum = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      float3 c = to_ycocg(taa_in(C.read(uint2(clamp(p + int2(x, y), int2(0), hi))).rgb));
      m1 += c; m2 += c * c;
      // the new frame, resampled at the pixel's centre: each neighbour holds the picture at (its centre - jitter)
      float2 d = float2(x, y) - U.a.xy;
      float w = exp(-U.a.w * dot(d, d));
      sum += c * w; wsum += w;
    }
  }
  float3 cur = sum / wsum;
  if (U.a.z >= 1.0) return float4(taa_out(from_ycocg(cur)), 1.0);
  float3 mu = m1 / 9.0;
  float3 sd = sqrt(max(m2 / 9.0 - mu * mu, 0.0));
  float2 uv = in.pos.xy / float2(C.get_width(), C.get_height());
  float3 h = to_ycocg(taa_in(H.sample(linClamp, uv).rgb));
  if (any(isnan(h))) h = cur;
  // real motion against crawl: crawling detail flickers inside a steady neighbourhood, but where something
  // moves (near grass swaying) the neighbourhood's average itself changes. There the history only smears,
  // so the new frame gets a bigger share.
  float2 hs = 0.75 / float2(H.get_width(), H.get_height());
  float hm = 0.0;
  for (int i = 0; i < 4; i++) {
    float2 o = float2((i & 1) ? hs.x : -hs.x, (i & 2) ? hs.y : -hs.y);
    hm += to_ycocg(taa_in(H.sample(linClamp, uv + o).rgb)).x;
  }
  float moved = abs(hm * 0.25 - m1.x / 9.0) / (sqrt(max(m2.x / 9.0 - (m1.x / 9.0) * (m1.x / 9.0), 0.0)) + 0.004);
  float a = mix(U.a.z, max(U.a.z, U.b.w), smoothstep(U.b.y, U.b.z, moved));
  if (any(isnan(a))) a = U.a.z;
  // clip the history toward the neighbourhood's mean, into its box of mean ± b.x × spread
  float3 e = sd * U.b.x + 1e-4;
  float3 v = h - mu;
  float k = max(abs(v.x) / e.x, max(abs(v.y) / e.y, abs(v.z) / e.z));
  if (k > 1.0) h = mu + v / k;
  float3 r = mix(h, cur, a);
  return float4(taa_out(from_ycocg(r)), 1.0);
}
