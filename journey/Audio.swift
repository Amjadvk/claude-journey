// Claude Journey — optional ambient sound (off by default). Everything is synthesised on the fly:
// no audio files. Each place has one quiet bed (wind, rain, a low hum…) and travelling crossfades
// between two beds. When sound is off no audio engine exists at all.
//
// Real-time safety: the render callback only touches memory allocated once up front (a state
// struct and a small parameter array behind raw pointers). The main thread writes plain Floats into
// the parameter array (aligned 32-bit stores, so a read never sees a torn value); the callback
// smooths every value towards its target, so there are no clicks when anything changes.
import Foundation
import AVFoundation

// ---------------------------------------------------------------------------------- places / params
private let audioPlaces = ["The Meadow", "Deep Space", "The Deep", "The Train", "Rainy Window", "Aurora Lake", "Above the Clouds"]

private func audioPlaceIndex(_ name: String?) -> Int {
    guard let name else { return -1 }
    if let i = audioPlaces.firstIndex(of: name) { return i }
    let n = name.lowercased()          // order matters: "deep space" vs "the deep", "train" vs "rain"
    if n.contains("space") { return 1 }
    if n.contains("deep") { return 2 }
    if n.contains("train") { return 3 }
    if n.contains("rain") { return 4 }
    if n.contains("meadow") { return 0 }
    if n.contains("aurora") || n.contains("lake") { return 5 }
    if n.contains("cloud") { return 6 }
    return -1
}

// parameter slots: 0…6 place gains, then these
private let pMaster = 7, pNight = 8, pDay = 9, pDusk = 10, pMorning = 11, pCount = 12

// ---------------------------------------------------------------------------------- DSP building blocks
private struct ARng {
    var s: UInt32
    @inline(__always) mutating func n() -> Float {          // -1…1
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Float(Int32(bitPattern: s)) * 4.656613e-10
    }
    @inline(__always) mutating func u() -> Float { n() * 0.5 + 0.5 }   // 0…1
}

/// Topology-preserving state-variable filter (Simper). g = tan(pi fc / sr), k = 1/Q.
private struct SVF {
    var c1: Float = 0, c2: Float = 0
    @inline(__always) mutating func run(_ x: Float, _ g: Float, _ k: Float) -> (lp: Float, bp: Float) {
        let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
        let v3 = x - c2
        let v1 = a1 * c1 + a2 * v3
        let v2 = c2 + a2 * c1 + a3 * v3
        c1 = 2 * v1 - c1
        c2 = 2 * v2 - c2
        return (v2, v1)
    }
}

@inline(__always) private func tg(_ fc: Float, _ sr: Float) -> Float { tanf(Float.pi * min(fc, sr * 0.45) / sr) }
@inline(__always) private func sin2pi(_ ph: Float) -> Float { sinf(2 * Float.pi * ph) }
@inline(__always) private func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t)
}

/// A slow random wander between 0 and 1 (wind gusts, swells).
private struct Drift {
    var v: Float = 0.5, t: Float = 0.5, n: Int32 = 0
    @inline(__always) mutating func step(_ r: inout ARng, _ sr: Float, every: Float, rate: Float) -> Float {
        n -= 1
        if n <= 0 { t = r.u(); n = Int32(sr * every * (0.5 + r.u())) }
        v += (t - v) * rate
        return v
    }
}

/// Wraps a phase in 0…1.
@inline(__always) private func adv(_ ph: inout Float, _ inc: Float) { ph += inc; if ph >= 1 { ph -= 1 } }

/// Envelope of a cricket chirp: `pulses` short pulses inside each period. t in seconds, 0…period.
@inline(__always) private func chirpEnv(_ t: Float, pulses: Int, spacing: Float, width: Float) -> Float {
    let idx = (t / spacing).rounded(.down)
    if idx >= Float(pulses) { return 0 }
    let p = (t - idx * spacing) / width
    if p >= 1 { return 0 }
    let s = sinf(Float.pi * p)
    return s * s
}

// ---------------------------------------------------------------------------------- the seven beds
/// The Meadow: wind through grass, crickets at night, a few distant birds by day.
private struct MeadowBed {
    var wl = SVF(), wr = SVF(), hl = SVF(), hr = SVF()
    var gust = Drift(), gust2 = Drift(), phrase1 = Drift(), phrase2 = Drift()
    var t1: Float = 0, t2: Float = 0.3, ph1: Float = 0, ph2: Float = 0
    var birdCD: Int32 = 0, bNotes: Int32 = 0, bPos: Int32 = 0, bLen: Int32 = 1, bGap: Int32 = 0
    var bF: Float = 3000, bSw: Float = 0, bPh: Float = 0, bPan: Float = 0.5, bAmp: Float = 0
    let gHi: Float
    init(sr: Float) { gHi = tg(3200, sr); birdCD = Int32(sr * 4) }

    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, night: Float, birds: Float,
                                         _ l: inout Float, _ rt: inout Float) {
        let g1 = gust.step(&r, sr, every: 6, rate: dt / 2.2)
        let g2 = gust2.step(&r, sr, every: 2.4, rate: dt / 0.7)
        let gg = 0.6 * g1 + 0.4 * g2
        let amp = 0.15 + 0.85 * gg * gg
        let gw = tg(280 + 520 * gg, sr)
        let a = wl.run(r.n(), gw, 1.25).bp
        let b = wr.run(r.n(), gw * 1.06, 1.25).bp
        let rust = gg * gg * gg * 0.22
        let ra = hl.run(r.n(), gHi, 1.1).bp
        let rb = hr.run(r.n(), gHi * 1.04, 1.1).bp
        l += (a * amp + ra * rust) * 0.55
        rt += (b * amp + rb * rust) * 0.55

        if night > 0.01 {
            t1 += dt; if t1 >= 0.74 { t1 -= 0.74 }
            t2 += dt; if t2 >= 0.91 { t2 -= 0.91 }
            adv(&ph1, 4650 * dt); adv(&ph2, 4270 * dt)
            let c1 = sstep(0.25, 0.4, phrase1.step(&r, sr, every: 7, rate: dt / 0.6))
            let c2 = sstep(0.35, 0.5, phrase2.step(&r, sr, every: 9, rate: dt / 0.6))
            let s1 = sin2pi(ph1) * chirpEnv(t1, pulses: 3, spacing: 0.034, width: 0.021) * c1
            let s2 = sin2pi(ph2) * chirpEnv(t2, pulses: 4, spacing: 0.029, width: 0.017) * c2
            let k = night * 0.010
            l += (s1 * 0.9 + s2 * 0.3) * k
            rt += (s1 * 0.3 + s2 * 0.9) * k
        }

        if birds > 0.01 || bNotes > 0 {
            if bNotes == 0 {
                birdCD -= 1
                if birdCD <= 0 {
                    birdCD = Int32(sr * (4 + 9 * r.u()))
                    bNotes = Int32(2 + 3 * r.u()); bPos = 0
                    bLen = Int32(sr * (0.07 + 0.06 * r.u())); bGap = Int32(sr * (0.05 + 0.1 * r.u()))
                    bF = 2500 + 1300 * r.u(); bSw = (r.u() - 0.4) * 1400
                    bPan = r.u(); bAmp = (0.4 + 0.6 * r.u()) * birds
                }
            } else {
                if bPos < bLen {
                    let p = Float(bPos) / Float(bLen)
                    adv(&bPh, (bF + bSw * p) * dt)
                    let e = sinf(Float.pi * p)
                    let s = sin2pi(bPh) * e * e * bAmp * 0.006
                    l += s * (1 - bPan * 0.7); rt += s * (0.3 + bPan * 0.7)
                }
                bPos += 1
                if bPos >= bLen + bGap { bPos = 0; bNotes -= 1; bF *= 0.97 + 0.08 * r.u() }
            }
        }
    }
}

/// Deep Space: a very low, soft, slowly breathing pad.
private struct SpaceBed {
    var ph = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
    var up1: Float = 0, up2: Float = 0, up3: Float = 0, up4: Float = 0
    var lfo: Float = 0
    var nl = SVF(), nr = SVF(), swell = Drift()
    let gN: Float
    init(sr: Float) { gN = tg(170, sr) }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        adv(&lfo, dt / 600)            // ten-minute master cycle for the partial swells
        let w = 2 * Float.pi * lfo
        let a0 = 0.55 + 0.45 * sinf(w * 23), a1 = 0.5 + 0.5 * sinf(w * 37 + 1)
        let a2 = 0.5 + 0.5 * sinf(w * 53 + 2), a3 = 0.5 + 0.5 * sinf(w * 71 + 3)
        adv(&ph.0, 55.0 * dt);  adv(&ph.1, 55.11 * dt)
        adv(&ph.2, 82.4 * dt);  adv(&ph.3, 82.6 * dt)
        adv(&ph.4, 110.2 * dt); adv(&ph.5, 109.9 * dt)
        adv(&ph.6, 164.7 * dt); adv(&ph.7, 165.1 * dt)
        adv(&up1, 220.4 * dt); adv(&up2, 329.6 * dt); adv(&up3, 330.3 * dt)
        adv(&up4, 440.9 * dt)
        let hi = sin2pi(up1) * a2 * 0.55 + sin2pi(up4) * a3 * 0.18
        let L = hi + sin2pi(up2) * a1 * 0.35 + sin2pi(ph.0) * a0 * 0.55 + sin2pi(ph.2) * a1 * 0.6 + sin2pi(ph.4) * a2 * 0.35 + sin2pi(ph.6) * a3 * 0.18
        let R = hi + sin2pi(up3) * a1 * 0.35 + sin2pi(ph.1) * a0 * 0.55 + sin2pi(ph.3) * a1 * 0.6 + sin2pi(ph.5) * a2 * 0.35 + sin2pi(ph.7) * a3 * 0.18
        let sw = swell.step(&r, sr, every: 12, rate: dt / 4)
        let na = nl.run(r.n(), gN, 1.4).lp, nb = nr.run(r.n(), gN, 1.4).lp
        l += L * 0.020 + na * (0.05 + 0.08 * sw)
        rt += R * 0.020 + nb * (0.05 + 0.08 * sw)
    }
}

/// The Deep: a muffled underwater hum and the occasional cluster of bubbles.
private struct DeepBed {
    var bl: Float = 0, br: Float = 0, fl = SVF(), fr = SVF(), swell = Drift()
    var hum: Float = 0, hum2: Float = 0
    var cd: Int32 = 0, bPos: Int32 = 0, bLen: Int32 = 0, bF: Float = 0, bPh: Float = 0, bAmp: Float = 0, bPan: Float = 0.5
    var muff = SVF(), wash = SVF(), wash2 = SVF()
    let gLo: Float, gMuff: Float, gWash: Float
    init(sr: Float) { gLo = tg(150, sr); gMuff = tg(1800, sr); gWash = tg(380, sr); cd = Int32(sr * 2) }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        bl = bl * 0.995 + r.n() * 0.1; br = br * 0.995 + r.n() * 0.1
        let sw = swell.step(&r, sr, every: 9, rate: dt / 3)
        let a = fl.run(bl, gLo, 1.2).lp, b = fr.run(br, gLo, 1.2).lp
        adv(&hum, 41 * dt); adv(&hum2, 82.3 * dt)
        let h = sin2pi(hum) * 0.012 + sin2pi(hum2) * 0.004
        let amp = 0.6 + 0.4 * sw
        let wa = wash.run(r.n(), gWash, 0.8).lp, wb = wash2.run(r.n(), gWash, 0.8).lp
        l += a * amp * 0.07 + h + wa * amp * 0.16
        rt += b * amp * 0.07 + h + wb * amp * 0.16

        // bubbles: a short rising blip, often in little clusters, heard through the water
        var bub: Float = 0
        if bPos < bLen {
            let p = Float(bPos) / Float(bLen)
            adv(&bPh, bF * (1 + 0.9 * p) * dt)
            let env = min(1, p * 20) * expf(-4.5 * p)
            bub = sin2pi(bPh) * env * bAmp
            bPos += 1
        } else {
            cd -= 1
            if cd <= 0 {
                bLen = Int32(sr * (0.03 + 0.045 * r.u())); bPos = 0
                bF = 450 + 700 * r.u(); bAmp = 0.012 + 0.018 * r.u(); bPan = r.u()
                cd = r.u() < 0.45 ? Int32(sr * (0.07 + 0.2 * r.u())) : Int32(sr * (1.5 + 5 * r.u()))
            }
        }
        let m = muff.run(bub, gMuff, 0.9).lp
        l += m * (1 - bPan * 0.6); rt += m * (0.4 + bPan * 0.6)
    }
}

/// The Train: a low cabin rumble and slow, soft rail clacks (da-dum … da-dum).
private struct TrainBed {
    var bl: Float = 0, br: Float = 0, ll = SVF(), lr = SVF(), ml = SVF(), mr = SVF(), sway = Drift()
    var t: Float = 0, thPh: Float = 0, env: Float = 0, cl = SVF(), cab = SVF(), cabR = SVF(), clickEnv: Float = 0
    var hitAmp: Float = 0
    let gLo: Float, gMid: Float, gClick: Float, gCab: Float, kEnv: Float, kClick: Float
    init(sr: Float) {
        gLo = tg(105, sr); gMid = tg(260, sr); gClick = tg(1500, sr); gCab = tg(2400, sr)
        kEnv = expf(-1 / (0.07 * sr)); kClick = expf(-1 / (0.018 * sr))
    }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        bl = bl * 0.996 + r.n() * 0.1; br = br * 0.996 + r.n() * 0.1
        let sw = sway.step(&r, sr, every: 5, rate: dt / 1.5)
        let a = ll.run(bl, gLo, 1.1).lp, b = lr.run(br, gLo, 1.1).lp
        let c = ml.run(r.n(), gMid, 1.6).bp, d = mr.run(r.n(), gMid * 1.05, 1.6).bp
        let air = cabR.run(r.n(), gCab * 0.5, 0.7).lp * 0.025
        l += a * (0.05 + 0.02 * sw) + c * (0.14 + 0.05 * sw) + air
        rt += b * (0.05 + 0.02 * sw) + d * (0.14 + 0.05 * sw) + air

        // wheel pairs crossing a rail joint: hits at 0, 0.12 s, then 1.0, 1.12 s, every 2 s
        let prev = t
        t += dt; if t >= 2.0 { t -= 2.0 }
        let now = t
        @inline(__always) func crossed(_ at: Float) -> Bool { prev < at && now >= at }
        if now < prev || crossed(0.12) || crossed(1.0) || crossed(1.12) {
            env = 1; clickEnv = 1; hitAmp = 0.75 + 0.35 * r.u(); thPh = 0
        }
        env *= kEnv; clickEnv *= kClick
        adv(&thPh, 68 * dt)
        let thump = sin2pi(thPh) * env * 0.04
        let click = cl.run(r.n(), gClick, 1.4).bp * clickEnv * 0.09
        let x = cab.run((thump + click) * hitAmp, gCab, 0.8).lp
        l += x; rt += x * 0.92
    }
}

/// Rainy Window: rain on the glass, a soft wash outside, and very rarely, far-off thunder.
private struct RainBed {
    var hl = SVF(), hr = SVF(), wl = SVF(), wr = SVF(), dl = SVF(), dr = SVF()
    var el: Float = 0, er: Float = 0, swell = Drift()
    var cd: Int32 = 0, thT: Float = 99, thDur: Float = 8, bn: Float = 0, tf = SVF(), tf2 = SVF(), crackle = Drift()
    let gHiss: Float, gWash: Float, gDrop: Float, gTh: Float, gTh2: Float, kDrop: Float, pDrop: Float
    init(sr: Float) {
        gHiss = tg(3000, sr); gWash = tg(700, sr); gDrop = tg(2600, sr); gTh = tg(80, sr); gTh2 = tg(220, sr)
        kDrop = expf(-1 / (0.004 * sr)); pDrop = 22 / sr
        cd = Int32(sr * 45)
    }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        let sw = 0.75 + 0.25 * swell.step(&r, sr, every: 10, rate: dt / 4)
        let a = hl.run(r.n(), gHiss, 2.0).bp, b = hr.run(r.n(), gHiss * 1.07, 2.0).bp
        let c = wl.run(r.n(), gWash, 1.0).lp, d = wr.run(r.n(), gWash, 1.0).lp
        if r.u() < pDrop { el = max(el, 0.3 + 0.7 * r.u()) }
        if r.u() < pDrop { er = max(er, 0.3 + 0.7 * r.u()) }
        let x = dl.run(r.n() * el, gDrop, 0.7).bp, y = dr.run(r.n() * er, gDrop * 1.1, 0.7).bp
        el *= kDrop; er *= kDrop
        l += (a * 0.022 + c * 0.05) * sw + x * 0.06
        rt += (b * 0.022 + d * 0.05) * sw + y * 0.06

        // far thunder every minute or few: swells in over ~1.5 s, rolls away over several seconds
        cd -= 1
        if cd <= 0 { cd = Int32(sr * (60 + 140 * r.u())); thT = 0; thDur = 6 + 5 * r.u() }
        if thT < thDur + 2 {
            thT += dt
            bn = bn * 0.997 + r.n() * 0.1
            let e = sstep(0, 1.5, thT) * expf(-max(0, thT - 1.5) / (thDur * 0.35))
            let cr = 0.5 + crackle.step(&r, sr, every: 0.35, rate: dt / 0.12)
            let s = (tf.run(bn, gTh, 1.0).lp + tf2.run(bn, gTh2, 1.2).lp * 0.4) * e * cr * 0.02
            l += s; rt += s * 0.9
        }
    }
}

/// Aurora Lake: still, cold night air and faint water lapping at the shore.
private struct AuroraBed {
    var al = SVF(), ar = SVF(), swell = Drift(), wl = SVF(), wl2 = SVF()
    var lapT: Float = 9, lapLen: Float = 1.2, lapAmp: Float = 0, cd: Int32 = 0, pan: Float = 0.5
    let gAir: Float, gLap: Float, gLap2: Float
    init(sr: Float) { gAir = tg(240, sr); gLap = tg(420, sr); gLap2 = tg(1100, sr); cd = Int32(sr * 1.5) }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        let sw = swell.step(&r, sr, every: 14, rate: dt / 5)
        let a = al.run(r.n(), gAir, 0.9).lp, b = ar.run(r.n(), gAir, 0.9).lp
        l += a * (0.04 + 0.05 * sw); rt += b * (0.04 + 0.05 * sw)
        cd -= 1
        if cd <= 0 { cd = Int32(sr * (2.2 + 3 * r.u())); lapT = 0; lapLen = 0.9 + 0.8 * r.u(); lapAmp = 0.5 + 0.5 * r.u(); pan = r.u() }
        if lapT < lapLen {
            lapT += dt
            let p = lapT / lapLen
            let e = sinf(Float.pi * p); let e2 = e * e
            let n = r.n()
            let s = (wl.run(n, gLap, 1.1).bp + wl2.run(n, gLap2, 2.0).bp * 0.35 * p) * e2 * lapAmp * 0.11
            l += s * (1 - pan * 0.6); rt += s * (0.4 + pan * 0.6)
        }
    }
}

/// Above the Clouds: a high, airy wind with a faint whistle that comes and goes.
private struct CloudsBed {
    var wl = SVF(), wr = SVF(), bl = SVF(), br = SVF(), gust = Drift(), gust2 = Drift()
    let gBroad: Float
    init(sr: Float) { gBroad = tg(500, sr) }
    @inline(__always) mutating func tick(_ r: inout ARng, _ sr: Float, _ dt: Float, _ l: inout Float, _ rt: inout Float) {
        let g = gust.step(&r, sr, every: 8, rate: dt / 3)
        let g2 = gust2.step(&r, sr, every: 3, rate: dt / 1)
        let gg = 0.65 * g + 0.35 * g2
        let gw = tg(700 + 650 * gg, sr)
        let a = wl.run(r.n(), gw, 0.35).bp, b = wr.run(r.n(), gw * 1.08, 0.35).bp
        let c = bl.run(r.n(), gBroad, 0.8).lp, d = br.run(r.n(), gBroad, 0.8).lp
        let amp = 0.25 + 0.75 * gg * gg
        l += a * amp * 0.035 + c * (0.05 + 0.04 * gg)
        rt += b * amp * 0.035 + d * (0.05 + 0.04 * gg)
    }
}

// ---------------------------------------------------------------------------------- the synth
private struct AmbienceSynth {
    let sr: Float, dt: Float
    var rng = ARng(s: 0x9E3779B9)
    var g = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
    var master: Float = 0
    var night: Float = 0, day: Float = 0, dusk: Float = 1, morning: Float = 0
    var meadow: MeadowBed, space: SpaceBed, deep: DeepBed, train: TrainBed, rain: RainBed, aurora: AuroraBed, clouds: CloudsBed
    let kGain: Float, kMaster: Float, kLight: Float
    /// per-place loudness trims (measured offline so each bed sits around −30 dBFS RMS)
    static let trim: (Float, Float, Float, Float, Float, Float, Float) = (0.61, 4.3, 1.33, 1.42, 2.55, 4.3, 1.93)

    init(sampleRate: Float) {
        sr = sampleRate; dt = 1 / sampleRate
        meadow = MeadowBed(sr: sr); space = SpaceBed(sr: sr); deep = DeepBed(sr: sr); train = TrainBed(sr: sr)
        rain = RainBed(sr: sr); aurora = AuroraBed(sr: sr); clouds = CloudsBed(sr: sr)
        kGain = 1 - expf(-1 / (0.35 * sr)); kMaster = 1 - expf(-1 / (0.8 * sr)); kLight = 1 - expf(-1 / (3 * sr))
    }

    mutating func render(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int,
                         _ P: UnsafeMutablePointer<Float>) {
        let t = AmbienceSynth.trim
        for i in 0..<n {
            master += (P[pMaster] - master) * kMaster
            g.0 += (P[0] - g.0) * kGain; g.1 += (P[1] - g.1) * kGain; g.2 += (P[2] - g.2) * kGain
            g.3 += (P[3] - g.3) * kGain; g.4 += (P[4] - g.4) * kGain; g.5 += (P[5] - g.5) * kGain
            g.6 += (P[6] - g.6) * kGain
            if i & 63 == 0 {
                night += (P[pNight] - night) * kLight * 64; day += (P[pDay] - day) * kLight * 64
                dusk += (P[pDusk] - dusk) * kLight * 64; morning += (P[pMorning] - morning) * kLight * 64
            }
            var l: Float = 0, r: Float = 0
            let gate: Float = 1e-4
            if g.0 > gate {
                var a: Float = 0, b: Float = 0
                let crickets = night + 0.45 * dusk
                let birds = day + 0.3 * dusk * (0.3 + 0.7 * morning)
                meadow.tick(&rng, sr, dt, night: crickets, birds: birds, &a, &b)
                l += a * g.0 * t.0; r += b * g.0 * t.0
            }
            if g.1 > gate { var a: Float = 0, b: Float = 0; space.tick(&rng, sr, dt, &a, &b); l += a * g.1 * t.1; r += b * g.1 * t.1 }
            if g.2 > gate { var a: Float = 0, b: Float = 0; deep.tick(&rng, sr, dt, &a, &b); l += a * g.2 * t.2; r += b * g.2 * t.2 }
            if g.3 > gate { var a: Float = 0, b: Float = 0; train.tick(&rng, sr, dt, &a, &b); l += a * g.3 * t.3; r += b * g.3 * t.3 }
            if g.4 > gate { var a: Float = 0, b: Float = 0; rain.tick(&rng, sr, dt, &a, &b); l += a * g.4 * t.4; r += b * g.4 * t.4 }
            if g.5 > gate { var a: Float = 0, b: Float = 0; aurora.tick(&rng, sr, dt, &a, &b); l += a * g.5 * t.5; r += b * g.5 * t.5 }
            if g.6 > gate { var a: Float = 0, b: Float = 0; clouds.tick(&rng, sr, dt, &a, &b); l += a * g.6 * t.6; r += b * g.6 * t.6 }
            // gentle safety limiter: transparent at normal levels, never clips
            L[i] = tanhf(l * master)
            R[i] = tanhf(r * master)
        }
    }
}

/// Owns the synth memory. The audio callback keeps this alive, so it outlives a fading-out engine.
private final class SynthBox {
    let s: UnsafeMutablePointer<AmbienceSynth>
    let p: UnsafeMutablePointer<Float>
    init(sampleRate: Float) {
        s = .allocate(capacity: 1); s.initialize(to: AmbienceSynth(sampleRate: sampleRate))
        p = .allocate(capacity: pCount); p.initialize(repeating: 0, count: pCount)
    }
    deinit { s.deinitialize(count: 1); s.deallocate(); p.deallocate() }
}

// ---------------------------------------------------------------------------------- the host
final class Ambience {
    private var box: SynthBox?
    private var engine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private var enabled = false
    private var paused = false
    /// main-thread copy of the parameters, so a freshly created synth starts with the right values
    private var params = [Float](repeating: 0, count: pCount)
    private var lastCurrent = "", lastNext: String? = nil
    private var curIdx = -1, nextIdx = -1
    /// Volume slider position 0…1 (0.7 = the calibrated level). Gain follows a squared curve so
    /// the slider feels even to the ear; full right is about +6 dB, still well clear of clipping.
    var volume: Float = 0.7 {
        // apply right away too, so dragging the slider is heard even while the menu is open
        didSet { if enabled && !paused { params[pMaster] = gain; box?.p[pMaster] = gain } }
    }
    private var gain: Float { 2 * volume * volume }

    init() {}
    deinit { teardown(fade: false) }

    /// Turning sound off stops and releases the audio engine entirely (after a short fade).
    func setEnabled(_ on: Bool) {
        if on == enabled { return }
        enabled = on
        if on { if !paused { start() } } else { teardown(fade: true) }
    }

    /// Called every frame from the main thread: `mix` 0…1 crossfades from `current` to `next`.
    func update(current: String, next: String?, mix: Float, world: World) {
        if current != lastCurrent || next != lastNext {
            lastCurrent = current; lastNext = next
            curIdx = audioPlaceIndex(current); nextIdx = audioPlaceIndex(next)
        }
        for i in 0..<7 { params[i] = 0 }
        let m = nextIdx >= 0 ? max(0, min(1, mix)) : 0
        if curIdx >= 0 { params[curIdx] += 1 - m }
        if nextIdx >= 0 { params[nextIdx] += m }
        params[pNight] = world.night; params[pDay] = world.day; params[pDusk] = world.dusk
        params[pMorning] = world.morning ? 1 : 0
        params[pMaster] = enabled && !paused ? gain : 0
        if let p = box?.p { for i in 0..<pCount { p[i] = params[i] } }
    }

    /// System sleep / session switched away: release the audio hardware.
    func pause() {
        paused = true
        engine?.stop()
    }
    func resume() {
        paused = false
        guard enabled else { return }
        if let e = engine { try? e.start() } else { start() }
    }

    private func start() {
        guard engine == nil else { return }
        let e = AVAudioEngine()
        let hw = e.outputNode.outputFormat(forBus: 0).sampleRate
        let sr = hw > 8000 ? hw : 48000
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }
        let b = SynthBox(sampleRate: Float(sr))
        params[pMaster] = gain
        for i in 0..<pCount { b.p[i] = params[i] }
        let s = b.s, p = b.p
        let node = AVAudioSourceNode(format: fmt) { _, _, frames, abl -> OSStatus in
            withExtendedLifetime(b) {
                let bufs = UnsafeMutableAudioBufferListPointer(abl)
                guard bufs.count >= 2,
                      let L = bufs[0].mData?.assumingMemoryBound(to: Float.self),
                      let R = bufs[1].mData?.assumingMemoryBound(to: Float.self) else { return }
                s.pointee.render(L, R, Int(frames), p)
            }
            return noErr
        }
        e.attach(node)
        e.connect(node, to: e.mainMixerNode, format: fmt)
        if ProcessInfo.processInfo.environment["JOURNEY_AUDIO_MUTE"] != nil { e.mainMixerNode.outputVolume = 0 }
        e.prepare()
        do { try e.start() } catch { NSLog("Journey sound: \(error)"); return }
        engine = e; box = b
        // output device changed (headphones, display audio…): the engine stops itself; start it again
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e,
                                                                queue: .main) { [weak self] _ in
            guard let self, self.enabled, !self.paused, let e = self.engine else { return }
            try? e.start()
        }
    }

    private func teardown(fade: Bool) {
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        guard let e = engine else { box = nil; return }
        let b = box
        engine = nil; box = nil
        if fade, e.isRunning, let b {
            b.p[pMaster] = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { e.stop(); _ = b }
        } else {
            e.stop()
        }
    }

    /// `--audio-live <place> <seconds>`: runs the real engine (set JOURNEY_AUDIO_MUTE=1 to silence the
    /// output) with update() driven at 60 Hz like the app, so its CPU cost can be measured.
    static func liveTest(_ a: [String]) -> Int32 {
        let name = a.first.flatMap { Int($0) }.map { audioPlaces[max(0, min(6, $0))] } ?? (a.first ?? "The Meadow")
        let secs = a.count > 1 ? Double(a[1]) ?? 20 : 20
        let amb = Ambience(), world = World()
        amb.setEnabled(true)
        let t0 = CFAbsoluteTimeGetCurrent()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            world.step(dt: 1.0 / 60)
            amb.update(current: name, next: nil, mix: 0, world: world)
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: secs))
        print("audio live \(name): engine \(amb.engine?.isRunning == true ? "ran" : "did NOT run") for \(String(format: "%.0f", CFAbsoluteTimeGetCurrent() - t0)) s")
        amb.setEnabled(false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
        return 0
    }

    // ------------------------------------------------------------------ offline test (no speakers needed)
    /// `--audio-test <out.wav> <place name or 0-6> <seconds> [to-place]`: renders the same DSP
    /// offline at 48 kHz (crossfading to `to-place` over the run if given), writes a 16-bit WAV and
    /// prints peak / RMS levels and how much faster than real time it ran. JOURNEY_HOUR applies.
    static func offlineTest(_ a: [String]) -> Int32 {
        guard a.count >= 3 else { print("usage: --audio-test <out.wav> <place> <seconds> [to-place]"); return 1 }
        func place(_ s: String) -> Int { Int(s) ?? audioPlaceIndex(s) }
        let from = place(a[1]), to = a.count > 3 ? place(a[3]) : -1
        let secs = Double(a[2]) ?? 10
        let sr: Float = 48000
        let b = SynthBox(sampleRate: sr)
        let world = World()
        b.p[pNight] = world.night; b.p[pDay] = world.day; b.p[pDusk] = world.dusk; b.p[pMorning] = world.morning ? 1 : 0
        b.p[pMaster] = 1
        b.s.pointee.master = 1
        b.s.pointee.night = world.night; b.s.pointee.day = world.day; b.s.pointee.dusk = world.dusk
        b.s.pointee.morning = world.morning ? 1 : 0
        let total = Int(Double(sr) * secs), block = 512
        var outL = [Float](repeating: 0, count: total), outR = [Float](repeating: 0, count: total)
        let t0 = CFAbsoluteTimeGetCurrent()
        var done = 0
        // start the first bed at full level (no fade-in) so the levels are representative
        if from >= 0 { b.p[from] = 1; withUnsafeMutablePointer(to: &b.s.pointee.g) { $0.withMemoryRebound(to: Float.self, capacity: 7) { $0[from] = 1 } } }
        while done < total {
            let n = min(block, total - done)
            if to >= 0 {
                let m = Float(done) / Float(total)
                for i in 0..<7 { b.p[i] = 0 }
                if from >= 0 { b.p[from] += 1 - m }
                b.p[to] += m
            }
            outL.withUnsafeMutableBufferPointer { l in
                outR.withUnsafeMutableBufferPointer { r in
                    b.s.pointee.render(l.baseAddress! + done, r.baseAddress! + done, n, b.p)
                }
            }
            done += n
        }
        let cost = CFAbsoluteTimeGetCurrent() - t0
        // levels (skip the first second while the filters settle)
        let skip = min(Int(sr), total / 4)
        var peak: Float = 0, sum: Double = 0, worstWin: Double = 0, win: Double = 0, wn = 0
        for i in skip..<total {
            let v = max(abs(outL[i]), abs(outR[i])); peak = max(peak, v)
            let e = Double(outL[i] * outL[i] + outR[i] * outR[i]) * 0.5
            sum += e; win += e; wn += 1
            if wn == Int(sr) { worstWin = max(worstWin, win / Double(wn)); win = 0; wn = 0 }
        }
        let rms = sqrt(sum / Double(max(1, total - skip)))
        func db(_ x: Double) -> String { String(format: "%.1f dBFS", 20 * log10(max(x, 1e-9))) }
        print("audio \(a[1])\(to >= 0 ? " -> \(a[3])" : "") \(String(format: "%.0f", secs))s at hour \(String(format: "%.2f", world.hour)): peak \(db(Double(peak))), RMS \(db(rms)), loudest 1 s \(db(sqrt(worstWin))), DSP \(String(format: "%.0f", secs / cost))x real time (\(String(format: "%.2f", cost / secs * 100))% of one core)")
        // 16-bit stereo WAV
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let bytes = UInt32(total * 4)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(2); u32(UInt32(sr)); u32(UInt32(sr) * 4); u16(4); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        var pcm = [Int16](repeating: 0, count: total * 2)
        for i in 0..<total {
            pcm[i * 2] = Int16(max(-1, min(1, outL[i])) * 32767)
            pcm[i * 2 + 1] = Int16(max(-1, min(1, outR[i])) * 32767)
        }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        do { try d.write(to: URL(fileURLWithPath: a[0])) } catch { print(error); return 1 }
        return 0
    }
}
