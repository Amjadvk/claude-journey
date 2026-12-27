// Clawper — the ways the jellyfish of the deep sea take: each rises slowly up its own column of water, goes out of sight and
// starts again below. They keep clear of the mascot's glass ball and of each other, and never rest half cut off at the
// picture's edge: there they swim, in or out. How the water carries them is worked out on the GPU (deep_float).
import simd

final class DeepJellies {
    struct Kind {
        /// where its column is and how high it is at half time (heights from the middle), how far that is (m)
        var x: Float, y: Float, z: Float
        /// bell radius and length of the tentacles (heights), speed (heights a second), phase
        var r: Float, len: Float, speed: Float, phase: Float
        init(x: Float, y: Float, z: Float, r: Float, rise: Float, len: Float, phase: Float) {
            let k = 1 / (z * 2 * DeepJellies.half)
            self.x = x; self.y = y * k - 0.064; self.z = z
            self.r = r * k; self.len = r * k * len * 3.6; self.speed = rise * k; self.phase = phase
        }
    }
    /// what the GPU needs of each: xyz where it would be in still water, w how much of it shows; xy how it leans, z how hard it swims
    private(set) var at: [(V4, V4)]
    private static let half = tanf(0.37)
    private let kinds: [Kind]
    /// heights along the way at even steps of time, how long the way takes, and whether it fades in and out in open water
    private var ways: [(y: [Float], lasts: Float, fades: (Bool, Bool))] = []
    private var aside: [Float], asideV: [Float], jitter: [Float]
    /// this frame: where it is before it moves aside, how much of it shows, how hard it swims, how it leans
    private var p: [V2], shown: [Float], hurry: [Float], lean: [V2]

    init(_ kinds: [Kind]) {
        self.kinds = kinds
        at = Array(repeating: (V4(), V4()), count: kinds.count)
        aside = Array(repeating: 0, count: kinds.count); asideV = aside; jitter = aside
        shown = aside; hurry = aside; p = Array(repeating: V2(), count: kinds.count); lean = p
        ways = kinds.map(DeepJellies.way)
    }
    /// How fast it goes at a height: hardly at all in view, quickly where the edge of the picture would cut its bell.
    private static func pace(_ k: Kind, _ y: Float) -> Float {
        let edge = max(smooth(0.42 - k.r, 0.47 - k.r, y), smooth(-0.35, -0.43, y))
        return mixf(k.speed, max(k.speed, 0.045), edge)
    }
    private static func way(_ k: Kind) -> (y: [Float], lasts: Float, fades: (Bool, Bool)) {
        // half of what it rises in ten metres; one that would come near the edge goes right through it, tentacles and all
        let reach = 5 / (k.z * 2 * half), below = k.y - reach < -0.35, above = k.y + reach > 0.40 - k.r
        let from = below ? -0.52 - 1.4 * k.r : k.y - reach, to = above ? 0.52 + k.len : k.y + reach
        var y = from, t: Float = 0, path = [from]
        let step: Float = 0.25
        while y < to && t < 900 { y += pace(k, y) * step; t += step; path.append(y) }
        return (path, t, (!below, !above))
    }

    /// Another visit: the columns stand a little differently.
    func prepare(_ r: (Int) -> Float) { for i in jitter.indices { jitter[i] = (r(40 + i) - 0.5) * 0.10 } }

    /// Everybody's place now. `ball`: the mascot's glass ball at home (heights from the middle), z its radius. `turn`: how far
    /// to the right the view is turned this visit.
    func move(t: Float, dt: Float, start: Bool, aspect: Float, fovy: Float, ball: V3, turn: Float) {
        let n = kinds.count, narrow = min(1, aspect / 1.6)
        for (i, k) in kinds.enumerated() {
            let w = ways[i], pause: Float = 6, u = (t + k.phase * 97 + 500).truncatingRemainder(dividingBy: w.lasts + pause)
            let s = min(u / 0.25, Float(w.y.count - 1)), j = min(Int(s), w.y.count - 2)
            let y = mixf(w.y[j], w.y[j + 1], s - Float(j)), done = min(1, u / w.lasts)
            lean[i] = V2(0.36 * sinf(k.phase * 2.7 + 0.5) + 0.05 * sinf(t * 0.11 + k.phase), 0.22 * cosf(k.phase * 1.9))
            // (it swims the way it leans, and wanders a little)
            let x = (k.x + jitter[i]) * narrow - sinf(lean[i].x) * (done - 0.5) * 0.14 + 0.022 * sinf(t * 0.05 + k.phase)
            p[i] = V2(x, y)
            shown[i] = (w.fades.0 ? smooth(0, 0.15, done) : 1) * (w.fades.1 ? 1 - smooth(0.85, 1, done) : 1) * (u > w.lasts ? 0 : 1)
            // (an upright screen has room for two large ones, beside the ball)
            if narrow < 0.8 && (k.r < 0.04 || k.x < 0.2) { shown[i] = 0 }
            hurry[i] = clamp01((DeepJellies.pace(k, y) - k.speed) / 0.03)
        }
        // room for each other: more above and below, where the tentacles hang; only ever sideways, so nobody stops rising
        let middle = tanf(turn) / (2 * tanf(fovy * 0.5))
        let rounds = start ? 500 : 1, h = start ? 0.1 : dt
        if start { for i in 0..<n { aside[i] = 0; asideV[i] = 0 } }
        for _ in 0..<rounds {
            for i in 0..<n where shown[i] > 0 {
                let a = kinds[i], x = p[i].x + aside[i]
                var push: Float = 0
                func keep(_ dx: Float, _ dy: Float, _ need: Float, _ share: Float, _ side: Float) {
                    guard abs(dy) < need else { return }
                    let over = sqrtf(need * need - dy * dy) - abs(dx)
                    if over > 0 { push += (dx == 0 ? side : dx > 0 ? 1 : -1) * over * share }
                }
                for j in 0..<n where j != i && shown[j] > 0 {
                    let dy = p[i].y - p[j].y, under = dy < 0 ? a.r + kinds[j].r : 0
                    keep(x - p[j].x - aside[j], dy * 0.6, (a.r + kinds[j].r) * 1.35 + 0.02 + under * 0.1, 0.5 * min(1, shown[j] * 3), i < j ? 1 : -1)
                }
                keep(x - ball.x, (p[i].y - ball.y) * 0.8, ball.z * 1.38 + a.r, 1.5, 1)
                // neither the sides of the picture may cut its bell
                let most = aspect * 0.5 - a.r * 1.3 - 0.06, off = x - middle
                push += (min(0, most - off) - min(0, most + off)) * 1.5
                let fast: Float = start ? 0.3 : 0.022, want = max(-fast, min(fast, push * 0.8 - aside[i] * 0.03))
                asideV[i] += (want - asideV[i]) * min(1, h * (start ? 8 : 1.5))
                aside[i] += asideV[i] * h
            }
        }
        // out to where they are drawn: just behind the ball, in front of kelp and fish (deep_forward)
        let tilt: Float = 0.05, wide = 2 * tanf(fovy * 0.5)
        for (i, k) in kinds.enumerated() {
            let z = DeepJellies.depth(k.phase), x = (p[i].x + aside[i]) * wide * z, y = p[i].y * wide * z
            at[i] = (V4(x, y * cosf(tilt) + z * sinf(tilt), -z * cosf(tilt) + y * sinf(tilt), shown[i]), V4(lean[i].x, lean[i].y, hurry[i], 0))
        }
    }
    static func depth(_ phase: Float) -> Float { let f = phase * 3.7; return 5.3 + 0.3 * (f - f.rounded(.down)) }
}
