// Clawper — the air the pointer and the windows push around (see shaders/07_stir.metal): a small fluid on a 256 x 144
// grid. It runs only while something moves and for a few seconds after; then just the wiped parts close (about a minute).
import Metal
import simd

final class Stir {
    static let bufIndex = 13, flowIndex = 13, dyeIndex = 14, lensIndex = 15
    private let gpu: GPU
    let desk: Desk
    private var flow: [MTLTexture] = [], press: [MTLTexture] = [], dye: [MTLTexture] = []
    private var cur = 0, curDye = 0
    private let foldPSO, lensPSO: MTLComputePipelineState
    private let zeroPSO, pushPSO, divPSO, solvePSO, flowPSO, dyePSO, restPSO: MTLComputePipelineState
    private let still: MTLTexture
    /// Under water the view bends where the water moves: set by the engine for places that want it (Stop.waterBend).
    var bends = false
    /// where the view bends less (see StirU in 07_stir): set by a place each frame it wants it, forgotten after each use
    var spare = V4()
    private var fold: [MTLTexture] = [], curFold = 0, folded = false
    /// how far the view is bent where, and the light on the folds (nil when nothing moves)
    private(set) var lens: MTLTexture?
    private var due: Float = 0, moving = false, closing = false
    private var frame = DeskU()
    /// how far the pointer has moved (heights): it leaves a curl every so often on its way
    private var travelled: Float = 0

    private struct StirU {
        var size = V4(), point = V4(), push = V4(), point2 = V4(), push2 = V4(), fade = V4(), spare = V4(), info = V4()
        var rects = DeskU().rects, moves = DeskU().moves
    }

    init(gpu: GPU, desk: Desk) throws {
        self.gpu = gpu; self.desk = desk
        func k(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        zeroPSO = try k("stir_zero")
        pushPSO = try k("stir_push"); divPSO = try k("stir_div"); solvePSO = try k("stir_solve")
        flowPSO = try k("stir_flow"); dyePSO = try k("stir_dye"); restPSO = try k("stir_rest")
        foldPSO = try k("stir_fold"); lensPSO = try k("stir_lens")
        still = gpu.tex(1, 1, .rg16Float, [.shaderRead], .shared)
        still.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt32(0)], bytesPerRow: 4)
    }

    /// Time passed; the work itself waits for the next frame drawn (encode).
    func step(dt: Float) { due = min(due + dt, 1.0 / 20) }

    /// Moves the air on, once per step however many screens there are.
    func encode(_ cmd: MTLCommandBuffer) {
        guard due > 0 else { return }
        let dt = due
        due = 0
        guard desk.alive else {
            if moving { moving = false; closing = true }
            lens = nil; folded = false
            if closing && (desk.calm > 90 || !desk.on) { closing = false }
            if closing { rest(cmd, dt) }
            return
        }
        if flow.isEmpty {
            flow = (0..<2).map { _ in gpu.tex(256, 144, .rg16Float, [.shaderRead, .shaderWrite], .private) }
            press = (0..<2).map { _ in gpu.tex(256, 144, .rg16Float, [.shaderRead, .shaderWrite], .private) }
            dye = (0..<2).map { _ in gpu.tex(512, 288, .rg16Float, [.shaderRead, .shaderWrite], .private) }
        }
        if !moving {                       // start from rest
            for t in closing ? flow : flow + dye { clear(cmd, t) }
            moving = true; closing = false
        }
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        var u = StirU()
        let v = desk.pointerVel
        u.size = V4(256, 144, dt, desk.aspect)
        u.point = V4(desk.pointer.x, desk.pointer.y, desk.pointerBefore.x, desk.pointerBefore.y)
        u.push = V4(v.x, v.y, desk.over * min(1, simd_length(v) * 3), 0.05)
        let gone = desk.pointer - desk.pointerBefore
        travelled = (travelled + simd_length(V2(gone.x * desk.aspect, gone.y))).truncatingRemainder(dividingBy: 84)
        let w = desk.swish
        u.point2 = V4(w.at.x, w.at.y, w.before.x, w.before.y)
        u.push2 = V4(w.vel.x, w.vel.y, w.force > 0.5 ? min(1, simd_length(w.vel) * 2) * 0.8 : 0, 0.055)
        u.fade = V4(expf(-dt * 0.8), expf(-dt * 0.55), expf(-dt * 0.03), 3)
        let d = desk.uniforms(screen: V2(), time: 0)
        u.info = V4(d.info.x, desk.time.truncatingRemainder(dividingBy: 1000), max(0, 1 - max(0, desk.calm - 1) / 2), travelled); u.rects = d.rects; u.moves = d.moves
        u.spare = spare; spare = V4()
        func run(_ p: MTLComputePipelineState, _ t: [MTLTexture]) {
            c.setComputePipelineState(p)
            for (i, x) in t.enumerated() { c.setTexture(x, index: i) }
            let o = t[t.count - 1]
            c.dispatchThreads(MTLSize(width: o.width, height: o.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        c.setBytes(&u, length: MemoryLayout<StirU>.stride, index: 0)
        run(pushPSO, [flow[cur], flow[1 - cur]])
        run(divPSO, [flow[1 - cur], press[0]])
        for i in 0..<14 { run(solvePSO, [press[i % 2], press[1 - i % 2]]) }
        run(flowPSO, [flow[1 - cur], press[0], flow[cur]])
        run(dyePSO, [dye[curDye], flow[cur], dye[1 - curDye]])
        curDye = 1 - curDye
        let bending = bends && desk.calm < 3        // (by then the view is still again)
        if bending { folds(c, run, fresh: !folded) } else { lens = nil }
        folded = bending
        c.endEncoding()
    }
    /// The folds in moving water: carried along by it, and turned into the bend of the view.
    private func folds(_ c: MTLComputeCommandEncoder, _ run: (MTLComputePipelineState, [MTLTexture]) -> Void, fresh: Bool) {
        if fold.isEmpty {
            fold = (0..<2).map { _ in gpu.tex(512, 288, .r16Float, [.shaderRead, .shaderWrite], .private) }
            fold.append(gpu.tex(512, 288, .rgba16Float, [.shaderRead, .shaderWrite], .private))
        }
        if fresh { run(zeroPSO, [fold[curFold]]) }
        run(foldPSO, [fold[curFold], flow[cur], dye[curDye], fold[1 - curFold]])
        curFold = 1 - curFold
        run(lensPSO, [fold[curFold], fold[2]])
        lens = fold[2]
    }
    /// Forgets everything that moved (tests start each picture afresh).
    func reset() { moving = false; closing = false; due = 0; lens = nil; folded = false }

    private func rest(_ cmd: MTLCommandBuffer, _ dt: Float) {
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        var u = StirU()
        u.size.z = dt
        u.fade = V4(0, expf(-dt * 0.55), expf(-dt * 0.03), 0)
        c.setComputePipelineState(restPSO)
        c.setTexture(dye[curDye], index: 0); c.setTexture(dye[1 - curDye], index: 1)
        c.setBytes(&u, length: MemoryLayout<StirU>.stride, index: 0)
        c.dispatchThreads(MTLSize(width: 512, height: 288, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        curDye = 1 - curDye
        c.endEncoding()
    }
    private func clear(_ cmd: MTLCommandBuffer, _ t: MTLTexture) {
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        c.setComputePipelineState(zeroPSO)
        c.setTexture(t, index: 0)
        c.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        c.endEncoding()
    }

    /// What this screen's shaders will be told about the desktop.
    func prepare(screen: V2, time: Float) { frame = desk.uniforms(screen: screen, time: time) }
    func bind(_ e: MTLRenderCommandEncoder) {
        let f = moving ? flow[cur] : still, d = moving || closing ? dye[curDye] : still
        e.setVertexBytes(&frame, length: MemoryLayout<DeskU>.stride, index: Stir.bufIndex)
        e.setFragmentBytes(&frame, length: MemoryLayout<DeskU>.stride, index: Stir.bufIndex)
        e.setVertexTexture(f, index: Stir.flowIndex); e.setFragmentTexture(f, index: Stir.flowIndex)
        e.setVertexTexture(d, index: Stir.dyeIndex); e.setFragmentTexture(d, index: Stir.dyeIndex)
    }
    /// for the finishing pass (composite_bend_fs)
    func bindLens(_ e: MTLRenderCommandEncoder) {
        e.setFragmentBytes(&frame, length: MemoryLayout<DeskU>.stride, index: Stir.bufIndex)
        e.setFragmentTexture(lens ?? still, index: Stir.lensIndex)
    }
    func bind(_ e: MTLComputeCommandEncoder) {
        e.setBytes(&frame, length: MemoryLayout<DeskU>.stride, index: Stir.bufIndex)
        e.setTexture(moving ? flow[cur] : still, index: Stir.flowIndex)
        e.setTexture(moving || closing ? dye[curDye] : still, index: Stir.dyeIndex)
    }
}
