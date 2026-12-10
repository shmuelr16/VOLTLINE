import Foundation
import simd

public enum GameEvent {
    case countdown(Int)
    case derezz(bike: Int, pos: Vec3, color: Vec3, killer: Int?)
    case turn(bike: Int)
    case boostStart(bike: Int)
    case pickup(bike: Int, pos: Vec3)
    case jump(bike: Int)
    case land(bike: Int)
    case scrape(bike: Int, pos: Vec3)
    case checkpoint(bike: Int)
    case lap(bike: Int, time: Float, best: Bool)
    case finish(bike: Int, place: Int)
    case roundOver(winner: Int?)
}

public enum WorldPhase: Equatable { case countdown, running, over }

public struct EnergyCell {
    public var pos: Vec3
    public var active: Bool
    public var respawn: Float
    public var phase: Float
}

public let rivalNames = ["KESTREL", "NULLWIRE", "BRIMSTONE", "HALO", "VEXA", "ORCHID", "TALON"]

/// One round of play (arena) or one race. Fixed 120 Hz simulation in arena-local space.
public final class World {
    public static let dt: Float = 1.0 / 120.0
    public static let gravity: Float = 32

    public let settings: MatchSettings
    public let mode: GameMode
    public let arena: Arena?
    public let track: Track?
    public let controlMode: ControlMode
    public private(set) var bikes: [Bike] = []
    public var cells: [EnergyCell] = []
    public private(set) var walls: [WallSeg] = []
    public var time: Float = 0
    public var countdown: Float = 3.0
    public var phase: WorldPhase = .countdown
    public var overTime: Float = 0
    public var winner: Int? = nil
    public var events: [GameEvent] = []
    public var ai: [Int: AIController] = [:]
    public var autopilot: Set<Int> = []
    public let replay: ReplayRecorder
    public var grid: OccupancyGrid?
    public var ghost: GhostRecorder?
    public var finishOrder: [Int] = []
    public var raceEndTimer: Float = -1
    public let roundIndex: Int
    public var timeLimit: Float = 240

    var rng: RNG
    private var scratch: [TrailPoint] = []
    private var lastTick = 4
    private var recordAccum: Float = 0

    public init(settings: MatchSettings, roundIndex: Int = 0) {
        self.settings = settings
        self.mode = settings.mode
        self.roundIndex = roundIndex
        rng = RNG(seed: settings.seed &+ UInt64(roundIndex) &* 104729)
        switch settings.mode {
        case .arena(let k):
            arena = Arena(kind: k); track = nil
            controlMode = settings.controlMode
        case .race(let k):
            arena = nil; track = Track(kind: k)
            controlMode = .free
        case .showcase:
            arena = Arena(kind: .grid); track = nil
            controlMode = .free
        }
        let humans = settings.mode == .showcase ? 0 : max(0, min(2, settings.humans))
        let rivals = max(0, min(settings.mode.isRace ? 5 : 4, settings.rivals))
        let total = humans + rivals

        // Spawn layout
        var slots: [(Vec3, Float)]
        if let t = track {
            slots = t.startGrid(count: total)
            // Humans start toward the back of the grid.
            slots = Array(slots.suffix(humans)) + Array(slots.prefix(total - humans))
        } else if let a = arena {
            slots = a.spawnSlots(count: total, classic: controlMode == .classic)
            var order = Array(0..<total)
            for i in stride(from: order.count - 1, to: 0, by: -1) { order.swapAt(i, rng.int(i + 1)) }
            slots = order.map { slots[$0] }
        } else {
            slots = []
        }

        var usedColors = Set<Int>()
        for h in 0..<humans {
            let c = settings.humanColors[min(h, settings.humanColors.count - 1)]
            usedColors.insert(c)
            let spec = BikeCatalog.spec(settings.humanBikes[min(h, settings.humanBikes.count - 1)])
            let b = Bike(id: h, name: humans > 1 ? "PLAYER \(h + 1)" : "YOU", isHuman: true, playerIndex: h,
                         colorIndex: c, spec: spec, pos: slots[h].0, heading: slots[h].1, time: 0)
            bikes.append(b)
        }
        var colorPool = Palette.rivalOrder.filter { !usedColors.contains($0) }
        if colorPool.isEmpty { colorPool = [Palette.white] }
        let rivalModels = ["vanta", "helix", "lancer", "nova", "wraith", "phantom"]
        for r in 0..<rivals {
            let id = humans + r
            let c = colorPool[r % colorPool.count]
            let model: String
            switch settings.difficulty {
            case .easy: model = "vanta"
            case .normal: model = rivalModels[r % 3]
            case .hard: model = rivalModels[(r + 1) % rivalModels.count]
            }
            let b = Bike(id: id, name: rivalNames[r % rivalNames.count], isHuman: false, playerIndex: -1,
                         colorIndex: c, spec: BikeCatalog.spec(model), pos: slots[id].0, heading: slots[id].1, time: 0)
            bikes.append(b)
        }
        for b in bikes {
            ai[b.id] = AIController(bikeId: b.id, difficulty: b.isHuman ? .hard : settings.difficulty,
                                    seed: settings.seed &+ UInt64(roundIndex * 31))
            if let t = track {
                let idx = t.locateGlobal(xz(b.pos))
                b.race.trackIndex = idx
                let (_, along, lat) = t.locate(xz(b.pos), hint: idx)
                b.race.along = along
                b.race.lateral = lat
                b.trail.lethal = false
            }
        }
        replay = ReplayRecorder(bikeCount: bikes.count)
        if let a = arena {
            grid = OccupancyGrid(arena: a)
            if settings.mode.isArena {
                for _ in 0..<5 {
                    cells.append(EnergyCell(pos: a.randomCellPoint(rng: &rng, time: 0), active: true, respawn: 0,
                                            phase: rng.range(0, 6.28)))
                }
            }
        }
    }

    public var aliveCount: Int { bikes.reduce(0) { $0 + ($1.alive ? 1 : 0) } }
    public var humansAlive: Bool { bikes.contains { $0.isHuman && $0.alive } }
    public var humanCount: Int { bikes.filter { $0.isHuman }.count }
    public var trailFade: Float { mode.isRace ? 1.6 : settings.trailFade }
    public var tailTime: Float { trailFade > 0 ? time - trailFade : -Float.greatestFiniteMagnitude }

    public func bike(_ id: Int) -> Bike? { id >= 0 && id < bikes.count ? bikes[id] : nil }

    public func drainEvents() -> [GameEvent] {
        let e = events
        events.removeAll(keepingCapacity: true)
        return e
    }

    // MARK: Step

    public func step(inputs: [PlayerInput]) {
        let dt = World.dt
        switch phase {
        case .countdown:
            countdown -= dt
            let tick = Int(ceilf(countdown))
            if tick < lastTick && tick > 0 {
                lastTick = tick
                events.append(.countdown(tick))
            }
            for b in bikes {
                b.wheelSpin += dt * 2
                b.visualHeading = b.heading
            }
            if countdown <= 0 {
                phase = .running
                events.append(.countdown(0))
                for b in bikes {
                    b.speed = b.spec.topSpeed * 0.55
                    b.resetTrail(time: 0)
                }
            }
            return
        case .running, .over:
            break
        }

        time += dt
        if phase == .over { overTime += dt }
        rebuildWalls()
        if let g = grid, let a = arena, time - g.stamp > 0.12 {
            g.rebuild(walls: walls, arena: a, time: time)
        }
        for b in bikes where b.alive {
            let usesAI = !b.isHuman || autopilot.contains(b.id) || b.playerIndex >= inputs.count
            let inp = usesAI ? (ai[b.id]?.update(world: self, bike: b, dt: dt) ?? PlayerInput()) : inputs[b.playerIndex]
            simulate(b, inp, dt: dt)
        }
        if mode.isArena { bikeCollisions() }
        updateCells(dt)
        updateTrails()
        if phase == .running { checkEnd(dt) }
        if mode.isRace && raceEndTimer >= 0 {
            raceEndTimer -= dt
            if raceEndTimer <= 0 && phase == .running {
                phase = .over
                finalizeRace()
                events.append(.roundOver(winner: winner))
            }
        }
        recordAccum += dt
        if recordAccum >= 1.0 / 60.0 {
            recordAccum = 0
            replay.record(time: time, bikes: bikes)
        }
    }

    private func rebuildWalls() {
        walls.removeAll(keepingCapacity: true)
        if mode.isArena {
            let tail = tailTime
            for b in bikes {
                b.trail.appendWalls(tailTime: tail, now: time, scratch: &scratch, into: &walls)
            }
        }
        arena?.appendHazards(time: time, into: &walls)
    }

    /// Human riders get a small top speed edge so rivals can be caught and passed.
    public static let humanEdge: Float = 1.3

    /// Slipstream 0...1: strongest right behind another vehicle going the same way.
    private func slipstream(_ b: Bike) -> Float {
        let f = b.forward2
        let p = xz(b.pos)
        var best: Float = 0
        for o in bikes where o.id != b.id && o.alive {
            let d = xz(o.pos) - p
            let ahead = simd_dot(d, f)
            guard ahead > 1.5 && ahead < 20 else { continue }
            let side = abs(simd_dot(d, Vec2(-f.y, f.x)))
            guard side < 2.6, simd_dot(o.forward2, f) > 0.8 else { continue }
            best = max(best, (1 - ahead / 20) * (1 - side / 2.6))
        }
        return saturate(best * 1.6)
    }

    private func aiSpeedScale(_ b: Bike) -> Float {
        guard !b.isHuman, let c = ai[b.id] else { return 1 }
        var s = c.speedScale
        // Rivals never out-run the fastest human vehicle on raw top speed.
        if let ref = bikes.filter({ $0.isHuman }).map({ $0.spec.topSpeed }).max() {
            s *= min(1, ref / b.spec.topSpeed)
        }
        if mode.isRace, let t = track, let lead = bikes.first(where: { $0.isHuman }) {
            let gap = b.race.score(trackLength: t.length) - lead.race.score(trackLength: t.length)
            if gap > 40 { s *= 0.93 } else if gap < -150 { s *= 1.03 }
        }
        return s
    }

    private func simulate(_ b: Bike, _ inp: PlayerInput, dt: Float) {
        let classic = controlMode == .classic
        b.turnCooldown -= dt
        var slope: Float = 0
        var turnedNow = false

        if classic {
            for _ in 0..<inp.turnLeft { b.turnQueue.append(-1) }
            for _ in 0..<inp.turnRight { b.turnQueue.append(1) }
            if b.turnQueue.count > 3 { b.turnQueue.removeFirst(b.turnQueue.count - 3) }
            if !b.turnQueue.isEmpty && b.turnCooldown <= 0 && b.grounded {
                let dirn = b.turnQueue.removeFirst()
                b.heading = wrapAngle(b.heading + Float(dirn) * .pi / 2)
                b.turnCooldown = 0.07
                b.lean = Float(dirn) * 0.62
                b.stats.turns += 1
                turnedNow = true
                events.append(.turn(bike: b.id))
            }
            b.steer = 0
        } else {
            let target = clampf(inp.steer, -1, 1)
            b.steer += (target - b.steer) * min(1, dt * 10)
            let rate = b.spec.turnRate * (b.braking ? 1.3 : 1) * (b.boosting ? 0.85 : 1) * (b.grounded ? 1 : 0.4)
            b.heading = wrapAngle(b.heading + b.steer * rate * dt)
        }

        // Boost / brake
        let wantsBoost = inp.boost && b.energy > 0.02
        if wantsBoost && !b.boosting { events.append(.boostStart(bike: b.id)) }
        b.boosting = wantsBoost
        if b.boosting {
            b.energy = max(0, b.energy - b.spec.boostDrain * dt)
            b.stats.boostTime += dt
        } else {
            b.energy = min(1, b.energy + (mode.isRace ? 0.12 : 0.05) * dt)
        }
        b.draft += (slipstream(b) - b.draft) * min(1, dt * 6)
        if b.isHuman { b.energy = min(1, b.energy + 0.22 * b.draft * dt) }
        b.braking = inp.brake
        var target = b.spec.topSpeed * aiSpeedScale(b) * (b.isHuman ? World.humanEdge : 1)
        if b.boosting { target *= 1 + (b.spec.boostMultiplier - 1) * 1.35 }
        if b.isHuman { target *= 1 + 0.18 * b.draft }   // rivals do not draft each other
        if b.braking { target *= 0.5 }
        if phase == .over && mode.isRace && b.race.finished { target *= 0.6 }
        var acc: Float = target > b.speed ? b.spec.accel * (b.isHuman ? 1.6 : 1) : 28
        if b.boosting && target > b.speed { acc *= 1.8 }
        b.speed += clampf(target - b.speed, -acc * dt, acc * dt)

        // Visual smoothing
        let leanTarget: Float = classic ? 0 : b.steer * 0.6 * saturate(b.speed / 18)
        b.lean += (leanTarget - b.lean) * min(1, dt * (classic ? 3.2 : 7))
        let speedK = saturate(b.speed / 18)
        let bodyTarget = classic ? clampf(b.lean / 0.55, -1, 1) : b.steer * speedK
        b.riderLean += (bodyTarget - b.riderLean) * min(1, dt * 5)
        let surgeTarget: Float = b.boosting ? 1 : (b.braking ? -0.7 : 0)
        b.surge += (surgeTarget - b.surge) * min(1, dt * 4)
        b.visualHeading += wrapAngle(b.heading - b.visualHeading) * min(1, dt * (classic ? 16 : 30))
        b.wheelSpin += b.speed * dt / 0.6

        // Movement
        let d = b.forward2
        let old = b.pos
        let old2 = xz(old)
        var np2 = old2 + d * b.speed * dt
        var ny = old.y
        if let a = arena, a.hasTerrain {
            let g = a.ground(np2.x, np2.y)
            if b.grounded {
                if g - old.y > 1.0 {
                    crash(b, at: old, cause: .cliff, killer: nil)
                    return
                }
                if g < old.y - 0.6 {
                    b.grounded = false
                    ny = old.y + b.vy * dt
                    b.stats.jumps += 1
                    events.append(.jump(bike: b.id))
                } else {
                    b.vy = (g - old.y) / dt
                    ny = g
                }
            } else {
                b.vy -= World.gravity * dt
                ny = old.y + b.vy * dt
                if ny <= g {
                    if g - old.y > 1.0 {
                        crash(b, at: old, cause: .cliff, killer: nil)
                        return
                    }
                    ny = g
                    b.grounded = true
                    b.vy = 0
                    events.append(.land(bike: b.id))
                }
            }
            slope = b.speed > 1 ? (b.grounded ? (ny - old.y) / (b.speed * dt) : b.vy / b.speed) : 0
        }
        b.pitch += (atanf(slope) - b.pitch) * min(1, dt * 12)

        if mode.isArena || mode == .showcase {
            // Trail / hazard collisions (nose probe slightly ahead).
            let probe = np2 + d * 0.9
            for w in walls {
                if w.owner == b.id && w.headDist < 3.0 { continue }
                if let (t, u) = segmentIntersect(old2, probe, w.a, w.b) {
                    let wy = lerpf(w.ya, w.yb, u)
                    if ny < wy + w.h - 0.25 && ny + 1.3 > wy {
                        let hit = old2 + (probe - old2) * t - d * 0.6
                        let cause: DeathCause = w.owner < 0 ? .hazard : (w.owner == b.id ? .ownTrail : .trail)
                        crash(b, at: Vec3(hit.x, ny, hit.y), cause: cause,
                              killer: (w.owner >= 0 && w.owner != b.id) ? w.owner : nil)
                        return
                    }
                }
                if w.owner < 0 && ny < w.h && pointSegmentDistance(np2, w.a, w.b) < 0.9 {
                    crash(b, at: Vec3(np2.x, ny, np2.y), cause: .hazard, killer: nil)
                    return
                }
            }
            if let a = arena, a.isOutside(np2, time: time) {
                crash(b, at: Vec3(np2.x, ny, np2.y), cause: .boundary, killer: nil)
                return
            }
        }

        if let t = track {
            raceProgress(b, t, &np2, dt: dt)
        }

        b.pos = Vec3(np2.x, ny, np2.y)
        b.stats.distance += b.speed * dt
        b.stats.topSpeed = max(b.stats.topSpeed, b.speed)
        b.stats.survival = time
        b.updateTrail(time: time, slope: slope, force: turnedNow)
    }

    private func raceProgress(_ b: Bike, _ t: Track, _ np2: inout Vec2, dt: Float) {
        var r = b.race
        r.scrapeCooldown -= dt
        let (idx, along, lat) = t.locate(np2, hint: r.trackIndex)
        let limit = t.halfWidth - 0.9
        if abs(lat) > limit {
            let tan = t.tangents[idx]
            let side: Float = lat > 0 ? 1 : -1
            np2 -= rightOf(tan) * (lat - side * limit)
            let travel: Float = simd_dot(b.forward2, tan) >= 0 ? 1 : -1
            let th = headingFromDir(tan * travel)
            b.heading = wrapAngle(th + wrapAngle(b.heading - th) * 0.4)
            b.speed *= (1 - 2.2 * dt)
            if r.scrapeCooldown <= 0 {
                r.scrapeCooldown = 0.18
                events.append(.scrape(bike: b.id, pos: Vec3(np2.x, 0.4, np2.y)))
            }
        }
        let oldAlong = r.along
        r.trackIndex = idx
        r.along = along
        r.lateral = lat
        let L = t.length
        let wrapped = oldAlong > L - 80 && along < 80
        if r.nextCheckpoint == 0 {
            if wrapped {
                if r.lap >= 1 {
                    let lapTime = time - r.lapStart
                    r.lapTimes.append(lapTime)
                    let isBest = lapTime < r.bestLap
                    r.bestLap = min(r.bestLap, lapTime)
                    if b.isHuman && b.playerIndex == 0, let g = ghost, !r.finished {
                        g.lapCompleted(bike: b, lapTime: lapTime)
                    }
                    events.append(.lap(bike: b.id, time: lapTime, best: isBest))
                }
                r.lap += 1
                r.lapStart = time
                r.nextCheckpoint = 1
                if r.lap > settings.laps {
                    r.lap = settings.laps
                    r.finished = true
                    r.finishTime = time
                    finishOrder.append(b.id)
                    r.place = finishOrder.count
                    autopilot.insert(b.id)
                    events.append(.finish(bike: b.id, place: r.place))
                }
            }
        } else {
            let cpd = t.checkpoints[r.nextCheckpoint]
            if !wrapped && oldAlong < cpd && along >= cpd && along - oldAlong < 40 {
                r.lastSplit = time - r.lapStart
                r.nextCheckpoint = (r.nextCheckpoint + 1) % t.checkpoints.count
                events.append(.checkpoint(bike: b.id))
            }
        }
        if b.isHuman && b.playerIndex == 0 && r.lap >= 1 && !r.finished, let g = ghost {
            g.record(bike: b, lapTime: time - r.lapStart, dt: dt)
        }
        b.race = r
    }

    private func crash(_ b: Bike, at p: Vec3, cause: DeathCause, killer: Int?) {
        guard b.alive else { return }
        b.alive = false
        b.deathTime = time
        b.deathPos = p
        b.cause = cause
        b.killer = killer
        b.pos = p
        b.speed = 0
        b.boosting = false
        b.trail.stopGrowing(at: TrailPoint(p: p, t: time, w: b.trailWidth), time: time)
        if let k = killer, let kb = bike(k) { kb.stats.kills += 1 }
        events.append(.derezz(bike: b.id, pos: p, color: Palette.rgb(b.colorIndex, time: time), killer: killer))
    }

    private func bikeCollisions() {
        for i in 0..<bikes.count where bikes[i].alive {
            for j in (i + 1)..<bikes.count where bikes[j].alive {
                let a = bikes[i], c = bikes[j]
                if abs(a.pos.y - c.pos.y) < 1.5 && simd_distance(xz(a.pos), xz(c.pos)) < 1.6 {
                    let mid = (a.pos + c.pos) * 0.5
                    crash(a, at: mid, cause: .collision, killer: nil)
                    crash(c, at: mid, cause: .collision, killer: nil)
                }
            }
        }
    }

    private func updateCells(_ dt: Float) {
        guard let a = arena, !cells.isEmpty else { return }
        for k in 0..<cells.count {
            cells[k].phase += dt
            if cells[k].active {
                for b in bikes where b.alive {
                    let c = cells[k].pos
                    if abs(b.pos.y - c.y) < 2.5 && simd_distance(xz(b.pos), xz(c)) < 3.2 {
                        b.energy = min(1, b.energy + 0.5)
                        b.stats.cells += 1
                        cells[k].active = false
                        cells[k].respawn = 6
                        events.append(.pickup(bike: b.id, pos: c))
                        break
                    }
                }
                if cells[k].active && a.isOutside(xz(cells[k].pos), time: time, margin: 3) {
                    cells[k].active = false
                    cells[k].respawn = 1
                }
            } else {
                cells[k].respawn -= dt
                if cells[k].respawn <= 0 {
                    cells[k].pos = a.randomCellPoint(rng: &rng, time: time)
                    cells[k].active = true
                }
            }
        }
    }

    private func updateTrails() {
        let fade = trailFade
        for b in bikes {
            let tr = b.trail
            if tr.dissolveStart >= 0 {
                if time - tr.dissolveStart > Trail.dissolveTime && !tr.points.isEmpty { tr.clearAll() }
            } else if fade > 0 {
                tr.prune(tailTime: time - fade)
            }
        }
    }

    private func checkEnd(_ dt: Float) {
        if mode.isArena {
            let alive = bikes.filter { $0.alive }
            let threshold = bikes.count > 1 ? 1 : 0
            if alive.count <= threshold || time > timeLimit {
                phase = .over
                winner = alive.count == 1 ? alive[0].id : nil
                if alive.count > 1 {
                    // Time limit: most kills wins, otherwise a draw.
                    let best = alive.max { $0.stats.kills < $1.stats.kills }
                    if let b = best, alive.filter({ $0.stats.kills == b.stats.kills }).count == 1 { winner = b.id }
                }
                for b in bikes { autopilot.insert(b.id) }
                events.append(.roundOver(winner: winner))
            }
        } else if mode.isRace {
            let humans = bikes.filter { $0.isHuman }
            let allHumansDone = !humans.isEmpty && humans.allSatisfy { $0.race.finished }
            let allDone = bikes.allSatisfy { $0.race.finished }
            if (allHumansDone || allDone) && raceEndTimer < 0 {
                raceEndTimer = allDone ? 2.0 : 5.0
            }
        }
    }

    private func finalizeRace() {
        guard let t = track else { return }
        let ranked = bikes.sorted { a, b in
            if a.race.finished && b.race.finished { return a.race.finishTime < b.race.finishTime }
            return a.race.score(trackLength: t.length) > b.race.score(trackLength: t.length)
        }
        for (i, b) in ranked.enumerated() { b.race.place = i + 1 }
        winner = ranked.first?.id
    }

    /// Live race standings (1-based place per bike id).
    public func updateRacePlaces() {
        guard let t = track, phase != .over else { return }
        let ranked = bikes.sorted { a, b in
            if a.race.finished && b.race.finished { return a.race.finishTime < b.race.finishTime }
            return a.race.score(trackLength: t.length) > b.race.score(trackLength: t.length)
        }
        for (i, b) in ranked.enumerated() { b.race.place = i + 1 }
    }

    // MARK: Queries

    /// Distance from origin along dir to the nearest lethal obstacle (used by AI).
    public func rayDistance(origin: Vec2, y: Float, dir: Vec2, maxDist: Float, selfId: Int) -> Float {
        var best = maxDist
        if let a = arena { best = min(best, a.boundaryRay(origin, dir, time: time)) }
        for w in walls {
            if w.owner == selfId && w.headDist < 3.0 { continue }
            if let (t, u) = raySegment(origin, dir, w.a, w.b), t < best {
                let wy = lerpf(w.ya, w.yb, u)
                if y < wy + w.h - 0.25 && y + 1.3 > wy { best = t }
            }
        }
        if let a = arena, a.hasTerrain {
            var s: Float = 2
            while s < best {
                let p = origin + dir * s
                if a.ground(p.x, p.y) - y > 1.0 { best = s; break }
                s += 2
            }
        }
        return max(0, best)
    }

    /// True if moving from a to b would hit a lethal wall (AI path simulation).
    public func segmentBlocked(_ a: Vec2, _ b: Vec2, y: Float, selfId: Int) -> Bool {
        for w in walls {
            if w.owner == selfId && w.headDist < 3.0 { continue }
            if let (_, u) = segmentIntersect(a, b, w.a, w.b) {
                let wy = lerpf(w.ya, w.yb, u)
                if y < wy + w.h - 0.25 && y + 1.3 > wy { return true }
            }
        }
        if let ar = arena, ar.hasTerrain {
            if ar.ground(b.x, b.y) - y > 1.0 { return true }
        }
        return false
    }

    /// Distance from a point to the nearest lethal wall (for trail crackle audio / HUD warnings).
    public func nearestWallDistance(_ p: Vec2, y: Float, selfId: Int) -> Float {
        var best: Float = 1e9
        for w in walls {
            if w.owner == selfId && w.headDist < 6 { continue }
            best = min(best, pointSegmentDistance(p, w.a, w.b))
        }
        return best
    }
}
