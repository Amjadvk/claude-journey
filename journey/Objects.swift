// Claude Journey — the felt mascot, rock meshes and point-sprite pipeline shared by every place.
import Metal
import simd

struct MVert { var pos: V4; var nrm: V4 }
struct MascotU { var model = matrix_identity_float4x4; var legPitch = V4(); var legSwing = V4(); var eye = V4(1, 0, 0, 0); var extra = V4(1, 0, 0, 0) }
struct RockU { var model = matrix_identity_float4x4; var contact = V4(); var params = V4(0, 0, 1, 0) }
struct PtI { var pos: V4; var col: V4 }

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
    var model: M4 { translation(pos) * rotY(yaw) * rotX(pitch) * rotZ(roll) * scaling(V3(repeating: scale)) }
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
    let mascotPSO, rockPSO, ptPSO: MTLRenderPipelineState
    let mascotVB, mascotIB: MTLBuffer
    let mascotCount: Int
    let gpu: GPU
    /// time of day, presence and moments, shared by every place
    let world: World

    init(gpu: GPU, world: World) throws {
        self.gpu = gpu
        self.world = world
        mascotPSO = try gpu.pso("mascot_vs", "mascot_fs")
        rockPSO = try gpu.pso("rock_vs", "rock_fs")
        ptPSO = try gpu.pso("pt_vs", "pt_fs", blend: .additive)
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
        let d: Float = quiet ? 0 : world.doze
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
            q.yaw = p.yaw + max(-1.2, min(1.2, delta)) * g * 0.9
            q.look = q.look * (1 - g) + V2(0, 0.08) * g
            q.open = max(q.open, min(1, g * 1.5) * eyeOpen(t))
            let age = world.greetAge
            let wiggle = smooth(0.5, 0.9, age) * (1 - smooth(1.8, 2.6, age))
            q.roll += 0.075 * sinf(age * 13) * wiggle
        }
        return q
    }

    func drawMascot(_ e: MTLRenderCommandEncoder, cam: inout Cam, pose rawPose: Pose, rig: inout LightRig) {
        let pose = personality(rawPose, cam: cam)
        var u = MascotU(model: pose.model, legPitch: pose.legPitch, legSwing: pose.legSwing,
                        eye: V4(pose.open, pose.look.x, pose.look.y, 0), extra: V4(pose.fade, 0, 0, 0))
        e.setRenderPipelineState(mascotPSO)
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
