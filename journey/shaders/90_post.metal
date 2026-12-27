// Post: bloom, blend between two places while travelling, filmic tone mapping, vignette, grain.
struct PostU { float4 a; float4 b; float4 c; float4 d; };

inline float3 pick(texture2d<float> A, texture2d<float> B, float2 uv, float m) {
  if (m <= 0.0) return A.sample(linClamp, uv).rgb;
  float3 b = B.sample(linClamp, uv).rgb;
  if (m >= 1.0) return b;
  return mix(A.sample(linClamp, uv).rgb, b, m);
}

// a.xy source texel size, a.z mix, a.w threshold (<0 = plain downsample)
inline float4 bloom_down(float2 uv, texture2d<float> A, texture2d<float> B, constant PostU& U) {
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
fragment float4 bloom_down_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                              constant PostU& U [[buffer(0)]]) { return bloom_down(ndcToUV(in.ndc), A, B, U); }

// a.xy step (direction * texel)
inline float4 blur(float2 uv, texture2d<float> S, constant PostU& U) {
  float2 st = U.a.xy;
  float3 c = S.sample(linClamp, uv).rgb * 0.2270;
  c += (S.sample(linClamp, uv + st * 1.3846).rgb + S.sample(linClamp, uv - st * 1.3846).rgb) * 0.3162;
  c += (S.sample(linClamp, uv + st * 3.2308).rgb + S.sample(linClamp, uv - st * 3.2308).rgb) * 0.0703;
  return float4(c, 1.0);
}
fragment float4 blur_fs(FSOut in [[stage_in]], texture2d<float> S [[texture(0)]], constant PostU& U [[buffer(0)]]) { return blur(ndcToUV(in.ndc), S, U); }

// The same two as steps of one compute pass. Here both directions of the blur are done at once, a block of the picture at a time in the chip's
// own small memory (each pixel fetched less than twice, instead of read ten times and written in between).
kernel void glow_down_cs(texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]], texture2d<float, access::write> to [[texture(2)]],
                         constant PostU& U [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
  to.write(bloom_down((float2(p) + 0.5) / float2(to.get_width(), to.get_height()), A, B, U), p);
}
// w: the share of the pixel itself and of its neighbours up to five away on each side (see Engine.soft)
constant int GLOW_BLOCK = 32, GLOW_WIDE = 42;
kernel void glow_blur_cs(texture2d<half> S [[texture(0)]], texture2d<half, access::write> to [[texture(2)]], constant float* w [[buffer(0)]],
                         threadgroup half4* near [[threadgroup(0)]], threadgroup half4* rows [[threadgroup(1)]],
                         uint2 block [[threadgroup_position_in_grid]], uint2 at [[thread_position_in_threadgroup]], uint2 many [[threads_per_threadgroup]],
                         uint2 p [[thread_position_in_grid]]) {
  int i = int(at.y * many.x + at.x), n = int(many.x * many.y);
  int2 first = int2(block) * GLOW_BLOCK - 5, last = int2(S.get_width(), S.get_height()) - 1;
  for (int k = i; k < GLOW_WIDE * GLOW_WIDE; k += n) near[k] = S.read(uint2(clamp(first + int2(k % GLOW_WIDE, k / GLOW_WIDE), int2(0), last)));
  threadgroup_barrier(mem_flags::mem_threadgroup);
  half h[6];
  for (int j = 0; j < 6; j++) h[j] = half(w[j]);
  for (int k = i; k < GLOW_BLOCK * GLOW_WIDE; k += n) {
    int c = (k / GLOW_BLOCK) * GLOW_WIDE + k % GLOW_BLOCK + 5;
    half3 sum = near[c].rgb * h[0];
    for (int j = 1; j < 6; j++) sum += (near[c - j].rgb + near[c + j].rgb) * h[j];
    rows[k] = half4(sum, 1.0h);
  }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  int c = (int(at.y) + 5) * GLOW_BLOCK + int(at.x);
  half3 sum = rows[c].rgb * h[0];
  for (int j = 1; j < 6; j++) sum += (rows[c - j * GLOW_BLOCK].rgb + rows[c + j * GLOW_BLOCK].rgb) * h[j];
  to.write(half4(sum, 1.0h), p);
}

// Brightness-coded colour, close to how the eye (and sRGB) spaces it, and cheap both ways: the finished picture is
// sharpened, stored and enlarged like this.
inline float3 eye_enc(float3 c) { return sqrt(max(c, 0.0)); }
inline float3 eye_dec(float3 c) { return c * c; }

// exposure, bloom already added: ACES filmic curve (Narkowicz fit)
inline float3 post_tone(float3 c, float exposure) {
  c *= exposure;
  return saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));
}

// The place's name, softly, in the bottom-left corner after arriving.
inline float3 post_caption(float3 c, float2 uv, texture2d<float> cap, float4 rect, float alpha) {
  if (alpha <= 0.0) return c;
  float2 cu = (uv - rect.xy) / rect.zw;
  if (any(cu < 0.0) || any(cu > 1.0)) return c;
  float4 t = cap.sample(linClamp, cu);
  return c * (1.0 - t.a * alpha) + t.rgb * float3(0.96, 0.93, 0.88) * alpha;
}
// Film grain and dither, at the screen's own pixels (changes every frame, too fine to notice as noise). One hash gives
// both halves of a triangular spread.
inline float3 post_grain(float3 c, float2 pos, float t, float k) {
  uint2 p = uint2(pos);
  uint f = uint(fmod(t * 60.0, 997.0));
  uint h = (p.x + f * 131u) * 0x8da6b343u ^ (p.y + f * 71u) * 0xd8163841u;
  h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 13; h *= 0x7feb352du; h ^= h >> 16;
  float n = float((h & 0xffffu) + (h >> 16)) * (1.0 / 65535.0) - 1.0;
  return c + n * (0.006 + 0.012 * sqrt(max(c, 0.0))) * k;
}

// Reading between the pixels without softening them (Catmull-Rom, five reads).
inline float3 post_between(texture2d<float> P, float2 uv) {
  float2 size = float2(P.get_width(), P.get_height());
  float2 p = uv * size, ce = floor(p - 0.5) + 0.5, f = p - ce;
  float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
  float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
  float2 w12 = w1 + w2, t0 = (ce - 1.0) / size, t3 = (ce + 2.0) / size, t12 = (ce + w2 / w12) / size;
  float ka = w12.x * w0.y, kb = w0.x * w12.y, kc = w12.x * w12.y, kd = w3.x * w12.y, ke = w12.x * w3.y;
  float3 c = P.sample(linClamp, float2(t12.x, t0.y)).rgb * ka + P.sample(linClamp, float2(t0.x, t12.y)).rgb * kb
           + P.sample(linClamp, t12).rgb * kc + P.sample(linClamp, float2(t3.x, t12.y)).rgb * kd
           + P.sample(linClamp, float2(t12.x, t3.y)).rgb * ke;
  return max(c / (ka + kb + kc + kd + ke), 0.0);
}

// The finished picture: bloom, the blend between two places while travelling, tone curve, vignette, sharpening.
// a.x mix, a.y exposure, a.z time, a.w bloom strength; b.x fade-to-black, b.y caption alpha, b.w grain;
// c = caption rectangle in UV (x, y, w, h); d.x sharpening, d.y how far it may overshoot (share of the local contrast),
// d.z 1 = drawn at the scene's size and enlarged afterwards (present_fs): stored brightness-coded, no grain or caption yet
// d.w how much the view bends where the water moves (composite_bend_fs)
// at: where on the screen; uv: where the picture is read; lit: light on the folds of moving water; crisp: read between pixels
inline float4 post_finish(float2 pos, float2 at, float2 uv, float lit, bool crisp, texture2d<float> A, texture2d<float> B,
                          texture2d<float> b1, texture2d<float> b2, texture2d<float> cap, constant PostU& U) {
  float3 bl = (b1.sample(linClamp, uv).rgb * 0.55 + b2.sample(linClamp, uv).rgb * 0.9) * U.a.w;
  float3 c = post_tone((crisp ? post_between(A, uv) : pick(A, B, uv, U.a.x)) + bl, U.a.y);
  if (U.d.x > 0.0) {
    // sharpen what the eye sees (after the tone curve, brightness-coded), so highlights and the sun don't ring
    float2 tx = 1.0 / float2(A.get_width(), A.get_height());
    float3 e0 = eye_enc(c);
    float3 n = eye_enc(post_tone(pick(A, B, uv + float2(0, -tx.y), U.a.x) + bl, U.a.y));
    float3 s = eye_enc(post_tone(pick(A, B, uv + float2(0, tx.y), U.a.x) + bl, U.a.y));
    float3 e = eye_enc(post_tone(pick(A, B, uv + float2(tx.x, 0), U.a.x) + bl, U.a.y));
    float3 w = eye_enc(post_tone(pick(A, B, uv + float2(-tx.x, 0), U.a.x) + bl, U.a.y));
    float3 mn = min(e0, min(min(n, s), min(e, w))), mx = max(e0, max(max(n, s), max(e, w)));
    float3 room = (mx - mn) * U.d.y;
    c = eye_dec(clamp(e0 + (e0 - (n + s + e + w) * 0.25) * U.d.x, max(mn - room, 0.0), min(mx + room, 1.0)));
  }
  // gentle cool lift in the shadows, soft vignette
  c += float3(0.004, 0.006, 0.011) * (1.0 - c);
  c *= lit;
  float2 q = at - 0.5;
  c *= 1.0 - dot(q, q) * 0.6;
  if (U.d.z > 0.0) return float4(eye_enc(c * U.b.x), 1.0);
  c = post_caption(c, at, cap, U.c, U.b.y);
  c = post_grain(c, pos, U.a.z, U.b.w);
  return float4(c * U.b.x, 1.0);
}
fragment float4 composite_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                             texture2d<float> b1 [[texture(2)]], texture2d<float> b2 [[texture(3)]],
                             texture2d<float> cap [[texture(4)]], constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  return post_finish(in.pos.xy, uv, uv, 1.0, false, A, B, b1, b2, cap, U);
}
// The same under water that is being stirred (Stir.lens): the folds in it bend the view and gather a little light.
fragment float4 composite_bend_fs(FSOut in [[stage_in]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]],
                                  texture2d<float> b1 [[texture(2)]], texture2d<float> b2 [[texture(3)]],
                                  texture2d<float> cap [[texture(4)]], constant PostU& U [[buffer(0)]],
                                  constant Desk& D [[buffer(13)]], texture2d<float> lens [[texture(15)]]) {
  float2 uv = ndcToUV(in.ndc);
  float3 l = lens.sample(stirZero, uv + D.screen.xy, level(0)).xyz * U.d.w;
  bool bent = any(abs(l.xy) * float2(A.get_width(), A.get_height()) > 0.02);
  return post_finish(in.pos.xy, uv, bent ? uv + l.xy : uv, 1.0 + l.z, bent && U.a.x <= 0.0 && U.d.x <= 0.0, A, B, b1, b2, cap, U);
}

// Enlarges the finished picture to the screen with a Catmull-Rom filter (sharper than bilinear; five reads, the
// corners left out), then adds the place's name and the grain at the screen's own pixels.
fragment float4 present_fs(FSOut in [[stage_in]], texture2d<float> P [[texture(0)]], texture2d<float> cap [[texture(1)]],
                           constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float2 size = float2(P.get_width(), P.get_height());
  float2 p = uv * size, ce = floor(p - 0.5) + 0.5, f = p - ce;
  float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
  float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
  float2 w12 = w1 + w2;
  float2 t0 = (ce - 1.0) / size, t3 = (ce + 2.0) / size, t12 = (ce + w2 / w12) / size;
  float ka = w12.x * w0.y, kb = w0.x * w12.y, kc = w12.x * w12.y, kd = w3.x * w12.y, ke = w12.x * w3.y;
  float3 c = P.sample(linClamp, float2(t12.x, t0.y)).rgb * ka + P.sample(linClamp, float2(t0.x, t12.y)).rgb * kb
           + P.sample(linClamp, t12).rgb * kc + P.sample(linClamp, float2(t3.x, t12.y)).rgb * kd
           + P.sample(linClamp, float2(t12.x, t3.y)).rgb * ke;
  c = eye_dec(saturate(c / (ka + kb + kc + kd + ke)));
  c = post_caption(c, uv, cap, U.c, U.b.y);
  c = post_grain(c, in.pos.xy, U.a.z, U.b.w);
  return float4(c, 1.0);
}

// The light that post_tone (at exposure 1) makes this colour of.
inline float3 post_untone(float3 y) {
  y = min(y, 0.999);
  float3 a = 2.51 - 2.43 * y, b = 0.03 - 0.59 * y;
  return (sqrt(max(b * b + 0.56 * a * y, 0.0)) - b) / (2.0 * a);
}
// The same for the main screen, when guests sit on its windows (G, colour times its share): they are laid over the light of the
// picture, not over its finished colours, so they look as if they had been drawn in the scene. b.x: how far the picture has faded.
fragment float4 present_over_fs(FSOut in [[stage_in]], texture2d<float> P [[texture(0)]], texture2d<float> cap [[texture(1)]],
                                texture2d<float> G [[texture(2)]], constant PostU& U [[buffer(0)]]) {
  float2 uv = ndcToUV(in.ndc);
  float3 c = eye_dec(saturate(post_between(P, uv)));
  float4 g = G.sample(linClamp, uv);
  if (any(g > 0.0005) && U.b.x > 0.01) {
    float2 q = uv - 0.5;
    float k = (1.0 - dot(q, q) * 0.6) * U.b.x;
    float3 lift = float3(0.004, 0.006, 0.011);
    float3 l = post_untone(max((c / k - lift) / (1.0 - lift), 0.0));
    l = l * (1.0 - g.a) + g.rgb * U.a.y;
    float3 t = post_tone(l, 1.0);
    c = (t + lift * (1.0 - t)) * k;
  }
  c = post_caption(c, uv, cap, U.c, U.b.y);
  c = post_grain(c, in.pos.xy, U.a.z, U.b.w);
  return float4(c, 1.0);
}

// Smoother edges against bright things (Apple GPUs; other Macs keep the plain average). Averaging a pixel's four
// samples as light lets one sunlit sample outweigh three dark ones, so a blade of grass against the sun comes out jagged
// and sparkles as it moves. Weighing each sample by how bright it will look on screen gives an even edge.
#if defined(__HAVE_IMAGEBLOCKS__) || defined(__METAL_MACOS__)
struct ResolveIB { half4 color [[color(0)]]; };
kernel void resolve_tile(imageblock<ResolveIB, imageblock_layout_implicit> ib, ushort2 at [[thread_position_in_threadgroup]]) {
  if (ib.get_num_colors(at) < 2) return;
  float3 acc = float3(0.0);
  float sum = 0.0;
  ushort n = ib.get_num_samples();
  for (ushort i = 0; i < n; i++) {
    float3 c = float3(ib.read(at, i, imageblock_data_rate::sample).color.rgb);
    float w = 1.0 / (1.0 + max(c.r, max(c.g, c.b)));
    acc += c * w;
    sum += w;
  }
  ResolveIB o;
  o.color = half4(half3(acc / sum), 1.0h);
  ib.write(o, at, ushort((1u << n) - 1u));     // every sample: the hardware's plain average then gives exactly this
}
#endif
