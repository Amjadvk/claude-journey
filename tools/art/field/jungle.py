# The edge of the jungle round the Forgotten Field, baked as one long picture seen from the field's eye.
#   tools/blender.sh $W $W/blender/jungle.py [size 0.25…1] [samples]
# In: blender/plants/*.bin (our own plants, grown by blender/FieldGrow.swift). Out: blender/out/<strip>.npz for blender/pack.py.
# Everything is laid out round the eye: x to the right, y straight ahead, z up, the ground at 0, in metres. The light is an even grey sky, so the picture holds
# "how much of the sky's light comes back from here"; the hours, the mist and the sun are added when it is drawn.
import bpy, sys, os, math, time, numpy as np
from mathutils import Matrix
W = os.getcwd(); arg = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
size = float(arg[0]) if arg else 0.25; samples = int(arg[1]) if len(arg) > 1 else 64
r = np.random.default_rng(411); EYE = 1.93; began = time.time()
for o in list(bpy.data.objects): bpy.data.objects.remove(o)
scene = bpy.context.scene

# ---------------------------------------------------------------- what the leaves are made of: wet, letting some light through
def material(name, leaf):
    m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); N, L = t.nodes.new, t.links.new
    col = N('ShaderNodeAttribute'); col.attribute_name = 'Col'; own = N('ShaderNodeObjectInfo')
    tint = N('ShaderNodeValToRGB'); e = tint.color_ramp.elements                 # no two plants of the same green
    e[0].color = (1.00, 1.36, 1.36, 1); e[1].color = (2.10, 2.05, 1.35, 1); x = e.new(0.5); x.color = (1.40, 1.64, 1.38, 1)
    mul = N('ShaderNodeMix'); mul.data_type = 'RGBA'; mul.blend_type = 'MULTIPLY'; mul.inputs[0].default_value = 1
    L(own.outputs['Random'], tint.inputs[0]); L(col.outputs['Color'], mul.inputs[6]); L(tint.outputs[0], mul.inputs[7]); c = mul.outputs[2] if leaf else col.outputs['Color']
    d = N('ShaderNodeBsdfDiffuse'); L(c, d.inputs[0]); out = N('ShaderNodeOutputMaterial'); s = d
    if leaf:
        tr = N('ShaderNodeBsdfTranslucent'); warm = N('ShaderNodeMix'); warm.data_type = 'RGBA'; warm.blend_type = 'MULTIPLY'; warm.inputs[0].default_value = 1; warm.inputs[7].default_value = (1.35, 1.30, 0.55, 1)
        L(c, warm.inputs[6]); L(warm.outputs[2], tr.inputs[0]); mix = N('ShaderNodeMixShader'); mix.inputs[0].default_value = 0.36; L(d.outputs[0], mix.inputs[1]); L(tr.outputs[0], mix.inputs[2]); s = mix
    g = N('ShaderNodeBsdfGlossy'); g.inputs['Roughness'].default_value = 0.50; m2 = N('ShaderNodeMixShader')
    lw = N('ShaderNodeLayerWeight'); lw.inputs[0].default_value = 0.5; po = N('ShaderNodeMath'); po.operation = 'POWER'; po.inputs[1].default_value = 4; f = N('ShaderNodeMath'); f.operation = 'MULTIPLY_ADD'; f.inputs[1].default_value = 0.30; f.inputs[2].default_value = 0.025
    L(lw.outputs['Facing'], po.inputs[0]); L(po.outputs[0], f.inputs[0])          # (the same from both sides of a leaf)
    L(f.outputs[0], m2.inputs[0]); L(s.outputs[0], m2.inputs[1]); L(g.outputs[0], m2.inputs[2]); L(m2.outputs[0], out.inputs[0]); return m
leafy, solid = material('leaf', True), material('solid', False)

plants, tall, wide = [], [], []
for k in range(24):
    b = open(f'{W}/blender/plants/{k}.bin', 'rb').read(); nv, ni = np.frombuffer(b, np.uint32, 2); f = np.frombuffer(b, np.float32, nv * 6, 8); i = np.frombuffer(b, np.uint32, ni, 8 + nv * 24)
    p, c = f[:nv * 3].reshape(-1, 3), f[nv * 3:].reshape(-1, 3); q = np.stack([p[:, 0], -p[:, 2], p[:, 1]], 1).astype(np.float32)
    me = bpy.data.meshes.new(f'plant{k}'); me.vertices.add(nv); me.vertices.foreach_set('co', q.ravel()); me.loops.add(ni); me.loops.foreach_set('vertex_index', i.astype(np.int32))
    me.polygons.add(ni // 3); me.polygons.foreach_set('loop_start', np.arange(0, ni, 3, dtype=np.int32)); me.update(calc_edges=True)
    bark = (c[:, 1] < c[:, 0] * 1.02)[:, None]; c = np.where(bark, c * np.array([0.62, 0.52, 0.62], np.float32), c)          # (the leaves' tint, taken back out)
    a = me.attributes.new('Col', 'FLOAT_COLOR', 'POINT'); a.data.foreach_set('color', np.concatenate([c, np.ones((nv, 1), np.float32)], 1).astype(np.float32).ravel()); me.materials.append(solid if k == 22 else leafy)
    plants.append(me); tall.append(float(q[:, 2].max())); wide.append(float(np.abs(q[:, :2]).max()))
# tall grass, made here: a tuft of arching blades
for k in range(3):
    v, f, c = [], [], []
    for _ in range(70):
        a, d, h, out, w = r.uniform(0, 6.283), 0.26 * r.random() ** 0.7, r.uniform(0.8, 1.75), r.uniform(0.10, 0.85), r.uniform(0.007, 0.013); b, x = a + r.normal(0, 0.5), len(v); g = np.array([0.050, 0.092, 0.024]) * r.uniform(0.7, 1.5)
        for j in range(6):
            q = j / 5; m = np.array([math.cos(a) * d + math.cos(b) * out * h * q ** 2.2, math.sin(a) * d + math.sin(b) * out * h * q ** 2.2, h * (q - 0.32 * out * q ** 3)]); e = np.array([-math.sin(b), math.cos(b), 0]) * w * (1 - q ** 3)
            v += [m - e, m + e]; c += [g * (0.7 + 0.5 * q)] * 2
        f += [(x + 2 * j, x + 2 * j + 1, x + 2 * j + 3, x + 2 * j + 2) for j in range(5)]
    me = bpy.data.meshes.new(f'tuft{k}'); me.from_pydata([tuple(q) for q in v], [], f); me.update(); a = me.attributes.new('Col', 'FLOAT_COLOR', 'POINT'); a.data.foreach_set('color', np.concatenate([np.array(c, np.float32), np.ones((len(v), 1), np.float32)], 1).ravel()); me.materials.append(leafy)
    plants.append(me); tall.append(1.7); wide.append(0.9)
count = 0
def put(k, x, y, s, turn=None, flat=1.0, sink=0.0, up=1.0):
    global count; count += 1
    o = bpy.data.objects.new('p', plants[k]); a = r.uniform(0, 2 * math.pi) if turn is None else turn
    o.matrix_world = Matrix.Translation((x, y, -sink)) @ Matrix.Rotation(a, 4, 'Z') @ Matrix.Rotation(r.uniform(-0.05, 0.05), 4, 'X') @ Matrix.Diagonal((s * flat, s * flat, s * up, 1)); scene.collection.objects.link(o)
def noise(x, y, seed=0):
    def h(i, j): return ((math.sin(i * 127.1 + j * 311.7 + seed * 74.7) * 43758.5453) % 1 + 1) % 1
    i, j = math.floor(x), math.floor(y); u, v = x - i, y - j; u, v = u * u * (3 - 2 * u), v * v * (3 - 2 * v)
    return (h(i, j) * (1 - u) + h(i + 1, j) * u) * (1 - v) + (h(i, j + 1) * (1 - u) + h(i + 1, j + 1) * u) * v

# ---------------------------------------------------------------- the two edges: `u` runs along an edge, `w` goes into the wood
LEFT, ALONG = np.array([-0.9495, 0.3138]) * 35.34, np.array([0.3138, 0.9495])
def left(u, w): return LEFT * (1 + w / 35.34) + ALONG * u
def edge(b):
    k = np.clip((b - 0.30) / 1.05, 0, 1); return 124 - 50 * k * k * (3 - 2 * k)
def right(b, w): d = edge(b) + w; return np.array([math.sin(b), math.cos(b)]) * d
def top(b):
    """How high over the horizon the wood may reach (radians): two thirds of the sky on the left, lower toward the open middle."""
    return float(np.interp(b, [-1.76, -1.15, -0.62, -0.30, -0.05, 0.25, 0.36, 0.55, 0.85, 1.2, 1.76], [0.20, 0.21, 0.112, 0.100, 0.078, 0.062, 0.078, 0.090, 0.11, 0.15, 0.17]))
def limit(p): return EYE + top(math.atan2(p[0], p[1])) * math.hypot(*p)
def grow(k, p, share, sink=0.1):
    s = min(share * limit(p), tall[k] * 1.7) / tall[k]
    if k < 6: put(k, p[0], p[1], s * 0.80, sink=sink, up=1.25)                    # (a palm: a long trunk, a crown not too big)
    else: put(k, p[0], p[1], s, sink=sink, flat=r.uniform(0.85, 1.25))
def facing(p): return math.atan2(-p[0], p[1])                                    # (a curtain of climbers turns its face to us)

def wood(at, long, dense, face, climbers):
    """at(t, w): a spot t metres along the edge and w behind it"""
    n = lambda per: int(long / per * dense)
    for _ in range(n(0.62)):                                                      # deep inside: trees behind trees, only their heads seen, in the haze
        p = at(r.uniform(0, long), 17 + 45 * r.random()); grow(int(r.choice([6, 7, 8, 9], p=[0.26, 0.26, 0.26, 0.22])), p, r.uniform(0.70, 1.06))
    t = 0.0
    while t < long:                                                               # the trees at the edge, each to be seen as a tree, no two of a height, here and there a gap
        t += r.uniform(2.2, 7.5) / dense; p = at(t, r.uniform(5.5, 13)); grow(int(r.choice([6, 7, 8, 9], p=[0.26, 0.28, 0.24, 0.22])), p, r.choice([0.62, 0.78, 0.92, 1.05]) * r.uniform(0.92, 1.05))
    for _ in range(n(4.4)):                                                       # coconut palms, their heads over the others, some with their whole trunk to be seen
        p = at(r.uniform(0, long), r.choice([1.6, 4.0, 12, 24]) * r.uniform(0.8, 1.2)); grow(int(r.integers(0, 6)), p, r.uniform(0.82, 1.06))
    for _ in range(n(9)): p = at(r.uniform(0, long), r.uniform(2.5, 9)); grow(10, p, r.uniform(0.55, 0.85))
    for _ in range(n(1.7)):                                                       # young trees at the light
        p = at(r.uniform(0, long), r.uniform(3.0, 8)); grow(int(r.choice([6, 8, 7])), p, r.uniform(0.36, 0.62))
    for _ in range(n(0.30)):                                                      # shrubs, each of several
        t, w = r.uniform(0, long), r.uniform(0.9, 6.5); p = at(t, w); h = 0.62 + 0.75 * noise(t * 0.16, w * 0.3, 2)
        put(int(r.integers(14, 18)), p[0], p[1], h * r.uniform(0.75, 1.25), flat=r.uniform(0.8, 1.2))
    for _ in range(n(0.40)): p = at(r.uniform(0, long), r.uniform(8, 15)); put(int(r.integers(14, 17)), p[0], p[1], r.uniform(1.0, 1.9))          # and behind them more, so that one never looks through
    for t in np.arange(0, long, 1.0 / dense):                                     # bananas stand in families, and here and there are none
        if noise(t * 0.115, 0.5, 5) > 0.52:
            for _ in range(int(r.integers(1, 3))): p = at(t + r.uniform(-1, 1), r.uniform(0.7, 4.2)); put(int(r.choice([11, 12, 13], p=[0.36, 0.34, 0.30])), p[0], p[1], r.uniform(0.85, 1.45))
    for _ in range(n(4.2) if climbers else 0):                                    # climbers, only where they are too far off to look like scales
        p = at(r.uniform(10, long - 34), r.uniform(3.0, 6.5)); put(int(r.choice([20, 21])), p[0], p[1], r.uniform(0.7, 1.35), turn=face(p) + r.uniform(-0.5, 0.5))
    for _ in range(n(2.2)): p = at(r.uniform(0, long), r.uniform(0.4, 3.5)); put(23, p[0], p[1], r.uniform(0.7, 1.15))
    for t in np.arange(0, long, 0.8 / dense):                                     # in places it has stepped out into the rice: shrubs, ferns, tall grass
        if noise(t * 0.17, 3.5, 9) > 0.50:
            for _ in range(int(r.integers(1, 4))):
                far = 5.5 * r.random() ** 1.6; p = at(t + r.uniform(-0.8, 0.8), 0.6 - far); k = int(r.choice([14, 15, 16, 17, 23], p=[0.20, 0.22, 0.17, 0.17, 0.24]))
                put(k, p[0], p[1], (r.uniform(0.45, 0.95) if k < 18 else r.uniform(0.7, 1.05)) * (1 - 0.08 * far), flat=r.uniform(0.9, 1.3))
        for _ in range(int(3 * noise(t * 0.31, 1.5, 12))): p = at(t + r.uniform(-0.6, 0.6), 0.8 - 6.0 * r.random() ** 1.3); put(24 + int(r.integers(0, 3)), p[0], p[1], r.uniform(0.6, 1.15))
    for _ in range(n(0.42)):                                                      # and down to the rice: ferns, elephant's ears, low growth
        p = at(r.uniform(0, long), r.uniform(-0.5, 1.6)); k = int(r.choice([14, 15, 16, 17, 19], p=[0.22, 0.24, 0.18, 0.16, 0.20])); put(k, p[0], p[1], r.uniform(0.28, 0.62) if k < 18 else r.uniform(0.7, 1.1))
wood(lambda t, w: left(t - 32, w), 131, 1.0, facing, False)
arc = 96 * 1.50
wood(lambda t, w: right(0.262 + 1.50 * t / arc, w), arc, 0.85, facing, True)

# ---------------------------------------------------------------- through the gap: an old house among bananas, copses of other fields, paler and paler
def polar(b, d): return np.array([math.sin(b), math.cos(b)]) * d
def copse(b, d, across, trees, high):
    for _ in range(trees):
        p = polar(b + r.normal(0, across) / d, d + r.uniform(-5, 7)); k = int(r.choice([6, 7, 8, 9, 0, 2, 4], p=[0.24, 0.16, 0.24, 0.12, 0.08, 0.08, 0.08])); h = high * r.uniform(0.45, 1.0) * (1.15 if k < 6 else 1); put(k, p[0], p[1], h / tall[k])
    for _ in range(trees * 4): p = polar(b + r.normal(0, across * 1.15) / d, d + r.uniform(-7, 0)); put(int(r.integers(14, 18)), p[0], p[1], r.uniform(0.6, 1.3) * high / 8)
p = polar(0.046, 157); put(22, p[0], p[1], 1.10, turn=-0.046 + 0.22)
p = polar(0.470, edge(0.470) + 0.8); put(22, p[0], p[1], 1.0, turn=-0.470 - 0.30)
for b, w, k, s in [(0.440, -2.0, 11, 1.0), (0.452, -2.6, 15, .7), (0.499, -2.2, 12, 1.05), (0.478, -3.0, 18, 1.2)]: p = polar(b, edge(b) + w); put(k, p[0], p[1], s)
for b, d, k, s in [(0.028, 161, 6, .80), (0.066, 161, 8, .62), (0.080, 156, 12, 1.1), (0.074, 154, 11, 1.0), (0.020, 154, 12, 1.05), (0.090, 158, 7, .72), (0.031, 149, 15, .75), (0.062, 150, 14, .9), (0.004, 163, 2, .95), (0.052, 168, 4, 1.05), (0.012, 159, 8, .5), (0.101, 160, 16, 1.0)]:
    p = polar(b, d); put(k, p[0], p[1], s)
copse(0.010, 172, 7, 12, 8.0); copse(0.105, 196, 6, 7, 7.0); copse(0.155, 224, 13, 16, 9.0); copse(0.235, 205, 9, 14, 9.5); copse(0.06, 238, 16, 22, 12); copse(0.17, 262, 22, 26, 13); copse(-0.02, 214, 8, 14, 11)
for b in np.arange(-0.16, 0.34, 0.017): copse(b, r.uniform(285, 380), 6, 8, r.uniform(11, 20))
for b, d, s in [(0.137, 92, .95), (0.139, 92.8, .8), (0.176, 112, .55), (0.123, 118, .4)]: p = polar(b, d); put(15, p[0], p[1], s); put(17, p[0] + 0.5, p[1], s * 0.7)

# ---------------------------------------------------------------- the ground: dark under the trees; the rice only gives its light back
def sheet(points, z, col, seen):
    me = bpy.data.meshes.new('ground'); n = len(points) // 2; me.from_pydata([(p[0], p[1], z) for p in points], [], [(2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2) for i in range(n - 1)]); me.update()
    a = me.attributes.new('Col', 'FLOAT_COLOR', 'POINT'); a.data.foreach_set('color', np.tile(np.array([*col, 1], np.float32), len(points))); me.materials.append(solid); o = bpy.data.objects.new('ground', me); scene.collection.objects.link(o); o.visible_camera = seen
sheet([q for u in range(-60, 104, 4) for q in (left(u, 1.0), left(u, 70))], 0.02, (0.030, 0.030, 0.016), True)
sheet([q for b in np.arange(0.262, 1.80, 0.04) for q in (right(b, 1.0), right(b, 70))], 0.02, (0.030, 0.030, 0.016), True)
sheet([(-400, -400), (-400, 400), (400, -400), (400, 400)], 0.0, (0.050, 0.085, 0.024), False)

def rice(rows):
    # (what stands in the rice is hidden by it up to its uneven tips; the rice itself is drawn by the app)
    v, f, w = [], [], len(rows[0])
    for row in rows: v += [(p[0], p[1], 0.36 + 0.17 * noise(p[0] * 0.9, p[1] * 0.9, 3) + 0.10 * r.random()) for p in row]
    f = [(j * w + i, j * w + i + 1, (j + 1) * w + i + 1, (j + 1) * w + i) for j in range(len(rows) - 1) for i in range(w - 1)]
    me = bpy.data.meshes.new('rice'); me.from_pydata(v, [], f); me.update(); a = me.attributes.new('Col', 'FLOAT_COLOR', 'POINT'); a.data.foreach_set('color', np.tile(np.array([0.050, 0.085, 0.024, 1], np.float32), len(v))); me.materials.append(solid)
    o = bpy.data.objects.new('rice', me); o.is_holdout = True; scene.collection.objects.link(o)
rice([[left(u, w) for u in np.arange(-60, 100, 0.22)] for w in np.arange(-14, 1.4, 0.4)])
rice([[right(b, w) for b in np.arange(0.262, 1.80, 0.0022)] for w in np.arange(-16, 1.4, 0.5)])
rice([[np.array([math.sin(b), math.cos(b)]) * d for b in np.arange(-0.06, 0.262, 0.004)] for d in np.geomspace(60, 420, 90)])

def back(points, high):
    me = bpy.data.meshes.new('back'); n = len(points); me.from_pydata([(p[0], p[1], z) for p in points for z in (0, high)], [], [(2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2) for i in range(n - 1)]); me.update()
    a = me.attributes.new('Col', 'FLOAT_COLOR', 'POINT'); a.data.foreach_set('color', np.tile(np.array([0.020, 0.034, 0.016, 1], np.float32), 2 * n)); me.materials.append(solid); scene.collection.objects.link(bpy.data.objects.new('back', me))
back([left(u, 20) for u in range(-60, 100, 4)], 2.6); back([right(b, 20) for b in np.arange(0.275, 1.80, 0.04)], 2.6)          # the dark deep inside

# ---------------------------------------------------------------- the sky: grey all over, brightest overhead
w = bpy.data.worlds.new('sky'); scene.world = w; w.use_nodes = True; t = w.node_tree; t.nodes.clear(); N, L = t.nodes.new, t.links.new
geo, sep, mul, bg, out = N('ShaderNodeTexCoord'), N('ShaderNodeSeparateXYZ'), N('ShaderNodeMapRange'), N('ShaderNodeBackground'), N('ShaderNodeOutputWorld')
mul.inputs[1].default_value, mul.inputs[2].default_value, mul.inputs[3].default_value, mul.inputs[4].default_value = 0, 1, 0.55, 1.25
L(geo.outputs['Generated'], sep.inputs[0]); L(sep.outputs[2], mul.inputs[0]); L(mul.outputs[0], bg.inputs[1]); L(bg.outputs[0], out.inputs[0])

# ---------------------------------------------------------------- the eye and the render
cd = bpy.data.cameras.new('eye'); cam = bpy.data.objects.new('eye', cd); scene.collection.objects.link(cam); scene.camera = cam; cam.location = (0, 0, EYE); cam.rotation_euler = (math.pi / 2, 0, 0); cd.clip_end = 2000; cd.type = 'PANO'
where = cd if hasattr(cd, 'panorama_type') else cd.cycles; where.panorama_type = 'EQUIRECTANGULAR'
scene.render.engine = 'CYCLES'; pr = bpy.context.preferences.addons['cycles'].preferences; pr.compute_device_type = 'METAL'; pr.get_devices()
for d in pr.devices: d.use = d.type == 'METAL'
c = scene.cycles; c.device = 'GPU'; c.samples = samples; c.use_denoising = True; c.max_bounces = 6; c.diffuse_bounces = 4; c.transmission_bounces = 4; c.glossy_bounces = 2; c.use_adaptive_sampling = True; c.adaptive_threshold = 0.02
scene.render.film_transparent = True; scene.render.use_persistent_data = True; scene.view_settings.view_transform = 'Raw'
vl = bpy.context.view_layer; vl.use_pass_z = vl.use_pass_normal = vl.use_pass_ambient_occlusion = True
w.light_settings.distance = 6
scene.render.image_settings.media_type = 'MULTI_LAYER_IMAGE' if hasattr(scene.render.image_settings, 'media_type') else None
scene.render.image_settings.file_format = 'OPEN_EXR_MULTILAYER'; scene.render.image_settings.color_depth = '16'
os.makedirs(f'{W}/blender/out', exist_ok=True); print('planted', count, 'in', round(time.time() - began, 1), 's')
import OpenImageIO as oiio
for name, b0, b1, e0, e1, per in [('middle', -0.72, 0.72, -0.060, 0.165, 3200), ('left', -1.76, -0.72, -0.070, 0.24, 1600), ('right', 0.72, 1.76, -0.060, 0.20, 1600)]:
    where.longitude_min, where.longitude_max, where.latitude_min, where.latitude_max = b0, b1, e0, e1
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = round((b1 - b0) * per * size), round((e1 - e0) * per * size), 100
    f = f'{W}/blender/out/{name}.exr'; scene.render.filepath = f; at = time.time(); bpy.ops.render.render(write_still=True)
    i = oiio.ImageInput.open(f); got = {}; part = 0
    while i.seek_subimage(part, 0):                                               # (every pass is a part of its own)
        q = i.spec(); px = np.asarray(i.read_image(part, 0, 0, q.nchannels, 'float')).reshape(q.height, q.width, q.nchannels)
        for j, n in enumerate(q.channelnames): got[n.split('.', 1)[-1] if n.startswith('ViewLayer') else n] = px[:, :, j]
        part += 1
    i.close(); os.remove(f); print(name, px.shape, sorted(got), round(time.time() - at, 1), 's')
    pick = lambda end: next(v for n, v in got.items() if n.endswith(end))
    np.savez(f'{W}/blender/out/{name}.npz', colour=np.stack([pick('Combined.' + q) for q in 'RGBA'], 2).astype(np.float16), normal=np.stack([pick('Normal.' + q) for q in 'XYZ'], 2).astype(np.float16),
             far=next(v for n, v in got.items() if 'Depth' in n).astype(np.float32), open=next(v for n, v in got.items() if 'Occlusion' in n or n.startswith('AO')).astype(np.float16))
