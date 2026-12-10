import simd
import VoltlineCore

typealias Mat4 = simd_float4x4

extension simd_float4x4 {
    static let identity = matrix_identity_float4x4

    /// Right-handed perspective projection with Metal clip-space depth [0, 1].
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let ys = 1 / tanf(fovY * 0.5)
        let xs = ys / aspect
        let zs = far / (near - far)
        return Mat4(columns: (SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, zs, -1), SIMD4(0, 0, zs * near, 0)))
    }

    static func lookAt(eye: Vec3, target: Vec3, up: Vec3) -> Mat4 {
        let f = simd_normalize(target - eye)
        var s = simd_cross(f, up)
        if simd_length_squared(s) < 1e-8 { s = simd_cross(f, Vec3(0, 0, 1)) }
        s = simd_normalize(s)
        let u = simd_cross(s, f)
        return Mat4(columns: (SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
                              SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
    }

    static func translation(_ t: Vec3) -> Mat4 {
        Mat4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t.x, t.y, t.z, 1)))
    }

    static func scale(_ s: Vec3) -> Mat4 {
        Mat4(columns: (SIMD4(s.x, 0, 0, 0), SIMD4(0, s.y, 0, 0), SIMD4(0, 0, s.z, 0), SIMD4(0, 0, 0, 1)))
    }

    static func rotationY(_ a: Float) -> Mat4 {
        let c = cosf(a), s = sinf(a)
        return Mat4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }

    static func rotationX(_ a: Float) -> Mat4 {
        let c = cosf(a), s = sinf(a)
        return Mat4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)))
    }

    static func rotationZ(_ a: Float) -> Mat4 {
        let c = cosf(a), s = sinf(a)
        return Mat4(columns: (SIMD4(c, s, 0, 0), SIMD4(-s, c, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
    }

    static func rotation(axis: Vec3, angle: Float) -> Mat4 {
        Mat4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
    }

    func transformPoint(_ p: Vec3) -> Vec3 {
        let r = self * SIMD4(p.x, p.y, p.z, 1)
        return Vec3(r.x, r.y, r.z)
    }

    func transformDir(_ d: Vec3) -> Vec3 {
        let r = self * SIMD4(d.x, d.y, d.z, 0)
        return Vec3(r.x, r.y, r.z)
    }
}

/// Model matrix for a bike: heading h maps model +X to (cos h, 0, sin h).
func bikeMatrix(pos: Vec3, heading: Float, pitch: Float, lean: Float) -> Mat4 {
    Mat4.translation(pos) * Mat4.rotationY(-heading) * Mat4.rotationZ(pitch) * Mat4.rotationX(lean)
}

extension SIMD3 where Scalar == Float {
    var xz2: Vec2 { Vec2(x, z) }
}

func hash11(_ x: Float) -> Float {
    let s = sinf(x * 127.1) * 43758.5453
    return s - floorf(s)
}
