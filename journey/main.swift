// Claude Journey — live wallpaper host. One borderless, click-through window per screen at desktop
// level. Rendering stops whenever the desktop is covered, the screen sleeps or the session locks.
import Cocoa
import Metal
import ServiceManagement
import Carbon.HIToolbox
import Sparkle

final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [NSWindow] = []
    private var views: [JourneyView] = []
    private var engine: Engine?
    private var statusItem: NSStatusItem!
    private var userPaused = knobs["PAUSED"] != nil   // (testing: start paused)
    private var systemPaused = false
    /// on battery and running low (or in Low Power Mode): the wallpaper holds still until plugged in
    private var batteryPaused = false
    private let power = PowerWatch()
    private let defaults = UserDefaults.standard

    private var quality: Quality {
        get { Quality(rawValue: defaults.string(forKey: "quality") ?? "") ?? .med }
        set { defaults.set(newValue.rawValue, forKey: "quality") }
    }
    private var fps: Int {
        get { let v = defaults.integer(forKey: "fps"); return v == 0 ? 60 : v }
        set { defaults.set(newValue, forKey: "fps") }
    }
    /// The frame rate chosen for each screen; one that was never set takes the rate nearest to `fps`.
    private var fpsByScreen: [String: Int] {
        get { defaults.dictionary(forKey: "fpsByScreen") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "fpsByScreen") }
    }
    private func rate(for screen: NSScreen?) -> Int {
        guard let screen else { return min(fps, 60) }
        return ScreenPace.rate(wish: fpsByScreen[ScreenPace.id(of: screen)] ?? fps, top: screen.maximumFramesPerSecond)
    }
    private func flag(_ key: String, _ def: Bool) -> Bool { defaults.object(forKey: key) == nil ? def : defaults.bool(forKey: key) }
    private var captions: Bool { get { flag("captions", true) } set { defaults.set(newValue, forKey: "captions") } }
    private var followClock: Bool { get { flag("followClock", true) } set { defaults.set(newValue, forKey: "followClock") } }
    private var extendScreens: Bool { get { flag("extendScreens", true) } set { defaults.set(newValue, forKey: "extendScreens") } }
    /// play only on the main screen (other screens keep their normal desktop picture)
    private var mainOnly: Bool { get { flag("mainOnly", false) } set { defaults.set(newValue, forKey: "mainOnly") } }
    private var sound: Bool { get { flag("sound", false) } set { defaults.set(newValue, forKey: "sound") } }
    /// the scene answers the pointer and the windows (DeskWatch.swift), and the mascot visits them (Perch.swift)
    private var desktopPlay: Bool { get { flag("desktopPlay", true) } set { defaults.set(newValue, forKey: "desktopPlay") } }
    private var visits: Bool { get { flag("visits", true) } set { defaults.set(newValue, forKey: "visits") } }
    private var deskWatch: DeskWatch?
    /// show the live journey when the Mac locks or sits idle (see LockScreen.swift)
    private var lockScreen: Bool { get { flag("lockScreen", false) } set { defaults.set(newValue, forKey: "lockScreen") } }
    /// ambient sound volume, slider position 0…1 (0.7 = the calibrated level)
    private var soundVolume: Float {
        get { defaults.object(forKey: "soundVolume") == nil ? 0.7 : defaults.float(forKey: "soundVolume") }
        set { defaults.set(newValue, forKey: "soundVolume") }
    }
    private var volumeSlider: NSSlider?
    private var presenceTimer: Timer?
    private var onTopTick = 0
    /// in-app updates from QStore (feed + signing key are in Info.plist)
    /// (a bare test build has no address to look for updates at: it would stop with an alert)
    private let updater = SPUStandardUpdaterController(startingUpdater: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil, updaterDelegate: nil, userDriverDelegate: nil)

    private let sightings = Sightings()
    /// "auto" (from the time zone) or a Climate raw value
    private var climateSetting: String {
        get { defaults.string(forKey: "climate") ?? "auto" }
        set { defaults.set(newValue, forKey: "climate") }
    }

    /// seconds spent at each place
    private var pace: Double {
        get { let v = defaults.double(forKey: "pace"); return v == 0 ? 15 * 60 : v }
        set { defaults.set(newValue, forKey: "pace") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        buildStatusItem()
        buildWindows()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        for (name, sel) in [
            (NSWorkspace.screensDidSleepNotification, #selector(sysSleep)),
            (NSWorkspace.screensDidWakeNotification, #selector(sysWake)),
            (NSWorkspace.sessionDidResignActiveNotification, #selector(sysSleep)),
            (NSWorkspace.sessionDidBecomeActiveNotification, #selector(sysWake)),
            (NSWorkspace.willSleepNotification, #selector(sysSleep)),
            (NSWorkspace.didWakeNotification, #selector(sysWake)),
        ] { ws.addObserver(self, selector: sel, name: name, object: nil) }
        for (name, sel) in [("com.apple.screenIsLocked", #selector(screenLocked)), ("com.apple.screenIsUnlocked", #selector(screenUnlocked))] {
            DistributedNotificationCenter.default().addObserver(self, selector: sel, name: .init(name), object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(tellLockScreen), name: LockTalk.ask, object: nil, suspensionBehavior: .deliverImmediately)
        // how long since the last keyboard/mouse input: Claude dozes off when you're away
        presenceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let any = CGEventType(rawValue: ~0) else { return }
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
            self?.engine?.world.idleSeconds = idle
            guard let self else { return }
            let t0 = CACurrentMediaTime()
            if self.views.contains(where: { !$0.isPaused }) { self.paceFrames(idle: idle) }
            self.views.forEach { $0.rest() }
            self.engine?.same.rest(now: CACurrentMediaTime())
            let t1 = CACurrentMediaTime()
            // stay in front of any other wallpaper app's window (checked every few seconds; cheap)
            self.onTopTick += 1
            if self.onTopTick % 3 == 0, !self.systemPaused { self.keepOnTop() }
            let t2 = CACurrentMediaTime()
            if JourneyView.logging, t2 - t0 > 0.004 {
                FileHandle.standardError.write(String(format: "slow tick: pace %.1f ms, on top %.1f ms\n", (t1 - t0) * 1000, (t2 - t1) * 1000).data(using: .utf8)!)
            }
        }
        ws.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // on a journey of your own: the seasons follow the new time zone
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            if let self, let e = self.engine { self.applySettings(e) }
        }
        power.onChange = { [weak self] low in
            guard let self, self.batteryPaused != low else { return }
            self.batteryPaused = low
            self.applyPause()
            if low { self.engine?.ambience?.pause() } else if !self.systemPaused { self.engine?.ambience?.resume() }
        }
        power.start()
        if lockScreen { registerLockHotKey() }
        enableLoginByDefault()
        // keep the lock screen ours across restarts / macOS resets (checked once, a little after login)
        if lockScreen {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8) { LockScreen.reapplyIfNeeded() }
        }
    }

    // MARK: windows

    private func applyPace(_ e: Engine) {
        let stay = knobs["STAY"].flatMap(Double.init) ?? pace
        let travel = knobs["TRAVEL"].flatMap(Double.init) ?? LockTalk.travel(pace: pace)
        if stay != e.journey.stay || travel != e.journey.travel {
            e.journey.stay = stay; e.journey.travel = travel
            if e.journey.scheduled { e.rebuildItinerary() }
        }
    }

    private func buildWindows() {
        if JourneyView.logging { FileHandle.standardError.write("buildWindows at \(CACurrentMediaTime())\n".data(using: .utf8)!) }
        windows.forEach { NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: $0); $0.orderOut(nil) }
        windows.removeAll(); views.removeAll()
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        if engine == nil || engine!.quality != quality {
            if defaults.integer(forKey: "placeOrder") < 2 {
                // 3.4.0 took the Train (place 3) out: places after it moved down one
                let old = defaults.integer(forKey: "place")
                if old >= 4 { defaults.set(old - 1, forKey: "place") }
                defaults.set(2, forKey: "placeOrder")
            }
            let keep = engine?.journey.index ?? defaults.integer(forKey: "place")
            do { engine = try Engine(device: dev, quality: quality, frugal: true) } catch { NSLog("Journey: \(error)"); return }
            engine?.journey.begin(at: keep)
            engine?.journey.arriveHandlers.append { [weak self] i in
                self?.defaults.set(i, forKey: "place")
            }
            if let e = engine {
                applyPace(e)
                applySettings(e)
                e.world.onSighting = { [weak self] key in self?.sightings.record(key) }
                // the last New Year whose fireworks were seen here (a test on a pretend day leaves no trace)
                if e.world.partySeen == nil { e.world.partySeen = knobs.has("DATE") ? 0 : defaults.integer(forKey: "newYearSeen") }
                e.world.onParty = { [weak self] year in if !knobs.has("DATE") { self?.defaults.set(year, forKey: "newYearSeen") } }
                let watch = DeskWatch(desk: e.world.desk)
                watch.ledge = { [weak e] in e?.world.perch.window ?? e?.shared.settle.watched }
                watch.on = desktopPlay
                e.beforeStep = { [weak watch] dt in watch?.frame(dt: dt) }
                deskWatch = watch
                e.followItinerary()
                // testing: JOURNEY_LEAVE=<seconds> sets off for the next place after that long
                if let t = knobs.double("LEAVE") { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.travelNow() } }
                // testing: JOURNEY_START=<place> stays at one place
                if let i = knobs["START"].flatMap(Int.init) {
                    e.journey.scheduled = false; e.journey.stay = knobs["STAY"].flatMap(Double.init) ?? 1e9; if let t = knobs.double("TRAVEL") { e.journey.travel = t }; e.journey.force(index: i, travel: nil)
                }
            }
        }
        guard let engine else { return }
        deskWatch?.screen = NSScreen.screens.first?.frame ?? .zero
        applyPace(engine)
        applySettings(engine)
        let shown = mainOnly ? Array(NSScreen.screens.prefix(1)) : NSScreen.screens
        for screen in shown {
            let win = WallpaperWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.setFrame(screen.frame, display: false)
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            win.ignoresMouseEvents = true
            win.isOpaque = true
            win.hasShadow = false
            win.backgroundColor = NSColor(srgbRed: 0.08, green: 0.06, blue: 0.1, alpha: 1)
            win.isReleasedWhenClosed = false
            guard let v = makeView(for: screen) else { continue }
            v.autoresizingMask = [.width, .height]
            win.contentView = v
            win.orderFrontRegardless()
            v.updateDrawableSize()
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                name: NSWindow.didChangeOcclusionStateNotification, object: win)
            windows.append(win)
            views.append(v)
        }
        applyPause()
        refreshPaused()
        keepOnTop()
        coverLevel = []; slowChecks = []; tooHeavy = [:]; paceWhy = [:]
        paceFrames(idle: engine.world.idleSeconds, force: true)
    }

    /// Other live-wallpaper apps (Wallspace and the like) park a full-screen window at desktop level too, and
    /// whichever app starts last after a restart ends up in front. This keeps ours the front-most wallpaper:
    /// it matches the level of any such window (never reaching the desktop icons) and re-orders to the front.
    /// Only windows that cover most of a screen count, so desktop widgets and icons are left alone.
    private var onTopBusy = false
    private func keepOnTop() {
        guard !windows.isEmpty, !onTopBusy else { return }
        onTopBusy = true
        let minArea = (NSScreen.screens.map { $0.frame.width * $0.frame.height }.min() ?? 0) * 0.5
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        // listing every window takes a few milliseconds: do it off the main thread so no frame waits on it
        coverageQueue.async { [weak self] in
            let found = Self.desktopRivals(minArea: minArea, bundleID: bundleID)
            DispatchQueue.main.async {
                guard let self else { return }
                self.onTopBusy = false
                guard let (level, covered) = found, !self.windows.isEmpty else { return }
                var raise = covered
                for w in self.windows where w.level.rawValue != level { w.level = NSWindow.Level(rawValue: level); raise = true }
                if raise { self.windows.forEach { $0.orderFrontRegardless() } }
            }
        }
    }
    /// The level our windows should sit at (the highest of any rival wallpaper window), and whether a rival
    /// at that level is in front of ours.
    private nonisolated static func desktopRivals(minArea: CGFloat, bundleID: String) -> (Int, Bool)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let base = Int(CGWindowLevelForKey(.desktopWindow)), cap = Int(CGWindowLevelForKey(.desktopIconWindow)) - 1
        let me = Int(getpid())
        // a second copy of this app (another install, or a test copy) is not a rival: never fight it
        let twins = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map { Int($0.processIdentifier) })
        var level = base
        var rivals: [(index: Int, layer: Int)] = []
        var ourLast = -1
        for (i, w) in list.enumerated() {
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= base, layer <= cap else { continue }
            if (w[kCGWindowOwnerPID as String] as? Int) == me { ourLast = i; continue }
            if let pid = w[kCGWindowOwnerPID as String] as? Int, twins.contains(pid) { continue }
            guard let b = w[kCGWindowBounds as String] as? [String: Any],
                  let bw = b["Width"] as? CGFloat, let bh = b["Height"] as? CGFloat, bw * bh >= minArea,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            rivals.append((i, layer))
            level = max(level, layer)
        }
        // the list runs front to back: a rival at our level listed before one of ours is covering it
        return (level, rivals.contains(where: { $0.layer == level && $0.index < ourLast }))
    }

    /// One screen's view of the shared journey (desktop windows and the lock-screen overlay both use this).
    private func makeView(for screen: NSScreen) -> JourneyView? {
        guard let engine else { return nil }
        let v = JourneyView(frame: NSRect(origin: .zero, size: screen.frame.size), engine: engine, fps: rate(for: screen))
        v.top = max(screen.maximumFramesPerSecond, 1)
        // other screens look further around the same world (one Claude, a wider view), each as sharp as the GPU can
        // manage for both together (see governResolution)
        let mine = screen.frame, first = NSScreen.screens.first?.frame ?? mine
        func alike(_ f: CGRect) -> Bool {
            let a = first.width / max(first.height, 1), b = f.width / max(f.height, 1)
            return min(a / b, b / a) > 0.8          // (what is cut off is hardly missed)
        }
        v.shape = Double(first.width / max(first.height, 1))
        v.twin = !extendScreens && !mainOnly && NSScreen.screens.count > 1 && alike(mine) && NSScreen.screens.dropFirst().contains { alike($0.frame) }
        if let main = NSScreen.screens.first, screen != main {
            v.primary = false
            if extendScreens {
                v.screens = V2(Float((screen.frame.midX - main.frame.midX) / main.frame.width),
                               Float((screen.frame.midY - main.frame.midY) / main.frame.height))
            }
        }
        if NSScreen.screens.count > 1, !mainOnly { v.amongOthers() }
        return v
    }

    @objc private func screensChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rebuild), object: nil)
        perform(#selector(rebuild), with: nil, afterDelay: 0.6)
    }
    @objc private func rebuild() { buildWindows() }
    @objc private func spaceChanged() { keepOnTop() }

    // MARK: frame rate

    /// Each screen's frame rate follows how much of it you can see, re-checked every second:
    /// - at least about a third of the desktop showing: the rate chosen for that screen in the menu (60 fps by default; up to
    ///   120 on a ProMotion screen, never above what the screen can show and always an even part of its refreshes)
    /// - mostly covered by windows: 30 fps; only a sliver showing: 20 fps (fully covered: paused)
    /// - on battery: 30 fps (20 after ten idle minutes); the Mac running hot: 30 fps, or 15 when critical
    /// - plugged in, nobody at the Mac for half an hour: 30 fps. Watching the wallpaper isn't input, so
    ///   shorter idle times keep the full rate.
    /// Uncovering the desktop brings the full rate back at the next check; slowing down waits for two checks in
    /// a row, so a window passing over doesn't make it stutter. Above 60 fps, a screen drops back to 60 while
    /// the place it shows can't be drawn in time (the Meadow at Best quality, say); any screen halves its rate for a while when
    /// another app keeps the GPU so busy that frames come late even at a smaller size.
    private static let fullRateTest = knobs["FULL_RATE"] != nil
    private var coverLevel: [Int] = []
    private var slowChecks: [Int] = []
    /// screen → places (and trips) that couldn't hold its fast rate, and when to try again (perhaps only another app was busy)
    private var tooHeavy: [Int: [Int: (until: Double, cost: Double)]] = [:]
    private var paceWhy: [Int: String] = [:]
    /// for how many checks there has been room for more than 60 fps on two screens
    private var roomy = 0, roomAt = -1
    private let coverageQueue = DispatchQueue(label: "clawper.coverage", qos: .utility)
    private var coverageBusy = false
    private func paceFrames(idle: Double, force: Bool = false) {
        guard !views.isEmpty, !coverageBusy || force else { return }
        coverageBusy = true
        let frames = windows.map(\.frame), mainH = NSScreen.screens.first?.frame.height ?? 0, count = windows.count
        coverageQueue.async { [weak self] in
            let seen = DesktopCoverage.windows()
            let shown = DesktopCoverage.visibleFractions(frames: frames, mainHeight: mainH, behind: seen)
            DispatchQueue.main.async {
                guard let self else { return }
                self.coverageBusy = false
                if let seen { self.deskWatch?.stand(seen) }
                guard self.windows.count == count else { return }     // screens changed meanwhile
                self.applyPace(shown: shown, idle: idle, force: force)
            }
        }
    }
    private func applyPace(shown: [Double], idle: Double, force: Bool) {
        guard !views.isEmpty else { return }
        engine?.world.inView = knobs.has("UNCOVERED") ? 1 : shown.max() ?? 1
        let now = CACurrentMediaTime()
        var cap = 120, why = ""
        func limit(_ v: Int, _ r: String) { if v < cap { cap = v; why = r } }
        let onBattery = PowerWatch.state()?.onBattery == true
        if onBattery { limit(30, "battery"); if idle > 600 && !Self.fullRateTest { limit(20, "battery, idle") } }
        else if idle > 1800 && !Self.fullRateTest { limit(30, "idle half an hour") }
        switch ProcessInfo.processInfo.thermalState {
        case .critical: limit(15, "running very hot")
        case .serious: limit(30, "running hot")
        default: break
        }
        PictureSize.most = cap <= 30 && !why.hasPrefix("idle") ? min(1, PictureSize.thrifty / quality.sceneScale) : 1
        if let e = engine { limit(e.maxFPS, "place") }
        // the place on screen, or both ends of a trip (a trip is heavier: two places drawn at once)
        let here = engine?.journey.index ?? -1
        let trip = engine.flatMap { $0.journey.travelP == nil ? nil : 1000 + here * 16 + $0.journey.next }
        let placeKey = trip ?? here
        for (i, v) in views.enumerated() {
            let screen = windows[i].screen, top = max(screen?.maximumFramesPerSecond ?? 60, 1)
            var want = rate(for: screen), whyV = "chosen for this screen"
            func lim(_ x: Int, _ r: String) { if x < want { want = x; whyV = r } }
            lim(cap, why)
            let f = i < shown.count ? shown[i] : 1
            // three levels with a gap between stepping down and back up, so a window near a threshold
            // doesn't flip the rate back and forth
            while coverLevel.count <= i { coverLevel.append(0); slowChecks.append(0) }
            var level = coverLevel[i]
            let target: Int
            switch level {
            case 0: target = f < 0.08 ? 2 : (f < 0.25 ? 1 : 0)
            case 1: target = f < 0.08 ? 2 : (f > 0.35 ? 0 : 1)
            default: target = f > 0.35 ? 0 : (f > 0.14 ? 1 : 2)
            }
            if target < level || force { level = target; slowChecks[i] = 0 }        // speeding up: at once
            else if target > level { slowChecks[i] += 1; if slowChecks[i] >= 2 { level = target; slowChecks[i] = 0 } }
            else { slowChecks[i] = 0 }
            coverLevel[i] = level
            if Self.fullRateTest { level = 0 }          // testing: measure pacing at the full rate
            // the mascot is out at a window, or the pointer is playing with the scene: someone is watching that bit of desktop
            if let e = engine, e.world.perch.busy || e.shared.settle.busy || e.world.desk.calm < 2, windows[i].screen == NSScreen.screens.first { level = 0 }
            if level == 2 { lim(20, "a sliver of desktop showing") } else if level == 1 { lim(30, "mostly covered") }
            // above 60: only while this place is drawn in time for it at (nearly) full resolution
            if want > 60 {
                // remembered for a while, so it doesn't try (and stumble) again at every visit
                func heavy(_ k: Int) -> Bool { tooHeavy[i]?[k].map { now < $0.until && v.gpuCost > $0.cost * (v.sharing ? 0.4 : 0.7) } ?? false }
                let nextPlace = engine.map { $0.journey.next } ?? -1
                if heavy(placeKey) || (trip != nil && (heavy(here) || heavy(nextPlace))) {
                    lim(60, "place too heavy for \(want)")
                } else if v.preferredFramesPerSecond > 60 && v.dynScale <= 0.81 && (v.stuck || (!v.sharing && v.gpuLoad > 0.85)) {
                    tooHeavy[i, default: [:]][placeKey] = (now + 1200, v.gpuCost); lim(60, "place too heavy for \(want)")
                }
            }
            // two moving screens: above 60 only when there is plenty of room, and while someone visits the main screen's windows
            // (then each screen needs a picture of its own) the other one eases off
            if let e = engine, views.reduce(0, { $0 + ($1.isPaused ? 0 : 1) }) > 1 {
                if i == 0, roomAt != placeKey { roomAt = placeKey; roomy = 0 }
                if i == 0, roomy < 5 { roomy = v.dynScale >= 1 && v.gpuAverage > 0 && v.gpuLoad < (v.sharing ? 0.2 : 0.35) ? roomy + 1 : 0 }
                if want > 60, roomy < 5 { lim(60, "two screens share the GPU") }
                if v.twin, e.apart, !v.primary, e.same.size.scale < 1 { lim(30, "a visitor on the main screen") }
            }
            if v.restUntil > now { lim(max(30, want / 2), "another app needs the GPU") }
            if let f = knobs["HOLD_FPS"]?.split(separator: ",").compactMap({ Int($0) }), i < f.count { want = f[i]; whyV = "held for a test" }
            want = ScreenPace.even(want, top: top)
            if JourneyView.logging, v.preferredFramesPerSecond != want || paceWhy[i] != whyV {
                FileHandle.standardError.write("screen \(i): \(want) fps (\(whyV); desktop \(Int(f * 100))% visible, GPU \(String(format: "%.1f", v.gpuAverage * 1000)) ms)\n".data(using: .utf8)!)
            }
            paceWhy[i] = whyV
            if v.preferredFramesPerSecond != want { v.preferredFramesPerSecond = want }
        }
    }

    // MARK: pause

    /// The desktop is out of sight until a moment after the screens are back, or unlocked.
    private var locked = false, darkUntil = 0.0
    @objc private func screenLocked() { locked = true; outOfSight() }
    /// The lock screen asks how the app is set (LockTalk.swift).
    @objc private func tellLockScreen() {
        var t = LockTalk()
        t.pace = pace; t.climate = climateSetting; t.followClock = followClock
        if let j = engine?.journey, let until = j.chosenUntil { t.place = j.target ?? j.index; t.until = until }
        DistributedNotificationCenter.default().postNotificationName(LockTalk.tell, object: t.text, userInfo: nil, deliverImmediately: true)
    }
    @objc private func screenUnlocked() { locked = false; inSight() }
    private func outOfSight() { darkUntil = .infinity; engine?.world.dark = true }
    private func inSight() {
        darkUntil = CACurrentMediaTime() + 1.5; engine?.world.dark = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, !self.locked, CACurrentMediaTime() > self.darkUntil else { return }
            self.engine?.world.dark = false
        }
    }
    @objc private func sysSleep() { outOfSight(); systemPaused = true; applyPause(); engine?.ambience?.pause() }
    @objc private func sysWake() {
        inSight(); systemPaused = false; applyPause(); refreshPaused()
        engine?.world.cameBack()
        if !batteryPaused { engine?.ambience?.resume() }
        keepOnTop()
    }

    private func applySettings(_ e: Engine) {
        if knobs["CLIMATE"] == nil {
            let g = Climate.guess(zone: TimeZone.current.identifier)
            e.world.climate = Climate(rawValue: climateSetting) ?? g.0
            e.world.south = g.south
        }
        e.captionsOn = captions
        deskWatch?.on = desktopPlay
        e.world.perch.allowed = visits
        e.world.followClock = followClock
        if sound {
            if e.ambience == nil { e.ambience = Ambience() }
            e.ambience?.volume = soundVolume
            if batteryPaused || systemPaused { e.ambience?.pause() }
            e.ambience?.setEnabled(true)
        } else {
            e.ambience?.setEnabled(false)
            e.ambience = nil
        }
    }
    @objc private func occlusionChanged(_ n: Notification) { applyPause() }

    /// Paused screens lose their picture over display sleep and never draw one when newly built (lid
    /// closed or opened): draw the paused moment again now and as the displays settle, so it isn't black.
    private func refreshPaused() {
        for d in [0.0, 1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                guard let self, !self.systemPaused else { return }
                for v in self.views { v.refreshStill() }
            }
        }
    }

    private func applyPause() {
        var anyRunning = false
        for (i, (w, v)) in zip(windows, views).enumerated() {
            // (testing: behind windows, too; or one screen as if windows covered it)
            let visible = (w.occlusionState.contains(.visible) || knobs.has("UNCOVERED")) && knobs.int("COVERED") != i
            let paused = userPaused || systemPaused || !visible
            if JourneyView.logging { FileHandle.standardError.write("applyPause: user=\(userPaused) system=\(systemPaused) visible=\(visible) occlusion=\(w.occlusionState.rawValue) battery=\(batteryPaused) frame=\(w.frame) screen=\(w.screen?.frame ?? .zero)\n".data(using: .utf8)!) }
            // low battery: the view draws a few more frames of the current scene, then holds it as a still
            v.holdStill = batteryPaused && !paused
            v.shouldPause = paused
            if v.isPaused != paused && !v.holdStill && !v.refreshing { v.isPaused = paused }
            if v.holdStill && v.isPaused { v.isPaused = false }   // (it pauses itself once the still is up)
            anyRunning = anyRunning || !(paused || batteryPaused)
        }
        if !anyRunning { engine?.resume() }
        pauseItem?.title = userPaused ? "Resume Animation" : "Pause Animation"
        batteryItem?.isHidden = !batteryPaused
    }

    // MARK: menu

    private var pauseItem: NSMenuItem?
    private var batteryItem: NSMenuItem?
    private var nowItem: NSMenuItem?
    private var qualityItems: [NSMenuItem] = []
    private let rateMenu = NSMenu()
    private var paceItems: [NSMenuItem] = []
    private var loginItem: NSMenuItem?
    private var lockItem: NSMenuItem?
    private var lockNowItem: NSMenuItem?
    private var placesMenu = NSMenu()
    private var captionItem, soundItem, desktopItem, visitsItem, overItem, tourItem: NSMenuItem?
    private var lightItems: [NSMenuItem] = []
    private var screenItems: [NSMenuItem] = []
    private var climateItems: [NSMenuItem] = []
    private var todayItem: NSMenuItem?
    private var sightingsMenu = NSMenu()

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Clawper")
        let menu = NSMenu()
        menu.delegate = self
        let title = NSMenuItem(title: "Clawper", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let now = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        now.isEnabled = false
        menu.addItem(now); nowItem = now
        let today = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        today.isEnabled = false
        menu.addItem(today); todayItem = today
        let sg = NSMenuItem(title: "Sightings", action: nil, keyEquivalent: ""); sg.submenu = sightingsMenu; menu.addItem(sg)
        let go = NSMenuItem(title: "Travel to the Next Place", action: #selector(travelNow), keyEquivalent: "n")
        go.target = self; menu.addItem(go)
        let gt = NSMenuItem(title: "Take the Grand Tour", action: #selector(toggleTour), keyEquivalent: "")
        gt.target = self; gt.toolTip = "Travels through every place, about a minute at each. After that the day carries on as usual."
        menu.addItem(gt); tourItem = gt
        let ov = NSMenuItem(title: "Come Over to My Window", action: #selector(comeOver), keyEquivalent: "")
        ov.target = self; menu.addItem(ov); overItem = ov
        let pl = NSMenuItem(title: "Go To", action: nil, keyEquivalent: ""); pl.submenu = placesMenu; menu.addItem(pl)
        menu.addItem(.separator())

        let lMenu = NSMenu()
        for (label, on) in [("Follow My Clock", true), ("Always Evening", false)] {
            let it = NSMenuItem(title: label, action: #selector(setLighting(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = on
            lMenu.addItem(it); lightItems.append(it)
        }
        let li0 = NSMenuItem(title: "Lighting", action: nil, keyEquivalent: ""); li0.submenu = lMenu; menu.addItem(li0)
        let cMenu = NSMenu()
        let guess = Climate.guess(zone: TimeZone.current.identifier).0
        for key in ["auto"] + Climate.allCases.map(\.rawValue) {
            let label = key == "auto" ? "Automatic (\(guess.label))" : Climate(rawValue: key)!.label
            let it = NSMenuItem(title: label, action: #selector(setClimate(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = key
            cMenu.addItem(it); climateItems.append(it)
        }
        let cl0 = NSMenuItem(title: "Seasons", action: nil, keyEquivalent: ""); cl0.submenu = cMenu; menu.addItem(cl0)
        let ci = NSMenuItem(title: "Show Place Names", action: #selector(toggleCaptions), keyEquivalent: "")
        ci.target = self; menu.addItem(ci); captionItem = ci
        let di = NSMenuItem(title: "React to Pointer and Windows", action: #selector(toggleDesktopPlay), keyEquivalent: "")
        di.target = self; di.toolTip = "Grass, water and mist move with your pointer and the windows you drag. Only their positions are used."
        menu.addItem(di); desktopItem = di
        let vi0 = NSMenuItem(title: "Visit My Windows", action: #selector(toggleVisits), keyEquivalent: "")
        vi0.target = self; vi0.toolTip = "Every few minutes Clawper hops over to one of your windows and looks out from behind it."
        menu.addItem(vi0); visitsItem = vi0
        let si = NSMenuItem(title: "Ambient Sound", action: #selector(toggleSound), keyEquivalent: "")
        si.target = self; menu.addItem(si); soundItem = si
        // volume slider, shown right under the sound switch
        let vView = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
        let vLabel = NSTextField(labelWithString: "Volume")
        vLabel.font = NSFont.menuFont(ofSize: 0); vLabel.textColor = .secondaryLabelColor
        vLabel.frame = NSRect(x: 22, y: 6, width: 56, height: 16)
        let slider = NSSlider(value: Double(soundVolume), minValue: 0, maxValue: 1, target: self, action: #selector(volumeChanged(_:)))
        slider.frame = NSRect(x: 78, y: 4, width: 146, height: 20)
        slider.isContinuous = true; slider.controlSize = .small
        vView.addSubview(vLabel); vView.addSubview(slider)
        let vi = NSMenuItem(); vi.view = vView; menu.addItem(vi)
        volumeSlider = slider
        let sMenu = NSMenu()
        for (label, mode) in [("Extend the View", "extend"), ("Same View", "same"), ("Off (Main Screen Only)", "off")] {
            let it = NSMenuItem(title: label, action: #selector(setScreens(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = mode
            sMenu.addItem(it); screenItems.append(it)
        }
        let so = NSMenuItem(title: "Other Screens", action: nil, keyEquivalent: ""); so.submenu = sMenu; menu.addItem(so)
        menu.addItem(.separator())

        let pMenu = NSMenu()
        for (label, secs) in [("Slow (an hour in each place)", 3600.0), ("Normal (15 minutes)", 900.0), ("Quick (3 minutes)", 180.0), ("Demo (40 seconds)", 40.0)] {
            let it = NSMenuItem(title: label, action: #selector(setPace(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = secs
            pMenu.addItem(it); paceItems.append(it)
        }
        let pi0 = NSMenuItem(title: "Journey Pace", action: nil, keyEquivalent: ""); pi0.submenu = pMenu; menu.addItem(pi0)

        let bi = NSMenuItem(title: "Paused to save battery · resumes when plugged in", action: nil, keyEquivalent: "")
        bi.isEnabled = false; bi.isHidden = !batteryPaused; menu.addItem(bi); batteryItem = bi
        let pi = NSMenuItem(title: "Pause Animation", action: #selector(togglePause), keyEquivalent: "p")
        pi.target = self; menu.addItem(pi); pauseItem = pi

        let qMenu = NSMenu()
        for (label, q) in [("Battery saver", Quality.low), ("Balanced", .med), ("Best (each screen's full resolution)", .high)] {
            let it = NSMenuItem(title: label, action: #selector(setQuality(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = q.rawValue
            qMenu.addItem(it); qualityItems.append(it)
        }
        let qi = NSMenuItem(title: "Quality", action: nil, keyEquivalent: ""); qi.submenu = qMenu; menu.addItem(qi)

        let fi = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: ""); fi.submenu = rateMenu; menu.addItem(fi)

        let lk = NSMenuItem(title: "Use on Lock Screen", action: #selector(toggleLockScreen), keyEquivalent: "")
        lk.target = self; lk.toolTip = "Shows the live journey when your Mac locks or sits idle (the screen-saver slot)."
        menu.addItem(lk); lockItem = lk
        let ln = NSMenuItem(title: "Lock with Clawper", action: #selector(lockNow), keyEquivalent: "j")
        ln.keyEquivalentModifierMask = [.control, .command]
        ln.target = self; ln.toolTip = "Locks the Mac by starting the screen saver, so the live journey plays while it's locked. Works from anywhere with ⌃⌘J."
        menu.addItem(ln); lockNowItem = ln

        let li = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        li.target = self; menu.addItem(li); loginItem = li

        menu.addItem(.separator())
        let ab = NSMenuItem(title: "About Clawper", action: #selector(showAbout), keyEquivalent: "")
        ab.target = self; menu.addItem(ab)
        let up = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        up.target = self; menu.addItem(up)
        menu.addItem(NSMenuItem(title: "Quit Clawper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshChecks()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshChecks() }

    private func refreshChecks() {
        climateItems.first?.title = "Automatic (\(Climate.guess(zone: TimeZone.current.identifier).0.label))"
        if let e = engine {
            let j = e.journey, stop = j.tourStop
            nowItem?.title = (j.touring ? "Grand Tour, \(stop.at) of \(stop.of) · " : "") + (j.travelP != nil ? "Travelling to \(e.nextName)…" : "Now: \(e.currentName)")
            tourItem?.title = j.touring ? "End the Grand Tour" : "Take the Grand Tour"
            placesMenu.removeAllItems()
            for (i, s) in e.stops.enumerated() where !e.journey.closed.contains(i) {
                let it = NSMenuItem(title: s.name, action: #selector(goTo(_:)), keyEquivalent: "")
                it.target = self; it.tag = i
                it.state = i == e.journey.index ? .on : .off
                placesMenu.addItem(it)
            }
        }
        if let e = engine {
            let w = e.world
            var line = "\(w.season.name == "Off" ? "Seasons off" : w.season.name)"
            if let ny = w.newYear, ny < 0, !e.journey.closed.contains(Place.aurora) {
                line += " · something special at midnight in \(e.stops[Place.aurora].name)"
            } else if w.owesParty, !e.journey.closed.contains(Place.aurora) {
                line += " · the New Year's fireworks are still to come in \(e.stops[Place.aurora].name)"
            } else if let f = w.featured {
                let place = Moments.info(f.key).map { e.stops[$0.place].name } ?? ""
                if w.wallClock < f.start + Double(f.times - 1) * f.gap + f.lasts {
                    line += " · something special around \(clockString(f.start)) in \(place)"
                } else if sightings.entries[f.key].map({ Calendar.current.isDateInToday($0.last) }) == true {
                    line += " · you saw today's special moment"
                }
            }
            todayItem?.title = line
            sightingsMenu.removeAllItems()
            let seen = sightings.entries
            let all = Moments.all.filter { !e.journey.closed.contains($0.place) } + (desktopPlay ? Moments.desk : [])
            let found = all.filter { seen[$0.key] != nil }.count
            let head = NSMenuItem(title: "\(found) of \(all.count) found", action: nil, keyEquivalent: "")
            head.isEnabled = false
            sightingsMenu.addItem(head)
            sightingsMenu.addItem(.separator())
            for m in all.sorted(by: { ($0.rarity, $0.place) < ($1.rarity, $1.place) }) {
                let title: String
                if let s = seen[m.key] {
                    let when = Calendar.current.isDateInToday(s.last) ? "today" : DateFormatter.localizedString(from: s.last, dateStyle: .short, timeStyle: .none)
                    title = "\(m.name) — \(m.rarity.label), seen \(s.count == 1 ? "once" : "\(s.count) times"), last \(when)"
                } else {
                    title = "???  — \(m.rarity.label), \(e.stops.indices.contains(m.place) ? e.stops[m.place].name : "Your Desktop")"
                }
                let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                it.isEnabled = seen[m.key] != nil
                sightingsMenu.addItem(it)
            }
        }
        climateItems.forEach { $0.state = ($0.representedObject as? String) == climateSetting ? .on : .off }
        captionItem?.state = captions ? .on : .off
        desktopItem?.state = desktopPlay ? .on : .off
        visitsItem?.state = visits ? .on : .off
        visitsItem?.isHidden = !desktopPlay
        overItem?.isHidden = !desktopPlay
        let can = engine?.world.perch.canVisit == true
        overItem?.isEnabled = can; overItem?.action = can ? #selector(comeOver) : nil
        overItem?.toolTip = can ? nil : "Needs a window with some open desktop above it or beside it."
        soundItem?.state = sound ? .on : .off
        volumeSlider?.isEnabled = sound
        volumeSlider?.doubleValue = Double(soundVolume)
        lightItems.forEach { $0.state = ($0.representedObject as? Bool) == followClock ? .on : .off }
        let screenMode = mainOnly ? "off" : (extendScreens ? "extend" : "same")
        screenItems.forEach { $0.state = ($0.representedObject as? String) == screenMode ? .on : .off }
        qualityItems.forEach { $0.state = ($0.representedObject as? String) == quality.rawValue ? .on : .off }
        fillRates()
        paceItems.forEach { $0.state = ($0.representedObject as? Double) == pace ? .on : .off }
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        lockItem?.state = lockScreen ? .on : .off
        lockItem?.isHidden = !LockScreen.available
        lockNowItem?.isHidden = !(LockScreen.available && lockScreen)
    }

    private func clockString(_ secs: Double) -> String {
        let d = Calendar.current.startOfDay(for: Date()).addingTimeInterval(secs)
        return DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short)
    }
    @objc private func setClimate(_ s: NSMenuItem) {
        climateSetting = s.representedObject as! String
        if let e = engine { applySettings(e) }; refreshChecks()
    }
    @objc private func comeOver() { engine?.world.perch.visit() }
    @objc private func travelNow() { engine?.journey.travelNow() }
    @objc private func toggleTour() {
        guard let j = engine?.journey else { return }
        if j.touring { j.endTour() } else { j.startTour() }
    }
    @objc private func goTo(_ s: NSMenuItem) { engine?.journey.go(to: s.tag) }
    @objc private func setLighting(_ s: NSMenuItem) {
        followClock = s.representedObject as! Bool
        if let e = engine { applySettings(e) }; refreshChecks()
    }
    @objc private func toggleCaptions() { captions.toggle(); if let e = engine { applySettings(e) }; refreshChecks() }
    @objc private func toggleDesktopPlay() { desktopPlay.toggle(); if let e = engine { applySettings(e) }; refreshChecks() }
    @objc private func toggleVisits() { visits.toggle(); if let e = engine { applySettings(e) }; refreshChecks() }
    @objc private func volumeChanged(_ s: NSSlider) {
        soundVolume = Float(s.doubleValue)
        engine?.ambience?.volume = soundVolume
    }
    @objc private func toggleSound() { sound.toggle(); if let e = engine { applySettings(e) }; refreshChecks() }
    @objc private func setScreens(_ s: NSMenuItem) {
        let mode = s.representedObject as! String
        mainOnly = mode == "off"
        if !mainOnly { extendScreens = mode == "extend" }
        refreshChecks(); buildWindows()
    }
    @objc private func togglePause() { userPaused.toggle(); applyPause() }
    @objc private func setPace(_ s: NSMenuItem) {
        pace = s.representedObject as! Double
        if let e = engine { applyPace(e) }
        refreshChecks()
    }
    @objc private func setQuality(_ s: NSMenuItem) {
        quality = Quality(rawValue: s.representedObject as! String) ?? .med
        refreshChecks(); buildWindows()
    }
    /// The Frame Rate menu: a group for each screen with the rates it can show. (Rebuilt with every look at the menu: screens come and go.)
    private func fillRates() {
        rateMenu.removeAllItems()
        for (i, screen) in NSScreen.screens.enumerated() where i == 0 || !mainOnly {
            if i > 0 { rateMenu.addItem(.separator()) }
            let top = screen.maximumFramesPerSecond, id = ScreenPace.id(of: screen), chosen = rate(for: screen)
            let head = NSMenuItem(title: "\(screen.localizedName) (\(top) Hz)", action: nil, keyEquivalent: "")
            head.isEnabled = false
            rateMenu.addItem(head)
            for r in ScreenPace.rates(top: top) {
                let it = NSMenuItem(title: r == 120 && ScreenPace.builtIn(screen) ? "120 fps (ProMotion)" : "\(r) fps", action: #selector(setFPS(_:)), keyEquivalent: "")
                it.target = self; it.representedObject = [id: r]; it.indentationLevel = 1; it.state = r == chosen ? .on : .off
                rateMenu.addItem(it)
            }
        }
        if JourneyView.logging {
            FileHandle.standardError.write(("menu: " + rateMenu.items.map { $0.isSeparatorItem ? "--" : ($0.state == .on ? "[x] " : "") + $0.title }.joined(separator: " / ") + "\n").data(using: .utf8)!)
        }
    }
    @objc private func setFPS(_ s: NSMenuItem) {
        guard let pick = (s.representedObject as? [String: Int])?.first else { return }
        fpsByScreen[pick.key] = pick.value
        tooHeavy = [:]              // asked for again: try it again
        refreshChecks(); paceFrames(idle: engine?.world.idleSeconds ?? 0, force: true)
    }
    @objc private func toggleLockScreen() {
        let turnOn = !lockScreen
        lockItem?.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failure: Error?
            do { if turnOn { try LockScreen.enable() } else { try LockScreen.disable() } } catch { failure = error }
            DispatchQueue.main.async {
                guard let self else { return }
                self.lockItem?.isEnabled = true
                if let failure {
                    let a = NSAlert()
                    a.messageText = turnOn ? "Couldn't turn on the lock screen" : "Couldn't restore the screen saver"
                    a.informativeText = "\(failure)"
                    a.runModal()
                } else {
                    self.lockScreen = turnOn
                    // the ⌃⌘J shortcut only exists while the lock screen is in use
                    if turnOn { self.registerLockHotKey() } else { self.unregisterLockHotKey() }
                }
                self.refreshChecks()
            }
        }
    }
    /// A normal lock (Ctrl+Cmd+Q) skips the screen saver and turns the screen off after a few seconds, so the
    /// journey never shows. Starting the screen saver locks the Mac too, and the journey plays until you're back.
    @objc private func lockNow() {
        let saver = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: saver, configuration: NSWorkspace.OpenConfiguration()) { _, err in
            if let err { NSLog("Lock with Clawper failed: \(err)") }
        }
    }

    // Global shortcut ⌃⌘J → lock with the journey, from anywhere. Uses a Carbon hot key, which (unlike a
    // global event monitor) needs no Accessibility/Input-Monitoring permission and can't read your typing.
    private var lockHotKey: EventHotKeyRef?
    private var hotKeyHandlerInstalled = false
    private func registerLockHotKey() {
        guard lockHotKey == nil else { return }
        if !hotKeyHandlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.lockNow() }
                return noErr
            }, 1, &spec, nil, nil)
            hotKeyHandlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x434A4E59) /* 'CJNY' */, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_J), UInt32(controlKey | cmdKey), id, GetApplicationEventTarget(), 0, &lockHotKey)
    }
    private func unregisterLockHotKey() {
        if let k = lockHotKey { UnregisterEventHotKey(k); lockHotKey = nil }
    }

    // MARK: about + updates (an accessory app has to come forward first, or these open behind other windows)

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let credits = NSAttributedString(string: "Created By Amjad", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
    @objc private func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates(nil)
    }

    /// "Open at Login" starts out on: the first run from an installed copy (/Applications or ~/Applications)
    /// registers it once. After that the user's own choice in the menu is left alone. Copies run from
    /// anywhere else (a build folder, QStore's test launch) never register themselves.
    private func enableLoginByDefault() {
        guard defaults.object(forKey: "loginDefaultApplied") == nil else { return }
        let path = Bundle.main.bundlePath
        let installed = path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
        guard installed else { return }
        if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        defaults.set(true, forKey: "loginDefaultApplied")
        refreshChecks()
    }

    @objc private func toggleLogin() {
        defaults.set(true, forKey: "loginDefaultApplied")
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Login Items"
            a.informativeText = "Add Clawper manually in System Settings → General → Login Items.\n\n\(error.localizedDescription)"
            a.runModal()
        }
        refreshChecks()
    }
}

// CLI: ClaudeJourney --snapshot <place, see Place> <travel progress or -1> <seconds> <out.png> [width height quality]
//      ClaudeJourney --sheet | --film: see Shots.swift
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--audio-test") { exit(Ambience.offlineTest(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--audio-live") { exit(Ambience.liveTest(Array(args[(i + 1)...]))) }
// testing: ClaudeJourney --lock-screen on|off|status  (same as the menu item, including the saved setting)
if let i = args.firstIndex(of: "--lock-screen"), args.count > i + 1 {
    do {
        switch args[i + 1] {
        case "on": try LockScreen.enable(); UserDefaults.standard.set(true, forKey: "lockScreen")
        case "off": try LockScreen.disable(); UserDefaults.standard.set(false, forKey: "lockScreen")
        default: break
        }
        print("lock screen applied:", LockScreen.isApplied(), "setting:", UserDefaults.standard.bool(forKey: "lockScreen"))
        exit(0)
    } catch { print("lock screen error:", error); exit(1) }
}
// --itinerary: print the day's journey (JOURNEY_DATE=YYYY-MM-DD for another day), its season and special moment
if args.contains("--itinerary") {
    guard let dev = MTLCreateSystemDefaultDevice(), let e = try? Engine(device: dev, quality: .low, frugal: true) else { exit(1) }
    if let s = knobs.double("STAY") { e.journey.stay = s }
    e.followItinerary()
    let w = e.world
    func hm(_ s: Double) -> String { String(format: "%02d:%02d", Int(s) / 3600, (Int(s) / 60) % 60) }
    print("\(w.year)-\(w.month)-\(w.dayOfMonth)  climate \(w.climate.rawValue)\(w.south ? " (south)" : "")  season \(w.season.name)",
          String(format: "lush %.2f dry %.2f snow %.2f rain %.2f mist %.2f blossom %.2f leaves %.2f lanterns %.0f",
                 w.season.lush, w.season.dry, w.season.snow, w.season.rain, w.season.mist, w.season.blossom, w.season.leaves, w.season.lanterns))
    if let f = w.featured { print("special moment: \(f.key) at \(hm(f.start)), \(f.times)× every \(Int(f.gap / 60)) min, \(Int(f.lasts)) s each") }
    var counts = [Int](repeating: 0, count: e.stops.count)
    for (i, l) in e.journey.legs.enumerated() where l.start < 86400 {
        counts[l.place] += 1
        let v = e.visit(for: l.place, leg: i)
        print("\(hm(l.start))–\(hm(l.end))  \(e.stops[l.place].name)  (\(Int((l.end - l.start) / 60)) min)\(v.wet > 0 ? String(format: "  wet %.2f", v.wet) : "")\(v.snowing ? "  snowing" : "")")
    }
    print("visits:", zip(e.stops.map(\.name), counts).map { "\($0) \($1)" }.joined(separator: ", "))
    exit(0)
}
if let i = args.firstIndex(of: "--desk") { DeskWatch.test(Array(args[(i + 1)...])) }
if let i = args.firstIndex(of: "--sheet") { exit(ShotRunner.sheet(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--steady") { exit(ShotRunner.steady(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--tour") { exit(ShotRunner.tour(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--memory") { exit(ShotRunner.memory(Array(args[(i + 1)...]))) }
if args.contains("--rules") { exit(ShotRunner.rules()) }
if let i = args.firstIndex(of: "--time") { exit(ShotRunner.time(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--cost") { exit(ShotRunner.cost(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--film") { exit(ShotRunner.film(Array(args[(i + 1)...]))) }
if let i = args.firstIndex(of: "--snapshot"), args.count > i + 4 {
    let place = Int(args[i + 1]) ?? 0
    let tp = Double(args[i + 2]) ?? -1
    let secs = Float(args[i + 3]) ?? 10
    let out = args[i + 4]
    let w = args.count > i + 5 ? Int(args[i + 5]) ?? 1920 : 1920
    let h = args.count > i + 6 ? Int(args[i + 6]) ?? 1080 : 1080
    let q = args.count > i + 7 ? Quality(rawValue: args[i + 7]) ?? .med : .med
    // optional: --to <place> (travel destination), --screens <x> (render as a screen x widths to the
    // right of the main one), --caption (show the place name, best with a few seconds)
    func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let to = opt("--to").flatMap(Int.init)
    let sx = opt("--screens").flatMap(Float.init) ?? 0
    exit(renderSnapshot(stop: place, travel: tp < 0 ? nil : tp, seconds: secs, width: w, height: h, quality: q, out: out,
                        to: to, screens: V2(sx, 0), caption: args.contains("--caption")) ? 0 : 1)
}
// A test build is a bare program without a bundle. It never becomes the wallpaper by accident (a mistyped option used to do that).
if Bundle.main.bundleIdentifier == nil && ProcessInfo.processInfo.environment["JOURNEY_LIVE"] == nil {
    print("Nothing to do. Options: --sheet, --film, --steady, --time, --cost, --snapshot, --itinerary, --desk. JOURNEY_LIVE=1 runs it as the wallpaper.")
    exit(2)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
