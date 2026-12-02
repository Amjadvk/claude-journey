// Native Metal renderer for Claude Meadow.
import Metal
import MetalKit
import QuartzCore
import simd

// ------------------------------------------------------------------ math
func perspective(fovy: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
    let y = 1 / tanf(fovy * 0.5), x = y / aspect, z = far / (near - far)
    return simd_float4x4(columns: (V4(x, 0, 0, 0), V4(0, y, 0, 0), V4(0, 0, z, -1), V4(0, 0, z * near, 0)))
}
func lookAt(_ eye: V3, _ target: V3, _ up: V3 = V3(0, 1, 0)) -> simd_float4x4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return simd_float4x4(columns: (
        V4(s.x, u.x, -f.x, 0), V4(s.y, u.y, -f.y, 0), V4(s.z, u.z, -f.z, 0),
        V4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
}
func translation(_ t: V3) -> simd_float4x4 {
    var m = matrix_identity_float4x4; m.columns.3 = V4(t, 1); return m
}
func scaling(_ s: V3) -> simd_float4x4 { simd_float4x4(diagonal: V4(s, 1)) }
func rotX(_ a: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: a, axis: V3(1, 0, 0))) }
func rotY(_ a: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: a, axis: V3(0, 1, 0))) }
func rotZ(_ a: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: a, axis: V3(0, 0, 1))) }

// ------------------------------------------------------------------ GPU structs (match Shaders.metal)
struct Frame {
    var viewProj = matrix_identity_float4x4
    var view = matrix_identity_float4x4
    var invViewProj = matrix_identity_float4x4
    var reflViewProj = matrix_identity_float4x4
    var camPos = V4(0, 0, 0, 0)
    var fog = V4(0, 0, 0, 0)
    var skyTop = V4(), skyMid = V4(), skyHorizon = V4(), horizonGlow = V4(), moonColor = V4()
    var moonDir = V4(), glowDir = V4()
    var shootA = V4(), shootB = V4()
    var lanternPos = V4(), lanternColor = V4()
    var wind = V4()
    var ground = V4(), tipA = V4(), tipB = V4(), gust = V4()
    var viewport = V4()
    var flags = V4()
}
struct Obj { var model = matrix_identity_float4x4; var legs = V4(); var eye = V4(1, 0, 0, 0); var legX = V4(); var hip = V4() }
struct Lights {
    var hemiSky = V4(), hemiGround = V4()
    var d0Dir = V4(), d0Col = V4(), d1Dir = V4(), d1Col = V4(), d2Dir = V4(), d2Col = V4()
    var pointCol = V4(), pointParams = V4()
}
struct PtUni { var color = V4(); var p = V4() }

enum Palette {
    static let skyTop = lin(0x0d1f3d), skyMid = lin(0x29507a), skyHorizon = lin(0x86aebf)
    static let horizonGlow = lin(0xd8a6a0), fog = lin(0x5d8597), moon = lin(0xf2f6ff)
    static let ground = lin(0x081a1e), tipA = lin(0x2a5f5c), tipB = lin(0x4d7a66), gust = lin(0x9fd6cf)
    static let lantern = lin(0xffb36b)
}

enum Quality: String {
    case low, med, high
    var blades: Int { switch self { case .low: 60_000; case .med: 110_000; case .high: 160_000 } }
    /// fraction of the native backing resolution we render at
    var renderScale: Double { switch self { case .low: 0.5; case .med: 0.75; case .high: 1.0 } }
}

// ------------------------------------------------------------------ simulation (camera, mascot, shooting stars)
final class Sim {
    var t: Float = 0
    var rng = Rng(0xC1A0DE)
    // mascot
    var nextBlink: Float = 2.5, blinkT: Float = -1, doubleBlink = false
    var look: Float = 0, lookTarget: Float = 0, nextLook: Float = 6
    var tilt: Float = 0, tiltTarget: Float = 0
    // shooting star
    var shootNext: Float = 25, shootStart: Float = -1
    var shootA = simd_normalize(V3(0, 0.6, -1)), shootB = simd_normalize(V3(0.3, 0.45, -1)), shootT: Float = -1

    init() { shootNext = 25 + rng.next() * 30 }

    func step(_ dt: Float) {
        t += dt
        if t > nextBlink && blinkT < 0 { blinkT = 0; doubleBlink = rng.next() < 0.25 }
        if blinkT >= 0 {
            blinkT += dt
            if blinkT / 0.16 >= 1 {
                if doubleBlink { doubleBlink = false; blinkT = -1; nextBlink = t + 0.12 }
                else { blinkT = -1; nextBlink = t + 2.5 + rng.next() * 4.5 }
            }
        }
        if t > nextLook {
            let r = rng.next()
            lookTarget = r < 0.45 ? 0 : r < 0.7 ? -0.55 : r < 0.88 ? 0.35 : -0.9
            tiltTarget = (rng.next() - 0.5) * 0.12
            nextLook = t + 6 + rng.next() * 9
        }
        let ease = 1 - expf(-dt * 1.4)
        look += (lookTarget - look) * ease
        tilt += (tiltTarget - tilt) * ease

        if shootStart < 0 && t > shootNext {
            let yaw = (rng.next() - 0.5) * 1.6, pitch = 0.35 + rng.next() * 0.35
            let dir: Float = rng.next() < 0.5 ? 1 : -1
            shootA = simd_normalize(V3(sinf(yaw), pitch, -cosf(yaw)))
            shootB = simd_normalize(V3(sinf(yaw + dir * 0.35), pitch - 0.16, -cosf(yaw + dir * 0.35)))
            shootStart = t
        }
        if shootStart >= 0 {
            shootT = (t - shootStart) / 1.4
            if shootT >= 1 { shootStart = -1; shootT = -1; shootNext = t + 40 + rng.next() * 70 }
        }
    }
    var eyeScale: Float {
        guard blinkT >= 0 else { return 1 }
        let k = blinkT / 0.16
        return k < 1 ? max(0.08, abs(1 - 2 * k)) : 1
    }
}

// ------------------------------------------------------------------ renderer
final class Renderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    static let colorFormat: MTLPixelFormat = .bgra8Unorm_srgb
    static let depthFormat: MTLPixelFormat = .depth32Float
    static let samples = 4

    private var skyPSO, ridgePSO, terrainPSO, waterPSO, grassPSO, litPSO, ptPSO, mistPSO: MTLRenderPipelineState!
    private var reflSkyPSO, reflRidgePSO: MTLRenderPipelineState!
    private var depthWrite, depthRead, depthOff: MTLDepthStencilState!

    private var terrainVB, terrainIB, ridgeVB, ridgeIB, bladeVB, bladeIB, grassIB_inst: MTLBuffer!
    private var mascotVB, mascotIB, rockVB, rockIB, lanternVB, lanternIB, waterVB, mistVB, haloVB, fireflyVB, moteVB: MTLBuffer!
    private var counts: [String: Int] = [:]
    private var grassCount = 0
    private var lights = Lights()

    let quality: Quality
    var reflectionsEnabled = true
    private var reflTex: MTLTexture?

    init?(device: MTLDevice, quality: Quality) {
        self.device = device
        self.quality = quality
        guard let q = device.makeCommandQueue() else { return nil }
        queue = q
        do { try buildPipelines() } catch { NSLog("Meadow: pipeline error \(error)"); return nil }
        buildGeometry()
        buildLights()
    }

    private func buildPipelines() throws {
        guard let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else {
            throw NSError(domain: "Meadow", code: 1, userInfo: [NSLocalizedDescriptionKey: "Shaders.metal missing"])
        }
        let src = try String(contentsOf: url, encoding: .utf8)
        let lib = try device.makeLibrary(source: src, options: nil)
        func pso(_ vs: String, _ fs: String, additive: Bool = false, premultiplied: Bool = false, samples: Int = Renderer.samples, depth: Bool = true) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vs)
            d.fragmentFunction = lib.makeFunction(name: fs)
            d.colorAttachments[0].pixelFormat = Renderer.colorFormat
            if depth { d.depthAttachmentPixelFormat = Renderer.depthFormat }
            d.rasterSampleCount = samples
            if additive {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            }
            if premultiplied {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        skyPSO = try pso("sky_vs", "sky_fs")
        ridgePSO = try pso("ridge_vs", "ridge_fs")
        terrainPSO = try pso("terrain_vs", "terrain_fs")
        waterPSO = try pso("water_vs", "water_fs")
        grassPSO = try pso("grass_vs", "grass_fs")
        litPSO = try pso("lit_vs", "lit_fs")
        ptPSO = try pso("pt_vs", "pt_fs", additive: true)
        mistPSO = try pso("mist_vs", "mist_fs", premultiplied: true)
        reflSkyPSO = try pso("sky_vs", "sky_fs", samples: 1, depth: false)
        reflRidgePSO = try pso("ridge_vs", "ridge_fs", samples: 1, depth: false)

        func ds(_ cmp: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = cmp; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        depthWrite = ds(.lessEqual, true)
        depthRead = ds(.lessEqual, false)
        depthOff = ds(.always, false)
    }

    private func buf<T>(_ a: [T]) -> MTLBuffer {
        a.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared)! }
    }

    private func buildGeometry() {
        var rng = Rng(0x5EED_CAFE)
        let terrain = buildTerrain(); terrainVB = buf(terrain.verts); terrainIB = buf(terrain.idx); counts["terrain"] = terrain.idx.count
        let ridges = buildRidges(); ridgeVB = buf(ridges.verts); ridgeIB = buf(ridges.idx); counts["ridge"] = ridges.idx.count
        let blade = buildBlade(); bladeVB = buf(blade.verts); bladeIB = buf(blade.idx); counts["blade"] = blade.idx.count
        let grass = buildGrass(count: quality.blades, rng: &rng); grassIB_inst = buf(grass); grassCount = grass.count
        let mascot = buildMascot(); mascotVB = buf(mascot.verts); mascotIB = buf(mascot.idx); counts["mascot"] = mascot.idx.count
        let rock = buildRock(); rockVB = buf(rock.verts); rockIB = buf(rock.idx); counts["rock"] = rock.idx.count
        let lantern = buildLantern(); lanternVB = buf(lantern.verts); lanternIB = buf(lantern.idx); counts["lantern"] = lantern.idx.count
        waterVB = buf(buildWater())
        mistVB = buf(buildMist())
        haloVB = buf([V4(World.lanternPos + V3(0, 0.13, 0), 0)])
        fireflyVB = buf(buildFireflies(rng: &rng)); counts["firefly"] = 46
        moteVB = buf(buildMotes(rng: &rng)); counts["mote"] = 260
    }

    private func buildLights() {
        func dir(_ v: V3) -> V4 { V4(simd_normalize(v), 0) }
        func col(_ hex: UInt32, _ i: Float) -> V4 { let c = lin(hex); return V4(c.x * i, c.y * i, c.z * i, 0) }
        lights.hemiSky = col(0x9cc3dc, 1.35)
        lights.hemiGround = col(0x1a2f33, 1.35)
        lights.d0Dir = dir(World.moonDir); lights.d0Col = col(0xcfe0ff, 1.3)
        lights.d1Dir = dir(V3(-4, 3, -6)); lights.d1Col = col(0x8fd0ff, 0.9)
        lights.d2Dir = dir(V3(2, 3, 8)); lights.d2Col = col(0xffe2d0, 1.1)
        var pc = col(0xffb36b, 2.2); pc.w = 6
        lights.pointCol = pc
        lights.pointParams = V4(1.6, 0, 0, 0)
    }

    // -------------------------------------------------------------- frame
    func makeFrame(sim: Sim, size: CGSize) -> Frame {
        let t = sim.t
        var F = Frame()
        let aspect = Float(size.width / max(size.height, 1))
        let fov: Float = (aspect < 1.4 ? 46 : 38) * .pi / 180
        let camBase = V3(0.4, 2.25, 9.6), target = V3(-0.5, 0.75, -8)
        let cam = V3(camBase.x + sinf(t * 0.045) * 0.22, camBase.y + sinf(t * 0.07) * 0.05, camBase.z + sinf(t * 0.03) * 0.15)
        let proj = perspective(fovy: fov, aspect: aspect, near: 0.1, far: 1200)
        let view = lookAt(cam, target)
        F.view = view
        F.viewProj = proj * view
        // sky reconstructs rays from the inverse without translation precision issues
        F.invViewProj = F.viewProj.inverse
        // mirrored camera about the water plane
        let wy = World.waterY
        let mcam = V3(cam.x, 2 * wy - cam.y, cam.z), mtarget = V3(target.x, 2 * wy - target.y, target.z)
        F.reflViewProj = proj * lookAt(mcam, mtarget)

        F.camPos = V4(cam, t)
        F.fog = V4(Palette.fog.x, Palette.fog.y, Palette.fog.z, World.fogDensity)
        F.skyTop = Palette.skyTop; F.skyMid = Palette.skyMid; F.skyHorizon = Palette.skyHorizon
        F.horizonGlow = Palette.horizonGlow; F.moonColor = Palette.moon
        F.moonDir = V4(World.moonDir, 0); F.glowDir = V4(World.glowDir, 0)
        F.shootA = V4(sim.shootA, sim.shootT); F.shootB = V4(sim.shootB, 0)
        let flick = 1 + sinf(t * 7.3) * 0.03 + sinf(t * 13.1) * 0.02
        F.lanternPos = V4(World.lanternPos + V3(0, 0.15, 0), flick)
        F.lanternColor = Palette.lantern
        let mp = World.mascotPos
        F.wind = V4(World.windDir.x, World.windDir.y, mp.x, mp.z)
        F.ground = Palette.ground; F.tipA = Palette.tipA; F.tipB = Palette.tipB; F.gust = Palette.gust
        F.viewport = V4(Float(size.width), Float(size.height), Float(size.height) / 1000, wy)
        F.flags = V4(0, reflectionsEnabled ? 1 : 0, 0, 0)
        return F
    }

    private func mascotObj(sim: Sim) -> Obj {
        let t = sim.t
        let br = sinf(t * 1.25)
        let body = rotX(-0.05 + sinf(t * 0.45) * 0.015) * rotY(sim.look * 0.28) * rotZ(sim.tilt + sinf(t * 0.6) * 0.012)
            * scaling(V3(1 - br * 0.008, 1 + br * 0.018, 1 - br * 0.008))
        let group = translation(World.mascotPos) * rotY(World.mascotYaw) * scaling(V3(repeating: World.mascotScale))
        var o = Obj()
        o.model = group * body
        var legs = V4()
        for i in 0..<4 { legs[i] = -0.35 + sinf(t * 1.15 + Float(i) * 1.7) * 0.22 }
        o.legs = legs
        o.eye = V4(sim.eyeScale, -sim.look * 0.045, MascotDims.eyeY, 0)
        o.legX = V4(MascotDims.legX[0], MascotDims.legX[1], MascotDims.legX[2], MascotDims.legX[3])
        o.hip = V4(MascotDims.hipY, MascotDims.hipZ, 0, 0)
        return o
    }

    private func ensureReflection(width: Int, height: Int) -> MTLTexture? {
        let w = max(64, width / 4), h = max(64, height / 4)
        if let t = reflTex, t.width == w, t.height == h { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.colorFormat, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        reflTex = device.makeTexture(descriptor: d)
        return reflTex
    }

    /// Encode a full frame. `pass` must have an MSAA colour + depth attachment resolving to the target.
    func encode(cmd: MTLCommandBuffer, pass: MTLRenderPassDescriptor, sim: Sim, size: CGSize) {
        var F = makeFrame(sim: sim, size: size)

        // reflection pre-pass: sky + mountains from the mirrored camera, quarter res
        var refl: MTLTexture? = nil
        if reflectionsEnabled, let rt = ensureReflection(width: Int(size.width), height: Int(size.height)) {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = rt
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                var RF = F
                RF.flags.x = 1
                // sky in the mirror: rays reconstructed from the mirrored camera
                RF.invViewProj = F.reflViewProj.inverse
                RF.camPos = V4(F.camPos.x, 2 * World.waterY - F.camPos.y, F.camPos.z, F.camPos.w)
                e.setRenderPipelineState(reflSkyPSO)
                e.setFragmentBytes(&RF, length: MemoryLayout<Frame>.stride, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.setRenderPipelineState(reflRidgePSO)
                e.setCullMode(.none)
                e.setVertexBuffer(ridgeVB, offset: 0, index: 0)
                e.setVertexBytes(&RF, length: MemoryLayout<Frame>.stride, index: 1)
                e.setFragmentBytes(&RF, length: MemoryLayout<Frame>.stride, index: 0)
                e.drawIndexedPrimitives(type: .triangle, indexCount: counts["ridge"]!, indexType: .uint32, indexBuffer: ridgeIB, indexBufferOffset: 0)
                e.endEncoding()
                refl = rt
            }
        }
        if refl == nil { F.flags.y = 0 }

        guard let e = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        let fsize = MemoryLayout<Frame>.stride
        e.setCullMode(.none)

        // sky
        e.setDepthStencilState(depthOff)
        e.setRenderPipelineState(skyPSO)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        e.setDepthStencilState(depthWrite)
        // ridges
        e.setRenderPipelineState(ridgePSO)
        e.setVertexBuffer(ridgeVB, offset: 0, index: 0)
        e.setVertexBytes(&F, length: fsize, index: 1)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["ridge"]!, indexType: .uint32, indexBuffer: ridgeIB, indexBufferOffset: 0)

        // lit objects first (they occlude a lot of grass)
        e.setRenderPipelineState(litPSO)
        e.setVertexBytes(&F, length: fsize, index: 1)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.setFragmentBytes(&lights, length: MemoryLayout<Lights>.stride, index: 1)
        var mo = mascotObj(sim: sim)
        e.setVertexBuffer(mascotVB, offset: 0, index: 0)
        e.setVertexBytes(&mo, length: MemoryLayout<Obj>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["mascot"]!, indexType: .uint32, indexBuffer: mascotIB, indexBufferOffset: 0)
        var ident = Obj()
        e.setVertexBytes(&ident, length: MemoryLayout<Obj>.stride, index: 2)
        e.setVertexBuffer(rockVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["rock"]!, indexType: .uint32, indexBuffer: rockIB, indexBufferOffset: 0)
        e.setVertexBuffer(lanternVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["lantern"]!, indexType: .uint32, indexBuffer: lanternIB, indexBufferOffset: 0)

        // grass
        e.setRenderPipelineState(grassPSO)
        e.setVertexBuffer(bladeVB, offset: 0, index: 0)
        e.setVertexBuffer(grassIB_inst, offset: 0, index: 1)
        e.setVertexBytes(&F, length: fsize, index: 2)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["blade"]!, indexType: .uint32, indexBuffer: bladeIB, indexBufferOffset: 0, instanceCount: grassCount)

        // terrain
        e.setRenderPipelineState(terrainPSO)
        e.setVertexBuffer(terrainVB, offset: 0, index: 0)
        e.setVertexBytes(&F, length: fsize, index: 1)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: counts["terrain"]!, indexType: .uint32, indexBuffer: terrainIB, indexBufferOffset: 0)

        // water
        e.setRenderPipelineState(waterPSO)
        e.setVertexBuffer(waterVB, offset: 0, index: 0)
        e.setVertexBytes(&F, length: fsize, index: 1)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        if let r = refl { e.setFragmentTexture(r, index: 0) }
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // drifting mist over the lake
        e.setDepthStencilState(depthRead)
        e.setRenderPipelineState(mistPSO)
        e.setVertexBuffer(mistVB, offset: 0, index: 0)
        e.setVertexBytes(&F, length: fsize, index: 1)
        e.setFragmentBytes(&F, length: fsize, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // particles
        e.setRenderPipelineState(ptPSO)
        e.setVertexBytes(&F, length: fsize, index: 1)
        var fu = PtUni(color: lin(0xe9ffb0), p: V4(160, 0.22, 0, 0))
        e.setVertexBuffer(fireflyVB, offset: 0, index: 0)
        e.setVertexBytes(&fu, length: MemoryLayout<PtUni>.stride, index: 2)
        e.setFragmentBytes(&fu, length: MemoryLayout<PtUni>.stride, index: 0)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: counts["firefly"]!)
        var mu = PtUni(color: lin(0xbfe3ff), p: V4(16, 1.0, 1, 0))
        e.setVertexBuffer(moteVB, offset: 0, index: 0)
        e.setVertexBytes(&mu, length: MemoryLayout<PtUni>.stride, index: 2)
        e.setFragmentBytes(&mu, length: MemoryLayout<PtUni>.stride, index: 0)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: counts["mote"]!)
        // lantern halo
        let lc = Palette.lantern
        var hu = PtUni(color: V4(lc.x, lc.y, lc.z, 0.8 * F.lanternPos.w), p: V4(950, 0, 2, 0))
        e.setVertexBuffer(haloVB, offset: 0, index: 0)
        e.setVertexBytes(&hu, length: MemoryLayout<PtUni>.stride, index: 2)
        e.setFragmentBytes(&hu, length: MemoryLayout<PtUni>.stride, index: 0)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 1)

        e.endEncoding()
    }
}

// ------------------------------------------------------------------ MTKView driver
final class MeadowView: MTKView, MTKViewDelegate {
    let renderer: Renderer
    let sim = Sim()
    private var last = CACurrentMediaTime()
    var renderScale: Double
    static let logging = ProcessInfo.processInfo.environment["MEADOW_LOG"] != nil
    private var statFrames = 0, statGPU = 0.0, statClock = CACurrentMediaTime()

    init(frame: CGRect, renderer: Renderer, fps: Int) {
        self.renderer = renderer
        self.renderScale = renderer.quality.renderScale
        super.init(frame: frame, device: renderer.device)
        colorPixelFormat = Renderer.colorFormat
        depthStencilPixelFormat = Renderer.depthFormat
        depthStencilStorageMode = .memoryless
        sampleCount = Renderer.samples
        preferredFramesPerSecond = fps
        autoResizeDrawable = false
        framebufferOnly = true
        clearColor = MTLClearColor(red: 0.1, green: 0.2, blue: 0.25, alpha: 1)
        delegate = self
        // skip ahead so the first frame isn't the very start of every animation
        for _ in 0..<(12 * 30) { sim.step(1.0 / 30) }
        updateDrawableSize()
    }
    required init(coder: NSCoder) { fatalError() }

    func updateDrawableSize() {
        let scale = (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) * renderScale
        drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateDrawableSize() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); updateDrawableSize() }

    func resetClock() { last = CACurrentMediaTime() }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(now - last, 0.1))
        last = now
        sim.step(dt)
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cmd = renderer.queue.makeCommandBuffer() else { return }
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        renderer.encode(cmd: cmd, pass: pass, sim: sim, size: drawableSize)
        if MeadowView.logging {
            cmd.addCompletedHandler { [weak self] c in
                guard let self else { return }
                let gpu = c.gpuEndTime - c.gpuStartTime
                DispatchQueue.main.async { self.statFrames += 1; self.statGPU += gpu }
            }
            if now - statClock > 5 {
                let n = max(statFrames, 1)
                FileHandle.standardError.write("frames \(statFrames) in 5s, avg GPU \(String(format: "%.2f", statGPU / Double(n) * 1000)) ms, drawable \(Int(drawableSize.width))x\(Int(drawableSize.height))\n".data(using: .utf8)!)
                statFrames = 0; statGPU = 0; statClock = now
            }
        }
        cmd.present(drawable)
        cmd.commit()
    }
}

// ------------------------------------------------------------------ offscreen snapshot (for testing)
import AppKit
import ImageIO
import UniformTypeIdentifiers

func renderSnapshot(time: Float, width: Int, height: Int, quality: Quality, reflections: Bool, out: String) -> Bool {
    guard let dev = MTLCreateSystemDefaultDevice(), let r = Renderer(device: dev, quality: quality) else { return false }
    r.reflectionsEnabled = reflections
    let sim = Sim()
    var acc: Float = 0
    while acc < time { sim.step(1.0 / 30); acc += 1.0 / 30 }

    func tex(_ fmt: MTLPixelFormat, _ samples: Int, _ usage: MTLTextureUsage, _ mode: MTLStorageMode) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
        d.textureType = samples > 1 ? .type2DMultisample : .type2D
        d.sampleCount = samples; d.usage = usage; d.storageMode = mode
        return dev.makeTexture(descriptor: d)!
    }
    let msaa = tex(Renderer.colorFormat, Renderer.samples, .renderTarget, .private)
    let depth = tex(Renderer.depthFormat, Renderer.samples, .renderTarget, .private)
    let resolve = tex(Renderer.colorFormat, 1, [.renderTarget, .shaderRead], .shared)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = msaa
    pass.colorAttachments[0].resolveTexture = resolve
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .multisampleResolve
    pass.depthAttachment.texture = depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    pass.depthAttachment.storeAction = .dontCare
    var times: [Double] = []
    for i in 0..<12 {  // a few warm-up frames, then time the rest
        let cmd = r.queue.makeCommandBuffer()!
        r.encode(cmd: cmd, pass: pass, sim: sim, size: CGSize(width: width, height: height))
        cmd.commit(); cmd.waitUntilCompleted()
        if let err = cmd.error { print("GPU error:", err); return false }
        if i >= 4 { times.append(cmd.gpuEndTime - cmd.gpuStartTime) }
        if i < 11 { sim.step(1.0 / 60) }
    }
    print(String(format: "GPU frame time %dx%d %@: avg %.2f ms, max %.2f ms", width, height, quality.rawValue, times.reduce(0, +) / Double(times.count) * 1000, (times.max() ?? 0) * 1000))

    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    resolve.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: info.rawValue),
          let img = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(dest, img, nil)
    return CGImageDestinationFinalize(dest)
}
