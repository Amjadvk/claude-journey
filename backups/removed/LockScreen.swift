// Claude Journey — optional lock-screen picture (off by default). macOS shows the desktop picture on
// the lock screen (and in Mission Control / when the app is quit), while the live wallpaper is a
// window above it. When this is on, a still of the current place is rendered at the main screen's
// native size and set as every screen's desktop picture: on each arrival (at most once a minute) and
// once an hour (so the clock lighting stays current). Turning it off restores the pictures the user
// had before. JOURNEY_LOCK_DRYRUN=1 writes the PNG but only logs what it would set.
import Cocoa
import Metal
import ImageIO
import UniformTypeIdentifiers

final class LockScreenSync {
    static let shared = LockScreenSync()

    private var enabled = false
    private weak var engine: Engine?
    private var timer: Timer?
    private var lastUpdate = Date.distantPast
    private var busy = false
    private var retryPending = false
    private let defaults = UserDefaults.standard
    private let savedKey = "lockSavedPictures"
    private let flipKey = "lockPictureFlip"
    private static let dryRun = ProcessInfo.processInfo.environment["JOURNEY_LOCK_DRYRUN"] != nil

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Claude Journey", isDirectory: true)
    }

    /// Called whenever settings are applied (also with a new engine after a quality change).
    func setEnabled(_ on: Bool, engine: Engine?) {
        if let engine { self.engine = engine }
        if on == enabled { return }
        enabled = on
        if on {
            savePrevious()
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.refresh(force: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.refresh(force: true) }
        } else {
            timer?.invalidate(); timer = nil
            restorePrevious()
        }
    }

    /// Called when Claude arrives somewhere new (from inside the frame step, so defer the work).
    func arrived(engine: Engine) {
        self.engine = engine
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refresh(force: false) }
    }

    // MARK: rendering

    private func refresh(force: Bool) {
        guard enabled, !busy, let engine else { return }
        if !force && Date().timeIntervalSince(lastUpdate) < 60 { return }
        // never capture mid-journey; try again shortly
        if engine.journey.travelP != nil {
            if !retryPending {
                retryPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.retryPending = false; self?.refresh(force: true) }
            }
            return
        }
        guard let screen = NSScreen.screens.first else { return }
        let w = Int((screen.frame.width * screen.backingScaleFactor).rounded())
        let h = Int((screen.frame.height * screen.backingScaleFactor).rounded())
        guard let still = LockScreenSync.encodeStill(engine: engine, width: w, height: h) else { return }
        let (cmd, tex) = still
        busy = true
        let flip = defaults.bool(forKey: flipKey)
        defaults.set(!flip, forKey: flipKey)
        let url = LockScreenSync.folder.appendingPathComponent(flip ? "lock-B.png" : "lock-A.png")
        cmd.addCompletedHandler { [weak self] _ in
            DispatchQueue.global(qos: .utility).async {
                let ok = LockScreenSync.writePNG(tex, to: url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    guard ok, self.enabled else { return }
                    self.lastUpdate = Date()
                    self.apply(url)
                }
            }
        }
        cmd.commit()
    }

    /// Encodes one frame of the engine's current state into a CPU-readable texture (no caption).
    static func encodeStill(engine: Engine, width: Int, height: Int) -> (MTLCommandBuffer, MTLTexture)? {
        guard width > 0, height > 0, let cmd = engine.gpu.queue.makeCommandBuffer() else { return nil }
        let tex = engine.gpu.tex(width, height, .bgra8Unorm_srgb, [.renderTarget, .shaderRead], .shared)
        engine.render(cmd, target: tex, targets: RenderTargets(), screens: V2(0, 0), primary: false)
        return (cmd, tex)
    }

    static func writePNG(_ tex: MTLTexture, to url: URL) -> Bool {
        let w = tex.width, h = tex.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: info),
                  let img = ctx.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(dest, img, nil)
            return CGImageDestinationFinalize(dest)
        }
    }

    // MARK: desktop pictures

    private func key(_ s: NSScreen) -> String {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? s.localizedName
    }

    private func apply(_ url: URL) {
        let opts: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]
        for s in NSScreen.screens {
            if LockScreenSync.dryRun { NSLog("Journey lock (dry run): would set \(url.path) on screen \(key(s)) \(s.localizedName)"); continue }
            do { try NSWorkspace.shared.setDesktopImageURL(url, for: s, options: opts) }
            catch { NSLog("Journey lock: couldn't set the desktop picture: \(error)") }
        }
    }

    /// Remember the user's own pictures once (not our own stills, e.g. after a relaunch while on).
    private func savePrevious() {
        if defaults.dictionary(forKey: savedKey) != nil { return }
        var saved: [String: [String: Any]] = [:]
        for s in NSScreen.screens {
            guard let u = NSWorkspace.shared.desktopImageURL(for: s), !u.path.hasPrefix(LockScreenSync.folder.path) else { continue }
            var e: [String: Any] = ["url": u.absoluteString]
            let o = NSWorkspace.shared.desktopImageOptions(for: s) ?? [:]
            if let sc = o[.imageScaling] as? NSNumber { e["scaling"] = sc.intValue }
            if let c = o[.allowClipping] as? NSNumber { e["clip"] = c.boolValue }
            saved[key(s)] = e
        }
        if LockScreenSync.dryRun { NSLog("Journey lock (dry run): would remember \(saved)"); return }
        defaults.set(saved, forKey: savedKey)
    }

    private func restorePrevious() {
        guard let saved = defaults.dictionary(forKey: savedKey) as? [String: [String: Any]] else { return }
        let fallback = saved.values.first
        for s in NSScreen.screens {
            guard let e = saved[key(s)] ?? fallback, let str = e["url"] as? String, let u = URL(string: str) else { continue }
            if u.isFileURL && !FileManager.default.fileExists(atPath: u.path) { continue }
            var opts: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let sc = e["scaling"] as? Int { opts[.imageScaling] = sc }
            if let c = e["clip"] as? Bool { opts[.allowClipping] = c }
            if LockScreenSync.dryRun { NSLog("Journey lock (dry run): would restore \(u.path) on screen \(key(s))"); continue }
            try? NSWorkspace.shared.setDesktopImageURL(u, for: s, options: opts)
        }
        if !LockScreenSync.dryRun { defaults.removeObject(forKey: savedKey) }
    }

    // MARK: test

    /// `--lock-test <out-dir> <place 0-6> [seconds] [width height]`: renders the lock still exactly
    /// as the live path does (same engine render + PNG writer) into out-dir/lock-A.png. Never touches
    /// the desktop picture.
    static func cliTest(_ a: [String]) -> Int32 {
        guard a.count >= 2, let dev = MTLCreateSystemDefaultDevice() else { print("usage: --lock-test <dir> <place> [s] [w h]"); return 1 }
        let place = Int(a[1]) ?? 0
        let secs = a.count > 2 ? Float(a[2]) ?? 5 : 5
        let main = NSScreen.screens.first
        let w = a.count > 4 ? Int(a[3]) ?? 0 : Int((main?.frame.width ?? 1920) * (main?.backingScaleFactor ?? 1))
        let h = a.count > 4 ? Int(a[4]) ?? 0 : Int((main?.frame.height ?? 1080) * (main?.backingScaleFactor ?? 1))
        let engine: Engine
        do { engine = try Engine(device: dev, quality: .high) } catch { print(error); return 1 }
        engine.frozen = true
        engine.journey.deterministic = true
        engine.journey.force(index: place, travel: nil)
        var t: Float = 0
        while t < secs { engine.step(1.0 / 30); t += 1.0 / 30 }
        let t0 = CFAbsoluteTimeGetCurrent()
        guard let still = encodeStill(engine: engine, width: w, height: h) else { return 1 }
        let (cmd, tex) = still
        cmd.commit(); cmd.waitUntilCompleted()
        let gpu = (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        let url = URL(fileURLWithPath: a[0]).appendingPathComponent("lock-A.png")
        let ok = writePNG(tex, to: url)
        print(String(format: "lock still %@ %dx%d: GPU %.1f ms, total incl. PNG %.0f ms -> %@ (would set on %d screen(s))",
                     engine.currentName, w, h, gpu, (CFAbsoluteTimeGetCurrent() - t0) * 1000, url.path, NSScreen.screens.count))
        return ok ? 0 : 1
    }
}
