// Clawper — Koi Pond: the moving surface. One field of real waves over the part of the tank in front of us (everything that touches the water writes into it), the
// ripples of the wind as a tile of sines, and the pictures made from them: slopes, the nets of light on the bed, the shadows between.
import Metal
import simd

/// The same for the shaders (struct LotusU in shaders/50_lotus.metal).
struct LotusU {
    var sun = V4(), sunCol = V4(), amb = V4(), bounce = V4(), mist = V4(), air = V4(), hours = V4(), leaf = V4(), tilt = V4(), seat = V4()
    var pass = V4(), moon = V4(), glow = V4(), refr = V4(), more = V4(), toes = (V4(), V4(), V4(), V4()), toeR = V4(), bed = V4()
}
/// One vertex of anything built once: pos.w what it is made of, nrm.w how freely it sways.
struct LotusVert { var pos: V4; var nrm: V4; var uv: V4 }

private struct LotusWaveU {
    var size = V4(), leaf = V4(), step = V4()
    var splash = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(),
                  V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
}

extension GPU {
    func lotusCompute(_ name: String) throws -> MTLComputePipelineState {
        guard let f = lib.makeFunction(name: name) else { throw JourneyError(description: "missing shader \(name)") }
        return try device.makeComputePipelineState(function: f)
    }
    func lotusTex(_ w: Int, _ h: Int, _ fmt: MTLPixelFormat, _ usage: MTLTextureUsage, mips: Bool, slices: Int = 1) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: mips)
        if slices > 1 { d.textureType = .type2DArray; d.arrayLength = slices }
        d.usage = usage; d.storageMode = .private
        return device.makeTexture(descriptor: d)!
    }
}

/// Buffers written anew for each picture: a ring, so what the GPU still reads is left alone.
final class LotusRing {
    private let buffers: [MTLBuffer]
    private var at = 0
    init(_ gpu: GPU, bytes: Int) { buffers = (0..<8).map { _ in gpu.device.makeBuffer(length: max(bytes, 256), options: .storageModeShared)! } }
    var now: MTLBuffer { buffers[at] }
    func next() { at = (at + 1) % buffers.count }
}

final class LotusWater {
    static let origin = V2(-5.7, -10.5), across: Float = 12, bank: Float = -9.3
    static let bedFrom = V2(-3.4, -5.2), bedSize = V2(6.8, 4.8)
    private static let h: Float = 1.0 / 60
    private let gpu: GPU
    private let wavePSO, slopePSO, ripplePSO, ringPSO, probePSO: MTLComputePipelineState
    private let netPSO: MTLRenderPipelineState
    private let n: Int
    private var field: [MTLTexture]
    private var cur = 0
    let slopes, ripple, rings, net, shade: MTLTexture
    private let netIB: MTLBuffer, netCount: Int
    private let crests: [V4]           // the waves of the wind: xy whole waves across the tile, z slope, w radians a second
    private let crestRing: LotusRing
    /// what floats asks for the height and slope of the water at up to 16 spots; the answer is a picture or two old
    let probeAt, probeOut: MTLBuffer
    private var clock: Float = -1, left: Float = 0, fresh = true
    private var splashes: [V4] = []
    /// the big leaf stands in the waves, and makes some when it moves up or down
    var leaf = V4()

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        n = quality == .low ? 320 : 512
        wavePSO = try gpu.lotusCompute("lotus_wave_cs"); slopePSO = try gpu.lotusCompute("lotus_slope_cs")
        ripplePSO = try gpu.lotusCompute("lotus_ripple_cs"); ringPSO = try gpu.lotusCompute("lotus_rings_cs"); probePSO = try gpu.lotusCompute("lotus_probe_cs")
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = gpu.lib.makeFunction(name: "lotus_net_vs"); d.fragmentFunction = gpu.lib.makeFunction(name: "lotus_net_fs")
        let c = d.colorAttachments[0]!
        c.pixelFormat = .r16Float; c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
        netPSO = try gpu.device.makeRenderPipelineState(descriptor: d)
        field = (0..<2).map { [n] _ in gpu.lotusTex(n, n, .rgba16Float, [.shaderRead, .shaderWrite, .renderTarget], mips: false) }
        halves = Halves(gpu)
        slopes = gpu.lotusTex(n, n, .rgba16Float, [.shaderRead, .shaderWrite], mips: true)
        let r = quality == .low ? 256 : 384
        ripple = gpu.lotusTex(r, r, .rgba16Float, [.shaderRead, .shaderWrite], mips: true)
        rings = gpu.lotusTex(512, 512, .rgba16Float, [.shaderRead, .shaderWrite], mips: true)
        let w = quality == .high ? 1408 : 1024
        net = gpu.lotusTex(w, w * 12 / 17, .r16Float, Halves.usage.union(.renderTarget), mips: true)
        shade = gpu.lotusTex(1024, 724, .rg8Unorm, Halves.usage.union(.renderTarget), mips: true)
        let nx = 336, nz = 238
        var idx: [UInt32] = []
        idx.reserveCapacity((nx - 1) * (nz - 1) * 6)
        for j in 0..<(nz - 1) { for i in 0..<(nx - 1) { let a = UInt32(j * nx + i), b = a + UInt32(nx); idx += [a, a + 1, b, b, a + 1, b + 1] } }
        netIB = gpu.buf(idx); netCount = idx.count
        // waves from hand to finger length, most of them running with the wind
        var rng = Rng(4711), all: [V4] = [], sum: Float = 0
        while all.count < 34 {
            let k = 3 * powf(12, powf(rng.next(), 0.9)), a = 0.5 + (rng.next() + rng.next() - 1) * 2.3
            let v = V2((k * cosf(a)).rounded(), (k * sinf(a)).rounded()), m = simd_length(v)
            if m < 2.5 || all.contains(where: { $0.x == v.x && $0.y == v.y }) { continue }
            let kk = 2 * Float.pi * m / 2.6
            let s = (0.55 + 0.9 * rng.next()) * powf(m / 9, -0.42)
            all.append(V4(v.x, v.y, s, sqrtf(9.81 * kk + 7.3e-5 * kk * kk * kk)))
            sum += s * s * 0.5
        }
        crests = all.map { V4($0.x, $0.y, $0.z / sum.squareRoot(), $0.w) }
        crestRing = LotusRing(gpu, bytes: 34 * 16)
        probeAt = gpu.device.makeBuffer(length: 256, options: .storageModeShared)!
        probeOut = gpu.device.makeBuffer(length: 256, options: .storageModeShared)!
        memset(probeAt.contents(), 0, 256); memset(probeOut.contents(), 0, 256)
        _ = clearPSO
    }

    /// Something pushes the water at x, z: `v` m/s upward (below 0: down), about `r` wide.
    func splash(_ p: V2, r: Float, v: Float) {
        guard splashes.count < 160, p.x > -5.6, p.x < 6.2, p.y > -9.4, p.y < 1.4 else { return }
        splashes.append(V4(p.x, max(r, 0.035), p.y, v))
    }
    func rest() { fresh = true; clock = -1; splashes = [] }

    /// Brings the waves up to time `t`, once however many screens ask, and paints slopes and ripples.
    func move(_ cmd: MTLCommandBuffer, t: Float, rain: Float) {
        if clock >= 0, t == clock { return }
        var due = clock < 0 || t < clock ? 0 : t - clock
        clock = t
        if due > 0.25 { due = 0.05 }                   // (after a pause it carries on rather than catching up)
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        let grid = MTLSize(width: 16, height: 16, depth: 1), all = MTLSize(width: n, height: n, depth: 1)
        left += due
        if fresh {
            c.setComputePipelineState(clearPSO); for f in field { c.setTexture(f, index: 0); c.dispatchThreads(all, threadsPerThreadgroup: grid) }
            fresh = false
        }
        let cell = LotusWater.across / Float(n), speed: Float = 0.62
        var u = LotusWaveU()
        u.leaf = leaf
        while left >= LotusWater.h {
            left -= LotusWater.h
            let now = splashes.prefix(48)
            u.size = V4(Float(n), LotusWater.h, Float(now.count), powf(speed * LotusWater.h / cell, 2))
            u.step = V4(expf(-LotusWater.h * 0.42), 0, t, rain)
            withUnsafeMutableBytes(of: &u.splash) { p in let a = p.bindMemory(to: V4.self); for (i, s) in now.enumerated() { a[i] = s } }
            splashes.removeFirst(now.count)
            c.setComputePipelineState(wavePSO)
            c.setTexture(field[cur], index: 0); c.setTexture(field[1 - cur], index: 1)
            c.setBytes(&u, length: MemoryLayout<LotusWaveU>.stride, index: 0)
            c.dispatchThreads(all, threadsPerThreadgroup: grid)
            cur = 1 - cur
        }
        u.size.x = Float(n); u.step.y = left / LotusWater.h
        c.setComputePipelineState(slopePSO)
        c.setTexture(field[cur], index: 0); c.setTexture(slopes, index: 1)
        c.setBytes(&u, length: MemoryLayout<LotusWaveU>.stride, index: 0)
        c.dispatchThreads(all, threadsPerThreadgroup: grid)

        crestRing.next()
        let w = crestRing.now.contents().bindMemory(to: V4.self, capacity: 34)
        for (i, k) in crests.enumerated() { w[i] = V4(k.x, k.y, k.z, Float(-(Double(k.w) * Double(t) * 0.72).truncatingRemainder(dividingBy: 2 * .pi))) }
        var T = V4(t, Float(crests.count), 0, 0)
        c.setComputePipelineState(ripplePSO)
        c.setTexture(ripple, index: 0); c.setBytes(&T, length: 16, index: 0); c.setBuffer(crestRing.now, offset: 0, index: 1)
        c.dispatchThreads(MTLSize(width: ripple.width, height: ripple.height, depth: 1), threadsPerThreadgroup: grid)

        if rain > 0.02 {
            c.setComputePipelineState(ringPSO)
            c.setTexture(rings, index: 0); c.setBytes(&T, length: 16, index: 0)
            c.dispatchThreads(MTLSize(width: 512, height: 512, depth: 1), threadsPerThreadgroup: grid)
        }

        c.setComputePipelineState(probePSO)
        c.setTexture(slopes, index: 0); c.setBuffer(probeOut, offset: 0, index: 0); c.setBuffer(probeAt, offset: 0, index: 1)
        c.dispatchThreads(MTLSize(width: 16, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 1, depth: 1))
        halves.paint(cmd, rain > 0.02 ? [slopes, ripple, rings] : [slopes, ripple], last: c)
    }
    let halves: Halves
    private lazy var clearPSO: MTLComputePipelineState = try! gpu.lotusCompute("lotus_still_cs")

    /// The nets of light, for this sun.
    func cast(_ cmd: MTLCommandBuffer, u: inout LotusU, noise: MTLTexture) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = net; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(netPSO)
        e.setVertexBytes(&u, length: MemoryLayout<LotusU>.stride, index: 2)
        e.setVertexTexture(slopes, index: 0); e.setVertexTexture(ripple, index: 1); e.setVertexTexture(noise, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: netCount, indexType: .uint32, indexBuffer: netIB, indexBufferOffset: 0)
        e.endEncoding()
    }
    /// For what is painted once.
    func mips(_ cmd: MTLCommandBuffer, _ t: MTLTexture) {
        if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
    }
}
