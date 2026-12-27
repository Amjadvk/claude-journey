// Live rendering for the lock screen: the real Claude Journey engine (journey/*.swift, compiled into this
// extension) draws into a CAMetalLayer inside each remote CAContext the wallpaper agent hosts.
import Foundation
import Metal
import QuartzCore
import os
import CoreGraphics
import AppKit

private let liveLog = Logger(subsystem: "local.claude.journey.wallpaper", category: "live")

final class LiveRenderer {
    static let shared = LiveRenderer()

    /// One screen: the still, and over it the live picture's layer, which is only there while the engine is.
    private final class Surface {
        let still: CALayer
        private(set) var live: CAMetalLayer?
        var targets = RenderTargets(), revealed = false
        init(still: CALayer) { self.still = still }
        func begin(_ dev: MTLDevice) {
            guard live == nil else { return }
            let m = CAMetalLayer()
            m.device = dev
            m.pixelFormat = .bgra8Unorm_srgb
            m.framebufferOnly = true
            m.isOpaque = true
            m.frame = still.bounds
            m.drawableSize = CGSize(width: 3840, height: 2160)
            m.opacity = 0            // revealed by the first live frame; the still shows until then
            still.addSublayer(m)
            live = m; revealed = false
        }
        func end() { live?.removeFromSuperlayer(); live = nil; targets = RenderTargets(); revealed = false }
    }
    private let queue = DispatchQueue(label: "local.claude.journey.render", qos: .userInteractive)
    private var engine: Engine?
    private var engineFailed = false
    private var surfaces: [String: Surface] = [:]
    private var timer: DispatchSourceTimer?
    private var paused = false
    private var frames = 0, statClock = CACurrentMediaTime(), gpuTime = 0.0
    /// the lock screen is glanced at, not watched: 30 fps is plenty and halves the work
    let fps = 30
    /// with no keyboard or mouse for this long while locked, the lock screen holds still (nobody is
    /// there; an awake external monitor would otherwise draw all night). Any input brings it back.
    static let stillAfter: Double = 120
    /// a running screen saver animates this long, then holds still too (an awake monitor all night)
    static let saverStillAfter: Double = 15 * 60
    private var saverSince: CFTimeInterval = 0
    private var stillIdle = false
    private var stillBattery = false
    /// When the lock screen has been out of sight for this long, everything is let go: the engine and its pictures take several
    /// hundred megabytes, and starting again takes about half a second (the still shows until then).
    static let letGoAfter: Double = 30
    private var unseenSince: CFTimeInterval = 0
    /// (testing: pretends that the screen is locked and someone is there, or not)
    static var pretend: Bool?

    let device = MTLCreateSystemDefaultDevice()

    /// Adds a screen: the live picture comes over this layer when it can be seen.
    func attach(over still: CALayer, key: String) {
        queue.async {
            self.surfaces[key] = Surface(still: still)
            liveLog.notice("attach \(key, privacy: .public) (\(self.surfaces.count) surface(s))")
            self.startWatching()
            self.checkVisible()
        }
    }
    func detach(key: String) {
        queue.async {
            self.surfaces[key] = nil
            liveLog.notice("detach \(key, privacy: .public) (\(self.surfaces.count) left)")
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
                        self?.queue.async { liveLog.notice("\(name, privacy: .public)"); self?.checkVisible() }
                    }
                }
            }
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.checkVisible() }
        t.resume(); watchTimer = t
    }
    /// the screen saver is on while its app runs (the notifications above only make us look sooner)
    private func saverEngineRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").isEmpty
    }
    private func checkVisible() {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = LiveRenderer.pretend ?? ((session?["CGSSessionScreenIsLocked"] as? Int ?? 0) != 0)
        let asleep = LiveRenderer.pretend == nil && CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let saver = saverEngineRunning()
        let now = CACurrentMediaTime()
        if saver { if saverSince == 0 { saverSince = now } } else { saverSince = 0 }
        // nobody at the Mac: hold the last frame as a still. The lock screen alone does so after two
        // idle minutes; a screen saver is there to be looked at, so it keeps moving for a while first.
        if saver {
            stillIdle = now - saverSince > LiveRenderer.saverStillAfter
        } else if let any = CGEventType(rawValue: ~0) {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
            stillIdle = LiveRenderer.pretend == nil && idle > LiveRenderer.stillAfter
        }
        // the battery running low: a still too
        if let b = PowerWatch.state(), b.onBattery {
            stillBattery = b.percent <= PowerWatch.threshold || ProcessInfo.processInfo.isLowPowerModeEnabled
        } else { stillBattery = false }
        let seen = (locked || saver) && !asleep, visible = seen && !stillIdle && !stillBattery
        if seen { unseenSince = 0 } else if unseenSince == 0 { unseenSince = now }
        if unseenSince > 0, now - unseenSince > LiveRenderer.letGoAfter { letGo() }
        if visible { ensureEngine() }
        if visible == paused {   // state changed
            liveLog.notice("visible=\(visible) (locked=\(locked) saver=\(saver) asleep=\(asleep) idle=\(self.stillIdle) battery=\(self.stillBattery))")
            paused = !visible
            engine?.resume()
        }
        updateTimer()
    }

    private func letGo() {
        guard engine != nil else { return }
        engine = nil
        // (the still shows again)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surfaces.values.forEach { $0.end() }
        CATransaction.commit(); CATransaction.flush()
        liveLog.notice("out of sight: engine let go")
        // (and what was freed goes back to the system)
        queue.asyncAfter(deadline: .now() + 2) { malloc_zone_pressure_relief(nil, 0) }
    }

    func setPaused(_ p: Bool) {
        queue.async {
            guard p != self.paused else { return }
            self.paused = p
            liveLog.notice("paused=\(p)")
            self.engine?.resume()   // don't jump the clock forward by the paused time
            self.updateTimer()
        }
    }

    private func ensureEngine() {
        guard engine == nil, !engineFailed, let dev = device else { return }
        let t0 = CACurrentMediaTime()
        do {
            let e = try Engine(device: dev, quality: .high, frugal: true)
            e.ambience = nil
            e.followItinerary()      // the same place the desktop shows right now
            engine = e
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
        for s in surfaces.values {
            guard let layer = s.live, let drawable = layer.nextDrawable(), let cmd = engine.gpu.queue.makeCommandBuffer() else { continue }
            engine.render(cmd, target: drawable.texture, targets: s.targets)
            if !s.revealed {   // first live frame: fade the Metal layer in over the still
                s.revealed = true
                CATransaction.begin(); CATransaction.setAnimationDuration(0.8)
                layer.opacity = 1
                CATransaction.commit(); CATransaction.flush()
                liveLog.notice("first live frame")
            }
            cmd.addCompletedHandler { [weak self] c in
                let g = c.gpuEndTime - c.gpuStartTime
                self?.queue.async { self?.gpuTime += g }
            }
            cmd.present(drawable)
            cmd.commit()
        }
        frames += 1
        if now - statClock > 30 {
            liveLog.notice("\(self.frames) frames in 30 s, avg GPU \(String(format: "%.2f", self.gpuTime / Double(max(self.frames, 1)) * 1000), privacy: .public) ms, at \(engine.currentName, privacy: .public)")
            frames = 0; gpuTime = 0; statClock = now
        }
    }
}
