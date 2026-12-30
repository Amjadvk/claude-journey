// fcar_lib.c: the fast part of the old car's paint (fcar_bake.py): flat pictures of the mesh, and noise at millions of points. All of it our own.
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#define ROWS(n) dispatch_apply(((n) + 16383) / 16384, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t b_)
#define EACH(n) for (size_t i = b_ * 16384, e_ = i + 16384 < (size_t)(n) ? i + 16384 : (size_t)(n); i < e_; i++)
static inline uint32_t h3(int x, int y, int z, uint32_t s) { uint32_t h = (uint32_t)x * 73856093u ^ (uint32_t)y * 19349663u ^ (uint32_t)z * 83492791u ^ s * 2654435761u; h ^= h >> 15; h *= 2246822519u; h ^= h >> 13; h *= 3266489917u; return h ^ h >> 16; }
static inline float f01(uint32_t h) { return (float)(h >> 8) * (1.0f / 16777216.0f); }
static inline float vn(float x, float y, float z, uint32_t s) {      // smooth noise 0…1
  float fx = floorf(x), fy = floorf(y), fz = floorf(z); int ix = (int)fx, iy = (int)fy, iz = (int)fz; float u = x - fx, v = y - fy, w = z - fz;
  float r[8]; for (int k = 0; k < 8; k++) { // gradients: no visible grid
    uint32_t h = h3(ix + (k & 1), iy + (k >> 1 & 1), iz + (k >> 2), s); float a = u - (k & 1), b = v - (k >> 1 & 1), c = w - (k >> 2);
    float gx = f01(h * 16807u) * 2 - 1, gy = f01(h * 48271u) * 2 - 1, gz = f01(h * 69621u) * 2 - 1; r[k] = gx * a + gy * b + gz * c; }
  u = u * u * u * (u * (u * 6 - 15) + 10); v = v * v * v * (v * (v * 6 - 15) + 10); w = w * w * w * (w * (w * 6 - 15) + 10);
  float a = r[0] + (r[1] - r[0]) * u, b = r[2] + (r[3] - r[2]) * u, c = r[4] + (r[5] - r[4]) * u, d = r[6] + (r[7] - r[6]) * u;
  a += (b - a) * v; c += (d - c) * v; return a + (c - a) * w;
}
// P: n points of 4 floats; f: how many swells a metre in x, y, z
void fbm(const float* P, long n, const float* f, int oct, float gain, uint32_t seed, float* out) {
  ROWS(n) { EACH(n) { float a = 1, s = 0, t = 0, x = P[i * 4] * f[0], y = P[i * 4 + 1] * f[1], z = P[i * 4 + 2] * f[2];
    for (int o = 0; o < oct; o++) { s += a * vn(x, y, z, seed + o * 101); t += a * a; a *= gain; x = x * 2.03f + 7.1f; y = y * 2.03f + 3.7f; z = z * 2.03f + 1.9f; }
    out[i] = 0.5f + s / sqrtf(t) * 0.95f; } }); }      // (about 0.5 ± 0.18)
// cells: how far to the nearest and the next middle (in cells), and the nearest one's own number 0…1
void cells(const float* P, long n, const float* f, uint32_t seed, float* f1, float* f2, float* id) {
  ROWS(n) { EACH(n) { float x = P[i * 4] * f[0], y = P[i * 4 + 1] * f[1], z = P[i * 4 + 2] * f[2]; int ix = (int)floorf(x), iy = (int)floorf(y), iz = (int)floorf(z); float a = 9, b = 9; uint32_t who = 0;
    for (int c = -1; c <= 1; c++) for (int d = -1; d <= 1; d++) for (int e = -1; e <= 1; e++) { uint32_t h = h3(ix + e, iy + d, iz + c, seed);
      float X = ix + e + f01(h * 16807u) - x, Y = iy + d + f01(h * 48271u) - y, Z = iz + c + f01(h * 69621u) - z, q = X * X + Y * Y + Z * Z; if (q < a) { b = a; a = q; who = h; } else if (q < b) b = q; }
    f1[i] = sqrtf(a); f2[i] = sqrtf(b); id[i] = f01(who * 40503u); } }); }
// the mesh seen straight along -D: U, V, D are 4 floats each (dot with (p, 1)); the furthest along D wins. pos, nor: 4 floats a pixel (w: 1 seen; material + 16 * part)
void flat(const float* v, const uint32_t* idx, long tris, const float* U, const float* V, const float* D, int w, int h, float* pos, float* nor, float* zb, const float* extra, float* ex) {
  for (long i = 0; i < (long)w * h; i++) zb[i] = -1e9f;
  int bands = 8; dispatch_apply(bands, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t bd) { int y0 = h * (int)bd / bands, y1 = h * ((int)bd + 1) / bands;
    for (long t = 0; t < tris; t++) { float a[3], b[3], d[3]; const float* q[3];
      for (int k = 0; k < 3; k++) { q[k] = v + idx[t * 3 + k] * 8; const float* p = q[k]; a[k] = p[0] * U[0] + p[1] * U[1] + p[2] * U[2] + U[3]; b[k] = p[0] * V[0] + p[1] * V[1] + p[2] * V[2] + V[3]; d[k] = p[0] * D[0] + p[1] * D[1] + p[2] * D[2] + D[3]; }
      float x0 = fminf(a[0], fminf(a[1], a[2])), x1 = fmaxf(a[0], fmaxf(a[1], a[2])), q0 = fminf(b[0], fminf(b[1], b[2])), q1 = fmaxf(b[0], fmaxf(b[1], b[2]));
      if (q1 < y0 || q0 > y1 || x1 < 0 || x0 > w) continue; float ar = (a[1] - a[0]) * (b[2] - b[0]) - (a[2] - a[0]) * (b[1] - b[0]); if (fabsf(ar) < 1e-9f) continue;
      int i0 = (int)fmaxf(0, floorf(x0)), i1 = (int)fminf(w - 1, ceilf(x1)), j0 = (int)fmaxf(y0, floorf(q0)), j1 = (int)fminf(y1 - 1, ceilf(q1));
      for (int j = j0; j <= j1; j++) for (int i = i0; i <= i1; i++) { float px = i + 0.5f, py = j + 0.5f, w1 = ((px - a[0]) * (b[2] - b[0]) - (a[2] - a[0]) * (py - b[0])) / ar, w2 = ((a[1] - a[0]) * (py - b[0]) - (px - a[0]) * (b[1] - b[0])) / ar, w0 = 1 - w1 - w2;
        if (w0 < -1e-4f || w1 < -1e-4f || w2 < -1e-4f) continue; float z = d[0] * w0 + d[1] * w1 + d[2] * w2; long o = (long)j * w + i; if (z <= zb[o]) continue; zb[o] = z;
        for (int c = 0; c < 3; c++) { pos[o * 4 + c] = q[0][c] * w0 + q[1][c] * w1 + q[2][c] * w2; nor[o * 4 + c] = q[0][4 + c] * w0 + q[1][4 + c] * w1 + q[2][4 + c] * w2; }
        pos[o * 4 + 3] = 1; nor[o * 4 + 3] = q[0][3] + 16 * q[0][7]; if (ex) for (int c = 0; c < 2; c++) ex[o * 2 + c] = extra[idx[t * 3] * 2 + c] * w0 + extra[idx[t * 3 + 1] * 2 + c] * w1 + extra[idx[t * 3 + 2] * 2 + c] * w2; } } }); }
