import Foundation
import simd

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>
public typealias Vec4 = SIMD4<Float>

@inline(__always) public func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { min(max(x, a), b) }
@inline(__always) public func lerpf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) public func saturate(_ x: Float) -> Float { min(max(x, 0), 1) }
@inline(__always) public func smoothstepf(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = saturate((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}

/// Wraps an angle to (-pi, pi].
@inline(__always) public func wrapAngle(_ a: Float) -> Float {
    var x = fmodf(a + .pi, 2 * .pi)
    if x < 0 { x += 2 * .pi }
    return x - .pi
}

/// Heading convention: heading h points along (cos h, sin h) in the XZ plane.
/// Increasing heading turns the rider to the right (Y-up, right-handed).
@inline(__always) public func dirFromHeading(_ h: Float) -> Vec2 { Vec2(cosf(h), sinf(h)) }
@inline(__always) public func headingFromDir(_ d: Vec2) -> Float { atan2f(d.y, d.x) }
@inline(__always) public func rightOf(_ d: Vec2) -> Vec2 { Vec2(-d.y, d.x) }
@inline(__always) public func cross2(_ a: Vec2, _ b: Vec2) -> Float { a.x * b.y - a.y * b.x }
@inline(__always) public func xz(_ v: Vec3) -> Vec2 { Vec2(v.x, v.z) }
@inline(__always) public func v3(_ p: Vec2, _ y: Float) -> Vec3 { Vec3(p.x, y, p.y) }

/// Segment/segment intersection. Returns (t along p0->p1, u along q0->q1) when they cross.
@inline(__always)
public func segmentIntersect(_ p0: Vec2, _ p1: Vec2, _ q0: Vec2, _ q1: Vec2) -> (Float, Float)? {
    let r = p1 - p0
    let s = q1 - q0
    let denom = cross2(r, s)
    if abs(denom) < 1e-9 { return nil }
    let qp = q0 - p0
    let t = cross2(qp, s) / denom
    let u = cross2(qp, r) / denom
    if t >= 0 && t <= 1 && u >= 0 && u <= 1 { return (t, u) }
    return nil
}

/// Ray (origin o, unit dir d) against segment a-b. Returns (distance, u along segment).
@inline(__always)
public func raySegment(_ o: Vec2, _ d: Vec2, _ a: Vec2, _ b: Vec2) -> (Float, Float)? {
    let s = b - a
    let denom = cross2(d, s)
    if abs(denom) < 1e-9 { return nil }
    let ao = a - o
    let t = cross2(ao, s) / denom
    let u = cross2(ao, d) / denom
    if t >= 0 && u >= 0 && u <= 1 { return (t, u) }
    return nil
}

@inline(__always)
public func pointSegmentDistance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Float {
    let ab = b - a
    let l2 = simd_length_squared(ab)
    if l2 < 1e-9 { return simd_length(p - a) }
    let t = saturate(simd_dot(p - a, ab) / l2)
    return simd_length(p - (a + ab * t))
}

/// Small deterministic RNG (SplitMix64) so rounds and cities are reproducible.
public struct RNG {
    public var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Uniform in [0, 1).
    public mutating func float() -> Float { Float(next() >> 40) / Float(1 << 24) }
    public mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * float() }
    public mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    public mutating func chance(_ p: Float) -> Bool { float() < p }
}
