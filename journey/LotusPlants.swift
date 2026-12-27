// Clawper — Koi Pond: where the lotus grows, and how it moves. Every leaf and flower is a small weight on a springy stem: the breeze, the pointer passing by
// and drops of rain push it, and it swings back. Those on the water ride on the waves.
import Metal
import simd

struct LotusLeafI { var at = V4(), lean = V4(), look = V4(), root = V4(), near = SIMD4<UInt32>() }
struct LotusBloomI { var at = V4(), lean = V4(), look = V4(), near = SIMD4<UInt32>() }
struct LotusBitI { var at = V4(), turn = V4(), col = V4() }

final class LotusPlants {
    private struct Sprout {
        var home = V3(), radius: Float = 0.3, root = V3(), seed: Float = 0, yaw: Float = 0
        var lean = V2(), sway = V2(), vel = V2()          // how it stands at rest, and how far it is pushed from there (m, at the top)
        var kind: Float = 0, funnel: Float = 0.2, hue: Float = 0, age: Float = 0, probe = -1
        var bud: Float = 0, white: Float = 0              // flowers: how far this one opens by day
        var load: Float = 0                               // water lying on it (0…1), for the rain
        var tall: Float { max(home.y, 0) }
    }
    private var leaves: [Sprout] = [], blooms: [Sprout] = []
    /// drops lying on the leaves: which leaf, where on it (radii), how fast, how big (m)
    private struct Bead { var leaf = 0, p = V2(), v = V2(), size: Float = 0.006, fall: V3?, pos = V3() }
    private var beads: [Bead] = []
    private(set) var leafCount = 0, floatCount = 0, bloomCount = 0, beadCount = 0
    let leafRing, bloomRing, beadRing: LotusRing
    private var rng = Rng(3)
    var splash: ((V2, Float, Float) -> Void)?
    static let mostBeads = 260

    init(gpu: GPU) {
        leafRing = LotusRing(gpu, bytes: 128 * MemoryLayout<LotusLeafI>.stride); bloomRing = LotusRing(gpu, bytes: 24 * MemoryLayout<LotusBloomI>.stride); beadRing = LotusRing(gpu, bytes: LotusPlants.mostBeads * 48)
    }

    /// Where everything grows this visit.
    func grow(_ visit: Visit, aim: Float) {
        rng = Rng(visit.seed &+ 301)
        leaves = []; blooms = []; beads = []
        // clumps: middle, how far they spread, how many leaves stand, lie, and flower
        let shift = (visit.r(41) - 0.5) * 0.4 + 0.6 * aim
        // (one of four ways the lilies have grown: close by on the right; further out, with more on the left; in the middle distance; a few on both sides and much open water)
        let far: [(V2, V2, Int, Int, Int)] = [(V2(7.2, -7.3), V2(1.8, 1.0), 9, 6, 2)]
        let clumps: [(V2, V2, Int, Int, Int)] = [[
            (V2(3.05 + shift, -3.55), V2(0.85, 0.75), 9, 5, 3), (V2(4.4, -5.4), V2(1.2, 0.9), 12, 6, 3),
            (V2(-4.3 + shift, -6.2), V2(1.0, 0.7), 7, 6, 2), (V2(1.7 + shift * 1.6, -7.0), V2(0.9, 0.5), 5, 6, 1)],
            [(V2(3.75 + shift, -4.75), V2(1.0, 0.8), 10, 6, 3), (V2(-3.55 + shift, -4.55), V2(0.75, 0.75), 9, 5, 3), (V2(5.6, -6.4), V2(1.2, 0.8), 8, 5, 2), (V2(-0.6 + shift * 1.6, -7.6), V2(1.1, 0.4), 5, 6, 1)],
            [(V2(2.35 + shift, -5.15), V2(1.05, 0.6), 11, 6, 3), (V2(4.35 + shift, -4.2), V2(0.8, 0.8), 7, 5, 2), (V2(-3.9 + shift, -7.2), V2(1.4, 0.6), 9, 6, 2), (V2(-5.0, -5.0), V2(0.6, 0.9), 6, 4, 1)],
            [(V2(3.25 + shift, -3.35), V2(0.55, 0.55), 6, 6, 2), (V2(-3.2 + shift, -5.7), V2(0.9, 0.6), 9, 6, 3), (V2(4.9, -7.2), V2(1.5, 0.7), 10, 6, 2), (V2(-5.2, -7.4), V2(0.8, 0.8), 6, 4, 1)]][Int(visit.r(42) * 3.999)] + far
        for (c, spread, up, flat, fl) in clumps {
            func spot(_ apart: Float, _ list: [Sprout]) -> V2 {
                var best = c, most: Float = -1
                for _ in 0..<14 {
                    let a = rng.range(0, 2 * .pi), r = rng.next().squareRoot(), p = c + V2(cosf(a), sinf(a)) * r * spread
                    let near = list.map { simd_distance(V2($0.home.x, $0.home.z), p) - $0.radius * apart }.min() ?? 9
                    if near > most { most = near; best = p }
                }
                return best
            }
            var mine: [Sprout] = []
            for i in 0..<up {
                var s = Sprout()
                let p = spot(0.5, mine), high = 0.24 + 0.62 * powf(rng.next(), 0.8) + (i < 2 ? 0.12 : 0)
                s.home = V3(p.x, high * (0.75 + 0.25 * min(1, -p.y / 5)), p.y); s.radius = rng.range(0.19, 0.31)
                s.root = V3(p.x + rng.range(-0.12, 0.12), -lotusDepth(p), p.y + rng.range(-0.12, 0.12))
                s.lean = V2(rng.range(-0.30, 0.30), rng.range(-0.40, 0.08)); s.funnel = rng.range(0.02, 0.36); s.hue = rng.next(); s.age = rng.next() < 0.14 ? rng.range(0.4, 0.9) : 0
                s.seed = rng.next(); s.yaw = rng.range(0, 6.28)
                mine.append(s)
            }
            var low: [Sprout] = []
            for _ in 0..<flat {
                var s = Sprout()
                let p = spot(1.1, low)
                s.home = V3(p.x, 0.004, p.y); s.radius = rng.range(0.14, 0.27); s.kind = 1; s.root = V3(p.x + 0.05, -lotusDepth(p), p.y)
                s.funnel = rng.range(-0.3, 0.6); s.hue = rng.next(); s.age = rng.next() < 0.25 ? 0.6 : 0; s.seed = rng.next(); s.yaw = rng.range(0, 6.28)
                low.append(s)
            }
            for _ in 0..<fl {
                var s = Sprout()
                let p = spot(0.25, mine)
                s.home = V3(p.x, rng.range(0.52, 0.92), p.y); s.radius = rng.range(0.125, 0.165); s.root = V3(p.x, -lotusDepth(p), p.y); s.lean = V2(rng.range(-0.16, 0.16), rng.range(-0.05, 0.30))
                s.seed = rng.next(); s.yaw = rng.range(0, 6.28); s.bud = rng.next() < 0.62 ? rng.range(0.72, 1.0) : rng.range(0, 0.22); s.white = rng.next() < 0.3 ? rng.range(0.6, 1) : rng.range(0, 0.35)
                if s.bud < 0.5 { s.white *= 0.55 }                // (a bud all white is only a ball)
                blooms.append(s)
            }
            leaves += mine + low
        }
        // one flower always stands open where it is seen best
        let c = clumps[0].0
        blooms[0].home = V3(c.x - 0.50, 0.66, c.y + 0.30); blooms[0].root = V3(c.x - 0.45, -lotusDepth(c), c.y + 0.25); blooms[0].bud = 0.95; blooms[0].radius = 0.17; blooms[0].lean = V2(-0.10, 0.28); blooms[0].white = 0.15
        blooms[1].home = V3(c.x + 0.20, 0.86, c.y - 0.15); blooms[1].bud = 0.10; blooms[1].radius = 0.15
        // and a few lone leaves on open water
        for (x, z, r) in [(Float(0.55), Float(-5.3), Float(0.19)), (0.95, -5.05, 0.14), (-2.5, -4.3, 0.20), (-2.15, -4.65, 0.15), (2.0, -2.5, 0.17)] {
            var s = Sprout(); let p = V2(x + shift, z)
            s.home = V3(p.x, 0.004, p.y); s.radius = r; s.kind = 1; s.root = V3(p.x + 0.1, -lotusDepth(p), p.y); s.funnel = rng.range(-0.2, 0.4); s.hue = rng.next(); s.seed = rng.next(); s.yaw = rng.range(0, 6.28)
            leaves.append(s)
        }
        do {
            var s = Sprout(); let p = V2(1.02 + shift * 0.5, -3.45)
            s.home = V3(p.x, 0.004, p.y); s.radius = 0.20; s.kind = 1; s.root = V3(p.x + 0.1, -lotusDepth(p), p.y); s.funnel = -0.35; s.hue = 0.7; s.seed = rng.next(); s.yaw = rng.range(0, 6.28)
            leaves.append(s); pad = V3(p.x, 0.012, p.y)
        }
        leaves.sort { $0.kind == $1.kind ? $0.home.z > $1.home.z : $0.kind < $1.kind }
        floatCount = leaves.filter { $0.kind == 1 }.count
    }

    /// `wind`: how hard it blows. `brush`: how the pointer moves the air at a spot in the world (m/s, x and z).
    func step(_ dt0: Float, t: Float, wind: Float, wet: Float, dew: Float, brush: (V3) -> V2) {
        let dt = min(dt0, 0.05)
        guard dt > 0 else { return }
        func swing(_ s: inout Sprout, _ stiff: Float) {
            guard s.kind == 0 else { return }
            let ph = s.seed * 40, breeze = V2(sinf(t * 0.7 + s.home.x * 0.6 + ph * 0.02) + 0.5 * sinf(t * 1.9 + ph), 0.6 * sinf(t * 0.83 + s.home.z * 0.8 + ph)) * (0.10 + 0.30 * wind) * s.tall
            let push = breeze + brush(s.home) * 1.6
            s.vel += (push - s.sway * stiff - s.vel * 1.5) * dt
            s.sway += s.vel * dt
            let l = simd_length(s.sway), most = 0.30 * s.tall + 0.02
            if l > most { s.sway *= most / l }
        }
        for i in leaves.indices { swing(&leaves[i], 15 / (0.4 + leaves[i].tall)) }
        for i in blooms.indices { swing(&blooms[i], 12 / (0.4 + blooms[i].tall)) }
        rainBeads(dt, wet: wet, dew: dew)
    }

    // ---- water does not wet a lotus leaf: it lies on it in beads, which run to the lowest point, together, and over the edge
    private func low(_ l: Sprout) -> V2 {                 // the pull on a bead at rest in the funnel: down the slope of the whole leaf
        let s = l.lean + l.sway * 0.9 / max(l.tall, 0.2)
        let c = cosf(l.yaw), n = sinf(l.yaw)
        return V2(s.x * c + s.y * n, -s.x * n + s.y * c)
    }
    private func rainBeads(_ dt: Float, wet: Float, dew: Float) {
        let near = leaves.indices.filter { leaves[$0].home.z > -4.9 }
        guard !near.isEmpty else { return }
        let want = Int(max(wet, dew * 0.55) * 210)
        var spare = beads.count < want ? min(want - beads.count, wet > 0 ? 6 : 40) : 0
        while spare > 0, rng.next() < (wet > 0 ? 0.6 : 0.95) {
            spare -= 1
            var b = Bead(); b.leaf = near[Int(rng.next() * Float(near.count)) % near.count]
            let a = rng.range(0, 6.28), r = 0.9 * rng.next().squareRoot()
            b.p = V2(cosf(a), sinf(a)) * r; b.size = rng.range(0.0028, 0.0062) * (wet > 0 ? 1.1 : 0.85)
            beads.append(b)
            if wet > 0 { leaves[b.leaf].vel += V2(rng.range(-1, 1), rng.range(-1, 1)) * 0.05 }
        }
        var i = 0
        while i < beads.count {
            var b = beads[i]
            if var v = b.fall {
                v.y -= 9.81 * dt; b.pos += v * dt; b.fall = v
                if b.pos.y < 0 { splash?(V2(b.pos.x, b.pos.z), 0.05, -0.16 * b.size / 0.008); beads.remove(at: i); continue }
                beads[i] = b; i += 1; continue
            }
            let l = leaves[b.leaf], r = simd_length(b.p)
            let g = -low(l) * 1.0 - b.p * (2 * l.funnel) + (r > 0.02 ? b.p / r * (-1.5 * expf(-r * r * 16) * r * 2) : V2())
            // small ones stick, large ones run
            let stick = max(0, 1 - (b.size - 0.0045) / 0.004)
            b.v += (g * 6.5 * (1 - 0.92 * min(1, stick)) - b.v * (1.6 + 5 * min(1, stick))) * dt
            b.p += b.v * dt
            if wet > 0 { b.size = min(0.013, b.size + dt * 0.0005 * wet) }
            var gone = false
            if simd_length(b.p) > 1.0 {
                if b.size > 0.0055 { b.pos = onLeaf(place(l), b.p, 0); b.fall = V3(b.v.x * 0.2, 0, b.v.y * 0.2) } else { gone = true }
            }
            // they run together
            var j = i + 1
            while !gone, b.fall == nil, j < beads.count {
                if beads[j].leaf == b.leaf, beads[j].fall == nil, simd_distance(beads[j].p, b.p) * l.radius < (beads[j].size + b.size) * 0.85 {
                    let o = beads.remove(at: j), m = b.size * b.size * b.size, k = o.size * o.size * o.size
                    b.p = (b.p * m + o.p * k) / (m + k); b.size = min(0.017, cbrtf(m + k))
                } else { j += 1 }
            }
            if gone { beads.remove(at: i); continue }
            beads[i] = b; i += 1
        }
    }
    private func onLeaf(_ i: LotusLeafI, _ p: V2, _ up: Float) -> V3 {
        // as lotus_blade and lotus_lay
        let r = max(simd_length(p), 0.001), th = atan2f(p.y, p.x), s = i.lean.w * 6.283, wide = i.at.w
        var y: Float
        if i.look.y > 0.5 { y = 0.006 }
        else {
            let fold = 0.085 * sinf(2 * th + s) + 0.050 * sinf(3 * th + 2.3 * s) + 0.032 * r * sinf(7 * th + 3 * s)
            y = i.look.x * r * r + r * r * fold * 1.25 - 0.085 * expf(-r * r * 16) - 0.10 * i.look.w * powf(r, 4)
        }
        y += up / wide
        let c = cosf(i.lean.z), n = sinf(i.lean.z), q = V3(p.x * c - p.y * n, y, p.x * n + p.y * c) * wide
        let U = simd_normalize(V3(-i.lean.x, 1, -i.lean.y))
        var x = simd_normalize(V3(1, i.lean.x, 0)); x = simd_normalize(x - U * simd_dot(x, U))
        return V3(i.at.x, i.at.y, i.at.z) + x * q.x + U * q.y + simd_cross(x, U) * q.z
    }
    private func place(_ s: Sprout) -> LotusLeafI {
        var i = LotusLeafI()
        let k = s.tall > 0.05 ? s.sway / s.tall : V2()
        i.at = V4(s.home.x + s.sway.x, s.home.y - 0.5 * simd_dot(s.sway, s.sway) / max(s.tall, 0.1), s.home.z + s.sway.y, s.radius)
        i.lean = V4(s.lean.x - k.x * 0.9, s.lean.y - k.y * 0.9, s.yaw, s.seed)
        i.look = V4(s.funnel, s.kind, s.hue, s.age)
        i.root = V4(s.root, s.kind > 0.5 ? 0.0045 : 0.0075)
        return i
    }

    /// Everything where it is now. The first leaf is the giant one.
    /// `lamps`: xyz and how bright, those that are lit.
    func pose(giant: LotusLeafI, held: LotusLeafI?, clock: Float, light: Float, open: Float, rafts: [V3], lamps: UnsafeBufferPointer<V4>) {
        self.lamps = lamps
        defer { self.lamps = nil }
        leafRing.next(); bloomRing.next(); beadRing.next()
        let l = leafRing.now.contents().bindMemory(to: LotusLeafI.self, capacity: 128)
        l[0] = giant
        leafCount = min(90, leaves.count) + 1
        for (i, s) in leaves.prefix(90).enumerated() { l[i + 1] = place(s) }
        for (i, p) in rafts.enumerated() where i + leafCount < 126 { l[leafCount + i] = LotusLeafI(at: V4(p.x, 0.004, p.z, 0.135), lean: V4(0, 0, Float(i) * 1.7, 0.13 * Float(i)), look: V4(-0.2, 1, 0.8, 0.2), root: V4(p.x, -0.02, p.z, 0.003)) }
        leafCount += rafts.count
        if let h = held { l[leafCount] = h; leafCount += 1 }
        for i in 0..<leafCount { l[i].near = reach(l[i].at) }
        let b = bloomRing.now.contents().bindMemory(to: LotusBloomI.self, capacity: 24)
        bloomCount = min(24, blooms.count)
        for (i, s) in blooms.prefix(24).enumerated() {
            let p = place(s)
            b[i].at = V4(p.at.x, p.at.y, p.at.z, s.radius); b[i].lean = p.lean; b[i].look = V4(s.bud * open + 0.02, s.white, 0, 0); b[i].near = reach(b[i].at)
        }
        let d = beadRing.now.contents().bindMemory(to: LotusBitI.self, capacity: LotusPlants.mostBeads)
        beadCount = min(beads.count, LotusPlants.mostBeads)
        for (i, q) in beads.prefix(LotusPlants.mostBeads).enumerated() {
            let p = q.fall == nil ? onLeaf(place(leaves[q.leaf]), q.p, q.size * 0.7) : q.pos
            // (a falling one is clear and drawn out by its speed; the shader takes its light from what is round it)
            if let v = q.fall { d[i] = LotusBitI(at: V4(p, q.size * 0.62), turn: V4(v.x, v.y, 0, v.z), col: V4(0, 0, 0, -1)); continue }
            d[i] = LotusBitI(at: V4(p, q.size), turn: V4(0, 0, 0, 0), col: V4(V3(0.035, 0.075, 0.035) * light, 1))
        }
        // the leaf held up as a roof: drops land on it, run outward, faster and faster, and leave over the edge
        if let h = held {
            for j in 0..<34 where beadCount < LotusPlants.mostBeads {
                let k = Int32(j), all = clock * (0.16 + 0.12 * hash2i(k, 5)) + hash2i(k, 6), run = Int32(floorf(all)), f = all - Float(run)
                let a = 6.283 * hash2i(k, 31 &+ run), from = 0.80 * hash2i(k, 97 &+ run).squareRoot(), r = from + (0.985 - from) * smooth(0.45, 1.0, f) * f
                let size = (0.0032 + 0.0036 * hash2i(k, 53 &+ run)) * smooth(0, 0.03, f) * (1 - smooth(0.985, 1, f))
                d[beadCount] = LotusBitI(at: V4(onLeaf(h, V2(cosf(a), sinf(a)) * r, size * 0.7), size), turn: V4(0, 0, 0, 0), col: V4(V3(0.035, 0.075, 0.035) * light, 1)); beadCount += 1
            }
        }
    }
    private var lamps: UnsafeBufferPointer<V4>?
    /// A bit for every lamp near enough to shine on something at `at` (w how big it is).
    private func reach(_ at: V4) -> SIMD4<UInt32> {
        var m = SIMD4<UInt32>()
        guard let l = lamps else { return m }
        let r = 2.24 + at.w, p = V3(at.x, at.y, at.z)
        for i in l.indices where l[i].w > 0.001 && simd_distance_squared(V3(l[i].x, l[i].y, l[i].z), p) < r * r { m[i >> 5] |= 1 << UInt32(i & 31) }
        return m
    }
    /// stems of the flowers, as leaves without a blade
    func stems() -> [LotusLeafI] {
        let b = bloomRing.now.contents().bindMemory(to: LotusBloomI.self, capacity: 24)
        return blooms.prefix(24).enumerated().map { n, s in var i = place(s); i.at.y += 0.012; i.at.w = 0.0001; i.root.w = 0.0068; i.near = b[n].near; return i }
    }
    /// the leaf on the water a frog likes
    private(set) var pad = V3()
    /// a drop that runs off something else
    func drip(_ p: V3, _ size: Float) { if beads.count < LotusPlants.mostBeads { beads.append(Bead(leaf: 0, size: size, fall: V3(), pos: p)) } }
}
