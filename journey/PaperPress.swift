// Clawper — the press for Paper Valley: turns drawings (PaperPen, plain CoreGraphics) into cut paper the GPU can show at
// any size with sharp edges. Each drawing is rasterised once, large, on a page; the GPU then works out for every texel how
// far it is from the cut edge (shaders/65_paper.metal). A second page, half as fine, holds how light or dark the paper is.
// The page is also sorted into cells of 32 texels: cells that are all paper are drawn as plain solid quads, cells with an
// edge in them are blended, and empty ones are never drawn at all.
import CoreGraphics
import Foundation
import Metal
import simd

/// One drawing for the press. Its box is in art units (half the height of the screen is 1; x right, y up).
struct PaperDrawing {
    var box: CGRect
    /// the point it is placed and turned by
    var pin = V2()
    /// a whole sheet: it carries on past the box on all sides, so the box's border is not a cut; below the box it is plain
    /// paper down to `floor`, which needs no drawing
    var sheet = false
    var floor: Float = -3
    /// texels to an art unit, as a share of the full 1 texel to a 4K pixel
    var fine: Float = 1
    let draw: (PaperPen) -> Void
}

/// Where a finished drawing is on the pages, and its cells (left, top, right, bottom in texels from the pin).
struct PaperCut {
    /// the last row of texels of a sheet: below it the paper goes on as it is there
    var last: Float = 1e6
    var page = 0
    var pin = V2()
    var perUnit: Float = 1
    var whole: [SIMD4<Int16>] = [], edge: [SIMD4<Int16>] = []
    /// how far it is solid to the right of its pin, and how far any of it is from there (of a sheet: to either side; art units)
    var reach: Float = 0, radius: Float = 0
}

final class PaperPress {
    static let side = 4096, cell = 32, pad = 16
    /// Core Graphics leaves a faint line where the edge of a big piece crosses paper that is already there. Nothing is ever cut
    /// finer than two texels, so a gap that misses about one texel of ink with paper on both sides is such a line: fill it.
    private static func mend(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ row: Int) {
        for y in 1..<(h - 4) {
            var x = 1
            while x < w - 4 {
                let q = p + y * row + x
                if x + 8 < w {       // most of a page is all paper or none
                    let eight = UnsafeRawPointer(q).loadUnaligned(as: UInt64.self)
                    if eight == 0 || eight == .max { x += 8; continue }
                }
                if q[0] != 0 && q[0] != 255 {
                    for step in [row, 1] where q[-step] == 255 {
                        var n = 0, missing = 0
                        while n < 4 && q[n * step] != 255 { missing += 255 - Int(q[n * step]); n += 1 }
                        if n < 4 && missing < 280 { for i in 0..<n { q[i * step] = 255 }; break }
                    }
                }
                x += 1
            }
        }
    }
    /// ink from here on is paper: an outline drawn over paper that is already there can leave it a hair short of full
    private static let full: UInt8 = 244
    private let gpu: GPU
    private let edgesPSO, jumpPSO, distancePSO, lacePSO, fibresPSO: MTLComputePipelineState
    /// distance to the cut edge, how much of each spot is paper, and how light or dark the paper is
    private(set) var pages: MTLTexture?, lace: MTLTexture?, tones: MTLTexture?
    let grain: MTLTexture
    /// texels to an art unit
    let perUnit: Float
    static let maxPages = 4

    private struct PressU { var from = SIMD2<Int32>(), size = SIMD2<Int32>(); var stride: Int32 = 0, page: Int32 = 0, step: Int32 = 0, pad: Int32 = 0 }

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        func k(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        edgesPSO = try k("paper_edges"); jumpPSO = try k("paper_jump"); distancePSO = try k("paper_distance")
        lacePSO = try k("paper_lace"); fibresPSO = try k("paper_fibres")
        perUnit = quality == .low ? 540 : quality == .med ? 810 : 1068
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1024, height: 1024, mipmapped: true)
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        grain = gpu.device.makeTexture(descriptor: d)!
        makeGrain()
    }

    // ------------------------------------------------------------------ the paper's own fibres
    private func makeGrain() {
        let n = 1024
        guard let buf = gpu.device.makeBuffer(length: n * n, options: .storageModeShared),
              let c = CGContext(data: buf.contents(), width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        c.setLineCap(.round)
        var r = Rng(91)
        for _ in 0..<5200 {
            let x = CGFloat(r.next()) * CGFloat(n), y = CGFloat(r.next()) * CGFloat(n), a = CGFloat(r.next() * 6.2832)
            let len = CGFloat(r.range(10, 58)), bow = CGFloat(r.range(-0.45, 0.45)) * len
            let dx = cos(a) * len, dy = sin(a) * len
            c.setLineWidth(CGFloat(r.range(0.8, 2.1)))
            c.setStrokeColor(gray: CGFloat(r.range(0.25, 1)), alpha: CGFloat(r.range(0.25, 0.7)))
            // repeated over the borders, so the texture tiles
            for ox in [-n, 0, n] where x + CGFloat(ox) > -70 && x + CGFloat(ox) < CGFloat(n + 70) {
                for oy in [-n, 0, n] where y + CGFloat(oy) > -70 && y + CGFloat(oy) < CGFloat(n + 70) {
                    let p = CGPoint(x: x + CGFloat(ox) - dx / 2, y: y + CGFloat(oy) - dy / 2)
                    c.move(to: p)
                    c.addQuadCurve(to: CGPoint(x: p.x + dx, y: p.y + dy), control: CGPoint(x: p.x + dx / 2 - sin(a) * bow, y: p.y + dy / 2 + cos(a) * bow))
                    c.strokePath()
                }
            }
        }
        gpu.once("paper fibres") { cmd, _ in
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            e.setComputePipelineState(fibresPSO)
            e.setBuffer(buf, offset: 0, index: 0)
            e.setTexture(grain, index: 0)
            run(e, n, n)
            e.endEncoding()
            if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: grain); b.endEncoding() }
        }
    }

    private func run(_ e: MTLComputeCommandEncoder, _ w: Int, _ h: Int) {
        e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    // ------------------------------------------------------------------ drawing, sorting into cells, pressing
    /// Takes about half a second for the whole valley: call it off the main thread.
    func press(_ list: [PaperDrawing]) -> [PaperCut] {
        let side = PaperPress.side, pad = PaperPress.pad
        var cuts = [PaperCut](repeating: PaperCut(), count: list.count)
        var spots = [(page: Int, x: Int, y: Int, w: Int, h: Int)](repeating: (0, 0, 0, 0, 0), count: list.count)
        // lay the drawings out on the pages in rows, the tallest first
        var rows: [(page: Int, y: Int, h: Int, x: Int)] = [], used = [0]
        let sizes = list.map { d -> (Int, Int) in
            let k = CGFloat(perUnit * d.fine)
            // whole blocks of 4, so the coarser pages line up
            func size(_ v: CGFloat) -> Int { min(side, (Int((v * k).rounded(.up)) + pad * 2 + 3) & ~3) }
            return (size(d.box.width), size(d.box.height))
        }
        for i in list.indices.sorted(by: { sizes[$0].1 > sizes[$1].1 }) {
            let (w, h) = sizes[i]
            if let r = rows.indices.first(where: { rows[$0].x + w <= side && rows[$0].h >= h && rows[$0].h < h * 2 + 64 }) {
                spots[i] = (rows[r].page, rows[r].x, rows[r].y, w, h)
                rows[r].x += w
            } else {
                var p = used.indices.first { used[$0] + h <= side } ?? used.count
                if p == used.count { used.append(0) }
                if p >= PaperPress.maxPages { NSLog("Clawper: the paper valley needs more pages"); p = PaperPress.maxPages - 1; used[p] = 0 }
                spots[i] = (p, 0, used[p], w, h)
                rows.append((p, used[p], h, w))
                used[p] += h
            }
        }
        let n = min(used.count, PaperPress.maxPages)
        if pages == nil || pages!.arrayLength < n {
            func made(_ s: Int, _ levels: Int) -> MTLTexture {
                let d = MTLTextureDescriptor()
                d.textureType = .type2DArray; d.pixelFormat = .r8Unorm
                d.width = s; d.height = s; d.arrayLength = n; d.mipmapLevelCount = levels
                d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
                return gpu.device.makeTexture(descriptor: d)!
            }
            pages = made(side, 4); lace = made(side / 4, 6); tones = made(side / 2, 5)
        }
        let half = side / 2
        guard let pages, let lace, let tones, let ink = gpu.device.makeBuffer(length: side * side * n, options: .storageModeShared),
              let shade = gpu.device.makeBuffer(length: half * half * n, options: .storageModeShared) else { return cuts }
        memset(ink.contents(), 0, side * side * n)
        memset(shade.contents(), 128, half * half * n)
        // several drawings at once, each straight into its own part of a page
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let d = list[i], s = spots[i], k = perUnit * d.fine
            let base = ink.contents() + s.page * side * side + s.y * side + s.x
            let under = shade.contents() + s.page * half * half + s.y / 2 * half + s.x / 2
            guard let c = CGContext(data: base, width: s.w, height: s.h, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                  let t = CGContext(data: under, width: s.w / 2, height: s.h / 2, bitsPerComponent: 8, bytesPerRow: half,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            // the pin lands on a whole texel, so cells can be counted from it
            let px = (Float(pad) + (d.pin.x - Float(d.box.minX)) * k).rounded(), py = (Float(pad) + (Float(d.box.maxY) - d.pin.y) * k).rounded()
            t.scaleBy(x: 0.5, y: 0.5)
            for x in [c, t] {
                x.translateBy(x: CGFloat(px), y: CGFloat(Float(s.h) - py))
                x.scaleBy(x: CGFloat(k), y: CGFloat(k))
                x.translateBy(x: CGFloat(-d.pin.x), y: CGFloat(-d.pin.y))
            }
            d.draw(PaperPen(c, tone: t, texel: 1 / k))
            PaperPress.mend(base.assumingMemoryBound(to: UInt8.self), s.w, s.h, side)
            var cut = PaperPress.sort(base.assumingMemoryBound(to: UInt8.self), s.w, s.h, side, pin: (Int(px), Int(py)), trim: d.sheet ? pad : pad / 2)
            cut.page = s.page
            cut.pin = V2(Float(s.x) + px, Float(s.y) + py)
            cut.perUnit = k
            cut.reach = Float(cut.whole.map(\.z).max() ?? 0) / k
            if d.sheet, Float(d.box.minY) > d.floor {
                // straight down from the last row, wherever that is paper: long solid pieces, and cells where an edge runs down
                let y = Int16(s.h - pad - Int(py)), foot = Int16(min(32000, (d.pin.y - d.floor) * k)), row = base.assumingMemoryBound(to: UInt8.self) + (s.h - pad - 1) * side
                var from = -1
                for x in stride(from: pad, to: s.w - pad, by: PaperPress.cell) {
                    let e = min(s.w - pad, x + PaperPress.cell)
                    var a: UInt8 = 255, b: UInt8 = 0
                    for i in (x - 8)..<(e + 8) { a = min(a, row[i]); b = max(b, row[i]) }
                    if a >= PaperPress.full { if from < 0 { from = x } } else {
                        if from >= 0 { cut.whole.append(SIMD4(Int16(from - Int(px)), y, Int16(x - Int(px)), foot)); from = -1 }
                        if b > 0 { cut.edge.append(SIMD4(Int16(x - Int(px)), y, Int16(e - Int(px)), foot)) }
                    }
                }
                if from >= 0 { cut.whole.append(SIMD4(Int16(from - Int(px)), y, Int16(s.w - pad - Int(px)), foot)) }
                cut.last = Float(s.y + s.h - pad)
            }
            for b in cut.whole + cut.edge {
                let x = Float(max(abs(Int(b.x)), abs(Int(b.z)))), y = d.sheet ? 0 : Float(max(abs(Int(b.y)), abs(Int(b.w))))
                cut.radius = max(cut.radius, (x * x + y * y).squareRoot() / k)
            }
            lock.lock(); cuts[i] = cut; lock.unlock()
        }
        // distances, a block at a time so no frame of the journey has to wait long for the GPU
        let core = 1024, m = 16, b = core + m * 2
        let seedA = gpu.tex(b, b, .rg8Sint, [.shaderRead, .shaderWrite], .private), seedB = gpu.tex(b, b, .rg8Sint, [.shaderRead, .shaderWrite], .private)
        let edge = gpu.tex(b, b, .rgba8Snorm, [.shaderRead, .shaderWrite], .private)
        var blocks: [(p: Int, bx: Int, by: Int)] = []
        for p in 0..<n { for by in 0..<(side / core) where by * core < used[p] { for bx in 0..<(side / core) { blocks.append((p, bx, by)) } } }
        gpu.once("paper press", pieces: blocks.count, gentle: true) { cmd, k in
            let (p, bx, by) = blocks[k]
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            e.setBuffer(ink, offset: p * side * side, index: 0)
            var u = PressU(from: SIMD2(Int32(bx * core - m), Int32(by * core - m)), size: SIMD2(Int32(core), Int32(core)), stride: Int32(side), page: Int32(p), step: 0, pad: Int32(m))
            func pass(_ pso: MTLComputePipelineState, _ t: [MTLTexture], _ s: Int) {
                e.setComputePipelineState(pso)
                for (i, x) in t.enumerated() { e.setTexture(x, index: i) }
                e.setBytes(&u, length: MemoryLayout<PressU>.stride, index: 1)
                run(e, s, s)
            }
            pass(edgesPSO, [edge, seedA], b)
            var a = seedA, z = seedB
            for step: Int32 in [8, 4, 2, 1, 1] { u.step = step; pass(jumpPSO, [a, z, edge], b); swap(&a, &z) }
            pass(distancePSO, [a, edge, pages], core)
            e.endEncoding()
        }
        gpu.once("paper lace", pieces: n, gentle: true) { cmd, p in
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            e.setComputePipelineState(lacePSO)
            var u = PressU(stride: Int32(side), page: Int32(p))
            e.setBuffer(ink, offset: p * side * side, index: 0)
            e.setBytes(&u, length: MemoryLayout<PressU>.stride, index: 1)
            e.setTexture(lace, index: 0)
            run(e, side / 4, side / 4)
            e.endEncoding()
        }
        gpu.once("paper pages", gentle: true) { cmd, _ in
            if let bl = cmd.makeBlitCommandEncoder() {
                for p in 0..<n {
                    bl.copy(from: shade, sourceOffset: p * half * half, sourceBytesPerRow: half, sourceBytesPerImage: half * half, sourceSize: MTLSize(width: half, height: half, depth: 1),
                            to: tones, destinationSlice: p, destinationLevel: 0, destinationOrigin: MTLOrigin())
                }
                for t in [pages, lace, tones] { bl.generateMipmaps(for: t) }
                bl.endEncoding()
            }
        }
        return cuts
    }

    /// Which cells of a drawing are all paper, and which have an edge in them or within 8 texels.
    private static func sort(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ stride: Int, pin: (Int, Int), trim: Int) -> PaperCut {
        let q = 8, bw = (w + q - 1) / q, bh = (h + q - 1) / q
        // the least and the most paper in blocks of 8
        var lo = [UInt8](repeating: 0, count: bw * bh), hi = [UInt8](repeating: 0, count: bw * bh)
        for by in 0..<bh {
            for bx in 0..<bw {
                var a: UInt8 = 255, b: UInt8 = 0
                for y in (by * q)..<min(h, by * q + q) {
                    let row = p + y * stride
                    if bx * q + 8 <= w {
                        let v = UnsafeRawPointer(row + bx * q).loadUnaligned(as: SIMD8<UInt8>.self)
                        a = min(a, v.min()); b = max(b, v.max())
                    } else { for x in (bx * q)..<w { a = min(a, row[x]); b = max(b, row[x]) } }
                }
                lo[by * bw + bx] = a; hi[by * bw + bx] = b
            }
        }
        var out = PaperCut()
        let c = PaperPress.cell, k = c / q
        for cy in 0...((h - 1) / c) {
            for cx in 0...((w - 1) / c) {
                let x0 = max(trim, cx * c), y0 = max(trim, cy * c), x1 = min(w - trim, cx * c + c), y1 = min(h - trim, cy * c + c)
                guard x1 > x0, y1 > y0 else { continue }
                var a: UInt8 = 255, b: UInt8 = 0
                for by in max(0, cy * k - 1)...min(bh - 1, cy * k + k) {
                    for bx in max(0, cx * k - 1)...min(bw - 1, cx * k + k) { a = min(a, lo[by * bw + bx]); b = max(b, hi[by * bw + bx]) }
                }
                if b == 0 { continue }
                let box = SIMD4<Int16>(Int16(x0 - pin.0), Int16(y0 - pin.1), Int16(x1 - pin.0), Int16(y1 - pin.1))
                if a >= full { out.whole.append(box) } else { out.edge.append(box) }
            }
        }
        return out
    }
}
