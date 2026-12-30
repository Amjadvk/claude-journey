// Clawper — the old car's paint: pictures made by our own workshop (wip/studio, fcar_bake.py) and packed small for the graphics chip while the place is built.
import CoreGraphics
import Foundation
import ImageIO
import Metal

/// Three pictures of the car's skin, all laid out by the same charts (fcar_charts in 87_field_car.metal):
/// fcar_paint.heic   its colour (sRGB) -> BC1
/// fcar_relief.heic  how far everything stands out, 0…255 = ∓2 mm, a texel 1.25 mm -> its slopes across and down, BC5
/// fcar_gloss.heic   how smooth it is, on the glass how clear (half as large) -> BC4
struct FieldCarArt {
    let paint, slope, gloss: MTLTexture

    /// The pictures as plain numbers, unpacked side by side while the car's mesh is still being built.
    final class Raw {
        fileprivate static let names = ["fcar_paint.heic", "fcar_relief.heic", "fcar_gloss.heic"]
        private let group = DispatchGroup(), lock = NSLock()
        private var got: [Result<(Int, Int, [UInt8]), Error>?] = [nil, nil, nil]
        init() {
            let calm = GPU.isGentle        // (another place is on screen: no hurry)
            for k in 0..<3 { DispatchQueue.global(qos: calm ? .utility : .userInitiated).async(group: group) { [self] in
                let r = Result { try FieldCarArt.pixels(Raw.names[k], grey: k > 0) }
                lock.lock(); got[k] = r; lock.unlock()
            } }
        }
        /// hands one out, and does not keep it
        fileprivate func take(_ k: Int) throws -> (Int, Int, [UInt8]) {
            group.wait(); lock.lock(); defer { got[k] = nil; lock.unlock() }
            return try got[k]!.get()
        }
    }

    init(_ gpu: GPU, _ raw: Raw) throws {
        let half = try gpu.compute("fcar_half_cs"), pack = try gpu.compute("fcar_pack_cs")
        /// kind: 0 colour, 1 slopes, 2 one value
        func make(_ kind: UInt32, _ format: MTLPixelFormat) throws -> MTLTexture {
            let (w, h, bytes) = try raw.take(Int(kind)), n = kind > 0 ? 1 : 4, levels = 1 + Int(log2(Double(min(w, h) / 8)))
            func picture(_ k: Int, _ f: MTLPixelFormat) -> MTLTexture {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w >> k, height: h >> k, mipmapped: false)
                d.usage = k > 0 ? [.shaderRead, .shaderWrite] : .shaderRead; d.storageMode = k > 0 ? .private : .managedOrShared(gpu.device); return gpu.device.makeTexture(descriptor: d)!
            }
            let list = (0..<levels).map { picture($0, kind == 0 ? .rgba8Unorm : $0 == 0 ? .r8Unorm : .r16Unorm) }
            bytes.withUnsafeBytes { list[0].replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * n) }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: true)
            d.mipmapLevelCount = levels; d.usage = .shaderRead; d.storageMode = .private
            let to = gpu.device.makeTexture(descriptor: d)!, size = kind == 1 ? 16 : 8
            func blocks(_ k: Int) -> (Int, Int) { (((w >> k) + 3) / 4, ((h >> k) + 3) / 4) }
            // the two largest pictures by themselves, all the small ones together
            let room = gpu.device.makeBuffer(length: blocks(0).0 * blocks(0).1 * size, options: .storageModePrivate)!
            gpu.once("car: \(Raw.names[Int(kind)])", pieces: 3) { cmd, piece in for k in piece < 2 ? piece..<piece + 1 : 2..<levels {
                guard let c = cmd.makeComputeCommandEncoder() else { return }
                if k > 0 {
                    var how = kind; c.setComputePipelineState(half); c.setTexture(list[k - 1], index: 0); c.setTexture(list[k], index: 1); c.setBytes(&how, length: 4, index: 0)
                    c.dispatchThreads(MTLSize(width: w >> k, height: h >> k, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                }
                let b = blocks(k); var how = SIMD4<UInt32>(kind, UInt32(b.0), UInt32(k), 0)
                c.setComputePipelineState(pack); c.setTexture(list[k], index: 0); c.setBuffer(room, offset: 0, index: 0); c.setBytes(&how, length: 16, index: 1)
                c.dispatchThreads(MTLSize(width: b.0, height: b.1, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); c.endEncoding()
                guard let q = cmd.makeBlitCommandEncoder() else { return }
                q.copy(from: room, sourceOffset: 0, sourceBytesPerRow: b.0 * size, sourceBytesPerImage: b.0 * b.1 * size, sourceSize: MTLSize(width: w >> k, height: h >> k, depth: 1),
                       to: to, destinationSlice: 0, destinationLevel: k, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)); q.endEncoding()
            } }
            return to
        }
        paint = try make(0, .bc1_rgba_srgb); slope = try make(1, .bc5_rgUnorm); gloss = try make(2, .bc4_rUnorm)
    }

    /// A picture's plain numbers, without any change of colour space. (The grey ones too are kept as colour pictures: only those the media engine unpacks by itself,
    /// 50 ms instead of 165 for the relief.)
    static func pixels(_ name: String, grey: Bool) throws -> (Int, Int, [UInt8]) {
        guard let s = CGImageSourceCreateWithData(try GPU.art(name) as CFData, nil), let p = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw JourneyError(description: "can't read \(name)") }
        let w = p.width, h = p.height
        let space = p.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        var ok = false
        let all = [UInt8](unsafeUninitializedCapacity: w * h * 4) { m, n in
            guard let c = CGContext(data: m.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.interpolationQuality = .none; c.setBlendMode(.copy); c.draw(p, in: CGRect(x: 0, y: 0, width: w, height: h)); n = w * h * 4; ok = true
        }
        guard ok else { throw JourneyError(description: "can't unpack \(name)") }
        guard grey else { return (w, h, all) }
        return (w, h, [UInt8](unsafeUninitializedCapacity: w * h) { m, n in all.withUnsafeBufferPointer { a in for i in 0..<w * h { m[i] = a[i * 4] } }; n = w * h })
    }
}
private extension MTLStorageMode {
    /// pictures the processor fills: shared on Apple's chips, managed on Intel Macs
    static func managedOrShared(_ d: MTLDevice) -> MTLStorageMode { d.hasUnifiedMemory ? .shared : .managed }
}
