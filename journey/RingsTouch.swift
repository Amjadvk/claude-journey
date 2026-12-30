// Clawper — what the pointer and the windows do to the ice of the rings. The pointer drawn over the ice pushes the pieces it meets: they drift off,
// turn, knock against their neighbours, and the planet's pull brings them back to their lane within some ten seconds. A window that is dragged sends
// a slow swell through the sheet. Nothing here runs while nobody touches anything.
import Foundation
import Metal
import simd

/// struct RingsPush in the shaders.
struct RingsPush { var off = V4(), turn = V4(0, 0, 0, 1) }

final class RingsTouch {
    static let most = 600
    private struct Piece { var home: V3, r: Float, off = V3(), vel = V3(), spin = V3(), turn = V4(0, 0, 0, 1) }
    private var pieces: [Piece] = [], pairs: [(Int, Int)] = []
    private var buffers: [MTLBuffer] = [], turn = 0
    private var clock: Float = 0, was: V2?, still = 0, sinceSwell: Float = 9
    /// how many pieces have been pushed at all: none until the pointer meets the first
    private(set) var count = 0
    var buffer: MTLBuffer { buffers[turn] }
    /// the swells on their way: xy where they began, z how long ago (s), w how strong
    private(set) var swells = (V4(), V4(), V4())
    /// the pile, which nothing passes through
    private var pile = (at: V2(), r: Float(0))

    init(gpu: GPU) { buffers = (0..<4).map { _ in gpu.buf([RingsPush](repeating: RingsPush(), count: RingsTouch.most)) } }

    /// The pieces near enough to be pushed, in the order the shader has them.
    func settle(_ near: [V4], pile: (at: V2, r: Float)) {
        pieces = near.prefix(RingsTouch.most).map { Piece(home: V3($0.x, $0.y, $0.z), r: $0.w) }
        self.pile = pile
        pairs = []
        for i in pieces.indices { for j in (i + 1)..<max(i + 1, pieces.count) where simd_distance(pieces[i].home, pieces[j].home) < pieces[i].r + pieces[j].r + 0.7 { pairs.append((i, j)) } }
        count = 0; still = 0; was = nil; swells = (V4(), V4(), V4()); sinceSwell = 9
    }

    /// `hit` says where on the plane a spot of the main screen lies (nil: above the horizon).
    func step(dt: Float, desk: Desk, hit: (V2) -> V2?) {
        swells.0.z += dt; swells.1.z += dt; swells.2.z += dt; sinceSwell += dt
        for w in desk.windows where w.moving > 0.3 && simd_length(w.vel) > 0.08 && sinceSwell > 0.7 {
            // from its leading edge
            let c = V2((w.rect.x + w.rect.z) / 2, (w.rect.y + w.rect.w) / 2), lead = V2(abs(w.vel.x) > abs(w.vel.y) ? (w.vel.x > 0 ? w.rect.z : w.rect.x) : c.x, max(c.y, min(w.rect.w, 0.97)))
            guard let p = hit(lead) ?? hit(V2(lead.x, 0.85)) else { continue }
            swells = (V4(p.x, p.y, 0, min(1, 0.35 + simd_length(w.vel) * 0.6)), swells.0, swells.1)
            sinceSwell = 0
        }
        let here = desk.over > 0.3 ? hit(desk.pointer) : nil
        defer { was = here }
        var push = V2()
        if let a = was, let b = here, dt > 0 { push = (b - a) / dt; let l = simd_length(push); if l > 3 { push *= 3 / l } }
        let pushing = simd_length(push) > 0.05
        guard pushing || still > 0 else { return }
        if pushing { still = 4; count = pieces.count }
        clock = min(clock + dt, 0.1)
        let h: Float = 1 / 60
        while clock >= h {
            clock -= h
            advance(h, at: pushing ? here : nil, push)
        }
        if !pieces.contains(where: { simd_length_squared($0.vel) + simd_length_squared($0.spin) * 0.02 > 1e-6 || simd_length_squared($0.off) > 1e-5 }) { still -= 1 }
        turn = (turn + 1) % buffers.count
        let to = buffers[turn].contents().bindMemory(to: RingsPush.self, capacity: RingsTouch.most)
        for (i, p) in pieces.enumerated() { to[i] = RingsPush(off: V4(p.off, 0), turn: p.turn) }
    }

    private func advance(_ h: Float, at: V2?, _ push: V2) {
        let pull: Float = 0.62                                      // (the way back: neither fast nor swinging past)
        for i in pieces.indices {
            var p = pieces[i]
            if let at {
                let q = V2(p.home.x + p.off.x, p.home.z + p.off.z), d = q - at, wide = 0.26 + p.r, near = expf(-simd_length_squared(d) / (wide * wide))
                if near > 0.03 {
                    // small ones go with it, large ones hardly notice; what it meets off its middle is turned by it
                    let k = near * min(1, h * 14 / (1 + 260 * p.r * p.r * p.r)), out = d / max(simd_length(d), 0.02) * simd_length(push) * 0.35, to = V3(push.x + out.x, 0.12 * simd_length(push) * (p.home.y > 0 ? 1 : -1), push.y + out.y)
                    p.vel += (to * 0.8 - p.vel) * k
                    p.spin += simd_cross(V3(-d.x, 0.3 * p.r, -d.y) / wide, V3(push.x, 0, push.y)) * (k * 0.9 / (0.5 + 3 * p.r))
                }
            }
            p.vel += (-p.off * (pull * pull) - p.vel * (2 * pull)) * h
            p.off += p.vel * h
            p.spin *= 1 - 0.35 * h
            let w = simd_length(p.spin)
            if w > 1e-4 { p.turn = (simd_quatf(angle: w * h, axis: p.spin / w) * simd_quatf(vector: p.turn)).normalized.vector }
            // the pile stands in the way
            let o = V2(p.home.x + p.off.x, p.home.z + p.off.z) - pile.at, l = simd_length(o)
            if l < pile.r + p.r, l > 0.01 {
                let n = V3(o.x / l, 0, o.y / l), v = simd_dot(p.vel, n)
                p.off += n * (pile.r + p.r - l) * min(1, h * 12)
                if v < 0 { p.vel -= n * v * 1.4 }
            }
            pieces[i] = p
        }
        for (i, j) in pairs {
            let a = pieces[i], b = pieces[j]
            guard simd_length_squared(a.vel) + simd_length_squared(b.vel) > 1e-6 else { continue }
            let d = b.home + b.off - a.home - a.off, l = simd_length(d), gap = (a.r + b.r) * 0.92 - l
            guard gap > 0, l > 1e-3 else { continue }
            let n = d / l, ma = a.r * a.r * a.r, mb = b.r * b.r * b.r, sum = ma + mb, v = simd_dot(b.vel - a.vel, n)
            pieces[i].off -= n * (gap * mb / sum * 0.4); pieces[j].off += n * (gap * ma / sum * 0.4)
            guard v < 0 else { continue }
            let k = -v * 1.25
            pieces[i].vel -= n * (k * mb / sum); pieces[j].vel += n * (k * ma / sum)
            let slide = simd_cross(n, b.vel - a.vel) * 0.5
            pieces[i].spin += slide * (mb / sum) / max(a.r, 0.06) * 0.3; pieces[j].spin += slide * (ma / sum) / max(b.r, 0.06) * 0.3
        }
    }
}
