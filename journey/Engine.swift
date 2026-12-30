// Claude Journey — GPU setup, the journey director, post-processing and the view that drives it.
import AppKit
import Metal
import MetalKit
import QuartzCore
import simd

enum Quality: String {
    case low, med, high
    /// the size of the finished picture, as a share of the desktop's pixels
    var drawScale: Double { self == .low ? 0.5 : 1 }
    /// the size the scene itself is drawn at, as a share of the screen's real pixels (then enlarged, see present_fs)
    var sceneScale: Double { switch self { case .low: 0.5; case .med: 0.75; case .high: 1.0 } }
    var blades: Int { switch self { case .low: 90_000; case .med: 150_000; case .high: 220_000 } }
}

struct JourneyError: Error, CustomStringConvertible { let description: String }

final class GPU {
    let device: MTLDevice
    let queue: MTLCommandQueue
    /// for work the pictures on screen needn't wait for (see `once`)
    let aside: MTLCommandQueue
    let lib: MTLLibrary
    static let hdr: MTLPixelFormat = .rgba16Float
    static let depthFmt: MTLPixelFormat = .depth32Float
    static let samples = 4
    /// Where the .metal sources live (a screen saver sets this to its own bundle).
    static var shaderDir: URL?
    /// The folder of what was made ahead of time (baked pictures and meshes): "Art" beside the shaders in the project, in the screen saver
    /// and in the lock screen's extension. The app carries only the extension's copy (twice would be too big a download) and reads it there.
    static var artDir: URL? {
        let shaders = knobs["SHADERS"].map { URL(fileURLWithPath: $0) } ?? shaderDir ?? Bundle.main.resourceURL?.appendingPathComponent("Shaders")
        let beside = shaders?.deletingLastPathComponent().appendingPathComponent("Art")
        if let b = beside, FileManager.default.fileExists(atPath: b.path) { return b }
        let inside = Bundle.main.bundleURL.appendingPathComponent("Contents/Extensions/ClaudeJourneyLockScreen.appex/Contents/Resources/Art")
        return FileManager.default.fileExists(atPath: inside.path) ? inside : beside
    }
    /// One baked file; it is mapped, not read, so only what is used takes memory.
    static func art(_ name: String) throws -> Data {
        guard let f = artDir?.appendingPathComponent(name), let d = try? Data(contentsOf: f, options: .alwaysMapped) else { throw JourneyError(description: "missing art \(name)") }
        return d
    }
    let depthWrite: MTLDepthStencilState
    let depthRead: MTLDepthStencilState
    let depthOff: MTLDepthStencilState

    init(device: MTLDevice) throws {
        self.device = device
        guard let q = device.makeCommandQueue(), let a = device.makeCommandQueue() else { throw JourneyError(description: "no command queue") }
        queue = q; aside = a
        var dir = GPU.shaderDir ?? Bundle.main.resourceURL?.appendingPathComponent("Shaders")
        if let env = knobs["SHADERS"] { dir = URL(fileURLWithPath: env) }
        guard let dir else { throw JourneyError(description: "no shader folder") }
        let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "metal" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if urls.isEmpty { throw JourneyError(description: "no shaders in \(dir.path)") }
        let src = try urls.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n"), t0 = CACurrentMediaTime()
        lib = try device.makeLibrary(source: src, options: MTLCompileOptions())
        if knobs.has("TIME_START") { print(String(format: "  shaders: %.0f ms", (CACurrentMediaTime() - t0) * 1000)) }
        func ds(_ cmp: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = cmp; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        depthWrite = ds(.lessEqual, true)
        depthRead = ds(.lessEqual, false)
        depthOff = ds(.always, false)
        let half = device.supportsFamily(.apple4) && !knobs.has("INTEL") ? lib.makeFunction(name: "half_cs") : nil
        halfPSO = try half.map(device.makeComputePipelineState)
    }
    func compute(_ name: String) throws -> MTLComputePipelineState {
        guard let f = lib.makeFunction(name: name) else { throw JourneyError(description: "missing shader \(name)") }
        return try device.makeComputePipelineState(function: f)
    }
    /// paints a texture's next smaller copy (see Halves); nil where macOS does it
    let halfPSO: MTLComputePipelineState?

    // ---- work that is done once, out of sight, such as painting a texture ----
    /// Set on a thread that builds a place while another is on screen.
    static let gentle = DispatchSpecificKey<Bool>()
    static var isGentle: Bool { DispatchQueue.getSpecific(key: GPU.gentle) == true }
    private static let timing = knobs.has("TIME_BAKE")
    /// Hands over such work on a queue of its own. The graphics chip finishes what it has begun before it turns to the next picture,
    /// so a long job is cut into `pieces`, and while another place is on screen every piece leaves the pictures a turn.
    func once(_ what: String, pieces: Int = 1, gentle: Bool = GPU.isGentle, _ work: (MTLCommandBuffer, Int) throws -> Void) rethrows {
        for k in 0..<pieces {
            guard let cmd = aside.makeCommandBuffer() else { return }
            try work(cmd, k)
            cmd.commit()
            if gentle || GPU.timing { cmd.waitUntilCompleted() }
            if GPU.timing { print(String(format: "  once: %@ %d/%d: %.1f ms", what, k + 1, pieces, (cmd.gpuEndTime - cmd.gpuStartTime) * 1000)) }
            if gentle { Thread.sleep(forTimeInterval: 0.006) }
        }
    }
    /// A slice of a painting: the program adds `from` (buffer 9) to its own place.
    static func slice(_ c: MTLComputeCommandEncoder, from: SIMD3<UInt32>, _ size: MTLSize, group: MTLSize = MTLSize(width: 8, height: 8, depth: 1)) {
        var f = from
        c.setBytes(&f, length: MemoryLayout<SIMD3<UInt32>>.stride, index: 9)
        c.dispatchThreads(size, threadsPerThreadgroup: group)
    }
    /// Waits until all of it is done: before the first picture that needs it.
    func settle() { if let c = aside.makeCommandBuffer() { c.commit(); c.waitUntilCompleted() } }

    enum Blend { case none, additive, over }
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
        } else if blend == .over {
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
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
        d.storageMode = storage(mode)
        return device.makeTexture(descriptor: d)!
    }
    /// What Apple's graphics chips can do and those of Intel Macs can't: pictures that never leave the chip, and pictures shared with the processor.
    func storage(_ mode: MTLStorageMode) -> MTLStorageMode {
        guard !apple else { return mode }
        return mode == .memoryless ? .private : mode == .shared ? .managed : mode
    }
    private(set) lazy var apple = device.supportsFamily(.apple1) && !knobs.has("INTEL")          // (JOURNEY_INTEL=1: a test of the other way)
}

/// The smaller copies (mip levels) of pictures that are painted anew for every frame. macOS makes each level in a pass of its own, and every
/// pass costs the processor something; as steps of one compute pass they cost next to nothing. (For what is painted once a blit is fine.)
final class Halves {
    private let gpu: GPU
    /// each picture's levels, seen as pictures of their own
    private var levels: [ObjectIdentifier: (list: [MTLTexture], used: Int)] = [:], turn = 0
    init(_ gpu: GPU) { self.gpu = gpu }
    /// what a picture needs to allow for it
    static let usage: MTLTextureUsage = [.shaderRead, .shaderWrite]
    /// As the last thing in a compute pass (none: in one of its own), which ends with it.
    func paint(_ cmd: MTLCommandBuffer, _ pictures: [MTLTexture], last c: MTLComputeCommandEncoder? = nil) {
        guard let pso = gpu.halfPSO else {
            c?.endEncoding()
            if let b = cmd.makeBlitCommandEncoder() { for t in pictures { b.generateMipmaps(for: t) }; b.endEncoding() }
            return
        }
        guard let c = c ?? cmd.makeComputeCommandEncoder() else { return }
        turn += 1
        if levels.count > pictures.count, turn % 256 == 0 { levels = levels.filter { turn - $0.value.used < 256 } }          // (made for another size of screen)
        c.setComputePipelineState(pso)
        for t in pictures {
            let id = ObjectIdentifier(t), list = levels[id]?.list ?? (0..<t.mipmapLevelCount).compactMap { t.makeTextureView(pixelFormat: t.pixelFormat, textureType: .type2D, levels: $0..<($0 + 1), slices: 0..<1) }
            levels[id] = (list, turn)
            for i in 1..<max(1, list.count) {
                c.setTexture(list[i - 1], index: 0); c.setTexture(list[i], index: 1)
                c.dispatchThreads(MTLSize(width: list[i].width, height: list[i].height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            }
        }
        c.endEncoding()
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
    /// The highest frame rate this place asks for: a heavy place with steady motion looks smoother held at
    /// an even 30 than wavering between 30 and 60.
    var maxFPS: Int { get }
    /// On big screens, the share of full resolution this place renders at (then scaled up): a heavy place
    /// with steady motion is smoother at 60 fps slightly softer than at 30 fps sharp.
    var bigScreenScale: Double { get }
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase)
    /// Chooses this visit's look (camera, weather, what the mascot is doing). Called as the trip here
    /// starts, before the place comes into view.
    func prepare(_ visit: Visit)
    /// Whether all of that is done (a place may get ready on a thread of its own).
    var settled: Bool { get }
    /// Work drawn into the stop's own textures before the scene pass (in the same command buffer).
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase)
    /// How far ahead of the camera the mascot sits (m): the view leans after the pointer about that point.
    var pivot: Float { get }
    /// The share of the depth range its things near us are drawn in (the rest is for what is far off).
    var depthSpan: Float { get }
    /// How the mascot falls here: 1 as on Earth, less when it floats (under water, in space).
    var gravity: Float { get }
    /// Whether the mascot leaves its seat to look over your windows here.
    var perches: Bool { get }
    /// How much the view bends where the pointer and the windows stir it: 1 under water, 0 in air (see Stir.lens).
    var waterBend: Float { get }
}
extension Stop {
    var pivot: Float { 5 }
    var depthSpan: Float { 1 }
    var gravity: Float { 1 }
    var perches: Bool { true }
    var waterBend: Float { 0 }
    var maxFPS: Int { 120 }
    var bigScreenScale: Double { 1 }
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {}
    var viewYawLimit: Float { 1.2 }
    var alwaysNight: Bool { false }
    func prepare(_ visit: Visit) {}
    var settled: Bool { true }
}

/// Stands in for a place left out of a test run (JOURNEY_ONLY).
private final class BlankStop: Stop {
    let name = "Blank", arrives = Channel.dark, leaves = Channel.dark
    func step(dt: Float) {}
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {}
}

/// A place nobody is at: its name and its manners, but none of its pictures (see Engine.letGo).
final class RestingStop: Stop {
    let name: String, arrives, leaves: Channel, viewYawLimit: Float, alwaysNight: Bool, maxFPS: Int, bigScreenScale: Double
    let pivot, gravity, waterBend: Float, perches: Bool
    init(_ s: Stop) {
        name = s.name; arrives = s.arrives; leaves = s.leaves; viewYawLimit = s.viewYawLimit; alwaysNight = s.alwaysNight
        maxFPS = s.maxFPS; bigScreenScale = s.bigScreenScale; pivot = s.pivot; gravity = s.gravity; waterBend = s.waterBend; perches = s.perches
        if knobs.has("TIME_START"), let i = Place.cards.firstIndex(where: { $0.name == name }), Place.cards[i] != (name, arrives, leaves, alwaysNight) { print("  \(name): its card in Place.cards is WRONG") }
    }
    /// Before it was ever built.
    init(_ i: Int) {
        (name, arrives, leaves, alwaysNight) = Place.cards[i]
        viewYawLimit = 1.2; maxFPS = 120; bigScreenScale = 1; pivot = 5; gravity = 1; waterBend = 0; perches = true
    }
    /// (testing: a place was drawn before it was built)
    static var drawn = 0
    func step(dt: Float) {}
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) { RestingStop.drawn += 1 }
}

/// One stretch of the day's itinerary: arrive at `place` at `start`, set off for the next place at `end`
/// (wall-clock seconds since local midnight; the trip then takes `travel` seconds).
struct Leg { let place: Int; let start: Double; let end: Double }

/// Where each place sits in the journey (the order of Engine.stops).
enum Place {
    static let meadow = 0, space = 1, deep = 2, rain = 3, aurora = 4, clouds = 5, pond = 6, shore = 7, paper = 8, clock = 9, field = 10, count = 11
    /// What the journey and the menus have to know of a place that isn't built: the same as in its own file.
    static let cards: [(name: String, arrives: Channel, leaves: Channel, alwaysNight: Bool)] = [
        ("The Meadow", .sky, .up, false), ("Deep Space", .up, .down, false), ("The Deep", .down, .dark, false), ("Rainy Window", .dark, .sky, false),
        ("Aurora Lake", .dark, .sky, true), ("The Highlands", .up, .up, false), ("Koi Pond", .down, .sky, false), ("Glowing Shore", .sky, .dark, false),
        ("Paper Valley", .sky, .dark, false), ("Clockwork", .dark, .sky, false),
        ("Forgotten Field", .sky, .sky, false)]
}

final class Journey {
    let count: Int
    private let arrives: [Channel]
    private let leaves: [Channel]
    private let nightOnly: [Bool]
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
    var wall: Double = 0 {
        // (when it goes back, at midnight or after a night's sleep, so does the end of a choice from the menu)
        didSet { if wall < oldValue - 60 { overrideUntil -= oldValue - wall } }
    }
    /// after a jump from the menu the itinerary waits until this time before taking over again
    private var overrideUntil: Double = -1
    /// somebody has just chosen where to be
    var chosen: Bool { scheduled && wall < overrideUntil }
    /// until when it stays there
    var chosenUntil: Double? { chosen ? overrideUntil : nil }
    func stay(at i: Int, until: Double) { force(index: i, travel: nil); overrideUntil = until }
    /// it stays where it is for now, whatever the day's route says
    var held = false
    /// the next trip is a short one, as on the tour
    private var brisk = false
    func backToTheDay() { held = false; overrideUntil = -1 }

    init(arrives: [Channel], leaves: [Channel], nightOnly: [Bool]? = nil) {
        count = arrives.count; self.arrives = arrives; self.leaves = leaves
        self.nightOnly = nightOnly ?? Array(repeating: false, count: arrives.count)
    }

    /// places left out: still being built
    var closed: Set<Int> = []
    /// places reachable seamlessly from place `i`
    func routes(from i: Int) -> [Int] { (0..<count).filter { $0 != i && arrives[$0] == leaves[i] && !closed.contains($0) } }
    var next: Int { target ?? routes(from: index).first ?? (index + 1) % count }
    /// how long the trip under way takes: settled as it sets off, whatever is chosen meanwhile
    private(set) var duration = 75.0

    // ---- the grand tour ---------------------------------------------------------------------------
    /// Every open place once, about a minute at each; then the day's itinerary takes over again.
    private(set) var touring = false
    private var tour: [Int] = []
    private var tourLength = 1
    static let tourStay: Double = 60
    /// how far the tour has got, for the menu: this stop (from 1) and how many there are
    var tourStop: (at: Int, of: Int) { (tourLength - tour.count - (travelP == nil ? 0 : 1), tourLength) }

    func startTour() {
        tour = tourOrder(from: target ?? index)
        tourLength = tour.count + 1
        touring = true
        if travelP == nil { clock = 0 }
    }
    func endTour() { touring = false; tour = []; overrideUntil = -1; if travelP == nil { clock = 0 } }

    /// The order with the fewest cuts to black.
    private func tourOrder(from start: Int) -> [Int] {
        var known = [Int: (cuts: Int, next: Int)]()
        func best(_ at: Int, _ left: Int) -> (cuts: Int, next: Int) {
            if left == 0 { return (0, -1) }
            if let k = known[left << 5 | at] { return k }
            var r = (cuts: Int.max, next: -1)
            for n in 0..<count where left & (1 << n) != 0 {
                let c = (leaves[at] == arrives[n] ? 0 : 1) + best(n, left & ~(1 << n)).cuts
                if c < r.cuts { r = (c, n) }
            }
            known[left << 5 | at] = r
            return r
        }
        var left = (0..<count).reduce(0) { $1 == start || closed.contains($1) ? $0 : $0 | 1 << $1 }
        var at = start, out: [Int] = []
        while left != 0 { at = best(at, left).next; out.append(at); left &= ~(1 << at) }
        return out
    }

    /// Builds the day's itinerary from the day's random numbers (`r(key)` → 0…1). Routes stay seamless;
    /// at each fork the choice leans on the hour (the polar-night lake after dark, the clouds by day), and
    /// each stay is anywhere from about half to almost double the usual pace. Passing places (space, the
    /// deep) are on every loop, so their stays run a little shorter.
    func buildItinerary(r: (Int) -> Float) {
        var out: [Leg] = []
        let night: (Double) -> Bool = { w in let h = w / 3600; return h < 6.0 || h > 19.0 }
        // every day starts at the polar lake at midnight, and the route steers back there before the next
        // midnight, so the route never cuts when the date changes
        let home = count > Place.aurora ? Place.aurora : Place.meadow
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
        let shortest = Double(routes(from: home).map { hops[$0] }.min() ?? 3)
        var t: Double = 0
        var k = 10
        while t < 86400 + stay * 2 && out.count < 5000 {
            var factor = Double(0.55 + 1.3 * r(k)); k += 1
            if place == Place.space || place == Place.deep { factor *= 0.75 }
            var len = max(120, min(stay * 1.9, stay * factor))
            // heading home for midnight: allow for every remaining stay being a long one, and keep them short
            let homeward = t + Double(hops[place] + 1) * (stay * 1.9 + travel) > 86400
            if homeward && place != home { len = min(len, max(120, stay)) }
            // at the lake, leaving only makes sense if the shortest way round and back fits before midnight
            if t > 0 && place == home && t + len + shortest * (stay + travel) + 900 > 86400 {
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
                if o == Place.clouds { w = nightNow ? 0.6 : 1.8 }           // the balloon: mostly by day
                if o == Place.meadow { w = nightNow ? 0.8 : 1.4 }
                if o == Place.shore { w = nightNow ? 2.4 : 0.6 }           // the shore: mostly after dark, when it glows
                if o == Place.paper { w = 0.7 }
                if o == Place.clock { w = 1.3 }
                if o == Place.field { w = nightNow ? 0.9 : 1.5 }           // the old field: mornings and evenings suit it best
                if o == Place.space && place == Place.meadow { w = nightNow ? 1.6 : 0.8 }   // straight up into space at night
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
    func scheduledPlace(at w: Double) -> (place: Int, leg: Int)? {
        guard let i = legIndex(at: w) else { return nil }
        if w >= legs[i].end, i + 1 < legs.count { return (legs[i + 1].place, i + 1) }
        return (legs[i].place, i)
    }
    /// the next time the itinerary changes its mind (the end of the current leg)
    private func nextChange(after w: Double) -> Double {
        guard let i = legIndex(at: w) else { return w + stay }
        return w < legs[i].end ? legs[i].end : (i + 1 < legs.count ? legs[i + 1].end : w + stay)
    }

    private func pickNext() -> Int {
        let r = routes(from: index)
        if r.isEmpty { return (index + 1) % count }
        if deterministic || r.count == 1 { return r[0] }
        let fresh = r.filter { $0 != previous }
        return (fresh.isEmpty ? r : fresh).randomElement()!
    }
    /// Whether a place can be shown yet (nil: they all can). A trip there waits until it can.
    var ready: ((Int) -> Bool)?
    /// the trip that waits
    private var wanted: (to: Int, leg: Int)?
    var waiting: Bool { wanted != nil }
    private func begin(to t: Int, leg: Int = -1) {
        guard ready?(t) ?? true else { wanted = (t, leg); return }
        wanted = nil
        target = t
        fading = leaves[index] != arrives[t]
        duration = fading ? min(travel, 9) : (touring || brisk ? min(travel, 34) : travel)
        brisk = false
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
        } else if let w = wanted {
            begin(to: w.to, leg: w.leg)
        } else if held {
            return
        } else if touring {
            if clock >= Self.tourStay { if tour.isEmpty { endTour() } else { begin(to: tour.removeFirst()) } }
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
        touring = false; tour = []
        overrideUntil = -1
        index = want.place; target = nil; travelP = nil; fading = false; clock = 0; wanted = nil
        willVisit?(index, want.leg)
    }
    func travelNow() {
        if travelP == nil {
            if touring { if tour.isEmpty { endTour() } else { begin(to: tour.removeFirst()) }; return }
            if scheduled { overrideUntil = nextChange(after: wall) }
            begin(to: pickNext())
        }
    }
    /// travel to a chosen place (seamless if the route allows, otherwise through black)
    func go(to i: Int, brisk: Bool = false) {
        guard i >= 0 && i < count else { return }
        self.brisk = brisk
        touring = false; tour = []
        if scheduled {
            overrideUntil = nextChange(after: wall)
            // chosen shortly before the day's route moves on: it would be over before we are there, so it lasts for the stay after that too
            if overrideUntil - wall < travel + min(stay, 300) { overrideUntil = nextChange(after: overrideUntil) }
        }
        if travelP != nil, i == target { return }          // (that is where we are going)
        if travelP != nil { index = target ?? index; target = nil; travelP = nil }
        wanted = nil
        if i != index { begin(to: i) }
    }
    /// test hook: move a frozen trip on to progress p
    func seek(_ p: Double) { if travelP != nil { travelP = p; clock = p * duration } }
    /// test hook: freeze the journey at a given travel progress, optionally toward a given place
    /// Where it was last time; nothing is made ready for it.
    func begin(at i: Int) { index = max(0, i) % count; wanted = nil; target = nil; travelP = nil; clock = 0 }
    func force(index: Int, travel p: Double?, to: Int? = nil) {
        self.index = index % count; wanted = nil
        willVisit?(self.index, -1)
        if let p {
            begin(to: to ?? pickNext())
            travelP = p; clock = p * duration
        } else { target = nil; travelP = nil; clock = 0 }
    }
}

struct PostU { var a = V4(); var b = V4(); var c = V4(); var d = V4() }

/// Testing: how long each pass of a frame takes on the GPU (`JOURNEY_PASSES=1` with --snapshot).
final class PassTimer {
    private let buf: MTLCounterSampleBuffer
    private var names: [String] = []
    private var sums: [String: (v: Double, f: Double, n: Int, minV: Double, minF: Double)] = [:], order: [String] = []
    init?(_ device: MTLDevice) {
        guard device.supportsCounterSampling(.atStageBoundary),
              let set = device.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue }) else { return nil }
        let d = MTLCounterSampleBufferDescriptor()
        d.counterSet = set; d.sampleCount = 256; d.storageMode = .shared
        guard let b = try? device.makeCounterSampleBuffer(descriptor: d) else { return nil }
        buf = b
    }
    func start() { names = [] }
    func time(_ rp: MTLRenderPassDescriptor, _ name: String) {
        guard names.count < 60, let a = rp.sampleBufferAttachments[0] else { return }
        let i = names.count * 4
        a.sampleBuffer = buf
        a.startOfVertexSampleIndex = i; a.endOfVertexSampleIndex = i + 1
        a.startOfFragmentSampleIndex = i + 2; a.endOfFragmentSampleIndex = i + 3
        names.append(name)
    }
    /// Call once the frame's command buffer has completed.
    func collect() {
        guard !names.isEmpty, let data = try? buf.resolveCounterRange(0..<(names.count * 4)) else { return }
        data.withUnsafeBytes { raw in
            let t = raw.bindMemory(to: MTLCounterResultTimestamp.self)
            for (k, n) in names.enumerated() {
                let v = Double(t[k * 4 + 1].timestamp &- t[k * 4].timestamp) / 1e6, f = Double(t[k * 4 + 3].timestamp &- t[k * 4 + 2].timestamp) / 1e6
                guard v < 1000, f < 1000 else { continue }
                if sums[n] == nil { order.append(n) }
                let s = sums[n] ?? (0, 0, 0, 1000, 1000)
                sums[n] = (s.v + v, s.f + f, s.n + 1, min(s.minV, v), min(s.minF, f))
            }
        }
    }
    /// The average frame's passes, or the quickest seen of each.
    func report(best: Bool = false) -> String {
        order.map { n in
            let s = sums[n]!, v = best ? s.minV : s.v / Double(s.n), f = best ? s.minF : s.f / Double(s.n)
            return String(format: "  %-14@ corners %5.2f ms   pixels %5.2f ms", n as NSString, v, f)
        }.joined(separator: "\n")
    }
}

/// Per-screen render targets (each screen can have its own size).
final class RenderTargets {
    var w = 0, h = 0
    var scene: MTLTexture?
    /// the place that is coming up, only while both are drawn
    var other: MTLTexture?
    var msaaColor, msaaDepth, b1, b1t, b2, b2t: MTLTexture?
    /// the finished picture at the scene's size, when the screen has more pixels than the scene is drawn at
    var ldr: MTLTexture?
    /// the cloud a trip goes through (Trips.swift), only while it does
    var cloud: [MTLTexture] = []
    /// where each place looked from last, for one that sets up its camera only while it is drawn
    var lastCam: [ObjectIdentifier: Cam] = [:]
    /// gives the space back; the next frame makes it again
    func forget() { scene = nil; other = nil; msaaColor = nil; msaaDepth = nil; b1 = nil; b1t = nil; b2 = nil; b2t = nil; ldr = nil; cloud = []; w = 0; h = 0 }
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

    private let downPSO, blurPSO, compositePSO, compositeSmallPSO, presentPSO, presentOverPSO, bendPSO, bendSmallPSO: MTLRenderPipelineState
    /// the glow's steps as one compute pass (nil: passes of their own)
    private let glowPSO: (down: MTLComputePipelineState, blur: MTLComputePipelineState)?
    /// even edges against bright things (Apple GPUs only, see resolve_tile)
    private let resolvePSO: MTLRenderPipelineState?
    var grain: Float = 1
    private let mainTargets = RenderTargets()
    /// what the screens that show the same view share
    let same = SamePicture()
    /// The mascot is out at one of the main screen's windows, while the other screens see it at home: they need pictures of their own.
    var apart: Bool { world.perch.busy || (testApart > 0 && Int(simTime / testApart) % 2 == 1) }
    private let testApart = knobs.double("APART") ?? 0          // testing: every so many seconds
    private var time: Float = 0
    private var captionTex: MTLTexture?
    private var captionAspect: Float = 1
    private var captionClock: Float = 99

    /// `frugal`: only the place that is needed is built, when it is needed (the app and the lock screen); otherwise all of them, now.
    init(device: MTLDevice, quality: Quality, frugal: Bool = false) throws {
        let t0 = CACurrentMediaTime()
        func told(_ what: String) { if knobs.has("TIME_START") { print(String(format: "  %@: at %.0f ms", what, (CACurrentMediaTime() - t0) * 1000)) } }
        gpu = try GPU(device: device)
        self.quality = quality
        shared = try SharedObjects(gpu: gpu, world: world)
        told("shared things ready")
        self.frugal = frugal && !knobs.has("KEEP")
        stops = self.frugal ? (0..<Place.count).map { RestingStop($0) } : try Engine.makeStops(gpu: gpu, shared: shared, quality: quality, world: world)
        told("places made")
        gpu.settle()
        told("places painted")
        if let spec = knobs["STUDIO"] {
            stops.append(try StudioStop(gpu: gpu, shared: shared, spec: spec))
        }
        journey = Journey(arrives: stops.map { $0.arrives }, leaves: stops.map { $0.leaves },
                          nightOnly: stops.map { $0.alwaysNight })
        if !knobs.has("ALL") { journey.closed = Engine.unfinished }
        downPSO = try gpu.pso("fsq_vs", "bloom_down_fs", samples: 1, depth: false)
        blurPSO = try gpu.pso("fsq_vs", "blur_fs", samples: 1, depth: false)
        // (the blur works on blocks of 32 x 32 at once, which not every chip may allow)
        if gpu.halfPSO != nil, let soft = try? gpu.compute("glow_blur_cs"), soft.maxTotalThreadsPerThreadgroup >= 32 * 32 { glowPSO = (try gpu.compute("glow_down_cs"), soft) } else { glowPSO = nil }
        compositePSO = try gpu.pso("fsq_vs", "composite_fs", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        compositeSmallPSO = try gpu.pso("fsq_vs", "composite_fs", format: .rgb10a2Unorm, samples: 1, depth: false)
        bendPSO = try gpu.pso("fsq_vs", "composite_bend_fs", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        bendSmallPSO = try gpu.pso("fsq_vs", "composite_bend_fs", format: .rgb10a2Unorm, samples: 1, depth: false)
        presentPSO = try gpu.pso("fsq_vs", "present_fs", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        presentOverPSO = try gpu.pso("fsq_vs", "present_over_fs", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        resolvePSO = Engine.makeResolve(gpu)
        journey.arriveHandlers.append { [weak self] i in self?.showCaption(i); self?.world.perch.reset() }
        journey.willVisit = { [weak self] i, leg in self?.prepareVisit(i, leg: leg) }
        world.dayChanged.append { [weak self] in self?.rebuildItinerary(); self?.refreshSpace() }
        spaceBuilt = Engine.spaceLook(world)
        journey.arriveHandlers.append { [weak self] i in if self?.spacePending == true && i != 1 { self?.refreshSpace() } }
        journey.wall = world.wallClock
        rebuildItinerary()
    }

    /// Places still being built: not on the day's route, in the menus or in the list of sightings (JOURNEY_ALL=1 opens them).
    static let unfinished: Set<Int> = []
    /// Every place, in the order of `Place`.
    private static func makeStops(gpu: GPU, shared: SharedObjects, quality: Quality, world: World) throws -> [Stop] {
        // testing: JOURNEY_ONLY=7,1 starts only those places (the others stay blank), so a test run is ready sooner
        let only = knobs["ONLY"].map { Set($0.split(separator: ",").compactMap { Int($0) }) }
        return try (0..<Place.count).map { i in
            guard only?.contains(i) ?? true else { return BlankStop() }
            let before = gpu.device.currentAllocatedSize, t = Date(), s = try makePlace(i, gpu: gpu, shared: shared, quality: quality, space: spaceLook(world))
            if knobs.has("MEMORY") || knobs.has("TIME_START") { print("  place \(i) built: +\((gpu.device.currentAllocatedSize - before) >> 20) MB in \(Int(Date().timeIntervalSince(t) * 1000)) ms") }
            return s
        }
    }
    private static func makePlace(_ i: Int, gpu: GPU, shared: SharedObjects, quality: Quality, space: String) throws -> Stop {
        switch i {
        case Place.meadow: return try MeadowStop(gpu: gpu, shared: shared, quality: quality)
        case Place.space: return try makeSpace(gpu: gpu, shared: shared, quality: quality, look: space)
        case Place.deep: return try DeepStop(gpu: gpu, shared: shared, quality: quality)
        case Place.rain: return try RainStop(gpu: gpu, shared: shared, quality: quality)
        case Place.aurora: return try AuroraStop(gpu: gpu, shared: shared, quality: quality)
        case Place.clouds: return try CloudsStop(gpu: gpu, shared: shared, quality: quality)
        case Place.pond: return try LotusStop(gpu: gpu, shared: shared, quality: quality)
        case Place.shore: return try ShoreStop(gpu: gpu, shared: shared, quality: quality)
        case Place.paper: return try PaperStop(gpu: gpu, shared: shared, quality: quality)
        case Place.clock: return try ClockStop(gpu: gpu, shared: shared, quality: quality)
        default: return try FieldStop(gpu: gpu, shared: shared, quality: quality)
        }
    }

    // ---- only what is needed is kept --------------------------------------------------------------
    /// All the places together take well over a gigabyte. The app and the lock screen keep only the one they are at: a place is
    /// let go once it has been left, and built again just before a trip there. That happens on a thread of its own and takes
    /// a fraction of a second; the journey stays where it is meanwhile (Journey.ready), so nothing stutters.
    private var frugal = false
    private let builder: DispatchQueue = {
        let q = DispatchQueue(label: "clawper.places", qos: .userInitiated)
        q.setSpecific(key: GPU.gentle, value: true)
        return q
    }()
    private let builtLock = NSLock()
    /// finished by the builder and not yet taken in (nil: it could not be built)
    private var built: [Int: Stop?] = [:]
    private var building: Set<Int> = [], tryAgain: [Int: Double] = [:]
    private var spaceComing = ""

    private func keepOnlyWhatIsNeeded() {
        frugal = true
        journey.ready = { [weak self] i in self?.isReady(i) ?? true }
        journey.arriveHandlers.append { [weak self] i in self?.letGo(but: i) }
    }
    /// Straight there (at launch, after sleep): nothing else is on screen, so it is built here, as fast as it goes.
    private func buildNow(_ i: Int) {
        guard stops[i] is RestingStop, !isReady(i, start: false) else { return }
        if building.contains(i) { builder.sync {}; _ = isReady(i, start: false); return }
        let space = Engine.spaceLook(world)
        do {
            stops[i] = try Engine.makePlace(i, gpu: gpu, shared: shared, quality: quality, space: space)
            gpu.settle()
            if i == Place.space { spaceBuilt = space; spacePending = false }
        } catch { NSLog("Journey: place \(i): \(error)"); tryAgain[i] = CACurrentMediaTime() + 30 }
    }
    private func letGo(but here: Int) {
        guard frugal else { return }
        let old = stops.enumerated().filter { $0.offset < Place.count && $0.offset != here && !($0.element is RestingStop) }
        // (and places built for a trip that was then called off)
        builtLock.lock(); let unused = built.filter { $0.key != here }; for i in unused.keys { built.removeValue(forKey: i) }; builtLock.unlock()
        building.subtract(unused.keys)
        guard !old.isEmpty || !unused.isEmpty else { return }
        for (i, s) in old { stops[i] = RestingStop(s) }
        builder.async { withExtendedLifetime((old, unused)) {} }        // (giving that much memory back takes a moment too)
        builder.asyncAfter(deadline: .now() + 3) { malloc_zone_pressure_relief(nil, 0) }
    }
    private func isReady(_ i: Int, start: Bool = true) -> Bool {
        guard stops[i] is RestingStop else { return true }
        builtLock.lock(); let done = built.removeValue(forKey: i); builtLock.unlock()
        if let done {
            building.remove(i)
            guard let s = done else { tryAgain[i] = CACurrentMediaTime() + 30; return false }
            stops[i] = s
            if i == Place.space { spaceBuilt = spaceComing; spacePending = false }
            return true
        }
        guard start, !building.contains(i), CACurrentMediaTime() > tryAgain[i] ?? 0 else { return false }
        building.insert(i)
        let space = Engine.spaceLook(world)
        if i == Place.space { spaceComing = space }
        builder.async { [weak self, gpu, shared, quality] in
            let s: Stop?
            do { s = try Engine.makePlace(i, gpu: gpu, shared: shared, quality: quality, space: space); gpu.settle() } catch { NSLog("Journey: place \(i): \(error)"); s = nil }
            guard let self else { return }
            self.builtLock.lock(); self.built[i] = .some(s); self.builtLock.unlock()
        }
        return false
    }

    // ---- Deep Space can change its look from day to day --------------------------------------------
    /// Today's Deep Space: the flight over India (a), or on one day in three a seat in the rings of a giant planet (c).
    /// JOURNEY_SPACE=a|c pins one.
    static func spaceLook(_ w: World) -> String { knobs["SPACE"] ?? (w.dayRandom(415) < 0.33 ? "c" : "a") }
    static func makeSpace(gpu: GPU, shared: SharedObjects, quality: Quality, look: String) throws -> Stop {
        look == "c" ? try RingsStop(gpu: gpu, shared: shared, quality: quality) : try EarthView(gpu: gpu, shared: shared, quality: quality)
    }
    private var spaceBuilt = ""
    private var spacePending = false
    /// Rebuilds Deep Space for a new day's look, but only while it is out of view (it bakes its sky).
    private func refreshSpace() {
        if frugal { spacePending = false; return }          // (it is built anew for every visit)
        let want = Engine.spaceLook(world)
        guard want != spaceBuilt, !(stops[Place.space] is RestingStop) else { spacePending = false; return }
        if journey.index == 1 || (journey.travelP != nil && journey.next == 1) { spacePending = true; return }
        if let s = try? Engine.makeSpace(gpu: gpu, shared: shared, quality: quality, look: want) {
            stops[1] = s; spaceBuilt = want; spacePending = false
        }
    }

    // ---- the day: itinerary, each visit's look, and the event of the day -------------------------
    /// Follow the day's wall-clock itinerary (the app and the lock screen; not snapshots).
    func followItinerary() {
        journey.scheduled = true
        if !knobs.has("KEEP") { keepOnlyWhatIsNeeded() }
        rebuildItinerary()
        journey.syncToSchedule()
    }

    /// After standing still for a while with nobody looking: straight to where the day's route is by now.
    func catchUp() {
        step(0.001)                                   // (the clock and the sky)
        journey.wall = world.wallClock
        if !journey.chosen, let due = journey.scheduledPlace(at: journey.wall), due.place != journey.index || journey.travelP != nil { journey.syncToSchedule() }
    }

    func rebuildItinerary() {
        journey.buildItinerary(r: world.dayRandom)
        pickFeatured()
    }

    func visit(for i: Int, leg: Int) -> Visit {
        var v = Visit()
        v.leg = leg
        if let f = knobs["VISIT"].flatMap(UInt64.init) {          // (testing: pins every visit's seed)
            v.seed = f &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(i)
        } else if journey.deterministic {
            v.seed = UInt64(i) &* 0x9E37_79B9_7F4A_7C15
        } else {
            let k = leg >= 0 ? UInt64(leg) : UInt64(world.wallClock / 60) &* 31 &+ 7777
            v.seed = (world.daySeed ^ (k &* 0xD6E8_FEB8_6659_FD93)) &+ UInt64(i) &* 0x9E37_79B9_7F4A_7C15
        }
        if !journey.deterministic {
            if journey.legs.indices.contains(leg) { v.starts = journey.legs[leg].start; v.ends = journey.legs[leg].end }
            else { v.starts = world.wallClock + (journey.travelP == nil ? 0 : journey.duration) }
        }
        let s = world.season
        if v.r(901) < s.rain { v.wet = 0.35 + 0.65 * v.r(902) }
        v.snowing = s.snow > 0.15 && v.r(903) < s.snowfall
        if let w = knobs.float("WET") { v.wet = w }
        if knobs.has("SNOWING") { v.snowing = true }
        return v
    }
    private func prepareVisit(_ i: Int, leg: Int) {
        if knobs.has("UNDRESSED") { print("visit to \(i), leg \(leg), wet \(visit(for: i, leg: leg).wet)") }
        guard i >= 0 && i < stops.count else { return }
        // straight there: it can't wait, and all the others can go
        if i < Place.count { buildNow(i) }
        if journey.travelP == nil { letGo(but: i) }
        let v = visit(for: i, leg: leg)
        if i == Place.pond || i == Place.field { wetWater = v.wet }
        stops[i].prepare(v)
        shared.settle.expect(v, at: i)
    }
    /// how hard it rains on the pond this time, for its sound
    private var wetWater: Float = 0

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
            return Moments.all.filter { $0.place == leg.place && ($0.night == nil || $0.night == night) && !Moments.dated.contains($0.key) }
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

    /// Every screen has its own clock, and each draw first brings the one shared world to that screen's moment. So a 60 Hz monitor
    /// beside a 120 Hz MacBook moves as evenly as the MacBook does, instead of repeating whatever the other screen drew last.
    private var clocks: [ObjectIdentifier: ScreenClock] = [:]
    private var worldAt = 0.0
    func tick(by who: ObjectIdentifier? = nil, now: CFTimeInterval, interval: Double) {
        let at = clocks[who ?? ObjectIdentifier(self), default: ScreenClock()].next(now: now, interval: interval), ahead = at - worldAt
        if worldAt == 0 { worldAt = at; return }      // the first frame, or resumed
        guard ahead > 0.0015 else { return }          // another screen has just brought the world here
        worldAt = at
        step(ahead > 0.25 ? 0.1 : ahead)
    }
    func resume() { worldAt = 0; clocks = [:] }

    /// The highest frame rate any place on screen asks for.
    var maxFPS: Int {
        var r = stops[journey.index].maxFPS
        if journey.travelP != nil { r = min(r, stops[journey.next].maxFPS) }
        return r
    }
    /// total animation time stepped so far (the pacing log compares it with when frames reach the screen)
    private(set) var simTime: Double = 0
    /// the app's look at the desktop, just before each step (DeskWatch)
    var beforeStep: ((Float) -> Void)?
    func step(_ dt: Double) {
        beforeStep?(Float(dt))
        simTime += dt
        journey.wall = world.wallClock
        if !frozen { journey.advance(dt) }
        // (it could not be built when it was needed at once: as soon as it can)
        if stops[journey.index] is RestingStop, isReady(journey.index) {
            let due = journey.scheduled ? journey.scheduledPlace(at: world.wallClock) : nil
            stops[journey.index].prepare(visit(for: journey.index, leg: due?.place == journey.index ? due?.leg ?? -1 : -1))
        }
        let f = Float(dt)
        time = (time + f).truncatingRemainder(dividingBy: 4096)
        // The clocks that run as long as the app does are wound back between two places, where nobody sees it: after days a Float
        // is too coarse to hold a frame's worth of time, and they would stand still.
        if let p = journey.travelP, cut.hidden(p) { world.dress() }
        if world.time > 4000, let p = journey.travelP, cut.hidden(p) { world.windBack(4000); world.desk.windBack(4000) }
        world.travelling = journey.travelP != nil
        world.gravity = stops[journey.index].gravity
        world.perches = stops[journey.index].perches
        world.step(dt: f)
        lateShow(f)
        shared.stir.step(dt: f)
        shared.settle.step(dt: f, place: journey.index)
        captionClock += f
        stops[journey.index].step(dt: f)
        if journey.travelP != nil { stops[journey.next].step(dt: f) }
        if let a = ambience {
            let p = Float(journey.travelP ?? 0)
            a.update(current: currentName, next: journey.travelP != nil ? nextName : nil,
                     mix: journey.travelP == nil ? 0 : smooth(0.35, 0.85, p), world: world, wet: wetWater)
        }
    }

    // ---- the New Year's fireworks for whoever was away at midnight -------------------------------
    /// Once, in the first week of January: when somebody is at the Mac again, the journey goes to the lake, waits there until enough of the
    /// desktop can be seen, and lets off the great ones. Then the day's route goes on.
    private var here: Float = 0, clear: Float = 0, fetched = false, showing = false
    private func lateShow(_ dt: Float) {
        guard journey.scheduled, !frozen else { return }
        let there = journey.index == Place.aurora && journey.travelP == nil
        if world.encore != nil {
            if !there || journey.touring { world.endEncore(); journey.held = false; fetched = false; showing = false; tell("sent on") }
            return
        }
        if showing { showing = false; if fetched { journey.backToTheDay() }; journey.held = false; fetched = false; tell("over") }
        guard world.owesParty, !journey.touring, !journey.closed.contains(Place.aurora) else { journey.held = false; fetched = false; here = 0; return }
        journey.held = there && fetched
        here = !world.dark && world.idleSeconds < 240 ? here + dt : 0
        clear = there && world.inView >= 0.3 && !world.perch.busy ? clear + dt : 0
        guard here > 4, journey.travelP == nil, !journey.waiting else { return }
        if there {
            if clear > 1.5 { world.startEncore(); journey.held = true; showing = true; tell("begins") }
        } else if !journey.chosen, world.idleSeconds < 30 { fetched = true; journey.go(to: Place.aurora, brisk: true); tell("to the lake") }
    }
    private func tell(_ what: String) {
        guard JourneyView.logging || knobs.has("UNDRESSED") else { return }
        FileHandle.standardError.write(String(format: "late show: %@ at %.0f s, hat %@\n", what, simTime, world.partyHat ? "on" : "off").data(using: .utf8)!)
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

    /// testing: times each pass (see PassTimer)
    var timer: PassTimer?

    private func ensureTargets(_ T: RenderTargets, _ tw: Int, _ th: Int) {
        if tw == T.w && th == T.h && T.scene != nil { return }
        T.w = tw; T.h = th
        T.scene = gpu.tex(tw, th, GPU.hdr, [.renderTarget, .shaderRead], .private)
        T.other = nil; T.ldr = nil
        T.msaaColor = gpu.tex(tw, th, GPU.hdr, .renderTarget, .memoryless, samples: GPU.samples)
        T.msaaDepth = gpu.tex(tw, th, GPU.depthFmt, .renderTarget, .memoryless, samples: GPU.samples)
        let use: MTLTextureUsage = glowPSO == nil ? [.renderTarget, .shaderRead] : [.shaderWrite, .shaderRead]
        T.b1 = gpu.tex(tw / 4, th / 4, GPU.hdr, use, .private)
        T.b1t = gpu.tex(tw / 4, th / 4, GPU.hdr, use, .private)
        T.b2 = gpu.tex(tw / 12, th / 12, GPU.hdr, use, .private)
        T.b2t = gpu.tex(tw / 12, th / 12, GPU.hdr, use, .private)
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
        CamView.yawLimit = stop.viewYawLimit
        CamView.pivot = stop.pivot
        let size = V2(Float(T.w), Float(T.h))
        // On some trips there is a cloud between the two places. The one we leave goes under in it; once it has, only the cloud is drawn.
        var cloud: TripCloud?, gone: Float = 0
        if case .idle = phase {} else if let p = journey.travelP, !journey.fading, T !== dresser, cut.cloud, let c = tripCloud,
                                         c.set(from: journey.index, to: journey.next, p: Float(p), world: world), !knobs.skip.contains("trip") {
            cloud = c
            if stop === stops[journey.index] { gone = smooth(0.405, 0.465, Float(p)) }
        }
        if gone >= 1, T.lastCam[ObjectIdentifier(stop)] == nil { gone = 0.999 }
        CamView.main = nil
        if gone < 1 { stop.prepass(cmd, size: size, phase: phase) }
        if let c = cloud {
            if let cam = CamView.main ?? T.lastCam[ObjectIdentifier(stop)] {
                c.prepass(cmd, cam: cam, span: stop.depthSpan, open: stop !== stops[Place.pond], gone: gone, size: size, T)
            } else { cloud = nil }
        }
        timer?.time(rp, "scene")
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        shared.stir.bind(e)
        if gone < 1 {
            stop.encode(e, size: size, phase: phase)
            if stop === stops[journey.index], T !== dresser { shared.settle.draw(e, size: size, phase: phase) }
        }
        cloud?.over(e, size: size)
        if journey.travelP != nil { if let c = CamView.main { T.lastCam[ObjectIdentifier(stop)] = c } } else if !T.lastCam.isEmpty { T.cloud = []; T.lastCam = [:] }
        if let r = resolvePSO {
            e.setRenderPipelineState(r)
            e.dispatchThreadsPerTile(MTLSize(width: e.tileWidth, height: e.tileHeight, depth: 1))
        }
        e.endEncoding()
    }
    /// how the trip under way is cut (Trips.swift)
    private var cut: TripCut { let way = stops[journey.index].leaves; return TripCut(way, cloud: TripCloud.on(journey.index, way) && !(stops[journey.index] is RingsStop)) }
    private lazy var tripCloud = TripCloud(gpu: gpu, noise: shared.cloudNoise)
    // ---- dressing a place before it is seen ----
    /// A place paints its textures when it is drawn for the first time, which can take a tenth of a second: a jerk in the middle of
    /// a trip. So it is drawn once, very small and out of sight, soon after the trip has begun, on a queue of its own: the
    /// pictures on screen don't wait for it. (Once more shortly before it comes into view, for what wasn't ready the first time.)
    private var dressing: (place: Int, times: Int, cmd: MTLCommandBuffer)?
    private let dresser = RenderTargets()
    @inline(never) private func dress() {
        guard let p = journey.travelP, !frozen else { dressing = nil; return }
        let i = journey.next, times = dressing?.place == i ? dressing!.times : 0
        guard (times == 0 && p * journey.duration > 0.5) || (times == 1 && p > Double(cut.start) - 0.10 && p < Double(cut.start) - 0.01), !unfinished(i), stops[i].settled,
              let cmd = gpu.aside.makeCommandBuffer() else { return }
        ensureTargets(dresser, 480, 270)
        let t = CACurrentMediaTime()
        scenePass(cmd, dresser, stops[i], .arriving(0), into: dresser.scene!)
        let took = CACurrentMediaTime() - t
        cmd.commit()
        dressing = (i, times + 1, cmd)
        if knobs.has("TIME_BAKE") { cmd.waitUntilCompleted(); print(String(format: "  dressed %@ (%d): %.1f ms of processor, %.1f ms of graphics", stops[i].name, times + 1, took * 1000, (cmd.gpuEndTime - cmd.gpuStartTime) * 1000)) }
    }
    private func unfinished(_ i: Int) -> Bool { dressing.map { $0.place == i && $0.cmd.status.rawValue < MTLCommandBufferStatus.completed.rawValue } ?? false }

    private static func makeResolve(_ gpu: GPU) -> MTLRenderPipelineState? {
        guard gpu.apple, gpu.device.supportsFamily(.apple4), !knobs.has("PLAIN_RESOLVE"),
              let f = gpu.lib.makeFunction(name: "resolve_tile") else { return nil }
        let d = MTLTileRenderPipelineDescriptor()
        d.tileFunction = f
        d.colorAttachments[0].pixelFormat = GPU.hdr
        d.rasterSampleCount = GPU.samples
        d.threadgroupSizeMatchesTileSize = true
        do { return try gpu.device.makeRenderPipelineState(tileDescriptor: d, options: [], reflection: nil) }
        catch { NSLog("Clawper: plain edges (%@)", "\(error)"); return nil }
    }

    /// `view`: where the whole picture lies, in pixels of the target, when its edges reach past it
    private func fullscreen(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ pso: MTLRenderPipelineState, _ textures: [MTLTexture?], _ u: PostU, view: MTLViewport? = nil) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        timer?.time(rp, pso === compositePSO || pso === compositeSmallPSO || pso === bendPSO || pso === bendSmallPSO ? "finish" : pso === presentPSO || pso === presentOverPSO ? "enlarge" : "glow")
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        if let view { e.setViewport(view) }
        e.setRenderPipelineState(pso)
        for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
        if pso === bendPSO || pso === bendSmallPSO { shared.stir.bindLens(e) }
        var uu = u
        e.setFragmentBytes(&uu, length: MemoryLayout<PostU>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// What is bright in the picture, spread softly: twice, near (b1) and wide (b2).
    private func glow(_ cmd: MTLCommandBuffer, _ T: RenderTargets, _ scene: MTLTexture, _ other: MTLTexture, mix m: Float) {
        guard let b1 = T.b1, let b1t = T.b1t, let b2 = T.b2, let b2t = T.b2t else { return }
        let q = V2(1 / Float(b1.width), 1 / Float(b1.height)), first = PostU(a: V4(1 / Float(T.w), 1 / Float(T.h), m, 1)), second = PostU(a: V4(q.x, q.y, 0, -1)), wide: Float = 1.5
        guard let p = glowPSO, let c = cmd.makeComputeCommandEncoder() else {
            let r = V2(wide / Float(b2.width), wide / Float(b2.height))
            fullscreen(cmd, b1, downPSO, [scene, other], first)
            fullscreen(cmd, b1t, blurPSO, [b1, b1], PostU(a: V4(q.x, 0, 0, 0))); fullscreen(cmd, b1, blurPSO, [b1t, b1t], PostU(a: V4(0, q.y, 0, 0)))
            fullscreen(cmd, b2, downPSO, [b1, b1], second)
            fullscreen(cmd, b2t, blurPSO, [b2, b2], PostU(a: V4(r.x, 0, 0, 0))); fullscreen(cmd, b2, blurPSO, [b2t, b2t], PostU(a: V4(0, r.y, 0, 0)))
            return
        }
        func run(_ to: MTLTexture, _ block: Int) { c.dispatchThreads(MTLSize(width: to.width, height: to.height, depth: 1), threadsPerThreadgroup: MTLSize(width: block, height: block, depth: 1)) }
        func down(_ a: MTLTexture, _ b: MTLTexture, _ to: MTLTexture, _ u: PostU) {
            var u = u
            c.setComputePipelineState(p.down)
            c.setTexture(a, index: 0); c.setTexture(b, index: 1); c.setTexture(to, index: 2)
            c.setBytes(&u, length: MemoryLayout<PostU>.stride, index: 0)
            run(to, 8)
        }
        func blur(_ from: MTLTexture, _ to: MTLTexture, _ step: Float) {
            var w = Engine.soft(step)
            c.setComputePipelineState(p.blur)
            c.setTexture(from, index: 0); c.setTexture(to, index: 2)
            c.setBytes(&w, length: 4 * w.count, index: 0)
            c.setThreadgroupMemoryLength(42 * 42 * 8, index: 0); c.setThreadgroupMemoryLength(32 * 42 * 8, index: 1)
            run(to, 32)
        }
        down(scene, other, b1t, first); blur(b1t, b1, 1)
        down(b1, b1, b2t, second); blur(b2t, b2, wide)
        c.endEncoding()
    }
    /// The blur of the drawing pass (blur in 90_post.metal), whose reads fall between two pixels, as the share of each pixel: itself, and those one to five away.
    private static func soft(_ step: Float) -> [Float] {
        var w: [Float] = [0.2270, 0, 0, 0, 0, 0]
        for (at, share) in [(1.3846, 0.3162), (3.2308, 0.0703)] as [(Float, Float)] { let o = at * step, i = Int(o); w[i] += share * (Float(i + 1) - o); w[i + 1] += share * (o - Float(i)) }
        return w
    }

    /// How strongly the finished picture is sharpened. Light on purpose: just enough to make up for the enlarging, and never
    /// past the brightness of the pixels around it, so there are no bright outlines. (1.0 with room to overshoot measured
    /// "as sharp as drawn 1:1" but looked over-sharpened on a real screen, most of all in the Meadow's grass.)
    static let sharpen: Float = knobs.float("SHARPEN") ?? 0.3
    static let overshoot: Float = knobs.float("OVERSHOOT") ?? 0

    /// Draws one frame for one screen. `screens` is that screen's offset from the main screen
    /// (in screen widths/heights); `primary` screens also show captions. `scale` is the size the scene is drawn at,
    /// as a share of the target: the screen's real pixels over the desktop's, times its dynamic resolution. `shape`: width over
    /// height of the picture when it is not the target's own (another screen's picture: what doesn't fit is cut off evenly).
    func render(_ cmd: MTLCommandBuffer, target: MTLTexture, targets: RenderTargets? = nil,
                screens: V2 = V2(0, 0), primary: Bool = true, scale: Double = 1, shape: Double? = nil) {
        let T = targets ?? mainTargets, view = shape.map { Engine.covering(target, $0) }
        let area = view.map { V2(Float($0.width), Float($0.height)) } ?? V2(Float(target.width), Float(target.height))
        guard let f = compose(cmd, T, area: area, screens: screens, primary: primary, scale: scale) else { return }
        if f.scale > 0.97 {
            // drawn at the screen's own pixels: nothing to make up for
            fullscreen(cmd, target, f.bend > 0 ? bendPSO : compositePSO, [T.scene, f.other, T.b1, T.b2, captionTex ?? shared.blank],
                       PostU(a: V4(f.mix, exposure, time, bloom), b: V4(f.fade, primary ? captionAlpha : 0, 0, grain), c: captionRect(area),
                             d: V4(0, 0, 0, f.bend)), view: view)
        } else {
            // finish the picture at the scene's size, then enlarge it
            finish(cmd, T, f)
            show(cmd, target, T, caption: primary, view: view, area: area)
        }
    }
    /// The picture that several screens show (SamePicture), finished but not on any of them yet. `area`: its full size in pixels.
    func picture(_ cmd: MTLCommandBuffer, _ T: RenderTargets, area: V2, scale: Double) {
        shared.settle.part = .onPane
        defer { shared.settle.part = .all }
        guard let f = compose(cmd, T, area: area, screens: V2(0, 0), primary: true, scale: scale) else { return }
        finish(cmd, T, f)
        same.fade = f.fade
    }
    /// Puts it on one of them.
    /// `main`: on the main screen, with the guests on its windows and the place's name. `scale`: the real pixels over the target's.
    func show(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ T: RenderTargets, shape: Double, main: Bool, scale: Double) {
        let v = Engine.covering(target, shape)
        show(cmd, target, T, caption: main, view: v, area: V2(Float(v.width), Float(v.height)), guests: main ? guestLayer(cmd, target, scale) : nil)
    }
    private func show(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ T: RenderTargets, caption: Bool, view: MTLViewport?, area: V2, guests: MTLTexture? = nil) {
        guard let ldr = T.ldr else { return }
        fullscreen(cmd, target, guests == nil ? presentPSO : presentOverPSO, [ldr, captionTex ?? shared.blank, guests],
                   PostU(a: V4(0, exposure, time, bloom), b: V4(guests == nil ? 1 : same.fade, caption ? captionAlpha : 0, 0, grain), c: captionRect(area)), view: view)
    }
    /// The guests on the main screen's windows, on a clear layer (colour already multiplied by its share); nil when nobody is there.
    private func guestLayer(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ scale: Double) -> MTLTexture? {
        let s = shared.settle
        guard s.someOnWindows else { return nil }
        var phase = Phase.idle
        if let p = journey.travelP.map({ Float($0) }) {
            if journey.fading { guard p < 0.5 else { return nil }; phase = TripCut.fadingOut(p) } else { guard cut.mix(p) < 1 else { return nil }; phase = cut.leaving(p) }
        }
        let w = Int((Double(target.width) * min(1, scale)).rounded()), h = Int((Double(target.height) * min(1, scale)).rounded()), L = same.layer
        if L.w != w || L.h != h || L.scene == nil {
            L.w = w; L.h = h
            L.scene = gpu.tex(w, h, GPU.hdr, [.renderTarget, .shaderRead], .private)
            L.msaaColor = gpu.tex(w, h, GPU.hdr, .renderTarget, .memoryless, samples: GPU.samples)
            L.msaaDepth = gpu.tex(w, h, GPU.depthFmt, .renderTarget, .memoryless, samples: GPU.samples)
        }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = L.msaaColor
        rp.colorAttachments[0].resolveTexture = L.scene
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = L.msaaDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1
        rp.depthAttachment.storeAction = .dontCare
        timer?.time(rp, "guests")
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        shared.stir.bind(e)
        s.part = .onWindows
        s.draw(e, size: V2(Float(w), Float(h)), phase: phase)
        s.part = .all
        e.endEncoding()
        return L.scene
    }
    private func finish(_ cmd: MTLCommandBuffer, _ T: RenderTargets, _ f: Composed) {
        if T.ldr == nil { T.ldr = gpu.tex(T.w, T.h, .rgb10a2Unorm, [.renderTarget, .shaderRead], .private) }
        guard let ldr = T.ldr else { return }
        fullscreen(cmd, ldr, f.bend > 0 ? bendSmallPSO : compositeSmallPSO, [T.scene, f.other, T.b1, T.b2, shared.blank],
                   PostU(a: V4(f.mix, exposure, time, bloom), b: V4(f.fade, 0, 0, 0), c: captionRect(V2(1, 1)),
                         d: V4(f.scale > 0.97 ? 0 : Engine.sharpen, Engine.overshoot, 1, f.bend)))
    }
    /// Where a picture of this shape lies on a target that it covers completely: two of its edges may reach past it.
    static func covering(_ t: MTLTexture, _ shape: Double) -> MTLViewport {
        let w = Double(t.width), h = Double(t.height), pw = max(w, (h * shape).rounded()), ph = max(h, (w / shape).rounded())
        // (less from the top: there are the balloon, the roof and the hanging things, below only more ground)
        return MTLViewport(originX: (w - pw) / 2, originY: ((h - ph) * 0.3).rounded(), width: pw, height: ph, znear: 0, zfar: 1)
    }
    /// caption rectangle in UV: bottom left, ~4.2% of the screen height tall
    private func captionRect(_ area: V2) -> V4 {
        let h: Float = 0.042
        return V4(0.045, 0.93 - h, h * captionAspect * area.y / area.x, h)
    }
    private struct Composed { var mix: Float, fade: Float, bend: Float, scale: Double, other: MTLTexture }

    /// Draws the place (or both ends of a trip) and its glow, at `scale` of the area.
    private func compose(_ cmd: MTLCommandBuffer, _ T: RenderTargets, area: V2, screens: V2, primary: Bool, scale: Double) -> Composed? {
        CamView.screensX = screens.x
        CamView.screensY = screens.y
        CamView.lean = world.desk.lean
        CamView.primary = primary
        defer { CamView.screensX = 0; CamView.screensY = 0; CamView.lean = V2(0, 0); CamView.primary = true }
        let bendHere = stops[journey.index].waterBend, bendNext = journey.travelP == nil ? bendHere : stops[journey.next].waterBend
        shared.stir.bends = bendHere > 0 || bendNext > 0
        shared.stir.encode(cmd)
        shared.stir.prepare(screen: screens, time: time)
        var m: Float = 0
        var fade: Float = 1
        let P = journey.travelP.map { Float($0) }
        let fadingTrip = journey.fading
        let cut = cut
        if let p = P, !fadingTrip { m = cut.mix(p) }
        // While two places render at once, big scenes drop to about three quarters of their size so the crossfade
        // keeps its frame rate; everything is moving then, so it doesn't show.
        var s = min(1, scale)
        let big = Double(area.x * area.y) * s * s > 3_000_000
        if m > 0 && m < 1 && big && !cut.cloud { s *= 0.72 }
        if big {
            var k = stops[journey.index].bigScreenScale
            if P != nil { k = min(k, stops[journey.next].bigScreenScale) }
            s *= k
        }
        ensureTargets(T, Int((Double(area.x) * s).rounded()), Int((Double(area.y) * s).rounded()))
        dress()
        // (by now it has long been dressed, unless someone jumped there in the middle of a trip)
        if (P ?? 1) >= (fadingTrip ? 0.5 : cut.from), unfinished(journey.travelP == nil ? journey.index : journey.next) { dressing?.cmd.waitUntilCompleted() }
        guard let scene = T.scene else { return nil }
        if m > 0 { if T.other == nil { T.other = gpu.tex(T.w, T.h, GPU.hdr, [.renderTarget, .shaderRead], .private) } } else { T.other = nil }
        let other = T.other ?? scene
        if let p = P {
            if fadingTrip {
                // a jump picked from the menu: fade out, then fade in at the new place
                if p < 0.5 {
                    scenePass(cmd, T, stops[journey.index], TripCut.fadingOut(p), into: scene)
                    fade = 1 - smooth(0.05, 0.45, p)
                } else {
                    scenePass(cmd, T, stops[journey.next], TripCut.fadingIn(p), into: scene)
                    fade = smooth(0.55, 0.95, p)
                }
            } else {
                if m < 1 { scenePass(cmd, T, stops[journey.index], cut.leaving(p), into: scene) }
                if m > 0 { scenePass(cmd, T, stops[journey.next], cut.arriving(p), into: other) }
            }
        }
        if P == nil { scenePass(cmd, T, stops[journey.index], .idle, into: scene) }
        // where the water is stirred the view bends (only in places under water, and only while something moves)
        glow(cmd, T, scene, other, mix: m)
        let bend = shared.stir.lens == nil ? 0 : mixf(bendHere, bendNext, fadingTrip ? ((P ?? 0) < 0.5 ? 0 : 1) : m)
        return Composed(mix: m, fade: fade, bend: bend, scale: s, other: other)
    }
}

// ------------------------------------------------------------------ the view on each screen
final class JourneyView: MTKView, MTKViewDelegate {
    let engine: Engine
    /// the scene's size as a share of the drawable: never more pixels than the screen really has. A 4K monitor set to
    /// "looks like 3008 x 1692" has a 6016-pixel-wide desktop that macOS then shrinks to its 3840 real pixels: drawing
    /// the scene at 6016 would cost two and a half times as much for detail nobody can see.
    private(set) var sceneShare = 1.0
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
    /// This screen shows the same view as the others. `shape`: width over height of the main screen, whose picture it is.
    var twin = false, shape = 1.0
    /// Is its picture one that is drawn once for all of them?
    private(set) var sharing = false
    /// GPU time per frame over the last half second, other apps' work included.
    var gpuAverage: Double { sharing ? engine.same.drawing.average : meter.average }
    private let meter = GPUMeter(), shown = ShownMeter()

    private var size = PictureSize()
    /// One of several screens: it starts smaller and grows while there is room, instead of starting at full size and stumbling.
    func amongOthers() { size = twin ? PictureSize(start: 0.65, patience: 90, full: 0.5, room: 0.6, low: 0.6) : PictureSize(start: 0.75, patience: 60, full: 0.5, room: 0.65) }
    /// even its smallest size above 60 fps doesn't hold the rate
    var stuck: Bool { sharing ? engine.same.size.stuck : size.stuck }
    /// until when this screen runs at half its rate, because something else on the Mac needs the GPU
    var restUntil: Double { sharing ? engine.same.size.restUntil : size.restUntil }
    var dynScale: Double { sharing ? engine.same.size.scale : size.scale }
    /// how often this screen refreshes a second, and how long one frame stays up on it
    var top = 60
    private var frameTime: Double { ScreenPace.interval(preferredFramesPerSecond, top: top) }
    /// What each screen asks of the one GPU they share: the share of its time, and the full-size frames a second that buys.
    private static var loads: [ObjectIdentifier: (load: Double, frames: Double, at: Double, scale: Double, fps: Int, rests: Bool, asked: Double)] = [:]
    /// The share of its time the GPU spends on all screens together, and its time for one frame at full size.
    var gpuLoad: Double { sharing ? engine.same.load : ownLoad }
    var gpuCost: Double { sharing ? engine.same.cost : ownCost }
    private var ownLoad = 0.0, ownCost = 0.0
    /// what is on screen: the place, or the trip
    private var placeKey: Int { let j = engine.journey; return j.travelP == nil ? j.index : 1000 + j.index * 32 + j.next }
    private func governResolution(now: Double) {
        let fps = max(preferredFramesPerSecond, 1)
        if size.show(placeKey + (fps > 60 ? 100_000 : fps < 45 ? 200_000 : 0)) { meter.forget(skip: 20); shown.forget(skip: 20) }
        let g = gpuAverage, was = size.scale
        guard g > 0 else { return }
        let me = ObjectIdentifier(self)
        JourneyView.loads[me] = (g * Double(fps), Double(fps) * was * was, now, was, fps, size.restUntil > now, size.asked)
        let all = JourneyView.loads.values.filter { now - $0.at < 1 }
        var others = PictureSize.Others()
        for (k, o) in JourneyView.loads where k != me && now - o.at < 1 {
            others.least = min(others.least, o.scale)
            if o.scale > PictureSize.floor(o.fps) { others.sharpest = max(others.sharpest, o.scale) }
            if o.rests { others.resting = true }
            if now - o.asked < 1 { others.asking = true }
        }
        ownLoad = all.reduce(0) { $0 + $1.load }
        ownCost = ownLoad / all.reduce(0) { $0 + $1.frames }
        let late = shown.late ?? meter.late
        if let s = knobs.double("HOLD_SIZE") { size.hold(s); return }
        guard size.frame(now: now, fps: fps, late: late, load: gpuLoad, cost: gpuCost, others: others) else { return }
        if JourneyView.logging {
            FileHandle.standardError.write(String(format: "res %.0f%% -> %.0f%% (GPU %.0f%% busy, %.1f ms a full frame, %d of 30 late, %d fps, view %x) at %.1f\n", was * 100, size.scale * 100,
                gpuLoad * 100, gpuCost * 1000, late, fps, UInt(bitPattern: ObjectIdentifier(self).hashValue) & 0xffff, now).data(using: .utf8)!)
        }
        meter.forget(skip: 8); shown.forget(skip: 8)
    }
    private var targets = RenderTargets()
    private var coveredFor = 0, sharedFor = 0
    /// Called once a second. After a while behind windows the space the pictures are made in is given back (about 100 MB a screen);
    /// what is on the screen stays there, and the first new frame makes the space again.
    func rest() {
        coveredFor = isPaused ? coveredFor + 1 : 0
        // (and while the picture is one for all screens, this one needs no space of its own)
        sharedFor = sharing && !isPaused ? sharedFor + 1 : 0
        if coveredFor == 20 || sharedFor == 10 { targets = RenderTargets() }
    }
    static let logging = ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil
    private var statFrames = 0, statGPU = 0.0, statClock = CACurrentMediaTime()
    private var statLast = 0.0, statLate = 0, statWorst = 0.0
    private var shownLast = 0.0, shownLate = 0, shownWorst = 0.0, shownHist: [Int: Int] = [:]
    private var simLast = 0.0, judder: [String: Int] = [:]

    init(frame: CGRect, engine: Engine, fps: Int) {
        self.engine = engine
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
        let q = engine.quality
        let scale = (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * q.drawScale
        drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let real = JourneyView.realPixels(window?.screen ?? NSScreen.main)
        sceneShare = min(1, max(0.2, q.sceneScale * real / q.drawScale))
    }
    /// The screen's real pixels across over the desktop's: 1 on most screens, less when macOS runs it scaled.
    static func realPixels(_ screen: NSScreen?) -> Double {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let modes = CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode]
        else { return 1 }
        let native = modes.filter { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }.map { max($0.pixelWidth, $0.pixelHeight) }.max() ?? 0
        let drawn = Double(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
        guard native > 0, drawn > 0 else { return 1 }
        let k = Double(native) / drawn
        return k > 0.97 ? 1 : max(0.5, k)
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
    /// After a hiccup a screen's finished frames can stand in line: from then on every draw waits for one of them to be shown before it
    /// gets a buffer, and all other screens wait with it. Leaving out one draw empties the line again; the one in hand fills the gap.
    private var inLine = 0, lineCleared = 0.0
    /// when each screen last drew
    private static var moving: [ObjectIdentifier: Double] = [:]
    func draw(in view: MTKView) {
        let now = CACurrentMediaTime(), me = ObjectIdentifier(self)
        JourneyView.moving[me] = now
        if inLine >= 2, now - lineCleared > 0.2, refreshFrames == 0, !holdStill, JourneyView.moving.contains(where: { $0.key != me && now - $0.value < 0.2 }) {
            inLine = 0; lineCleared = now; return
        }
        coveredFor = 0
        let refreshing = refreshFrames > 0
        var reuse = false
        if refreshing {
            refreshFrames -= 1
            if refreshFrames == 0 { isPaused = shouldPause }   // whatever was asked for meanwhile
            engine.resume()          // time stands still: don't let the shared clock jump on the next tick
        } else {
            sharing = false
            if twin, !holdStill {
                let k = Double(drawableSize.height) * shape / Double(max(drawableSize.width, 1))          // (the part that is cut off counts too)
                engine.same.here(me, now: now, wide: Double(drawableSize.width) * max(1, k) * sceneShare, fps: preferredFramesPerSecond, every: frameTime, meter: shown)
                sharing = !engine.apart && !knobs.has("NO_SHARE")
            }
            // the picture on its way to the other screens is new to this one too: nothing to draw
            reuse = sharing && engine.same.isNew(to: me, now: now)
            if sharing, !reuse {
                engine.tick(by: ObjectIdentifier(engine.same), now: now, interval: engine.same.every)
                engine.same.govern(now: now, key: placeKey, trip: engine.journey.travelP)
            } else if !sharing {
                engine.tick(by: me, now: now, interval: frameTime)
                governResolution(now: now)
            }
        }
        let tStep = CACurrentMediaTime()
        guard let drawable = currentDrawable, let cmd = engine.gpu.queue.makeCommandBuffer() else { return }
        let tDrawable = CACurrentMediaTime()
        inLine = tDrawable - tStep > min(0.003, frameTime * 0.3) ? inLine + 1 : 0
        if sharing, !refreshing {
            let same = engine.same
            if !reuse {
                engine.picture(cmd, same.targets, area: V2(Float(same.wide), Float(same.wide / shape)), scale: same.size.scale)
                same.drew(sim: engine.simTime, now: now)
            }
            engine.show(cmd, drawable.texture, same.targets, shape: shape, main: primary, scale: sceneShare)
            same.took(me)
        } else {
            // (a still that stays up is worth its full size)
            engine.render(cmd, target: drawable.texture, targets: targets, screens: screens, primary: primary, scale: sceneShare * (holdStill ? 1 : dynScale),
                          shape: twin && !primary ? shape : nil)
        }
        if JourneyView.logging {
            let tEnd = CACurrentMediaTime()
            if tDrawable - tStep > 0.003 {
                FileHandle.standardError.write(String(format: "held up: %.1f ms for a drawable, %dx%d at %.3f\n", (tDrawable - tStep) * 1000, Int(drawableSize.width), Int(drawableSize.height), now).data(using: .utf8)!)
            }
            if (tStep - now) + (tEnd - tDrawable) > 0.008 || (statLast > 0 && now - statLast > 0.03) {
                FileHandle.standardError.write(String(format: "slow frame: since last draw %.1f ms, step %.1f, drawable wait %.1f, encode %.1f\n",
                    (now - statLast) * 1000, (tStep - now) * 1000, (tDrawable - tStep) * 1000, (tEnd - tDrawable) * 1000).data(using: .utf8)!)
            }
        }
        let every = sharing ? engine.same.every : frameTime, meter = !sharing ? self.meter : reuse ? engine.same.showing : engine.same.drawing
        cmd.addCompletedHandler { c in meter.note(c, begun: now, every: every) }
        let shown = shown, up = frameTime
        drawable.addPresentedHandler { d in shown.note(d.presentedTime, every: up) }
        if JourneyView.logging {
            // pacing: frames that came more than half an interval late
            let want = frameTime
            if statLast > 0, !refreshing {
                let gap = now - statLast
                if gap > want * 1.5 { statLate += 1 }
                statWorst = max(statWorst, gap)
            }
            statLast = now
            cmd.addCompletedHandler { [weak self] c in
                let gpu = c.gpuEndTime - c.gpuStartTime
                DispatchQueue.main.async { self?.statFrames += 1; self?.statGPU += gpu }
            }
            if now - statClock > 5 {
                let n = max(statFrames, 1)
                let msg = String(format: "frames %d in 5s, avg GPU %.2f ms, late %d (shown late %d, worst shown gap %.1f ms), %d fps, drawable %dx%d, scene %.0f%% of it, at %@\n",
                                 statFrames, statGPU / Double(n) * 1000, statLate, shownLate, shownWorst * 1000, preferredFramesPerSecond,
                                 Int(drawableSize.width), Int(drawableSize.height), (sharing ? engine.same.wide / Double(drawableSize.width) : sceneShare) * dynScale * 100, engine.currentName + (sharing ? String(format: " (one picture for all, done after %.2f)", engine.same.drawing.span) : ""))
                statLate = 0; statWorst = 0; shownLate = 0; shownWorst = 0
                FileHandle.standardError.write(msg.data(using: .utf8)!)
                let h = shownHist.sorted { $0.key < $1.key }.map { "\($0.key)ms x\($0.value)" }.joined(separator: " ")
                FileHandle.standardError.write("  shown gaps: \(h)\n".data(using: .utf8)!)
                let j = judder.sorted { $0.value > $1.value }.map { "moved \($0.key) x\($0.value)" }.joined(separator: ", ")
                FileHandle.standardError.write("  moved/held frames: \(j)\n".data(using: .utf8)!)
                shownHist = [:]; judder = [:]
                statFrames = 0; statGPU = 0; statClock = now
            }
        }
        if JourneyView.logging {
            // what actually reached the screen: gaps between presented frames
            let want = frameTime
            let sim = sharing ? engine.same.sim : engine.simTime
            drawable.addPresentedHandler { [weak self] d in
                let at = d.presentedTime
                guard at > 0 else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.shownLast > 0 {
                        let gap = at - self.shownLast
                        if gap > want * 1.5 { self.shownLate += 1 }
                        self.shownWorst = max(self.shownWorst, gap)
                        self.shownHist[Int((gap * 1000).rounded()), default: 0] += 1
                        // judder: how far the picture moved (in frames) against how long the last one was up
                        let moved = (sim - self.simLast) / want, held = gap / want
                        self.judder[String(format: "%.0f/%.0f", moved, held), default: 0] += 1
                    }
                    self.shownLast = at; self.simLast = sim
                }
            }
        }
        // Even pacing: each frame stays on screen for at least one frame interval. Presenting as soon as the
        // GPU finishes lets a frame land a refresh early or late (17 or 50 ms instead of 33 at 30 fps on a
        // 60 Hz screen), and that uneven rhythm is what makes steady motion look choppy.
        cmd.present(drawable, afterMinimumDuration: frameTime * 0.9)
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
    engine.journey.force(index: stop, travel: travel, to: to)
    if caption { engine.showCaption(stop) }
    var acc: Float = 0
    while acc < seconds { engine.step(1.0 / 30); acc += 1.0 / 30 }
    let target = engine.gpu.tex(width, height, .bgra8Unorm_srgb, [.renderTarget, .shaderRead], .shared)
    var times: [Double] = []
    // JOURNEY_SNAP_FRAMES: render more frames before the picture is taken (to see settled, interleaved effects)
    let frames = max(4, Int(knobs["SNAP_FRAMES"] ?? "") ?? 10)
    // JOURNEY_SNAP_FLICKER=x,y,w,h (fractions of the picture): measure how much that area flickers over the last
    // 30 frames (film grain off): the change between frames, and the part of it that isn't steady motion
    // (each frame against the average of its neighbours: crawling detail scores high, smooth sway low)
    let fl = knobs["SNAP_FLICKER"]?.split(separator: ",").compactMap { Double($0) }
    var lumas: [[Float]] = []
    var d1 = 0.0, d2 = 0.0, nd1 = 0, nd2 = 0
    if fl != nil { engine.grain = 0 }
    if knobs["PASSES"] != nil { engine.timer = PassTimer(engine.gpu.device) }
    if let g = knobs["GRAIN"].flatMap(Float.init) { engine.grain = g }   // 0: no film grain
    var script = knobs["DESK"].map(DeskScript.init)      // JOURNEY_DESK: a pretend desktop (see Shots.swift)
    for i in 0..<frames {
        let cmd = engine.gpu.queue.makeCommandBuffer()!
        // JOURNEY_RES2: switch to this resolution halfway (timing a resolution step), printing each frame's times
        let res2 = knobs["RES2"].flatMap(Double.init)
        let res = res2 != nil && i >= frames / 2 ? res2! : knobs["RES"].flatMap(Double.init) ?? 1
        let t0 = CACurrentMediaTime()
        engine.timer?.start()
        engine.render(cmd, target: target, screens: screens, scale: res)
        let t1 = CACurrentMediaTime()
        cmd.commit(); cmd.waitUntilCompleted()
        if i >= 6 { engine.timer?.collect() }
        if res2 != nil && abs(i - frames / 2) <= 3 {
            print(String(format: "frame %d res %.2f: encode %.1f ms, GPU %.1f ms, wall %.1f ms", i, res, (t1 - t0) * 1000,
                         (cmd.gpuEndTime - cmd.gpuStartTime) * 1000, (CACurrentMediaTime() - t0) * 1000))
        }
        if let err = cmd.error { print("GPU error:", err); return false }
        if let f = fl, f.count == 4, i >= frames - 30 {
            let x0 = Int(f[0] * Double(width)), y0 = Int(f[1] * Double(height))
            let cw = Int(f[2] * Double(width)), ch = Int(f[3] * Double(height))
            var px = [UInt8](repeating: 0, count: cw * ch * 4)
            target.getBytes(&px, bytesPerRow: cw * 4, from: MTLRegionMake2D(x0, y0, cw, ch), mipmapLevel: 0)
            var l = [Float](repeating: 0, count: cw * ch)
            for k in 0..<(cw * ch) { l[k] = 0.0722 * Float(px[k * 4]) + 0.7152 * Float(px[k * 4 + 1]) + 0.2126 * Float(px[k * 4 + 2]) }
            lumas.append(l)
            if lumas.count >= 2 {
                let a = lumas[lumas.count - 2]
                for k in 0..<l.count { d1 += Double(abs(l[k] - a[k])) }
                nd1 += l.count
            }
            if lumas.count >= 3 {
                let a = lumas[lumas.count - 3], b = lumas[lumas.count - 2]
                for k in 0..<l.count { d2 += Double(abs(b[k] - (a[k] + l[k]) * 0.5)) }
                nd2 += l.count
                lumas.removeFirst()
            }
        }
        if i >= 3 { times.append(cmd.gpuEndTime - cmd.gpuStartTime) }
        if i >= 3 && frames > 10 && i < frames - max(10, min(40, frames - 10)) { times.removeLast() }   // time only the last frames
        if i < frames - 1 && knobs["SNAP_STILL"] == nil {
            script?.apply(engine.world, t: Float(i) / 60, dt: 1.0 / 60, aspect: Float(width) / Float(height))
            engine.step(1.0 / 60)
        }
    }
    if let t = engine.timer { print(t.report()) }
    // "best" is the quickest eighth: what the scene itself needs when other apps share the GPU
    let quick = times.sorted()[times.count / 8]
    print(String(format: "%@ %dx%d %@: GPU avg %.2f ms, max %.2f ms, best %.2f ms", engine.currentName, width, height, quality.rawValue,
                 times.reduce(0, +) / Double(times.count) * 1000, (times.max() ?? 0) * 1000, quick * 1000))
    if nd2 > 0 { print(String(format: "flicker: change %.3f, unsteady %.3f (of 255)", d1 / Double(nd1), d2 / Double(nd2))) }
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
