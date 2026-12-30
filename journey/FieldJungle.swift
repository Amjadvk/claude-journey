// Clawper — the Forgotten Field: the edge of the jungle, the copses in the gap and the old houses among them. Every plant was grown by us and stood in a real wood
// in Blender (wip/studio … blender/jungle.py), which then painted what our eye sees of it under an even grey sky: one long picture for each side of the screen's
// middle and one for the middle itself, with the way every leaf faces and how far off it is. Here they hang where the wood begins; the light of the hour, the
// mist between the trees and the wind are added as they are drawn (shaders/88_field_jungle.metal).
// The files, in Art: field_jungle (the light that comes back, as square roots), field_cover (where something stands), field_shape (half as big, three grey pictures one under the other: facing to the right, facing up, distance).
import Metal
import simd
import ImageIO

/// struct FieldWallV in the shaders: where it hangs, w how far off the wood begins there; where to read the picture; the bearing and the height over the horizon (radians)
private struct FieldWallV { var at = V4(), uv = V4() }

final class FieldJungle {
    private let gpu: GPU, pso: MTLRenderPipelineState
    private let vb, ib: MTLBuffer, count: Int
    private let colour, shape: MTLTexture
    /// the three strips: their bearings, their heights over the horizon, their place in the picture (pixels), as in blender/jungle.py and pack.py
    private static let size = V2(4608, 1216)
    private static let strips: [(b: V2, e: V2, at: V4)] = [(V2(-0.72, 0.72), V2(-0.060, 0.165), V4(0, 0, 4608, 720)), (V2(-1.76, -0.72), V2(-0.070, 0.24), V4(0, 720, 1664, 496)), (V2(0.72, 1.76), V2(-0.060, 0.20), V4(2304, 720, 1664, 416))]

    init(gpu: GPU) throws {
        self.gpu = gpu
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = gpu.lib.makeFunction(name: "field_wall_vs"); d.fragmentFunction = gpu.lib.makeFunction(name: "field_wall_fs")
        d.colorAttachments[0].pixelFormat = .rgba16Float; d.depthAttachmentPixelFormat = .depth32Float; d.rasterSampleCount = GPU.samples
        let c = d.colorAttachments[0]!; c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        pso = try gpu.device.makeRenderPipelineState(descriptor: d)

        // ---- the pictures
        let names = ["field_jungle.jpg", "field_cover.jpg", "field_shape.jpg"], w = Int(FieldJungle.size.x), h = Int(FieldJungle.size.y)
        let files = try names.map { try GPU.art($0) }
        guard let big = gpu.device.makeBuffer(length: w * h * 4, options: .storageModeShared), let small = gpu.device.makeBuffer(length: w * h, options: .storageModeShared) else { throw JourneyError(description: "no memory for the jungle") }
        let cover = UnsafeMutableRawPointer.allocate(byteCount: w * h, alignment: 16), planes = UnsafeMutableRawPointer.allocate(byteCount: w * h * 3 / 4, alignment: 16)
        defer { cover.deallocate(); planes.deallocate() }
        nonisolated(unsafe) let into = [big.contents(), cover, planes]
        DispatchQueue.concurrentPerform(iterations: 3) { k in
            guard let s = CGImageSourceCreateWithData(files[k] as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return }
            let grey = k > 0, wide = k == 2 ? w / 2 : w, high = k == 2 ? h / 2 * 3 : h
            let c = CGContext(data: into[k], width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * (grey ? 1 : 4), space: grey ? CGColorSpaceCreateDeviceGray() : (i.colorSpace ?? CGColorSpaceCreateDeviceRGB()), bitmapInfo: grey ? 0 : CGImageAlphaInfo.noneSkipLast.rawValue)
            c?.interpolationQuality = .none; c?.draw(i, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        let rgba = big.contents().assumingMemoryBound(to: UInt8.self), a = cover.assumingMemoryBound(to: UInt8.self)
        nonisolated(unsafe) let out = rgba, from = a, facing = planes.assumingMemoryBound(to: UInt8.self), both = small.contents().assumingMemoryBound(to: UInt8.self)
        let n = w * h / 4
        DispatchQueue.concurrentPerform(iterations: 8) { k in 
            for p in (w * h * k / 8)..<(w * h * (k + 1) / 8) { out[p * 4 + 3] = from[p] }
            for p in (n * k / 8)..<(n * (k + 1) / 8) { both[p * 4] = facing[p]; both[p * 4 + 1] = facing[p + n]; both[p * 4 + 2] = facing[p + n * 2] }
        }
        let col = gpu.lotusTex(w, h, .rgba8Unorm, .shaderRead, mips: true), shp = gpu.lotusTex(w / 2, h / 2, .rgba8Unorm, .shaderRead, mips: true)
        colour = col; shape = shp
        gpu.once("the field's jungle") { cmd, _ in
            guard let b = cmd.makeBlitCommandEncoder() else { return }
            b.copy(from: big, sourceOffset: 0, sourceBytesPerRow: w * 4, sourceBytesPerImage: w * h * 4, sourceSize: MTLSize(width: w, height: h, depth: 1), to: col, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            b.copy(from: small, sourceOffset: 0, sourceBytesPerRow: w * 2, sourceBytesPerImage: w * h, sourceSize: MTLSize(width: w / 2, height: h / 2, depth: 1), to: shp, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            b.generateMipmaps(for: col); b.generateMipmaps(for: shp); b.endEncoding()
        }

        // ---- where they hang: just before the first shrubs that step out of the wood, in the gap just before what stands nearest there
        var v: [FieldWallV] = [], idx: [UInt32] = []
        let rows = 4
        for s in FieldJungle.strips {
            let n = Int((s.b.y - s.b.x) / 0.012), base = UInt32(v.count)
            for i in 0...n {
                let t = Float(i) / Float(n), b = mixf(s.b.x, s.b.y, t), gap = smooth(-0.045, -0.025, b) * smooth(0.262, 0.245, b), far = mixf(FieldLand.edge(b, out: 7), mixf(146, 88, smooth(0.100, 0.120, b) * smooth(0.235, 0.215, b)), gap)
                for j in 0...rows {
                    let q = Float(j) / Float(rows), e = mixf(s.e.x, s.e.y, q)
                    v.append(FieldWallV(at: V4(FieldPlan.eye.x + sinf(b) * far, FieldPlan.eye.y + tanf(e) * far, FieldPlan.eye.z - cosf(b) * far, b > -0.03 && b < 0.27 ? mixf(105, 124, (b + 0.03) / 0.30) + 60 * smooth(-0.03, 0.03, b) * smooth(0.27, 0.19, b) : FieldLand.edge(b)),
                                        uv: V4((s.at.x + 0.5 + t * (s.at.z - 1)) / FieldJungle.size.x, (s.at.y + s.at.w - 0.5 - q * (s.at.w - 1)) / FieldJungle.size.y, b, e)))
                }
            }
            for i in 0..<UInt32(n) { for j in 0..<UInt32(rows) { let a = base + i * UInt32(rows + 1) + j, b = a + UInt32(rows + 1); idx += [a, a + 1, b, a + 1, b + 1, b] } }
        }
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }

    /// After the sky, blended. The place has bound the camera, FieldU, the sky and the tile of vapour.
    func draw(_ e: MTLRenderCommandEncoder) {
        e.setRenderPipelineState(pso); e.setDepthStencilState(gpu.depthRead); e.setCullMode(.none)
        e.setVertexBuffer(vb, offset: 0, index: 0); e.setFragmentTexture(colour, index: 0); e.setFragmentTexture(shape, index: 1)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
    }
}
