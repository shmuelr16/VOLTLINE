import Foundation
import simd

public enum DeathCause: String {
    case none, trail, ownTrail, boundary, cliff, hazard, collision
}

public struct BikeStats {
    public var distance: Float = 0
    public var topSpeed: Float = 0
    public var boostTime: Float = 0
    public var cells: Int = 0
    public var kills: Int = 0
    public var survival: Float = 0
    public var turns: Int = 0
    public var jumps: Int = 0
    public init() {}

    public mutating func add(_ o: BikeStats) {
        distance += o.distance
        topSpeed = max(topSpeed, o.topSpeed)
        boostTime += o.boostTime
        cells += o.cells
        kills += o.kills
        survival += o.survival
        turns += o.turns
        jumps += o.jumps
    }
}

public struct RaceProgress {
    public var lap: Int = 0                // 0 = before start line
    public var nextCheckpoint: Int = 0     // 0 = finish/start line is next
    public var lapStart: Float = 0
    public var lapTimes: [Float] = []
    public var finished = false
    public var finishTime: Float = 0
    public var place: Int = 0
    public var trackIndex: Int = 0
    public var along: Float = 0            // distance along track within lap
    public var lateral: Float = 0
    public var bestLap: Float = .infinity
    public var lastSplit: Float = 0
    public var scrapeCooldown: Float = 0
    public init() {}
    /// Total race progress used for ranking.
    public func score(trackLength: Float) -> Float {
        if finished { return 1e9 - finishTime }
        return Float(lap) * trackLength + (lap == 0 ? along - trackLength : along)
    }
}

public final class Bike {
    public let id: Int
    public let name: String
    public let isHuman: Bool
    /// 0 / 1 for local players, -1 for AI.
    public let playerIndex: Int
    public let colorIndex: Int
    public let spec: BikeSpec

    public var pos: Vec3
    public var heading: Float
    public var speed: Float = 0
    public var vy: Float = 0
    public var grounded = true
    public var pitch: Float = 0

    public var alive = true
    public var deathTime: Float = 0
    public var deathPos: Vec3 = .zero
    public var killer: Int? = nil
    public var cause: DeathCause = .none

    public var energy: Float = 1
    public var boosting = false
    public var braking = false
    public var steer: Float = 0
    public var lean: Float = 0
    /// Visual only: rider body lean into the turn (-1 left ... 1 right), lags the vehicle a little.
    public var riderLean: Float = 0
    /// Visual only: 1 = full boost (rider tucks, nose lifts), negative = braking.
    public var surge: Float = 0
    /// Slipstream strength 0...1 while riding close behind another vehicle.
    public var draft: Float = 0
    public var visualHeading: Float
    public var wheelSpin: Float = 0
    public var turnCooldown: Float = 0
    public var turnQueue: [Int] = []

    public var trail: Trail
    var commitHeading: Float
    var commitSlope: Float = 0
    var commitBoost = false
    var commitPos: Vec3

    public var stats = BikeStats()
    public var race = RaceProgress()

    public init(id: Int, name: String, isHuman: Bool, playerIndex: Int, colorIndex: Int, spec: BikeSpec,
                pos: Vec3, heading: Float, time: Float) {
        self.id = id
        self.name = name
        self.isHuman = isHuman
        self.playerIndex = playerIndex
        self.colorIndex = colorIndex
        self.spec = spec
        self.pos = pos
        self.heading = heading
        self.visualHeading = heading
        self.commitHeading = heading
        self.commitPos = pos
        self.trail = Trail(owner: id, start: pos, time: time, width: Trail.normalWidth)
    }

    public var forward2: Vec2 { dirFromHeading(heading) }
    public var forward3: Vec3 { let d = forward2; return Vec3(d.x, 0, d.y) }
    public var trailWidth: Float { boosting ? Trail.boostWidth : Trail.normalWidth }

    /// Resets the trail to start at the current position (used at round start / race spawn).
    public func resetTrail(time: Float) {
        trail = Trail(owner: id, start: pos, time: time, width: trailWidth)
        commitHeading = heading
        commitPos = pos
        commitSlope = 0
        commitBoost = boosting
    }

    /// Commits a trail point if the bike has changed direction enough since the last commit.
    func updateTrail(time: Float, slope: Float, force: Bool) {
        let pt = TrailPoint(p: pos, t: time, w: trailWidth)
        let dist = simd_distance(xz(pos), xz(commitPos))
        let turned = abs(wrapAngle(heading - commitHeading)) > 0.045
        let sloped = abs(slope - commitSlope) > 0.04
        let boostChanged = boosting != commitBoost
        if force || ((turned || sloped || boostChanged) && dist > 0.05) || dist > 30 {
            trail.commit(pt)
            commitHeading = heading
            commitPos = pos
            commitSlope = slope
            commitBoost = boosting
        } else {
            trail.head = pt
        }
    }
}
