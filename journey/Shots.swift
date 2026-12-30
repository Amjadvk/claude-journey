// Clawper — pictures for testing: contact sheets (many places, hours and moments in one run) and short films.
//
//   --sheet out.png [--size 1280x720] [--cols 3] [--quality high] shot shot …
//   --film  out.mp4 [--size 1920x1080] [--fps 60] shot shot …
//
// A shot is a list of settings: place=7,hour=18.5,secs=6   (secs: how long the place has been running)
//   n=6,dt=0.5       a strip of 6 pictures, half a second apart            len=5        seconds of film
//   travel=0.3,to=3  on the way to another place (travel=0>1 in a film: the whole trip)
//   visit, wet, snowing, moment, moment_p, moment_speed, date, climate, doze, greet, greet_kind, activity: see World
//   desk=…           a pretend desktop, commands joined by | (positions 0…1 from the top left, times in seconds):
//        win:0.4:0.5:0.8:0.95    a window                    move:1:3:-0.2:0.1   drag it from second 1 to 3, by this much
//        size:1:3:0.1:0.1        pull its lower right corner
//        close:4                 close it                    ptr:circle | ptr:sweep | ptr:0.3:0.6   the pointer
//        perch:0.5               the mascot sets off to visit the window
//      Second 0 is the first picture; before that the windows stand where they start and the pointer already moves.
//   warm=4           how many of those seconds are really drawn (the air, foam, clouds and other things that build up on
//                    the GPU only move on when a frame is drawn)
//   air=1            shows the air over the picture: green right, red left, blue up/down; white stirred, yellow wiped
//
//   --steady shot shot …   how restless each picture is at 3840 x 2160, 60 frames a second (see steady below)
//   --time shot shot …     what a frame costs at 3840 x 2160 on a quiet Mac, whatever else is running (see time below)
//   --cost shot shot …     what a picture for two screens costs the processor, 60 of them a second (len=9 for how long,
//                          alone=1 for one screen, rush=1 over and over without the hand-over, for a profiler)
// JOURNEY_ONLY=7,1 starts only those places (much quicker).
import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Metal
import QuartzCore
import UniformTypeIdentifiers
import simd

/// A pretend desktop for tests: windows that move and close, a pointer that wanders.
struct DeskScript {
    private var windows: [(id: UInt32, rect: V4)] = []
    private var moves: [(from: Float, to: Float, by: V2)] = [], sizes: [(from: Float, to: Float, by: V2)] = []
    private var close: Float = .infinity, perch: Float = .infinity
    private var pointer = "none", at = V2(0.5, 0.5)
    private var perched = false
    init(_ s: String) {
        for c in s.split(separator: "|") {
            let f = c.split(separator: ":").map(String.init), v = f.dropFirst().compactMap(Float.init)
            switch f[0] {
            case "win": if v.count == 4 { windows.append((UInt32(100 + windows.count), V4(v[0], v[1], v[2], v[3]))) }
            case "move": if v.count == 4 { moves.append((v[0], v[1], V2(v[2], v[3]))) }
            case "size": if v.count == 4 { sizes.append((v[0], v[1], V2(v[2], v[3]))) }
            case "close": close = v.first ?? 0
            case "perch": perch = v.first ?? 0
            case "ptr": if v.count == 2 { pointer = f[1] == "stroke" ? "stroke" : "at"; at = V2(v[0], v[1]) } else { pointer = f.count > 1 ? f[1] : "circle" }
            default: print("desk: unknown \(c)")
            }
        }
    }
    func rects(at t: Float) -> [(id: UInt32, rect: V4)] {
        var out = windows
        if !out.isEmpty {
            for m in moves { let k = ease((t - m.from) / max(0.01, m.to - m.from)); out[0].rect += V4(m.by.x, m.by.y, m.by.x, m.by.y) * k }
            for m in sizes { let k = ease((t - m.from) / max(0.01, m.to - m.from)); out[0].rect += V4(0, 0, m.by.x, m.by.y) * k }
            if t >= close { out.removeFirst() }
        }
        return out
    }
    mutating func apply(_ w: World, t: Float, dt: Float, aspect: Float) {
        let d = w.desk
        d.on = true
        d.aspect = aspect
        let r = rects(at: t)
        if d.windows.map(\.id) != r.map(\.id) { d.stand(r) } else { for x in r where d.windows.first(where: { $0.id == x.id })?.rect != x.rect { d.move(x.id, to: x.rect, dt: dt) } }
        switch pointer {
        case "circle": d.point(V2(0.45 + 0.22 * cosf(t * 1.7), 0.55 + 0.24 * sinf(t * 1.7)))
        case "sweep": d.point(V2(0.5 + 0.42 * sinf(t * 1.1), 0.62 + 0.1 * sinf(t * 2.3)))
        case "at": d.point(at)
        case "stroke": d.point(at + V2(0.03 * sinf(t * 5), 0.012 * sinf(t * 3.1)))
        default: d.point(V2(0.5, 0.5))
        }
        if t >= perch && !perched { perched = true; w.perch.visit() }
    }
}

/// Renders shots one after another with one engine.
final class ShotRunner {
    let engine: Engine, w: Int, h: Int
    let target: MTLTexture
    private let res: Double
    private var twin: Double?
    init(width: Int, height: Int, quality: Quality, frugal: Bool = false) throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw JourneyError(description: "no GPU") }
        engine = try Engine(device: dev, quality: quality, frugal: frugal)
        w = width; h = height; res = knobs.double("RES") ?? 1
        target = engine.gpu.tex(width, height, .bgra8Unorm_srgb, [.renderTarget, .shaderRead], .shared)
        engine.frozen = true
        engine.journey.deterministic = true
        engine.world.quietMoments = true
        if let g = knobs.float("GRAIN") { engine.grain = g }
    }
    struct Shot {
        var s: [String: String] = [:]
        init(_ text: String) {
            for p in text.split(separator: ",") {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                s[kv[0].lowercased()] = kv.count > 1 ? kv[1] : "1"
            }
        }
        func f(_ k: String) -> Float? { s[k].flatMap(Float.init) }
        func i(_ k: String) -> Int? { s[k].flatMap(Int.init) }
        static let own: Set<String> = ["place", "secs", "travel", "to", "n", "dt", "desk", "len", "label", "caption", "screens", "warm", "air", "real", "rush", "alone", "scale"]
        var label: String { s["label"] ?? s.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
    }
    private var script: DeskScript?, clock: Float = 0, screens = V2(), air = false
    private lazy var airPSO = try? engine.gpu.pso("fsq_vs", "stir_show_fs", format: target.pixelFormat, samples: 1, depth: false, blend: .additive)
    private let base = knobs
    func begin(_ shot: Shot) {
        knobs = base
        for (k, v) in shot.s where !Shot.own.contains(k) { knobs[k.uppercased()] = v }
        knobs.settle()
        engine.world.readKnobs()
        engine.world.desk.reset(); engine.shared.stir.reset()
        engine.world.perch.reset()
        script = shot.s["desk"].map(DeskScript.init)
        screens = V2(shot.f("screens") ?? 0, 0)
        twin = shot.f("twin").map(Double.init)
        clock = 0
        engine.journey.force(index: shot.i("place") ?? 0, travel: travel(shot, 0), to: shot.i("to"))
        // real=1: the day's own route, as the app follows it (with date= and hour=: also into the next day)
        if shot.s["real"] != nil { engine.frozen = false; engine.journey.deterministic = false; engine.journey.wall = engine.world.wallClock; engine.followItinerary() }
        if shot.s["caption"] != nil { engine.showCaption(shot.i("place") ?? 0) }
        air = shot.s["air"] != nil
        // most of the wait only moves the clock on; the last seconds are drawn, with the pretend desktop there
        let warm = shot.f("warm") ?? 4
        var left = (shot.f("secs") ?? 6) - warm
        while left > 0 { engine.step(Double(min(left, 1.0 / 30))); left -= 1.0 / 30 }
        clock = -warm
        for _ in 0..<Int(warm * 60) { step(1.0 / 60); draw() }
    }
    private func travel(_ s: Shot, _ k: Float) -> Double? {
        guard let t = s.s["travel"] else { return nil }
        let r = t.split(separator: ">").compactMap { Double($0) }
        guard let a = r.first, a >= 0 else { return nil }
        return r.count > 1 ? min(0.9999, a + (r[1] - a) * Double(k)) : a
    }
    func step(_ dt: Float) {
        clock += dt
        script?.apply(engine.world, t: clock, dt: dt, aspect: Float(w) / Float(h))
        engine.step(Double(dt))
    }
    func seek(_ shot: Shot, _ k: Float) {
        if let p = travel(shot, k), (shot.s["travel"] ?? "").contains(">") { engine.journey.seek(p) }
    }
    @discardableResult func draw(wait: Bool = true) -> Double {
        let cmd = engine.gpu.queue.makeCommandBuffer()!
        if let s = twin {               // twin=1.54: as a second screen beside a main one of that shape shows it (one picture for both)
            let v = Engine.covering(target, s)
            engine.picture(cmd, engine.same.targets, area: V2(Float(v.width), Float(v.height)), scale: res)
            engine.show(cmd, target, engine.same.targets, shape: s, main: abs(s - Double(w) / Double(h)) < 0.01, scale: 1)
        } else { engine.render(cmd, target: target, screens: screens, scale: res) }
        if air, let p = airPSO {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target; d.colorAttachments[0].loadAction = .load
            if let e = cmd.makeRenderCommandEncoder(descriptor: d) {
                e.setRenderPipelineState(p); engine.shared.stir.bind(e)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
            }
        }
        cmd.commit()
        if wait { cmd.waitUntilCompleted(); if let e = cmd.error { print("GPU error:", e) } }
        return wait ? cmd.gpuEndTime - cmd.gpuStartTime : 0
    }
    /// The picture, with the pretend windows drawn over it.
    func image() -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: info), let p = c.data else { return nil }
        target.getBytes(p, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        overlay(c)
        return c.makeImage()
    }
    /// A plain window with its shadow, as macOS would draw it in front of the wallpaper.
    func overlay(_ c: CGContext) {
        guard let s = script else { return }
        let W = CGFloat(w), H = CGFloat(h), u = H / 1080
        for (_, r) in s.rects(at: clock).reversed() {
            let q = CGRect(x: CGFloat(r.x) * W, y: (1 - CGFloat(r.w)) * H, width: CGFloat(r.z - r.x) * W, height: CGFloat(r.w - r.y) * H)
            let path = CGPath(roundedRect: q, cornerWidth: 10 * u, cornerHeight: 10 * u, transform: nil)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 34 * u, color: CGColor(gray: 0, alpha: 0.5))
            c.addPath(path); c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fillPath()
            c.restoreGState()
            c.saveGState()
            c.addPath(path); c.clip()
            c.setFillColor(CGColor(gray: 0.88, alpha: 1)); c.fill(CGRect(x: q.minX, y: q.maxY - 28 * u, width: q.width, height: 28 * u))
            for (i, col) in [CGColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), CGColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1), CGColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)].enumerated() {
                c.setFillColor(col); c.fillEllipse(in: CGRect(x: q.minX + (12 + CGFloat(i) * 20) * u, y: q.maxY - 20 * u, width: 12 * u, height: 12 * u))
            }
            c.restoreGState()
        }
        let p = engine.world.desk.pointer
        c.setFillColor(CGColor(gray: 1, alpha: 0.9)); c.setStrokeColor(CGColor(gray: 0, alpha: 0.7)); c.setLineWidth(1.2 * u)
        let o = CGPoint(x: CGFloat(p.x) * W, y: (1 - CGFloat(p.y)) * H)
        c.move(to: o); c.addLine(to: CGPoint(x: o.x, y: o.y - 17 * u)); c.addLine(to: CGPoint(x: o.x + 12 * u, y: o.y - 12 * u)); c.closePath(); c.drawPath(using: .fillStroke)
    }

    static func option(_ a: [String], _ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
    static func size(_ a: [String], _ def: (Int, Int)) -> (Int, Int) {
        let p = (option(a, "--size") ?? "").split(separator: "x").compactMap { Int($0) }
        return p.count == 2 ? (p[0], p[1]) : def
    }
    static func shots(_ a: [String]) -> [Shot] {
        var out: [Shot] = [], i = 1
        while i < a.count { if a[i].hasPrefix("--") { i += 2; continue }; out.append(Shot(a[i])); i += 1 }
        return out
    }

    static func sheet(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (1280, 720)), list = shots(a)
        guard !list.isEmpty, let r = try? ShotRunner(width: tw, height: th, quality: Quality(rawValue: option(a, "--quality") ?? "high") ?? .high) else { print("nothing to draw"); return 1 }
        var tiles: [(CGImage, String)] = []
        for s in list {
            r.begin(s)
            let n = max(1, s.i("n") ?? 1), dt = s.f("dt") ?? 0.5
            var gpu = 0.0
            for k in 0..<n {
                var left = k == 0 ? 1.0 / 60 : dt
                while left > 0.0001 {
                    let d = min(left, 1.0 / 60)
                    left -= d
                    r.step(d)
                    if n > 1 { r.seek(s, k == 0 ? 0 : (Float(k) - left / dt) / Float(n - 1)) }
                    gpu = r.draw()
                }
                if let img = r.image() { tiles.append((img, s.label + (n > 1 ? "  +\(String(format: "%.1f", Float(k) * dt))s" : "") + String(format: "  %.1f ms", gpu * 1000))) }
            }
        }
        let cols = min(tiles.count, option(a, "--cols").flatMap(Int.init) ?? 3), rows = (tiles.count + cols - 1) / cols
        let bar = tiles.count > 1 ? max(16, th / 30) : 0
        guard let c = CGContext(data: nil, width: cols * tw, height: rows * (th + bar), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 1 }
        c.setFillColor(CGColor(gray: 0.08, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        for (i, (img, label)) in tiles.enumerated() {
            let x = i % cols * tw, y = (rows - 1 - i / cols) * (th + bar)
            c.draw(img, in: CGRect(x: x, y: y, width: tw, height: th))
            guard bar > 0 else { continue }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Menlo" as CFString, CGFloat(bar) * 0.55, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.85, alpha: 1)]))
            c.textPosition = CGPoint(x: CGFloat(x) + 6, y: CGFloat(y + th) + CGFloat(bar) * 0.3)
            CTLineDraw(line, c)
        }
        let jpg = a[0].hasSuffix(".jpg")
        guard let img = c.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[0]) as CFURL, (jpg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { return 1 }
        CGImageDestinationAddImage(d, img, jpg ? [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary : nil)
        print("\(a[0]): \(tiles.count) pictures, \(cols) x \(rows)")
        return CGImageDestinationFinalize(d) ? 0 : 1
    }

    /// Crawling edges and sparkle, which a still can't show: every pixel over 30 frames against the average of its
    /// neighbours in time (steady motion scores about 0, flicker high; 0…255), over a 16 x 9 grid.
    static func steady(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (3840, 2160)), list = shots(["-"] + a)
        guard !list.isEmpty, let r = try? ShotRunner(width: tw, height: th, quality: .high) else { print("nothing to measure"); return 1 }
        r.engine.grain = 0
        let gx = 16, gy = 9, frames = 30
        var px = [UInt8](repeating: 0, count: tw * th * 4)
        for s in list {
            r.begin(s)
            var last: [[Float]] = [], sum = [Double](repeating: 0, count: gx * gy), bad = [Double](repeating: 0, count: gx * gy)
            for _ in 0..<frames {
                r.step(1.0 / 60); r.draw()
                r.target.getBytes(&px, bytesPerRow: tw * 4, from: MTLRegionMake2D(0, 0, tw, th), mipmapLevel: 0)
                // every third pixel each way is plenty
                var l = [Float](); l.reserveCapacity((tw / 3 + 1) * (th / 3 + 1))
                px.withUnsafeBufferPointer { p in
                    for y in stride(from: 0, to: th, by: 3) { for x in stride(from: 0, to: tw, by: 3) {
                        let i = (y * tw + x) * 4
                        l.append(0.0722 * Float(p[i]) + 0.7152 * Float(p[i + 1]) + 0.2126 * Float(p[i + 2]))
                    } }
                }
                last.append(l)
                guard last.count == 3 else { continue }
                var k = 0
                for y in stride(from: 0, to: th, by: 3) { for x in stride(from: 0, to: tw, by: 3) {
                    let d = Double(abs(last[1][k] - (last[0][k] + last[2][k]) * 0.5)), c = y * gy / th * gx + x * gx / tw
                    sum[c] += d; if d > 12 { bad[c] += 1 }
                    k += 1
                } }
                last.removeFirst()
            }
            let per = Double((tw / 3) * (th / 3) * (frames - 2)) / Double(gx * gy)
            let order = sum.indices.sorted { sum[$0] > sum[$1] }.prefix(5)
            print(s.label)
            print(String(format: "  restless %.2f on average, %.2f%% of the pixels jump by more than 12 of 255", sum.reduce(0, +) / per / Double(gx * gy), bad.reduce(0, +) / per / Double(gx * gy) * 100))
            print("  worst parts (middle, across x down): " + order.map { String(format: "%.2f x %.2f: %.1f (%.0f%% jump)", (Double($0 % gx) + 0.5) / Double(gx), (Double($0 / gx) + 0.5) / Double(gy), sum[$0] / per, bad[$0] / per * 100) }.joined(separator: ", "))
        }
        return 0
    }

    /// What the places keep in the graphics memory: each one built, then each one visited in turn.
    static func memory(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (3840, 2160)), list = shots(["-"] + a)
        guard !list.isEmpty, let r = try? ShotRunner(width: tw, height: th, quality: Quality(rawValue: option(a, "--quality") ?? "high") ?? .high)
        else { print("nothing to look at"); return 1 }
        func mb() -> Int { r.engine.gpu.device.currentAllocatedSize >> 20 }
        print("ready: \(mb()) MB")
        for s in list {
            let before = mb()
            r.begin(s)
            var took: [String] = []
            for _ in 0..<6 { r.step(1.0 / 60); let t = Date(); r.draw(); took.append(String(format: "%.0f", Date().timeIntervalSince(t) * 1000)) }
            print("\(s.label): \(mb()) MB (\(mb() >= before ? "+" : "")\(mb() - before)), first pictures \(took.joined(separator: " ")) ms")
        }
        return 0
    }

    /// The journey's rules, without a picture: what is chosen from the menu ends when it should, trips keep their length, nothing jumps.
    static func rules() -> Int32 {
        var failed = 0
        func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "WRONG ") + what); if !ok { failed += 1 } }
        func new(_ day: UInt64 = 7) -> Journey {
            let c = Place.cards, j = Journey(arrives: c.map(\.arrives), leaves: c.map(\.leaves), nightOnly: c.map(\.alwaysNight))
            j.scheduled = true
            j.buildItinerary { i in Float((UInt64(i &+ 1) &* 0x9E37_79B9_7F4A_7C15 ^ day &* 0xD6E8_FEB8_6659_FD93) >> 40) / Float(1 << 24) }
            return j
        }
        /// lets it run from now to `end` (seconds of the day; past midnight the clock starts again), a second at a time
        func run(_ j: Journey, to end: Double) -> (moves: Int, jump: Double) {
            var moves = 0, was = j.index, p = j.travelP, jump = 0.0, now = j.wall
            while now < end {
                now += 1; j.wall = now.truncatingRemainder(dividingBy: 86400); j.advance(1)
                if j.index != was { moves += 1; was = j.index; p = nil }
                if let a = p, let b = j.travelP { jump = max(jump, abs(b - a)) }
                p = j.travelP
            }
            return (moves, jump)
        }
        func begin(_ h: Double) -> Journey { let j = new(); j.wall = h * 3600; j.syncToSchedule(); return j }
        let plain = begin(9), usual = run(plain, to: 33 * 3600).moves
        check(usual > 40, "a day and a night have \(usual) moves")
        for h in [10.0, 17.9, 23.2, 23.9] {
            let j = begin(h), other = (j.index + 3) % j.count
            j.go(to: other)
            _ = run(j, to: h * 3600 + 200)
            check(j.index == other, "\(h) h: the chosen place is reached")
            let m = run(j, to: 33 * 3600).moves, k = begin(33 - 24); k.wall = j.wall
            check(m > 8, "\(h) h: the journey goes on afterwards, also over midnight (\(m) moves)")
            check(j.index == k.index || j.travelP != nil, "\(h) h: the next morning it is where everybody is")
        }
        do {
            let j = begin(18); j.go(to: (j.index + 1) % j.count); _ = run(j, to: 18.1 * 3600)
            j.wall = 8 * 3600                                    // a night's sleep
            let m = run(j, to: 12 * 3600).moves
            check(m > 3, "after a night's sleep it goes on (\(m) moves by noon)")
        }
        do {
            let j = begin(10); j.startTour(); var worst = 0.0
            while j.travelP ?? 0 < 0.85 { j.advance(0.1) }
            let before = j.travelP!; j.endTour(); j.advance(0.1)
            check((j.travelP ?? 1) >= before, "ending the tour on the way does not go back")
            let k = begin(10); k.travelNow(); while k.travelP ?? 0 < 0.55 { k.advance(0.1) }
            let at = k.travelP!; k.startTour(); k.advance(0.1); worst = abs((k.travelP ?? 1) - at)
            check(worst < 0.02, "starting the tour on the way does not jump")
            while k.travelP != nil { k.advance(0.1) }
            check(k.touring, "and the tour goes on from there")
        }
        do {
            let j = begin(10); var arrived = 0; j.arriveHandlers.append { _ in arrived += 1 }
            j.go(to: (j.index + 2) % j.count); for _ in 0..<30 { j.advance(0.1) }
            let p = j.travelP ?? -1; j.go(to: j.next); j.advance(0.1)
            check(j.travelP ?? -1 > p && p > 0, "choosing the place we are going to changes nothing")
            for _ in 0..<2000 where j.travelP != nil { j.advance(0.1) }
            check(arrived == 1, "it arrives once")
        }
        // two big screens on one GPU that can't draw both at full size: a frame costs 2.5 ms and up to 9.5 more by its size; it is
        // always the second one that comes late
        func share(_ fair: Bool, _ minutes: Int) -> (sizes: [Double], rests: Bool, load: Double) {
            var p = [PictureSize(), PictureSize()], load = 0.0, now = 1000.0
            for i in 0..<2 { _ = p[i].show(1) }
            for _ in 0..<(minutes * 3600) {
                now += 1.0 / 60
                let fps = p.map { $0.restUntil > now ? 30 : 60 }
                load = zip(p, fps).reduce(0) { $0 + Double($1.1) * (0.0025 + 0.0095 * $1.0.scale * $1.0.scale) }
                let cost = load / zip(p, fps).reduce(0) { $0 + Double($1.1) * $1.0.scale * $1.0.scale }
                for i in 0..<2 {
                    _ = p[i].show(1 + (fps[i] < 45 ? 200_000 : 0))
                    var o = PictureSize.Others(); let q = p[1 - i]
                    if fair { o.least = q.scale; o.sharpest = q.scale > 0.7 ? q.scale : 0; o.resting = fps[1 - i] < 45; o.asking = now - q.asked < 1 }
                    _ = p[i].frame(now: now, fps: fps[i], late: i == 1 && load > 0.92 ? 12 : 0, load: load, cost: cost, others: o)
                }
            }
            return (p.map(\.scale), p[1].restUntil > now, load)
        }
        for m in [1, 5, 30] {
            let r = share(true, m), o = share(false, m)
            check(abs(r.sizes[0] - r.sizes[1]) < 0.11 && !r.rests && r.load < 1, String(format: "after %d min two screens share the GPU: %.0f%% and %.0f%% of full size%@ (without asking each other %.0f%% and %.0f%%%@)", m,
                r.sizes[0] * 100, r.sizes[1] * 100, r.rests ? ", one at half its rate" : "", o.sizes[0] * 100, o.sizes[1] * 100, o.rests ? ", one at half its rate" : ""))
        }
        // one picture for two screens (SamePicture): macOS takes 3 ms for each screen and frame, a picture costs 3 ms and up to 6.5 more
        // by its size (as measured on an M3 with a 4K screen beside its own); another app wants `busy` of the GPU for the first `until` seconds
        func same(_ busy: Double, _ until: Double, _ seconds: Int, bursts: Double = 0) -> (size: Double, fps: Int, stumbled: Double, last: Double, changes: Int) {
            var p = PictureSize(start: 0.7, patience: 90, full: 0.5, low: 0.6), now = 1000.0, stumbled = 0.0, last = 0.0, shown = 0
            var recent = [Bool](repeating: false, count: 30), fps = 60, changes = 0
            while now < 1000 + Double(seconds) {
                let was = fps
                defer { if fps != was { changes += 1 } }
                let busy = now - 1000 < until && (bursts == 0 || Int((now - 1000) / bursts) % 2 == 1) ? busy : 0
                fps = p.restUntil > now ? 30 : 60
                now += 1 / Double(fps); shown += 1
                if p.show(1 + (fps < 45 ? 200_000 : 0)) { recent = recent.map { _ in false } }
                let load = Double(fps) * (0.003 + 0.0065 * p.scale * p.scale), all = load + Double(2 * fps) * 0.003 + busy
                let late = all > 0.97 && shown % 3 == 0
                if late { stumbled += 1 / Double(fps); last = now - 1000 }
                recent.removeFirst(); recent.append(late)
                if p.frame(now: now, fps: fps, late: recent.filter { $0 }.count, load: load, cost: load * (1 + 1.5 * busy) / (Double(fps) * p.scale * p.scale), span: 0.49 + 0.78 * load + busy) { recent = recent.map { _ in false } }
            }
            return (p.scale, fps, stumbled, last, changes)
        }
        for (busy, until, seconds, name) in [(0.0, 0.0, 600, "nothing else running"), (0.15, 1e9, 600, "another app takes 15%"), (0.5, 1e9, 600, "a game takes half of it"), (0.5, 600, 1800, "a game ends after ten minutes")] {
            let r = same(busy, until, seconds)
            check(r.stumbled < (busy > 0.4 ? 8 : 0.7) && r.last < max(until, 620) && (until > 1e8 && busy > 0.4 || r.fps == 60),
                  String(format: "one picture for two screens, %@: %.0f%% of full size at %d fps, %.1f s of late frames, the last after %.0f s", name, r.size * 100, r.fps, r.stumbled, r.last))
        }
        let b = same(0.5, 1e9, 1200, bursts: 12)
        check(b.changes <= 20 && b.stumbled < 15, String(format: "one picture for two screens, another app needs half the GPU for 12 s, again and again: %d changes of rate and %.1f s of late frames in 20 min", b.changes, b.stumbled))
        // on battery the picture stays smaller, and grows again when the Mac is plugged in
        var p = PictureSize(), now = 1000.0, sizes = [Double]()
        for most in [1, PictureSize.thrifty, 1] {
            PictureSize.most = most
            for _ in 0..<1800 {
                now += 1 / 30.0; _ = p.show(1)
                _ = p.frame(now: now, fps: 30, late: 0, load: 0.3 * p.scale * p.scale, cost: 0.01)
            }
            sizes.append(p.scale)
        }
        check(sizes[0] == 1 && sizes[1] == PictureSize.thrifty && sizes[2] == 1, "on battery the picture is \(Int(sizes[1] * 100))% of full size, plugged in \(Int(sizes[2] * 100))%")
        print(failed == 0 ? "all rules hold" : "\(failed) WRONG"); return failed == 0 ? 0 : 1
    }

    /// A grand tour as the app makes it, every place built when its turn comes: what is kept in the graphics memory, how long
    /// the journey waits for each place, and the slowest pictures of each trip.
    static func tour(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (960, 540))
        let t0 = CACurrentMediaTime()
        guard let r = try? ShotRunner(width: tw, height: th, quality: .high, frugal: true) else { return 1 }
        let e = r.engine, j = e.journey, dt: Float = 1 / 30
        func mb() -> Int { e.gpu.device.currentAllocatedSize >> 20 }
        print(String(format: "no place built: %d MB, after %.0f ms", mb(), (CACurrentMediaTime() - t0) * 1000))
        e.frozen = false; j.deterministic = false
        e.followItinerary()
        r.step(dt); r.draw()
        print(String(format: "first picture after %.0f ms", (CACurrentMediaTime() - t0) * 1000))
        Thread.sleep(forTimeInterval: 0.3); r.step(dt); r.draw()
        print("only \(e.currentName): \(mb()) MB"); fflush(stdout)
        j.startTour()
        var most = 0, waited = 0.0, was: Double?, seen = 1, since = 0, due = 0.0
        var wait: [Double] = [], start: [Double] = [], middle: [Double] = [], steps = 0.0
        func worst(_ a: [Double]) -> String { a.sorted(by: >).prefix(4).map { String(format: "%.0f", $0) }.joined(separator: " ") + String(format: " (usual %.0f)", a.isEmpty ? 0 : a.sorted()[a.count / 2]) }
        var moved = Date()
        while j.touring, Date().timeIntervalSince(moved) < 40 {
            func picture() -> Double {
                // (at an even 60 pictures a second, as on a screen)
                due = max(due + 1.0 / 60, CACurrentMediaTime()); Thread.sleep(forTimeInterval: max(0, due - CACurrentMediaTime()))
                let t = CACurrentMediaTime(); r.draw(); most = max(most, mb())
                return (CACurrentMediaTime() - t) * 1000
            }
            // (a stay is only looked at for a moment: the rest of its minute just passes)
            if j.travelP == nil, !j.waiting { for _ in 0..<600 where j.travelP == nil && !j.waiting && j.touring { r.step(dt) } }
            let t1 = CACurrentMediaTime(); r.step(dt)
            steps = max(steps, (CACurrentMediaTime() - t1) * 1000)
            if j.waiting { let t = Date(); wait.append(picture()); waited += Date().timeIntervalSince(t); continue }
            // what can go wrong happens as a trip starts, as the next place comes into view and as it ends
            if let p = j.travelP, was != nil { since = p > 0.49 && was! <= 0.49 ? 0 : since + 1 } else { since = 0 }
            // (the middle of a trip is passed over, but not the time a place needs to get ready behind the scenes: 4 s at the very least)
            if since == 40, j.travelP ?? 1 < 0.49 { let t = Date(); while !e.stops[j.next].settled, Date().timeIntervalSince(t) < 4 { Thread.sleep(forTimeInterval: 0.02) } }
            if since < 40 || since % 40 == 0 || j.travelP == nil || j.travelP! > 0.995 {
                let ms = picture()
                if (j.travelP ?? 1) < 0.49 { start.append(ms) } else { middle.append(ms) }
            }
            if was != nil, j.travelP == nil {
                seen += 1; moved = Date()
                Thread.sleep(forTimeInterval: 0.05)
                print("\(e.currentName): waited \(Int(waited * 1000)) ms; slowest pictures: meanwhile \(worst(wait)), setting off \(worst(start)), coming into view \(worst(middle)); slowest step \(Int(steps)) ms; \(most) MB on the way, \(mb()) MB now")
                fflush(stdout)
                most = 0; wait = []; start = []; middle = []; waited = 0; steps = 0
            }
            was = j.travelP
        }
        print("\(seen) places seen, \(RestingStop.drawn) pictures of a place that was not ready")
        return seen == Place.count && RestingStop.drawn == 0 ? 0 : 1
    }

    // A fixed amount of work, about as long as a scene, to compare with.
    private static let yardstick = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 pos [[position]]; };
    vertex V yard_vs(uint i [[vertex_id]]) { V o; o.pos = float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0); return o; }
    fragment half4 yard_fs(V in [[stage_in]]) {
      float2 p = in.pos.xy * 0.0031; float s = 0.0;
      for (int i = 0; i < 26; i++) { p = float2(sin(p.y * 1.7 + float(i)), cos(p.x * 1.3 - s)) * 1.1 + p * 0.3; s += fract(p.x * 7.0 + p.y); }
      return half4(half3(s * 0.04), 1.0h);
    }
    """
    /// how long it takes when nothing else uses the GPU (Apple M5), ms
    private static let yardQuiet = 3.3
    /// Other apps share the GPU, so most frames take longer than they need. The quickest of many are the ones nobody got in
    /// the way of: they say what the scene costs. The yardstick tells whether there were any.
    static func time(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (3840, 2160)), list = shots(["-"] + a)
        guard !list.isEmpty, let r = try? ShotRunner(width: tw, height: th, quality: Quality(rawValue: option(a, "--quality") ?? "high") ?? .high),
              let lib = try? r.engine.gpu.device.makeLibrary(source: yardstick, options: nil) else { print("nothing to time"); return 1 }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "yard_vs"); d.fragmentFunction = lib.makeFunction(name: "yard_fs")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        guard let pso = try? r.engine.gpu.device.makeRenderPipelineState(descriptor: d) else { return 1 }
        let into = r.engine.gpu.tex(3840, 2160, .rgba16Float, [.renderTarget], .private)
        func yard() -> Double {
            let cmd = r.engine.gpu.queue.makeCommandBuffer()!, p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = into; p.colorAttachments[0].loadAction = .dontCare; p.colorAttachments[0].storeAction = .store
            let e = cmd.makeRenderCommandEncoder(descriptor: p)!
            e.setRenderPipelineState(pso); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
            cmd.commit(); cmd.waitUntilCompleted()
            return (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        }
        // each=5: every picture of the first 1.5 seconds, the quickest of so many runs (what a dragged window costs); all shots take turns
        if let runs = list[0].f("each").map(Int.init) {
            var best = [[Double]](repeating: [Double](repeating: 1e9, count: 90), count: list.count)
            for _ in 0..<runs { for (k, s) in list.enumerated() { r.begin(s); for i in 0..<90 { r.step(1.0 / 60); best[k][i] = min(best[k][i], r.draw() * 1000) } } }
            for (k, s) in list.enumerated() {
                print(s.label); print("  " + stride(from: 0, to: 90, by: 3).map { String(format: "%.1f", (best[k][$0] + best[k][$0 + 1] + best[k][$0 + 2]) / 3) }.joined(separator: " "))
                if k > 0 { print("  more than the first: " + stride(from: 0, to: 90, by: 9).map { i in String(format: "%.2f", (0..<9).reduce(0) { $0 + best[k][i + $1] - best[0][i + $1] } / 9) }.joined(separator: " ")) }
            }
            return 0
        }
        for s in list {
            r.begin(s)
            let timer = PassTimer(r.engine.gpu.device)
            r.engine.timer = timer
            var scene: [Double] = [], ref: [Double] = [], cpu: [Double] = []
            for i in 0..<130 {
                r.step(1.0 / 60)
                let y = yard()
                timer?.start()
                let t0 = CACurrentMediaTime(), g = r.draw() * 1000
                if i < 10 { continue }
                timer?.collect()
                ref.append(y); scene.append(g); cpu.append((CACurrentMediaTime() - t0) * 1000 - g)
            }
            r.engine.timer = nil
            scene.sort(); ref.sort(); cpu.sort()
            print(s.label)
            print(String(format: "  %.2f ms a frame   (typical right now, with other apps: %.1f; CPU %.2f ms)%@", (scene[0] + scene[1] + scene[2]) / 3, scene[scene.count / 2], cpu[cpu.count / 2],
                         ref[2] > yardQuiet * 1.08 ? String(format: "   NOT RELIABLE: the GPU never ran free (%.2f instead of %.2f), measure again", ref[2], yardQuiet) : ""))
            if let t = timer { print(t.report(best: true)) }
        }
        return 0
    }

    /// What a picture costs the processor, drawn at 60 a second as two screens that share it do: once made, twice shown. Millions of instructions
    /// (they come out the same however fast the processor runs just then), and its time outside and inside macOS.
    static func cost(_ a: [String]) -> Int32 {
        let list = shots(["-"] + a), W = 3600, H = 2338
        guard !list.isEmpty, let r = try? ShotRunner(width: W, height: H, quality: .high) else { print("nothing to count"); return 1 }
        let e = r.engine, second = e.gpu.tex(3840, 2160, .bgra8Unorm_srgb, [.renderTarget, .shaderRead], .private), shape = Double(W) / Double(H)
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let tick = Double(tb.numer) / Double(tb.denom) / 1e9
        func used() -> (user: Double, system: Double, work: Double) {
            var i = rusage_info_v6()
            _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) } }
            return (Double(i.ri_user_time) * tick, Double(i.ri_system_time) * tick, Double(i.ri_instructions))
        }
        func own() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
        for s in list {
            r.begin(s)
            let n = Int((s.f("len") ?? 4) * 60), scale = s.f("scale").map(Double.init) ?? 0.7, both = s.s["alone"] == nil
            var part = [0.0, 0, 0, 0], last: MTLCommandBuffer?
            func frame() {
                let t0 = own()
                r.step(1.0 / 60)
                let t1 = own(), c = e.gpu.queue.makeCommandBuffer()!
                e.picture(c, e.same.targets, area: V2(Float(W), Float(H)), scale: scale)
                let t2 = own()
                e.show(c, r.target, e.same.targets, shape: shape, main: true, scale: 1)
                let t3 = own()
                if s.s["rush"] != nil { return }          // (only what comes before the hand-over, over and over: for a profiler)
                c.commit(); last = c
                if both, let d = e.gpu.queue.makeCommandBuffer() { e.show(d, second, e.same.targets, shape: shape, main: false, scale: 1); d.commit(); last = d }
                let t4 = own()
                for (i, x) in [t1 - t0, t2 - t1, t3 - t2, t4 - t3].enumerated() { part[i] += x }
            }
            for _ in 0..<30 { autoreleasepool { frame() } }
            last?.waitUntilCompleted()
            part = [0, 0, 0, 0]
            var next = CACurrentMediaTime()
            let was = used()
            for _ in 0..<n {
                autoreleasepool { frame() }
                next += 1.0 / 60
                let left = next - CACurrentMediaTime()
                if s.s["rush"] == nil, left > 0 { usleep(UInt32(left * 1e6)) } else { next = CACurrentMediaTime() }
            }
            last?.waitUntilCompleted()
            let now = used(), k = 1e6 / Double(n)
            print(String(format: "%6.2f M instructions   %5.0f us outside macOS, %5.0f inside   (step %4.0f, picture %4.0f, show %4.0f, second %4.0f)   %@", (now.work - was.work) / 1e6 / Double(n),
                         (now.user - was.user) * k, (now.system - was.system) * k, part[0] * k, part[1] * k, part[2] * k, part[3] * k, s.label))
        }
        return 0
    }

    static func film(_ a: [String]) -> Int32 {
        let (tw, th) = size(a, (1920, 1080)), list = shots(a), fps = option(a, "--fps").flatMap(Int.init) ?? 60
        guard !list.isEmpty, let r = try? ShotRunner(width: tw, height: th, quality: .high) else { print("nothing to film"); return 1 }
        let url = URL(fileURLWithPath: a[0])
        try? FileManager.default.removeItem(at: url)
        guard let out = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return 1 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: tw, AVVideoHeightKey: th,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: option(a, "--mbit").flatMap(Double.init).map { Int($0 * 1e6) } ?? tw * th * 9,
                                              AVVideoExpectedSourceFrameRateKey: fps]])
        input.expectsMediaDataInRealTime = false
        let pool = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: tw, kCVPixelBufferHeightKey as String: th])
        out.add(input); out.startWriting(); out.startSession(atSourceTime: .zero)
        var no = 0
        for s in list {
            r.begin(s)
            let n = Int((s.f("len") ?? 4) * Float(fps))
            for k in 0..<n {
                r.step(1 / Float(fps))
                r.seek(s, Float(k) / Float(max(1, n - 1)))
                r.draw()
                while !input.isReadyForMoreMediaData { usleep(2000) }
                var pb: CVPixelBuffer?
                guard let pp = pool.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pp, &pb) == kCVReturnSuccess, let pb else { return 1 }
                CVPixelBufferLockBaseAddress(pb, [])
                let base = CVPixelBufferGetBaseAddress(pb)!, row = CVPixelBufferGetBytesPerRow(pb)
                r.target.getBytes(base, bytesPerRow: row, from: MTLRegionMake2D(0, 0, tw, th), mipmapLevel: 0)
                if let c = CGContext(data: base, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { r.overlay(c) }
                CVPixelBufferUnlockBaseAddress(pb, [])
                pool.append(pb, withPresentationTime: CMTime(value: CMTimeValue(no), timescale: CMTimeScale(fps)))
                no += 1
            }
        }
        input.markAsFinished()
        let g = DispatchGroup(); g.enter(); out.finishWriting { g.leave() }; g.wait()
        print("\(a[0]): \(no) frames, \(String(format: "%.1f", Double(no) / Double(fps))) s, \(out.status == .completed ? "ok" : "failed: \(String(describing: out.error))")")
        return out.status == .completed ? 0 : 1
    }
}
