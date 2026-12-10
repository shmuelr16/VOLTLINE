import Foundation
import simd

public struct TrailPoint {
    public var p: Vec3
    public var t: Float
    /// Visual wall thickness at this point (boosting makes the wall thinner).
    public var w: Float
    public init(p: Vec3, t: Float, w: Float) { self.p = p; self.t = t; self.w = w }

    @inline(__always) static func lerp(_ a: TrailPoint, _ b: TrailPoint, _ f: Float) -> TrailPoint {
        TrailPoint(p: a.p + (b.p - a.p) * f, t: a.t + (b.t - a.t) * f, w: a.w + (b.w - a.w) * f)
    }
}

/// A lethal 2D wall segment with a vertical extent, used for collision and AI raycasts.
public struct WallSeg {
    public var a: Vec2
    public var b: Vec2
    public var ya: Float
    public var yb: Float
    public var h: Float
    /// Bike id that owns the wall, or -1 for arena hazards.
    public var owner: Int
    /// Trail length between this segment's near end and the owner's bike.
    public var headDist: Float
}

/// The energy wall a bike leaves behind. Points are committed when the bike changes
/// direction / slope / boost state; between commits the wall is a straight segment.
public final class Trail {
    public static let height: Float = 2.6
    public static let normalWidth: Float = 0.42
    public static let boostWidth: Float = 0.16
    public static let dissolveTime: Float = 1.2

    public let owner: Int
    /// Live (unfaded) committed points, oldest first.
    public private(set) var points: [TrailPoint] = []
    /// Every point committed this round, used for the replay camera.
    public private(set) var archive: [TrailPoint] = []
    /// Live head that follows the bike.
    public var head: TrailPoint
    public var growing = true
    public var lethal = true
    /// World time the owner derezzed (trail dissolves afterwards), -1 while alive.
    public var dissolveStart: Float = -1

    public init(owner: Int, start: Vec3, time: Float, width: Float) {
        self.owner = owner
        let p = TrailPoint(p: start, t: time, w: width)
        points = [p]
        archive = [p]
        head = p
    }

    public func commit(_ pt: TrailPoint) {
        points.append(pt)
        archive.append(pt)
        head = pt
    }

    public func stopGrowing(at pt: TrailPoint, time: Float) {
        commit(pt)
        growing = false
        lethal = false
        dissolveStart = time
    }

    /// Removes points that are entirely older than `tailTime`.
    public func prune(tailTime: Float) {
        var remove = 0
        while points.count - remove >= 2 && points[remove + 1].t < tailTime { remove += 1 }
        if remove > 0 { points.removeFirst(remove) }
    }

    public func clearAll() {
        points.removeAll()
        growing = false
        lethal = false
    }

    /// Builds the visible polyline between tailTime and headTime, clipping the oldest
    /// segment so fading is continuous. Works on live points or the replay archive.
    public static func polyline(points: [TrailPoint], head: TrailPoint?, tailTime: Float, headTime: Float,
                                into out: inout [TrailPoint]) {
        out.removeAll(keepingCapacity: true)
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if points[mid].t < tailTime { lo = mid + 1 } else { hi = mid }
        }
        var prev: TrailPoint? = lo > 0 ? points[lo - 1] : nil
        var i = lo
        while i < points.count && points[i].t <= headTime {
            let k = points[i]
            if out.isEmpty, let pv = prev, pv.t < tailTime, k.t > pv.t {
                out.append(TrailPoint.lerp(pv, k, (tailTime - pv.t) / (k.t - pv.t)))
            }
            out.append(k)
            prev = k
            i += 1
        }
        if let h = head, h.t >= tailTime {
            if out.isEmpty, let pv = prev, pv.t < tailTime, h.t > pv.t {
                out.append(TrailPoint.lerp(pv, h, (tailTime - pv.t) / (h.t - pv.t)))
            }
            if let last = out.last, simd_distance_squared(last.p, h.p) < 1e-6 {
                // Head coincides with the last committed point.
            } else {
                out.append(h)
            }
        }
    }

    /// Convenience for the live wall.
    public func livePolyline(tailTime: Float, now: Float, into out: inout [TrailPoint]) {
        Trail.polyline(points: points, head: growing ? head : nil, tailTime: tailTime, headTime: now, into: &out)
    }

    /// Appends lethal wall segments of the live trail.
    public func appendWalls(tailTime: Float, now: Float, scratch: inout [TrailPoint], into walls: inout [WallSeg]) {
        guard lethal else { return }
        livePolyline(tailTime: tailTime, now: now, into: &scratch)
        let n = scratch.count
        if n < 2 { return }
        var dist: Float = 0
        var k = n - 2
        while k >= 0 {
            let a = scratch[k], b = scratch[k + 1]
            let a2 = xz(a.p), b2 = xz(b.p)
            walls.append(WallSeg(a: a2, b: b2, ya: a.p.y, yb: b.p.y, h: Trail.height, owner: owner, headDist: dist))
            dist += simd_distance(a2, b2)
            k -= 1
        }
    }
}
