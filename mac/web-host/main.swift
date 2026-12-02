// Claude Meadow — hosts the WebGL scene as a live desktop wallpaper.
// One borderless, click-through window per screen, parked at desktop level
// (below Finder's icons). A menu-bar item offers pause / quality / quit.
import Cocoa
import WebKit
import ServiceManagement

func dlog(_ s: String) { if ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) } }

final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class LogHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil { print("[web]", m.body); fflush(stdout) }
    }
}

final class NavLogger: NSObject, WKNavigationDelegate {
    private func log(_ s: String) { if ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil { print("[nav]", s); fflush(stdout) } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { log("finished \(w.url?.absoluteString ?? "")") }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { log("fail \(e)") }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { log("provisional fail \(e)") }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { log("content process terminated; reloading"); w.reload() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let navLogger = NavLogger()
    private let logHandler = LogHandler()
    private var windows: [NSWindow] = []
    private var webViews: [WKWebView] = []
    private var statusItem: NSStatusItem!
    private var userPaused = false
    private var systemPaused = false
    private let defaults = UserDefaults.standard

    private var quality: String {
        get { defaults.string(forKey: "quality") ?? "med" }
        set { defaults.set(newValue, forKey: "quality") }
    }
    private var fps: Int {
        get { let v = defaults.integer(forKey: "fps"); return v == 0 ? 60 : v }
        set { defaults.set(newValue, forKey: "fps") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        if ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil { print("launch, screens:", NSScreen.screens.map { $0.frame }); fflush(stdout) }
        buildStatusItem()
        dlog("status item ok")
        buildWindows()
        dlog("windows ok")

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(sysSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(sysWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(sysSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(sysWake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(sysSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(sysWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    // MARK: windows

    private var pageURL: URL {
        let web = Bundle.main.resourceURL!.appendingPathComponent("web")
        let file = web.appendingPathComponent(ProcessInfo.processInfo.environment["MEADOW_PAGE"] ?? "index.html").absoluteURL
        let extra = ProcessInfo.processInfo.environment["MEADOW_QUERY"].map { "&" + $0 } ?? ""
        return URL(string: file.absoluteString + "?q=\(quality)&fps=\(fps)" + extra)!
    }

    private func buildWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        webViews.removeAll()
        let webDir = Bundle.main.resourceURL!.appendingPathComponent("web")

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

            let cfg = WKWebViewConfiguration()
            cfg.suppressesIncrementalRendering = true
            cfg.mediaTypesRequiringUserActionForPlayback = .all
            cfg.userContentController.add(logHandler, name: "log")
            let hook = """
            (function(){ const post = (k, a) => { try { window.webkit.messageHandlers.log.postMessage(k + ' ' + Array.from(a).map(String).join(' ')); } catch(e){} };
              ['log','warn','error'].forEach(k => { const o = console[k]; console[k] = function(){ post(k, arguments); o.apply(console, arguments); }; });
              window.addEventListener('error', e => post('uncaught', [e.message, e.filename, e.lineno]));
            })();
            """
            cfg.userContentController.addUserScript(WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let web = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: cfg)
            web.autoresizingMask = [.width, .height]
            web.setValue(false, forKey: "drawsBackground")
            if #available(macOS 13.3, *) { web.isInspectable = true }
            web.navigationDelegate = navLogger
            dlog("loading \(pageURL)")
            let nav = web.loadFileURL(pageURL, allowingReadAccessTo: webDir)
            dlog("nav \(String(describing: nav))")

            win.contentView = web
            win.orderBack(nil)
            windows.append(win)
            webViews.append(web)
        }
        applyPause()
        if ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil {
            Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                for w in self?.webViews ?? [] {
                    print("probe loading=\(w.isLoading) progress=\(w.estimatedProgress) url=\(w.url?.absoluteString ?? "nil") win=\(w.window?.occlusionState.contains(.visible) ?? false)"); fflush(stdout)
                    w.evaluateJavaScript("document.readyState + ' ' + typeof window.setPaused") { r, e in print("js:", r ?? "nil", e.map { "\($0)" } ?? ""); fflush(stdout) }
                }
            }
        }
    }

    @objc private func screensChanged() {
        // Debounce: screen changes arrive in bursts.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rebuild), object: nil)
        perform(#selector(rebuild), with: nil, afterDelay: 0.6)
    }
    @objc private func rebuild() { buildWindows() }

    // MARK: pause

    @objc private func sysSleep() { systemPaused = true; applyPause() }
    @objc private func sysWake() { systemPaused = false; applyPause() }

    private func applyPause() {
        let p = userPaused || systemPaused
        for w in webViews { w.evaluateJavaScript("window.setPaused && window.setPaused(\(p))", completionHandler: nil) }
        pauseItem?.title = userPaused ? "Resume Animation" : "Pause Animation"
    }

    // MARK: menu

    private var pauseItem: NSMenuItem?
    private var qualityItems: [NSMenuItem] = []
    private var fpsItems: [NSMenuItem] = []
    private var loginItem: NSMenuItem?

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Claude Meadow")
        }
        let menu = NSMenu()
        let title = NSMenuItem(title: "Claude Meadow", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let pi = NSMenuItem(title: "Pause Animation", action: #selector(togglePause), keyEquivalent: "p")
        pi.target = self
        menu.addItem(pi)
        pauseItem = pi

        let qMenu = NSMenu()
        for (label, key) in [("Battery saver", "low"), ("Balanced", "med"), ("Best", "high")] {
            let it = NSMenuItem(title: label, action: #selector(setQuality(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            qMenu.addItem(it)
            qualityItems.append(it)
        }
        let qi = NSMenuItem(title: "Quality", action: nil, keyEquivalent: "")
        qi.submenu = qMenu
        menu.addItem(qi)

        let fMenu = NSMenu()
        for f in [24, 30, 60] {
            let it = NSMenuItem(title: "\(f) fps", action: #selector(setFPS(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = f
            fMenu.addItem(it)
            fpsItems.append(it)
        }
        let fi = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: "")
        fi.submenu = fMenu
        menu.addItem(fi)

        let li = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        li.target = self
        menu.addItem(li)
        loginItem = li

        let ri = NSMenuItem(title: "Reload", action: #selector(rebuild), keyEquivalent: "r")
        ri.target = self
        menu.addItem(ri)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Claude Meadow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
        refreshChecks()
    }

    private func refreshChecks() {
        qualityItems.forEach { $0.state = ($0.representedObject as? String) == quality ? .on : .off }
        fpsItems.forEach { $0.state = ($0.representedObject as? Int) == fps ? .on : .off }
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func togglePause() { userPaused.toggle(); applyPause() }
    @objc private func setQuality(_ s: NSMenuItem) { quality = s.representedObject as! String; refreshChecks(); buildWindows() }
    @objc private func setFPS(_ s: NSMenuItem) { fps = s.representedObject as! Int; refreshChecks(); buildWindows() }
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
