// Clawper — four feet on the ground. They stay where they were put down while the body moves above them, each on the ground at its own
// height; one that gets left behind takes a little step.
import simd

struct Stance {
    /// where the legs hang from the body (as in mascot_vs), and how far a leg reaches as it was made
    static let hip: [Float] = [-0.37, -0.13, 0.13, 0.37]
    static let hipUp: Float = 0.07, reach: Float = 0.26
    /// how high the body stands above the ground: the legs pressed together a little by its weight
    static let height: Float = 0.155

    private struct Foot { var at = V2(), from = V2(), to = V2(), going: Float = 1 }
    private var feet = [Foot](repeating: Foot(), count: 4)
    private var last: Float = -1, slot: Int32 = 0
    /// how far it has sat down, 0…1 (even in time: the body and the legs each make their own movement of it)
    private(set) var low: Float = 0
    private var asked: Float = -1
    /// It sits down or gets up, in its own time; in a hurry when something calls it away.
    mutating func sit(_ down: Bool, t: Float, hurry: Bool) {
        let dt = t - asked, goal: Float = down ? 1 : 0
        low = asked < 0 || dt < 0 || dt > 0.5 ? goal : max(0, min(1, low + (down ? dt / 1.5 : -dt / (hurry ? 0.6 : 1.3))))
        asked = t
    }
    /// how high each foot is off the ground while it sits: now and then it taps them, one after the other
    private static func taps(_ i: Int, _ t: Float) -> Float {
        let k = Int32(t / 11), ph = t - Float(k) * 11 - 2, on = hash2i(k, 95) < 0.55 ? smooth(0, 0.6, ph) * (1 - smooth(3.4, 4.6, ph)) : 0
        let side: Float = hash2i(k, 96) < 0.5 ? 0 : 1.6                    // left and right in turn, or a wave along all four
        let beat = side == 0 ? sinf(ph * 5.2 + (i % 2 == 0 ? 0 : .pi)) : sinf(ph * 5.2 - Float(i) * 0.9)
        return 0.17 * max(0, beat) * on + 0.02 * (1 + sinf(t * 0.6 + Float(i) * 1.9))
    }

    private mutating func step(_ i: Int, to: V2) { feet[i].from = feet[i].at; feet[i].to = to; feet[i].going = 0 }

    /// Puts the feet of `p` on the ground. `low`: how far it has sat down (then the legs lie in front of it), `awake`: and wiggles its feet. `ground`: the height of what it
    /// stands on at a spot (world x, z), and how high moss or sand comes up round a foot there.
    mutating func plant(_ p: inout Pose, t: Float, low: Float, awake: Float = 1, ground: (V2) -> (h: Float, soil: Float)) {
        let m = p.model, back = m.inverse, s = p.scale, dt = t - last
        let fresh = last < 0 || dt < 0 || dt > 0.5
        last = t
        func want(_ i: Int) -> V2 { let u = m * V4(Stance.hip[i] * 1.04, 0, 0.012, 1); return V2(u.x, u.z) }
        // now and then it shifts a foot, as anyone does who stands for long
        let now = Int32(t / 9)
        if now != slot {
            slot = now
            let i = min(3, Int(hash2i(now, 92) * 4))
            if !fresh, low < 0.01, hash2i(now, 91) < 0.5, feet[i].going >= 1 { step(i, to: want(i) + V2(hash2i(now, 93) - 0.5, hash2i(now, 94) - 0.5) * 0.05 * s) }
        }
        for i in 0..<4 {
            let w = want(i)
            if fresh || low > 0.6 { feet[i] = Foot(at: w, from: w, to: w) }
            let beside = (i > 0 && feet[i - 1].going < 1) || (i < 3 && feet[i + 1].going < 1)
            if feet[i].going >= 1, !beside, simd_distance(feet[i].at, w) > 0.075 * s { step(i, to: w + (w - feet[i].at) * 0.3) }
            if feet[i].going < 1 {
                feet[i].going = min(1, feet[i].going + max(0, dt) / 0.26)
                feet[i].at = feet[i].from + (feet[i].to - feet[i].from) * smooth(0, 1, feet[i].going)
            }
            let g = feet[i].going, lift = (g < 1 ? 4 * g * (1 - g) * 0.045 * s : 0) + 0.10 * s * max(0, p.legPitch[i]) * (1 - low)

            // the ground under a sole: its height and its slope
            func under(_ c: V2) -> (h: Float, sx: Float, sz: Float, soil: Float) {
                let e = 0.045 * s, a = ground(c + V2(e, 0)).h, b = ground(c - V2(e, 0)).h, f = ground(c + V2(0, e)).h, d = ground(c - V2(0, e)).h, mid = ground(c)
                return ((mid.h * 2 + a + b + f + d) / 6, max(-0.5, min(0.5, (a - b) / (2 * e))), max(-0.5, min(0.5, (f - d) / (2 * e))), mid.soil)
            }
            let spot = under(feet[i].at)
            // the leg from its hip to there; flying up or jumping it can stretch only so far, then the foot comes along
            let q = back * V4(feet[i].at.x, spot.h + lift, feet[i].at.y, 1), leg = V3(q.x - Stance.hip[i], min(q.y - Stance.hipUp, -0.05), q.z)
            let long = simd_length(leg), hold = (1 - smooth(1.10, 1.32, long / Stance.reach)) * (1 - low)
            let press = 0.034 * (1 - smooth(0, 0.016, lift))         // the rounded sole is pressed flat
            var pitch = p.legPitch[i], swing = p.legSwing[i], length: Float = 1, on = spot, c = feet[i].at
            if low > 0 {
                // sitting, the legs lie in front of it on whatever is there, the feet out from under the body like a teddy bear's
                let toe = m * V4(Stance.hip[i], 0, 0.40, 1), at = V2(toe.x, toe.z), lie = under(at)
                let f = back * V4(at.x, lie.h + 0.052 * s, at.y, 1), y = min(f.y - Stance.hipUp, 0.10), z = max(f.z, 0.1)
                pitch = mixf(pitch, atan2f(z, -y) + Stance.taps(i, t) * awake * smooth(0.9, 1, low), low); swing *= 1 - low; length = mixf(1, simd_length(V2(y, z)) / Stance.reach, low)
                if low > 0.5 { on = lie; c = at }
            }
            p.legPitch[i] = mixf(pitch, asinf(max(-1, min(1, leg.z / long))), hold)
            p.legSwing[i] = mixf(swing, atan2f(leg.x, -leg.y), hold)
            p.legLong[i] = mixf(length, max(0.5, min(1.2, (long + press) / Stance.reach)), hold)
            p.ground[i] = V4(on.h - on.sx * c.x - on.sz * c.y, on.sx, on.sz, 1 + hold)
            p.soilAt[i] = on.soil * (1 - smooth(0, 0.010, lift))
        }
    }

    /// The legs of one who sits: straight out in front, their ends `reach` from the middle of the body and `rise` above the hip (in body widths).
    static func sitting(_ p: inout Pose, t: Float, reach: Float, rise: Float = 0, awake: Float = 1) {
        for i in 0..<4 {
            p.legPitch[i] = atan2f(reach, -rise) + taps(i, t) * awake
            p.legSwing[i] = 0
            p.legLong[i] = simd_length(V2(reach, rise)) / Stance.reach
        }
    }
}
