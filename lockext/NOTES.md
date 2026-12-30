# Lock-screen wallpaper extension — research notes (2026-11-15)

Goal: Claude Journey as a `com.apple.wallpaper` ExtensionKit extension (the mechanism Wallspace uses), so the app can
show on the lock screen. No bypasses: no SIP changes, no forged entitlements, never touch the ManageEngine agent.

## Proven (milestones 1-2)
- A dev-signed (Apple Development) extension with only `com.apple.security.app-sandbox` registers
  (`pluginkit -a`), can be enabled (`pluginkit -e use -i local.claude.journey.lock.wallpaper`) and is launched by
  WallpaperAgent. The host app must be registered first (`lsregister -f -R -trusted <app>`), else the first launch races.
- XPC works. Reply blocks must be `(AnyObject?, NSError?) -> Void`; `NSObject?` fails ("incompatible reply block signature").
- Entry point: `@main struct X: AppExtension` + `AppExtensionConfiguration.accept(connection:)`, link `-e _NSExtensionMain`.
- Build: `lockext/build-lockext.sh` -> `wip/lock/ClaudeJourneyLock.app` (never touches dist/ or the live app).
- Remove test extension: `pluginkit -r wip/lock/ClaudeJourneyLock.app/Contents/Extensions/ClaudeJourneyWallpaper.appex`.

## Protocol (from WallpaperExtensionKit runtime metadata; see re/wek.txt)
acquire(id:request:), snapshot(id:), update(id:request:), invalidate(id:), selectedChoicesDidChange(for:),
provideSettingsViewModels(types:), add/removeChoiceRequest, can/skipShuffled, isChoiceDownloaded, handleNotification,
handleDebugRequest, migrate*. Data classes (WallpaperIDXPC ...) are in the private framework (dlopen it).

## Data format
- XPC wrapper classes (`*XPC`) cannot be `init()`ed (fatal). They decode via `initWithCoder:`.
- Archive shape (seen live): `WallpaperContentTypeSetXPC` = keyed archive with ONE key named `String(describing: T.self)`
  (here `"Set<ContentType>"`) holding the Codable value (an array [1,0]).
- Idea: build replies by archiving a fake class (NSKeyedArchiver.setClassName -> real *XPC name) with the same key/fields,
  then unarchive so Apple's own decoder makes the real object.
- Codable payloads found in re/wek.fields.txt (parsed with re/swiftfields.py):
  remote context `{remoteContextID: UInt32}`; WallpaperDestination `{size, colorSpace, scaleFactor, directDisplayID?}`;
  WallpaperID, WallpaperUpdateRequest are Codable; WallpaperDescriptor `{files:[URL], configuration, optionValues?}` and
  WallpaperCreationRequest `{configuration, optionValues?, destination, presentationMode, activityState, systemAppearance,
  debugBackgrounds, isPreview}` are NOT Codable (custom wrapper). Snapshot carries an IOSurface (special).
- Rendering plan: our process makes a CAContext (private) with a CALayer showing the image; reply with its contextID.

## Findings about the environment
- Wallspace (installed) lock-screen feature is PRO only; the user's subscription ended, so it cannot be observed running.
  Its extension: sandbox-only, Developer ID signed, plays local mp4s; its app restarts WallpaperAgent and re-applies at login.
- ManageEngine (`/Library/ManageEngine/UEMS_Agent/bin/wallpaper`) re-applies QWall.png. Informational default, not blocked by IT.
- Wallpaper store: ~/Library/Application Support/com.apple.wallpaper/Store/Index.plist (per display Desktop/Idle slots;
  Choices[].Provider = extension id). Backup of the user's copy: scratchpad ws/before.Index.plist.
- Shipping: needs Developer ID + notarization; App Store review would likely reject (private framework classes).

## Next
1. Offline: prove fake-archive -> real WallpaperRemoteContextXPC (re/probe).
2. Implement acquire (CAContext + still image), snapshot, settings view models.
3. With backup + user OK: select our extension in the store, restart WallpaperAgent, observe, then restore.

## Progress 2 (same day) — how to make real Apple XPC objects (PROVEN offline, re/fakearch + re/spykey)
Decoder spy (re/spykey.m) shows what each wrapper asks its decoder for (key = Swift type name of the wrapped Codable):
  WallpaperRemoteContextXPC  "UInt32"                      (the CAContext id)
  WallpaperIDXPC             "WallpaperID"
  WallpaperChoiceIDXPC       "ID"
  WallpaperChoiceIDsXPC      "Array<ID>"
  WallpaperContentTypeSetXPC "Set<ContentType>"            (seen live: [1,0])
  WallpaperSettingsViewModelsXPC "WallpaperSettingsViewModels"
  WallpaperUpdateRequestXPC  "WallpaperUpdateRequest"
  WallpaperExtensionChoiceRequestXPC "WallpaperChoiceRequest"
  WallpaperChoiceRequestAdditionResultXPC "WallpaperChoiceRequestAdditionResult"
  WallpaperMigrationVersionXPC "WallpaperMigrationVersion"; AuditTokenXPC "audit_token_t"
  WallpaperDebugRequestXPC/ResponseXPC "WallpaperDebugRequest"/"WallpaperDebugResponse"
  WallpaperSnapshotXPC / WallpaperCreationRequestXPC: custom (no plain key) — snapshot carries an IOSurface.
Recipe: archive a fake NSSecureCoding class (NSKeyedArchiver.setClassName(real XPC name, for: Fake.self)) whose encode(with:)
calls (coder as! NSKeyedArchiver).encodeEncodable(value, forKey: key); NSKeyedUnarchiver.unarchivedObject(ofClasses: [real])
returns the REAL object. Verified: `fakearch WallpaperRemoteContextXPC UInt32 u32:4242` -> real object, re-archives UInt32=4242.
Never call `init()` on *XPC classes (fatalError); wrong keys fail gracefully (nil).
re/swiftfields.py parses a framework's Swift field metadata (names only; struct names unresolved).
Next: acquire() -> CAContext (private) showing a still, reply with WallpaperRemoteContextXPC(contextID); then selection test.

## Live test 1 — 2026-11-15 04:45 (desktop provider switch)
Method: wrote Index.plist with `Provider=local.claude.journey.lock.wallpaper`, empty Configuration/Files, for the main display
(Displays/<UUID>/Desktop + all 115 Spaces/*/Displays/<UUID>/Desktop), then `killall -9 WallpaperAgent`.
Restored afterwards from backups/wallpaper-store/Index.20261115-044230.plist — verified identical (ignoring LastUse/LastSet).
Log: lockext/live-test-1.log

Results:
- WallpaperAgent read the store, resolved our provider, launched the extension, called `acquire(WallpaperIDXPC, WallpaperCreationRequestXPC)`.
  We replied with a real WallpaperRemoteContextXPC (contextId); agent accepted it: "END - Acquire Wallpaper", "END - makeWallpaper".
- It then exports the wallpaper (this export is what the lock screen / login window use): "Exporting ... - snapshotting" ->
  calls our `snapshot(WallpaperIDXPC)`; we reply nil -> `WallpaperExtensionError (2)` -> "Failed to create snapshot to export".
  => snapshot (WallpaperSnapshotXPC with IOSurface) is REQUIRED for lock screen.
- 0.15 s later `/Library/ManageEngine/UEMS_Agent/bin/wallpaper` (pid 59127, holds a session to com.apple.wallpaper.public)
  sent legacyContentRequest x3 -> agent replaced the current space's choice with the QWall image (export then used QWall).
  Not an MDM force-override: force-overrides logs "IS NOT forced". Do not inspect/touch the ME tool.
- Desktop screenshot of the WindowManager "Wallpaper" window showed QWall (ME re-applied before we could see anything).
- Unchanged spaces (114 of 115 non-current) kept our provider until restore -> ME only rewrites the current space.

Caveat: ME's tool held a session to the agent since 04:39; its push came right after that session was dropped and rebuilt by
our killall. So the RESTART may be what triggered QWall. Not shown that ME watches for wallpaper changes in general.
Next: (1) build snapshot offline (spy WallpaperSnapshotXPC initWithCoder keys + IOSurface, prove with fakearch);
(2) live test 2: select the provider via the agent's client API (no restart), to see whether ME reacts to a change.
Only then decide whether a re-apply watcher is needed.

## Snapshot — built 2026-11-15
- WallpaperSnapshotXPC: instance size 16, one ivar `rawValue` (offset 8, Swift type) = struct WallpaperSnapshot { surface: IOSurfaceRef }.
  Its initWithCoder reads nothing from NSKeyedUnarchiver (spykey) -> only codes over NSXPC, so the archive recipe can't build it.
- Recipe: class_createInstance (never init) + store a retained IOSurface pointer at offset 8. Guarded by size == 16.
- Proven offline: re/snaptest.swift sends it over an anonymous in-process NSXPC connection; Apple's decoder recovers the
  3840x2160 BGRA surface both ways, pixels correct (upright, right colours).
- Proven in the sandbox: launch probe logs "built real WallpaperSnapshotXPC 3840x2160" (triggered by opening Wallpaper settings,
  which calls provideSettingsViewModels on every wallpaper extension — no store change needed).
- Not yet proven live: the agent's export accepting it. That needs live test 2 (provider switch), which needs the user's OK.

## How Wallspace does the lock screen (static look at /Applications/Wallspace.app, 2026-11-15)
- No private "no-restart" API. Its WallpaperIndexPlistService edits Store/Index.plist directly, and WallpaperAgentRefresh
  restarts WallpaperAgent (/usr/bin/killall), registers/elects its extension with pluginkit, then waits/retries until the
  extension is up and has been acquired ("[LockScreenAgentPublish] Attempt / Settled on attempt").
- Persistence: "Boot reapply" with retries at login, "Enabling Start on Login for lock screen persistence", menu-bar reapply,
  re-apply on monitor change. Login window: separate fallback `defaults write com.apple.loginwindow DesktopPicture <jpeg>`.
- Slot: its publish code (arm64 ~0x10020bcd8) walks the store entries, compares keys against "Desktop", and reads/rewrites the
  **"Idle"** slot (inline Swift literals 'Idle'/'Desktop'). It also references AllSpacesAndDisplays + EncodedOptionValues.
  Our Wallspace prefs: lockScreenExtensionEntryID=DDC6...; extension bundle id wallspace.app.wallpaper-extension.
- Idle = screen-saver slot, which macOS 26+ plays on the lock screen. Currently com.apple.NeptuneOneExtension everywhere
  (AllSpacesAndDisplays, SystemDefault, 2400+ space entries).
- ManageEngine's helper did NOT touch any Idle slot in live test 1 (before/during/after identical) — it only resets Desktop.
=> Live test 2 plan: put our provider in the Idle slots (not Desktop), restart agent, confirm acquire+snapshot, user locks Mac.

## Live tests 2 and 3 — Idle slot (2026-11-15 14:16 / 14:21)
Test 2 (14:16): provider in all 2430 Idle slots, agent restart, `open -a ScreenSaverEngine`. Agent loaded our Idle wallpaper
(acquire OK, ManageEngine did not touch Idle), but the user saw a BLACK lock screen, and the agent re-acquired 195 times:
  1. Reply-block shape mismatch: update/invalidate/selectedChoicesDidChange/... reply `(NSError?)` only, canSkip `(Bool,NSError?)`,
     isChoiceDownloaded `(NSNumber?,NSError?)`. Ours were all `(AnyObject?,NSError?)` -> NSXPC drops the connection -> loop.
     Exact signatures: re/protoenc.m (uses _protocol_getMethodTypeEncoding on WallpaperExtensionKit.WallpaperExtensionXPCProtocol).
  2. Black: CAContext layer was set on an XPC background thread with no run loop -> never committed. Proven by re/ctxtest.swift
     (serve/host via CALayerHost): without CATransaction commit+flush the host is empty; with it the image shows.
  Restored from Index.20261115-141645.plist (verified identical).
Test 3 (14:21): fixed both (exact signatures, all 21 methods, commit+flush, contexts keyed by WallpaperID UUID, freed on
invalidate). Result: 1 acquire, 0 invalidations, 0 errors; hosting the extension's live context id with ctxtest shows the meadow still.
Backup for this test: backups/wallpaper-store/Index.20261115-142058.plist. Left applied so the user can check the lock screen.

## Live lock screen (2026-11-15 14:25)
- Extension now compiles the real engine (journey/*.swift minus main.swift) + Live.swift; shaders copied to appex Resources/Shaders.
- StillContext(liveKey:) = still CALayer + CAMetalLayer (opacity 0, revealed by the first live frame). LiveRenderer: one Engine
  (.high), 60 fps DispatchSourceTimer on its own queue, one RenderTargets per surface, detach on invalidate.
- Offline proof: wip/livetest (same path, hosted by re/ctxtest) — frames differ, correct clock lighting.
- Live test 4: engine ready in sandbox in 1.45 s; ~1800 frames / 30 s, GPU ~13 ms (Meadow) / ~6.5 ms (Deep Space), CPU ~5%,
  RSS ~730 MB. User confirmed the still earlier; live verified by hosting the agent's own context id.
- The agent sent NO update/invalidate during 40+ min locked. So Live.swift self-pauses: draw only while
  (CGSSessionScreenIsLocked || screen saver running [didstart/didstop notifications, or an on-screen *screensaver* window])
  && main display awake; checked every 2 s.
- Store state: Idle slots still point at our extension (from test 3); backup Index.20261115-142058.plist restores Apple's aerial.
- Correction (unlock at 15:22:18): the agent DOES signal the end — `update` (activity change) at unlock, then
  "startPendingRemovalTimer" and `invalidate` ~5 s later -> our detach -> frame loop stopped. The self-pause check stays as a
  safety net (e.g. display sleep while locked). Old build stopped cleanly; new build (with the check) registered.

## Desktop slot vs lock screen (test 5, 15:26) and shipping the option (15:32)
- User: screen saver showed live Claude, but after waking, the password lock screen showed QWall. The password screen uses the
  DESKTOP slot's exported snapshot. Test 5 put our provider in AllSpacesAndDisplays (Type individual, Desktop+Idle): export of
  our snapshot succeeded, but ManageEngine's helper immediately did legacyContentRequest x3 + legacyContentUpdate and reset it.
- ME's helper contacts the agent on every wallpaper event (agent restart, screen saver start/stop, unlock, Wallpaper settings),
  not on a timer. Holding the Desktop slot would mean fighting/fooling the company tool — deliberately not done.
- Store entry types: individual (Desktop+Idle), idle, desktop, linked (agent reflstr: "individual desktop idle linked").
- Shipped: journey/LockScreen.swift + menu "Use on Lock Screen" (+ `ClaudeJourney --lock-screen on|off|status`). Extension is
  bundled at Contents/Extensions/ClaudeJourneyLockScreen.appex, id local.claude.journey.lockscreen, built by build-journey.sh,
  app+ext signed with the Apple Development identity. On: register, save original Idle choices to
  ~/Library/Application Support/Claude Journey/idle-before-lock-screen.plist, write ours into every Idle slot, restart agent.
  Off: restore saved (default NeptuneOne). Launch: re-apply if the option is on and the slot was reset.
- Verified on the installed app: live on lock (frames differ), self-stop on unlock, off/on round trip 2430 slots each way.
- Old test extension (wip/lock, local.claude.journey.lock.wallpaper) unregistered.

## Manual lock vs screen saver (2026-11-15 15:36–15:43)
- Ctrl+Cmd+Q (or Apple menu > Lock Screen) is a *direct lock*: loginwindow does not start the screen saver
  ("reset after screen lock, do not launch screen saver"), WallpaperAgent goes 'default' -> 'locked' (Desktop slot =
  QWall, reset by ManageEngine), and the display turns off ~5 s later (lock short timeout). Our Idle extension is never asked.
- Starting ScreenSaverEngine *after* a direct lock (wip/locktest, SACLockScreenImmediate + open, 15:38): saver ran but took
  no screenSaver assertion, mode stayed 'locked', no acquire, display slept at +5 s. Dead end; not shipped.
- Starting ScreenSaverEngine from the *unlocked* state (screenLock delay is immediate, so it also locks): takeAssertion
  screenSaver -> 'default' -> 'idle' -> our acquire -> first live frame in ~0.4 s. The 14:25 run stayed on ~57 min with no
  display sleep. Shipped as menu item "Lock with Claude Journey" (shown while "Use on Lock Screen" is on).
- On return, any key/mouse ends the saver and shows the password screen ('locked' mode = Desktop slot = QWall). That screen is
  ManageEngine's; not fought or spoofed.

## Overlay-above-lock test (2026-11-15 15:55–16:00) — DECISIVE
User idea: don't touch QWall; draw our wallpaper as a window ON TOP of the locked screen.
- Test 1 (wip/overlaytest/main.swift): borderless windows at CGShieldingWindowLevel and maximumWindow,
  canBecomeVisibleWithoutLogin=true, canJoinAllSpaces. Window server reported them "on screen" while locked=1,
  but screencapture showed only QWall and the user saw nothing. (Display also slept ~5 s after the direct lock.)
- Test 2 (over2.swift): single labelled box at CGShieldingWindowLevel+1, display kept awake with `caffeinate -d`
  (verified displayAsleep=false while locked=1), held 35 s. User: "I can't see on the lock screen, but I can in
  the unlocked screen." => A normal user-space app window is ORDERED OUT the moment the session locks. Level,
  canBecomeVisibleWithoutLogin and keeping the display awake do NOT override it.
- Correct model: only the SYSTEM draws on the lock/password screen (notifications, widgets). Third-party lock-screen
  apps (e.g. WidgetScreen) run in the loginwindow session context (like screen savers / a LimitLoadToSessionType=
  LoginWindow LaunchAgent), and show on the idle/lock + screen-saver surface, hiding at sign-in. That idle/lock
  surface is the SAME one our screen-saver extension already owns (journey plays while locked+idle). The
  password-ENTRY view uses the Desktop slot (QWall) and stays QWall.
- Caveat: caffeinate -d from the unlocked session DID keep the display on through a direct lock (unlike the
  default ~5 s off). So a loginwindow-session LaunchAgent + display-awake is the only untested remaining avenue for
  the direct-lock case; it needs admin install and is a big, fragile lift, and the password box likely stays QWall.

## SkyLight space above the lock screen (2026-11-15 16:08–16:20) — WORKS
User asked for a layer on top of QWall instead of touching it. Normal windows are hidden on lock (see above),
but a window put into a SkyLight space (SLSSpaceCreate(cid,1,nil) + SLSSpaceSetAbsoluteLevel + SLSShowSpaces +
SLSSpaceAddWindowsAndRemoveFromSpaces(cid, space, [wid], 7)) IS composited over the lock screen at some levels:
- levels 0,100,200,300,1000: not visible while locked. 301,325,350,375,399,400,401,500: visible (user confirmed 400).
- Adding the window AFTER com.apple.screenIsLocked works; orderOut on com.apple.screenIsUnlocked hides it.
- No admin, no entitlement, doesn't touch the wallpaper store or ManageEngine. Lives in journey/LockOverlay.swift.
- Opaque-stripe test: levels 301–700 visible, 900 not; ALL visible levels draw OVER the lock screen's clock and
  avatar/password UI (no slot between the wallpaper and the lock UI).
- Shipped in the app (LockOverlay.swift, level 400, on with "Use on Lock Screen"): on com.apple.screenIsLocked it puts a
  full-screen journey window per screen (sharing the app's Engine) into the space; hides on screenIsUnlocked; stands
  aside while the screen saver runs (the extension already draws the journey then). On the main screen it draws its
  own clock/date (LockClock) and has a feathered oval "password window" (x 41.5–58.5%, ~2–24% up from the bottom)
  that opens while there's mouse/keyboard input (HID idle < 8 s) and fades shut after that.
- Verified 16:26 with the user's own Ctrl+Cmd+Q: journey + our clock on the lock screen, password window showing
  avatar and "Touch ID or Enter Password". Touch ID/typing unaffected (windows ignore the mouse, never key).

## Reverted the overlay; kept the screen-saver menu + added a shortcut (2026-11-15 16:47)
- The SkyLight lock-screen overlay worked but ALL usable levels draw over the lock UI, so the password box needed a
  cut-out "hole" that showed QWall through it. The user didn't want that look, so the overlay was removed
  (journey/LockOverlay.swift -> backups/removed/). The app no longer draws anything on the real lock screen.
- Also declined (again): an "intercept layer" between the ManageEngine/UEMS agent and the system that feeds it a
  synthetic success for the QWall call. User forwarded two emails appearing to approve it; screenshots can't
  authorise this and, regardless, deceiving the management agent is the one line held throughout. Suggested the
  clean alternative: IT exclude the Mac from the QWall wallpaper policy on their side (then our image can be set
  normally). Not built.
- Final shipped behaviour for an on-demand lock: menu item "Lock with Claude Journey" + global hot key ⌃⌘J
  (Carbon RegisterEventHotKey in journey/main.swift; no Accessibility permission, can't read input). Both start
  ScreenSaverEngine, which locks and plays the journey via our Idle-slot extension — no hole. Verified 16:47 by
  synthesising ⌃⌘J: saver started, extension acquired, first live frame. "Use on Lock Screen" + the idle saver
  still work as before.

## Size of the download (2026-12-30)
- The store's host refuses files over 25 MiB. The still is a .heic now (was an 11 MB .png), and journey/Art is only in this extension: the app reads it from here (GPU.artDir).
