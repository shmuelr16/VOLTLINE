import simd
import VoltlineCore

// Procedural vehicles (light bikes and light cars) and their riders. All designs are original.
//
// Body space: x forward, y up, z to the right; the ground is y = 0 and the simulated position is
// the origin. Glow convention for vertices: 0...1 mixes in the racer color, negative values are a
// fixed-color emitter of strength -glow (headlights, screens).

enum Mat {
    static let paint = Vec3(0.022, 0.024, 0.03)
    static let panel = Vec3(0.05, 0.053, 0.062)
    static let trim = Vec3(0.1, 0.105, 0.12)
    static let rubber = Vec3(0.013, 0.013, 0.015)
    static let suit = Vec3(0.022, 0.024, 0.029)
    static let armor = Vec3(0.06, 0.063, 0.072)
    static let helmet = Vec3(0.03, 0.032, 0.038)
    static let visor = Vec3(0.004, 0.006, 0.01)
    static let seat = Vec3(0.032, 0.032, 0.036)
    static let white = Vec3(1, 1, 1)
}

/// Meshes of one vehicle. The rider and head come in `RiderPose.morphCount` poses with identical
/// topology (neutral, lean right, lean left, tuck) that the GPU blends; the head is separate so
/// first-person views can hide it.
struct VehicleParts {
    var body = MeshBuilder()
    var riders = (0..<RiderPose.morphCount).map { _ in MeshBuilder() }
    var heads = (0..<RiderPose.morphCount).map { _ in MeshBuilder() }
    var glass = MeshBuilder()
    var wheel = MeshBuilder()
}

struct VehicleDesign {
    let id: String
    let kind: VehicleKind
    var wheelRadius: Float
    var wheelWidth: Float
    /// Wheel centers in body space; wheels with z < 0 on cars are mirrored so rims face outward.
    var wheels: [Vec3]
    /// First-person eye position in body space, one per rider pose (neutral, right, left, tuck).
    var eyes: [Vec3]
    var eye: Vec3 { eyes[0] }
    /// Head yaw (radians) of the full lean poses; first-person views look into the turn by this much.
    var headTurn: Float
    /// Distance from the origin back to the tail; light walls are drawn from there.
    var tail: Float
    var build: () -> VehicleParts

    private static let cache: [String: VehicleDesign] = {
        var d: [String: VehicleDesign] = [:]
        for s in BikeCatalog.all { d[s.id] = make(s.id) }
        return d
    }()

    static func design(for id: String) -> VehicleDesign { cache[id] ?? cache["vanta"]! }

    private static func make(_ id: String) -> VehicleDesign {
        switch id {
        case "phantom": return CarFactory.design(id: id, style: .phantom)
        case "monolith": return CarFactory.design(id: id, style: .monolith)
        case "lancer": return BikeFactory.design(id: id, style: .lancer)
        case "helix": return BikeFactory.design(id: id, style: .helix)
        case "nova": return BikeFactory.design(id: id, style: .nova)
        case "wraith": return BikeFactory.design(id: id, style: .wraith)
        default: return BikeFactory.design(id: id, style: .vanta)
        }
    }
}

// MARK: Helpers

func lerp3(_ a: Vec3, _ b: Vec3, _ t: Float) -> Vec3 { a + (b - a) * t }

/// Matrix whose local x/y/z axes map to the given world axes at position p.
func basis(_ x: Vec3, _ y: Vec3, _ z: Vec3, at p: Vec3) -> Mat4 {
    Mat4(columns: (SIMD4<Float>(x.x, x.y, x.z, 0), SIMD4<Float>(y.x, y.y, y.z, 0),
                   SIMD4<Float>(z.x, z.y, z.z, 0), SIMD4<Float>(p.x, p.y, p.z, 1)))
}

/// Orthonormal frame with x along `dir` and z as close to `side` as possible.
func axisFrame(along dir: Vec3, side: Vec3, at p: Vec3) -> Mat4 {
    let x = simd_normalize(dir)
    var z = side - x * simd_dot(side, x)
    if simd_length_squared(z) < 1e-6 { z = Vec3(0, 1, 0) - x * x.y }
    z = simd_normalize(z)
    let y = simd_cross(z, x)
    return basis(x, y, z, at: p)
}

/// Component of v perpendicular to axis, normalized.
func perpendicular(_ v: Vec3, to axis: Vec3) -> Vec3 {
    let a = simd_normalize(axis)
    var p = v - a * simd_dot(v, a)
    if simd_length_squared(p) < 1e-8 { p = abs(a.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0) }
    return simd_normalize(p)
}

/// Two-bone IK: middle joint between root a and target c, bending toward `hint`.
func ikJoint(_ a: Vec3, _ c: Vec3, _ l1: Float, _ l2: Float, hint: Vec3) -> Vec3 {
    var d = simd_distance(a, c)
    let dir = d > 1e-5 ? (c - a) / d : Vec3(1, 0, 0)
    var len1 = l1, len2 = l2
    let reach = (len1 + len2) * 0.985
    if d > reach {
        let k = d / reach
        len1 *= k; len2 *= k
    }
    d = max(d, abs(len1 - len2) + 1e-3)
    let x = (len1 * len1 - len2 * len2 + d * d) / (2 * d)
    let h = sqrtf(max(0, len1 * len1 - x * x))
    return a + dir * x + perpendicular(hint, to: dir) * h
}

// MARK: Rider

struct RiderPose {
    var hip: Vec3            // pelvis center; z is the rider's centerline
    var chest: Vec3          // base of the neck / shoulder line
    var head: Vec3           // helmet center
    var hand: Vec3           // right hand grip (z > centerline)
    var foot: Vec3           // right foot (ball of the foot)
    var elbowHint: Vec3      // right elbow bend direction
    var kneeHint: Vec3       // right knee bend direction
    var lookPitch: Float = 0
    var shoulderHalf: Float = 0.19
    var gripAxis = Vec3(0, 0, 1)   // axis of the grip the right hand holds
    var lineGlow: Float = 1        // brightness of the suit light lines
    /// Upper-body transform (pelvis, torso, shoulders, head). Hands and feet stay planted; arms and legs re-solve by IK.
    var torso = Mat4.identity
    var headTurn: Float = 0        // yaw toward +z (right)
    var headPitch: Float = 0

    static let morphCount = 4

    /// Copy of this pose with the upper body rotated about `pivot` and shifted.
    func moved(pivot: Vec3, roll: Float = 0, pitch: Float = 0, shift: Vec3 = .zero, headTurn: Float = 0, headPitch: Float = 0) -> RiderPose {
        var p = self
        p.torso = Mat4.translation(pivot + shift) * Mat4.rotationX(roll) * Mat4.rotationZ(pitch) * Mat4.translation(-pivot)
        p.headTurn = headTurn
        p.headPitch = headPitch
        return p
    }

    /// Helmet center and its forward / up axes after the torso transform and head turn.
    var headFrame: (center: Vec3, fwd: Vec3, up: Vec3) {
        let lp = lookPitch + headPitch
        var fwd = simd_normalize(torso.transformDir(Vec3(cosf(lp), sinf(lp), 0)))
        let up = simd_normalize(torso.transformDir(Vec3(-sinf(lp), cosf(lp), 0)))
        let right = simd_normalize(simd_cross(fwd, up))
        fwd = simd_normalize(fwd * cosf(headTurn) + right * sinf(headTurn))
        return (torso.transformPoint(head), fwd, up)
    }
}

/// Armored rider: smooth suit, armor plates, light lines, full-face helmet with a mirrored visor.
enum RiderBuilder {
    static func build(_ p: RiderPose, body b: MeshBuilder, head hb: MeshBuilder) {
        let cz = p.hip.z
        let T = p.torso
        let hipP = T.transformPoint(p.hip), chestP = T.transformPoint(p.chest)
        let side = simd_normalize(T.transformDir(Vec3(0, 0, 1)))
        let spine = simd_normalize(chestP - hipP)
        let back = simd_normalize(simd_cross(side, spine))
        let L = simd_distance(hipP, chestP)
        func sp(_ t: Float) -> Vec3 { hipP + spine * (L * t) }
        func mirror(_ v: Vec3) -> Vec3 { Vec3(v.x, v.y, 2 * cz - v.z) }
        func mirrorDir(_ v: Vec3) -> Vec3 { Vec3(v.x, v.y, -v.z) }
        let line: Float = 0.011
        let lg = p.lineGlow

        // Torso and pelvis
        b.sweep([Section(sp(-0.08), 0.15, 0.11), Section(sp(0.18), 0.165, 0.115), Section(sp(0.42), 0.15, 0.108),
                 Section(sp(0.72), 0.195, 0.128), Section(sp(0.93), 0.205, 0.118), Section(sp(1.1), 0.14, 0.08)],
                exponent: 2.3, sides: 20, side: side, upHint: nil, color: Mat.suit, glow: 0)
        b.ellipsoid(basis(spine, back, side, at: hipP), radii: Vec3(0.13, 0.125, 0.17), color: Mat.suit, glow: 0)
        // Chest and back armor
        b.ellipsoid(basis(spine, back, side, at: sp(0.76) - back * 0.015), radii: Vec3(0.17, 0.13, 0.195),
                    color: Mat.armor, glow: 0)
        b.ellipsoid(basis(spine, back, side, at: sp(0.55) + back * 0.06), radii: Vec3(0.24, 0.065, 0.15),
                    color: Mat.armor, glow: 0)
        for t: Float in [0.3, 0.52] {
            b.ellipsoid(basis(spine, back, side, at: sp(t) + back * 0.085), radii: Vec3(0.075, 0.04, 0.12),
                        segU: 14, segV: 8, color: Mat.armor, glow: 0)
        }
        var collar: [Vec3] = []
        for k in 0...16 {
            let a = Float(k) / 16 * 2 * .pi
            collar.append(sp(1.05) + side * (cosf(a) * 0.085) + back * (sinf(a) * 0.075))
        }
        b.tube(collar, radius: [0.02], sides: 6, side: spine, color: Mat.armor, glow: 0)
        // Spine light, back chevrons and a waist belt line
        b.tube([sp(0.25) + back * 0.118, sp(0.55) + back * 0.13, sp(0.86) + back * 0.142], radius: [line],
               sides: 6, side: side, color: Mat.white, glow: lg)
        for s: Float in [1, -1] {
            let a = sp(0.3) + back * 0.1 + side * (s * 0.1)
            let c = sp(0.88) + back * 0.12 + side * (s * 0.16)
            b.tube([a, lerp3(a, c, 0.5) + back * 0.012, c], radius: [line], sides: 6, side: back, color: Mat.white, glow: lg)
            // chest front strip
            let f0 = sp(0.62) - back * 0.13 + side * (s * 0.05)
            let f1 = sp(0.86) - back * 0.122 + side * (s * 0.17)
            b.tube([f0, f1], radius: [line], sides: 6, side: back, color: Mat.white, glow: lg)
        }
        var belt: [Vec3] = []
        for k in 0...24 {
            let a = Float(k) / 24 * 2 * .pi
            belt.append(sp(0.12) + side * (cosf(a) * 0.168) + back * (sinf(a) * 0.12))
        }
        b.tube(belt, radius: [0.009], sides: 5, side: spine, color: Mat.white, glow: lg * 0.8)

        // Neck
        let hf = p.headFrame
        let headDir = simd_normalize(hf.center - chestP)
        b.tube([chestP + spine * 0.02, hf.center - headDir * 0.1], radius: [0.058, 0.05], sides: 12, side: side,
               color: Mat.suit, glow: 0)

        // Arms
        for s: Float in [1, -1] {
            let sh = chestP + side * (s * p.shoulderHalf) - spine * 0.04
            let hand = s > 0 ? p.hand : mirror(p.hand)
            let hint = s > 0 ? p.elbowHint : mirrorDir(p.elbowHint)
            let outward = Vec3(0, 0, s)
            // shoulder pad
            b.ellipsoid(basis(spine, back, side, at: sh + back * 0.025 + spine * 0.01), radii: Vec3(0.1, 0.09, 0.095),
                        color: Mat.armor, glow: 0)
            let elbow = ikJoint(sh, hand, 0.3, 0.29, hint: hint)
            let fdir = simd_normalize(hand - elbow)
            let wrist = hand - fdir * 0.075
            b.tube([sh, lerp3(sh, elbow, 0.35), lerp3(sh, elbow, 0.7), elbow], radius: [0.064, 0.059, 0.053, 0.046],
                   sides: 12, side: outward, color: Mat.suit, glow: 0)
            b.ellipsoid(center: elbow, radii: Vec3(0.046, 0.046, 0.046), segU: 12, segV: 8, color: Mat.suit, glow: 0)
            let uo = perpendicular(outward + Vec3(0, 0.4, 0), to: elbow - sh)
            b.ellipsoid(axisFrame(along: elbow - sh, side: outward, at: lerp3(sh, elbow, 0.42) + uo * 0.022),
                        radii: Vec3(0.12, 0.05, 0.055), segU: 14, segV: 8, color: Mat.armor, glow: 0)
            b.tube([elbow, lerp3(elbow, wrist, 0.3), lerp3(elbow, wrist, 0.75), wrist], radius: [0.046, 0.05, 0.042, 0.034],
                   sides: 12, side: outward, color: Mat.suit, glow: 0)
            b.ellipsoid(axisFrame(along: fdir, side: outward, at: lerp3(elbow, wrist, 0.55)), radii: Vec3(0.11, 0.054, 0.055),
                        color: Mat.armor, glow: 0)
            let axis = s > 0 ? p.gripAxis : mirrorDir(p.gripAxis)
            buildHand(b, wrist: wrist, grip: hand, forearm: fdir, axis: axis, outward: outward)
            // light lines on the outer side of the arm
            let o1 = perpendicular(outward + Vec3(0, 0.35, 0), to: elbow - sh)
            b.tube([sh + o1 * 0.066, lerp3(sh, elbow, 0.5) + o1 * 0.062, elbow + o1 * 0.053], radius: [line], sides: 6,
                   side: outward, color: Mat.white, glow: lg)
            let o2 = perpendicular(outward + Vec3(0, 0.35, 0), to: fdir)
            b.tube([lerp3(elbow, wrist, 0.12) + o2 * 0.05, lerp3(elbow, wrist, 0.55) + o2 * 0.058, wrist + o2 * 0.042],
                   radius: [line], sides: 6, side: outward, color: Mat.white, glow: lg)
        }

        // Legs
        for s: Float in [1, -1] {
            let hj = hipP + side * (s * 0.1) - spine * 0.02
            let foot = s > 0 ? p.foot : mirror(p.foot)
            let hint = s > 0 ? p.kneeHint : mirrorDir(p.kneeHint)
            let outward = Vec3(0, 0, s)
            let ankle = foot + Vec3(-0.06, 0.075, 0)
            let knee = ikJoint(hj, ankle, 0.45, 0.44, hint: hint)
            b.tube([hj, lerp3(hj, knee, 0.3), lerp3(hj, knee, 0.7), knee], radius: [0.098, 0.09, 0.077, 0.062], sides: 12,
                   side: outward, color: Mat.suit, glow: 0)
            let kneeOut = perpendicular(hint, to: ankle - hj)
            let to = perpendicular(outward * 0.8 + hint, to: knee - hj)
            b.ellipsoid(axisFrame(along: knee - hj, side: outward, at: lerp3(hj, knee, 0.55) + to * 0.035),
                        radii: Vec3(0.17, 0.06, 0.075), segU: 14, segV: 8, color: Mat.armor, glow: 0)
            b.ellipsoid(axisFrame(along: knee - hj, side: outward, at: knee + kneeOut * 0.02), radii: Vec3(0.085, 0.07, 0.066),
                        color: Mat.armor, glow: 0)
            b.tube([knee, lerp3(knee, ankle, 0.3), lerp3(knee, ankle, 0.75), ankle], radius: [0.058, 0.063, 0.05, 0.043],
                   sides: 12, side: outward, color: Mat.suit, glow: 0)
            b.ellipsoid(axisFrame(along: ankle - knee, side: outward, at: lerp3(knee, ankle, 0.45) + kneeOut * 0.012),
                        radii: Vec3(0.17, 0.058, 0.058), color: Mat.armor, glow: 0)
            // boot
            let toe = Vec3(1, -0.15, 0)
            b.ellipsoid(axisFrame(along: toe, side: outward, at: foot + Vec3(0.01, 0.0, 0)), radii: Vec3(0.14, 0.062, 0.058),
                        color: Mat.armor, glow: 0)
            b.ellipsoid(center: ankle, radii: Vec3(0.06, 0.07, 0.055), segU: 12, segV: 8, color: Mat.suit, glow: 0)
            // light lines along the outer leg
            let o1 = perpendicular(outward, to: knee - hj)
            b.tube([hj + o1 * 0.09, lerp3(hj, knee, 0.5) + o1 * 0.082, knee + o1 * 0.068], radius: [line], sides: 6,
                   side: outward, color: Mat.white, glow: lg)
            let o2 = perpendicular(outward, to: ankle - knee)
            b.tube([knee + o2 * 0.064, lerp3(knee, ankle, 0.5) + o2 * 0.06, ankle + o2 * 0.05], radius: [line], sides: 6,
                   side: outward, color: Mat.white, glow: lg)
        }

        // Helmet (separate mesh)
        let fwd = hf.fwd, up = hf.up
        let hside = simd_normalize(simd_cross(fwd, up))
        let H = hf.center
        let hr = Vec3(0.155, 0.145, 0.128)
        hb.ellipsoid(basis(fwd, up, hside, at: H), radii: hr, segU: 26, segV: 16, color: Mat.helmet, glow: 0)
        hb.ellipsoid(basis(fwd, up, hside, at: H + fwd * 0.03 - up * 0.008), radii: Vec3(0.135, 0.078, 0.118),
                     segU: 24, segV: 12, color: Mat.visor, glow: 0)
        hb.ellipsoid(basis(fwd, up, hside, at: H + fwd * 0.055 - up * 0.088), radii: Vec3(0.095, 0.05, 0.1),
                     segU: 16, segV: 8, color: Mat.helmet, glow: 0)
        // light ring around the helmet sides and back, crest along the top
        var ring: [Vec3] = []
        for k in 0...20 {
            let a = 1.05 + Float(k) / 20 * (2 * .pi - 2.1)
            ring.append(H + fwd * (cosf(a) * hr.x * 1.03) + hside * (sinf(a) * hr.z * 1.03) + up * 0.012)
        }
        hb.tube(ring, radius: [0.009], sides: 5, side: up, color: Mat.white, glow: 1)
        var crest: [Vec3] = []
        for k in 0...12 {
            let a = 0.9 + Float(k) / 12 * 2.3
            crest.append(H + fwd * (cosf(a) * hr.x * 1.035) + up * (sinf(a) * hr.y * 1.035))
        }
        hb.tube(crest, radius: [0.01], sides: 5, side: hside, color: Mat.white, glow: 1)
    }

    /// Gloved hand closed around a grip: palm, wrapped fingers and a thumb.
    private static func buildHand(_ b: MeshBuilder, wrist: Vec3, grip: Vec3, forearm: Vec3, axis a: Vec3, outward: Vec3) {
        let ax = simd_normalize(a)
        let toWrist = perpendicular(wrist - grip, to: ax)     // from grip toward the back of the hand
        let around = simd_normalize(simd_cross(ax, toWrist))
        let r: Float = 0.036
        b.ellipsoid(axisFrame(along: grip - wrist, side: ax, at: lerp3(wrist, grip, 0.55) + toWrist * 0.02),
                    radii: Vec3(0.06, 0.03, 0.047), segU: 14, segV: 8, color: Mat.armor, glow: 0)
        var fingers: [Section] = []
        for k in 0...7 {
            let t = Float(k) / 7 * 3.6 - 0.2
            let d = toWrist * cosf(t) + around * sinf(t)
            fingers.append(Section(grip + d * r, 0.043, 0.017))
        }
        b.sweep(fingers, exponent: 2.6, sides: 10, side: ax, upHint: nil, color: Mat.suit, glow: 0)
        b.tube([wrist + toWrist * 0.005 + outward * 0.0, grip + around * 0.03 - toWrist * 0.005 - ax * 0.035],
               radius: [0.019, 0.015], sides: 8, color: Mat.suit, glow: 0)
    }
}

// MARK: Wheels

enum WheelFactory {
    /// Rounded tire cross-section from inner radius ri to 1, width 1 (z in -0.5...0.5).
    private static func tireStrip(inner ri: Float) -> [(Vec2, Vec2)] {
        var s: [(Vec2, Vec2)] = []
        let sh: Float = 0.11, z0: Float = 0.5
        s.append((Vec2(ri, -z0), Vec2(0, -1)))
        s.append((Vec2(1 - sh, -z0), Vec2(0, -1)))
        for k in 1...5 {
            let t = Float(k) / 5 * .pi / 2
            s.append((Vec2(1 - sh + sh * sinf(t), -z0 + sh - sh * cosf(t)), Vec2(sinf(t), -cosf(t))))
        }
        s.append((Vec2(1, z0 - sh), Vec2(1, 0)))
        for k in 1...5 {
            let t = Float(k) / 5 * .pi / 2
            s.append((Vec2(1 - sh + sh * cosf(t), z0 - sh + sh * sinf(t)), Vec2(cosf(t), sinf(t))))
        }
        s.append((Vec2(ri, z0), Vec2(0, 1)))
        return s
    }

    /// Hubless light-bike wheel: fat tire, glowing inner rim and a segmented light ring on both sides.
    static func hubless() -> MeshBuilder {
        let b = MeshBuilder()
        let ri: Float = 0.72
        b.revolve(.identity, strip: tireStrip(inner: ri), segments: 64, color: Mat.rubber, glow: 0)
        // inner rim band (bright ring seen through the open center)
        b.revolve(.identity, strip: [(Vec2(ri, -0.5), Vec2(-1, 0)), (Vec2(ri, 0.5), Vec2(-1, 0))], segments: 64,
                  color: Mat.white, glow: 0.22)
        // tread light seam
        b.revolve(.identity, strip: [(Vec2(1.003, -0.06), Vec2(1, 0)), (Vec2(1.003, 0.06), Vec2(1, 0))], segments: 64,
                  color: Mat.white, glow: 0.35)
        // segmented side rings (gaps make the spin readable)
        let segs = 12
        for side: Float in [-1, 1] {
            let z = side * 0.503
            for k in 0..<segs {
                let a0 = Float(k) / Float(segs) * 2 * .pi
                let a1 = a0 + 2 * .pi / Float(segs) * 0.82
                b.revolve(.identity, strip: [(Vec2(0.78, z), Vec2(0, side)), (Vec2(0.88, z), Vec2(0, side))],
                          from: a0, to: a1, segments: 5, color: Mat.white, glow: 0.9)
            }
        }
        return b
    }

    /// Car wheel: tire, dished turbine rim with a light ring (outer face at +z).
    static func turbine() -> MeshBuilder {
        let b = MeshBuilder()
        let ri: Float = 0.7
        b.revolve(.identity, strip: tireStrip(inner: ri), segments: 56, color: Mat.rubber, glow: 0)
        let rim = Vec3(0.07, 0.074, 0.085)
        b.revolve(.identity, strip: [(Vec2(ri, 0.44), Vec2(0.25, 1)), (Vec2(0.58, 0.4), Vec2(0.2, 1)),
                                     (Vec2(0.24, 0.3), Vec2(0.15, 1)), (Vec2(0.13, 0.33), Vec2(0, 1))],
                  segments: 48, color: rim, glow: 0)
        b.revolve(.identity, strip: [(Vec2(ri, -0.44), Vec2(0, -1)), (Vec2(0.05, -0.44), Vec2(0, -1))],
                  segments: 32, color: Mat.paint, glow: 0)
        b.revolve(.identity, strip: [(Vec2(ri, -0.44), Vec2(-1, 0)), (Vec2(ri, 0.44), Vec2(-1, 0))],
                  segments: 48, color: rim, glow: 0)
        for k in 0..<10 {
            let a0 = Float(k) / 10 * 2 * .pi
            b.revolve(.identity, strip: [(Vec2(0.6, 0.45), Vec2(0, 1)), (Vec2(0.66, 0.45), Vec2(0, 1))],
                      from: a0, to: a0 + 0.5, segments: 4, color: Mat.white, glow: 1)
        }
        for k in 0..<7 {
            let a = Float(k) / 7 * 2 * .pi
            let m = Mat4.rotationZ(a) * Mat4.translation(Vec3(0.41, 0, 0.37)) * Mat4.rotationX(0.5)
            b.box(m * Mat4.scale(Vec3(0.36, 0.07, 0.05)), color: Mat.trim, glow: 0)
        }
        b.ellipsoid(center: Vec3(0, 0, 0.34), radii: Vec3(0.13, 0.13, 0.07), segU: 16, segV: 8, color: rim, glow: 0)
        b.revolve(.identity, strip: [(Vec2(0.05, 0.415), Vec2(0, 1)), (Vec2(0.08, 0.415), Vec2(0, 1))],
                  segments: 16, color: Mat.white, glow: 0.8)
        return b
    }
}

// MARK: Light bikes

struct BikeStyle {
    var R: Float                 // wheel radius
    var tireW: Float             // tire width
    var base: Float              // half wheelbase
    var hull: [Section]          // main body, front to back
    var frontArc: (Float, Float) // front shroud angle range (0 = forward, pi/2 = up)
    var rearArc: (Float, Float)
    var shroud: Float = 0.1      // shroud depth beyond the tire
    var seat: (Vec3, Vec3)       // seat top, front and back
    var bars: Vec3               // right grip
    var peg: Vec3                // right foot peg
    var extras: (MeshBuilder) -> Void = { _ in }

    static let vanta = BikeStyle(
        R: 0.64, tireW: 0.34, base: 1.15,
        hull: [Section(1.02, 1.24, 0.12, 0.12), Section(0.76, 1.16, 0.19, 0.18), Section(0.45, 1.06, 0.22, 0.22),
               Section(0.12, 0.96, 0.2, 0.22), Section(-0.25, 0.87, 0.16, 0.2), Section(-0.6, 0.88, 0.14, 0.2),
               Section(-0.9, 1.0, 0.1, 0.16)],
        frontArc: (-0.3, 1.95), rearArc: (1.25, 3.2),
        seat: (Vec3(0.02, 1.13, 0), Vec3(-0.55, 1.07, 0)), bars: Vec3(0.8, 1.25, 0.27), peg: Vec3(-0.3, 0.56, 0.25))

    static let lancer = BikeStyle(
        R: 0.6, tireW: 0.32, base: 1.32,
        hull: [Section(1.2, 1.14, 0.1, 0.1), Section(0.9, 1.08, 0.18, 0.16), Section(0.5, 1.0, 0.21, 0.2),
               Section(0.1, 0.92, 0.19, 0.2), Section(-0.3, 0.84, 0.15, 0.18), Section(-0.75, 0.86, 0.13, 0.18),
               Section(-1.1, 0.96, 0.09, 0.14)],
        frontArc: (-0.42, 1.85), rearArc: (1.3, 3.25),
        seat: (Vec3(-0.05, 1.07, 0), Vec3(-0.62, 1.01, 0)), bars: Vec3(0.76, 1.18, 0.27), peg: Vec3(-0.38, 0.52, 0.25),
        extras: { b in
            // long ventral blade with a light edge
            b.sweep([Section(2.3, 0.5, 0.02, 0.02), Section(1.9, 0.46, 0.05, 0.05), Section(1.3, 0.44, 0.07, 0.06)],
                    exponent: 2.5, sides: 10, color: Mat.panel, glow: 0)
            b.tube([Vec3(2.28, 0.52, 0), Vec3(1.6, 0.5, 0)], radius: [0.012], sides: 6, color: Mat.white, glow: 1)
        })

    static let helix = BikeStyle(
        R: 0.68, tireW: 0.42, base: 1.1,
        hull: [Section(0.98, 1.3, 0.13, 0.13), Section(0.72, 1.2, 0.21, 0.2), Section(0.4, 1.1, 0.24, 0.24),
               Section(0.08, 1.0, 0.22, 0.24), Section(-0.28, 0.9, 0.17, 0.21), Section(-0.62, 0.92, 0.15, 0.21),
               Section(-0.86, 1.04, 0.11, 0.17)],
        frontArc: (-0.28, 1.95), rearArc: (1.25, 3.15),
        seat: (Vec3(0.0, 1.17, 0), Vec3(-0.55, 1.11, 0)), bars: Vec3(0.78, 1.3, 0.29), peg: Vec3(-0.3, 0.58, 0.27),
        extras: { b in
            // twin reactor cells on the flanks
            for z: Float in [-0.27, 0.27] {
                b.tube([Vec3(0.45, 0.78, z), Vec3(-0.65, 0.78, z)], radius: [0.1, 0.1], sides: 14, color: Mat.panel, glow: 0)
                for x: Float in [0.38, -0.05, -0.5] {
                    b.revolve(Mat4.translation(Vec3(x, 0.78, z)) * Mat4.rotationY(.pi / 2),
                              strip: [(Vec2(0.105, -0.02), Vec2(1, 0)), (Vec2(0.105, 0.02), Vec2(1, 0))],
                              segments: 16, color: Mat.white, glow: 1)
                }
            }
        })

    static let nova = BikeStyle(
        R: 0.6, tireW: 0.38, base: 0.98,
        hull: [Section(0.9, 1.26, 0.13, 0.13), Section(0.62, 1.18, 0.21, 0.2), Section(0.32, 1.08, 0.23, 0.23),
               Section(0.0, 0.98, 0.2, 0.22), Section(-0.3, 0.9, 0.16, 0.2), Section(-0.6, 0.96, 0.13, 0.18),
               Section(-0.78, 1.06, 0.1, 0.14)],
        frontArc: (-0.18, 2.05), rearArc: (1.2, 3.1),
        seat: (Vec3(-0.02, 1.15, 0), Vec3(-0.5, 1.1, 0)), bars: Vec3(0.7, 1.27, 0.27), peg: Vec3(-0.25, 0.56, 0.25),
        extras: { b in
            // twin round lamps
            for z: Float in [-0.09, 0.09] {
                b.ellipsoid(center: Vec3(1.62, 0.86, z), radii: Vec3(0.03, 0.05, 0.05), segU: 12, segV: 8,
                            color: Mat.white, glow: -6)
            }
        })

    static let wraith = BikeStyle(
        R: 0.66, tireW: 0.36, base: 1.18,
        hull: [Section(1.05, 1.22, 0.11, 0.11), Section(0.78, 1.14, 0.18, 0.17), Section(0.45, 1.04, 0.21, 0.21),
               Section(0.1, 0.94, 0.19, 0.21), Section(-0.27, 0.86, 0.15, 0.19), Section(-0.64, 0.9, 0.13, 0.19),
               Section(-0.95, 1.04, 0.09, 0.16)],
        frontArc: (-0.36, 1.92), rearArc: (1.1, 3.3),
        seat: (Vec3(0.0, 1.11, 0), Vec3(-0.56, 1.05, 0)), bars: Vec3(0.8, 1.22, 0.27), peg: Vec3(-0.3, 0.55, 0.25),
        extras: { b in
            // swept tail fin with a light edge
            b.extrude([Vec2(-1.35, 1.22), Vec2(-0.92, 1.26), Vec2(-1.75, 1.56)], z0: -0.025, z1: 0.025,
                      color: Mat.panel, glow: 0)
            b.tube([Vec3(-0.95, 1.28, 0), Vec3(-1.75, 1.58, 0)], radius: [0.014], sides: 6, color: Mat.white, glow: 1)
            // side blades
            for z: Float in [-0.235, 0.235] {
                b.tube([Vec3(0.65, 1.05, z), Vec3(0.1, 0.86, z * 1.05), Vec3(-0.5, 0.74, z * 1.08)],
                       radius: [0.016, 0.02, 0.012], sides: 6, color: Mat.white, glow: 1)
            }
        })
}

enum BikeFactory {
    static func design(id: String, style s: BikeStyle) -> VehicleDesign {
        let poses = riderPoses(s)
        let eyes = poses.map { p -> Vec3 in
            let f = p.headFrame
            return f.center + f.fwd * 0.03 - f.up * 0.02
        }
        let tail = s.base + s.R + s.shroud * 0.6
        return VehicleDesign(id: id, kind: .bike, wheelRadius: s.R, wheelWidth: s.tireW,
                             wheels: [Vec3(-s.base, s.R, 0), Vec3(s.base, s.R, 0)],
                             eyes: eyes, headTurn: poses[1].headTurn, tail: tail, build: { build(s, poses: poses) })
    }

    /// Neutral, hang-off right, hang-off left, and boost tuck. The rider pivots on the seat.
    static func riderPoses(_ s: BikeStyle) -> [RiderPose] {
        let p = riderPose(s)
        let pivot = Vec3(p.hip.x, p.hip.y - 0.12, 0)
        return [p,
                p.moved(pivot: pivot, roll: 0.24, shift: Vec3(0, -0.01, 0.075), headTurn: 0.34, headPitch: -0.04),
                p.moved(pivot: pivot, roll: -0.24, shift: Vec3(0, -0.01, -0.075), headTurn: -0.34, headPitch: -0.04),
                p.moved(pivot: pivot, pitch: -0.27, shift: Vec3(0.03, -0.02, 0), headPitch: 0.3)]
    }

    static func riderPose(_ s: BikeStyle) -> RiderPose {
        let hip = s.seat.0 * 0.45 + s.seat.1 * 0.55 + Vec3(0, 0.1, 0)
        let chest = Vec3(s.bars.x - 0.54, hip.y + 0.29, 0)
        let head = chest + Vec3(0.21, 0.17, 0)
        return RiderPose(hip: hip, chest: chest, head: head, hand: s.bars, foot: s.peg,
                         elbowHint: Vec3(-0.2, -0.5, 0.8), kneeHint: Vec3(1, 0.25, 0.45), lookPitch: 0.05)
    }

    /// Rounded fender shell around a wheel axis (local z) covering angles a0...a1.
    static func shroud(_ b: MeshBuilder, center: Vec3, r0: Float, r1: Float, halfWidth zH: Float, from a0: Float, to a1: Float,
                       color: Vec3) {
        let m = Mat4.translation(center)
        let bev: Float = 0.06
        var skin: [(Vec2, Vec2)] = []
        for k in 0...8 {
            let t = Float(k) / 8 * .pi
            let r = r1 - bev + bev * sinf(t)
            let z = -zH * cosf(t)
            skin.append((Vec2(r, z), simd_normalize(Vec2(zH * sinf(t), -bev * cosf(t)))))
        }
        b.revolve(m, strip: skin, from: a0, to: a1, segments: 28, color: color, glow: 0)
        for side: Float in [-1, 1] {
            b.revolve(m, strip: [(Vec2(r0, side * zH), Vec2(0, side)), (Vec2(r1 - bev, side * zH), Vec2(0, side))],
                      from: a0, to: a1, segments: 28, color: color, glow: 0)
        }
        b.revolve(m, strip: [(Vec2(r0, -zH), Vec2(-1, 0)), (Vec2(r0, zH), Vec2(-1, 0))], from: a0, to: a1, segments: 28,
                  color: Mat.trim, glow: 0)
        for a in [a0, a1] {
            let d = Vec3(cosf(a), sinf(a), 0)
            func p(_ r: Float, _ z: Float) -> Vec3 { center + d * r + Vec3(0, 0, z) }
            b.quad(p(r0, -zH), p(r1, -zH), p(r1, zH), p(r0, zH), color: color, glow: 0)
        }
    }

    static func build(_ s: BikeStyle, poses: [RiderPose]) -> VehicleParts {
        var parts = VehicleParts()
        let b = parts.body
        let front = Vec3(s.base, s.R, 0), rear = Vec3(-s.base, s.R, 0)
        let r1 = s.R + s.shroud, r0 = s.R * 0.55
        let zH = s.tireW / 2 + 0.06

        // Main hull, belly and seat
        let hull = s.hull.map { Section($0.c, $0.w * 1.15, $0.h * 1.08) }
        b.sweep(hull, exponent: 2.4, sides: 20, color: Mat.paint, glow: 0)
        let core = [Section(s.base * 0.55, 0.55, 0.13, 0.13), Section(0, 0.5, 0.145, 0.15), Section(-s.base * 0.55, 0.56, 0.12, 0.13)]
        b.sweep(core, exponent: 2.6, sides: 16, color: Mat.panel, glow: 0)
        b.sweep([Section(s.seat.0, 0.14, 0.04), Section(lerp3(s.seat.0, s.seat.1, 0.5) + Vec3(0, -0.01, 0), 0.15, 0.045),
                  Section(s.seat.1, 0.12, 0.045)], exponent: 2.6, sides: 16, color: Mat.seat, glow: 0)

        // Wheel shrouds
        shroud(b, center: front, r0: r0, r1: r1, halfWidth: zH, from: s.frontArc.0, to: s.frontArc.1, color: Mat.paint)
        shroud(b, center: rear, r0: r0, r1: r1, halfWidth: zH, from: s.rearArc.0, to: s.rearArc.1, color: Mat.paint)
        for (c, arc) in [(front, s.frontArc), (rear, s.rearArc)] {
            // light strips along the shroud sides
            for side: Float in [-1, 1] {
                b.revolve(Mat4.translation(c), strip: [(Vec2(r1 - 0.075, side * (zH + 0.003)), Vec2(0, side)),
                                                       (Vec2(r1 - 0.045, side * (zH + 0.003)), Vec2(0, side))],
                          from: arc.0 + 0.08, to: arc.1 - 0.08, segments: 24, color: Mat.white, glow: 1)
            }
            // inner bearing arc inside the hollow wheel
            b.arcBlock(Mat4.translation(c), r0: s.R * 0.6, r1: s.R * 0.7, z0: -0.1, z1: 0.1,
                       from: arc.0 + 0.1, to: arc.1 - 0.1, segments: 16, color: Mat.trim, glow: 0)
        }
        // Headlight: vertical LED bar on the nose; tail light at the end of the rear shroud
        b.revolve(Mat4.translation(front), strip: [(Vec2(r1 + 0.004, -0.045), Vec2(1, 0)), (Vec2(r1 + 0.004, 0.045), Vec2(1, 0))],
                  from: s.frontArc.0 + 0.05, to: s.frontArc.0 + 0.42, segments: 8, color: Mat.white, glow: -7)
        b.revolve(Mat4.translation(rear), strip: [(Vec2(r1 + 0.004, -0.1), Vec2(1, 0)), (Vec2(r1 + 0.004, 0.1), Vec2(1, 0))],
                  from: s.rearArc.1 - 0.32, to: s.rearArc.1 - 0.04, segments: 8, color: Mat.white, glow: 1)

        // Hull light lines
        for side: Float in [-1, 1] {
            var pts: [Vec3] = []
            for sec in hull { pts.append(sec.c + Vec3(0, sec.h * 0.3, side * (sec.w * 0.97 + 0.01))) }
            b.tube(pts, radius: [0.012], sides: 6, color: Mat.white, glow: 1)
            var low: [Vec3] = []
            for sec in core { low.append(sec.c + Vec3(0, -sec.h * 0.2, side * (sec.w * 0.98 + 0.008))) }
            b.tube(low, radius: [0.01], sides: 6, color: Mat.white, glow: 0.7)
        }

        // Arms into the hollow wheels
        for side: Float in [-1, 1] {
            let z = side * 0.13
            let ra = 2.45 as Float
            let fp = front + Vec3(cosf(ra), sinf(ra), 0) * (s.R * 0.64) + Vec3(0, 0, z)
            b.tube([Vec3(s.base * 0.45, 0.62, z), fp], radius: [0.045, 0.035], sides: 10, color: Mat.trim, glow: 0)
            let rr = 0.75 as Float
            let rp = rear + Vec3(cosf(rr), sinf(rr), 0) * (s.R * 0.64) + Vec3(0, 0, z)
            b.tube([Vec3(-s.base * 0.4, 0.58, z), rp], radius: [0.05, 0.04], sides: 10, color: Mat.trim, glow: 0)
        }

        // Controls: clip-on bars, display and windscreen
        let mid = Vec3(s.bars.x - 0.03, s.bars.y - 0.03, 0.1)
        for sgn: Float in [1, -1] {
            let g = Vec3(s.bars.x, s.bars.y, s.bars.z * sgn)
            let m0 = Vec3(mid.x, mid.y, mid.z * sgn)
            b.tube([m0, g], radius: [0.022], sides: 8, color: Mat.trim, glow: 0)
            b.tube([g - Vec3(0, 0, 0.03 * sgn), g + Vec3(0, 0, 0.07 * sgn)], radius: [0.03], sides: 10, color: Mat.rubber, glow: 0)
            b.ellipsoid(center: g + Vec3(0, 0, 0.075 * sgn), radii: Vec3(0.022, 0.022, 0.012), segU: 10, segV: 6,
                        color: Mat.white, glow: 1)
            // foot pegs
            let pg = Vec3(s.peg.x, s.peg.y - 0.05, s.peg.z * sgn)
            b.tube([Vec3(pg.x, pg.y, 0.13 * sgn), pg + Vec3(0, 0, 0.03 * sgn)], radius: [0.018], sides: 8, color: Mat.trim, glow: 0)
        }
        let dsp = Vec3(s.bars.x + 0.16, s.bars.y + 0.12, 0)
        let tilt = Mat4.translation(dsp) * Mat4.rotationZ(-0.75)
        b.box(tilt * Mat4.scale(Vec3(0.03, 0.13, 0.22)), color: Mat.panel, glow: 0)
        b.box(tilt * Mat4.translation(Vec3(-0.017, 0.005, 0)) * Mat4.scale(Vec3(0.006, 0.1, 0.19)), color: Mat.white, glow: 0.1)
        for k in 0..<5 {
            let y = -0.035 + Float(k) * 0.016
            b.box(tilt * Mat4.translation(Vec3(-0.021, y, -0.04 + Float(k) * 0.012)) * Mat4.scale(Vec3(0.004, 0.008, 0.05 + Float(k) * 0.02)),
                  color: Vec3(0.85, 0.95, 1), glow: -3)
        }
        parts.glass.sweep([Section(dsp + Vec3(0.3, -0.07, 0), 0.1, 0.004), Section(dsp + Vec3(0.17, 0.0, 0), 0.16, 0.07),
                           Section(dsp + Vec3(0.03, 0.05, 0), 0.17, 0.11)],
                          exponent: 2.2, sides: 16, arc: (0.12, .pi - 0.12), color: Mat.white, glow: 0)

        s.extras(b)
        for (k, pose) in poses.enumerated() { RiderBuilder.build(pose, body: parts.riders[k], head: parts.heads[k]) }
        parts.wheel = WheelFactory.hubless()
        return parts
    }
}

// MARK: Light cars

struct CarStyle {
    var R: Float
    var tireW: Float
    var axle: Float              // half wheelbase
    var track: Float             // wheel center z
    var body: [(Float, Float, Float, Float)]  // stations front to back: x, center y, half width, half height
    var exponent: Float = 3
    var cabin: (Float, Float) = (1.0, -1.55)  // windshield base x, rear glass base x
    var roof: Float = 0.47
    var wall: Float = 0.55       // side wall angle above the widest line
    var extras: (MeshBuilder, CarStyle) -> Void = { _, _ in }

    static let phantom = CarStyle(
        R: 0.4, tireW: 0.3, axle: 1.45, track: 0.86,
        body: [(2.34, 0.52, 0.48, 0.07), (2.18, 0.55, 0.72, 0.17), (1.85, 0.58, 0.72, 0.24), (1.45, 0.6, 0.7, 0.26),
               (1.0, 0.6, 0.84, 0.27), (0.4, 0.6, 0.97, 0.27), (-0.4, 0.61, 1.0, 0.28), (-0.95, 0.62, 0.92, 0.28),
               (-1.45, 0.63, 0.72, 0.28), (-1.9, 0.64, 0.8, 0.26), (-2.22, 0.65, 0.76, 0.2), (-2.38, 0.66, 0.6, 0.09)],
        extras: { b, s in
            // ducktail lip with a light edge
            b.sweep([Section(Vec3(-2.2, 0.88, 0), 0.7, 0.025), Section(Vec3(-2.4, 0.92, 0), 0.66, 0.012)],
                    exponent: 3, sides: 16, color: Mat.paint, glow: 0)
        })

    static let monolith = CarStyle(
        R: 0.44, tireW: 0.34, axle: 1.55, track: 0.9,
        body: [(2.5, 0.6, 0.6, 0.1), (2.34, 0.62, 0.8, 0.22), (1.95, 0.64, 0.78, 0.3), (1.55, 0.66, 0.74, 0.31),
               (1.05, 0.66, 0.9, 0.31), (0.4, 0.66, 1.02, 0.31), (-0.4, 0.67, 1.04, 0.32), (-1.0, 0.68, 0.96, 0.32),
               (-1.55, 0.69, 0.76, 0.32), (-2.0, 0.7, 0.86, 0.3), (-2.38, 0.71, 0.84, 0.24), (-2.56, 0.72, 0.7, 0.12)],
        exponent: 4, cabin: (1.05, -1.6), roof: 0.46, wall: 0.5,
        extras: { b, s in
            // rear wing on two pylons
            for z: Float in [-0.55, 0.55] {
                b.box(Mat4.translation(Vec3(-2.25, 1.12, z)) * Mat4.rotationZ(-0.3) * Mat4.scale(Vec3(0.18, 0.28, 0.04)),
                      color: Mat.panel, glow: 0)
            }
            b.sweep([Section(Vec3(-2.12, 1.3, 0), 0.06, 0.02), Section(Vec3(-2.42, 1.28, 0), 0.08, 0.03)],
                    exponent: 2, sides: 8, color: Mat.paint, glow: 0)
            b.box(Mat4.translation(Vec3(-2.28, 1.29, 0)) * Mat4.scale(Vec3(0.34, 0.035, 1.6)), color: Mat.paint, glow: 0)
            b.box(Mat4.translation(Vec3(-2.45, 1.29, 0)) * Mat4.scale(Vec3(0.012, 0.012, 1.58)), color: Mat.white, glow: 1)
            // vertical front light blades
            for z: Float in [-0.62, 0.62] {
                b.box(Mat4.translation(Vec3(2.36, 0.66, z)) * Mat4.scale(Vec3(0.02, 0.2, 0.03)), color: Mat.white, glow: -6)
            }
        })
}

enum CarFactory {
    static func design(id: String, style s: CarStyle) -> VehicleDesign {
        let poses = driverPoses(s)
        let eyes = poses.map { p -> Vec3 in
            let f = p.headFrame
            return f.center + f.fwd * 0.085 + f.up * 0.01
        }
        let tail = -(s.body.last?.0 ?? -2.3)
        let wheels = [Vec3(s.axle, s.R, s.track), Vec3(s.axle, s.R, -s.track),
                      Vec3(-s.axle, s.R, s.track), Vec3(-s.axle, s.R, -s.track)]
        return VehicleDesign(id: id, kind: .car, wheelRadius: s.R, wheelWidth: s.tireW, wheels: wheels,
                             eyes: eyes, headTurn: poses[1].headTurn, tail: tail, build: { build(s, poses: poses) })
    }

    /// Neutral, cornering right (pushed outward, looking into the turn), cornering left, pressed into the seat.
    static func driverPoses(_ s: CarStyle) -> [RiderPose] {
        let p = driverPose(s)
        let pivot = p.hip
        return [p,
                p.moved(pivot: pivot, roll: -0.1, shift: Vec3(0, 0, -0.03), headTurn: 0.3, headPitch: 0),
                p.moved(pivot: pivot, roll: 0.1, shift: Vec3(0, 0, 0.03), headTurn: -0.3, headPitch: 0),
                p.moved(pivot: pivot, pitch: 0.07, shift: Vec3(-0.015, 0, 0), headPitch: -0.04)]
    }

    static func driverPose(_ s: CarStyle) -> RiderPose {
        let z: Float = -0.42
        let hip = Vec3(-0.3, 0.47, z)
        let chest = Vec3(-0.47, 0.87, z)
        let head = Vec3(-0.53, 1.03, z)
        return RiderPose(hip: hip, chest: chest, head: head, hand: Vec3(0.02, 0.84, z + 0.16), foot: Vec3(0.6, 0.37, z + 0.13),
                         elbowHint: Vec3(-0.3, -1, 0.5), kneeHint: Vec3(0.5, 1, 0.15), lookPitch: 0, shoulderHalf: 0.185,
                         gripAxis: Vec3(-0.25, 0.97, 0), lineGlow: 0.3)
    }

    /// Body section at x (piecewise linear between stations).
    static func section(_ s: CarStyle, _ x: Float) -> Section {
        let st = s.body
        if x >= st[0].0 { return Section(st[0].0, st[0].1, st[0].2, st[0].3) }
        for i in 0..<(st.count - 1) {
            let a = st[i], c = st[i + 1]
            if x <= a.0 && x >= c.0 {
                let t = (a.0 - x) / max(1e-4, a.0 - c.0)
                return Section(x, a.1 + (c.1 - a.1) * t, a.2 + (c.2 - a.2) * t, a.3 + (c.3 - a.3) * t)
            }
        }
        let l = st[st.count - 1]
        return Section(l.0, l.1, l.2, l.3)
    }

    static func sections(_ s: CarStyle, from x0: Float, to x1: Float, steps: Int) -> [Section] {
        (0...steps).map { section(s, x0 + (x1 - x0) * Float($0) / Float(steps)) }
    }

    /// Point on the superellipse cross-section at angle a (0 = right side, pi/2 = top).
    static func surface(_ sec: Section, _ a: Float, _ n: Float, out: Float = 0) -> Vec3 {
        let e = 2 / n
        func spow(_ v: Float, _ p: Float) -> Float { v < 0 ? -powf(-v, p) : powf(v, p) }
        let c = cosf(a), sn = sinf(a)
        return sec.c + Vec3(0, sec.h * spow(sn, e) + sn * out, sec.w * spow(c, e) + c * out)
    }

    static func build(_ s: CarStyle, poses: [RiderPose]) -> VehicleParts {
        var parts = VehicleParts()
        let b = parts.body
        let n = s.exponent
        let front = s.body[0].0, back = s.body[s.body.count - 1].0
        let (cf, cr) = s.cabin

        // Shell: closed front and rear decks, open tub around the cabin
        b.sweep(sections(s, from: front, to: cf - 0.04, steps: 16), exponent: n, sides: 28, color: Mat.paint, glow: 0)
        b.sweep(sections(s, from: cr + 0.04, to: back, steps: 10), exponent: n, sides: 28, color: Mat.paint, glow: 0)
        b.sweep(sections(s, from: cf + 0.02, to: cr - 0.02, steps: 16), exponent: n, sides: 24,
                arc: (.pi - s.wall, 2 * .pi + s.wall), color: Mat.paint, glow: 0)

        // Fenders over the wheels
        for x in [s.axle, -s.axle] {
            for zs: Float in [1, -1] {
                let c = Vec3(x, s.R, s.track * zs)
                let zH = s.tireW / 2 + 0.05
                let r0 = s.R + 0.025, r1 = s.R + 0.12
                let m = Mat4.translation(c)
                var skin: [(Vec2, Vec2)] = []
                for k in 0...8 {
                    let t = Float(k) / 8 * .pi
                    skin.append((Vec2(r1 - 0.05 + 0.05 * sinf(t), -zH * cosf(t)), simd_normalize(Vec2(zH * sinf(t), -0.05 * cosf(t)))))
                }
                b.revolve(m, strip: skin, from: -0.12, to: .pi + 0.12, segments: 28, color: Mat.paint, glow: 0)
                for side: Float in [-1, 1] {
                    b.revolve(m, strip: [(Vec2(r0, side * zH), Vec2(0, side)), (Vec2(r1 - 0.05, side * zH), Vec2(0, side))],
                              from: -0.12, to: .pi + 0.12, segments: 28, color: Mat.paint, glow: 0)
                }
                b.revolve(m, strip: [(Vec2(r0, -zH), Vec2(-1, 0)), (Vec2(r0, zH), Vec2(-1, 0))], from: -0.12, to: .pi + 0.12,
                          segments: 28, color: Mat.panel, glow: 0)
                // light arc on the outer fender face
                let oz = zs * (zH + 0.003)
                b.revolve(m, strip: [(Vec2(r1 - 0.07, oz), Vec2(0, zs)), (Vec2(r1 - 0.045, oz), Vec2(0, zs))],
                          from: 0.1, to: .pi - 0.1, segments: 24, color: Mat.white, glow: 1)
            }
        }

        // Glass canopy that sits on the side walls
        func wallTop(_ x: Float) -> (y: Float, z: Float) {
            let p = surface(section(s, x), s.wall, n)
            return (p.y, p.z)
        }
        var canopy: [Section] = []
        let steps = 18
        for i in 0...steps {
            let t = Float(i) / Float(steps)
            let x = cf + (cr - cf) * t
            let (y, z) = wallTop(x)
            let rise = smoothstep01(min(1, t / 0.4)) * smoothstep01(min(1, (1 - t) / 0.42))
            canopy.append(Section(Vec3(x, y, 0), z - 0.01, max(0.004, s.roof * rise)))
        }
        parts.glass.sweep(canopy, exponent: 2.4, sides: 24, arc: (0, .pi), color: Mat.white, glow: 0)
        // Frame: pillars and roof rails on the glass, a hoop behind the seats and a roof light
        let pillarAngles: [Float] = [0.62, Float.pi - 0.62]
        for a in pillarAngles {
            var pts: [Vec3] = []
            for (k, sec) in canopy.enumerated() where k % 2 == 0 { pts.append(surface(sec, a, 2.4, out: 0.012)) }
            b.tube(pts, radius: [0.028], sides: 8, color: Mat.paint, glow: 0)
        }
        let hoop = canopy[Int(Float(steps) * 0.68)]
        var hp: [Vec3] = []
        for k in 0...14 { hp.append(surface(hoop, 0.1 + Float(k) / 14 * (.pi - 0.2), 2.4, out: 0.014)) }
        b.tube(hp, radius: [0.03], sides: 8, color: Mat.paint, glow: 0)
        let roofPts = canopy[5...15].map { surface($0, .pi / 2, 2.4, out: 0.01) }
        b.tube(Array(roofPts), radius: [0.011], sides: 6, color: Mat.white, glow: 1)

        // Exterior lights
        var head: [Vec3] = []
        for k in 0...12 {
            let z = -0.62 + Float(k) / 12 * 1.24
            let sec = section(s, front - 0.12)
            let x = front - 0.12 + 0.08 * (1 - (z / 0.62) * (z / 0.62))
            head.append(Vec3(x, sec.c.y + 0.02, z))
        }
        b.tube(head, radius: [0.014], sides: 6, color: Mat.white, glow: -7)
        var tl: [Vec3] = []
        for k in 0...14 {
            let z = -0.66 + Float(k) / 14 * 1.32
            let sec = section(s, back + 0.06)
            tl.append(Vec3(back + 0.04 - 0.04 * (1 - (z / 0.66) * (z / 0.66)), sec.c.y + 0.06, z))
        }
        b.tube(tl, radius: [0.02], sides: 6, color: Mat.white, glow: 1)
        for zs: Float in [1, -1] {
            // side light line and sill underglow
            let mids = sections(s, from: s.axle - 0.55, to: -s.axle + 0.55, steps: 10)
            b.tube(mids.map { surface($0, 0.04, n, out: 0.008) * Vec3(1, 1, zs) }, radius: [0.011], sides: 6,
                   color: Mat.white, glow: 1)
            b.tube(mids.map { surface($0, -0.75, n, out: 0.006) * Vec3(1, 1, zs) }, radius: [0.016], sides: 6,
                   color: Mat.white, glow: 0.6)
        }
        // Rear diffuser fins
        for k in 0..<5 {
            let z = -0.5 + Float(k) * 0.25
            b.box(Mat4.translation(Vec3(back + 0.25, 0.36, z)) * Mat4.scale(Vec3(0.45, 0.12, 0.02)), color: Mat.trim, glow: 0)
        }

        // Interior
        let dz = poses[0].hip.z
        b.sweep((0...12).map { i -> Section in
            let z = -0.84 + Float(i) / 12 * 1.68
            return Section(Vec3(0.66, 0.7, z), 0.3, 0.11)
        }, exponent: 3, sides: 16, side: Vec3(1, 0, 0), color: Mat.panel, glow: 0)
        b.tube([Vec3(0.97, 0.79, -0.78), Vec3(0.97, 0.8, 0.78)], radius: [0.008], sides: 6, color: Mat.white, glow: 0.8)
        // instrument screen behind the yoke and a center screen
        let inst = Mat4.translation(Vec3(0.38, 0.86, dz)) * Mat4.rotationZ(-0.35)
        b.box(inst * Mat4.scale(Vec3(0.03, 0.12, 0.34)), color: Mat.trim, glow: 0)
        b.box(inst * Mat4.translation(Vec3(-0.017, 0, 0)) * Mat4.scale(Vec3(0.005, 0.095, 0.31)), color: Mat.white, glow: 0.3)
        for k in 0..<8 {
            let w = 0.02 + Float(k) * 0.008
            b.box(inst * Mat4.translation(Vec3(-0.021, -0.03 + Float(k) * 0.0075, -0.1 + w / 2)) * Mat4.scale(Vec3(0.003, 0.004, w)),
                  color: Vec3(0.8, 0.95, 1), glow: -3)
        }
        let cen = Mat4.translation(Vec3(0.45, 0.85, 0.02)) * Mat4.rotationZ(-0.45)
        b.box(cen * Mat4.scale(Vec3(0.03, 0.17, 0.26)), color: Mat.trim, glow: 0)
        b.box(cen * Mat4.translation(Vec3(-0.017, 0, 0)) * Mat4.scale(Vec3(0.005, 0.15, 0.24)), color: Vec3(0.12, 0.22, 0.35), glow: -1.2)
        b.box(cen * Mat4.translation(Vec3(-0.02, 0.02, 0.03)) * Mat4.scale(Vec3(0.004, 0.06, 0.1)), color: Mat.white, glow: 0.5)
        // steering yoke
        let yc = Vec3(0.04, 0.83, dz)
        b.tube([Vec3(0.38, 0.75, dz), yc], radius: [0.03, 0.025], sides: 10, color: Mat.trim, glow: 0)
        let yoke: [Vec3] = [Vec3(0, 0.07, -0.17), Vec3(0, -0.02, -0.18), Vec3(0, -0.075, -0.12), Vec3(0, -0.08, 0),
                            Vec3(0, -0.075, 0.12), Vec3(0, -0.02, 0.18), Vec3(0, 0.07, 0.17)]
        let ym = Mat4.translation(yc) * Mat4.rotationZ(0.25)
        b.tube(yoke.map { ym.transformPoint($0) }, radius: [0.022], sides: 8, color: Mat.rubber, glow: 0)
        b.ellipsoid(ym * Mat4.rotationZ(.pi / 2), radii: Vec3(0.045, 0.02, 0.06), segU: 14, segV: 8, color: Mat.trim, glow: 0)
        b.revolve(ym * Mat4.rotationY(.pi / 2), strip: [(Vec2(0.035, -0.024), Vec2(0, -1)), (Vec2(0.045, -0.024), Vec2(0, -1))],
                  segments: 16, color: Mat.white, glow: 1)
        // center console
        b.sweep([Section(Vec3(0.35, 0.52, 0), 0.1, 0.11), Section(Vec3(-0.2, 0.5, 0), 0.1, 0.11),
                 Section(Vec3(-0.55, 0.5, 0), 0.09, 0.1)], exponent: 3, sides: 14, color: Mat.panel, glow: 0)
        b.tube([Vec3(0.3, 0.6, 0.1), Vec3(-0.5, 0.58, 0.1)], radius: [0.006], sides: 5, color: Mat.white, glow: 0.8)
        b.tube([Vec3(0.3, 0.6, -0.1), Vec3(-0.5, 0.58, -0.1)], radius: [0.006], sides: 5, color: Mat.white, glow: 0.8)
        // seats
        for z in [dz, -dz] {
            b.sweep([Section(Vec3(0.02, 0.4, z), 0.2, 0.06), Section(Vec3(-0.42, 0.38, z), 0.21, 0.07)],
                    exponent: 3, sides: 16, color: Mat.seat, glow: 0)
            let s0 = Vec3(-0.47, 0.42, z), s1 = Vec3(-0.69, 1.0, z)
            b.sweep([Section(s0, 0.21, 0.06), Section(lerp3(s0, s1, 0.68), 0.2, 0.055), Section(lerp3(s0, s1, 0.8), 0.13, 0.05),
                     Section(s1, 0.13, 0.05)], exponent: 3, sides: 16, upHint: nil, color: Mat.seat, glow: 0)
            for e: Float in [-1, 1] {
                b.tube([s0 + Vec3(0.06, 0.04, e * 0.2), lerp3(s0, s1, 0.66) + Vec3(0.05, 0, e * 0.19)], radius: [0.007],
                       sides: 5, color: Mat.white, glow: 0.6)
            }
        }
        // ambient lines along the inside of the doors
        for zs: Float in [1, -1] {
            let pts = sections(s, from: cf - 0.05, to: cr + 0.15, steps: 8).map { surface($0, s.wall - 0.12, n, out: -0.03) * Vec3(1, 1, zs) }
            b.tube(pts, radius: [0.008], sides: 5, color: Mat.white, glow: 0.7)
        }

        s.extras(b, s)
        for (k, pose) in poses.enumerated() { RiderBuilder.build(pose, body: parts.riders[k], head: parts.heads[k]) }
        parts.wheel = WheelFactory.turbine()
        return parts
    }
}

func smoothstep01(_ x: Float) -> Float {
    let t = max(0, min(1, x))
    return t * t * (3 - 2 * t)
}
