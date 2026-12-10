import Foundation
import simd

/// Static solid geometry of an arena (used both for the heightfield and rendering).
public struct ArenaBlock {
    public enum Kind { case box, wedge }
    public var kind: Kind
    /// Box: center of the box. Wedge: center of the footprint at ground level.
    public var center: Vec3
    /// Wedge: (length along rise, height, width). Box: full extents.
    public var size: Vec3
    /// Wedge only: direction in XZ in which the surface rises.
    public var rise: Vec2
}

struct Kicker {
    var c: Vec2
    var axis: Vec2
    var length: Float
    var width: Float
    var height: Float
}

public final class Arena {
    public let kind: ArenaKind
    public let half: Float
    public let isCircle: Bool
    public let hasTerrain: Bool
    public private(set) var blocks: [ArenaBlock] = []
    public let gridColor: Vec3
    public let wallColor: Vec3

    // Stack terminal layout
    public let plateauHalf: Float = 34
    public let plateauHeight: Float = 7
    let rampLength: Float = 42
    let rampHalfWidth: Float = 8
    var kickers: [Kicker] = []

    // Rotor layout
    public let hubRadius: Float = 10
    public let armInner: Float = 14
    public let armOuter: Float = 60
    public let armHeight: Float = 1.6
    public let armSpeed: Float = 0.32
    public let floorSpin: Float = 0.07

    public init(kind: ArenaKind) {
        self.kind = kind
        switch kind {
        case .grid:
            half = 110; isCircle = false; hasTerrain = false
            gridColor = Vec3(0.0, 0.6, 1.0); wallColor = Vec3(0.1, 0.7, 1.0)
        case .stack:
            half = 120; isCircle = false; hasTerrain = true
            gridColor = Vec3(0.45, 0.25, 1.0); wallColor = Vec3(0.5, 0.35, 1.0)
        case .rotor:
            half = 110; isCircle = true; hasTerrain = false
            gridColor = Vec3(1.0, 0.5, 0.1); wallColor = Vec3(1.0, 0.55, 0.15)
        case .collapse:
            half = 118; isCircle = false; hasTerrain = false
            gridColor = Vec3(0.9, 0.1, 0.6); wallColor = Vec3(1.0, 0.15, 0.1)
        }
        if kind == .stack { buildStack() }
    }

    private func buildStack() {
        let P = plateauHalf, H = plateauHeight
        blocks.append(ArenaBlock(kind: .box, center: Vec3(0, H / 2, 0), size: Vec3(2 * P, H, 2 * P), rise: .zero))
        let dirs: [Vec2] = [Vec2(1, 0), Vec2(-1, 0), Vec2(0, 1), Vec2(0, -1)]
        for d in dirs {
            let c = d * (P + rampLength / 2)
            blocks.append(ArenaBlock(kind: .wedge, center: Vec3(c.x, 0, c.y),
                                     size: Vec3(rampLength, H, rampHalfWidth * 2), rise: -d))
        }
        kickers = [
            Kicker(c: Vec2(78, -78), axis: Vec2(0, 1), length: 14, width: 9, height: 3),
            Kicker(c: Vec2(78, 78), axis: Vec2(-1, 0), length: 14, width: 9, height: 3),
            Kicker(c: Vec2(-78, 78), axis: Vec2(0, -1), length: 14, width: 9, height: 3),
            Kicker(c: Vec2(-78, -78), axis: Vec2(1, 0), length: 14, width: 9, height: 3)
        ]
        for k in kickers {
            blocks.append(ArenaBlock(kind: .wedge, center: Vec3(k.c.x, 0, k.c.y),
                                     size: Vec3(k.length, k.height, k.width), rise: k.axis))
        }
    }

    // MARK: Terrain

    public func ground(_ x: Float, _ z: Float) -> Float {
        guard hasTerrain else { return 0 }
        let P = plateauHalf, H = plateauHeight
        let ax = abs(x), az = abs(z)
        if ax <= P && az <= P { return H }
        var h: Float = 0
        // Ramps along the four axes.
        if az <= rampHalfWidth && ax > P && ax < P + rampLength {
            h = max(h, H * (1 - (ax - P) / rampLength))
        }
        if ax <= rampHalfWidth && az > P && az < P + rampLength {
            h = max(h, H * (1 - (az - P) / rampLength))
        }
        for k in kickers {
            let d = Vec2(x, z) - k.c
            let s = simd_dot(d, k.axis)
            let l = abs(cross2(k.axis, d))
            if abs(s) <= k.length / 2 && l <= k.width / 2 {
                h = max(h, k.height * (s + k.length / 2) / k.length)
            }
        }
        return h
    }

    // MARK: Boundary

    public func currentHalf(_ t: Float) -> Float {
        if kind == .collapse { return max(30, half - max(0, t - 8) * 0.85) }
        return half
    }

    /// Floor rotation (radians) of the rotor arena. Gameplay runs in arena-local space.
    public func floorAngle(_ t: Float) -> Float { kind == .rotor ? t * floorSpin : 0 }

    public func armAngle(_ t: Float) -> Float { t * armSpeed }

    public func isOutside(_ p: Vec2, time: Float, margin: Float = 0.6) -> Bool {
        if isCircle {
            let r = simd_length(p)
            return r > half - margin || (kind == .rotor && r < hubRadius + margin)
        }
        let h = currentHalf(time) - margin
        return abs(p.x) > h || abs(p.y) > h
    }

    /// Distance along a ray to the arena boundary (or rotor hub).
    public func boundaryRay(_ o: Vec2, _ d: Vec2, time: Float) -> Float {
        if isCircle {
            let b = simd_dot(o, d)
            let c = simd_length_squared(o) - half * half
            var t = -b + sqrtf(max(0, b * b - c))
            if kind == .rotor {
                let ch = simd_length_squared(o) - hubRadius * hubRadius
                let disc = b * b - ch
                if disc > 0 {
                    let th = -b - sqrtf(disc)
                    if th > 0 { t = min(t, th) }
                }
            }
            return max(0, t)
        }
        let h = currentHalf(time)
        var t = Float.greatestFiniteMagnitude
        if d.x > 1e-5 { t = min(t, (h - o.x) / d.x) } else if d.x < -1e-5 { t = min(t, (-h - o.x) / d.x) }
        if d.y > 1e-5 { t = min(t, (h - o.y) / d.y) } else if d.y < -1e-5 { t = min(t, (-h - o.y) / d.y) }
        return max(0, t)
    }

    /// Moving hazards (rotor sweeper beams) as lethal walls.
    public func appendHazards(time: Float, into walls: inout [WallSeg]) {
        guard kind == .rotor else { return }
        let a = armAngle(time)
        for k in 0..<2 {
            let ang = a + Float(k) * .pi
            let d = Vec2(cosf(ang), sinf(ang))
            walls.append(WallSeg(a: d * armInner, b: d * armOuter, ya: 0, yb: 0, h: armHeight, owner: -1, headDist: 999))
        }
    }

    // MARK: Spawning

    public func spawnSlots(count: Int, classic: Bool) -> [(Vec3, Float)] {
        var slots: [(Vec2, Float)] = []
        if isCircle {
            for i in 0..<count {
                let ring: Float = i < 4 ? 0.66 : 0.4
                let a = Float(i % 4) * .pi / 2 + (i < 4 ? 0 : .pi / 4)
                let p = Vec2(cosf(a), sinf(a)) * half * ring
                var h = a + .pi / 2
                if classic { h = (h / (.pi / 2)).rounded() * (.pi / 2) }
                slots.append((p, h))
            }
        } else {
            let H: Float = kind == .stack ? half * 0.8 / 0.62 : half
            let hp: Float = .pi / 2
            let pi: Float = .pi
            func s(_ x: Float, _ z: Float, _ scale: Float, _ h: Float) -> (Vec2, Float) {
                (Vec2(x * scale, z * scale), h)
            }
            let outer: [(Vec2, Float)] = [s(-0.3, -0.62, H, 0), s(0.62, -0.3, H, hp), s(0.3, 0.62, H, pi), s(-0.62, 0.3, H, -hp)]
            let ih: Float = half * 0.3
            var inner: [(Vec2, Float)] = [s(0, -1, ih, pi), s(0, 1, ih, 0), s(1, 0, ih, -hp), s(-1, 0, ih, hp)]
            if kind == .stack {
                inner = [s(0.5, -0.92, half, pi), s(-0.5, 0.92, half, 0), s(0.92, 0.5, half, -hp), s(-0.92, -0.5, half, hp)]
            }
            for i in 0..<count {
                slots.append(i < 4 ? outer[i] : inner[(i - 4) % 4])
            }
        }
        return slots.map { (Vec3($0.0.x, ground($0.0.x, $0.0.y), $0.0.y), $0.1) }
    }

    public func randomCellPoint(rng: inout RNG, time: Float) -> Vec3 {
        for _ in 0..<40 {
            var p: Vec2
            if isCircle {
                let a = rng.range(0, 2 * .pi)
                let r = rng.range(hubRadius + 8, half - 10)
                p = Vec2(cosf(a), sinf(a)) * r
            } else {
                let h = currentHalf(time) - 10
                p = Vec2(rng.range(-h, h), rng.range(-h, h))
            }
            if isOutside(p, time: time, margin: 6) { continue }
            return Vec3(p.x, ground(p.x, p.y), p.y)
        }
        return .zero
    }
}
