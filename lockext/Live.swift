// Live rendering for the lock screen: the real Claude Journey engine (journey/*.swift, compiled into this
// extension) draws into a CAMetalLayer inside each remote CAContext the wallpaper agent hosts.
import Foundation
import Metal
import QuartzCore
import os
import CoreGraphics

private let liveLog = Logger(subsystem: "local.claude.journey.wallpaper", category: "live")

final class LiveRenderer {
    static let shared = LiveRenderer()

    private final class Surface { let layer: CAMetalLayer; let targets = RenderTargets(); var revealed = false
        init(layer: CAMetalLayer) { self.layer = layer } }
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
    private var stillIdle = false
    private var stillBattery = false

    let device = MTLCreateSystemDefaultDevice()

    /// Adds a layer to draw into; starts the frame loop (and builds the engine on first use).
    func attach(_ layer: CAMetalLayer, key: String) {
        queue.async {
            self.surfaces[key] = Surface(layer: layer)
            liveLog.notice("attach \(key, privacy: .public) (\(self.surfaces.count) surface(s))")
            self.ensureEngine()
            self.startWatching()
            self.updateTimer()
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
    private var saverRunning = false         // from the didstart/didstop notifications
    /// A screen saver running without a lock shows its own on-screen window.
    private func saverWindowOnScreen() -> Bool {
        guard let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return l.contains { (($0[kCGWindowOwnerName as String] as? String) ?? "").lowercased().contains("screensaver") }
    }
    private var watchTimer: DispatchSourceTimer?
    private var observerThread: Thread?
    private func startWatching() {
        guard watchTimer == nil else { return }
        // screen saver start/stop arrive as distributed notifications; they need a thread with a run loop
        let th = Thread { [weak self] in
            let dnc = DistributedNotificationCenter.default()
            for (name, running) in [("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)] {
                dnc.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { _ in
                    self?.queue.async { self?.saverRunning = running; liveLog.notice("screen saver running=\(running)"); self?.checkVisible() }
                }
            }
            while true { RunLoop.current.run(until: Date(timeIntervalSinceNow: 60)) }
        }
        th.name = "screensaver-observer"; th.start(); observerThread = th
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.checkVisible() }
        t.resume(); watchTimer = t
    }
    private func checkVisible() {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = (session?["CGSSessionScreenIsLocked"] as? Int ?? 0) != 0
        let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let saver = saverRunning || (!locked && saverWindowOnScreen())
        // nobody at the Mac, or the battery running low: hold the last frame as a still
        if let any = CGEventType(rawValue: ~0) {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
            stillIdle = idle > LiveRenderer.stillAfter
        }
        if let b = PowerWatch.state(), b.onBattery {
            stillBattery = b.percent <= PowerWatch.threshold || ProcessInfo.processInfo.isLowPowerModeEnabled
        } else { stillBattery = false }
        let visible = (locked || saver) && !asleep && !stillIdle && !stillBattery
        if visible == paused {   // state changed
            liveLog.notice("visible=\(visible) (locked=\(locked) saver=\(saver) asleep=\(asleep) idle=\(self.stillIdle) battery=\(self.stillBattery))")
            paused = !visible
            engine?.resume()
            updateTimer()
        }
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
            let e = try Engine(device: dev, quality: .high)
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
        engine.tick(now: now)
        for s in surfaces.values {
            guard let drawable = s.layer.nextDrawable(), let cmd = engine.gpu.queue.makeCommandBuffer() else { continue }
            engine.render(cmd, target: drawable.texture, targets: s.targets)
            if !s.revealed {   // first live frame: fade the Metal layer in over the still
                s.revealed = true
                CATransaction.begin(); CATransaction.setAnimationDuration(0.8)
                s.layer.opacity = 1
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
