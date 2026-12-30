// Clawper — the old racing car in the Forgotten Field: drawn from one mesh (FieldCarParts), its hollows darkened by a one-time look at the sky
// from every corner of it.
import Foundation
import Metal
import simd

struct FieldBlockV { var at = V4(), n = V4(), col = V4() }

/// What the car's shaders need to know (buffer 6).
struct FieldCarU {
    var car = matrix_identity_float4x4       // car -> world
    var look = V4()                          // w how light the paint is
    var lid = V4()                           // xy the pop-up lamp's hinge (x, y in the car); how far it is up and how it burns is the place's own (FieldU.lamp, calm)
}

final class FieldCar {
    private struct Body { let v, i, light: MTLBuffer, count: Int }
    private let growth: FieldCarGrowth, growPSO, growShadowPSO: MTLRenderPipelineState
    private let gpu: GPU, pso, shadowPSO: MTLRenderPipelineState
    private let car, small: Body, art: FieldCarArt
    private var u = FieldCarU(car: FieldPlan.car)
    /// how light the paint is: its picture is painted as it looks at an overcast noon
    private static let gain: Float = 1.05

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        let raw = FieldCarArt.Raw()
        pso = try gpu.pso("fcar_vs", "fcar_fs")
        shadowPSO = try FieldCar.shadowPipeline(gpu, "fcar_shadow_vs")
        growth = try FieldCarGrowth(gpu); growPSO = try gpu.pso("fcar_grow_vs", "fcar_grow_fs")
        growShadowPSO = try FieldCar.shadowPipeline(gpu, "fcar_grow_shadow_vs")
        func body(_ coarse: Float) -> Body {
            let m = FieldCarParts(coarse: coarse).mesh
            if let to = knobs["CAR_DUMP"], coarse <= 1 { FieldCar.dump(m, to) }
            return Body(v: gpu.buf(m.v), i: gpu.buf(m.i), light: gpu.device.makeBuffer(length: m.v.count * 8, options: .storageModePrivate)!, count: m.i.count)
        }
        car = body(quality == .low ? 1.4 : 1); small = body(4)      // (above 1.5 the slats, the grille and the cabin are left out)
        art = try FieldCarArt(gpu, raw)
        try skyLight(car.v, car.light, caster: car); try skyLight(small.v, small.light, caster: small)
        try skyLight(growth.plain!, growth.light, caster: small); growth.lit()
    }

    /// How much sky and how much ground every corner of the mesh sees: the car from 96 directions, a depth picture each.
    private func skyLight(_ corners: MTLBuffer, _ to: MTLBuffer, caster: Body) throws {
        let depth = try FieldCar.shadowPipeline(gpu, "fcar_depth_vs"), sum = try gpu.compute("fcar_sky_cs"), side = 512, all = 96, each = 8
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: side, height: side, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        let maps = (0..<each).map { _ in gpu.device.makeTexture(descriptor: d)! }
        gpu.once("car's sky light", pieces: all / each) { cmd, piece in
            var ms: [M4] = [], ds: [V4] = []
            for k in 0..<each {
                // even over the whole ball (a golden spiral)
                let n = Float(piece * each + k) + 0.5, y = 1 - 2 * n / Float(all), a = n * 2.399963, r = sqrtf(1 - y * y), dir = V3(cosf(a) * r, y, sinf(a) * r)
                let look = lookAt(V3(0, 0.55, 0) + dir * 4, V3(0, 0.55, 0), abs(y) > 0.95 ? V3(1, 0, 0) : V3(0, 1, 0)), R: Float = 2.55
                ms.append(M4(columns: (V4(1 / R, 0, 0, 0), V4(0, 1 / R, 0, 0), V4(0, 0, -1 / 8, 0), V4(0, 0, 0, 1))) * look); ds.append(V4(dir, Float(all)))
                let rp = MTLRenderPassDescriptor()
                rp.depthAttachment.texture = maps[k]; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .store
                guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
                e.setRenderPipelineState(depth); e.setDepthStencilState(gpu.depthWrite); e.setCullMode(.none)
                e.setVertexBuffer(caster.v, offset: 0, index: 0); e.setVertexBytes(&ms[k], length: MemoryLayout<M4>.stride, index: 1)
                e.drawIndexedPrimitives(type: .triangle, indexCount: caster.count, indexType: .uint32, indexBuffer: caster.i, indexBufferOffset: 0); e.endEncoding()
            }
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(sum); c.setBuffer(corners, offset: 0, index: 0); c.setBuffer(to, offset: 0, index: 1)
            c.setBytes(ms, length: MemoryLayout<M4>.stride * each, index: 2); c.setBytes(ds, length: MemoryLayout<V4>.stride * each, index: 3)
            var first = UInt32(piece == 0 ? 1 : 0); c.setBytes(&first, length: 4, index: 4)
            c.setTextures(maps, range: 0..<each)
            c.dispatchThreads(MTLSize(width: corners.length / MemoryLayout<FieldCarV>.stride, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            c.endEncoding()
        }
    }

    /// Everything in the scene pass (Cam at 1, LightRig at 3, FieldU at 5, the sky and the shadow map are bound by the place).
    func draw(_ e: MTLRenderCommandEncoder) {
        u.look = V4(0, 0, 0, FieldCar.gain); u.lid = V4(FieldCarParts.hinge.x, FieldCarParts.hinge.y, 0, 0)
        draw(e, pso, car); grow(e, growPSO)
    }
    /// Its shadow: depth only, the matrix that leads into the shadow map is `FieldU.shadow` at 5.
    func drawShadow(_ e: MTLRenderCommandEncoder) { draw(e, shadowPSO, car); grow(e, growShadowPSO) }
    private func grow(_ e: MTLRenderCommandEncoder, _ p: MTLRenderPipelineState) {
        guard !knobs.skip.contains("growth") else { return }
        e.setRenderPipelineState(p); e.setCullMode(.none); e.setVertexBuffer(growth.v, offset: 0, index: 0); e.setVertexBuffer(growth.light, offset: 0, index: 2)
        e.setVertexBytes(growth.box, length: 32, index: 4); e.setVertexBytes(&u, length: MemoryLayout<FieldCarU>.stride, index: 6)
        e.drawIndexedPrimitives(type: .triangle, indexCount: growth.count, indexType: .uint32, indexBuffer: growth.i, indexBufferOffset: 0)
    }
    private func draw(_ e: MTLRenderCommandEncoder, _ p: MTLRenderPipelineState, _ b: Body) {
        e.setFrontFacing(.counterClockwise); defer { e.setFrontFacing(.clockwise) }
        e.setRenderPipelineState(p); e.setCullMode(.none)
        for (k, t) in [art.paint, art.slope, art.gloss].enumerated() { e.setFragmentTexture(t, index: k) }
        e.setVertexBuffer(b.v, offset: 0, index: 0); e.setVertexBuffer(b.light, offset: 0, index: 2)
        e.setVertexBytes(&u, length: MemoryLayout<FieldCarU>.stride, index: 6); e.setFragmentBytes(&u, length: MemoryLayout<FieldCarU>.stride, index: 6)
        e.drawIndexedPrimitives(type: .triangle, indexCount: b.count, indexType: .uint32, indexBuffer: b.i, indexBufferOffset: 0)
    }
    /// How high its skin is above (x, z) of the car's own space, and which way it faces there: what sits on it or grows over it stands on this. nil: beside the car.
    func skin(_ x: Float, _ z: Float) -> (y: Float, n: V3)? {
        guard x > -2.18, x < 1.94 else { return nil }
        func y(_ x: Float, _ z: Float) -> Float? { let s = FieldCarShape.Section(x), z = abs(z); return z < s.s.x ? s(s.v(z: z)).y : nil }
        guard let a = y(x, z) else { return nil }
        let h: Float = 0.004, dx = (y(x + h, z) ?? a) - (y(x - h, z) ?? a), dz = (y(x, z + h) ?? a) - (y(x, z - h) ?? a)
        return (a, simd_normalize(V3(-dx / (2 * h), 1, -dz / (2 * h))))
    }

    /// Writes the mesh out for the paint's own workshop (tools/art/car/fcar_bake.py); not used in the app.
    private static func dump(_ m: FieldCarMesh, _ to: String) {
        var d = Data(); for n in [UInt32(m.v.count), UInt32(m.i.count)] { withUnsafeBytes(of: n) { d.append(contentsOf: $0) } }
        m.v.withUnsafeBytes { d.append(contentsOf: $0) }; m.i.withUnsafeBytes { d.append(contentsOf: $0) }; try? d.write(to: URL(fileURLWithPath: to))
    }
    static func shadowPipeline(_ gpu: GPU, _ vs: String) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        guard let f = gpu.lib.makeFunction(name: vs) else { throw JourneyError(description: "missing shader \(vs)") }
        d.vertexFunction = f; d.depthAttachmentPixelFormat = .depth32Float
        return try gpu.device.makeRenderPipelineState(descriptor: d)
    }
}
