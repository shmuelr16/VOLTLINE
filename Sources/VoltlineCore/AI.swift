import Foundation
import simd

/// Rival rider brain. Works for classic 90° turns, free steering and race mode.
/// Strategy: keep open space (raycasts + flood fill), cut off opponents by aiming at
/// their predicted path, grab energy cells when low, boost on open lines.
public final class AIController {
    struct Params {
        var think: Float          // seconds between strategic decisions
        var look: Float           // raycast distance
        var aggression: Float     // weight on intercepting opponents
        var flood: Bool           // uses flood fill space estimation
        var floodLimit: Int
        var noise: Float          // random score jitter (mistakes)
        var reaction: Float       // delay before reacting to danger
        var reactTime: Float      // classic: seconds of look-ahead before a wall triggers a turn
        var boostSkill: Float
        var speedScale: Float
    }

    public let bikeId: Int
    public let difficulty: Difficulty
    var p: Params
    var rng: RNG
    var thinkTimer: Float = 0
    var desired: Float = 0
    var hasDesired = false
    var dangerTimer: Float = -1
    var turnCD: Float = 0
    var boostHold: Float = 0
    var lane: Float = 0
    var laneTarget: Float = 0
    var laneTimer: Float = 0

    public init(bikeId: Int, difficulty: Difficulty, seed: UInt64) {
        self.bikeId = bikeId
        self.difficulty = difficulty
        rng = RNG(seed: seed &+ UInt64(bikeId) &* 7919)
        switch difficulty {
        case .easy:
            p = Params(think: 0.28, look: 45, aggression: 0.08, flood: false, floodLimit: 200, noise: 0.22,
                       reaction: 0.2, reactTime: 0.38, boostSkill: 0.15, speedScale: 0.82)
        case .normal:
            p = Params(think: 0.14, look: 70, aggression: 0.3, flood: true, floodLimit: 350, noise: 0.08,
                       reaction: 0.08, reactTime: 0.3, boostSkill: 0.5, speedScale: 0.9)
        case .hard:
            p = Params(think: 0.06, look: 95, aggression: 0.6, flood: true, floodLimit: 600, noise: 0.02,
                       reaction: 0.02, reactTime: 0.24, boostSkill: 0.9, speedScale: 0.96)
        }
    }

    public var speedScale: Float { p.speedScale }

    public func update(world: World, bike: Bike, dt: Float) -> PlayerInput {
        if world.mode.isRace { return raceUpdate(world: world, bike: bike, dt: dt) }
        if world.controlMode == .classic { return classicUpdate(world: world, bike: bike, dt: dt) }
        return freeUpdate(world: world, bike: bike, dt: dt)
    }

    // MARK: helpers

    private func pickTarget(_ world: World, _ bike: Bike) -> Bike? {
        var best: Bike? = nil
        var bestScore = Float.greatestFiniteMagnitude
        for o in world.bikes where o.alive && o.id != bike.id {
            var d = simd_distance(xz(o.pos), xz(bike.pos))
            if o.isHuman { d *= 0.7 }
            if d < bestScore { bestScore = d; best = o }
        }
        return best
    }

    private func nearestCell(_ world: World, _ p: Vec2, within r: Float) -> Vec2? {
        var best: Vec2? = nil
        var bd = r
        for c in world.cells where c.active {
            let d = simd_distance(xz(c.pos), p)
            if d < bd { bd = d; best = xz(c.pos) }
        }
        return best
    }

    /// World raycast plus the projected short-term paths of other bikes (avoids head-on crashes).
    private func castRay(_ world: World, _ bike: Bike, _ origin: Vec2, _ dir: Vec2) -> Float {
        var d = world.rayDistance(origin: origin, y: bike.pos.y, dir: dir, maxDist: p.look, selfId: bike.id)
        for o in world.bikes where o.alive && o.id != bike.id {
            let a = xz(o.pos)
            let b = a + o.forward2 * max(10, o.speed * 1.3)
            if let (t, _) = raySegment(origin, dir, a, b), t < d { d = t }
            let rel = a - origin
            let along = simd_dot(rel, dir)
            if along > 0 && along < d && abs(cross2(dir, rel)) < 3 { d = along }
        }
        return d
    }

    private func area(_ world: World, _ origin: Vec2, _ dir: Vec2, _ dist: Float) -> Float {
        guard p.flood, let grid = world.grid, dist > 6 else { return 0 }
        let probe = origin + dir * min(dist * 0.5, 10)
        return Float(grid.flood(from: probe, limit: p.floodLimit)) / Float(p.floodLimit)
    }

    private func dangerReady(_ danger: Bool, dt: Float) -> Bool {
        if !danger { dangerTimer = -1; return false }
        if dangerTimer < 0 { dangerTimer = p.reaction }
        dangerTimer -= dt
        return dangerTimer <= 0
    }

    // MARK: free steering

    /// Simulates holding a steering value for a short horizon. Returns (clear, travelled, end pos, end heading).
    private func simulateArc(_ world: World, _ bike: Bike, steer: Float, horizon: Float) -> (Bool, Float, Vec2, Float) {
        let steps = 10
        let sdt = horizon / Float(steps)
        var pos = xz(bike.pos)
        var h = bike.heading
        let rate = bike.spec.turnRate * (bike.boosting ? 0.85 : 1)
        let v = max(bike.speed, 12)
        var travelled: Float = 0
        for k in 0..<steps {
            h += steer * rate * sdt
            let np = pos + dirFromHeading(h) * v * sdt
            let tau = Float(k + 1) * sdt
            for o in world.bikes where o.alive && o.id != bike.id {
                let op = xz(o.pos) + o.forward2 * (o.speed * tau)
                if simd_distance_squared(op, np) < 16 { return (false, travelled, pos, h) }
            }
            if world.segmentBlocked(pos, np, y: bike.pos.y, selfId: bike.id) { return (false, travelled, pos, h) }
            if let a = world.arena, a.isOutside(np, time: world.time + 1, margin: 2.0) { return (false, travelled, pos, h) }
            travelled += v * sdt
            pos = np
        }
        return (true, travelled, pos, h)
    }

    private func freeUpdate(world: World, bike: Bike, dt: Float) -> PlayerInput {
        var inp = PlayerInput()
        let p2 = xz(bike.pos)
        thinkTimer -= dt
        let fwd = castRay(world, bike, p2, bike.forward2)
        let danger = fwd < bike.speed * 0.7 + 6
        let react = dangerReady(danger, dt: dt)
        if thinkTimer <= 0 || react || !hasDesired {
            thinkTimer = p.think * rng.range(0.8, 1.25)
            if react { dangerTimer = 0.12 }
            let target = pickTarget(world, bike)
            let cell = bike.energy < 0.6 ? nearestCell(world, p2, within: 80) : nil
            let horizon: Float = difficulty == .easy ? 0.7 : 1.1
            let cands: [Float] = [-1, -0.65, -0.35, -0.15, 0, 0.15, 0.35, 0.65, 1]
            var best = -Float.greatestFiniteMagnitude
            var bestS: Float = 0
            for s in cands {
                let (clear, travelled, end, h) = simulateArc(world, bike, steer: s, horizon: horizon)
                var score: Float
                let dir = dirFromHeading(h)
                if !clear {
                    score = travelled / (bike.speed * horizon + 1) - 3
                } else {
                    let rest = castRay(world, bike, end, dir)
                    score = saturate((travelled + rest) / (p.look + travelled))
                    score += area(world, end, dir, rest) * 0.9
                    if rest < 8 { score -= 1 }
                    if let t = target, rest > 30, simd_dot(t.forward2, dir) > -0.6 {
                        let tdist = simd_distance(xz(t.pos), p2)
                        let tp = xz(t.pos) + t.forward2 * (t.speed * 1.2 + 12)
                        let to = tp - end
                        if simd_length(to) > 1 && tdist < 120 {
                            let diff = abs(wrapAngle(headingFromDir(simd_normalize(to)) - h))
                            score += p.aggression * (1 - diff / .pi) * 0.4
                        }
                    }
                    if let c = cell, rest > 15 {
                        let diff = abs(wrapAngle(headingFromDir(simd_normalize(c - end)) - h))
                        score += 0.3 * (1 - diff / .pi)
                    }
                }
                score += (1 - abs(s)) * 0.04
                score += rng.range(-p.noise, p.noise)
                if score > best { best = score; bestS = s }
            }
            desired = bestS
            hasDesired = true
            if fwd > 60 && bike.energy > 0.35 && best > 0.6 && rng.float() < p.boostSkill * 0.5 {
                boostHold = rng.range(0.4, 1.0)
            }
            inp.brake = best < -1.5
        }
        inp.steer = desired
        boostHold -= dt
        inp.boost = boostHold > 0 && fwd > 40
        return inp
    }

    // MARK: classic 90° mode

    private func classicUpdate(world: World, bike: Bike, dt: Float) -> PlayerInput {
        var inp = PlayerInput()
        let p2 = xz(bike.pos)
        let y = bike.pos.y
        turnCD -= dt
        thinkTimer -= dt
        let fwdDir = bike.forward2
        let leftDir = dirFromHeading(bike.heading - .pi / 2)
        let rightDir = dirFromHeading(bike.heading + .pi / 2)
        let straight = castRay(world, bike, p2, fwdDir)
        let reactDist = bike.speed * p.reactTime + 3.5
        let danger = straight < reactDist
        let react = dangerReady(danger, dt: dt)
        if turnCD > 0 && !react { return finishClassic(&inp, bike: bike, straight: straight, dt: dt) }

        func sideScores() -> (Float, Float) {
            let l = castRay(world, bike, p2, leftDir)
            let r = castRay(world, bike, p2, rightDir)
            var ls = saturate(l / p.look) + area(world, p2, leftDir, l) * 1.2
            var rs = saturate(r / p.look) + area(world, p2, rightDir, r) * 1.2
            if l < 4 { ls -= 3 }
            if r < 4 { rs -= 3 }
            ls += rng.range(-p.noise, p.noise)
            rs += rng.range(-p.noise, p.noise)
            return (ls, rs)
        }

        if react {
            let (ls, rs) = sideScores()
            if ls > rs { inp.turnLeft = 1 } else { inp.turnRight = 1 }
            turnCD = 0.22
            dangerTimer = -1
        } else if thinkTimer <= 0 {
            thinkTimer = p.think * rng.range(0.9, 1.4)
            let (ls, rs) = sideScores()
            let straightScore = saturate(straight / p.look) + area(world, p2, fwdDir, straight) * 1.2
            var choice = 0
            // Seek space when the current line is getting cramped.
            if straight < p.look * 0.5 {
                if ls > straightScore + 0.25 && ls >= rs { choice = -1 }
                else if rs > straightScore + 0.25 { choice = 1 }
            }
            // Cut off the target.
            if choice == 0, let t = pickTarget(world, bike), rng.float() < p.aggression * 0.6 {
                let tp = xz(t.pos) + t.forward2 * (t.speed * 1.0)
                let rel = tp - p2
                let side = simd_dot(rel, rightOf(fwdDir))
                let ahead = simd_dot(rel, fwdDir)
                if abs(side) > 10 && ahead > -10 {
                    let dirn = side > 0 ? 1 : -1
                    let s = dirn > 0 ? rs : ls
                    if s > straightScore * 0.8 && s > 0.3 { choice = dirn }
                }
            }
            // Occasional wander for unpredictability.
            if choice == 0 && rng.float() < (difficulty == .easy ? 0.07 : 0.03) {
                let dirn = rng.chance(0.5) ? 1 : -1
                if (dirn > 0 ? rs : ls) > 0.5 { choice = dirn }
            }
            if choice < 0 { inp.turnLeft = 1; turnCD = 0.3 }
            if choice > 0 { inp.turnRight = 1; turnCD = 0.3 }
        }
        return finishClassic(&inp, bike: bike, straight: straight, dt: dt)
    }

    private func finishClassic(_ inp: inout PlayerInput, bike: Bike, straight: Float, dt: Float) -> PlayerInput {
        boostHold -= dt
        if boostHold <= 0 && straight > 70 && bike.energy > 0.4 && rng.float() < p.boostSkill * 0.02 {
            boostHold = rng.range(0.5, 1.4)
        }
        inp.boost = boostHold > 0 && straight > 35
        return inp
    }

    // MARK: race

    private func raceUpdate(world: World, bike: Bike, dt: Float) -> PlayerInput {
        var inp = PlayerInput()
        guard let track = world.track else { return inp }
        let p2 = xz(bike.pos)
        laneTimer -= dt
        if laneTimer <= 0 {
            laneTarget = rng.range(-5.5, 5.5)
            laneTimer = rng.range(2, 5)
        }
        lane += (laneTarget - lane) * min(1, dt * 0.8)
        let along = bike.race.along
        let look = 9 + bike.speed * 0.45
        let tAhead = track.tangent(at: along + look)
        let tp = track.point(at: along + look) + rightOf(tAhead) * lane
        let to = tp - p2
        let want = simd_length(to) > 0.5 ? headingFromDir(simd_normalize(to)) : bike.heading
        inp.steer = clampf(wrapAngle(want - bike.heading) * 2.4, -1, 1)
        let curv = max(track.curvature(at: along + bike.speed * 0.5, window: 14),
                       track.curvature(at: along + bike.speed * 1.1, window: 14))
        let maxSpeed = bike.spec.turnRate / max(curv, 0.0015) * 0.85
        inp.brake = bike.speed > maxSpeed * 1.08
        boostHold -= dt
        if boostHold <= 0 && !inp.brake && curv < 0.006 && bike.energy > 0.3 && rng.float() < p.boostSkill * 0.03 {
            boostHold = rng.range(0.6, 1.6)
        }
        inp.boost = boostHold > 0 && !inp.brake
        return inp
    }
}
