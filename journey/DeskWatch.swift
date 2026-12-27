// Clawper — watches the desktop for the scene: where the pointer is, and which windows stand in front of the wallpaper.
// It reads positions only, never titles or contents, so macOS asks for no permission, and nothing leaves the app.
// (Main app only: the lock screen has no desktop to watch.)
import Cocoa
import simd

final class DeskWatch {
    private let desk: Desk
    /// the main screen, in AppKit's coordinates (set when the wallpaper's windows are built)
    var screen = CGRect.zero { didSet { if screen.height > 0 { desk.aspect = Float(screen.width / screen.height) } } }
    /// the switch in the menu
    var on = true { didSet { desk.on = on; if on { relist() } else { desk.stand([]) } } }
    private let queue = DispatchQueue(label: "clawper.desk", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []

    init(desk: Desk) {
        self.desk = desk
        desk.on = true
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                  NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                self?.relist(after: 0.05); self?.relist(after: 0.45)          // now, and once windows have settled
            })
        }
    }
    deinit { observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) } }

    // ---- each frame, on the main thread -----------------------------------------------------------
    private var wasDown = false, held: CGWindowID = 0, heldFor: Float = 0, stillFor: Float = 0
    private var asked = false, sinceAsk: Float = 0, sinceAnswer: Float = 0
    private var holding = false                // testing: as if the button were down

    func frame(dt: Float) {
        guard on, screen.width > 0 else { return }
        desk.point(place(NSEvent.mouseLocation))
        let down = holding || NSEvent.pressedMouseButtons & 1 != 0
        if down && !wasDown {
            // the window under the pointer may be about to move; the list can be a second old, so take a new one too
            held = desk.windows.first { $0.contains(desk.pointer) }?.id ?? 0
            heldFor = 0; stillFor = 0
            relist { [weak self] in
                guard let self, self.held == 0, self.wasDown else { return }
                self.held = self.desk.windows.first { $0.contains(self.desk.pointer) }?.id ?? 0
            }
        } else if !down && wasDown {
            held = 0
            relist(after: 0.02); relist(after: 0.4)                            // let go: it may snap into place
        }
        wasDown = down
        sinceAsk += dt; sinceAnswer += dt
        // follow a dragged window every frame (a held button that moves nothing, like selecting text, five times a second),
        // and the one the mascot is at ten times a second, so it notices at once when that is moved or closed
        if held != 0 {
            heldFor += dt; stillFor += dt
            if heldFor < 0.6 || stillFor < 0.6 || sinceAsk > 0.2 { ask(held) }
        } else if let w = ledge?(), sinceAsk > 0.1 { ask(w) }
    }
    /// light or dark windows (once a second is plenty)
    private func shade() { desk.glow = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.35 : 1 }
    /// the window the mascot is visiting, if any
    var ledge: (() -> UInt32?)?

    private func place(_ p: CGPoint) -> V2 {
        V2(Float((p.x - screen.minX) / screen.width), Float(1 - (p.y - screen.minY) / screen.height))
    }
    /// a window's bounds (from the top left of the main screen, in points) as desktop coordinates
    private func rect(_ r: CGRect) -> V4 {
        V4(Float(r.minX / screen.width), Float(r.minY / screen.height), Float(r.maxX / screen.width), Float(r.maxY / screen.height))
    }

    /// Where one window is now (asked in the background: the answer comes a frame later).
    private func ask(_ id: CGWindowID) {
        guard !asked else { return }
        asked = true; sinceAsk = 0
        queue.async { [weak self] in
            let r = DeskWatch.bounds(of: id)
            DispatchQueue.main.async {
                guard let self else { return }
                self.asked = false
                guard self.on else { return }
                if let r {
                    let q = self.rect(r)
                    if let w = self.desk.windows.first(where: { $0.id == id }), w.rect != q {
                        self.stillFor = 0
                        self.desk.move(id, to: q, dt: min(self.sinceAnswer, 0.1))
                    }
                } else { self.desk.gone(id) }
                self.sinceAnswer = 0
            }
        }
    }
    private static func bounds(of id: CGWindowID) -> CGRect? {
        var ids = [UnsafeRawPointer(bitPattern: UInt(id))]
        guard let list = CFArrayCreate(nil, &ids, 1, nil), let w = (CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]])?.first,
              w[kCGWindowIsOnscreen as String] as? Bool == true, let b = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: b)
    }

    /// (testing: how long the last lists took)
    private var listed: [Double] = [] { didSet { if listed.count > 64 { listed.removeFirst(32) } } }

    // ---- the whole list: once a second with the frame rate's check (main.swift), and after anything that rearranges it -----
    func stand(_ list: [DesktopCoverage.Seen]) {
        guard on, screen.width > 0 else { return }
        shade()
        var front: [CGRect] = []
        let only = knobs.int("DESK_ONLY")                  // testing: as if this program's windows were the only ones
        desk.stand(list.compactMap { w in
            if let only, w.pid != only { return nil }
            // completely behind another one: nobody can see its edges
            if front.contains(where: { $0.contains(w.rect) }) { return nil }
            front.append(w.rect)
            return (w.id, rect(w.rect))
        })
    }
    private func relist(after s: Double = 0, then: (() -> Void)? = nil) {
        guard on else { return }
        queue.asyncAfter(deadline: .now() + s) { [weak self] in
            let t0 = CACurrentMediaTime()
            let list = DesktopCoverage.windows()
            self?.listed.append(CACurrentMediaTime() - t0)
            DispatchQueue.main.async { if let list { self?.stand(list) }; then?() }
        }
    }

    /// --desk <seconds> [hold]: what the watcher sees of the real desktop, and what it costs. Prints numbers and places
    /// only. `hold` follows the newest window every frame, as if it were being dragged.
    static func test(_ args: [String]) {
        let secs = args.first.flatMap(Double.init) ?? 10, hold = args.contains("hold")
        let desk = Desk(), w = DeskWatch(desk: desk)
        w.screen = NSScreen.screens.first?.frame ?? .zero
        w.relist()
        var known: [UInt32: V4] = [:], spent: [Double] = [], last = CACurrentMediaTime(), nextList = last + 1
        let start = last
        func f(_ r: V4) -> String { String(format: "%.3f %.3f %.3f %.3f", r.x, r.y, r.z, r.w) }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            let now = CACurrentMediaTime(), dt = Float(now - last); last = now
            if now > nextList { nextList = now + 1; w.relist() }
            if hold, let n = desk.windows.min(by: { $0.age < $1.age }), n.age < 8 { w.holding = true; w.wasDown = true; w.held = n.id; w.heldFor = 0 } else { w.holding = false }
            let t0 = CACurrentMediaTime()
            w.frame(dt: dt); desk.step(dt: dt)
            spent.append(CACurrentMediaTime() - t0)
            for x in desk.windows where known[x.id] != x.rect {
                print(String(format: "%5.2f s  %@ %@  speed %.2f %.2f", now - start, known[x.id] == nil ? "window" : "moved ", f(x.rect), x.vel.x, x.vel.y)); known[x.id] = x.rect
            }
            for id in known.keys where !desk.windows.contains(where: { $0.id == id }) { print(String(format: "%5.2f s  gone", now - start)); known[id] = nil }
            if now - start > secs {
                let s = spent.sorted()
                print(String(format: "each frame on the main thread: %.0f µs typically, %.0f µs at worst; a list %.1f ms in the background; pointer %.3f %.3f, over the desktop %.2f",
                             s[s.count / 2] * 1e6, s.last! * 1e6, (w.listed.reduce(0, +) / Double(max(1, w.listed.count))) * 1000, desk.pointer.x, desk.pointer.y, desk.over))
                exit(0)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
    }
}
