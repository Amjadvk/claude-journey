// Claude Journey — GPU setup, the journey director, post-processing and the view that drives it.
import AppKit
import Metal
import MetalKit
import QuartzCore
import simd

enum Quality: String {
    case low, med, high
    /// fraction of the native backing resolution we render at
    var renderScale: Double { switch self { case .low: 0.5; case .med: 0.67; case .high: 1.0 } }
    var blades: Int { switch self { case .low: 90_000; case .med: 150_000; case .high: 220_000 } }
    var nebula: Int { self == .low ? 2048 : 4096 }
}

struct JourneyError: Error, CustomStringConvertible { let description: String }

final class GPU {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let lib: MTLLibrary
    static let hdr: MTLPixelFormat = .rgba16Float
    static let depthFmt: MTLPixelFormat = .depth32Float
    static let samples = 4
    /// Where the .metal sources live (a screen saver sets this to its own bundle).
    static var shaderDir: URL?
    let depthWrite: MTLDepthStencilState
    let depthRead: MTLDepthStencilState
    let depthOff: MTLDepthStencilState

    init(device: MTLDevice) throws {
        self.device = device
        guard let q = device.makeCommandQueue() else { throw JourneyError(description: "no command queue") }
        queue = q
        var dir = GPU.shaderDir ?? Bundle.main.resourceURL?.appendingPathComponent("Shaders")
        if let env = ProcessInfo.processInfo.environment["JOURNEY_SHADERS"] { dir = URL(fileURLWithPath: env) }
        guard let dir else { throw JourneyError(description: "no shader folder") }
        let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "metal" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if urls.isEmpty { throw JourneyError(description: "no shaders in \(dir.path)") }
        let src = try urls.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        lib = try device.makeLibrary(source: src, options: MTLCompileOptions())
        func ds(_ cmp: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = cmp; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        depthWrite = ds(.lessEqual, true)
        depthRead = ds(.lessEqual, false)
        depthOff = ds(.always, false)
    }

    enum Blend { case none, additive }
    func pso(_ vs: String, _ fs: String, format: MTLPixelFormat = GPU.hdr, samples: Int = GPU.samples,
             depth: Bool = true, blend: Blend = .none, alphaToCoverage: Bool = false) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        guard let v = lib.makeFunction(name: vs), let f = lib.makeFunction(name: fs) else {
            throw JourneyError(description: "missing shader \(vs)/\(fs)")
        }
        d.vertexFunction = v
        d.fragmentFunction = f
        d.colorAttachments[0].pixelFormat = format
        if depth { d.depthAttachmentPixelFormat = GPU.depthFmt }
        d.rasterSampleCount = samples
        d.isAlphaToCoverageEnabled = alphaToCoverage
        if blend == .additive {
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        }
        return try device.makeRenderPipelineState(descriptor: d)
    }

    func buf<T>(_ a: [T]) -> MTLBuffer {
        a.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared)! }
    }

    func tex(_ w: Int, _ h: Int, _ fmt: MTLPixelFormat, _ usage: MTLTextureUsage, _ mode: MTLStorageMode, samples: Int = 1) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: max(w, 1), height: max(h, 1), mipmapped: false)
        d.textureType = samples > 1 ? .type2DMultisample : .type2D
        d.sampleCount = samples
        d.usage = usage
        d.storageMode = mode
        return device.makeTexture(descriptor: d)!
    }
}

/// Where a place is in the journey. Progress values are already remapped so that a place
/// leaving is fully visible for 0…~0.6 and an arriving place is fully visible from ~0.7.
enum Phase {
    case idle
    case leaving(Float)
    case arriving(Float)
}

protocol Stop: AnyObject {
    var name: String { get }
    /// How this place is entered and left. Travel is seamless when one place's `leaves` matches the
    /// next place's `arrives`; the journey only picks such pairs on its own.
    var arrives: Channel { get }
    var leaves: Channel { get }
    /// How far (radians) a secondary screen may turn to look around this place.
    var viewYawLimit: Float { get }
    /// True for a place that is always night whatever the clock (e.g. polar night). A seamless trip
    /// between it and a place lit by the clock fades through black instead when it is daytime.
    var alwaysNight: Bool { get }
    func step(dt: Float)
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase)
    /// Chooses this visit's look (camera, weather, what the mascot is doing). Called as the trip here
    /// starts, before the place comes into view.
    func prepare(_ visit: Visit)
}
extension Stop {
    var viewYawLimit: Float { 1.2 }
    var alwaysNight: Bool { false }
    func prepare(_ visit: Visit) {}
}

/// One stretch of the day's itinerary: arrive at `place` at `start`, set off for the next place at `end`
/// (wall-clock seconds since local midnight; the trip then takes `travel` seconds).
struct Leg { let place: Int; let start: Double; let end: Double }

final class Journey {
    let count: Int
    private let arrives: [Channel]
    private let leaves: [Channel]
    private let nightOnly: [Bool]
    /// set by the engine each frame: daylight weight (night-only places can't blend into day)
    var daylight: Float = 0
    var index = 0
    /// the usual time at one place (the Journey Pace menu); each leg of the day varies around it
    var stay: Double = 15 * 60
    var travel: Double = 75
    private(set) var travelP: Double?
    /// where the current trip is heading (picked when it starts)
    private(set) var target: Int?
    /// true when the trip can't be seamless (a jump picked from the menu): it fades through black
    private(set) var fading = false
    private var previous: Int?
    private var clock: Double = 0
    var arriveHandlers: [(Int) -> Void] = []
    /// called as a trip starts (and at launch) with the destination and its leg of the day (-1 if off
    /// the itinerary), so the place can choose this visit's look before it comes into view
    var willVisit: ((Int, Int) -> Void)?
    /// snapshots: always take the first matching route, no itinerary
    var deterministic = false

    // ---- the day's itinerary ----------------------------------------------------------------------
    /// When on, where the journey is follows the wall clock: every Mac with the same date (and pace)
    /// is at the same place at the same minute, so colleagues share the same moments.
    var scheduled = false
    private(set) var legs: [Leg] = []
    /// seconds since local midnight, fed by the engine each frame
    var wall: Double = 0
    /// after a jump from the menu the itinerary waits until this time before taking over again
    private var overrideUntil: Double = -1

    init(arrives: [Channel], leaves: [Channel], nightOnly: [Bool]? = nil) {
        count = arrives.count; self.arrives = arrives; self.leaves = leaves
        self.nightOnly = nightOnly ?? Array(repeating: false, count: arrives.count)
    }

    /// places reachable seamlessly from place `i`
    func routes(from i: Int) -> [Int] { (0..<count).filter { $0 != i && arrives[$0] == leaves[i] } }
    var next: Int { target ?? routes(from: index).first ?? (index + 1) % count }
    var duration: Double { fading ? min(travel, 9) : travel }

    /// Builds the day's itinerary from the day's random numbers (`r(key)` → 0…1). Routes stay seamless;
    /// at each fork the choice leans on the hour (the polar-night lake after dark, the clouds by day), and
    /// each stay is anywhere from about half to almost double the usual pace. Passing places (space, the
    /// deep) are on every loop, so their stays run a little shorter.
    func buildItinerary(r: (Int) -> Float) {
        var out: [Leg] = []
        let night: (Double) -> Bool = { w in let h = w / 3600; return h < 6.0 || h > 19.0 }
        // every day starts at the polar lake at midnight, and the route steers back there before the next
        // midnight, so the route never cuts when the date changes
        let home = count > 5 ? 5 : 0
        var place = home
        // hops from each place to home (breadth-first over the seamless routes)
        var hops = [Int](repeating: 99, count: count)
        hops[home] = 0
        var changed = true
        while changed {
            changed = false
            for p in 0..<count where hops[p] == 99 {
                if let best = routes(from: p).map({ hops[$0] }).min(), best < 99 { hops[p] = best + 1; changed = true }
            }
        }
        var t: Double = 0
        var k = 10
        while t < 86400 + stay * 2 && out.count < 5000 {
            var factor = Double(0.55 + 1.3 * r(k)); k += 1
            if place == 1 || place == 2 { factor *= 0.75 }
            var len = max(120, min(stay * 1.9, stay * factor))
            // heading home for midnight: allow for every remaining stay being a long one, and keep them short
            let homeward = t + Double(hops[place] + 1) * (stay * 1.9 + travel) > 86400
            if homeward && place != home { len = min(len, max(120, stay)) }
            // at the lake, leaving only makes sense if a whole loop back fits before midnight
            if t > 0 && place == home && (homeward || t + len + 4 * (stay + travel) > 86400) {
                // back at the lake for the night: stay through midnight, where tomorrow's route takes over
                out.append(Leg(place: place, start: t, end: max(t + len, 86400 + 600)))
                break
            }
            out.append(Leg(place: place, start: t, end: t + len))
            t += len + travel
            var opts = routes(from: place)
            // never wander somewhere that could not make it back to the lake by midnight
            if let h = opts.map({ hops[$0] }).min() {
                opts = opts.filter { hops[$0] == h || (!homeward && t + Double(hops[$0] + 1) * (stay * 1.9 + travel) <= 86400) }
            }
            if opts.isEmpty { place = (place + 1) % count; continue }
            let nightNow = night(t)
            let weights: [Float] = opts.map { o in
                var w: Float = 1
                if nightOnly[o] { w = nightNow ? 1.6 : 0.2 }               // the polar lake: evenings and nights
                if o == 6 { w = nightNow ? 0.6 : 1.8 }                      // above the clouds: mostly by day
                if o == 1 && place == 0 { w = nightNow ? 1.6 : 0.8 }        // straight up into space at night
                if let prev = out.dropLast().last, prev.place == o { w *= 0.5 }
                return w
            }
            var pick = r(k) * weights.reduce(0, +); k += 1
            place = opts.last!
            for (o, w) in zip(opts, weights) { if pick < w { place = o; break }; pick -= w }
        }
        legs = out
    }

    /// the leg of the itinerary in effect at wall time w (its travel window included)
    func legIndex(at w: Double) -> Int? {
        guard !legs.isEmpty else { return nil }
        var lo = 0, hi = legs.count - 1
        if w < legs[0].start { return 0 }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if legs[mid].start <= w { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
    /// where the itinerary wants the journey at wall time w: the leg's place, or (during the travel
    /// window at its end) the next leg's place
    private func scheduledPlace(at w: Double) -> (place: Int, leg: Int)? {
        guard let i = legIndex(at: w) else { return nil }
        if w >= legs[i].end, i + 1 < legs.count { return (legs[i + 1].place, i + 1) }
        return (legs[i].place, i)
    }
    /// the next time the itinerary changes its mind (the end of the current leg)
    private func nextChange(after w: Double) -> Double {
        guard let i = legIndex(at: w) else { return w + stay }
        return w < legs[i].end ? legs[i].end : (i + 1 < legs.count ? legs[i + 1].end : w + stay)
    }
    /// the current place and when it is next due to move on, for the menu
    var nextDeparture: Double? { scheduled && overrideUntil < wall ? legIndex(at: wall).map { legs[$0].end } : nil }

    private func pickNext() -> Int {
        let r = routes(from: index)
        if r.isEmpty { return (index + 1) % count }
        if deterministic || r.count == 1 { return r[0] }
        let fresh = r.filter { $0 != previous }
        return (fresh.isEmpty ? r : fresh).randomElement()!
    }
    private func begin(to t: Int, leg: Int = -1) {
        target = t
        fading = leaves[index] != arrives[t] || (nightOnly[index] != nightOnly[t] && daylight > 0.3)
        travelP = 0; clock = 0
        willVisit?(t, leg)
    }

    func advance(_ dt: Double) {
        clock += dt
        if travelP != nil {
            let p = clock / duration
            if p >= 1 {
                previous = index; index = target ?? next
                target = nil; fading = false; travelP = nil; clock = 0
                arriveHandlers.forEach { $0(index) }
            } else { travelP = p }
        } else if scheduled && !deterministic {
            if wall < overrideUntil { return }
            if let want = scheduledPlace(at: wall), want.place != index { begin(to: want.place, leg: want.leg) }
        } else if clock >= stay {
            begin(to: pickNext())
        }
    }
    /// Jump straight to where the itinerary says (launch, waking from sleep).
    func syncToSchedule() {
        guard scheduled, !deterministic, let want = scheduledPlace(at: wall) else { return }
        overrideUntil = -1
        index = want.place; target = nil; travelP = nil; fading = false; clock = 0
        willVisit?(index, want.leg)
    }
    func travelNow() {
        if travelP == nil {
            if scheduled { overrideUntil = nextChange(after: wall) }
            begin(to: pickNext())
        }
    }
    /// travel to a chosen place (seamless if the route allows, otherwise through black)
    func go(to i: Int) {
        guard i >= 0 && i < count else { return }
        if scheduled { overrideUntil = nextChange(after: wall) }
        if travelP != nil { index = target ?? index; target = nil; travelP = nil }
        if i != index { begin(to: i) }
    }
    /// test hook: freeze the journey at a given travel progress, optionally toward a given place
    func force(index: Int, travel p: Double?, to: Int? = nil) {
        self.index = index % count
        willVisit?(self.index, -1)
        if let p {
            begin(to: to ?? pickNext())
            travelP = p; clock = p * duration
        } else { target = nil; travelP = nil; clock = 0 }
    }
}

struct PostU { var a = V4(); var b = V4(); var c = V4() }

/// Per-screen render targets (each screen can have its own size).
final class RenderTargets {
    var w = 0, h = 0
    var sceneTex: [MTLTexture] = []
    var msaaColor, msaaDepth, b1, b1t, b2, b2t: MTLTexture?
}

final class Engine {
    let gpu: GPU
    let quality: Quality
    let world = World()
    let shared: SharedObjects
    private(set) var stops: [Stop]
    let journey: Journey
    var exposure: Float = 0.82
    var bloom: Float = 0.08
    var frozen = false   // snapshot mode: don't advance the journey clock
    var captionsOn = true
    var ambience: Ambience?

    private let downPSO, blurPSO, compositePSO: MTLRenderPipelineState
    private let mainTargets = RenderTargets()
    private var time: Float = 0
    private var lastNow: CFTimeInterval = 0
    private var captionTex: MTLTexture?
    private var captionAspect: Float = 1
    private var captionClock: Float = 99

    init(device: MTLDevice, quality: Quality) throws {
        gpu = try GPU(device: device)
        self.quality = quality
        shared = try SharedObjects(gpu: gpu, world: world)
        let space = try Engine.makeSpace(gpu: gpu, shared: shared, quality: quality, look: Engine.spaceLook(world))
        stops = [try MeadowStop(gpu: gpu, shared: shared, quality: quality),
                 space,
                 try DeepStop(gpu: gpu, shared: shared, quality: quality),
                 ProcessInfo.processInfo.environment["JOURNEY_TRAIN"] == "cabin"
                    ? try TrainCabinStop(gpu: gpu, shared: shared, quality: quality)
                    : try TrainStop(gpu: gpu, shared: shared, quality: quality),
                 try RainStop(gpu: gpu, shared: shared, quality: quality),
                 try AuroraStop(gpu: gpu, shared: shared, quality: quality),
                 try CloudsStop(gpu: gpu, shared: shared, quality: quality)]
        if let spec = ProcessInfo.processInfo.environment["JOURNEY_STUDIO"] {
            stops.append(try StudioStop(gpu: gpu, shared: shared, spec: spec))
        }
        journey = Journey(arrives: stops.map { $0.arrives }, leaves: stops.map { $0.leaves },
                          nightOnly: stops.map { $0.alwaysNight })
        downPSO = try gpu.pso("fsq_vs", "bloom_down_fs", samples: 1, depth: false)
        blurPSO = try gpu.pso("fsq_vs", "blur_fs", samples: 1, depth: false)
        compositePSO = try gpu.pso("fsq_vs", "composite_fs", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        journey.arriveHandlers.append { [weak self] i in self?.showCaption(i) }
        journey.willVisit = { [weak self] i, leg in self?.prepareVisit(i, leg: leg) }
        world.dayChanged.append { [weak self] in self?.rebuildItinerary(); self?.refreshSpace() }
        spaceBuilt = Engine.spaceLook(world)
        journey.arriveHandlers.append { [weak self] i in if self?.spacePending == true && i != 1 { self?.refreshSpace() } }
        journey.wall = world.wallClock
        rebuildItinerary()
    }

    // ---- Deep Space changes its look from day to day ----------------------------------------------
    /// Today's Deep Space: the ring plane most days, otherwise the planetrise or the nebula.
    /// JOURNEY_SPACE=a|b|c pins one, =classic the original scene.
    static func spaceLook(_ w: World) -> String {
        if let s = ProcessInfo.processInfo.environment["JOURNEY_SPACE"] { return s }
        let r = w.dayRandom(300)
        return r < 0.45 ? "c" : (r < 0.75 ? "a" : "b")
    }
    static func makeSpace(gpu: GPU, shared: SharedObjects, quality: Quality, look: String) throws -> Stop {
        if look == "classic" { return try SpaceStop(gpu: gpu, shared: shared, quality: quality) }
        let v = look.first.flatMap { "abc".contains($0) ? $0 : nil } ?? "c"
        return try SpaceAltStop(gpu: gpu, shared: shared, quality: quality, variant: v)
    }
    private var spaceBuilt = ""
    private var spacePending = false
    /// Rebuilds Deep Space for a new day's look, but only while it is out of view (it bakes its sky).
    private func refreshSpace() {
        let want = Engine.spaceLook(world)
        guard want != spaceBuilt else { spacePending = false; return }
        if journey.index == 1 || (journey.travelP != nil && journey.next == 1) { spacePending = true; return }
        if let s = try? Engine.makeSpace(gpu: gpu, shared: shared, quality: quality, look: want) {
            stops[1] = s; spaceBuilt = want; spacePending = false
        }
    }

    // ---- the day: itinerary, each visit's look, and the event of the day -------------------------
    /// JOURNEY_VISIT=<n> pins every visit's seed (snapshots)
    private let forcedVisit = ProcessInfo.processInfo.environment["JOURNEY_VISIT"].flatMap(UInt64.init)

    /// Follow the day's wall-clock itinerary (the app and the lock screen; not snapshots).
    func followItinerary() {
        journey.scheduled = true
        rebuildItinerary()
        journey.syncToSchedule()
    }

    func rebuildItinerary() {
        journey.buildItinerary(r: world.dayRandom)
        pickFeatured()
    }

    func visit(for i: Int, leg: Int) -> Visit {
        var v = Visit()
        v.leg = leg
        if let f = forcedVisit {
            v.seed = f &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(i)
        } else if journey.deterministic {
            v.seed = UInt64(i) &* 0x9E37_79B9_7F4A_7C15
        } else {
            let k = leg >= 0 ? UInt64(leg) : UInt64(world.wallClock / 60) &* 31 &+ 7777
            v.seed = (world.daySeed ^ (k &* 0xD6E8_FEB8_6659_FD93)) &+ UInt64(i) &* 0x9E37_79B9_7F4A_7C15
        }
        let s = world.season
        if v.r(901) < s.rain { v.wet = 0.35 + 0.65 * v.r(902) }
        v.snowing = s.snow > 0.15 && v.r(903) < s.snowfall
        if let w = ProcessInfo.processInfo.environment["JOURNEY_WET"].flatMap(Float.init) { v.wet = w }
        if ProcessInfo.processInfo.environment["JOURNEY_SNOWING"] != nil { v.snowing = true }
        return v
    }
    private func prepareVisit(_ i: Int, leg: Int) {
        guard i >= 0 && i < stops.count else { return }
        stops[i].prepare(visit(for: i, leg: leg))
    }

    /// One special moment a day at a set time, the same on every Mac: the rarest moment that suits the
    /// place and the light on a leg between late morning and evening.
    private func pickFeatured() {
        world.featured = nil
        guard journey.scheduled else { return }
        let legs = journey.legs
        func isNight(_ leg: Leg) -> Bool {
            let h = (leg.start + leg.end) / 7200
            return (leg.place < stops.count && stops[leg.place].alwaysNight) || h < 6.2 || h > 18.9
        }
        func fits(_ leg: Leg) -> [Moments.Info] {
            let night = isNight(leg)
            return Moments.all.filter { $0.place == leg.place && ($0.night == nil || $0.night == night) }
        }
        var chosen: (Leg, Moments.Info)?
        // some evenings (about two in five) the special moment is a legendary one: a meteor shower, a red aurora
        if world.dayRandom(503) < 0.4 {
            let evening = legs.filter { $0.start > 19 * 3600 && $0.start < 23.5 * 3600 && $0.end - $0.start > 300 }
            let pairs = evening.flatMap { leg in fits(leg).filter { $0.rarity == .legendary }.map { (leg, $0) } }
            if !pairs.isEmpty { chosen = pairs[min(pairs.count - 1, Int(world.dayRandom(504) * Float(pairs.count)))] }
        }
        if chosen == nil {
            let cands = legs.filter { $0.start > 11 * 3600 && $0.start < 21 * 3600 && $0.end - $0.start > 300 }
            guard !cands.isEmpty else { return }
            let leg = cands[min(cands.count - 1, Int(world.dayRandom(500) * Float(cands.count)))]
            let f = fits(leg).filter { $0.rarity != .legendary }
            guard let best = f.map(\.rarity).max() else { return }
            let top = f.filter { $0.rarity == best }
            chosen = (leg, top[min(top.count - 1, Int(world.dayRandom(501) * Float(top.count)))])
        }
        guard let (leg, m) = chosen else { return }
        // it comes back a couple of times during the visit, so a glance away doesn't miss it
        let gap: Double = 240
        let room = max(0, leg.end - leg.start - 120)
        let times = max(1, min(3, Int((room - m.lasts) / gap) + 1))
        let spare = max(0, room - Double(times - 1) * gap - m.lasts)
        world.featured = (m.key, leg.start + 60 + Double(world.dayRandom(502)) * spare, m.lasts, gap, times)
    }

    var currentName: String { stops[journey.index].name }
    var nextName: String { stops[journey.next].name }

    /// Advance to wall-clock `now` (shared by every screen's view, so it only counts once).
    func tick(now: CFTimeInterval) {
        if lastNow == 0 { lastNow = now; return }
        let dt = min(now - lastNow, 0.1)
        if dt <= 0 { return }
        lastNow = now
        step(dt)
    }
    func resume() { lastNow = 0 }

    func step(_ dt: Double) {
        journey.wall = world.wallClock
        if !frozen { journey.advance(dt) }
        let f = Float(dt)
        time += f
        world.travelling = journey.travelP != nil
        world.step(dt: f)
        journey.daylight = world.day
        captionClock += f
        stops[journey.index].step(dt: f)
        if journey.travelP != nil { stops[journey.next].step(dt: f) }
        if let a = ambience {
            let p = Float(journey.travelP ?? 0)
            a.update(current: currentName, next: journey.travelP != nil ? nextName : nil,
                     mix: journey.travelP == nil ? 0 : smooth(0.35, 0.85, p), world: world)
        }
    }

    // ---- captions: the place's name fades in softly, bottom left, after arriving ----------------
    func showCaption(_ i: Int) {
        guard captionsOn, i >= 0, i < stops.count else { return }
        captionTex = makeCaption(stops[i].name)
        captionClock = 0
    }
    private var captionAlpha: Float {
        let c = captionClock
        if captionTex == nil || !captionsOn || c > 9 { return 0 }
        return smooth(0.4, 2.0, c) * (1 - smooth(6.5, 9, c)) * 0.85
    }
    private func makeCaption(_ text: String) -> MTLTexture? {
        let font = NSFont.systemFont(ofSize: 84, weight: .light)
        let str = NSAttributedString(string: text, attributes: [.font: font, .kern: 9, .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(str)
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let pad: CGFloat = 40
        let w = Int(ceil(b.width + pad * 2)), h = Int(ceil(84 * 1.25 + pad * 2))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShadow(offset: .zero, blur: 18, color: NSColor(white: 0, alpha: 0.55).cgColor)
        ctx.textPosition = CGPoint(x: pad - b.minX, y: pad + 84 * 0.25)
        CTLineDraw(line, ctx)
        guard let data = ctx.data else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let t = gpu.device.makeTexture(descriptor: d) else { return nil }
        // a bitmap context's memory already starts with the top row, same as a Metal texture
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow)
        captionAspect = Float(w) / Float(h)
        return t
    }

    private func ensureTargets(_ T: RenderTargets, _ tw: Int, _ th: Int) {
        if tw == T.w && th == T.h && !T.sceneTex.isEmpty { return }
        T.w = tw; T.h = th
        T.sceneTex = (0..<2).map { _ in gpu.tex(tw, th, GPU.hdr, [.renderTarget, .shaderRead], .private) }
        T.msaaColor = gpu.tex(tw, th, GPU.hdr, .renderTarget, .memoryless, samples: GPU.samples)
        T.msaaDepth = gpu.tex(tw, th, GPU.depthFmt, .renderTarget, .memoryless, samples: GPU.samples)
        T.b1 = gpu.tex(tw / 4, th / 4, GPU.hdr, [.renderTarget, .shaderRead], .private)
        T.b1t = gpu.tex(tw / 4, th / 4, GPU.hdr, [.renderTarget, .shaderRead], .private)
        T.b2 = gpu.tex(tw / 12, th / 12, GPU.hdr, [.renderTarget, .shaderRead], .private)
        T.b2t = gpu.tex(tw / 12, th / 12, GPU.hdr, [.renderTarget, .shaderRead], .private)
    }

    private func scenePass(_ cmd: MTLCommandBuffer, _ T: RenderTargets, _ stop: Stop, _ phase: Phase, into tex: MTLTexture) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = T.msaaColor
        rp.colorAttachments[0].resolveTexture = tex
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = T.msaaDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1
        rp.depthAttachment.storeAction = .dontCare
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        CamView.yawLimit = stop.viewYawLimit
        stop.encode(e, size: V2(Float(T.w), Float(T.h)), phase: phase)
        e.endEncoding()
    }

    private func fullscreen(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ pso: MTLRenderPipelineState, _ textures: [MTLTexture?], _ u: PostU) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(pso)
        for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
        var uu = u
        e.setFragmentBytes(&uu, length: MemoryLayout<PostU>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Draws one frame for one screen. `screens` is that screen's offset from the main screen
    /// (in screen widths/heights); `primary` screens also show captions.
    func render(_ cmd: MTLCommandBuffer, target: MTLTexture, targets: RenderTargets? = nil,
                screens: V2 = V2(0, 0), primary: Bool = true) {
        let T = targets ?? mainTargets
        CamView.screensX = screens.x
        CamView.screensY = screens.y
        defer { CamView.screensX = 0; CamView.screensY = 0 }
        var m: Float = 0
        var fade: Float = 1
        let P = journey.travelP.map { Float($0) }
        let fadingTrip = journey.fading
        if let p = P, !fadingTrip { m = smooth(0.5, 0.82, p) }
        // While two places render at once, big targets (High quality at 4K) drop to ~78% resolution
        // so the crossfade keeps 60 fps; post-processing samples by UV, so this is invisible in motion.
        let both = m > 0 && m < 1 && target.width * target.height > 3_000_000
        let s = both ? 0.72 : 1.0
        ensureTargets(T, Int((Double(target.width) * s).rounded()), Int((Double(target.height) * s).rounded()))
        if let p = P {
            if fadingTrip {
                // a jump picked from the menu: fade out, then fade in at the new place
                if p < 0.5 {
                    scenePass(cmd, T, stops[journey.index], .idle, into: T.sceneTex[0])
                    fade = 1 - smooth(0.05, 0.45, p)
                } else {
                    scenePass(cmd, T, stops[journey.next], .idle, into: T.sceneTex[0])
                    fade = smooth(0.55, 0.95, p)
                }
            } else {
                if m < 1 { scenePass(cmd, T, stops[journey.index], .leaving(clamp01(p / 0.82)), into: T.sceneTex[0]) }
                if m > 0 { scenePass(cmd, T, stops[journey.next], .arriving(clamp01((p - 0.5) / 0.5)), into: T.sceneTex[1]) }
            }
        } else {
            scenePass(cmd, T, stops[journey.index], .idle, into: T.sceneTex[0])
        }
        guard let b1 = T.b1, let b1t = T.b1t, let b2 = T.b2, let b2t = T.b2t else { return }
        let fw = Float(T.w), fh = Float(T.h)
        fullscreen(cmd, b1, downPSO, [T.sceneTex[0], T.sceneTex[1]], PostU(a: V4(1 / fw, 1 / fh, m, 1.0)))
        let q = V2(Float(b1.width), Float(b1.height))
        fullscreen(cmd, b1t, blurPSO, [b1], PostU(a: V4(1 / q.x, 0, 0, 0)))
        fullscreen(cmd, b1, blurPSO, [b1t], PostU(a: V4(0, 1 / q.y, 0, 0)))
        fullscreen(cmd, b2, downPSO, [b1, b1], PostU(a: V4(1 / q.x, 1 / q.y, 0, -1)))
        let r = V2(Float(b2.width), Float(b2.height))
        fullscreen(cmd, b2t, blurPSO, [b2], PostU(a: V4(1.5 / r.x, 0, 0, 0)))
        fullscreen(cmd, b2, blurPSO, [b2t], PostU(a: V4(0, 1.5 / r.y, 0, 0)))
        // caption rectangle in UV: bottom left, ~4.2% of the screen height tall
        let ca = primary ? captionAlpha : 0
        let chH: Float = 0.042
        let chW = chH * captionAspect * Float(target.height) / Float(target.width)
        let rect = V4(0.045, 0.93 - chH, chW, chH)
        fullscreen(cmd, target, compositePSO, [T.sceneTex[0], T.sceneTex[1], b1, b2, captionTex ?? T.sceneTex[0]],
                   PostU(a: V4(m, exposure, time, bloom), b: V4(fade, ca, 0, 0), c: rect))
    }
}

// ------------------------------------------------------------------ the view on each screen
final class JourneyView: MTKView, MTKViewDelegate {
    let engine: Engine
    var renderScale: Double
    /// this screen's offset from the main screen, in screen widths/heights (extended view)
    var screens = V2(0, 0)
    var primary = true
    /// hold the current scene as a still (low battery): draw a few frames, then pause until cleared
    var holdStill = false { didSet { if holdStill != oldValue { stillFrames = 0 } } }
    private var stillFrames = 0
    /// frames left to redraw a paused view without moving time (see refreshStill)
    private var refreshFrames = 0
    /// pausing (by anyone) ends a redraw in progress, so a later resume runs normally
    /// the state the app asked for (applyPause); a redraw in progress ends in it
    var shouldPause = false
    var refreshing: Bool { refreshFrames > 0 }
    private let targets = RenderTargets()
    static let logging = ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil
    private var statFrames = 0, statGPU = 0.0, statClock = CACurrentMediaTime()

    init(frame: CGRect, engine: Engine, fps: Int) {
        self.engine = engine
        renderScale = engine.quality.renderScale
        super.init(frame: frame, device: engine.gpu.device)
        colorPixelFormat = .bgra8Unorm_srgb
        depthStencilPixelFormat = .invalid
        sampleCount = 1
        preferredFramesPerSecond = fps
        autoResizeDrawable = false
        framebufferOnly = true
        delegate = self
        updateDrawableSize()
    }
    required init(coder: NSCoder) { fatalError() }

    func updateDrawableSize() {
        let scale = (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * renderScale
        drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateDrawableSize() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); updateDrawableSize() }

    /// A paused view's picture is thrown away while the display sleeps (lid closed), leaving it black on
    /// wake. This draws the same moment again, a few times while the display comes back, then pauses again.
    func refreshStill() {
        guard isPaused, shouldPause, !holdStill, !refreshing else { return }
        refreshFrames = 3
        isPaused = false
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let refreshing = refreshFrames > 0
        if refreshing {
            refreshFrames -= 1
            if refreshFrames == 0 { isPaused = shouldPause }   // whatever was asked for meanwhile
            engine.resume()          // time stands still: don't let the shared clock jump on the next tick
        } else { engine.tick(now: now) }
        guard let drawable = currentDrawable, let cmd = engine.gpu.queue.makeCommandBuffer() else { return }
        engine.render(cmd, target: drawable.texture, targets: targets, screens: screens, primary: primary)
        if JourneyView.logging {
            cmd.addCompletedHandler { [weak self] c in
                let gpu = c.gpuEndTime - c.gpuStartTime
                DispatchQueue.main.async { self?.statFrames += 1; self?.statGPU += gpu }
            }
            if now - statClock > 5 {
                let n = max(statFrames, 1)
                let msg = String(format: "frames %d in 5s, avg GPU %.2f ms, drawable %dx%d, at %@\n",
                                 statFrames, statGPU / Double(n) * 1000, Int(drawableSize.width), Int(drawableSize.height), engine.currentName)
                FileHandle.standardError.write(msg.data(using: .utf8)!)
                statFrames = 0; statGPU = 0; statClock = now
            }
        }
        cmd.present(drawable)
        cmd.commit()
        if holdStill {
            stillFrames += 1
            if stillFrames >= 4 { isPaused = true }
        }
    }
}

// ------------------------------------------------------------------ offscreen snapshot (testing)
import ImageIO
import UniformTypeIdentifiers

/// Renders one frame of place `stop` after `seconds` of its clock. With `travel` set, renders the
/// journey from that place to the next at that progress (0…1).
func renderSnapshot(stop: Int, travel: Double?, seconds: Float, width: Int, height: Int, quality: Quality, out: String,
                    to: Int? = nil, screens: V2 = V2(0, 0), caption: Bool = false) -> Bool {
    guard let dev = MTLCreateSystemDefaultDevice() else { return false }
    let engine: Engine
    do { engine = try Engine(device: dev, quality: quality) } catch { print("engine error:", error); return false }
    engine.frozen = true
    engine.journey.deterministic = true
    engine.world.quietMoments = true
    engine.journey.daylight = engine.world.day
    engine.journey.force(index: stop, travel: travel, to: to)
    if caption { engine.showCaption(stop) }
    var acc: Float = 0
    while acc < seconds { engine.step(1.0 / 30); acc += 1.0 / 30 }
    let target = engine.gpu.tex(width, height, .bgra8Unorm_srgb, [.renderTarget, .shaderRead], .shared)
    var times: [Double] = []
    for i in 0..<10 {
        let cmd = engine.gpu.queue.makeCommandBuffer()!
        engine.render(cmd, target: target, screens: screens)
        cmd.commit(); cmd.waitUntilCompleted()
        if let err = cmd.error { print("GPU error:", err); return false }
        if i >= 3 { times.append(cmd.gpuEndTime - cmd.gpuStartTime) }
        if i < 9 { engine.step(1.0 / 60) }
    }
    print(String(format: "%@ %dx%d %@: GPU avg %.2f ms, max %.2f ms", engine.currentName, width, height, quality.rawValue,
                 times.reduce(0, +) / Double(times.count) * 1000, (times.max() ?? 0) * 1000))
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: info.rawValue),
          let img = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, img, nil)
    return CGImageDestinationFinalize(dest)
}
