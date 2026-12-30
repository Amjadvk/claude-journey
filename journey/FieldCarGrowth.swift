// Clawper — what grows on the old car: moss, creepers, weeds and loose leaves, one mesh made by our own workshop (wip/studio, fcar_grow.py), drawn on the car.
// fcar_growth.bin: "FCG1", UInt32 corners, UInt32 indices, 6 Float the box (least x y z, greatest x y z) in the car's own metres; then 16 bytes a corner:
// 3 UInt16 its place in the box, UInt8 how far the wind moves it, UInt8 its own beat, 2 Int8 which way it faces (octahedral), UInt8 its kind (0 moss, 1 its shoots,
// 2 stem, 3 leaf, 4 loose leaf), UInt8 how open it lies, 4 UInt8 colour (sRGB); then the indices as UInt32.
import Foundation
import Metal
import simd

final class FieldCarGrowth {
    let v, i, light: MTLBuffer, count: Int
    /// the corners once more as the car's own mesh has them, for the look at the sky; let go afterwards
    private(set) var plain: MTLBuffer?
    private(set) var box: [V4]

    init(_ gpu: GPU) throws {
        let d = try GPU.art("fcar_growth.bin"), head = 36
        let (n, m, lo, hi): (Int, Int, V3, V3) = try d.withUnsafeBytes { b in
            guard b.count > head, b.prefix(4).elementsEqual("FCG1".utf8) else { throw JourneyError(description: "fcar_growth.bin is not what it should be") }
            func f(_ k: Int) -> Float { b.loadUnaligned(fromByteOffset: 12 + k * 4, as: Float.self) }
            return (Int(b.loadUnaligned(fromByteOffset: 4, as: UInt32.self)), Int(b.loadUnaligned(fromByteOffset: 8, as: UInt32.self)), V3(f(0), f(1), f(2)), V3(f(3), f(4), f(5)))
        }
        guard d.count == head + n * 16 + m * 4 else { throw JourneyError(description: "fcar_growth.bin is cut short") }
        let dev = gpu.device, corners = dev.makeBuffer(length: n * 16, options: .storageModeShared)!, list = dev.makeBuffer(length: m * 4, options: .storageModeShared)!
        let p = dev.makeBuffer(length: n * MemoryLayout<FieldCarV>.stride, options: .storageModeShared)!, to = p.contents().bindMemory(to: FieldCarV.self, capacity: n)
        d.withUnsafeBytes { b in
            corners.contents().copyMemory(from: b.baseAddress! + head, byteCount: n * 16); list.contents().copyMemory(from: b.baseAddress! + head + n * 16, byteCount: m * 4)
            for k in 0..<n {
                let o = head + k * 16
                func u(_ j: Int) -> Float { Float(b.loadUnaligned(fromByteOffset: o + j * 2, as: UInt16.self)) / 65535 }
                let q = V2(Float(Int8(bitPattern: b[o + 8])), Float(Int8(bitPattern: b[o + 9]))) / 127; var e = V3(q.x, q.y, 1 - abs(q.x) - abs(q.y))
                if e.z < 0 { e = V3((1 - abs(q.y)) * (q.x >= 0 ? 1 : -1), (1 - abs(q.x)) * (q.y >= 0 ? 1 : -1), e.z) }
                to[k] = FieldCarV(at: V4(lo + (hi - lo) * V3(u(0), u(1), u(2)), 0), n: V4(simd_normalize(e), 0))
            }
        }
        v = corners; i = list; plain = p; count = m; light = dev.makeBuffer(length: n * 8, options: .storageModePrivate)!; box = [V4(lo, 0), V4(hi - lo, 0)]
    }
    func lit() { plain = nil }
}
