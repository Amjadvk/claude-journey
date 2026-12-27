// Clawper — what stands in front of the wallpaper, as plain data every place can react to: the pointer, and the windows
// on the desktop. The app fills it in (DeskWatch.swift). The lock screen leaves it empty, and everything stays still.
//
// Positions are on the main screen: x 0 (left) … 1 (right), y 0 (top) … 1 (bottom); a screen to its right carries on from
// 1 to 2. Speeds are in screen heights a second, the same in both directions, down positive.
import Foundation
import simd

/// The same for the shaders (struct Desk in shaders/07_stir.metal).
struct DeskU {
    var pointer = V4()      // xy where, z over the open desktop 0…1, w how much it moved lately 0…1
    var motion = V4()       // xy its speed, zw how far the view leans after it (-1…1, right and up)
    var info = V4()         // x windows, y touches, z 1 while the air is moving, w screen width / height
    var screen = V4()       // xy the screen being drawn (0 0 the main one), z time
    var rects = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
    var moves = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
    var touches = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
}

final class Desk {
    static let maxWindows = 12, maxTouches = 16

    struct Window {
        var id: UInt32 = 0
        /// left, top, right, bottom
        var rect = V4()
        var vel = V2()
        /// 1 while it is being moved, easing back to 0
        var moving: Float = 0
        /// seconds since it appeared
        var age: Float = 0
        var width: Float { rect.z - rect.x }
        var height: Float { rect.w - rect.y }
        func contains(_ p: V2) -> Bool { p.x >= rect.x && p.x <= rect.z && p.y >= rect.y && p.y <= rect.w }
    }
    /// Somewhere the pointer or a window met the scene: rings on water, a puff of dust.
    struct Touch { var at: V2; var born: Float; var force: Float }

    private(set) var pointer = V2(0.5, 0.5)
    private(set) var pointerVel = V2()
    /// 1 over the open desktop, 0 over a window (eased)
    private(set) var over: Float = 0
    /// how much the pointer moved lately, 0…1: up at once, gone a few seconds after it stops
    private(set) var stir: Float = 0
    /// where the view leans to follow the pointer, -1…1 from the middle (right and up positive), eased slowly
    private(set) var lean = V2()
    /// the windows on the main screen, front to back
    private(set) var windows: [Window] = []
    private(set) var touches: [Touch] = []
    /// width over height of the main screen
    var aspect: Float = 16.0 / 9
    /// seconds since anything last pushed the air
    private(set) var calm: Float = 99
    /// how bright the windows are likely to be: 1 light, about a half in dark mode (they light what is next to them)
    var glow: Float = 1
    /// something of the scene's own rushing past the glass (the mascot on its way to a window): it stirs the air too
    private(set) var swish = (at: V2(), before: V2(), vel: V2(), force: Float(0))
    /// whether the app watches the desktop at all (off: everything here stays at rest)
    var on = false
    var time: Float { Float(seconds) }
    private var seconds = 0.0
    func windBack(_ by: Double) {
        guard seconds > by else { return }
        seconds -= by
        for i in touches.indices { touches[i].born -= Float(by) }
    }

    private var aim = V2(0.5, 0.5), before = V2(0.5, 0.5), known = false
    private(set) var pointerBefore = V2(0.5, 0.5)
    private var sinceTouch: Float = 0, lastTouch = V2(-9, -9)

    // ---- what the app says ------------------------------------------------------------------------
    /// The pointer, each frame.
    func point(_ p: V2) {
        if !known { known = true; pointer = p; before = p; pointerBefore = p }
        aim = p
    }
    /// The whole list, about once a second (front to back). A window found somewhere else was moved: by the keyboard or
    /// another app if nobody was dragging it.
    func stand(_ list: [(id: UInt32, rect: V4)]) {
        var out: [Window] = []
        for (id, r) in list.prefix(Desk.maxWindows) {
            var w = windows.first { $0.id == id } ?? Window(id: id, rect: r)
            if w.rect != r { shift(&w, to: r, over: 0.22) }
            out.append(w)
        }
        windows = out
    }
    /// One window being dragged, each frame.
    func move(_ id: UInt32, to r: V4, dt: Float) {
        guard let i = windows.firstIndex(where: { $0.id == id }) else { return }
        shift(&windows[i], to: r, over: max(dt, 1.0 / 240))
    }
    /// A window that closed, was put away or moved to another space.
    func gone(_ id: UInt32) { windows.removeAll { $0.id == id } }

    private func shift(_ w: inout Window, to r: V4, over dt: Float) {
        // the middle's speed (a window pulled larger by a corner pushes less)
        let d = V2((r.x + r.z - w.rect.x - w.rect.z) * 0.5 * aspect, (r.y + r.w - w.rect.y - w.rect.w) * 0.5)
        let v = d / dt
        w.rect = r
        let len = simd_length(v)
        if len > 0.01 {
            let capped = len > 6 ? v * (6 / len) : v
            w.vel += (capped - w.vel) * min(1, max(0.35, dt * 25))
            w.moving = 1
            calm = 0
        }
    }
    func touch(_ at: V2, force: Float) {
        touches.append(Touch(at: at, born: time, force: force))
        if touches.count > Desk.maxTouches { touches.removeFirst(touches.count - Desk.maxTouches) }
        lastTouch = at; sinceTouch = 0
    }

    /// Called each step while it moves; `dt` seconds after the last time.
    func swish(_ at: V2, dt: Float) {
        let b = swish.force > 0 ? swish.at : at
        var v = V2((at.x - b.x) * aspect, at.y - b.y) / max(dt, 1e-3)
        let len = simd_length(v)
        if len > 4 { v *= 4 / len }
        swish = (at, b, v, 1)
        calm = 0
    }

    /// As if nobody had touched anything yet (tests).
    func reset() {
        windows = []; touches = []; swish.force = 0; known = false; pointerVel = V2(); over = 0; stir = 0; lean = V2(); calm = 99; on = false
    }

    // ---- each frame -------------------------------------------------------------------------------
    func step(dt: Float) {
        guard dt > 0 else { return }
        seconds += Double(dt)
        calm += dt
        swish.force = max(0, swish.force - dt * 12)
        pointerBefore = pointer
        pointer = aim
        var v = V2((aim.x - before.x) * aspect, aim.y - before.y) / dt
        before = aim
        let speed = simd_length(v)
        if speed > 9 { v *= 9 / speed }                       // the pointer jumping, not moving
        pointerVel += (v - pointerVel) * min(1, dt * 16)
        let inside = pointer.x >= 0 && pointer.x <= 1 && pointer.y > 0.02 && pointer.y <= 1
        let open: Float = on && inside && !windows.contains { $0.contains(pointer) } ? 1 : 0
        over += (open - over) * min(1, dt * 10)
        let s = min(1, simd_length(pointerVel) * 1.4) * open
        stir = max(stir * expf(-dt * 0.7), s)
        if s > 0.05 { calm = 0 }
        // over a window the view follows only a little: enough for depth around it, not enough to distract
        let want = on ? V2(max(-1, min(1, aim.x * 2 - 1)), max(-1, min(1, 1 - aim.y * 2))) * (0.4 + 0.6 * open) : V2()
        lean += (want - lean) * (1 - expf(-dt * 1.5))
        // rings: one each time the pointer has gone a little way
        sinceTouch += dt
        let gone = simd_length((pointer - lastTouch) * V2(aspect, 1))
        if open > 0, simd_length(pointerVel) > 0.12, sinceTouch > 0.09, gone > 0.035 {
            touch(pointer, force: min(1, 0.25 + simd_length(pointerVel) * 0.35))
        }
        for i in windows.indices {
            windows[i].age += dt
            let was = windows[i].moving
            if was < 0.93 { windows[i].vel *= expf(-dt * 9) }      // (not while it is still being moved)
            windows[i].moving = max(0, was - dt * 2.2)
            if was > 0.55, windows[i].moving <= 0.55 {        // set down
                let r = windows[i].rect
                touch(V2((r.x + r.z) * 0.5, r.w), force: 1)
            }
        }
        touches.removeAll { time - $0.born > 8 }
    }

    /// The air (Stir.swift) is worth moving.
    var alive: Bool { on && calm < 7 }

    func uniforms(screen: V2, time t: Float) -> DeskU {
        var u = DeskU()
        u.pointer = V4(pointer.x, pointer.y, over, stir)
        u.motion = V4(pointerVel.x, pointerVel.y, lean.x, lean.y)
        u.info = V4(Float(min(windows.count, Desk.maxWindows)), Float(touches.count), alive ? 1 : 0, aspect)
        u.screen = V4(screen.x, -screen.y, t, 0)
        withUnsafeMutableBytes(of: &u.rects) { p in
            let a = p.bindMemory(to: V4.self)
            for (i, w) in windows.prefix(Desk.maxWindows).enumerated() { a[i] = w.rect }
        }
        withUnsafeMutableBytes(of: &u.moves) { p in
            let a = p.bindMemory(to: V4.self)
            for (i, w) in windows.prefix(Desk.maxWindows).enumerated() { a[i] = V4(w.vel.x, w.vel.y, w.moving, w.age) }
        }
        withUnsafeMutableBytes(of: &u.touches) { p in
            let a = p.bindMemory(to: V4.self)
            for (i, c) in touches.suffix(Desk.maxTouches).enumerated() { a[i] = V4(c.at.x, c.at.y, time - c.born, c.force) }
        }
        return u
    }
}
