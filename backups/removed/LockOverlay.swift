// Shows the live journey on the macOS lock screen after an ordinary lock (Ctrl+Cmd+Q, Apple menu > Lock Screen,
// closing the lid). A normal app window is hidden the moment the Mac locks, so while it's locked we put
// full-screen journey windows into a SkyLight space at an absolute level that macOS composites over the lock
// screen (found by testing on 2026-11-15; see lockext/NOTES.md). The windows exist only while the Mac is
// locked. They ignore the mouse, so clicks, Touch ID and typing still reach the password box. Nothing about the
// desktop picture or the company's wallpaper tool is changed; we draw on top of it, as the desktop windows do.
// Not compiled into the extension (see build-journey.sh).
import Cocoa

final class LockOverlay {
    /// SkyLight absolute level for the overlay space (see NOTES.md for the tested levels)
    static var level: Int32 = 400

    private typealias MainConn = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWins = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let cid: Int32
    private let spaceCreate: SpaceCreate, setLevel: SetLevel, showSpaces: Spaces, addWindows: AddWins
    private var space: UInt64 = 0
    private var windows: [NSWindow] = []
    /// builds the view for one screen (shares the app's engine); returns nil if it can't
    private let makeView: (NSScreen) -> NSView?
    /// called when the overlay appears / disappears, so the app can pause or resume its views
    var changed: (() -> Void)?

    private(set) var isShowing = false
    var enabled = false { didSet { if !enabled { hide() } else if LockOverlay.screenLocked { show() } } }
    /// the journey views currently on the lock screen (inside each window's container)
    var views: [NSView] { windows.compactMap { $0.contentView?.subviews.first } }
    private var clocks: [LockClock] = []

    init?(makeView: @escaping (NSScreen) -> NSView?) {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let a = dlsym(h, "SLSMainConnectionID"), let b = dlsym(h, "SLSSpaceCreate"),
              let c = dlsym(h, "SLSSpaceSetAbsoluteLevel"), let d = dlsym(h, "SLSShowSpaces"),
              let e = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        cid = unsafeBitCast(a, to: MainConn.self)()
        spaceCreate = unsafeBitCast(b, to: SpaceCreate.self)
        setLevel = unsafeBitCast(c, to: SetLevel.self)
        showSpaces = unsafeBitCast(d, to: Spaces.self)
        addWindows = unsafeBitCast(e, to: AddWins.self)
        self.makeView = makeView
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.show() }
        dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.hide() }
        // the screen saver already shows the journey (our wallpaper extension); don't draw it twice
        dnc.addObserver(forName: Notification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            self?.saverRunning = true; self?.hide()
        }
        dnc.addObserver(forName: Notification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            self?.saverRunning = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if LockOverlay.screenLocked { self?.show() } }
        }
    }

    static var screenLocked: Bool {
        let s = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (s?["CGSSessionScreenIsLocked"] as? Int ?? 0) != 0
    }

    private var saverRunning = false
    // ---- the password window: open while you're using the mouse/keyboard, closed after a few idle seconds
    private var covers: [CALayer] = []
    private var presence: Timer?
    private var holeOpen = false
    static let openFor: Double = 8

    private func checkPresence() {
        guard let any = CGEventType(rawValue: ~0) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
        setHole(open: idle < LockOverlay.openFor, animated: true)
    }
    private func setHole(open: Bool, animated: Bool) {
        guard open != holeOpen else { return }
        holeOpen = open
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? (open ? 0.35 : 1.2) : 0)
        if !animated { CATransaction.setDisableActions(true) }
        covers.forEach { $0.opacity = open ? 0 : 1 }
        CATransaction.commit()
    }

    func show() {
        guard enabled, !isShowing, !saverRunning else { return }
        if space == 0 {
            space = spaceCreate(cid, 1, nil)
            _ = setLevel(cid, space, LockOverlay.level)
            _ = showSpaces(cid, [NSNumber(value: space)] as CFArray)
        }
        for screen in NSScreen.screens {
            guard let v = makeView(screen) else { continue }
            let w = WallpaperWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            w.ignoresMouseEvents = true
            w.isOpaque = true
            w.hasShadow = false
            w.backgroundColor = NSColor(srgbRed: 0.08, green: 0.06, blue: 0.1, alpha: 1)
            w.isReleasedWhenClosed = false
            let size = screen.frame.size
            let box = NSView(frame: NSRect(origin: .zero, size: size))
            box.wantsLayer = true
            v.frame = box.bounds
            v.autoresizingMask = [.width, .height]
            box.addSubview(v)
            // the lock screen's own clock and password box sit UNDER every visible level, so on the screen that
            // shows them we leave a soft window around the avatar + password box and draw the time ourselves
            if screen == NSScreen.screens.first {
                w.isOpaque = false
                w.backgroundColor = .clear
                // the window is closed (journey everywhere) until you touch the mouse or keyboard
                let mask = CALayer(); mask.frame = box.bounds
                mask.addSublayer(LockOverlay.passwordWindowMask(size))
                let cover = CALayer(); cover.frame = box.bounds
                cover.backgroundColor = NSColor.black.cgColor
                mask.addSublayer(cover)
                box.layer?.mask = mask
                covers.append(cover)
                // its own view, added after the journey view so AppKit keeps it on top
                let clock = LockClock(size: size)
                let cv = NSView(frame: box.bounds)
                cv.wantsLayer = true
                cv.layer?.addSublayer(clock.layer)
                box.addSubview(cv)
                clocks.append(clock)
            }
            w.contentView = box
            w.orderFrontRegardless()
            _ = addWindows(cid, space, [NSNumber(value: w.windowNumber)] as CFArray, 7)
            windows.append(w)
        }
        isShowing = !windows.isEmpty
        if isShowing {
            holeOpen = true; setHole(open: false, animated: false)
            presence?.invalidate()
            presence = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkPresence() }
        }
        NSLog("LockOverlay: shown on \(windows.count) screen(s) at level \(LockOverlay.level)")
        changed?()
    }

    func hide() {
        guard isShowing || !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()
        clocks.forEach { $0.stop() }
        clocks.removeAll()
        covers.removeAll()
        presence?.invalidate(); presence = nil
        isShowing = false
        NSLog("LockOverlay: hidden")
        changed?()
    }

    /// Opaque everywhere except a soft oval around the lock screen's avatar, name and password box
    /// (measured on the 1920x1080-point lock screen with two accounts listed: x 44–56%, 78–95% down from the top).
    static func passwordWindowMask(_ size: CGSize) -> CALayer {
        let w = 640, h = Int(Double(w) * size.height / size.width)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CALayer() }
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // oval centre 13% up from the bottom; radii 8.5% of the width, 11% of the height
        let cx = Double(w) * 0.5, cy = Double(h) * 0.13, rx = Double(w) * 0.085, ry = Double(h) * 0.11
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy); ctx.scaleBy(x: 1, y: ry / rx)
        ctx.setBlendMode(.copy)
        let clear = CGColor(red: 0, green: 0, blue: 0, alpha: 0), solid = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let grad = CGGradient(colorsSpace: cs, colors: [clear, clear, solid] as CFArray, locations: [0, 0.72, 1]) else { return CALayer() }
        ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rx * 1.35, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        let m = CALayer()
        m.frame = CGRect(origin: .zero, size: size)
        m.contents = ctx.makeImage()
        return m
    }
}

/// The time and date, drawn where the lock screen shows its own clock (which the overlay covers).
final class LockClock {
    let layer = CALayer()
    private let time = CATextLayer(), date = CATextLayer()
    private var timer: Timer?

    init(size: CGSize) {
        layer.frame = CGRect(origin: .zero, size: size)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let timeSize = size.height * 0.105, dateSize = size.height * 0.024
        for (t, fontSize, weight) in [(time, timeSize, NSFont.Weight.semibold), (date, dateSize, .medium)] {
            let base = NSFont.systemFont(ofSize: fontSize, weight: weight)
            t.font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: fontSize) ?? base
            t.fontSize = fontSize
            t.alignmentMode = .center
            t.foregroundColor = NSColor(white: 1, alpha: 0.88).cgColor
            t.contentsScale = scale
            t.shadowColor = NSColor.black.cgColor; t.shadowOpacity = 0.35; t.shadowRadius = 6; t.shadowOffset = .zero
            layer.addSublayer(t)
        }
        // same place as the system clock: date ~9% from the top, time just under it
        date.frame = CGRect(x: 0, y: size.height * (1 - 0.125), width: size.width, height: dateSize * 1.4)
        time.frame = CGRect(x: 0, y: size.height * (1 - 0.245), width: size.width, height: timeSize * 1.25)
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
    }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        let twelve = (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
        f.dateFormat = twelve ? "h:mm" : "HH:mm"
        return f
    }()
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM"); return f
    }()

    private func update() {
        let now = Date()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        time.string = LockClock.timeFormat.string(from: now)
        date.string = LockClock.dateFormat.string(from: now)
        CATransaction.commit()
    }
    func stop() { timer?.invalidate(); timer = nil }
}
