import Foundation
import simd

/// A closed race circuit through the Vault city, defined by a Catmull-Rom spline
/// and resampled at uniform spacing.
public final class Track {
    public let kind: TrackKind
    public let halfWidth: Float = 11
    public let spacing: Float = 2
    public private(set) var pts: [Vec2] = []
    public private(set) var tangents: [Vec2] = []
    public private(set) var cum: [Float] = []
    public private(set) var length: Float = 0
    public private(set) var checkpoints: [Float] = []
    public let controlPoints: [Vec2]

    public static func controlPoints(for kind: TrackKind) -> [Vec2] {
        switch kind {
        case .vaultLoop:
            return [Vec2(0, -160), Vec2(160, -170), Vec2(260, -110), Vec2(290, 10), Vec2(240, 120),
                    Vec2(120, 150), Vec2(60, 230), Vec2(-60, 260), Vec2(-180, 220), Vec2(-250, 110),
                    Vec2(-240, -20), Vec2(-150, -110)]
        case .cacheRun:
            return [Vec2(0, -120), Vec2(120, -130), Vec2(170, -70), Vec2(110, -20), Vec2(150, 50),
                    Vec2(220, 90), Vec2(180, 170), Vec2(60, 160), Vec2(0, 90), Vec2(-70, 150),
                    Vec2(-170, 150), Vec2(-200, 60), Vec2(-120, 0), Vec2(-190, -70), Vec2(-130, -140)]
        case .neonOval:
            return (0..<14).map { k in
                let a = -Float.pi / 2 + Float(k) / 14 * 2 * .pi
                return Vec2(cosf(a) * 340, sinf(a) * 175)
            }
        case .skylineSprint:
            return [Vec2(0, -95), Vec2(200, -100), Vec2(360, -90), Vec2(445, -20), Vec2(430, 70), Vec2(330, 110),
                    Vec2(170, 100), Vec2(80, 100), Vec2(20, 150), Vec2(-40, 100), Vec2(-170, 100), Vec2(-330, 110),
                    Vec2(-430, 70), Vec2(-445, -20), Vec2(-360, -90), Vec2(-200, -100)]
        case .serpent:
            var p: [Vec2] = []
            for k in 0...7 { p.append(Vec2(-315 + Float(k) * 90, -115 + (k % 2 == 0 ? -30 : 30))) }
            p.append(Vec2(430, 0))
            for k in 0...7 { p.append(Vec2(315 - Float(k) * 90, 125 + (k % 2 == 0 ? 30 : -30))) }
            p.append(Vec2(-430, 0))
            return p
        }
    }

    public init(kind: TrackKind) {
        self.kind = kind
        controlPoints = Track.controlPoints(for: kind)
        build()
    }

    private func build() {
        let cp = controlPoints
        let n = cp.count
        var dense: [Vec2] = []
        let sub = 60
        for i in 0..<n {
            let p0 = cp[(i - 1 + n) % n], p1 = cp[i], p2 = cp[(i + 1) % n], p3 = cp[(i + 2) % n]
            for s in 0..<sub {
                let t = Float(s) / Float(sub)
                let t2 = t * t, t3 = t2 * t
                let a: Vec2 = p1 * 2
                let b: Vec2 = (p2 - p0) * t
                var c: Vec2 = p0 * 2 - p1 * 5
                c += p2 * 4 - p3
                var d: Vec2 = p1 * 3 - p0
                d += p3 - p2 * 3
                let sum: Vec2 = a + b + c * t2 + d * t3
                dense.append(sum * 0.5)
            }
        }
        // Resample uniformly by arc length.
        var denseCum: [Float] = [0]
        for i in 1...dense.count {
            denseCum.append(denseCum[i - 1] + simd_distance(dense[i - 1], dense[i % dense.count]))
        }
        let total = denseCum.last!
        let count = Int(total / spacing)
        let step = total / Float(count)
        var j = 0
        pts.reserveCapacity(count)
        for k in 0..<count {
            let d = Float(k) * step
            while j < dense.count - 1 && denseCum[j + 1] < d { j += 1 }
            let segLen = denseCum[j + 1] - denseCum[j]
            let f = segLen > 0 ? (d - denseCum[j]) / segLen : 0
            let a = dense[j], b = dense[(j + 1) % dense.count]
            pts.append(a + (b - a) * f)
            cum.append(d)
        }
        length = total
        for k in 0..<pts.count {
            let a = pts[(k - 1 + pts.count) % pts.count], b = pts[(k + 1) % pts.count]
            tangents.append(simd_normalize(b - a))
        }
        let cpCount = 6
        checkpoints = (0..<cpCount).map { Float($0) * length / Float(cpCount) }
    }

    public var sampleCount: Int { pts.count }

    @inline(__always) public func index(at dist: Float) -> Int {
        var d = fmodf(dist, length)
        if d < 0 { d += length }
        return min(pts.count - 1, Int(d / (length / Float(pts.count))))
    }

    public func point(at dist: Float) -> Vec2 {
        var d = fmodf(dist, length)
        if d < 0 { d += length }
        let fi = d / (length / Float(pts.count))
        let i = Int(fi) % pts.count
        let f = fi - floorf(fi)
        return pts[i] + (pts[(i + 1) % pts.count] - pts[i]) * f
    }

    public func tangent(at dist: Float) -> Vec2 { tangents[index(at: dist)] }

    /// Heading change per meter around `dist` (absolute, smoothed over `window` meters).
    public func curvature(at dist: Float, window: Float = 12) -> Float {
        let a = tangent(at: dist), b = tangent(at: dist + window)
        return abs(wrapAngle(headingFromDir(b) - headingFromDir(a))) / window
    }

    /// Local search around `hint`. Returns (index, along-distance within lap, lateral offset).
    public func locate(_ p: Vec2, hint: Int, window: Int = 45) -> (Int, Float, Float) {
        var best = hint, bestD = Float.greatestFiniteMagnitude
        let n = pts.count
        for o in -window...window {
            let i = ((hint + o) % n + n) % n
            let d = simd_distance_squared(pts[i], p)
            if d < bestD { bestD = d; best = i }
        }
        let rel = p - pts[best]
        var along = cum[best] + simd_dot(rel, tangents[best])
        if along < 0 { along += length }
        if along >= length { along -= length }
        let lateral = simd_dot(rel, rightOf(tangents[best]))
        return (best, along, lateral)
    }

    public func locateGlobal(_ p: Vec2) -> Int {
        var best = 0, bestD = Float.greatestFiniteMagnitude
        for i in 0..<pts.count {
            let d = simd_distance_squared(pts[i], p)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Minimum distance from p to the centerline (coarse, for city placement).
    public func distanceToCenterline(_ p: Vec2, stride: Int = 3) -> Float {
        var best = Float.greatestFiniteMagnitude
        var i = 0
        while i < pts.count {
            best = min(best, simd_distance_squared(pts[i], p))
            i += stride
        }
        return sqrtf(best)
    }

    public func startGrid(count: Int) -> [(Vec3, Float)] {
        (0..<count).map { i in
            let d = length - 8 - Float(i / 2) * 9 - Float(i % 2) * 4
            let p = point(at: d)
            let t = tangent(at: d)
            let lat: Float = (i % 2 == 0) ? -4.5 : 4.5
            let q = p + rightOf(t) * lat
            return (Vec3(q.x, 0, q.y), headingFromDir(t))
        }
    }
}
