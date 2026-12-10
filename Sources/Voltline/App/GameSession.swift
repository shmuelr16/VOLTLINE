import simd
import SwiftUI
import VoltlineCore

let speedDisplayFactor: Float = 9   // m/s -> displayed "km/h" (the Vault runs fast)

struct ResultRow: Identifiable {
    var id: Int
    var name: String
    var color: Vec3
    var isHuman: Bool
    var wins: Int
    var kills: Int
    var distanceKm: Float
    var topSpeed: Int
    var boostTime: Float
    var cells: Int
    var survival: Float
    var place: Int
    var finishTime: Float
    var bestLap: Float
    var finished: Bool
}

struct MatchResult {
    var isRace: Bool
    var title: String
    var subtitle: String
    var championName: String
    var championColor: Vec3
    var humanWon: Bool
    var rows: [ResultRow]
    var pointsEarned: Int
    var newRecord: Bool
    var bestLap: Float
    var ghost: GhostLap?
    var roundsPlayed: Int
    var humanRoundWins: Int
    var humanDerezzes: Int
    var settings: MatchSettings
}

/// Body-space transform of a vehicle: bikes lean into turns, cars roll outward; boost lifts the nose
/// (pivot on the rear wheels), braking dives it (pivot on the front wheels).
func vehicleMatrix(_ d: VehicleDesign, pos: Vec3, heading: Float, pitch: Float, lean: Float, surge: Float) -> Mat4 {
    let roll = d.kind == .car ? -lean * 0.11 : lean
    var m = bikeMatrix(pos: pos, heading: heading, pitch: pitch, lean: roll)
    if surge != 0 {
        let half = d.wheels.map { abs($0.x) }.max() ?? 1
        let px = surge > 0 ? -half : half
        let tilt = surge * (d.kind == .car ? 0.022 : 0.04)
        m = m * Mat4.translation(Vec3(px, 0, 0)) * Mat4.rotationZ(tilt) * Mat4.translation(Vec3(-px, 0, 0))
    }
    return m
}

func makeBikeDraw(bikeId: String, pos: Vec3, heading: Float, pitch: Float, lean: Float, spin: Float,
                  color: Vec3, glow: Float, id: Int, arena: Mat4, hologram: Bool = false, alpha: Float = 1,
                  riderLean: Float = 0, surge: Float = 0) -> BikeDraw {
    let d = VehicleDesign.design(for: bikeId)
    let m = arena * vehicleMatrix(d, pos: pos, heading: heading, pitch: pitch, lean: lean, surge: surge)
    // The simulation spins wheels for a 0.6 m radius; scale to this vehicle's wheels.
    let s = spin * 0.6 / d.wheelRadius
    var wheels: [Mat4] = []
    for (k, c) in d.wheels.enumerated() {
        let mirror: Float = (d.kind == .car && c.z < 0) ? -1 : 1
        let rot = Mat4.rotationZ(-s * (1 + Float(k) * 0.013))
        // Car front wheels steer with the turn.
        let steer = (d.kind == .car && c.x > 0) ? Mat4.rotationY(-riderLean * 0.4) : Mat4.identity
        wheels.append(m * Mat4.translation(c) * steer * rot * Mat4.scale(Vec3(d.wheelRadius, d.wheelRadius, d.wheelWidth * mirror)))
    }
    return BikeDraw(vehicle: d.id, model: m, wheels: wheels, color: color, glow: glow, id: id,
                    hologram: hologram, alpha: alpha, riderLean: clampf(riderLean, -1, 1), surge: clampf(surge, -0.7, 1))
}

/// First-person camera for a vehicle: eye in the rider's helmet, moving with the rider's pose,
/// looking slightly down the road and into the turn.
func firstPersonView(bikeId: String, pos: Vec3, heading: Float, pitch: Float, lean: Float, arena: Mat4,
                     riderLean: Float = 0, surge: Float = 0) -> FirstPerson {
    let d = VehicleDesign.design(for: bikeId)
    let m = arena * vehicleMatrix(d, pos: pos, heading: heading, pitch: pitch, lean: lean, surge: surge)
    let rl = clampf(riderLean, -1, 1), su = clampf(surge, -0.7, 1)
    let e0: Vec3 = d.eyes[0]
    let right: Vec3 = (d.eyes[1] - e0) * max(rl, 0)
    let left: Vec3 = (d.eyes[2] - e0) * max(-rl, 0)
    let tuck: Vec3 = (d.eyes[3] - e0) * su
    let eyeL: Vec3 = e0 + right + left + tuck
    let eye = m.transformPoint(eyeL)
    let yaw = rl * d.headTurn * 0.6
    let down: Float = d.kind == .car ? -0.08 : -0.34 + max(su, 0) * 0.1
    let look = Vec3(cosf(yaw), down, sinf(yaw))
    let target = eye + simd_normalize(m.transformDir(look)) * 10
    return FirstPerson(eye: eye, target: target, up: simd_normalize(m.transformDir(Vec3(0, 1, 0))),
                       fov: d.kind == .car ? 62 : 76)
}

/// Shortens a live wall polyline so it starts at the vehicle's tail instead of its center.
func trimHead(_ pts: inout [TrailPoint], by length: Float) {
    var remaining = length
    while pts.count >= 2 && remaining > 0 {
        let a = pts[pts.count - 2], b = pts[pts.count - 1]
        let seg = simd_distance(a.p, b.p)
        if seg <= remaining {
            pts.removeLast()
            remaining -= seg
        } else {
            let t = remaining / max(seg, 1e-5)
            pts[pts.count - 1].p = b.p + (a.p - b.p) * t
            remaining = 0
        }
    }
}

/// Runs a match: fixed-step simulation, cameras, round flow (replay + banners),
/// effects, audio cues, HUD feed and frame composition.
final class GameSession {
    enum State { case playing, replay, banner, finished }

    private(set) var match: Match
    var world: World { match.world }
    let settings: MatchSettings
    let humans: Int
    let hud: HUDModel
    private(set) var cams: [CameraRig]
    private let effects = Effects()
    private(set) var state: State = .playing
    private var accumulator: Float = 0
    private var renderTime: Float = 0
    private var stateTimer: Float = 0
    private var recorded = false
    private var skipFast = false
    private var replayStart: Float = 0
    private var replayEnd: Float = 0
    private var replayT: Float = 0
    private var replayFocus = 0
    private var replayAngle: Float = 0
    private var replayDerezzed = Set<Int>()
    private var snaps: [BikeSnap] = []
    private var scratch: [TrailPoint] = []
    private var hudTimer: Float = 0
    private var messages: [HUDMessage] = []
    private var env: Environment
    private let envProvider: (Environment.Kind) -> Environment
    private var lastLap: [Int: Float] = [:]
    private var bannerTitle = ""
    private var bannerSub = ""
    private var bannerColor = Vec3(0, 1, 1)
    var showFPS = false
    var fpsProvider: (() -> Float)?

    var pauseRequested = false
    /// Self-test / attract mode: humans are driven by the AI.
    var demoMode = false
    var onFinished: ((MatchResult) -> Void)?

    init(settings: MatchSettings, cameraMode: CameraMode, ghost: GhostLap?, hud: HUDModel,
         envProvider: @escaping (Environment.Kind) -> Environment) {
        self.settings = settings
        self.hud = hud
        self.envProvider = envProvider
        match = Match(settings: settings)
        humans = match.world.humanCount
        cams = (0..<max(1, humans)).map { _ in CameraRig(mode: cameraMode) }
        switch settings.mode {
        case .arena(let k): env = envProvider(.arena(k))
        case .race(let k): env = envProvider(.race(k))
        case .showcase: env = envProvider(.menu)
        }
        setupWorldExtras(ghost: ghost)
        hud.isRace = settings.mode.isRace
        hud.splitScreen = humans > 1
        hud.replay = false
        hud.banner = nil
        AudioEngine.shared.music(settings.mode.isRace ? .race : .arena)
        AudioEngine.shared.duckMusic(1)
    }

    private func setupWorldExtras(ghost: GhostLap?) {
        if case .race(let k) = settings.mode, humans > 0 {
            let b = world.bikes[0]
            world.ghost = GhostRecorder(trackId: k.rawValue, bikeId: b.spec.id, color: b.colorIndex, best: ghost)
        }
        for c in cams { c.snap() }
    }

    // MARK: Update

    func update(dt: Float, input: InputManager, paused: Bool, frame: RenderFrame) {
        renderTime += paused ? dt * 0.2 : dt
        let classic = world.controlMode == .classic
        var frames = (0..<humans).map { input.playerFrame($0, players: humans, classic: classic) }
        if frames.contains(where: { $0.pause }) && !paused && state != .finished { pauseRequested = true }
        let menu = input.menuInput()

        if !paused {
            for i in 0..<humans where frames[i].camera {
                cams[i].mode = cams[i].mode.next
                AudioEngine.shared.play(.uiMove, volume: 0.6)
            }
            switch state {
            case .playing:
                stepWorld(dt: dt, frames: &frames)
                if world.phase == .over && !recorded {
                    if world.mode.isRace {
                        recorded = true
                        match.recordRound()
                        finish()
                    } else if world.overTime > 1.1 {
                        recorded = true
                        match.recordRound()
                        startReplay()
                    }
                }
            case .replay:
                replayT += dt * 0.42
                replayAngle += dt * 0.28
                if menu.confirm || frames.contains(where: { $0.skip }) || replayT >= replayEnd {
                    endReplay()
                }
            case .banner:
                stepWorld(dt: dt, frames: &frames)
                stateTimer -= dt
                if stateTimer <= 0 || (stateTimer < 2.4 && (menu.confirm || frames.contains(where: { $0.skip }))) {
                    if match.isOver { finish() } else { nextRound() }
                }
            case .finished:
                stepWorld(dt: dt, frames: &frames)
            }
            effects.update(dt: dt)
        }
        compose(frame: frame, dt: paused ? 0 : dt)
        updateAudio(paused: paused)
        hudTimer -= dt
        if hudTimer <= 0 {
            hudTimer = 0.05
            updateHUD()
        }
    }

    private func stepWorld(dt: Float, frames: inout [InputManager.PlayerFrame]) {
        let humanDead = humans > 0 && !world.humansAlive
        if humanDead && world.mode.isArena && world.phase == .running && frames.contains(where: { $0.skip }) { skipFast = true }
        let scale: Float = (world.mode.isArena && world.phase == .running && humanDead) ? (skipFast ? 10 : 2.5) : 1
        accumulator += dt * scale
        var first = true
        var steps = 0
        if demoMode { for b in world.bikes where b.isHuman { world.autopilot.insert(b.id) } }
        while accumulator >= World.dt && steps < 100 {
            var inputs = frames.map { $0.input }
            if !first {
                for k in inputs.indices { inputs[k].turnLeft = 0; inputs[k].turnRight = 0 }
            }
            world.step(inputs: inputs)
            handle(world.drainEvents())
            first = false
            accumulator -= World.dt
            steps += 1
        }
        if steps >= 100 { accumulator = 0 }
        world.updateRacePlaces()
    }

    private func startReplay() {
        let dead = world.bikes.filter { !$0.alive }
        guard let decisive = dead.max(by: { $0.deathTime < $1.deathTime }) else {
            endReplay()
            return
        }
        replayEnd = min(world.time, decisive.deathTime + 1.3)
        replayStart = max(world.replay.earliest, decisive.deathTime - 3.4)
        replayT = replayStart
        replayFocus = decisive.id
        replayAngle = world.bikes[decisive.id].heading + .pi * 0.75
        replayDerezzed = Set(world.bikes.filter { !$0.alive && $0.deathTime < replayStart }.map { $0.id })
        effects.clear()
        state = .replay
        hud.replay = true
        AudioEngine.shared.silenceEngines()
        AudioEngine.shared.duckMusic(0.45)
    }

    private func endReplay() {
        state = .banner
        hud.replay = false
        stateTimer = 3.4
        effects.clear()
        AudioEngine.shared.duckMusic(1)
        let w = world.winner
        if let w = w, let b = world.bike(w) {
            bannerTitle = b.isHuman ? (humans > 1 ? "\(b.name) WINS THE ROUND" : "ROUND WON") : "\(b.name) WINS THE ROUND"
            bannerColor = Palette.rgb(b.colorIndex)
            AudioEngine.shared.play(b.isHuman ? .roundWin : .roundLose)
        } else {
            bannerTitle = "DRAW — NO SURVIVORS"
            bannerColor = Vec3(1, 1, 1)
            AudioEngine.shared.play(.roundLose)
        }
        let wins = match.wins
        let leader = wins.enumerated().max { $0.element < $1.element }
        if match.isOver, let c = match.champion, let b = world.bike(c) {
            bannerSub = "\(b.name) TAKES THE MATCH"
        } else if let l = leader {
            bannerSub = "ROUND \(match.round + 1) COMPLETE  •  LEADER: \(world.bikes[l.offset].name) \(l.element)/\(settings.roundsToWin)"
        }
        for c in cams { c.snap() }
    }

    private func nextRound() {
        match.startNextRound()
        setupWorldExtras(ghost: nil)
        recorded = false
        skipFast = false
        accumulator = 0
        state = .playing
        effects.clear()
        messages.removeAll()
        lastLap.removeAll()
    }

    private func finish() {
        guard state != .finished else { return }
        state = .finished
        AudioEngine.shared.silenceEngines()
        onFinished?(buildResult())
    }

    // MARK: Events

    private func worldPos(_ p: Vec3) -> Vec3 {
        guard let a = world.arena else { return p }
        return Mat4.rotationY(-a.floorAngle(world.time)).transformPoint(p)
    }

    private func listen(_ p: Vec3) -> (Float, Float) {
        let c = cams.first!
        let d = simd_distance(p, c.eye)
        let vol = max(0.2, min(1, 1 / (1 + d / 70)))
        let fwd = simd_normalize(c.target - c.eye)
        let right = simd_normalize(simd_cross(fwd, Vec3(0, 1, 0)) + 1e-5)
        let dir = simd_normalize(p - c.eye + 1e-5)
        return (vol, simd_dot(dir, right))
    }

    private func isLocal(_ id: Int) -> Bool { world.bike(id)?.isHuman ?? false }

    private func handle(_ events: [GameEvent]) {
        let A = AudioEngine.shared
        for e in events {
            switch e {
            case .countdown(let n):
                A.play(n == 0 ? .go : .beep)
            case .derezz(let id, let pos, let color, let killer):
                let wp = worldPos(pos)
                effects.derezz(at: wp, color: color, velocity: .zero)
                let (v, pan) = listen(wp)
                A.play(.explosion, volume: v, pan: pan)
                let b = world.bikes[id]
                if b.isHuman {
                    cams[safe: b.playerIndex]?.shake = 1.0
                    addMessage(humans > 1 ? "\(b.name) DEREZZED" : "DEREZZED", Palette.rgb(b.colorIndex))
                } else if let k = killer, let kb = world.bike(k) {
                    addMessage("\(kb.name)  ▸  \(b.name)", Palette.rgb(kb.colorIndex))
                } else {
                    addMessage("\(b.name) DEREZZED", Palette.rgb(b.colorIndex))
                }
                for (i, c) in cams.enumerated() where i != b.playerIndex {
                    if simd_distance(c.eye, wp) < 40 { c.shake = max(c.shake, 0.5) }
                }
            case .turn(let id):
                if isLocal(id) { A.play(.tick, volume: 0.35, pitch: 1) }
            case .boostStart(let id):
                if isLocal(id) { A.play(.boost, volume: 0.6) }
            case .pickup(let id, let pos):
                let col = Palette.rgb(world.bikes[id].colorIndex)
                effects.pickup(at: worldPos(pos) + Vec3(0, 1.4, 0), color: Vec3(1, 0.85, 0.3) * 0.5 + col * 0.5)
                if isLocal(id) {
                    A.play(.pickup, volume: 0.8)
                    addMessage("+ ENERGY", Vec3(1, 0.85, 0.3))
                }
            case .jump(let id):
                if isLocal(id) { A.play(.jump, volume: 0.6) }
            case .land(let id):
                if isLocal(id) { A.play(.land, volume: 0.7) }
                let b = world.bikes[id]
                effects.sparksBurst(at: worldPos(b.pos), color: Palette.rgb(b.colorIndex), count: 20)
            case .scrape(let id, let pos):
                let b = world.bikes[id]
                effects.sparksBurst(at: pos, color: Vec3(1, 0.8, 0.5), count: 14, speed: 14)
                if isLocal(id) { A.play(.scrape, volume: 0.7) }
                _ = b
            case .checkpoint(let id):
                if isLocal(id) { A.play(.checkpoint, volume: 0.6) }
            case .lap(let id, let t, let best):
                if isLocal(id) {
                    let b = world.bikes[id]
                    lastLap[id] = t
                    if best && b.race.lapTimes.count > 0 {
                        let rec = world.ghost?.newRecord == true && b.playerIndex == 0
                        addMessage(rec ? "NEW RECORD  \(formatTime(t))" : "BEST LAP  \(formatTime(t))", Vec3(1, 0.85, 0.2))
                        A.play(rec ? .newRecord : .lap)
                    } else {
                        addMessage("LAP  \(formatTime(t))", Vec3(0.6, 0.9, 1))
                        A.play(.lap, volume: 0.7)
                    }
                }
            case .finish(let id, let place):
                let b = world.bikes[id]
                if b.isHuman {
                    addMessage("FINISHED  P\(place)", Palette.rgb(b.colorIndex))
                    A.play(place == 1 ? .roundWin : .lap)
                }
            case .roundOver:
                break
            }
        }
    }

    private func addMessage(_ text: String, _ color: Vec3) {
        messages.append(HUDMessage(text: text, color: Color(color), ttl: 2.6))
        if messages.count > 5 { messages.removeFirst() }
    }

    // MARK: Frame composition

    private func compose(frame: RenderFrame, dt: Float) {
        frame.environment = env
        frame.time = renderTime
        let replaying = state == .replay
        let t = replaying ? replayT : world.time
        var arenaM = Mat4.identity
        if let a = world.arena {
            arenaM = Mat4.rotationY(-a.floorAngle(t))
            frame.hasArena = true
            frame.arenaCircle = a.isCircle
            frame.arenaHalf = a.isCircle ? a.half : a.currentHalf(t)
            frame.arenaModel = arenaM
        }
        let fade = world.trailFade
        let tail = fade > 0 ? t - fade : -Float.greatestFiniteMagnitude
        let race = world.mode.isRace

        if replaying {
            world.replay.sample(at: replayT, into: &snaps)
        }
        for (i, b) in world.bikes.enumerated() {
            let col = Palette.rgb(b.colorIndex, time: renderTime)
            var alive = b.alive
            var pos = b.pos, heading = b.visualHeading, lean = b.lean, pitch = b.pitch, spin = b.wheelSpin
            var boosting = b.boosting
            var riderLean = b.riderLean, surge = b.surge
            if replaying && i < snaps.count {
                let s = snaps[i]
                alive = s.alive
                pos = s.pos; heading = s.heading; lean = s.lean; pitch = s.pitch; spin = s.wheelSpin; boosting = s.boosting
                riderLean = s.riderLean; surge = s.surge
                if !b.alive && b.deathTime <= replayT && !replayDerezzed.contains(b.id) {
                    replayDerezzed.insert(b.id)
                    let wp = arenaM.transformPoint(b.deathPos)
                    effects.derezz(at: wp, color: col, velocity: .zero)
                    AudioEngine.shared.play(.explosion, volume: 0.9)
                }
            }
            if alive {
                frame.bikes.append(makeBikeDraw(bikeId: b.spec.id, pos: pos, heading: heading, pitch: pitch, lean: lean,
                                                spin: spin, color: col, glow: boosting ? 5.5 : 3.6, id: b.id, arena: arenaM,
                                                riderLean: riderLean, surge: surge))
                let wp = arenaM.transformPoint(pos + Vec3(0, 0.7, 0))
                frame.lights.append((wp, boosting ? 1.6 : 1.0, col))
            }
            // Trails
            var alpha: Float = 1
            if replaying {
                let headPt: TrailPoint? = alive ? TrailPoint(p: pos, t: replayT, w: boosting ? Trail.boostWidth : Trail.normalWidth) : nil
                Trail.polyline(points: b.trail.archive, head: headPt, tailTime: tail, headTime: replayT, into: &scratch)
                if alive { trimHead(&scratch, by: VehicleDesign.design(for: b.spec.id).tail * 0.92) }
                if !b.alive && b.deathTime <= replayT {
                    alpha = 1 - (replayT - b.deathTime) / Trail.dissolveTime
                }
            } else {
                if world.phase == .countdown { continue }
                b.trail.livePolyline(tailTime: world.tailTime, now: world.time, into: &scratch)
                if b.alive { trimHead(&scratch, by: VehicleDesign.design(for: b.spec.id).tail * 0.92) }
                if b.trail.dissolveStart >= 0 {
                    alpha = 1 - (world.time - b.trail.dissolveStart) / Trail.dissolveTime
                }
            }
            if alpha <= 0.01 || scratch.count < 2 { continue }
            if race {
                // Short ribbon that tapers out
                WallMesher.append(scratch, color: col, alpha: alpha * 0.75, height: 1.0, intensity: 0.8, widthScale: 0.5,
                                  into: &frame.trailVertices)
            } else {
                // Dissolving walls flicker
                let flick: Float = alpha < 1 ? (0.6 + 0.4 * sinf(renderTime * 60)) : 1
                WallMesher.append(scratch, color: col, alpha: alpha * flick, height: Trail.height, into: &frame.trailVertices)
            }
        }

        if let a = world.arena {
            if a.kind == .collapse {
                let h = a.currentHalf(t)
                let pulse = 0.8 + 0.2 * sinf(renderTime * 6)
                WallMesher.appendLine([Vec3(-h, 0, -h), Vec3(h, 0, -h), Vec3(h, 0, h), Vec3(-h, 0, h)],
                                      color: a.wallColor * pulse, alpha: 0.9, height: 9, width: 1.2, intensity: 1.6,
                                      closed: true, into: &frame.trailVertices)
                for (sx, sz) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                    frame.add(.glowCube, InstanceData(model: Mat4.translation(Vec3(sx * h, 9, sz * h)) * Mat4.scale(Vec3(1.6, 18, 1.6)),
                                                      tint: V4(1, 0.2, 0.1, 5)))
                }
            }
            if a.kind == .rotor {
                frame.add(.cylinderY, InstanceData(model: arenaM * Mat4.scale(Vec3(a.hubRadius, 16, a.hubRadius)),
                                                   tint: V4(1, 0.5, 0.1, 0), params: .zero))
                for y: Float in [4, 9, 15.8] {
                    frame.add(.ring, InstanceData(model: arenaM * Mat4.translation(Vec3(0, y, 0)) * Mat4.rotationX(.pi / 2) *
                                                  Mat4.scale(Vec3(a.hubRadius + 0.05, a.hubRadius + 0.05, 3)),
                                                  tint: V4(1, 0.55, 0.15, 4)))
                }
                let ang = a.armAngle(t)
                for k in 0..<2 {
                    let aa = ang + Float(k) * .pi
                    let mid = (a.armInner + a.armOuter) / 2
                    let len = a.armOuter - a.armInner
                    frame.add(.glowCube, InstanceData(model: arenaM * Mat4.rotationY(-aa) * Mat4.translation(Vec3(mid, 0.8, 0)) *
                                                      Mat4.scale(Vec3(len, 0.18, 0.18)), tint: V4(1, 0.3, 0.15, 7)))
                    let d = Vec3(cosf(aa), 0, sinf(aa))
                    WallMesher.appendLine([d * a.armInner, d * a.armOuter], color: Vec3(1, 0.3, 0.12), alpha: 0.85,
                                          height: a.armHeight, width: 0.35, intensity: 1.3, closed: false, into: &frame.trailVertices)
                    frame.add(.cube, InstanceData(model: arenaM * Mat4.translation(d * a.armOuter + Vec3(0, 1.2, 0)) *
                                                  Mat4.scale(Vec3(1.4, 2.4, 1.4)), tint: V4(1, 0.4, 0.1, 4), params: V4(1, 0, 0, 0)))
                }
            }
            if !replaying {
                for c in world.cells where c.active {
                    let bob = sinf(c.phase * 2.2) * 0.3
                    let m = arenaM * Mat4.translation(c.pos + Vec3(0, 1.5 + bob, 0)) * Mat4.rotationY(c.phase * 1.6) *
                        Mat4.scale(Vec3(0.7, 1.1, 0.7))
                    frame.add(.cell, InstanceData(model: m, tint: V4(1, 0.85, 0.3, 4.5), params: V4(3, 0, 0, 0)))
                    let r = arenaM * Mat4.translation(c.pos + Vec3(0, 0.08, 0)) * Mat4.rotationX(.pi / 2) * Mat4.scale(Vec3(1.6, 1.6, 2))
                    frame.add(.ring, InstanceData(model: r, tint: V4(1, 0.8, 0.25, 2.5)))
                    frame.lights.append((arenaM.transformPoint(c.pos + Vec3(0, 1.2, 0)), 0.7, Vec3(1, 0.8, 0.3)))
                }
            }
        }

        if let tr = world.track {
            let next = humans > 0 ? world.bikes[0].race.nextCheckpoint : -1
            for (k, d) in tr.checkpoints.enumerated() {
                let p = tr.point(at: d), tg = tr.tangent(at: d)
                let rt = rightOf(tg)
                let isNext = k == next
                let col: V4 = k == 0 ? V4(1, 1, 1, isNext ? 6 : 3) : (isNext ? V4(0.1, 0.9, 1, 6) : V4(0.5, 0.3, 1, 2))
                for side: Float in [-1, 1] {
                    let q = p + rt * (tr.halfWidth + 1.4) * side
                    frame.add(.cube, InstanceData(model: Mat4.translation(Vec3(q.x, 5.5, q.y)) * Mat4.scale(Vec3(1.4, 11, 1.4)),
                                                  tint: col, params: V4(1, 0.8, Float(k), 0)))
                }
                let yaw = -(headingFromDir(tg) + .pi / 2)
                frame.add(.glowCube, InstanceData(model: Mat4.translation(Vec3(p.x, 11, p.y)) * Mat4.rotationY(yaw) *
                                                  Mat4.scale(Vec3(tr.halfWidth * 2 + 4, 0.5, 0.5)), tint: col))
                if isNext {
                    frame.add(.glowCube, InstanceData(model: Mat4.translation(Vec3(p.x, 0.04, p.y)) * Mat4.rotationY(yaw) *
                                                      Mat4.scale(Vec3(tr.halfWidth * 2, 0.06, 0.6)), tint: col))
                }
            }
            // Ghost of the best lap
            if humans > 0, let g = world.ghost, let best = g.best {
                let p1 = world.bikes[0]
                if p1.race.lap >= 1 && !p1.race.finished && world.phase == .running,
                   let pose = best.pose(at: world.time - p1.race.lapStart) {
                    frame.bikes.append(makeBikeDraw(bikeId: best.bikeId, pos: Vec3(pose.x, pose.y, pose.z), heading: pose.h,
                                                    pitch: 0, lean: pose.lean, spin: renderTime * 40,
                                                    color: Vec3(0.55, 0.85, 1.0), glow: 2, id: 1000,
                                                    arena: .identity, hologram: true, alpha: 0.9))
                }
            }
        }

        effects.emit(into: frame)

        // Views
        if replaying {
            let focusBike = world.bikes[replayFocus]
            var fp = focusBike.deathPos
            if replayFocus < snaps.count && snaps[replayFocus].alive { fp = snaps[replayFocus].pos }
            let fw = arenaM.transformPoint(fp)
            let eye = fw + Vec3(cosf(replayAngle) * 13, 4.6, sinf(replayAngle) * 13)
            frame.views.append(CameraView(eye: eye, target: fw + Vec3(0, 1, 0), fov: 0.95, viewport: V4(0, 0, 1, 1)))
        } else {
            let n = max(1, humans)
            for i in 0..<n {
                let vp = n == 1 ? V4(0, 0, 1, 1) : V4(Float(i) * 0.5, 0, 0.5, 1)
                let focus = cameraTarget(for: i)
                let b = world.bikes[focus]
                let fp = b.alive ? firstPersonView(bikeId: b.spec.id, pos: b.pos, heading: b.visualHeading, pitch: b.pitch,
                                                   lean: b.lean, arena: arenaM, riderLean: b.riderLean, surge: b.surge) : nil
                cams[i].update(pos: b.alive ? b.pos : b.deathPos, heading: b.visualHeading, speed: b.alive ? b.speed : 0,
                               boosting: b.boosting, lean: b.lean, pitch: b.pitch, arena: arenaM, dt: dt,
                               topSpeed: b.spec.topSpeed, size: b.spec.kind == .car ? 1.3 : 1, firstPerson: fp)
                let top = b.spec.topSpeed
                let k = saturate((b.speed - top * 0.85) / (top * 0.7))
                var blur: Float = b.alive ? (k * k * 0.022 + (b.boosting ? 0.008 : 0)) : 0
                if cams[i].mode == .cockpit { blur *= 0.3 }   // the cockpit moves with the eye
                frame.views.append(cams[i].view(viewport: vp, hidden: focus, blur: blur, chroma: b.boosting ? 0.004 : 0))
            }
        }
        if state == .finished { frame.fade = 0 }
    }

    private func cameraTarget(for player: Int) -> Int {
        guard humans > 0, player < world.bikes.count else { return 0 }
        let me = world.bikes[player]
        if state == .banner || (world.phase == .over && !world.mode.isRace) {
            if let w = world.winner, world.bikes[w].alive { return w }
        }
        if me.alive || world.mode.isRace { return player }
        if let k = me.killer, world.bikes[k].alive { return k }
        if let any = world.bikes.first(where: { $0.alive }) { return any.id }
        return player
    }

    // MARK: Audio

    private func updateAudio(paused: Bool) {
        let A = AudioEngine.shared
        if paused || state == .replay || state == .finished {
            A.silenceEngines()
            return
        }
        for i in 0..<min(2, humans) {
            let b = world.bikes[i]
            let on = b.alive && world.phase != .countdown
            let idle: Float = world.phase == .countdown ? 0.35 : 0
            let sp = b.alive ? b.speed / (b.spec.topSpeed * b.spec.boostMultiplier) : 0
            A.setEngine(i, speed: max(sp, idle * 0.2), boost: b.boosting, volume: (on || idle > 0) && b.alive ? 0.75 : 0,
                        pan: humans > 1 ? (i == 0 ? -0.55 : 0.55) : 0)
        }
        // Nearest rival engine (P1's ears)
        if humans > 0, let c = cams.first {
            var best: Bike? = nil
            var bd: Float = 1e9
            for b in world.bikes where !b.isHuman && b.alive {
                let d = simd_distance(worldPos(b.pos), c.eye)
                if d < bd { bd = d; best = b }
            }
            if let b = best {
                let (v, pan) = listen(worldPos(b.pos))
                A.setEngine(2, speed: b.speed / (b.spec.topSpeed * 1.5), boost: b.boosting, volume: max(0, 1 - bd / 90) * 0.6 * v, pan: pan)
            } else {
                A.setEngine(2, speed: 0, boost: false, volume: 0, pan: 0)
            }
            let p1 = world.bikes[0]
            if p1.alive && world.phase == .running {
                let hum: Float = world.mode.isRace ? 0.25 : (p1.boosting ? 0.9 : 0.55)
                let d = world.mode.isArena ? world.nearestWallDistance(xz(p1.pos), y: p1.pos.y, selfId: p1.id) : 1e9
                A.setTrail(hum: hum, crackle: saturate((14 - d) / 14))
            } else {
                A.setTrail(hum: 0, crackle: 0)
            }
        }
    }

    // MARK: HUD

    private func updateHUD() {
        for i in messages.indices { messages[i].ttl -= 0.05 }
        messages.removeAll { $0.ttl <= 0 }
        var ps: [PlayerHUD] = []
        let total = world.bikes.count
        for i in 0..<humans {
            let b = world.bikes[i]
            var p = PlayerHUD(id: i, name: b.name, color: Color(Palette.rgb(b.colorIndex, time: renderTime)))
            p.speed = Int(b.speed * speedDisplayFactor)
            p.energy = b.energy
            p.boosting = b.boosting
            p.alive = b.alive
            p.camera = cams[i].mode.title
            p.cockpit = cams[i].mode == .cockpit && b.alive
            if world.mode.isRace {
                p.lap = max(1, min(settings.laps, b.race.lap))
                p.laps = settings.laps
                p.lapTime = b.race.lap >= 1 ? (b.race.finished ? (b.race.lapTimes.last ?? 0) : world.time - b.race.lapStart) : 0
                p.bestLap = b.race.bestLap
                p.lastLap = lastLap[b.id] ?? 0
                p.place = b.race.place
                p.total = total
                p.finished = b.race.finished
                if p.finished { p.status = "FINISHED  P\(b.race.place)" }
            } else {
                if b.alive && world.phase == .running {
                    let d = world.nearestWallDistance(xz(b.pos), y: b.pos.y, selfId: b.id)
                    p.danger = saturate((10 - d) / 10)
                }
                if !b.alive {
                    let spect = world.bikes[cameraTarget(for: i)]
                    p.status = spect.id != b.id && spect.alive ? "DEREZZED  •  SPECTATING \(spect.name)" : "DEREZZED"
                }
            }
            ps.append(p)
        }
        hud.players = ps
        if world.phase == .countdown {
            hud.countdown = "\(max(1, Int(ceilf(world.countdown))))"
        } else if world.phase == .running && world.time < 0.9 && state == .playing {
            hud.countdown = "GO"
        } else {
            hud.countdown = nil
        }
        hud.scores = world.bikes.map {
            ScoreEntry(id: $0.id, name: $0.name, color: Color(Palette.rgb($0.colorIndex, time: renderTime)),
                       wins: world.mode.isRace ? $0.race.place : (match.wins[safe: $0.id] ?? 0),
                       alive: $0.alive, isHuman: $0.isHuman)
        }
        if world.mode.isRace {
            hud.roundText = world.track?.kind.title ?? "RACE"
        } else {
            hud.roundText = "ROUND \(match.round + 1)  •  FIRST TO \(settings.roundsToWin)"
        }
        hud.spectating = humans > 0 && !world.humansAlive && world.mode.isArena && world.phase == .running
        hud.messages = messages
        if state == .banner {
            hud.banner = bannerTitle
            hud.bannerSub = bannerSub
            hud.bannerColor = Color(bannerColor)
        } else {
            hud.banner = nil
        }
        hud.fps = showFPS ? Int(fpsProvider?() ?? 0) : nil
        updateMinimap()
    }

    private func updateMinimap() {
        var m = MinimapData()
        if let a = world.arena {
            m.half = a.isCircle ? a.half : a.currentHalf(world.time)
            m.circle = a.isCircle
            let scale = a.half
            for b in world.bikes {
                b.trail.livePolyline(tailTime: world.tailTime, now: world.time, into: &scratch)
                if scratch.count >= 2 && b.trail.lethal {
                    let step = max(1, scratch.count / 120)
                    var pts: [CGPoint] = []
                    var k = 0
                    while k < scratch.count {
                        pts.append(CGPoint(x: CGFloat(scratch[k].p.x / scale), y: CGFloat(scratch[k].p.z / scale)))
                        k += step
                    }
                    if let l = scratch.last { pts.append(CGPoint(x: CGFloat(l.p.x / scale), y: CGFloat(l.p.z / scale))) }
                    m.trails.append((Color(Palette.rgb(b.colorIndex, time: renderTime)), pts))
                }
                m.bikes.append((Color(Palette.rgb(b.colorIndex, time: renderTime)),
                                CGPoint(x: CGFloat(b.pos.x / scale), y: CGFloat(b.pos.z / scale)), b.alive))
            }
            m.half = m.half / scale
        } else if let t = world.track {
            var mn = Vec2(repeating: 1e9), mx = Vec2(repeating: -1e9)
            for p in t.pts { mn = simd_min(mn, p); mx = simd_max(mx, p) }
            let c = (mn + mx) / 2
            let s = max(mx.x - mn.x, mx.y - mn.y) / 2 + 10
            var k = 0
            while k < t.sampleCount {
                let p = (t.pts[k] - c) / s
                m.track.append(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
                k += 6
            }
            for b in world.bikes {
                let p = (xz(b.pos) - c) / s
                m.bikes.append((Color(Palette.rgb(b.colorIndex, time: renderTime)), CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)), true))
            }
        }
        hud.minimap = m
    }

    // MARK: Results

    private func buildResult() -> MatchResult {
        let isRace = world.mode.isRace
        var rows: [ResultRow] = []
        for b in world.bikes {
            let tot = match.totals[safe: b.id] ?? b.stats
            rows.append(ResultRow(id: b.id, name: b.name, color: Palette.rgb(b.colorIndex), isHuman: b.isHuman,
                                  wins: match.wins[safe: b.id] ?? 0, kills: tot.kills, distanceKm: tot.distance / 1000,
                                  topSpeed: Int(tot.topSpeed * speedDisplayFactor), boostTime: tot.boostTime, cells: tot.cells,
                                  survival: tot.survival, place: b.race.place, finishTime: b.race.finishTime,
                                  bestLap: b.race.bestLap, finished: b.race.finished))
        }
        if isRace {
            rows.sort { $0.place < $1.place }
        } else {
            rows.sort { ($0.wins, $0.kills, $0.survival) > ($1.wins, $1.kills, $1.survival) }
        }
        let champId = match.champion
        let champ = champId.flatMap { world.bike($0) }
        let humanWon = champ?.isHuman ?? false
        let mult = settings.difficulty.pointsMultiplier * (Float(settings.rivals) / 3 * 0.5 + 0.5)
        var points = 0
        for r in rows where r.isHuman {
            if isRace {
                let table = [600, 380, 260, 160, 100, 60, 40]
                points += table[min(table.count - 1, max(0, r.place - 1))]
            } else {
                points += r.wins * 120 + r.kills * 40 + r.cells * 10 + Int(r.distanceKm * 20)
            }
        }
        if humanWon && humans == 1 { points += isRace ? 200 : 350 }
        let newRecord = world.ghost?.newRecord ?? false
        if newRecord { points += 150 }
        points = Int(Float(points) * mult)
        let humanRows = rows.filter { $0.isHuman }
        var title: String
        if isRace {
            if humans > 1 {
                title = champ.map { "\($0.name) WINS THE RACE" } ?? "RACE COMPLETE"
            } else {
                let place = humanRows.first?.place ?? rows.count
                title = place == 1 ? "VICTORY" : "FINISHED P\(place)"
            }
        } else {
            if humans > 1 { title = champ.map { "\($0.name) WINS" } ?? "DRAW" }
            else { title = humanWon ? "VICTORY" : "DEREZZED" }
        }
        let subtitle: String
        switch settings.mode {
        case .arena(let k): subtitle = "\(k.title)  •  \(settings.difficulty.title)  •  \(settings.controlMode.title)"
        case .race(let k): subtitle = "\(k.title)  •  \(settings.laps) LAPS  •  \(settings.difficulty.title)"
        case .showcase: subtitle = ""
        }
        return MatchResult(isRace: isRace, title: title, subtitle: subtitle, championName: champ?.name ?? "NOBODY",
                           championColor: champ.map { Palette.rgb($0.colorIndex) } ?? Vec3(1, 1, 1), humanWon: humanWon,
                           rows: rows, pointsEarned: points, newRecord: newRecord,
                           bestLap: humanRows.first?.bestLap ?? .infinity,
                           ghost: newRecord ? world.ghost?.best : nil, roundsPlayed: match.roundWinners.count,
                           humanRoundWins: humanRows.reduce(0) { $0 + $1.wins },
                           humanDerezzes: humanRows.reduce(0) { $0 + $1.kills }, settings: settings)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
