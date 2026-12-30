# pack.py: puts the three baked strips of blender/out into the files the app loads (journey/Art):
#   field_jungle.jpg   the light that comes back from every spot (square roots of it, the leaves' colour carried on past their edges)
#   field_cover.jpg    where something stands (grey, same size)
#   field_shape.jpg    at half the size, three grey pictures one under the other: the way it faces (to our right, then up), how far off it is
# The middle strip lies on top; under it the left one, then the right one.
import numpy as np, os
from PIL import Image
W = os.getcwd(); out = f'{W}/journey/Art'
S = {n: np.load(f'{W}/blender/out/{n}.npz') for n in ('middle', 'left', 'right')}; at = {'middle': (0, 0), 'left': (0, 720), 'right': (2304, 720)}; w, h = 4608, 1216
span = {'middle': (-0.72, 0.72), 'left': (-1.76, -0.72), 'right': (0.72, 1.76)}
col, cover, shape = np.zeros((h, w, 3), np.float32), np.zeros((h, w), np.float32), np.zeros((h, w, 3), np.float32)
def box(x, s):
    c = np.cumsum(np.pad(x.astype(np.float64), ((s + 1, s), (0, 0)), 'edge'), 0); return ((c[2 * s + 1:] - c[:-2 * s - 1]) / (2 * s + 1)).astype(np.float32)
def spread(v, a, steps=(1, 2, 4, 8, 16, 32)):
    """what lies beyond the edge of the leaves takes their colour"""
    v, k = v * a[:, :, None], a.copy(); best, have = v / np.maximum(k, 1e-4)[:, :, None], np.clip(k * 4, 0, 1)
    for s in steps:
        blur = lambda x: box(box(x, s).T, s).T
        kb = blur(k); vb = np.stack([blur(v[:, :, i]) for i in range(v.shape[2])], 2) / np.maximum(kb, 1e-5)[:, :, None]; m = np.clip(kb * 40, 0, 1) * (1 - have); best = best * have[:, :, None] + vb * (1 - have)[:, :, None] * (kb > 1e-4)[:, :, None]; have = np.maximum(have, np.minimum(have + m, 1))
    return best
for n, d in S.items():
    c = d['colour'].astype(np.float32); a = np.clip(c[:, :, 3], 0, 1); hh, ww = a.shape; x, y = at[n]
    # (single leaves that float free of their crown look like confetti: only what hangs together stays)
    k = np.clip((box(box(a, 5).T, 5).T - 0.14) / 0.22, 0, 1); keep = k * k * (3 - 2 * k)
    rgb = c[:, :, :3] / np.maximum(a, 1e-3)[:, :, None]; b = np.linspace(*span[n], ww)[None, :]; N = d['normal'].astype(np.float32)
    side = N[:, :, 0] * np.cos(b) - N[:, :, 1] * np.sin(b); toward = -(N[:, :, 0] * np.sin(b) + N[:, :, 1] * np.cos(b)); flip = np.where(toward < 0, -1, 1); far = np.where(a > 0.02, np.clip(d['far'], 30, 400), 400)
    q = spread(np.stack([side * flip * 0.5 + 0.5, N[:, :, 2] * flip * 0.5 + 0.5, np.log2(far / 30) / np.log2(400 / 30)], 2), np.where((a > 0.3) & (d['far'] < 1e4), a, 0))          # (a spot only half covered may have no distance: it takes its neighbours')
    col[y:y + hh, x:x + ww], cover[y:y + hh, x:x + ww], shape[y:y + hh, x:x + ww] = spread(rgb, a), a * keep, q
def save(name, a, quality):                                                       # (JPEG: it is read four times as fast as HEIC, and the place must open quickly)
    p = f'{out}/{name}.jpg'; Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)).save(p, quality=quality, subsampling=0, optimize=True); print(name, os.path.getsize(p) // 1024, 'KB')
save('field_jungle', np.sqrt(np.clip(col, 0, 1)), 90); save('field_cover', cover, 90)
small = shape.reshape(h // 2, 2, w // 2, 2, 3).mean((1, 3)); save('field_shape', np.concatenate([small[:, :, k] for k in range(3)], 0), 84)
