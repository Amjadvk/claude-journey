// Claude Journey — screen saver. Hosts the same Metal renderer as the live wallpaper inside a
// ScreenSaverView, so the journey keeps going on the lock screen / when the screen saver starts.
//
// macOS 14+ runs savers in "legacyScreenSaver", which often keeps old instances alive (and
// animating) after the saver is dismissed, and creates new ones next time. So when the system
// says the saver will stop, we tear the renderer down completely (GPU work stops, memory is freed)
// and, for the full-screen host only, quit that lingering host process a moment later; macOS starts
// a fresh one the next time the saver runs.
import ScreenSaver
import Metal

@objc(ClaudeJourneySaverView)
final class SaverView: ScreenSaverView {
    private var engine: Engine?
    private var journeyView: JourneyView?
    private var stopObserver: NSObjectProtocol?
    private lazy var store = ScreenSaverDefaults(forModuleWithName: "local.claude.journey.saver")

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }
    deinit {
        if let o = stopObserver { DistributedNotificationCenter.default().removeObserver(o) }
    }

    private func setUp() {
        animationTimeInterval = 1.0 / 60   // MTKView drives its own frames; this timer stays idle
        stopObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screensaver.willstop"), object: nil, queue: .main) { [weak self] _ in
            self?.screensaverWillStop()
        }
    }

    private func build() {
        guard engine == nil, let dev = MTLCreateSystemDefaultDevice() else { return }
        GPU.shaderDir = Bundle(for: SaverView.self).resourceURL?.appendingPathComponent("Shaders")
        let e: Engine
        do { e = try Engine(device: dev, quality: isPreview ? .low : .high) } catch { NSLog("Claude Journey saver: \(error)"); return }
        // a screen saver session is short, so move along a little faster than the wallpaper does
        e.journey.stay = 150
        e.journey.travel = 60
        let place = store?.object(forKey: "place") as? Int ?? Int.random(in: 0..<e.stops.count)
        e.journey.force(index: min(max(0, place), e.stops.count - 1), travel: nil)
        e.journey.arriveHandlers.append { [weak self] i in
            self?.store?.set(i, forKey: "place"); self?.store?.synchronize()
        }
        let v = JourneyView(frame: bounds, engine: e, fps: isPreview ? 30 : 60)
        v.autoresizingMask = [.width, .height]
        addSubview(v)
        engine = e; journeyView = v
    }

    private func teardown() {
        journeyView?.isPaused = true
        journeyView?.removeFromSuperview()
        journeyView = nil
        engine = nil
    }

    override func startAnimation() {
        super.startAnimation()
        build()
        engine?.resume()
        journeyView?.isPaused = false
    }

    override func stopAnimation() {
        super.stopAnimation()
        journeyView?.isPaused = true
    }

    override func draw(_ rect: NSRect) {
        NSColor(srgbRed: 0.03, green: 0.03, blue: 0.05, alpha: 1).setFill()
        rect.fill()
    }

    override func animateOneFrame() {}
    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }

    /// The system is dismissing the saver: stop everything and don't linger.
    @objc func screensaverWillStop() {
        teardown()
        if !isPreview && ProcessInfo.processInfo.processName == "legacyScreenSaver" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        }
    }
}
