import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers
import VoltlineCore
import simd

/// Headless verification: compiles every shader and pipeline, simulates each mode with AI
/// riders, renders frames offscreen, reports timings, and optionally writes PNG screenshots.
/// Run with: VOLTLINE.app/Contents/MacOS/Voltline --selftest [--shots <dir>]
enum SelfTest {
    static func run(shotDir: String?) -> Bool {
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("FAIL: no Metal device")
            return false
        }
        print("GPU: \(device.name)")
        let t0 = CACurrentMediaTime()
        guard let renderer = Renderer(device: device) else {
            print("FAIL: renderer init")
            return false
        }
        print(String(format: "Shaders + pipelines + meshes: %.2fs", CACurrentMediaTime() - t0))
        // Window-sized output at the preset's share of a 1280x800-point Retina screen.
        let presetArg0 = ProcessInfo.processInfo.environment["VOLTLINE_PRESET"].flatMap { GraphicsPreset(rawValue: $0) } ?? .medium
        let w = Int(2560 * presetArg0.renderScale), h = Int(1540 * presetArg0.renderScale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .managed
        guard let target = device.makeTexture(descriptor: d) else { return false }
        if let dir = shotDir { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }

        var ok = true
        let presetArg = ProcessInfo.processInfo.environment["VOLTLINE_PRESET"].flatMap { GraphicsPreset(rawValue: $0) }
        renderer.preset = presetArg ?? .medium
        print("Preset: \(renderer.preset.title)")
        var envs: [String: Environment] = [:]
        func env(_ k: Environment.Kind) -> Environment {
            if let e = envs["\(k)"] { return e }
            let t = CACurrentMediaTime()
            let e = Environment.build(kind: k, device: device, preset: renderer.preset)
            print(String(format: "  env %@ built in %.2fs (%d buildings, %d signs)", "\(k)", CACurrentMediaTime() - t,
                         e.buildingCount, e.signCount))
            envs["\(k)"] = e
            return e
        }

        let frame = RenderFrame()
        let input = InputManager.shared
        let dt: Float = 1.0 / 60.0

        func renderTimed(_ name: String, _ fill: () -> Void) {
            var times: [Double] = []
            var gpu: [Double] = []
            for i in 0..<24 {
                frame.reset()
                fill()
                let t = CACurrentMediaTime()
                renderer.renderOffscreen(frame: frame, output: target)
                if i >= 4 { times.append(CACurrentMediaTime() - t); gpu.append(renderer.lastGPUTime) }
            }
            let avg = times.reduce(0, +) / Double(times.count) * 1000
            let gavg = gpu.reduce(0, +) / Double(gpu.count) * 1000
            print(String(format: "  %-22@ GPU %.1f ms, wall %.1f ms/frame (~%.0f fps)  bikes %d  trail verts %d  particles %d", name,
                         gavg, avg, 1000 / max(gavg, 0.1), frame.bikes.count, frame.trailVertices.count + frame.worldTrailVertices.count,
                         frame.particles.count))
            if let e = renderer.gpuError {
                print("FAIL: GPU error in \(name): \(e)")
                ok = false
            }
            if let dir = shotDir {
                writePNG(target, device: device, path: "\(dir)/\(name).png")
            }
        }

        // Menu
        let menu = MenuScene()
        for _ in 0..<240 {
            frame.reset()
            menu.update(dt: dt, frame: frame, environment: env(.menu))
        }
        renderTimed("menu") { menu.update(dt: dt, frame: frame, environment: env(.menu)) }
        menu.shot = .garage
        for _ in 0..<120 { frame.reset(); menu.update(dt: dt, frame: frame, environment: env(.menu)) }
        renderTimed("garage") { menu.update(dt: dt, frame: frame, environment: env(.menu)) }

        // Bike designs, side-on and three-quarter views
        if ProcessInfo.processInfo.environment["VOLTLINE_BIKES"] != nil {
            for (i, spec) in BikeCatalog.all.enumerated() {
                renderTimed("bike-\(spec.id)") {
                    frame.environment = env(.menu)
                    frame.hasArena = false
                    let col = Palette.rgb(i % 5)
                    frame.bikes.append(makeBikeDraw(bikeId: spec.id, pos: Vec3(0, 0, 0), heading: 0, pitch: 0, lean: 0, spin: 0,
                                                    color: col, glow: 3.5, id: 1, arena: .identity))
                    frame.bikes.append(makeBikeDraw(bikeId: spec.id, pos: Vec3(0, 0, -5), heading: -0.7, pitch: 0, lean: 0, spin: 0,
                                                    color: col, glow: 3.5, id: 2, arena: .identity))
                    frame.lights.append((Vec3(0, 1, 0), 1.2, col))
                    frame.views.append(CameraView(eye: Vec3(0.5, 1.6, 7), target: Vec3(0, 0.7, -1), fov: 0.75, viewport: V4(0, 0, 1, 1)))
                }
            }
            // Close-ups of the riders and the car interior
            for (id, eye, target) in [("vanta", Vec3(1.6, 2.1, 2.6), Vec3(0.1, 1.2, 0)),
                                      ("wraith", Vec3(-2.8, 1.5, 2.2), Vec3(0, 1.0, 0)),
                                      ("phantom", Vec3(0.9, 2.3, 2.2), Vec3(-0.3, 0.8, 0)),
                                      ("monolith", Vec3(4.2, 1.6, 3.4), Vec3(0, 0.7, 0))] {
                for (tag, lean, rl, su) in [("", Float(0), Float(0), Float(0)), ("-turn", 0.5, 1, 0), ("-boost", 0, 0, 1)] {
                renderTimed("closeup-\(id)\(tag)") {
                    frame.environment = env(.menu)
                    frame.hasArena = false
                    let col = Palette.rgb(0)
                    frame.bikes.append(makeBikeDraw(bikeId: id, pos: Vec3(0, 0, 0), heading: 0, pitch: 0, lean: lean, spin: 0,
                                                    color: col, glow: 3.5, id: 1, arena: .identity, riderLean: rl, surge: su))
                    frame.lights.append((Vec3(0, 1, 0), 1.2, col))
                    frame.views.append(CameraView(eye: eye, target: target, fov: 0.8, viewport: V4(0, 0, 1, 1)))
                }
                }
            }
        }

        // Matches
        struct Case {
            let name: String; let mode: GameMode; let humans: Int; let cam: CameraMode; let secs: Float; let control: ControlMode
            var bike = "vanta"
        }
        let cases: [Case] = [
            Case(name: "arena-grid", mode: .arena(.grid), humans: 1, cam: .chase, secs: 9, control: .classic),
            Case(name: "arena-stack", mode: .arena(.stack), humans: 1, cam: .chase, secs: 9, control: .free),
            Case(name: "arena-rotor", mode: .arena(.rotor), humans: 1, cam: .tactical, secs: 9, control: .free),
            Case(name: "arena-collapse", mode: .arena(.collapse), humans: 1, cam: .chase, secs: 14, control: .classic),
            Case(name: "race-vaultloop", mode: .race(.vaultLoop), humans: 1, cam: .chase, secs: 12, control: .free),
            Case(name: "race-cacherun", mode: .race(.cacheRun), humans: 1, cam: .cockpit, secs: 12, control: .free),
            Case(name: "race-neonoval", mode: .race(.neonOval), humans: 1, cam: .chase, secs: 10, control: .free),
            Case(name: "race-skyline", mode: .race(.skylineSprint), humans: 1, cam: .chase, secs: 14, control: .free,
                 bike: "phantom"),
            Case(name: "race-serpent", mode: .race(.serpent), humans: 1, cam: .chase, secs: 11, control: .free, bike: "wraith"),
            Case(name: "split-arena", mode: .arena(.grid), humans: 2, cam: .chase, secs: 8, control: .free),
            Case(name: "fp-bike", mode: .arena(.grid), humans: 1, cam: .cockpit, secs: 6, control: .free, bike: "wraith"),
            Case(name: "fp-car", mode: .race(.vaultLoop), humans: 1, cam: .cockpit, secs: 8, control: .free, bike: "phantom"),
            Case(name: "chase-car", mode: .arena(.grid), humans: 1, cam: .chase, secs: 7, control: .free, bike: "monolith")
        ]
        for c in cases {
            let ms = MatchSettings(mode: c.mode, controlMode: c.control, difficulty: .hard, trailFade: 0, rivals: 3,
                                   humans: c.humans, humanBikes: [c.bike, c.bike], seed: 1234)
            let hud = HUDModel()
            let s = GameSession(settings: ms, cameraMode: c.cam, ghost: nil, hud: hud, envProvider: { env($0) })
            s.demoMode = true
            let tSim = CACurrentMediaTime()
            var t: Float = 0
            while t < c.secs {
                input.beginFrame(dt: dt)
                frame.reset()
                s.update(dt: dt, input: input, paused: false, frame: frame)
                t += dt
            }
            let simMs = (CACurrentMediaTime() - tSim) / Double(c.secs * 60) * 1000
            let alive = s.world.bikes.filter { $0.alive }.count
            print(String(format: "%@: sim+compose %.2f ms/frame, world t=%.1f, alive %d/%d", c.name, simMs, s.world.time,
                         alive, s.world.bikes.count))
            renderTimed(c.name) {
                input.beginFrame(dt: dt)
                s.update(dt: dt, input: input, paused: false, frame: frame)
            }
        }
        print(ok ? "SELFTEST PASS" : "SELFTEST FAIL")
        return ok
    }

    static func writePNG(_ tex: MTLTexture, device: MTLDevice, path: String) {
        guard let q = device.makeCommandQueue(), let cb = q.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return }
        blit.synchronize(resource: tex)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let w = tex.width, h = tex.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs,
                                bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }
}
