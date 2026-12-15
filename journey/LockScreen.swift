// "Use on Lock Screen": puts the bundled wallpaper extension (Contents/Extensions/ClaudeJourneyLockScreen.appex)
// into macOS's Idle slots — what macOS shows when the Mac locks or sits idle (the screen-saver slot).
// Same method Wallspace uses: edit the wallpaper store, restart WallpaperAgent. The Desktop slot is left
// alone (the company's management tool resets it on every lock/unlock), so the password screen keeps the
// normal desktop picture. Not compiled into the extension (see build-journey.sh).
import Foundation

enum LockScreen {
    static let provider = "local.claude.journey.lockscreen"
    /// earlier test builds; treated as ours so turning the option on/off cleans them up
    static let oldProviders: Set<String> = ["local.claude.journey.lock.wallpaper"]

    static var storeURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }
    /// what the Idle slot held before we took it over (normally Apple's aerial screen saver)
    static var savedURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude Journey")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("idle-before-lock-screen.plist")
    }
    static var extensionURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Extensions/ClaudeJourneyLockScreen.appex") }
    static var available: Bool { FileManager.default.fileExists(atPath: extensionURL.path) }

    struct Failure: Error, CustomStringConvertible { let description: String }

    // MARK: store helpers
    private static func loadStore() throws -> NSMutableDictionary {
        let data = try Data(contentsOf: storeURL)
        guard let d = try PropertyListSerialization.propertyList(from: data, options: [.mutableContainersAndLeaves], format: nil) as? NSMutableDictionary
        else { throw Failure(description: "the wallpaper store has an unexpected format") }
        return d
    }
    private static func saveStore(_ d: NSDictionary) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0)
        try data.write(to: storeURL, options: .atomic)
    }
    /// Calls `body` with every Idle slot's Content dictionary.
    private static func forEachIdle(_ d: NSDictionary, _ body: (NSMutableDictionary) -> Void) {
        func visit(_ n: Any) {
            guard let dict = n as? NSDictionary else { return }
            for (k, v) in dict {
                if (k as? String) == "Idle", let slot = v as? NSDictionary, let content = slot["Content"] as? NSMutableDictionary {
                    body(content)
                } else { visit(v) }
            }
        }
        visit(d)
    }
    private static func firstProvider(_ content: NSDictionary) -> String? {
        ((content["Choices"] as? [NSDictionary])?.first)?["Provider"] as? String
    }
    private static func ourChoice() -> NSDictionary {
        ["Provider": provider, "Files": [Any](), "Configuration": Data()]
    }

    /// true when the store's global Idle slot shows our extension
    static func isApplied() -> Bool {
        guard let d = try? loadStore(), let all = d["AllSpacesAndDisplays"] as? NSDictionary,
              let idle = all["Idle"] as? NSDictionary, let c = idle["Content"] as? NSDictionary else { return false }
        return firstProvider(c) == provider
    }

    // MARK: on / off
    static func enable() throws {
        guard available else { throw Failure(description: "the lock-screen extension is missing from the app") }
        register()
        let d = try loadStore()
        // remember the original Idle choice once (skip if the slot already shows ours or an old test build)
        if !FileManager.default.fileExists(atPath: savedURL.path),
           let all = d["AllSpacesAndDisplays"] as? NSDictionary, let idle = all["Idle"] as? NSDictionary,
           let c = idle["Content"] as? NSDictionary, let choices = c["Choices"] as? [NSDictionary],
           let p = firstProvider(c), p != provider, !oldProviders.contains(p) {
            let data = try PropertyListSerialization.data(fromPropertyList: choices, format: .binary, options: 0)
            try data.write(to: savedURL, options: .atomic)
        }
        var n = 0
        forEachIdle(d) { $0["Choices"] = [ourChoice()]; n += 1 }
        if n == 0 { throw Failure(description: "no screen-saver slots found in the wallpaper store") }
        try saveStore(d)
        restartAgent()
        NSLog("LockScreen: enabled in \(n) slots")
    }

    static func disable() throws {
        let d = try loadStore()
        var original: [Any] = [["Provider": "com.apple.NeptuneOneExtension", "Files": [Any](), "Configuration": Data()]]
        if let data = try? Data(contentsOf: savedURL),
           let saved = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any], !saved.isEmpty { original = saved }
        var n = 0
        forEachIdle(d) { c in
            if let p = firstProvider(c), p == provider || oldProviders.contains(p) { c["Choices"] = original; n += 1 }
        }
        if n > 0 { try saveStore(d); restartAgent() }
        try? FileManager.default.removeItem(at: savedURL)
        NSLog("LockScreen: restored \(n) slots")
    }

    /// At launch: if the option is on but macOS (or anything else) put the old screen saver back, take it again.
    static func reapplyIfNeeded() {
        guard available else { return }
        if isApplied() {
            // After an update (or a copy elsewhere being registered) WallpaperAgent keeps a stale record of the
            // extension and can't launch it ("Invalid bundle record"), falling back to Apple's aerials. So once per
            // build: register this copy again and restart the agent, which re-reads it.
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            let key = "lockAgentBuild"
            if UserDefaults.standard.string(forKey: key) != build, Bundle.main.bundlePath.hasPrefix("/Applications/") {
                register()
                restartAgent()
                UserDefaults.standard.set(build, forKey: key)
                NSLog("LockScreen: re-registered for build \(build)")
            } else { register(onlyIfMissing: true) }
            return
        }
        do { try enable(); UserDefaults.standard.set(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "", forKey: "lockAgentBuild"); NSLog("LockScreen: re-applied at launch") } catch { NSLog("LockScreen: re-apply failed: \(error)") }
    }

    // MARK: system tools
    @discardableResult
    private static func run(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }
    /// Makes sure macOS knows the extension inside this copy of the app, and that it's enabled.
    static func register(onlyIfMissing: Bool = false) {
        if onlyIfMissing, run("/usr/bin/pluginkit", ["-m", "-i", provider]).1.contains(provider) { return }
        run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
            ["-f", "-R", "-trusted", Bundle.main.bundlePath])
        run("/usr/bin/pluginkit", ["-a", extensionURL.path])
        run("/usr/bin/pluginkit", ["-e", "use", "-i", provider])
    }
    /// WallpaperAgent only reads the store when it starts; launchd restarts it straight away.
    private static func restartAgent() { run("/usr/bin/killall", ["-9", "WallpaperAgent"]) }
}
