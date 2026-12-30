// The plants of the Forgotten Field's jungle. Not part of the app: they are written out once for blender/jungle.py (blender/plants/*.bin).
// To write the plants anew: put this file into journey, call FieldGrow.dump(to: "…/blender/plants") once from FieldJungle.init, build, take one picture, and take both out again.
// Clawper — the Forgotten Field: growing its trees as geometry, to be painted once (FieldTrees.swift). Metres, the foot at the origin, seen along -z.
import Foundation
import simd

/// struct FieldTreeV: `at` w how open to the light it lies 0…1; `col` its colour, w unused
struct FieldTreeV { var at = V4(), n = V4(), col = V4() }

struct FieldGrow {
    var v: [FieldTreeV] = [], i: [UInt32] = [], r: Rng
    init(_ k: Int) { r = Rng(UInt64(1900 + k * 13)) }

    // ------------------------------------------------------------------ the pieces
    private mutating func tube(_ p: [V3], _ w: [Float], sides: Int = 9, _ look: (Int, V3) -> (V3, Float)) {
        let base = UInt32(v.count)
        for (k, q) in p.enumerated() {
            let d = simd_normalize(p[min(k + 1, p.count - 1)] - p[max(k - 1, 0)]), x = simd_normalize(simd_cross(d, V3(0, 0.1, 1))), y = simd_cross(d, x)
            for s in 0...sides { let a = Float(s) / Float(sides) * 2 * .pi, n = x * cosf(a) + y * sinf(a), l = look(k, n); v.append(FieldTreeV(at: V4(q + n * w[k], l.1), n: V4(n, 0), col: V4(l.0, 0))) }
        }
        for k in 0..<UInt32(p.count - 1) { for s in 0..<UInt32(sides) { let a = base + k * UInt32(sides + 1) + s, b = a + UInt32(sides + 1); i += [a, a + 1, b, a + 1, b + 1, b] } }
    }
    private mutating func leaf(_ p: V3, _ mid: V3, _ tip: V3, _ side: V3, _ n: V3, _ col: V3, _ open: Float) {
        let b = UInt32(v.count), n = V4(simd_length_squared(n) > 1e-6 ? simd_normalize(n) : V3(0, 1, 0), 0)
        for (q, w, c) in [(p, Float(0.40), Float(0.85)), (mid, 1, 1), (tip, 0.12, 1.12)] { v.append(FieldTreeV(at: V4(q - side * w, open), n: n, col: V4(col * c, 0))); v.append(FieldTreeV(at: V4(q + side * w, open), n: n, col: V4(col * c, 0))) }
        i += [b, b + 1, b + 2, b + 1, b + 3, b + 2, b + 2, b + 3, b + 4, b + 3, b + 5, b + 4]
    }
    private mutating func ball(_ c: V3, _ s: V3, _ col: V3, _ open: Float) {
        let base = UInt32(v.count), nu = 9, nv = 6
        for j in 0...nv { for k in 0...nu {
            let a = Float(k) / Float(nu) * 2 * .pi, b = Float(j) / Float(nv) * .pi, q = V3(cosf(a) * sinf(b), cosf(b), sinf(a) * sinf(b))
            v.append(FieldTreeV(at: V4(c + q * s, open * (0.65 + 0.35 * q.y)), n: V4(simd_normalize(q / s), 0), col: V4(col, 0)))
        } }
        for j in 0..<UInt32(nv) { for k in 0..<UInt32(nu) { let a = base + j * UInt32(nu + 1) + k, b = a + UInt32(nu + 1); i += [a, a + 1, b, a + 1, b + 1, b] } }
    }

    // ------------------------------------------------------------------ palms
    /// A palm's leaf. A rib that rises `up` (radians over the level) and bows by `bow`; leaflets in two rows that stand out stiffly when it is young and hang like a curtain when it is old.
    private mutating func frond(_ at: V3, _ d: V3, up: Float, bow: Float, long: Float, leaflet: Float, pairs: Int, wide: Float, hang: Float, col: V3, dry: Float, open: Float) {
        let side = simd_normalize(simd_cross(d, V3(0, 1, 0))), steps = 18
        var spine = [at]
        let sway = r.range(-0.25, 0.25)
        for k in 0..<steps { let t = (Float(k) + 0.5) / Float(steps), a = max(-1.52, up - bow * powf(t, 1.35)); spine.append(spine[k] + (simd_normalize(d + side * sway * t) * cosf(a) + V3(0, sinf(a), 0)) * (long / Float(steps))) }
        func rib(_ t: Float) -> V3 { let q = clamp01(t) * Float(steps), k = min(steps - 1, Int(q)); return simd_mix(spine[k], spine[k + 1], V3(repeating: q - Float(k))) }
        let wood = simd_mix(V3(0.20, 0.21, 0.055), V3(0.21, 0.145, 0.075), V3(repeating: dry))
        tube((0...8).map { rib(Float($0) / 8) }, (0...8).map { 0.042 * (1 - 0.80 * Float($0) / 8) }, sides: 5) { _, _ in (wood, open * 0.9) }
        for k in (v.count - 54)..<v.count { let m = v[k].n; v[k].n = V4(simd_normalize(V3(m.x, m.y + 0.9, m.z)), 0) }          // (a rib is thin: it takes the light of its leaf)
        for k in 0..<pairs {
            let t = 0.13 + 0.87 * (Float(k) + 0.5 * r.next()) / Float(pairs), p = rib(t), f = simd_normalize(rib(min(1, t + 0.03)) - rib(t - 0.03))
            if r.next() < dry * 0.30 { continue }
            let l = leaflet * powf(sinf(.pi * min(1, 0.16 + 0.78 * t)), 0.6) * (0.85 + 0.30 * r.next())
            for s: Float in [-1, 1] {
                // out of the rib a little upward, then its own weight takes it down
                let h = hang * (0.75 + 0.5 * r.next()), out = simd_normalize(side * s * (0.85 - 0.45 * h) + f * (0.62 - 0.12 * h) + V3(0, 0.22 - 0.55 * h, 0))
                let mid = p + out * l * 0.48, tip = mid + simd_normalize(out * (1 - 0.72 * h) + V3(0, -0.95 * h - 0.10, 0)) * l * 0.52
                let n = simd_normalize(simd_cross(out, f)) * (s > 0 ? 1 : -1), up = n.y < 0 ? -n : n, one = 0.82 + 0.36 * r.next()
                leaf(p, mid, tip, f * wide, up + V3(0, 0.35, 0), simd_mix(col, V3(0.235, 0.165, 0.080), V3(repeating: clamp01(dry + (r.next() < 0.05 ? 0.5 : 0)))) * one, clamp01(open * (0.70 + 0.30 * t + 0.15 * (r.next() - 0.5))))
            }
        }
    }
    private struct Palm { var lean: Float, high: Float, foot: Float, fronds: Int, long: Float, tilt: V2, dry: Int, nuts: Int, climb: Float, green: V3 }
    private static let palms: [Palm] = [
        Palm(lean: 1.55, high: 8.3, foot: -1.1, fronds: 34, long: 4.25, tilt: V2(0.10, 0.05), dry: 1, nuts: 11, climb: 0, green: V3(0.078, 0.135, 0.034)),
        Palm(lean: -0.55, high: 8.9, foot: 0.25, fronds: 29, long: 4.55, tilt: V2(-0.13, 0.10), dry: 2, nuts: 9, climb: 0.52, green: V3(0.092, 0.140, 0.034)),
        Palm(lean: 2.15, high: 8.0, foot: -1.4, fronds: 36, long: 3.95, tilt: V2(0.22, 0.0), dry: 1, nuts: 14, climb: 0, green: V3(0.070, 0.128, 0.040)),
        Palm(lean: 0.45, high: 9.1, foot: -0.2, fronds: 23, long: 4.30, tilt: V2(0.05, -0.15), dry: 2, nuts: 7, climb: 0.66, green: V3(0.100, 0.138, 0.036)),
        Palm(lean: -1.20, high: 8.5, foot: 0.7, fronds: 31, long: 4.40, tilt: V2(-0.20, 0.08), dry: 0, nuts: 12, climb: 0, green: V3(0.082, 0.145, 0.040)),
        Palm(lean: 0.90, high: 8.1, foot: -0.5, fronds: 19, long: 4.05, tilt: V2(0.30, 0.10), dry: 3, nuts: 5, climb: 0.35, green: V3(0.108, 0.136, 0.040))]
    private mutating func coconut(_ q: Palm) {
        // the trunk: a swollen foot, a gentle S up to the crown, a ring for every leaf it has lost
        let n = 84, own = r.next() * 40
        func at(_ t: Float) -> V3 { V3(q.foot + q.lean * (powf(t, 1.7) + 0.10 * sinf(t * 2 * .pi)), q.high * t, 0.2 * t) }
        let grey = V3(0.275, 0.245, 0.200)
        tube((0...n).map { at(Float($0) / Float(n)) }, (0...n).map { let t = Float($0) / Float(n); return (0.142 - 0.045 * t + 0.13 * expf(-t * 15)) * (1 + ($0 % 2 == 0 ? 0.035 : -0.02)) }, sides: 12) { k, m in
            let t = Float(k) / Float(n), a = atan2f(m.z, m.x), patch = vnoise(a * 1.2 + own, t * 9), pale = smooth(0.58, 0.75, vnoise(a * 1.6 + own + 30, t * 17))
            let moss = smooth(0.62, 0.30, t + 0.55 * (patch - 0.5)) * smooth(-0.6, 0.5, m.x * -0.6 + m.z * 0.6 + (patch - 0.4) * 1.6)
            var c = grey * (0.62 + 0.55 * patch) * (k % 2 == 0 ? 1.12 : 0.74)
            c = simd_mix(c, V3(0.42, 0.41, 0.36), V3(repeating: pale * 0.55)); c = simd_mix(c, V3(0.080, 0.118, 0.026), V3(repeating: moss * 0.80))
            return (c, t > 0.95 ? 0.35 : 0.85)
        }
        let top = at(1), axis = simd_normalize(V3(q.tilt.x, 1, q.tilt.y)), x = simd_normalize(simd_cross(axis, V3(0, 0, 1))), z = simd_cross(x, axis)
        // brown fibre round the feet of the leaves
        tube([top - axis * 0.35, top, top + axis * 0.30, top + axis * 0.62], [0.12, 0.20, 0.17, 0.05]) { k, m in (V3(0.135, 0.100, 0.060) * (0.7 + 0.6 * vnoise(atan2f(m.z, m.x) * 4, Float(k))), 0.35) }
        for k in 0..<q.fronds {
            // the youngest stand upright in the middle, the oldest hang down along the trunk
            let age = clamp01((Float(k) + 0.6 * (r.next() - 0.5)) / Float(q.fronds - 1)), a = Float(k) * 2.39996 + r.range(-0.35, 0.35)
            let up: Float = mixf(1.40, -0.72, powf(age, 1.05)) + r.range(-0.12, 0.12) - simd_dot(V2(cosf(a), sinf(a)), q.tilt) * Float(0.6)
            let d = simd_normalize(x * cosf(a) + z * sinf(a)), flat = simd_normalize(V3(d.x, 0, d.z)), low = age > 0.72
            let bow: Float = age < 0.12 ? 0.35 : low ? 0.62 : 1.05, long: Float = q.long * mixf(0.60, 1, smooth(0, 0.35, age)) * r.range(0.90, 1.08)
            let green = simd_mix(simd_mix(V3(0.122, 0.168, 0.044), q.green, V3(repeating: smooth(0, 0.25, age))), V3(0.150, 0.135, 0.040), V3(repeating: smooth(0.86, 1, age) * 0.55))
            frond(top + axis * mixf(0.50, 0.05, age) + flat * 0.10, flat, up: up, bow: bow, long: long, leaflet: 0.92, pairs: 62, wide: 0.024, hang: clamp01(0.22 + 0.75 * age), col: green, dry: 0, open: mixf(1.0, 0.42, smooth(0.25, 1, age)))
        }
        for _ in 0..<q.dry {
            let a = r.next() * 6.28, d = V3(cosf(a), 0, sinf(a))
            frond(top + d * 0.12 - axis * 0.05, d, up: -1.02 - 0.2 * r.next(), bow: 0.45, long: q.long * r.range(0.70, 0.85), leaflet: 0.75, pairs: 40, wide: 0.020, hang: 1, col: V3(0.22, 0.16, 0.08), dry: 0.9, open: 0.6)
        }
        // nuts in two or three bunches
        for k in 0..<q.nuts {
            let b = Float(k % 3) * 2.2 + 0.6, a = b + r.range(-0.55, 0.55), c = top + V3(cosf(a) * r.range(0.20, 0.38), -0.10 - r.range(0, 0.48), sinf(a) * r.range(0.20, 0.38) + 0.12), ripe = r.next()
            ball(c, V3(0.115, 0.145, 0.115), ripe < 0.6 ? V3(0.125, 0.165, 0.045) : ripe < 0.8 ? V3(0.235, 0.190, 0.060) : V3(0.170, 0.110, 0.060), 0.55)
        }
        // whatever climbs up it
        if q.climb > 0 {
            for k in 0..<520 {
                let f = Float(k) / 520, t = q.climb * powf(f, 0.8), a = r.next() * 6.28, thick = 0.20 + 0.16 * (1 - f) * r.next(), n = V3(cosf(a), 0, sinf(a)), p = at(t) + n * thick + V3(0, r.range(-0.1, 0.1), 0), s = r.range(0.07, 0.15) * (1 - 0.35 * f)
                if vnoise(a * 1.1 + own, t * 14) < 0.25 + 0.30 * f { continue }
                let tip = p + V3(n.x * 0.5, -0.9, n.z * 0.5) * s * 1.7
                leaf(p, (p + tip) * 0.5 + n * s * 0.35, tip, V3(-n.z, 0, n.x) * s * 0.62, n + V3(0, 0.6, 0), simd_mix(V3(0.050, 0.105, 0.028), V3(0.110, 0.160, 0.040), V3(repeating: r.next())), 0.45 + 0.5 * r.next())
            }
        }
    }
    private mutating func areca(_ x: Float, _ z: Float, _ high: Float) {
        let bend = r.range(-0.35, 0.35), n = 50
        func at(_ t: Float) -> V3 { V3(x + bend * t * t, high * t, z) }
        tube((0...n).map { at(Float($0) / Float(n)) }, (0...n).map { _ in 0.062 }, sides: 7) { k, _ in (V3(0.235, 0.225, 0.180) * (k % 3 == 0 ? 1.35 : 0.85), 0.8) }
        let top = at(1)
        tube([top, top + V3(0, 0.4, 0), top + V3(0, 0.85, 0)], [0.075, 0.075, 0.04], sides: 7) { _, _ in (V3(0.125, 0.185, 0.050), 0.8) }
        for k in 0..<11 {
            let a = Float(k) * 2.4 + r.next(), age = Float(k) / 10
            frond(top + V3(0, 0.80, 0), V3(cosf(a), 0, sinf(a)), up: mixf(1.35, 0.0, age), bow: 1.0, long: r.range(1.7, 2.1), leaflet: 0.62, pairs: 26, wide: 0.028, hang: 0.25 + 0.5 * age, col: V3(0.070, 0.135, 0.036), dry: 0, open: 1 - 0.4 * age)
        }
    }

    // ------------------------------------------------------------------ leaves
    /// The leaves at the end of a twig: a loose, flat cloud of them, light on top and dark below.
    private mutating func spray(_ c: V3, _ s: V3, _ n: Int, leaf l0: Float, slim: Float, col: V3, open: Float, droop: Float, out: V3 = V3(0, 0.6, 0)) {
        let own = 0.80 + 0.40 * r.next()
        for _ in 0..<n {
            var q = V3(r.next() * 2 - 1, r.next() * 2 - 1, r.next() * 2 - 1); if simd_length_squared(q) > 1 { q *= 0.6 }
            let p = c + q * s, l = l0 * r.range(0.7, 1.25), along = simd_normalize(V3(q.x + r.next() - 0.5, 0.25 - droop * r.next(), q.z + r.next() - 0.5)), n = simd_normalize(q * 0.7 + out * 0.8 + V3((r.next() - 0.5) * 0.9, 0.45, (r.next() - 0.5) * 0.9))
            let sd = simd_normalize(simd_cross(along, n + V3(0.01, 0, 0.02)))
            leaf(p, p + along * l * 0.5 + V3(0, 0.03, 0), p + along * l - V3(0, l * 0.12 * droop, 0), sd * l * slim, n, col * own * (0.75 + 0.5 * r.next()), clamp01(open * (0.62 + 0.42 * q.y + 0.22 * (r.next() - 0.5)) + 0.08))
        }
    }
    private struct Broad { var x: Float = 0, z: Float = 0, high: Float, low: Float, spread: Float, boughs: Int, leaf: Float, slim: Float, col: V3, bark: V3, lean: Float = 0, loose: Float = 0.25 }
    /// A tree out of boughs: masses of leaves of every size round the crown, each on its own branch, with sky and shadow between them.
    private mutating func broad(_ b: Broad) {
        let foot = V3(b.x, 0, b.z), mid = foot + V3(b.lean, (b.high + b.low) / 2, 0), half = V3(b.spread, (b.high - b.low) / 2, b.spread * 0.8), fork = foot + V3(b.lean * 0.4, b.low + 0.12 * b.high, 0), bark = b.bark, own = r.next() * 50
        tube([foot - V3(0, 0.3, 0), foot + V3(b.lean * 0.05, b.high * 0.05, 0), foot + V3(b.lean * 0.2, b.low * 0.6, 0), fork, mid + V3(0, half.y * 0.4, 0)], [0.052, 0.036, 0.029, 0.026, 0.010].map { $0 * b.high }) { k, n in (bark * (0.75 + 0.35 * n.x + 0.25 * vnoise(Float(k) * 3 + n.x * 2, own)), 0.55) }
        for k in 0..<b.boughs {
            // spread over the crown by the golden angle, from its skirt to its top; every third one further in
            let f = (Float(k) + 0.5) / Float(b.boughs), y = mixf(-0.78, 0.98, f), a = Float(k) * 2.39996 + r.range(-0.4, 0.4), c = sqrtf(max(0, 1 - y * y))
            let d = V3(cosf(a) * c, y, sinf(a) * c), out = (k % 3 == 0 ? 0.58 : 0.86) * (1 + b.loose * (vnoise(cosf(a) * 1.7 + own, y * 1.6 + sinf(a)) - 0.5) * 2), p = mid + d * half * out
            let size = b.spread * r.range(0.20, 0.36), from = simd_mix(fork, mid + V3(0, half.y * 0.55, 0), V3(repeating: clamp01(0.42 + 0.55 * y))), bend = (from + p) * 0.5 - V3(0, simd_distance(from, p) * 0.12, 0)
            tube([from, bend, p], [0.0075 * b.high, 0.0050 * b.high, 0.0018 * b.high], sides: 5) { _, n in (bark * (0.8 + 0.3 * n.y), 0.30) }
            let light = clamp01(0.50 + 0.36 * y + 0.16 * (out - 0.8) + 0.10 * (r.next() - 0.5))
            // (its inside: big dark leaves that keep the sky from showing through)
            spray(p - d * size * 0.5, V3(0.95, 0.60, 0.95) * size, 40, leaf: b.leaf * 2.1, slim: b.slim * 1.5, col: b.col * 0.8, open: light * 0.35, droop: 0.4, out: d)
            for j in 0..<5 {
                let e = j == 0 ? V3() : V3(r.range(-1, 1), r.range(-0.45, 0.45), r.range(-1, 1)) * size
                spray(p + e, V3(0.62, 0.34, 0.62) * size * r.range(0.8, 1.25), 62, leaf: b.leaf, slim: b.slim, col: b.col * (1.10 + 0.40 * light), open: light + 0.08 - (e.y < -0.1 * size ? 0.12 : 0), droop: 0.6, out: d)
            }
        }
    }
    /// `half`: half the width of the picture it stands in (it must not be cut off at its edge).
    private mutating func bush(_ c: V3, _ size: Float, col: V3, leaf: Float = 0.24, slim: Float = 0.24, half: Float = 1000) {
        let s = min(size, (half - abs(c.x)) / 1.3)
        if s < 0.25 { return }
        for k in 0..<Int(7 + s * 5) {
            let a = Float(k) * 2.4 + r.next(), h = r.next(), o = V3(cosf(a) * s * (1 - 0.6 * h) * r.next(), s * 0.95 * h + 0.15, sinf(a) * s * 0.5 * (1 - h))
            spray(c + o, V3(0.55, 0.40, 0.45) * s * r.range(0.6, 1.0), 46, leaf: leaf, slim: slim, col: col, open: 0.22 + 0.66 * h, droop: 0.7, out: V3(cosf(a) * 0.6, 0.6, 0.4))
        }
    }
    /// A banana plant: a thick juicy stem, leaves longer than a man that rise from its top and arch over. The wind has torn them into strips; the oldest hang dry along the stem.
    private mutating func banana(_ x: Float, _ z: Float, _ h: Float, leaves: Int = 9) {
        let lean = r.range(-0.12, 0.12), top = V3(x + lean * h, h, z)
        tube([V3(x, -0.1, z), V3(x + lean * h * 0.4, h * 0.5, z), top], [0.17, 0.14, 0.085]) { k, n in (simd_mix(V3(0.110, 0.092, 0.050), V3(0.092, 0.125, 0.046), V3(repeating: clamp01(0.35 * Float(k) + 0.3 * vnoise(n.x * 3 + x, Float(k) * 2)))), 0.40 + 0.18 * Float(k)) }
        let turn = r.next() * 6.28
        for j in 0..<leaves {
            let age = Float(j) / Float(leaves - 1), a = turn + Float(j) * 2.39996 + r.range(-0.3, 0.3), d = simd_normalize(V3(cosf(a), 0, sinf(a) * 0.8))
            paddle(top - V3(0, 0.12 * age, 0), d, up: mixf(1.50, 0.62, age) + r.range(-0.08, 0.08), bow: mixf(0.55, 1.75, powf(age, 0.8)), long: r.range(1.9, 2.7) * mixf(0.85, 1, smooth(0, 0.3, age)), half: r.range(0.25, 0.33), torn: mixf(0.15, 1, smooth(0.1, 0.7, age)),
                   col: simd_mix(V3(0.098, 0.158, 0.046), V3(0.056, 0.112, 0.034), V3(repeating: smooth(0, 0.6, age) * r.range(0.6, 1))), open: mixf(1, 0.60, age))
        }
        for _ in 0..<3 {
            let a = r.next() * 6.28
            paddle(top - V3(0, 0.15, 0), V3(cosf(a), 0, sinf(a)), up: -0.75, bow: 0.75, long: r.range(1.2, 1.7), half: 0.13, torn: 1, col: V3(0.140, 0.104, 0.060), open: 0.45)
        }
    }
    /// One leaf of it: a pale rib, and on both sides of it strips that hang each in its own way.
    private mutating func paddle(_ at: V3, _ d: V3, up: Float, bow: Float, long: Float, half: Float, torn: Float, col: V3, open: Float) {
        let side = V3(-d.z, 0, d.x), steps = 16
        var line = [at], way: [V3] = []
        for k in 0..<steps { let t = (Float(k) + 0.5) / Float(steps), a = up - bow * powf(t, 1.6); way.append(d * cosf(a) + V3(0, sinf(a), 0)); line.append(line[k] + way[k] * (long / Float(steps))) }
        func rib(_ t: Float) -> V3 { let q = clamp01(t) * Float(steps), k = min(steps - 1, Int(q)); return simd_mix(line[k], line[k + 1], V3(repeating: q - Float(k))) }
        tube((0...8).map { rib(Float($0) / 8) }, (0...8).map { 0.026 * (1 - 0.80 * Float($0) / 8) }, sides: 5) { _, _ in (col * V3(1.55, 1.35, 1.5), open) }
        for s: Float in [-1, 1] {
            var t: Float = 0.13
            while t < 0.985 {
                // a strip as wide as a hand or two; whole where the leaf is young
                let w = min(0.985 - t, r.range(0.035, 0.105)), droop = torn * r.range(0.1, 0.85), shut = 0.10 + 0.25 * torn * r.next(), own = 0.86 + 0.28 * r.next(), base = UInt32(v.count), n = 4
                for m in 0...n { for e in 0...1 {
                    let f = Float(m) / Float(n), tt = t + w * (e == 0 ? shut * f * 0.5 : 1 - shut * f * 0.5), wd = half * powf(sinf(.pi * min(1, 0.07 + 0.90 * tt)), 0.55), f1 = way[min(steps - 1, Int(tt * Float(steps)))]
                    let q = rib(tt) + side * (s * wd * f * (1 - 0.30 * droop * f)) + f1 * (0.10 * f * wd) + V3(0, wd * (0.32 * f - (0.42 + 1.0 * droop) * f * f), 0)
                    let nn = simd_normalize(simd_cross(side, f1) * (simd_cross(side, f1).y < 0 ? -1 : 1) + side * s * (0.9 * (0.6 + droop) * f - 0.25) + V3(0, 0.25, 0))
                    v.append(FieldTreeV(at: V4(q, clamp01(open * (1.02 - 0.22 * droop * f))), n: V4(nn, 0), col: V4(col * own * (f == 1 ? 0.92 : 1), 0)))
                } }
                for m in 0..<UInt32(n) { let q = base + m * 2; i += [q, q + 1, q + 2, q + 1, q + 3, q + 2] }
                t += w
            }
        }
    }
    /// Elephant's ears: big hearts on long stalks, in the wet at the foot of everything.
    private mutating func taro(_ c: V3, _ h: Float) {
        for j in 0..<6 {
            let a = Float(j) * 2.4 + r.next(), d = V3(cosf(a), 0, sinf(a)), at = c + d * h * r.range(0.2, 0.5) + V3(0, h * r.range(0.65, 1), 0), l = h * r.range(0.40, 0.58), col = simd_mix(V3(0.050, 0.098, 0.034), V3(0.084, 0.140, 0.044), V3(repeating: r.next()))
            tube([c, (c + at) * 0.5 + V3(0, h * 0.10, 0), at], [0.018, 0.014, 0.010], sides: 5) { _, _ in (col, 0.5) }
            let tip = at + simd_normalize(d + V3(0, -0.95, 0)) * l
            leaf(at - d * l * 0.18 + V3(0, l * 0.12, 0), at + (tip - at) * 0.35, tip, V3(-d.z, 0, d.x) * l * 0.40, d * 0.6 + V3(0, 0.8, 0), col, 0.85)
        }
    }
    /// A climber that covers whatever it hangs on, like a curtain.
    private mutating func curtain(_ x: Float, _ z: Float, _ high: Float, _ wide: Float, col: V3) {
        for _ in 0..<Int(high * wide * 150) {
            let u = r.next() * 2 - 1, k = powf(r.next(), 0.8), fold = vnoise(u * 2.6 + x, k * 1.8 + 7), top = high * (0.62 + 0.55 * vnoise(u * 1.6 + x * 3, 2)) * (1 - 0.5 * u * u), y = top * k
            if vnoise(u * 3.2 + x + 40, k * 3.4) < 0.24 + 0.35 * abs(u) { continue }
            let p = V3(x + (u + 0.35 * (vnoise(k * 4, x) - 0.5)) * wide * 0.5, y, z + 0.5 * fold), s = r.range(0.09, 0.17), tip = p + V3((r.next() - 0.5) * 0.5, -0.85, 0.35) * s * 1.5
            leaf(p, (p + tip) * 0.5 + V3(0, 0, 0.02), tip, V3(1, 0, (r.next() - 0.5) * 0.8) * s * 0.55, V3((r.next() - 0.5) * 0.7, 0.55, 0.6), col * (0.75 + 0.4 * r.next()), clamp01(0.06 + 0.42 * k + 0.75 * (fold - 0.35)))
        }
    }
    /// An old house, one storey, its hipped roof of clay tiles gone dark and mossy; walls once white.
    private mutating func house() {
        func wall(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ n: V3, _ look: (Float, Float) -> (V3, Float), _ m: Int) {
            let base = UInt32(v.count), w = m * 3
            for j in 0...m { for k in 0...w { let s = Float(k) / Float(w), t = Float(j) / Float(m), l = look(s, t); v.append(FieldTreeV(at: V4(simd_mix(simd_mix(a, b, V3(repeating: s)), simd_mix(d, c, V3(repeating: s)), V3(repeating: t)), l.1), n: V4(n, 0), col: V4(l.0, 0))) } }
            for j in 0..<UInt32(m) { for k in 0..<UInt32(w) { let q = base + j * UInt32(w + 1) + k; i += [q, q + 1, q + UInt32(w + 1), q + 1, q + UInt32(w + 1) + 1, q + UInt32(w + 1)] } }
        }
        wall(V3(-3.4, -0.2, 0), V3(3.4, -0.2, 0), V3(3.4, 1.7, 0), V3(-3.4, 1.7, 0), V3(0, 0.1, 1), { s, t in
            let door = abs(s - 0.55) < 0.05 && t < 0.85 || (abs(s - 0.25) < 0.05 || abs(s - 0.80) < 0.05) && t > 0.35 && t < 0.80
            return (door ? V3(0.030, 0.026, 0.022) : V3(0.330, 0.310, 0.260) * (0.55 + 0.5 * vnoise(s * 14, t * 4)) * mixf(0.6, 1, t), mixf(0.6, 0.28, t))
        }, 14)
        wall(V3(-4.5, 1.45, 1.0), V3(4.5, 1.45, 1.0), V3(2.2, 3.2, -1), V3(-2.2, 3.2, -1), V3(0, 0.72, 0.7), { s, t in
            let row = sinf(t * 80) * 0.5 + 0.5, moss = smooth(0.45, 0.75, vnoise(s * 9 + 2, t * 5))
            return (simd_mix(V3(0.128, 0.070, 0.052), V3(0.062, 0.064, 0.036), V3(repeating: moss * 0.8)) * (0.62 + 0.45 * row) * (0.75 + 0.5 * vnoise(s * 40, t * 22)), 1)
        }, 22)
        for x in [Float(-3.9), -1.4, 1.3, 3.8] { tube([V3(x, -0.2, 0.9), V3(x, 1.5, 0.9)], [0.07, 0.06], sides: 5) { _, _ in (V3(0.240, 0.220, 0.185), 0.6) } }
    }

    // ------------------------------------------------------------------ single plants, for the jungle that Blender bakes (blender/jungle.py)
    static let models = 24
    mutating func model(_ k: Int) {
        let dark = V3(0.046, 0.088, 0.026), mid = V3(0.066, 0.112, 0.030), light = V3(0.100, 0.142, 0.038), blue = V3(0.044, 0.092, 0.042), bark = V3(0.120, 0.100, 0.075)
        switch k {
        case 0...5: coconut(FieldGrow.palms[k])
        case 6: broad(Broad(high: 9.6, low: 2.0, spread: 5.2, boughs: 90, leaf: 0.21, slim: 0.20, col: dark, bark: bark, lean: 0.4))
        case 7: broad(Broad(high: 11, low: 5.0, spread: 4.4, boughs: 64, leaf: 0.17, slim: 0.26, col: mid, bark: V3(0.210, 0.195, 0.165), lean: 0.8, loose: 0.55))
        case 8: broad(Broad(high: 10, low: 1.4, spread: 4.0, boughs: 84, leaf: 0.17, slim: 0.28, col: blue, bark: bark, lean: -0.5, loose: 0.35))
        case 9: broad(Broad(high: 12, low: 6.0, spread: 5.0, boughs: 40, leaf: 0.15, slim: 0.26, col: mid, bark: V3(0.180, 0.165, 0.140), lean: 1.2, loose: 0.75))
        case 10: for (x, z, h) in [(Float(-0.5), Float(0.1), Float(7.6)), (0.3, -0.3, 9.0), (0.8, 0.4, 5.8), (0, 0.5, 3.6)] { areca(x, z, h) }
        case 11: banana(0, 0, 2.7); banana(0.7, 0.5, 1.1, leaves: 6)
        case 12: banana(0, 0, 3.4, leaves: 10); banana(-0.8, 0.4, 1.9, leaves: 7)
        case 13: banana(0, 0, 1.6, leaves: 8)
        case 14: bush(V3(), 2, col: dark, leaf: 0.17, slim: 0.30)
        case 15: bush(V3(), 2, col: mid, leaf: 0.13, slim: 0.34)
        case 16: bush(V3(), 2, col: blue, leaf: 0.24, slim: 0.20)
        case 17: bush(V3(), 2, col: light, leaf: 0.15, slim: 0.24)
        case 18: for j in 0..<4 { taro(V3(r.range(-0.6, 0.6), 0, r.range(-0.6, 0.6)), r.range(0.7, 1.3) + 0.02 * Float(j)) }
        case 19: for j in 0..<13 { let a = Float(j) * 0.49 + r.next() * 0.4; frond(V3(0, 0.1, 0), V3(cosf(a), 0, sinf(a)), up: r.range(0.7, 1.3), bow: 1.2, long: r.range(1.1, 1.8), leaflet: 0.34, pairs: 26, wide: 0.022, hang: 0.4, col: mid * 1.1, dry: 0, open: 1) }
        case 20: curtain(0, 0, 3.6, 2.6, col: mid)
        case 21: curtain(0, 0, 4.4, 1.8, col: dark)
        case 22: house()
        default:
            // a young palm that has no trunk yet
            for j in 0..<11 { let a = Float(j) * 2.4; frond(V3(0, 0.1, 0), V3(cosf(a), 0, sinf(a)), up: mixf(1.35, 0.55, Float(j) / 10), bow: 0.9, long: r.range(2.0, 3.0), leaflet: 0.55, pairs: 34, wide: 0.030, hang: 0.5, col: mid, dry: 0, open: 1) }
        }
    }
    /// Each plant as a file: how many points, how many numbers in the triangles, then the points' places, colours (three floats each), then the triangles.
    static func dump(to dir: String) {
        for k in 0..<models {
            var g = FieldGrow(100 + k); g.model(k)
            var d = Data(); for n in [UInt32(g.v.count), UInt32(g.i.count)] { withUnsafeBytes(of: n) { d.append(contentsOf: $0) } }
            let f = g.v.flatMap { [$0.at.x, $0.at.y, $0.at.z] } + g.v.flatMap { [$0.col.x, $0.col.y, $0.col.z] }
            f.withUnsafeBytes { d.append(contentsOf: $0) }; g.i.withUnsafeBytes { d.append(contentsOf: $0) }
            try? d.write(to: URL(fileURLWithPath: "\(dir)/\(k).bin"))
            print("  grown \(k): \(g.i.count / 3) triangles")
        }
    }
}
