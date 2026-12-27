// Claude Journey — the felt mascot, rock meshes and point-sprite pipeline shared by every place.
import Metal
import simd

struct MVert { var pos: V4; var nrm: V4 }
/// eye: open, look x, look y, smile; extra: brightness, caustics, left and right arm raised (see mascot_vs)
struct MascotU { var model = matrix_identity_float4x4; var legPitch = V4(); var legSwing = V4(); var eye = V4(1, 0, 0, 0); var extra = V4(1, 0, 0, 0)
    var ground = (V4(), V4(), V4(), V4()); var legLong = V4(repeating: 1); var soil = V4(); var soilAt = V4() }
struct RockU { var model = matrix_identity_float4x4; var contact = V4(); var params = V4(0, 0, 1, 0) }
struct PtI { var pos: V4; var col: V4 }
/// Falling weather (see shaders/15_fall.metal): kind 0 snow, 1 petal, 2 leaf, 3 rain.
struct FallU { var box = V4(); var vel = V4(); var col = V4(); var extra = V4() }

/// Body pose of the mascot. Origin is the bottom centre of the body; one unit = body width.
struct Pose {
    var pos = V3()
    var yaw: Float = 0, pitch: Float = 0, roll: Float = 0
    var scale: Float = 1
    var legPitch = V4(repeating: 0)
    var legSwing = V4(repeating: 0)
    var open: Float = 1
    var look = V2()
    var fade: Float = 1
    /// lying down: a greeting turns the eyes, not the whole body
    var lying = false
    /// strength of the caustic net on the body when lying under water
    var caustic: Float = 0
    /// left and right arm raised, 0 at rest … 1 straight up
    var arms = V2()
    /// 0…1: eyes closed in a smile
    var smile: Float = 0
    /// squashed (below 0) or stretched (above 0) along its height, keeping its volume
    var stretch: Float = 0
    /// per leg: stretched, or pressed together by its weight (1: as made)
    var legLong = V4(repeating: 1)
    /// under each foot: the ground's height (carried on to x = z = 0) and its slope along x and z; w 0: no ground, 1: there, 2: the foot stands on it
    var ground = [V4](repeating: V4(), count: 4)
    /// the moss or sand it stands in: its colour, and per leg how high it comes up round the foot (m)
    var soil = V4(), soilAt = V4()
    /// has its mood already (see `lively`)
    var ready = false
    /// set while it is away from its seat, in front of the scene (Perch)
    var placed: M4?
    var model: M4 {
        let k = 1 + max(-0.45, min(0.6, stretch)), w = 1 / k.squareRoot()
        return (placed ?? translation(pos) * rotY(yaw) * rotX(pitch) * rotZ(roll) * scaling(V3(repeating: scale))) * scaling(V3(w, k, w))
    }
}

/// Things the mascot gets up to during a visit, a few minutes at a time.
enum Activity: Int, CaseIterable { case none, nap, hum, recline, curious }

/// Which activities suit a place, and the visit's seed that orders them.
struct ActivityPlan {
    var seed: UInt64 = 0
    var options: [Activity] = []
    /// the activity at place-clock t and how fully it is under way (0…1)
    func at(_ t: Float) -> (Activity, Float) { let (a, k, _) = now(t); return (a, k) }
    /// whether it sits down to take in the view: a while after it came, whenever nothing else is going on
    func sits(_ t: Float) -> Bool { let (a, _, rest) = now(t); return a == .none && rest }
    private func now(_ t: Float) -> (Activity, Float, Bool) {
        if let f = knobs.activity { return (f, 1, true) }
        guard !options.isEmpty, seed != 0 else { return (.none, 0, false) }
        let s0 = Int32(truncatingIfNeeded: Int64(bitPattern: seed))
        // segments of 2½–4½ minutes; about half of them the mascot just takes in the view
        let segLen: Float = 150 + 120 * hash2i(s0, 17)
        let k = (t / segLen).rounded(.down)
        let ki = Int32(truncatingIfNeeded: Int(k))
        let r = hash2i(ki &+ s0, 31)
        let ph = t - k * segLen
        if r < 0.45 { return (.none, 0, ph > 9 && ph < segLen - 3) }
        let a = options[min(options.count - 1, Int(hash2i(ki &+ s0, 37) * Float(options.count)))]
        return (a, smooth(0, 5, ph) * (1 - smooth(segLen - 5, segLen, ph)), false)
    }
}

/// 1 = eyes open, 0 = closed. Irregular blinks every few seconds, sometimes a double blink.
func eyeOpen(_ t: Float) -> Float {
    let period: Float = 4.4
    let k = (t / period).rounded(.down)
    let start = hash2i(Int32(k), 9) * 1.8
    var ph = t - k * period - start
    var v: Float = 1
    for _ in 0..<2 {
        if ph >= 0 && ph < 0.16 { v = min(v, abs(ph - 0.08) / 0.08) }
        if hash2i(Int32(k), 4) < 0.25 { ph -= 0.32 } else { break }
    }
    return v
}

final class SharedObjects {
    let mascotPSO, rockPSO, ptPSO, fallPSO: MTLRenderPipelineState
    let mascotVB, mascotIB: MTLBuffer
    let mascotCount: Int
    let gpu: GPU
    /// time of day, presence and moments, shared by every place
    let world: World
    /// the lights the mascot was last drawn with: what sits on your windows is lit the same (Settle)
    private(set) var lastRig = LightRig(), lastView = matrix_identity_float4x4
    /// the paper hat of New Year's Eve (made when it is first needed)
    lazy var hat = try? PartyHat(gpu: gpu)
    /// what comes to rest on your windows
    private(set) lazy var settle = Settle(gpu: gpu, world: world, shared: self)
    /// the air the pointer and the windows push around: bound for every scene pass (see shaders/07_stir.metal)
    let stir: Stir
    /// grown 3D trees (made on first use, perhaps by a place that is being built ahead of a trip)
    var trees: TreeRenderer? {
        treesLock.lock(); defer { treesLock.unlock() }
        if !treesMade {
            treesMade = true
            if TreeRenderer.enabled { do { grown = try TreeRenderer(gpu: gpu) } catch { NSLog("Clawper: no grown trees: %@", "\(error)") } }
        }
        return grown
    }
    private let treesLock = NSLock()
    private var treesMade = false, grown: TreeRenderer?
    /// the volumetric clouds' 3D noise (one copy for every place, baked as the engine starts)
    let cloudNoise: CloudNoise?
    /// the real stars, planets and Milky Way, for every place that shows a night sky
    let sky: NightSky
    /// a 1x1 stand-in for an optional texture a shader checks the size of (e.g. no volumetric clouds)
    lazy var blank: MTLTexture = gpu.tex(1, 1, .rgba16Float, [.shaderRead], .private)

    init(gpu: GPU, world: World) throws {
        self.gpu = gpu
        self.world = world
        stir = try Stir(gpu: gpu, desk: world.desk)
        cloudNoise = VClouds.enabled ? try? CloudNoise(gpu: gpu) : nil
        sky = try NightSky(gpu: gpu, world: world)
        mascotPSO = try gpu.pso("mascot_vs", "mascot_fs")
        rockPSO = try gpu.pso("rock_vs", "rock_fs")
        ptPSO = try gpu.pso("pt_vs", "pt_fs", blend: .additive)
        fallPSO = try gpu.pso("fall_vs", "fall_fs", blend: .over)
        var v: [MVert] = [], idx: [UInt32] = []
        SharedObjects.roundedBox(&v, &idx, half: V3(0.5, 0.33, 0.3), r: 0.1, n: 26, part: 0, offset: V3(0, 0.33, 0))
        for i in 0..<4 {
            SharedObjects.roundedBox(&v, &idx, half: V3(0.062, 0.13, 0.064), r: 0.045, n: 10, part: Float(i + 1), offset: V3(0, -0.13, 0))
        }
        SharedObjects.roundedBox(&v, &idx, half: V3(0.07, 0.075, 0.085), r: 0.05, n: 8, part: 5, offset: V3(-0.535, 0.30, 0))
        SharedObjects.roundedBox(&v, &idx, half: V3(0.07, 0.075, 0.085), r: 0.05, n: 8, part: 6, offset: V3(0.535, 0.30, 0))
        mascotVB = gpu.buf(v); mascotIB = gpu.buf(idx); mascotCount = idx.count
    }

    static func roundedBox(_ v: inout [MVert], _ idx: inout [UInt32], half: V3, r: Float, n: Int, part: Float, offset: V3) {
        let X = V3(1, 0, 0), Y = V3(0, 1, 0), Z = V3(0, 0, 1)
        let faces: [(V3, V3, V3)] = [(X, Y, Z), (-X, Z, Y), (Y, Z, X), (-Y, X, Z), (Z, X, Y), (-Z, Y, X)]
        let inner = half - V3(repeating: r)
        for (N, U, W) in faces {
            let base = UInt32(v.count)
            for j in 0...n {
                for i in 0...n {
                    let a = sinf((Float(i) / Float(n) * 2 - 1) * .pi / 2)
                    let b = sinf((Float(j) / Float(n) * 2 - 1) * .pi / 2)
                    let s = (N + U * a + W * b) * half
                    let q = simd_clamp(s, -inner, inner)
                    let d = s - q
                    let len = simd_length(d)
                    let nn = len > 1e-6 ? d / len : N
                    v.append(MVert(pos: V4(q + nn * r + offset, part), nrm: V4(nn, 0)))
                }
            }
            let row = UInt32(n + 1)
            for j in 0..<n {
                for i in 0..<n {
                    let a = base + UInt32(j) * row + UInt32(i)
                    idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
                }
            }
        }
    }

    /// Claude's mood on top of whatever the place is doing: heavy eyes and a slow nod while the
    /// person is away, a turn toward the viewer and a little wiggle when they come back. Only the
    /// orientation, eyes and look change, never the position, so seats and shadows stay put.
    func personality(_ p: Pose, cam: Cam) -> Pose {
        var q = p
        let quiet = world.travelling || p.fade < 0.99
        let d: Float = quiet ? 0 : world.doze * (1 - world.celebrating)
        var g: Float = quiet ? 0 : world.greet
        if g > 0 {
            let c = cam.viewProj * V4(p.pos, 1)
            if c.w <= 0 || abs(c.x / c.w) > 0.95 || abs(c.y / c.w) > 0.95 { g = 0 }
        }
        let t = world.time
        if d > 0 {
            let breath = 0.5 + 0.5 * sinf(t * 0.85)
            let lids: Float = 0.06 + 0.05 * breath
            q.open = q.open * (1 - d) + min(q.open, lids) * d
            q.look = q.look * (1 - d) + V2(0, -0.4) * d
            q.pitch += 0.045 * d * (0.5 + 0.5 * breath)
            q.legSwing = q.legSwing * (1 - 0.8 * d)
        }
        if g > 0 {
            let to = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z) - p.pos
            var delta = atan2f(to.x, to.z) - p.yaw
            delta = atan2f(sinf(delta), cosf(delta))
            if !p.lying { q.yaw = p.yaw + max(-1.2, min(1.2, delta)) * g * 0.9 }
            q.look = q.look * (1 - g) + V2(0, 0.08) * g
            q.open = max(q.open, min(1, g * 1.5) * eyeOpen(t))
            let age = world.greetAge
            let wiggle = smooth(0.5, 0.9, age) * (1 - smooth(1.8, 2.6, age))
            q.roll += 0.075 * sinf(age * 13) * wiggle
        }
        return reactions(q, quiet: quiet)
    }

    /// Little reactions to the day, on top of everything else: a yawn late at night, a long stretch on
    /// the first hello of a Monday morning, an extra happy wiggle on coming back from lunch.
    private func reactions(_ p: Pose, quiet: Bool) -> Pose {
        var q = p
        if quiet { return q }
        let t = world.time
        let h = world.hour
        // late at night (11 pm – 4 am): a slow yawn every minute or two
        if (h >= 23 || h < 4) && world.doze < 0.5 && world.celebrating == 0 {
            let period: Float = 95
            let k = (t / period).rounded(.down)
            let ph = t - k * period - 20 - 40 * hash2i(Int32(k), 61)
            let y = smooth(0, 1.2, ph) * (1 - smooth(2.8, 4.0, ph))
            // only now and then (every eight minutes or so), so it stays a moment rather than a habit
            if y > 0 && (hash2i(Int32(k), 62) < 0.2 || world.testGreetKind == 9) {
                q.pitch -= 0.09 * y
                q.open = min(q.open, 1 - 0.9 * y)
                q.look = q.look + (V2(0, 0.5) - q.look) * y
                for i in 0..<4 { q.legSwing[i] += (i < 2 ? -1 : 1) * 0.12 * y }
            }
        }
        let kind = world.testGreetKind ?? world.greetKind
        let age = world.greetAge
        if age < 9 && world.greet > 0 {
            switch kind {
            case 1, 3:
                // back from lunch (or a long time away): a bigger, longer wiggle
                let w = smooth(0.5, 0.9, age) * (1 - smooth(4.5, 5.5, age))
                q.roll += 0.06 * sinf(age * 11) * w
                q.pitch -= 0.03 * w * (0.5 + 0.5 * sinf(age * 5.5))
                for i in 0..<4 { q.legPitch[i] += 0.25 * max(0, sinf(age * 11 + Float(i % 2) * .pi)) * w }
            case 2:
                // Monday morning: a long, slow stretch first
                let s = smooth(0.3, 1.5, age) * (1 - smooth(3.5, 4.8, age))
                q.pitch -= 0.14 * s
                q.open = min(q.open, 1 - 0.85 * s)
                for i in 0..<4 { q.legSwing[i] += (i < 2 ? -1 : 1) * 0.2 * s; q.legPitch[i] += 0.35 * s }
            default: break
            }
        }
        return q
    }

    /// What the mascot is doing this part of the visit (napping, humming to itself, leaning back to
    /// watch the sky, looking around curiously), blended over its place's own pose.
    func activity(_ p: Pose, plan: ActivityPlan, t: Float) -> Pose {
        var (a, k) = plan.at(t)
        k *= (1 - world.travelK) * (1 - world.celebrating)
        if a == .none || k < 0.001 || p.fade < 0.99 { return p }
        var q = p
        switch a {
        case .nap:
            let breath = 0.5 + 0.5 * sinf(t * 0.8)
            q.open = q.open + (0.03 - q.open) * k
            q.look = q.look + (V2(0, -0.4) - q.look) * k
            q.pitch += (0.05 + 0.03 * breath) * k
            q.yaw += (0.12 - 0.05 * sinf(t * 0.05)) * k * 0.3
            for i in 0..<4 { q.legSwing[i] *= 1 - 0.8 * k; q.legPitch[i] = mixf(q.legPitch[i], 0.75, 0.6 * k) }
        case .hum:
            let beat = t * 2 * .pi * 0.85
            q.roll += 0.05 * sinf(beat * 0.5) * k
            q.yaw += 0.05 * sinf(beat * 0.25) * k
            q.pitch += 0.015 * sinf(beat) * k
            q.open = min(q.open, 1 - 0.3 * k)
            q.look = q.look + (V2(0.1 * sinf(beat * 0.25), 0.3) - q.look) * k
            for i in 0..<4 { q.legPitch[i] += 0.22 * max(0, sinf(beat + Float(i % 2) * .pi)) * k }
        case .recline:
            q.pitch -= 0.42 * k
            q.look = q.look + (V2(0.15 * sinf(t * 0.07), 1.0) - q.look) * k
            for i in 0..<4 { q.legPitch[i] = mixf(q.legPitch[i], 1.35, 0.8 * k) }
        case .curious:
            let dart = sinf(t * 0.55) + 0.5 * sinf(t * 1.3 + 1)
            q.look = q.look + (V2(0.75 * dart, 0.15 + 0.2 * sinf(t * 0.4)) - q.look) * k
            q.yaw += 0.18 * sinf(t * 0.21) * k
            q.pitch += 0.02 * sinf(t * 1.7) * k
            q.roll += 0.03 * sinf(t * 0.9) * k
        case .none: break
        }
        return q
    }

    /// The pose with its mood and its visits to your windows: as it is drawn. A place that wants to know beforehand (to put its feet down, to shade
    /// the ground) asks for it once a picture and draws that.
    func lively(_ p: Pose, cam: Cam) -> Pose {
        var q = world.perch.place(personality(p, cam: cam), cam: cam)
        q.ready = true
        return q
    }

    func drawMascot(_ e: MTLRenderCommandEncoder, cam: inout Cam, pose rawPose: Pose, rig: inout LightRig,
                    pso: MTLRenderPipelineState? = nil, dressed: Bool = true, hatAt: Float = 0.17) {
        let pose = rawPose.ready ? rawPose : lively(rawPose, cam: cam)
        lastRig = rig; lastView = cam.viewProj
        var rig = pose.placed != nil ? world.perch.light(rig) : rig
        var u = MascotU(model: pose.model, legPitch: pose.legPitch, legSwing: pose.legSwing,
                        eye: V4(pose.open, pose.look.x, pose.look.y, pose.smile), extra: V4(pose.fade, pose.caustic, pose.arms.x, pose.arms.y),
                        ground: (pose.ground[0], pose.ground[1], pose.ground[2], pose.ground[3]), legLong: pose.legLong, soil: pose.soil, soilAt: pose.soilAt)
        let hat = dressed && world.partyHat ? self.hat : nil
        u.soil.w = hat == nil ? 0 : hatAt
        e.setRenderPipelineState(pso ?? mascotPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.counterClockwise)
        e.setVertexBuffer(mascotVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: mascotCount, indexType: .uint32, indexBuffer: mascotIB, indexBufferOffset: 0)
        hat?.draw(e, cam: &cam, on: u, rig: &rig)
        e.setCullMode(.none)
    }

    func drawRock(_ e: MTLRenderCommandEncoder, mesh: RockMesh, cam: inout Cam, u: inout RockU, rig: inout LightRig) {
        e.setRenderPipelineState(rockPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.counterClockwise)
        e.setVertexBuffer(mesh.vb, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<RockU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<RockU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: mesh.count, indexType: .uint32, indexBuffer: mesh.ib, indexBufferOffset: 0)
        e.setCullMode(.none)
    }

    /// Rain, snow, petals or leaves drifting around the camera (`count` instances, `u.col.w` of them shown).
    func drawFall(_ e: MTLRenderCommandEncoder, cam: inout Cam, u: inout FallU, count: Int) {
        guard u.col.w > 0.001 else { return }
        e.setRenderPipelineState(fallPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<FallU>.stride, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
    }

    func drawPoints(_ e: MTLRenderCommandEncoder, buffer: MTLBuffer, count: Int, cam: inout Cam) {
        e.setRenderPipelineState(ptPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBuffer(buffer, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
    }
}

// ------------------------------------------------------------------ rock meshes (displaced icospheres)
struct RockMesh {
    let vb: MTLBuffer, ib: MTLBuffer, count: Int
    let verts: [MVert]
}

func buildRockMesh(gpu: GPU, subdiv: Int, seed: Float, rough: Float, shape: (V3) -> V3) -> RockMesh {
    let t: Float = (1 + sqrtf(5)) / 2
    var pts: [V3] = [V3(-1, t, 0), V3(1, t, 0), V3(-1, -t, 0), V3(1, -t, 0), V3(0, -1, t), V3(0, 1, t),
                     V3(0, -1, -t), V3(0, 1, -t), V3(t, 0, -1), V3(t, 0, 1), V3(-t, 0, -1), V3(-t, 0, 1)].map { simd_normalize($0) }
    var tris: [SIMD3<UInt32>] = [
        [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
        [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
    for _ in 0..<subdiv {
        var cache: [UInt64: UInt32] = [:]
        func mid(_ a: UInt32, _ b: UInt32) -> UInt32 {
            let key = a < b ? (UInt64(a) << 32 | UInt64(b)) : (UInt64(b) << 32 | UInt64(a))
            if let m = cache[key] { return m }
            pts.append(simd_normalize((pts[Int(a)] + pts[Int(b)]) * 0.5))
            let m = UInt32(pts.count - 1)
            cache[key] = m
            return m
        }
        var nt: [SIMD3<UInt32>] = []
        for tr in tris {
            let a = mid(tr.x, tr.y), b = mid(tr.y, tr.z), c = mid(tr.z, tr.x)
            nt += [[tr.x, a, c], [tr.y, b, a], [tr.z, c, b], [a, b, c]]
        }
        tris = nt
    }
    let pos: [V3] = pts.map { p in
        let r = 1 + rough * (fbm3(p * 1.4 + seed, 4) - 0.5) + rough * 0.3 * (fbm3(p * 4.5 + seed * 2, 3) - 0.5)
        return shape(p * r)
    }
    var nrm = [V3](repeating: .zero, count: pos.count)
    for tr in tris {
        let a = pos[Int(tr.x)], b = pos[Int(tr.y)], c = pos[Int(tr.z)]
        let fn = simd_cross(b - a, c - a)
        nrm[Int(tr.x)] += fn; nrm[Int(tr.y)] += fn; nrm[Int(tr.z)] += fn
    }
    let verts = (0..<pos.count).map { MVert(pos: V4(pos[$0], 0), nrm: V4(simd_normalize(nrm[$0]), 0)) }
    let idx = tris.flatMap { [$0.x, $0.y, $0.z] }
    return RockMesh(vb: gpu.buf(verts), ib: gpu.buf(idx), count: idx.count, verts: verts)
}
