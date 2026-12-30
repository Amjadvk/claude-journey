// Live rendering for the lock screen: the real Claude Journey engine (journey/*.swift, compiled into this
// extension) draws into a CAMetalLayer inside each remote CAContext the wallpaper agent hosts.
import Foundation
import Metal
import QuartzCore
import os
import CoreGraphics
import AppKit
import ImageIO

private let liveLog = Logger(subsystem: "local.claude.journey.wallpaper", category: "live")

final class LiveRenderer {
    static let shared = LiveRenderer()

    /// One screen: a still (the last picture that was drawn here), and over it the live picture's layer, only there while the engine is.
    private final class Surface {
        let still: CALayer
        private(set) var live: CAMetalLayer?
        var revealed = false
        init(still: CALayer) { self.still = still }
        func begin(_ dev: MTLDevice) {
            guard live == nil else { return }
            let m = CAMetalLayer()
            m.device = dev
            m.pixelFormat = .bgra8Unorm_srgb
            m.framebufferOnly = false        // (copied to the other screens, and kept as the next still)
            m.isOpaque = true
            m.frame = still.bounds
            m.drawableSize = CGSize(width: 3840, height: 2160)
            m.opacity = 0            // revealed by the first live frame; the still shows until then
            still.addSublayer(m)
            live = m; revealed = false
        }
        func end() { live?.removeFromSuperlayer(); live = nil; revealed = false }
    }
    private let queue = DispatchQueue(label: "local.claude.journey.render", qos: .userInteractive)
    private var engine: Engine?
    private var engineFailed = false
    private var surfaces: [String: Surface] = [:]
    private var targets = RenderTargets()
    private var timer: DispatchSourceTimer?
    private var paused = true
    private(set) var drawn = 0              // (all pictures so far, for the test)
    private var frames = 0, statClock = CACurrentMediaTime(), gpuTime = 0.0
    /// the lock screen is glanced at, not watched: 30 fps is plenty and halves the work
    let fps = 30
    /// with no keyboard or mouse for this long while locked, the lock screen holds still (nobody is
    /// there; an awake external monitor would otherwise draw all night). Any input brings it back.
    static var stillAfter: Double = 120
    /// a running screen saver animates this long, then holds still too (an awake monitor all night)
    static var saverStillAfter: Double = 15 * 60
    /// while it holds still it looks up this often, for a moment: so it stands where the day's route is by now
    static var glimpseEvery: Double = 5 * 60, glimpseFor: Double = 3
    private var glimpseAt: CFTimeInterval = 0, glimpsing = false
    /// The screen saver is on, by macOS's own messages. A screen saver that is a wallpaper, like this one, is shown by the
    /// wallpaper agent itself: no program of its own runs that we could look for.
    private var saverOn = false
    private var saverSince: CFTimeInterval = 0, shownSince: CFTimeInterval = 0
    /// Nobody is at the Mac, going by how long the screen saver has been on (nil: it isn't), how long the lock screen has been
    /// shown, and how long nobody has touched anything. A screen saver only starts after many idle minutes: they don't count.
    static func nobodyThere(saver: Double?, shown: Double, idle: Double) -> Bool {
        if let saver { return saver > saverStillAfter && idle > stillAfter }
        return min(shown, idle) > stillAfter
    }
    private var stillIdle = false
    private var stillBattery = false, thrifty = false
    /// When the lock screen has been out of sight for this long, everything is let go: the engine and its pictures take several
    /// hundred megabytes, and starting again takes about half a second (the still shows until then).
    static var letGoAfter: Double = 30
    private var unseenSince: CFTimeInterval = 0
    /// (testing: pretends that the screen is locked, that the screen saver is on, and how long nobody has touched anything)
    static var pretend: (locked: Bool, saver: Bool, idle: Double)?

    // ---- the app's settings: the lock screen shows the place the desktop shows
    private var talk = UserDefaults.standard.string(forKey: "talk").flatMap(LockTalk.init(text:)) ?? LockTalk()
    private var askedAt: CFTimeInterval = 0, answered = false, listening = false
    private func ask() {
        askedAt = CACurrentMediaTime(); answered = false
        call()
        queue.asyncAfter(deadline: .now() + 0.25) { self.checkVisible() }       // (no answer: the settings of last time)
    }
    /// (not before we can hear the answer: it comes within milliseconds)
    private func call() {
        guard listening else { return }
        DistributedNotificationCenter.default().postNotificationName(LockTalk.ask, object: nil, userInfo: nil, deliverImmediately: true)
    }
    private func told(_ text: String) {
        guard let t = LockTalk(text: text) else { return }
        answered = true
        if t != talk {
            talk = t
            UserDefaults.standard.set(text, forKey: "talk")
            if let engine { t.apply(to: engine) }
        }
        liveLog.notice("settings: \(text, privacy: .public)")
        checkVisible()
    }

    // ---- the still: always the last place that was seen here, never the same picture every time
    static var stillURL: URL? = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
        .map { $0.appendingPathComponent("Clawper lock screen/last.jpg") }
    static func lastPicture() -> CGImage? {
        stillURL.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCache: false] as CFDictionary) }
    }
    /// no picture has been kept yet since the screen was locked
    private var owed = false
    private var keptAt: CFTimeInterval = 0, liveFrames = 0
    /// Copies a finished picture out of the graphics chip and writes it down.
    private func keep(_ t: MTLTexture, _ cmd: MTLCommandBuffer, _ blit: MTLBlitCommandEncoder) {
        let w = t.width, h = t.height, row = w * 4
        guard let url = LiveRenderer.stillURL, let buf = cmd.device.makeBuffer(length: row * h, options: .storageModeShared) else { return }
        blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: buf, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * h)
        owed = false; keptAt = CACurrentMediaTime()
        let name = engine?.currentName ?? ""
        cmd.addCompletedHandler { [weak self] c in
            guard c.status == .completed else { return }
            DispatchQueue.global(qos: .utility).async {
                guard LiveRenderer.write(buf, w, h, to: url), let img = LiveRenderer.lastPicture() else { liveLog.error("the still could not be written"); return }
                liveLog.notice("still kept: \(name, privacy: .public)")
                self?.queue.async {
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    self?.surfaces.values.forEach { $0.still.contents = img }
                    CATransaction.commit(); CATransaction.flush()
                }
            }
        }
    }
    private static func write(_ buf: MTLBuffer, _ w: Int, _ h: Int, to url: URL) -> Bool {
        let data = Data(bytesNoCopy: buf.contents(), count: w * h * 4, deallocator: .none), out = NSMutableData()
        guard let from = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                provider: from, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let to = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(to, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { return false }
        return withExtendedLifetime(buf) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return out.write(to: url, atomically: true)
        }
    }
    /// The Mac was unlocked before a picture could be kept: one of now is drawn, out of sight, for the next time.
    private func paint() {
        ensureEngine()
        guard let engine, let dev = device else { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 2560, height: 1440, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        guard let t = dev.makeTexture(descriptor: d) else { return }
        let T = RenderTargets(), n = 24
        for _ in 0..<60 { engine.step(1.0 / 30) }
        for i in 0..<n {                                    // (some things build up from picture to picture)
            engine.step(1.0 / 30)
            guard let cmd = engine.gpu.queue.makeCommandBuffer() else { return }
            engine.render(cmd, target: t, targets: T)
            if i == n - 1, let blit = cmd.makeBlitCommandEncoder() { keep(t, cmd, blit); blit.endEncoding() }
            cmd.commit(); cmd.waitUntilCompleted()
        }
    }

    let device = MTLCreateSystemDefaultDevice()

    /// Adds a screen: the live picture comes over this layer when it can be seen.
    func attach(over still: CALayer, key: String) {
        queue.async {
            let first = self.surfaces.isEmpty
            self.surfaces[key] = Surface(still: still)
            liveLog.notice("attach \(key, privacy: .public) (\(self.surfaces.count) surface(s))")
            self.startWatching()
            if first {
                self.owed = true
                // started for the screen saver, we may have missed the message that it is on; but it is shown to nobody only then
                if !self.saverOn, self.idle() > LiveRenderer.stillAfter { self.saverOn = true }
                self.ask()
            }
            self.checkVisible()
        }
    }
    func detach(key: String) {
        queue.async {
            self.surfaces[key] = nil
            liveLog.notice("detach \(key, privacy: .public) (\(self.surfaces.count) left)")
            if self.surfaces.isEmpty { self.saverOn = false }
            self.updateTimer()
        }
    }
    // ---- visibility: macOS sends no stop message after unlock (live test 4: drew for 40+ min), so we check ourselves.
    // Draw only while (screen locked OR screen saver running) AND the main display is awake.
    private var watchTimer: DispatchSourceTimer?
    private var observing = false
    private func startWatching() {
        guard watchTimer == nil else { return }
        // Screen saver start/stop arrive as distributed notifications, delivered on the main run loop
        // (the extension's XPC main keeps it running). Not on a thread of our own: a run loop with no
        // sources returns at once, and the old `while true { run(until:) }` spun a whole core forever.
        if !observing {
            observing = true
            DispatchQueue.main.async { [weak self] in
                let dnc = DistributedNotificationCenter.default()
                for name in ["com.apple.screensaver.didstart", "com.apple.screensaver.didstop", "com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
                    dnc.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { _ in
                        self?.queue.async {
                            liveLog.notice("\(name, privacy: .public)")
                            if name.hasSuffix("didstart") { self?.saverOn = true } else if !name.hasSuffix("IsLocked") { self?.saverOn = false }
                            if name.hasSuffix("didstop") { self?.shownSince = 0 }      // (somebody is there)
                            self?.checkVisible()
                        }
                    }
                }
                dnc.addObserver(forName: LockTalk.tell, object: nil, queue: nil) { n in
                    guard let text = n.object as? String else { return }
                    self?.queue.async { self?.told(text) }
                }
                self?.queue.async { self?.listening = true; self?.call() }
            }
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.checkVisible() }
        t.resume(); watchTimer = t
    }
    /// how long nobody has touched the keyboard or the mouse
    private func idle() -> Double {
        if let p = LiveRenderer.pretend { return p.idle }
        return CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
    }
    /// (a screen saver of the older kind is a program of its own)
    private func saverEngineRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").isEmpty
    }
    private func checkVisible() {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any], pretend = LiveRenderer.pretend
        let locked = pretend?.locked ?? ((session?["CGSSessionScreenIsLocked"] as? Int ?? 0) != 0)
        let asleep = pretend == nil && CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let saver = pretend?.saver ?? (saverOn || saverEngineRunning())
        let now = CACurrentMediaTime(), seen = (locked || saver) && !asleep
        if !answered, !surfaces.isEmpty, now - askedAt > 0.8, now - askedAt < 6 { call() }        // (once more)
        if saver { if saverSince == 0 { saverSince = now } } else { saverSince = 0 }
        if seen { if shownSince == 0 { shownSince = now } } else { shownSince = 0 }
        // nobody at the Mac: hold the last frame as a still. The lock screen alone does so after two
        // idle minutes; a screen saver is there to be looked at, so it keeps moving for a while first.
        stillIdle = seen && LiveRenderer.nobodyThere(saver: saver ? now - saverSince : nil, shown: now - shownSince, idle: idle())
        // the battery running low: a still too
        if let b = PowerWatch.state(), b.onBattery {
            stillBattery = b.percent <= PowerWatch.threshold || ProcessInfo.processInfo.isLowPowerModeEnabled
            thrifty = true
        } else { stillBattery = false; thrifty = false }
        if !stillIdle || now > glimpseAt + LiveRenderer.glimpseFor { glimpseAt = now + LiveRenderer.glimpseEvery }
        let glimpse = stillIdle && now >= glimpseAt
        let visible = seen && !stillBattery && (!stillIdle || glimpse)
        if seen { unseenSince = 0 } else if unseenSince == 0 { unseenSince = now }
        if unseenSince > 0, now - unseenSince > LiveRenderer.letGoAfter {
            if owed, surfaces.isEmpty { owed = false; if !stillBattery { paint() } }
            letGo()
        }
        if visible, answered || now - askedAt > 0.2 { ensureEngine() }
        if glimpse != glimpsing { glimpsing = glimpse; if glimpse { engine?.catchUp() } }
        if visible == paused {   // state changed
            liveLog.notice("visible=\(visible) (locked=\(locked) saver=\(saver) asleep=\(asleep) idle=\(self.stillIdle) glimpse=\(glimpse) battery=\(self.stillBattery))")
            paused = !visible
            engine?.resume(); liveFrames = 0
        }
        updateTimer()
    }

    private func letGo() {
        guard engine != nil else { return }
        engine = nil; targets = RenderTargets()
        // (the still shows again: by now the last picture)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surfaces.values.forEach { $0.end() }
        CATransaction.commit(); CATransaction.flush()
        liveLog.notice("out of sight: engine let go")
        // (and what was freed goes back to the system)
        queue.asyncAfter(deadline: .now() + 2) { malloc_zone_pressure_relief(nil, 0) }
    }

    private func ensureEngine() {
        guard engine == nil, !engineFailed, let dev = device else { return }
        let t0 = CACurrentMediaTime()
        do {
            let e = try Engine(device: dev, quality: .high, frugal: true)
            e.ambience = nil
            talk.apply(to: e)        // the same place the desktop shows right now
            engine = e; liveFrames = 0
            liveLog.notice("engine ready in \(Int((CACurrentMediaTime() - t0) * 1000)) ms at \(e.currentName, privacy: .public)")
        } catch {
            engineFailed = true
            liveLog.error("engine failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func updateTimer() {
        let run = !surfaces.isEmpty && !paused && engine != nil
        if run, timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / fps), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.frame() }
            t.resume()
            timer = t
            liveLog.notice("frame loop started")
        } else if !run, let t = timer {
            t.cancel(); timer = nil
            liveLog.notice("frame loop stopped")
        }
    }

    private func frame() {
        guard let engine else { return }
        let now = CACurrentMediaTime()
        engine.tick(now: now, interval: 1.0 / Double(fps))
        if let dev = device, surfaces.values.contains(where: { $0.live == nil }) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            surfaces.values.forEach { $0.begin(dev) }
            CATransaction.commit(); CATransaction.flush()
        }
        // every screen shows the same picture: it is drawn once and copied
        let shown = surfaces.values.compactMap { s in s.live?.nextDrawable().map { (s, $0) } }
        guard let first = shown.first?.1, let cmd = engine.gpu.queue.makeCommandBuffer() else { return }
        engine.render(cmd, target: first.texture, targets: targets, scale: thrifty ? PictureSize.thrifty : 1)
        liveFrames += 1
        let keeps = liveFrames > fps && engine.journey.travelP == nil && (owed || glimpsing && liveFrames == 2 * fps || now - keptAt > 300)
        if shown.count > 1 || keeps, let blit = cmd.makeBlitCommandEncoder() {
            for (_, d) in shown.dropFirst() { blit.copy(from: first.texture, to: d.texture) }
            if keeps { keep(first.texture, cmd, blit) }
            blit.endEncoding()
        }
        for (s, _) in shown where !s.revealed {   // first live frame: fade the Metal layer in over the still
            s.revealed = true
            CATransaction.begin(); CATransaction.setAnimationDuration(0.8)
            s.live?.opacity = 1
            CATransaction.commit(); CATransaction.flush()
            liveLog.notice("first live frame")
        }
        cmd.addCompletedHandler { [weak self] c in
            let g = c.gpuEndTime - c.gpuStartTime
            self?.queue.async { self?.gpuTime += g }
        }
        shown.forEach { cmd.present($0.1) }
        cmd.commit()
        frames += 1; drawn += 1
        if now - statClock > 30 {
            liveLog.notice("\(self.frames) frames in 30 s, avg GPU \(String(format: "%.2f", self.gpuTime / Double(max(self.frames, 1)) * 1000), privacy: .public) ms, at \(engine.currentName, privacy: .public)")
            frames = 0; gpuTime = 0; statClock = now
        }
    }
}
