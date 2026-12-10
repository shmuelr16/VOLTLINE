import MetalKit
import simd
import VoltlineCore

/// Custom Metal renderer: HDR forward pass with planar floor reflections, energy walls,
/// GPU data rain, bloom chain and a composite pass (speed blur, chroma, ACES, vignette).
final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private(set) var library: MTLLibrary!

    private var litPipe: MTLRenderPipelineState!
    private var holoPipe: MTLRenderPipelineState!
    private var litMorphPipe: MTLRenderPipelineState!
    private var glassPipe: MTLRenderPipelineState!
    private struct VehicleMeshes { var body, rider, head, glass, wheel: Mesh? }
    private var vehicleMeshes: [String: VehicleMeshes] = [:]
    private var signPipe: MTLRenderPipelineState!
    private var floorPipe: MTLRenderPipelineState!
    private var trailPipe: MTLRenderPipelineState!
    private var particlePipe: MTLRenderPipelineState!
    private var rainPipe: MTLRenderPipelineState!
    private var skyPipe: MTLRenderPipelineState!
    private var prefilterPipe: MTLRenderPipelineState!
    private var downPipe: MTLRenderPipelineState!
    private var upPipe: MTLRenderPipelineState!
    private var compositePipes: [MTLPixelFormat: MTLRenderPipelineState] = [:]

    private var depthWrite: MTLDepthStencilState!
    private var depthRead: MTLDepthStencilState!
    private var depthSky: MTLDepthStencilState!
    private var depthNone: MTLDepthStencilState!
    private var linearClamp: MTLSamplerState!
    private var linearRepeat: MTLSamplerState!

    private(set) var meshes: [MeshKind: Mesh] = [:]
    private(set) var signAtlas: MTLTexture?

    private var hdr: MTLTexture?
    private var depth: MTLTexture?
    private var refl: MTLTexture?
    private var reflDepth: MTLTexture?
    private var bloom: [MTLTexture] = []
    private var targetSize = (0, 0)
    private var targetPreset: GraphicsPreset?

    private let maxInflight = 3
    private let inflight: DispatchSemaphore
    private var ring = 0
    private var instanceBuffers: [MTLBuffer] = []
    private var trailBuffers: [MTLBuffer] = []
    private var particleBuffers: [MTLBuffer] = []
    private let instanceCapacity = 24_000
    private let trailCapacity = 160_000
    private let particleCapacity = 20_000

    var preset: GraphicsPreset = .medium
    /// Internal HDR resolution relative to the output texture. The live view scales its drawable
    /// instead (see GameMTKView.drawableScale), so this stays 1 there.
    var internalScale: Float = 1
    var motionBlurEnabled = true
    let outputFormat: MTLPixelFormat = .bgra8Unorm

    /// Called once per displayed frame with the frame delta; returns what to draw.
    var frameProvider: ((Float) -> RenderFrame?)?
    private var lastTime = CACurrentMediaTime()
    private(set) var fps: Float = 60
    var gpuError: String?
    /// GPU execution time of the last offscreen frame (seconds).
    private(set) var lastGPUTime: Double = 0

    init?(device: MTLDevice) {
        self.device = device
        guard let q = device.makeCommandQueue() else { return nil }
        queue = q
        inflight = DispatchSemaphore(value: maxInflight)
        super.init()
        do {
            try buildPipelines()
        } catch {
            NSLog("VOLTLINE shader build failed: \(error)")
            gpuError = "\(error)"
            return nil
        }
        buildMeshes()
        signAtlas = TextureFactory.makeAtlas(device: device)
        for _ in 0..<maxInflight {
            instanceBuffers.append(device.makeBuffer(length: MemoryLayout<InstanceData>.stride * instanceCapacity, options: .storageModeShared)!)
            trailBuffers.append(device.makeBuffer(length: MemoryLayout<TrailVertex>.stride * trailCapacity, options: .storageModeShared)!)
            particleBuffers.append(device.makeBuffer(length: MemoryLayout<ParticleGPU>.stride * particleCapacity, options: .storageModeShared)!)
        }
    }

    // MARK: Setup

    private func buildPipelines() throws {
        let opts = MTLCompileOptions()
        opts.fastMathEnabled = true
        library = try device.makeLibrary(source: shaderSource, options: opts)

        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float3; vd.attributes[1].offset = 16; vd.attributes[1].bufferIndex = 0
        vd.attributes[2].format = .float3; vd.attributes[2].offset = 32; vd.attributes[2].bufferIndex = 0
        vd.attributes[3].format = .float; vd.attributes[3].offset = 48; vd.attributes[3].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<MeshVertex>.stride

        func make(_ vs: String, _ fs: String, vertexDesc: MTLVertexDescriptor? = nil, blend: Int = 0,
                  color: MTLPixelFormat = .rgba16Float, depthFmt: MTLPixelFormat = .depth32Float) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vs)
            d.fragmentFunction = library.makeFunction(name: fs)
            d.vertexDescriptor = vertexDesc
            d.colorAttachments[0].pixelFormat = color
            d.depthAttachmentPixelFormat = depthFmt
            let ca = d.colorAttachments[0]!
            switch blend {
            case 1: // premultiplied-ish emissive wall
                ca.isBlendingEnabled = true
                ca.rgbBlendOperation = .add
                ca.alphaBlendOperation = .add
                ca.sourceRGBBlendFactor = .one
                ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
                ca.sourceAlphaBlendFactor = .one
                ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            case 2: // additive
                ca.isBlendingEnabled = true
                ca.rgbBlendOperation = .add
                ca.alphaBlendOperation = .add
                ca.sourceRGBBlendFactor = .one
                ca.destinationRGBBlendFactor = .one
                ca.sourceAlphaBlendFactor = .one
                ca.destinationAlphaBlendFactor = .one
            default: break
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }

        litPipe = try make("lit_vs", "lit_fs", vertexDesc: vd)
        holoPipe = try make("lit_vs", "holo_fs", vertexDesc: vd, blend: 2)
        litMorphPipe = try make("lit_morph_vs", "lit_fs", vertexDesc: vd)
        glassPipe = try make("lit_vs", "glass_fs", vertexDesc: vd, blend: 1)
        signPipe = try make("lit_vs", "sign_fs", vertexDesc: vd, blend: 2)
        floorPipe = try make("floor_vs", "floor_fs")
        trailPipe = try make("trail_vs", "trail_fs", blend: 1)
        particlePipe = try make("particle_vs", "particle_fs", blend: 2)
        rainPipe = try make("rain_vs", "rain_fs", blend: 2)
        skyPipe = try make("sky_vs", "sky_fs")
        prefilterPipe = try make("fs_vs", "bloom_prefilter_fs", depthFmt: .invalid)
        downPipe = try make("fs_vs", "bloom_down_fs", depthFmt: .invalid)
        upPipe = try make("fs_vs", "bloom_up_fs", blend: 2, depthFmt: .invalid)
        compositePipes[.bgra8Unorm] = try make("fs_vs", "composite_fs", color: .bgra8Unorm, depthFmt: .invalid)

        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .less
        dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .less
        dr.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: dr)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual
        ds.isDepthWriteEnabled = false
        depthSky = device.makeDepthStencilState(descriptor: ds)
        let dn = MTLDepthStencilDescriptor()
        dn.depthCompareFunction = .always
        dn.isDepthWriteEnabled = false
        depthNone = device.makeDepthStencilState(descriptor: dn)

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        linearClamp = device.makeSamplerState(descriptor: sd)
        sd.mipFilter = .linear
        sd.sAddressMode = .repeat; sd.tAddressMode = .repeat
        linearRepeat = device.makeSamplerState(descriptor: sd)
    }

    private func buildMeshes() {
        func add(_ k: MeshKind, _ b: MeshBuilder) { meshes[k] = Mesh(device: device, builder: b, label: "\(k)") }
        let dark = Vec3(0.02, 0.022, 0.03)
        var b = MeshBuilder(); b.box(.identity, color: dark, glow: 0); add(.cube, b)
        b = MeshBuilder(); b.box(.identity, color: Vec3(1, 1, 1), glow: 1); add(.glowCube, b)
        b = MeshBuilder(); b.wedge(.identity, color: dark, glow: 0); add(.wedge, b)
        b = MeshBuilder(); b.tetra(Mat4.scale(Vec3(0.5, 0.5, 0.5)), color: Vec3(0.1, 0.1, 0.1), glow: 1); add(.shard, b)
        b = MeshBuilder(); b.octahedron(.identity, color: Vec3(1, 1, 1), glow: 1); add(.cell, b)
        b = MeshBuilder(); b.uvQuad(); add(.quad, b)
        b = MeshBuilder(); b.torusZ(.identity, major: 1, minor: 0.05, segU: 64, segV: 8, color: Vec3(1, 1, 1), glow: 1); add(.ring, b)
        b = MeshBuilder()
        b.cylinderZ(Mat4.translation(Vec3(0, 0.5, 0)) * Mat4.rotationX(.pi / 2), segments: 32, color: dark, glow: 0)
        add(.cylinderY, b)
        for spec in BikeCatalog.all {
            let parts = VehicleDesign.design(for: spec.id).build()
            vehicleMeshes[spec.id] = VehicleMeshes(
                body: Mesh(device: device, builder: parts.body, label: "\(spec.id).body"),
                rider: Mesh(device: device, poses: parts.riders, label: "\(spec.id).rider"),
                head: Mesh(device: device, poses: parts.heads, label: "\(spec.id).head"),
                glass: Mesh(device: device, builder: parts.glass, label: "\(spec.id).glass"),
                wheel: Mesh(device: device, builder: parts.wheel, label: "\(spec.id).wheel"))
        }
        b = MeshBuilder()
        b.cylinderZ(Mat4.translation(Vec3(0, -0.15, 0)) * Mat4.rotationX(.pi / 2) * Mat4.scale(Vec3(1, 1, 0.3)),
                    segments: 64, color: Vec3(0.03, 0.035, 0.045), glow: 0)
        b.torusZ(Mat4.translation(Vec3(0, 0.0, 0)) * Mat4.rotationX(.pi / 2), major: 1.0, minor: 0.025, segU: 96, segV: 6,
                 color: Vec3(1, 1, 1), glow: 1)
        b.torusZ(Mat4.translation(Vec3(0, 0.0, 0)) * Mat4.rotationX(.pi / 2), major: 0.8, minor: 0.012, segU: 96, segV: 6,
                 color: Vec3(1, 1, 1), glow: 0.6)
        add(.platform, b)
    }

    // MARK: Targets

    private func ensureTargets(width: Int, height: Int) {
        let w = max(16, Int(Float(width) * internalScale))
        let h = max(16, Int(Float(height) * internalScale))
        if hdr != nil && targetSize == (w, h) && targetPreset == preset { return }
        targetSize = (w, h)
        targetPreset = preset
        func tex(_ w: Int, _ h: Int, _ fmt: MTLPixelFormat, _ label: String) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            let t = device.makeTexture(descriptor: d)
            t?.label = label
            return t
        }
        hdr = tex(w, h, .rgba16Float, "hdr")
        depth = tex(w, h, .depth32Float, "depth")
        let rw = max(8, Int(Float(w) * preset.reflectionScale))
        let rh = max(8, Int(Float(h) * preset.reflectionScale))
        refl = tex(rw, rh, .rgba16Float, "refl")
        reflDepth = tex(rw, rh, .depth32Float, "reflDepth")
        bloom = []
        var bw = w / 2, bh = h / 2
        for i in 0..<preset.bloomLevels {
            if let t = tex(max(4, bw), max(4, bh), .rgba16Float, "bloom\(i)") { bloom.append(t) }
            bw /= 2; bh /= 2
        }
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, max(0.0005, now - lastTime)))
        lastTime = now
        fps = fps * 0.95 + (1 / dt) * 0.05
        guard let frame = frameProvider?(dt) else { return }
        inflight.wait()
        guard let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer() else {
            inflight.signal()
            return
        }
        let sem = inflight
        cb.addCompletedHandler { [weak self] buf in
            if let e = buf.error { self?.gpuError = "\(e)" }
            sem.signal()
        }
        encode(frame: frame, commandBuffer: cb, output: drawable.texture)
        cb.present(drawable)
        cb.commit()
    }

    /// Renders one frame into an arbitrary BGRA texture (used for screenshots / self test).
    func renderOffscreen(frame: RenderFrame, output: MTLTexture) {
        inflight.wait()
        guard let cb = queue.makeCommandBuffer() else { inflight.signal(); return }
        encode(frame: frame, commandBuffer: cb, output: output)
        cb.commit()
        cb.waitUntilCompleted()
        lastGPUTime = cb.gpuEndTime - cb.gpuStartTime
        if let e = cb.error { gpuError = "\(e)" }
        inflight.signal()
    }

    // MARK: Encoding

    private func uniforms(for v: CameraView, frame: RenderFrame, env: Environment?, w: Int, h: Int, reflection: Bool) -> FrameUniforms {
        var u = FrameUniforms()
        let vpW = Float(w) * v.viewport.z, vpH = Float(h) * v.viewport.w
        let aspect = vpW / max(1, vpH)
        let proj = Mat4.perspective(fovY: v.fov, aspect: aspect, near: 0.15, far: 3200)
        let view = Mat4.lookAt(eye: v.eye, target: v.target, up: v.up)
        var vp = proj * view
        if reflection { vp = vp * Mat4.scale(Vec3(1, -1, 1)) }
        u.viewProj = vp
        u.invViewProj = vp.inverse
        u.arenaModel = frame.arenaModel
        u.invArenaModel = frame.arenaModel.inverse
        u.cameraPos = V4(v.eye.x, v.eye.y, v.eye.z, frame.time)
        u.params = V4(reflection ? 1 : 0, 0, frame.arenaHalf, frame.arenaCircle ? 1 : 0)
        let fog = env?.fogColor ?? Vec3(0.02, 0.035, 0.06)
        u.fogColor = V4(fog.x, fog.y, fog.z, env?.fogDensity ?? 0.0016)
        let ld = env?.lightDir ?? Vec3(0.3, 0.8, 0.3)
        u.lightDir = V4(ld.x, ld.y, ld.z, 0)
        let gc = env?.gridColor ?? Vec3(0, 0.6, 1)
        u.gridColor = V4(gc.x, gc.y, gc.z, env?.gridIntensity ?? 1)
        u.targetSize = V4(Float(w), Float(h), 1 / Float(w), 1 / Float(h))
        u.arenaInfo = V4(frame.arenaHalf, frame.hasArena ? 1 : 0, 0, 0)
        let fwd = simd_normalize(v.target - v.eye)
        var right = simd_cross(fwd, v.up)
        if simd_length_squared(right) < 1e-6 { right = Vec3(1, 0, 0) }
        right = simd_normalize(right)
        let up = simd_cross(right, fwd)
        u.camRight = V4(right.x, right.y, right.z, 0)
        u.camUp = V4(up.x, up.y, up.z, 0)
        // Lights nearest to this camera
        let sorted = frame.lights.count <= 8 ? frame.lights : frame.lights.sorted {
            simd_distance_squared($0.0, v.eye) < simd_distance_squared($1.0, v.eye)
        }
        let n = min(8, sorted.count)
        for i in 0..<n {
            let l = sorted[i]
            u.setLight(i, pos: V4(l.0.x, l.0.y, l.0.z, l.1), color: V4(l.2.x, l.2.y, l.2.z, 0))
        }
        u.misc = V4(Float(n), frame.rainAlpha, 0, 0)
        return u
    }

    private func encode(frame: RenderFrame, commandBuffer cb: MTLCommandBuffer, output: MTLTexture) {
        ensureTargets(width: output.width, height: output.height)
        guard let hdr = hdr, let depth = depth, let refl = refl, let reflDepth = reflDepth else { return }
        ring = (ring + 1) % maxInflight
        let instBuf = instanceBuffers[ring]
        let trailBuf = trailBuffers[ring]
        let partBuf = particleBuffers[ring]
        let env = frame.environment

        // Upload dynamic instances
        var offsets: [(MeshKind, Int, Int)] = []
        var cursor = 0
        let instPtr = instBuf.contents().bindMemory(to: InstanceData.self, capacity: instanceCapacity)
        for (k, list) in frame.instances where !list.isEmpty {
            let n = min(list.count, instanceCapacity - cursor)
            if n <= 0 { break }
            list.withUnsafeBufferPointer { src in
                (instPtr + cursor).update(from: src.baseAddress!, count: n)
            }
            offsets.append((k, cursor, n))
            cursor += n
        }
        var bikeOffsets: [(BikeDraw, Int)] = []
        for b in frame.bikes where cursor + 2 + b.wheels.count <= instanceCapacity {
            let p: V4 = b.hologram ? V4(0, b.alpha, 0, 0) : V4(0, 0, 0, 0)
            let tint = V4(b.color.x, b.color.y, b.color.z, b.glow)
            instPtr[cursor] = InstanceData(model: b.model, tint: tint, params: p)
            for (k, w) in b.wheels.enumerated() {
                instPtr[cursor + 1 + k] = InstanceData(model: w, tint: tint, params: p)
            }
            // Rider slot: same model, pose weights in params.zw
            instPtr[cursor + 1 + b.wheels.count] = InstanceData(model: b.model, tint: tint,
                                                                params: V4(p.x, p.y, b.riderLean, b.surge))
            bikeOffsets.append((b, cursor))
            cursor += 2 + b.wheels.count
        }
        // Trails
        let trailPtr = trailBuf.contents().bindMemory(to: TrailVertex.self, capacity: trailCapacity)
        let arenaTrailCount = min(frame.trailVertices.count, trailCapacity)
        if arenaTrailCount > 0 {
            frame.trailVertices.withUnsafeBufferPointer { (trailPtr).update(from: $0.baseAddress!, count: arenaTrailCount) }
        }
        let worldTrailCount = min(frame.worldTrailVertices.count, trailCapacity - arenaTrailCount)
        if worldTrailCount > 0 {
            frame.worldTrailVertices.withUnsafeBufferPointer {
                (trailPtr + arenaTrailCount).update(from: $0.baseAddress!, count: worldTrailCount)
            }
        }
        let partCount = min(frame.particles.count, particleCapacity)
        if partCount > 0 {
            let pp = partBuf.contents().bindMemory(to: ParticleGPU.self, capacity: particleCapacity)
            frame.particles.withUnsafeBufferPointer { pp.update(from: $0.baseAddress!, count: partCount) }
        }

        let W = hdr.width, H = hdr.height
        let RW = refl.width, RH = refl.height
        var arenaModel = frame.arenaModel
        var identity = Mat4.identity

        func drawScene(_ enc: MTLRenderCommandEncoder, _ u: inout FrameUniforms, view v: CameraView, reflection: Bool) {
            enc.setCullMode(.none)
            enc.setVertexBytes(&u, length: MemoryLayout<FrameUniforms>.stride, index: 2)
            enc.setFragmentBytes(&u, length: MemoryLayout<FrameUniforms>.stride, index: 2)
            // Sky
            enc.setRenderPipelineState(skyPipe)
            enc.setDepthStencilState(depthSky)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            // Floor
            if !reflection {
                enc.setRenderPipelineState(floorPipe)
                enc.setDepthStencilState(depthWrite)
                enc.setFragmentTexture(refl, index: 0)
                enc.setFragmentSamplerState(linearClamp, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
            // Opaque meshes
            enc.setRenderPipelineState(litPipe)
            enc.setDepthStencilState(depthWrite)
            func drawMesh(_ k: MeshKind, buffer: MTLBuffer, offset: Int, count: Int) {
                drawMesh(meshes[k], buffer: buffer, offset: offset, count: count)
            }
            func drawMesh(_ mesh: Mesh?, buffer: MTLBuffer, offset: Int, count: Int) {
                guard let m = mesh, count > 0 else { return }
                enc.setVertexBuffer(m.vertexBuffer, offset: 0, index: 0)
                enc.setVertexBuffer(buffer, offset: offset * MemoryLayout<InstanceData>.stride, index: 1)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: m.indexCount, indexType: .uint32,
                                          indexBuffer: m.indexBuffer, indexBufferOffset: 0, instanceCount: count)
            }
            if let e = env {
                if let bb = e.buildings { drawMesh(.cube, buffer: bb, offset: 0, count: e.buildingCount) }
                for (k, buf, n) in e.props { drawMesh(k, buffer: buf, offset: 0, count: n) }
            }
            for (k, off, n) in offsets where k != .quad { drawMesh(k, buffer: instBuf, offset: off, count: n) }
            // In first person the rider's own helmet would enclose the camera; the reflection keeps it.
            let hideHead = reflection ? -1 : v.firstPerson
            func drawRiderPart(_ mesh: Mesh?, offset: Int, morph: Bool) {
                guard let m = mesh else { return }
                if morph, let mb = m.morphBuffer {
                    enc.setRenderPipelineState(litMorphPipe)
                    enc.setVertexBuffer(mb, offset: 0, index: 4)
                    var n = UInt32(m.vertexCount)
                    enc.setVertexBytes(&n, length: 4, index: 5)
                    drawMesh(m, buffer: instBuf, offset: offset, count: 1)
                    enc.setRenderPipelineState(litPipe)
                } else {
                    drawMesh(m, buffer: instBuf, offset: offset, count: 1)
                }
            }
            func drawVehicle(_ b: BikeDraw, _ off: Int, morph: Bool = true) {
                guard let vm = vehicleMeshes[b.vehicle] else { return }
                drawMesh(vm.body, buffer: instBuf, offset: off, count: 1)
                let riderSlot = off + 1 + b.wheels.count
                drawRiderPart(vm.rider, offset: riderSlot, morph: morph)
                if b.id != hideHead { drawRiderPart(vm.head, offset: riderSlot, morph: morph) }
                drawMesh(vm.wheel, buffer: instBuf, offset: off + 1, count: b.wheels.count)
            }
            for (b, off) in bikeOffsets where !b.hologram { drawVehicle(b, off) }
            // Energy walls
            enc.setRenderPipelineState(trailPipe)
            enc.setDepthStencilState(depthRead)
            if let e = env, let wb = e.arenaWalls, e.arenaWallCount > 0 {
                enc.setVertexBuffer(wb, offset: 0, index: 0)
                enc.setVertexBytes(&arenaModel, length: MemoryLayout<Mat4>.stride, index: 3)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: e.arenaWallCount)
            }
            if let e = env, let wb = e.worldWalls, e.worldWallCount > 0 {
                enc.setVertexBuffer(wb, offset: 0, index: 0)
                enc.setVertexBytes(&identity, length: MemoryLayout<Mat4>.stride, index: 3)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: e.worldWallCount)
            }
            if arenaTrailCount > 0 {
                enc.setVertexBuffer(trailBuf, offset: 0, index: 0)
                enc.setVertexBytes(&arenaModel, length: MemoryLayout<Mat4>.stride, index: 3)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: arenaTrailCount)
            }
            if worldTrailCount > 0 {
                enc.setVertexBuffer(trailBuf, offset: arenaTrailCount * MemoryLayout<TrailVertex>.stride, index: 0)
                enc.setVertexBytes(&identity, length: MemoryLayout<Mat4>.stride, index: 3)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: worldTrailCount)
            }
            // Glass canopies over the riders
            enc.setDepthStencilState(depthRead)
            enc.setRenderPipelineState(glassPipe)
            for (b, off) in bikeOffsets where !b.hologram {
                drawMesh(vehicleMeshes[b.vehicle]?.glass, buffer: instBuf, offset: off, count: 1)
            }
            // Holograms (ghost) and signs
            let ghosts = bikeOffsets.filter { $0.0.hologram }
            if !ghosts.isEmpty {
                enc.setRenderPipelineState(holoPipe)
                for (b, off) in ghosts { drawVehicle(b, off, morph: false) }
            }
            if let e = env, let sb = e.signs, e.signCount > 0, let atlas = signAtlas {
                enc.setRenderPipelineState(signPipe)
                enc.setFragmentTexture(atlas, index: 0)
                enc.setFragmentSamplerState(linearRepeat, index: 0)
                drawMesh(.quad, buffer: sb, offset: 0, count: e.signCount)
            }
            // Particles
            if partCount > 0 {
                enc.setRenderPipelineState(particlePipe)
                enc.setVertexBuffer(partBuf, offset: 0, index: 1)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: partCount)
            }
            if !reflection && frame.rainAlpha > 0.01 {
                enc.setRenderPipelineState(rainPipe)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: preset.rainCount)
            }
        }

        // Reflection passes
        for (i, v) in frame.views.enumerated() {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = refl
            rp.colorAttachments[0].loadAction = i == 0 ? .clear : .load
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            rp.colorAttachments[0].storeAction = .store
            rp.depthAttachment.texture = reflDepth
            rp.depthAttachment.loadAction = i == 0 ? .clear : .load
            rp.depthAttachment.clearDepth = 1
            rp.depthAttachment.storeAction = .dontCare
            if i > 0 { rp.depthAttachment.storeAction = .store }
            if frame.views.count > 1 && i == 0 { rp.depthAttachment.storeAction = .store }
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { continue }
            enc.label = "reflection"
            setViewport(enc, v.viewport, RW, RH)
            var u = uniforms(for: v, frame: frame, env: env, w: RW, h: RH, reflection: true)
            drawScene(enc, &u, view: v, reflection: true)
            enc.endEncoding()
        }
        // Main passes
        for (i, v) in frame.views.enumerated() {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = hdr
            rp.colorAttachments[0].loadAction = i == 0 ? .clear : .load
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            rp.colorAttachments[0].storeAction = .store
            rp.depthAttachment.texture = depth
            rp.depthAttachment.loadAction = i == 0 ? .clear : .load
            rp.depthAttachment.clearDepth = 1
            rp.depthAttachment.storeAction = frame.views.count > 1 ? .store : .dontCare
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { continue }
            enc.label = "main"
            setViewport(enc, v.viewport, W, H)
            var u = uniforms(for: v, frame: frame, env: env, w: W, h: H, reflection: false)
            drawScene(enc, &u, view: v, reflection: false)
            enc.endEncoding()
        }
        if frame.views.isEmpty {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = hdr
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].storeAction = .store
            cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
        }

        // Bloom chain
        var post = PostUniforms()
        post.params = V4(1.1, 0.6, 0.9, frame.exposure)
        if !bloom.isEmpty {
            fullscreen(cb, target: bloom[0], pipe: prefilterPipe, src: hdr, post: &post, load: false)
            if bloom.count > 1 {
                for i in 1..<bloom.count {
                    fullscreen(cb, target: bloom[i], pipe: downPipe, src: bloom[i - 1], post: &post, load: false)
                }
                for i in stride(from: bloom.count - 1, to: 0, by: -1) {
                    fullscreen(cb, target: bloom[i - 1], pipe: upPipe, src: bloom[i], post: &post, load: true)
                }
            }
        }
        // Composite
        let vps = frame.views.map { V4($0.viewport.x, $0.viewport.y, $0.viewport.z, $0.viewport.w) }
        post.vp0 = vps.first ?? V4(0, 0, 1, 1)
        post.vp1 = vps.count > 1 ? vps[1] : V4(0, 0, 0, 0)
        let b0 = motionBlurEnabled ? (frame.views.first?.blur ?? 0) : 0
        let b1 = motionBlurEnabled && frame.views.count > 1 ? frame.views[1].blur : 0
        post.blur = V4(b0, b1, Float(vps.count), frame.time)
        let chroma = frame.views.first?.chroma ?? 0
        post.fx = V4(frame.flash, frame.fade, 0.55, 0.0015 + chroma)
        post.texel = V4(1 / Float(W), 1 / Float(H), 0, 0)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = output
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: rp), let pipe = compositePipes[output.pixelFormat] ?? compositePipes[.bgra8Unorm] {
            enc.label = "composite"
            enc.setRenderPipelineState(pipe)
            enc.setFragmentTexture(hdr, index: 0)
            enc.setFragmentTexture(bloom.first ?? hdr, index: 1)
            enc.setFragmentSamplerState(linearClamp, index: 0)
            enc.setFragmentBytes(&post, length: MemoryLayout<PostUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
    }

    private func setViewport(_ enc: MTLRenderCommandEncoder, _ vp: V4, _ w: Int, _ h: Int) {
        let x = Double(vp.x) * Double(w), y = Double(vp.y) * Double(h)
        let vw = Double(vp.z) * Double(w), vh = Double(vp.w) * Double(h)
        enc.setViewport(MTLViewport(originX: x, originY: y, width: vw, height: vh, znear: 0, zfar: 1))
        let sx = Int(x.rounded()), sy = Int(y.rounded())
        let sw = min(w - sx, Int(vw.rounded())), sh = min(h - sy, Int(vh.rounded()))
        enc.setScissorRect(MTLScissorRect(x: sx, y: sy, width: max(1, sw), height: max(1, sh)))
    }

    private func fullscreen(_ cb: MTLCommandBuffer, target: MTLTexture, pipe: MTLRenderPipelineState, src: MTLTexture,
                            post: inout PostUniforms, load: Bool) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = load ? .load : .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        post.texel = V4(1 / Float(src.width), 1 / Float(src.height), 0, 0)
        enc.setRenderPipelineState(pipe)
        enc.setFragmentTexture(src, index: 0)
        enc.setFragmentSamplerState(linearClamp, index: 0)
        enc.setFragmentBytes(&post, length: MemoryLayout<PostUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }
}
