import simd
import VoltlineCore

/// First-person eye, look target, up vector and base vertical field of view (degrees).
struct FirstPerson {
    var eye: Vec3
    var target: Vec3
    var up: Vec3
    var fov: Float
}

/// Per-player camera with chase / tactical / cockpit modes and smooth transitions.
final class CameraRig {
    var mode: CameraMode
    var eye = Vec3(0, 10, 20)
    var target = Vec3(0, 0, 0)
    var up = Vec3(0, 1, 0)
    var fov: Float = 1.1
    private var initialized = false
    private var smoothSpeed: Float = 0
    var shake: Float = 0

    init(mode: CameraMode) { self.mode = mode }

    func snap() { initialized = false }

    /// pos/heading are in arena space; `arena` maps to world.
    func update(pos: Vec3, heading: Float, speed: Float, boosting: Bool, lean: Float, pitch: Float,
                arena: Mat4, dt: Float, topSpeed: Float, size: Float = 1, firstPerson: FirstPerson? = nil) {
        smoothSpeed += (speed - smoothSpeed) * min(1, dt * 3)
        let fwdL = Vec3(cosf(heading), 0, sinf(heading))
        let speedK = saturate((smoothSpeed - topSpeed * 0.6) / (topSpeed * 0.9))
        var desiredEye: Vec3
        var desiredTarget: Vec3
        var desiredUp = Vec3(0, 1, 0)
        var desiredFov: Float
        var eyeRate: Float = 11, targetRate: Float = 18
        switch mode {
        case .chase:
            let back: Float = (6.6 + speedK * 1.8) * size
            let height: Float = (3.0 + speedK * 0.5) * (0.75 + 0.25 * size)
            desiredEye = arena.transformPoint(pos - fwdL * back + Vec3(0, height, 0))
            desiredTarget = arena.transformPoint(pos + fwdL * 6 + Vec3(0, 1.1, 0))
            desiredFov = (60 + speedK * 16) * .pi / 180
        case .tactical:
            let wp = arena.transformPoint(pos)
            let fw = simd_normalize(arena.transformDir(fwdL))
            desiredEye = wp + Vec3(0, 92, 0) - fw * 34
            desiredTarget = wp + fw * 14
            desiredFov = 52 * .pi / 180
            eyeRate = 4; targetRate = 6
        case .cockpit where firstPerson != nil:
            // Eye locked inside the helmet: no smoothing, or the body would drift through the view.
            let f = firstPerson!
            eye = f.eye; target = f.target; up = f.up
            shake = max(0, shake - dt * 2)
            let want = (f.fov + speedK * 14) * .pi / 180
            fov = initialized ? fov + (want - fov) * min(1, dt * 4) : want
            initialized = true
            return
        case .cockpit:
            let rightL = Vec3(-fwdL.z, 0, fwdL.x)
            let upL = simd_normalize(Vec3(0, 1, 0) * cosf(lean) + rightL * sinf(lean))
            let pitchUp = Vec3(0, sinf(pitch), 0)
            desiredEye = arena.transformPoint(pos + fwdL * 0.55 + Vec3(0, 1.32, 0))
            desiredTarget = arena.transformPoint(pos + (fwdL + pitchUp) * 12 + Vec3(0, 0.9, 0))
            desiredUp = simd_normalize(arena.transformDir(upL))
            desiredFov = (78 + speedK * 14) * .pi / 180
            eyeRate = 60; targetRate = 40
        }
        if !initialized {
            eye = desiredEye; target = desiredTarget; up = desiredUp; fov = desiredFov
            initialized = true
            return
        }
        eye += (desiredEye - eye) * min(1, dt * eyeRate)
        target += (desiredTarget - target) * min(1, dt * targetRate)
        up = simd_normalize(up + (desiredUp - up) * min(1, dt * 10))
        fov += (desiredFov - fov) * min(1, dt * 4)
        if mode != .tactical {
            // Keep the chase camera above the floor (or deck)
            eye.y = max(eye.y, pos.y + 0.8)
        }
        if shake > 0 {
            shake = max(0, shake - dt * 2)
            let s = shake * shake * 0.6
            eye += Vec3(sinf(Float(dt) * 997 + eye.x * 3) * s, cosf(eye.z * 2.3 + Float(dt) * 613) * s, 0)
        }
    }

    func view(viewport: V4, hidden: Int, blur: Float, chroma: Float) -> CameraView {
        CameraView(eye: eye, target: target, up: up, fov: fov, viewport: viewport,
                   firstPerson: mode == .cockpit ? hidden : -1, blur: blur, chroma: chroma)
    }
}
