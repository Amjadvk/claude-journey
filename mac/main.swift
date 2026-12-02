// Claude Meadow — native Metal live wallpaper host.
// One borderless, click-through window per screen at desktop level (below Finder's icons).
// Rendering stops whenever the desktop is covered, the screen sleeps or the session locks.
import Cocoa
import Metal
import ServiceManagement

final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var views: [MeadowView] = []
    private var renderer: Renderer?
    private var statusItem: NSStatusItem!
    private var userPaused = false
    private var systemPaused = false
    private let defaults = UserDefaults.standard

    private var quality: Quality {
        get { Quality(rawValue: defaults.string(forKey: "quality") ?? "") ?? .med }
        set { defaults.set(newValue.rawValue, forKey: "quality") }
    }
    private var fps: Int {
        get { let v = defaults.integer(forKey: "fps"); return v == 0 ? 60 : v }
        set { defaults.set(newValue, forKey: "fps") }
    }
    private var reflections: Bool {
        get { defaults.object(forKey: "reflections") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "reflections") }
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
    }

    // MARK: windows

    private func buildWindows() {
        windows.forEach { NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: $0); $0.orderOut(nil) }
        windows.removeAll(); views.removeAll()
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        if renderer == nil || renderer!.quality != quality { renderer = Renderer(device: dev, quality: quality) }
        guard let renderer else { return }
        renderer.reflectionsEnabled = reflections

        for screen in NSScreen.screens {
            let win = WallpaperWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.setFrame(screen.frame, display: false)
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            win.ignoresMouseEvents = true
            win.isOpaque = true
            win.hasShadow = false
            win.backgroundColor = NSColor(srgbRed: 0.36, green: 0.52, blue: 0.59, alpha: 1)
            win.isReleasedWhenClosed = false
            let v = MeadowView(frame: NSRect(origin: .zero, size: screen.frame.size), renderer: renderer, fps: fps)
            v.autoresizingMask = [.width, .height]
            win.contentView = v
            win.orderBack(nil)
            v.updateDrawableSize()
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                name: NSWindow.didChangeOcclusionStateNotification, object: win)
            windows.append(win)
            views.append(v)
        }
        applyPause()
    }

    @objc private func screensChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rebuild), object: nil)
        perform(#selector(rebuild), with: nil, afterDelay: 0.6)
    }
    @objc private func rebuild() { buildWindows() }

    // MARK: pause

    @objc private func sysSleep() { systemPaused = true; applyPause() }
    @objc private func sysWake() { systemPaused = false; applyPause() }
    @objc private func occlusionChanged(_ n: Notification) { applyPause() }

    private func applyPause() {
        for (w, v) in zip(windows, views) {
            let visible = w.occlusionState.contains(.visible)
            let paused = userPaused || systemPaused || !visible
            if v.isPaused != paused {
                v.isPaused = paused
                if !paused { v.resetClock() }
            }
        }
        pauseItem?.title = userPaused ? "Resume Animation" : "Pause Animation"
    }

    // MARK: menu

    private var pauseItem: NSMenuItem?
    private var qualityItems: [NSMenuItem] = []
    private var fpsItems: [NSMenuItem] = []
    private var loginItem: NSMenuItem?
    private var reflItem: NSMenuItem?

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Claude Meadow")
        let menu = NSMenu()
        let title = NSMenuItem(title: "Claude Meadow", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let pi = NSMenuItem(title: "Pause Animation", action: #selector(togglePause), keyEquivalent: "p")
        pi.target = self; menu.addItem(pi); pauseItem = pi

        let qMenu = NSMenu()
        for (label, q) in [("Battery saver", Quality.low), ("Balanced", .med), ("Best (native 4K)", .high)] {
            let it = NSMenuItem(title: label, action: #selector(setQuality(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = q.rawValue
            qMenu.addItem(it); qualityItems.append(it)
        }
        let qi = NSMenuItem(title: "Quality", action: nil, keyEquivalent: ""); qi.submenu = qMenu; menu.addItem(qi)

        let fMenu = NSMenu()
        for f in [30, 60] {
            let it = NSMenuItem(title: "\(f) fps", action: #selector(setFPS(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = f
            fMenu.addItem(it); fpsItems.append(it)
        }
        let fi = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: ""); fi.submenu = fMenu; menu.addItem(fi)

        let ri = NSMenuItem(title: "Lake Reflections", action: #selector(toggleReflections), keyEquivalent: "")
        ri.target = self; menu.addItem(ri); reflItem = ri

        let li = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        li.target = self; menu.addItem(li); loginItem = li

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Claude Meadow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshChecks()
    }

    private func refreshChecks() {
        qualityItems.forEach { $0.state = ($0.representedObject as? String) == quality.rawValue ? .on : .off }
        fpsItems.forEach { $0.state = ($0.representedObject as? Int) == fps ? .on : .off }
        reflItem?.state = reflections ? .on : .off
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func togglePause() { userPaused.toggle(); applyPause() }
    @objc private func setQuality(_ s: NSMenuItem) {
        quality = Quality(rawValue: s.representedObject as! String) ?? .med
        refreshChecks(); buildWindows()
    }
    @objc private func setFPS(_ s: NSMenuItem) {
        fps = s.representedObject as! Int
        refreshChecks(); views.forEach { $0.preferredFramesPerSecond = fps }
    }
    @objc private func toggleReflections() {
        reflections.toggle(); renderer?.reflectionsEnabled = reflections; refreshChecks()
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Login Items"
            a.informativeText = "Add Claude Meadow manually in System Settings → General → Login Items.\n\n\(error.localizedDescription)"
            a.runModal()
        }
        refreshChecks()
    }
}

// CLI: ClaudeMeadow --snapshot <seconds> <out.png> [width height quality reflections(0/1)]
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
    let t = Float(args[i + 1]) ?? 14
    let out = args[i + 2]
    let w = args.count > i + 3 ? Int(args[i + 3]) ?? 1920 : 1920
    let h = args.count > i + 4 ? Int(args[i + 4]) ?? 1080 : 1080
    let q = args.count > i + 5 ? Quality(rawValue: args[i + 5]) ?? .med : .med
    let refl = args.count > i + 6 ? args[i + 6] != "0" : true
    exit(renderSnapshot(time: t, width: w, height: h, quality: q, reflections: refl, out: out) ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
