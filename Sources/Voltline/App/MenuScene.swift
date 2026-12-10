import simd
import VoltlineCore

/// Animated 3D backdrop for the menus: a hero bike on a rotating platform, with AI bikes
/// battling in a demo arena behind it.
final class MenuScene {
    enum Shot { case title, garage, setup }

    private var world: World
    private let effects = Effects()
    private var scratch: [TrailPoint] = []
    private var time: Float = 0
    private var accumulator: Float = 0
    private var seed: UInt64 = 7
    var shot: Shot = .title
    var heroBike = "vanta"
    var heroColor = Palette.cyan
    private var camEye = Vec3(0, 3, 10)
    private var camTarget = Vec3(0, 1, 0)
    private var camFov: Float = 0.9
    private var heroSpin: Float = 0
    private var swapFlash: Float = 0
    private var lastHero = ""

    init() {
        world = MenuScene.makeWorld(seed: 7)
    }

    private static func makeWorld(seed: UInt64) -> World {
        let s = MatchSettings(mode: .showcase, controlMode: .free, difficulty: .hard, trailFade: 9, rivals: 4,
                              humans: 0, seed: seed)
        return World(settings: s)
    }

    private var arenaModel: Mat4 { Mat4.translation(Vec3(0, 0, -menuArenaOffset)) }

    func update(dt: Float, frame: RenderFrame, environment: Environment?) {
        time += dt
        accumulator += dt
        var steps = 0
        while accumulator >= World.dt && steps < 30 {
            world.step(inputs: [])
            for e in world.drainEvents() {
                if case .derezz(_, let pos, let color, _) = e {
                    effects.derezz(at: arenaModel.transformPoint(pos), color: color, velocity: .zero, big: false)
                }
            }
            accumulator -= World.dt
            steps += 1
        }
        if steps >= 30 { accumulator = 0 }
        if world.phase == .over && world.overTime > 2.5 {
            seed &+= 1
            world = MenuScene.makeWorld(seed: seed)
        }
        effects.update(dt: dt)
        effects.flash = 0
        compose(frame: frame, environment: environment, dt: dt)
    }

    private func compose(frame: RenderFrame, environment: Environment?, dt: Float) {
        frame.environment = environment
        frame.time = time
        let am = arenaModel
        frame.arenaModel = am
        frame.hasArena = true
        frame.arenaCircle = false
        frame.arenaHalf = world.arena?.half ?? 110
        frame.rainAlpha = 1

        // Demo battle
        for b in world.bikes {
            let col = Palette.rgb(b.colorIndex, time: time)
            if b.alive {
                frame.bikes.append(makeBikeDraw(bikeId: BikeCatalog.all[b.id % BikeCatalog.all.count].id, pos: b.pos,
                                                heading: b.visualHeading, pitch: b.pitch, lean: b.lean, spin: b.wheelSpin,
                                                color: col, glow: b.boosting ? 5 : 3.5, id: b.id, arena: am,
                                                riderLean: b.riderLean, surge: b.surge))
                frame.lights.append((am.transformPoint(b.pos + Vec3(0, 0.7, 0)), 1, col))
            }
            if world.phase == .countdown { continue }
            b.trail.livePolyline(tailTime: world.tailTime, now: world.time, into: &scratch)
            var alpha: Float = 1
            if b.trail.dissolveStart >= 0 { alpha = 1 - (world.time - b.trail.dissolveStart) / Trail.dissolveTime }
            if alpha > 0.01 && scratch.count >= 2 {
                WallMesher.append(scratch, color: col, alpha: alpha, height: Trail.height, into: &frame.trailVertices)
            }
        }
        let h = world.arena?.half ?? 110
        WallMesher.appendLine([Vec3(-h, 0, -h), Vec3(h, 0, -h), Vec3(h, 0, h), Vec3(-h, 0, h)],
                              color: Vec3(0.05, 0.7, 1.0), alpha: 0.8, height: 4, width: 0.5, intensity: 1.2,
                              closed: true, into: &frame.trailVertices)

        // Hero bike on its platform
        if heroBike != lastHero {
            if !lastHero.isEmpty { swapFlash = 1 }
            lastHero = heroBike
        }
        swapFlash = max(0, swapFlash - dt * 2.5)
        heroSpin += dt * (shot == .garage ? 0.35 : 0.22)
        let col = Palette.rgb(heroColor, time: time)
        let platformY: Float = 0.02
        frame.add(.platform, InstanceData(model: Mat4.translation(Vec3(0, platformY, 0)) * Mat4.rotationY(heroSpin) *
                                          Mat4.scale(Vec3(4.2, 1, 4.2)),
                                          tint: V4(col.x, col.y, col.z, 1.1 + sinf(time * 2) * 0.25), params: .zero))
        frame.add(.ring, InstanceData(model: Mat4.translation(Vec3(0, 0.05, 0)) * Mat4.rotationX(.pi / 2) *
                                      Mat4.scale(Vec3(5.2 + sinf(time * 1.3) * 0.15, 5.2 + sinf(time * 1.3) * 0.15, 2)),
                                      tint: V4(col.x, col.y, col.z, 0.7)))
        let hover = 0.18 + sinf(time * 1.7) * 0.05
        let bd = makeBikeDraw(bikeId: heroBike, pos: Vec3(0, hover, 0), heading: heroSpin, pitch: 0,
                              lean: sinf(time * 0.8) * 0.05, spin: time * 6, color: col, glow: 3.8 + swapFlash * 6,
                              id: 500, arena: .identity)
        frame.bikes.append(bd)
        frame.lights.append((Vec3(0, 1.2, 0), 1.0, col))
        frame.lights.append((Vec3(0, 3.5, 3), 0.6, Vec3(0.6, 0.8, 1)))
        effects.emit(into: frame)

        // Camera
        var eye: Vec3, target: Vec3, fov: Float
        switch shot {
        case .title:
            let a = time * 0.06 + 0.6
            eye = Vec3(sinf(a) * 9.5, 2.6 + sinf(time * 0.2) * 0.4, cosf(a) * 9.5)
            target = Vec3(-1.6, 1.0, 0)
            fov = 0.9
        case .garage:
            eye = Vec3(1.0, 2.7, 6.0)
            target = Vec3(-1.1, 0.75, 0)
            fov = 0.72
        case .setup:
            eye = Vec3(7, 9, 26)
            target = Vec3(0, 2, -60)
            fov = 0.95
        }
        let k = min(1, dt * 2.2)
        camEye += (eye - camEye) * k
        camTarget += (target - camTarget) * k
        camFov += (fov - camFov) * k
        frame.views.append(CameraView(eye: camEye, target: camTarget, fov: camFov, viewport: V4(0, 0, 1, 1)))
    }
}
