import Metal
import simd
import VoltlineCore

typealias V4 = SIMD4<Float>

struct FrameUniforms {
    var viewProj = Mat4.identity
    var invViewProj = Mat4.identity
    var arenaModel = Mat4.identity
    var invArenaModel = Mat4.identity
    var cameraPos = V4.zero
    var params = V4.zero
    var fogColor = V4.zero
    var lightDir = V4.zero
    var gridColor = V4.zero
    var targetSize = V4.zero
    var arenaInfo = V4.zero
    var camRight = V4.zero
    var camUp = V4.zero
    var misc = V4.zero
    var lights: (V4, V4, V4, V4, V4, V4, V4, V4) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    var lightColors: (V4, V4, V4, V4, V4, V4, V4, V4) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)

    mutating func setLight(_ i: Int, pos: V4, color: V4) {
        withUnsafeMutableBytes(of: &lights) { $0.storeBytes(of: pos, toByteOffset: i * 16, as: V4.self) }
        withUnsafeMutableBytes(of: &lightColors) { $0.storeBytes(of: color, toByteOffset: i * 16, as: V4.self) }
    }
}

struct InstanceData {
    var model: Mat4
    var tint: V4
    var params: V4
    init(model: Mat4, tint: V4, params: V4 = .zero) {
        self.model = model
        self.tint = tint
        self.params = params
    }
}

struct TrailVertex {
    var pos: V4
    var color: V4
    var extra: V4
}

struct ParticleGPU {
    var posSize: V4
    var color: V4
    var params: V4
}

struct PostUniforms {
    var texel = V4.zero
    var params = V4.zero
    var vp0 = V4.zero
    var vp1 = V4.zero
    var blur = V4.zero
    var fx = V4.zero
}

enum MeshKind: Int, CaseIterable {
    case cube, glowCube, wedge, shard, cell, quad, ring, cylinderY, wheel
    case bodyVanta, bodyLancer, bodyHelix, bodyNova, bodyWraith
    case platform
    case canopyVanta, canopyLancer, canopyHelix, canopyNova, canopyWraith

    /// Glass canopy mesh that belongs to a body mesh.
    var canopy: MeshKind {
        switch self {
        case .bodyLancer: return .canopyLancer
        case .bodyHelix: return .canopyHelix
        case .bodyNova: return .canopyNova
        case .bodyWraith: return .canopyWraith
        default: return .canopyVanta
        }
    }

    static func body(for bikeId: String) -> MeshKind {
        switch bikeId {
        case "lancer": return .bodyLancer
        case "helix": return .bodyHelix
        case "nova": return .bodyNova
        case "wraith": return .bodyWraith
        default: return .bodyVanta
        }
    }
}

struct CameraView {
    var eye: Vec3
    var target: Vec3
    var up: Vec3 = Vec3(0, 1, 0)
    var fov: Float = 1.1
    /// Normalized viewport (x, y, w, h) with y measured from the top.
    var viewport: V4 = V4(0, 0, 1, 1)
    var hiddenBike: Int = -1
    var blur: Float = 0
    var chroma: Float = 0
}

struct BikeDraw {
    var body: MeshKind
    var model: Mat4
    var wheels: (Mat4, Mat4)
    var color: Vec3
    var glow: Float
    var id: Int
    var hologram: Bool = false
    var alpha: Float = 1
}

/// Everything the renderer needs for one frame. Filled by the game session or menu.
final class RenderFrame {
    var views: [CameraView] = []
    var time: Float = 0
    var environment: Environment?
    var arenaModel = Mat4.identity
    var arenaHalf: Float = 0
    var arenaCircle = false
    var hasArena = false
    var bikes: [BikeDraw] = []
    var instances: [MeshKind: [InstanceData]] = [:]
    var trailVertices: [TrailVertex] = []      // arena space
    var worldTrailVertices: [TrailVertex] = [] // world space
    var particles: [ParticleGPU] = []
    var lights: [(Vec3, Float, Vec3)] = []
    var flash: Float = 0
    var fade: Float = 0
    var rainAlpha: Float = 1
    var exposure: Float = 1

    func reset() {
        views.removeAll(keepingCapacity: true)
        bikes.removeAll(keepingCapacity: true)
        for k in instances.keys { instances[k]!.removeAll(keepingCapacity: true) }
        trailVertices.removeAll(keepingCapacity: true)
        worldTrailVertices.removeAll(keepingCapacity: true)
        particles.removeAll(keepingCapacity: true)
        lights.removeAll(keepingCapacity: true)
        flash = 0
        fade = 0
        rainAlpha = 1
        exposure = 1
        arenaModel = .identity
        hasArena = false
    }

    func add(_ kind: MeshKind, _ inst: InstanceData) {
        instances[kind, default: []].append(inst)
    }
}

/// Builds energy-wall geometry (two faces + top cap) from a polyline.
enum WallMesher {
    static func append(_ pts: [TrailPoint], color: Vec3, alpha: Float, height: Float, intensity: Float = 1,
                       widthScale: Float = 1, into out: inout [TrailVertex]) {
        guard pts.count >= 2 else { return }
        var u: Float = 0
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let d2 = Vec2(b.p.x - a.p.x, b.p.z - a.p.z)
            let len = simd_length(d2)
            if len < 1e-4 { continue }
            let n2 = Vec2(-d2.y, d2.x) / len
            let wa = a.w * 0.5 * widthScale, wb = b.w * 0.5 * widthScale
            let u0 = u, u1 = u + len
            u = u1
            let c = V4(color.x, color.y, color.z, alpha)
            let aL = Vec3(a.p.x + n2.x * wa, a.p.y, a.p.z + n2.y * wa)
            let aR = Vec3(a.p.x - n2.x * wa, a.p.y, a.p.z - n2.y * wa)
            let bL = Vec3(b.p.x + n2.x * wb, b.p.y, b.p.z + n2.y * wb)
            let bR = Vec3(b.p.x - n2.x * wb, b.p.y, b.p.z - n2.y * wb)
            let up = Vec3(0, height, 0)
            face(aL, bL, bL + up, aL + up, u0, u1, c, 0, intensity, &out)
            face(aR, bR, bR + up, aR + up, u0, u1, c, 0, intensity, &out)
            face(aL + up, bL + up, bR + up, aR + up, u0, u1, c, 1, intensity, &out)
        }
    }

    @inline(__always)
    private static func face(_ p0: Vec3, _ p1: Vec3, _ p2: Vec3, _ p3: Vec3, _ u0: Float, _ u1: Float,
                             _ c: V4, _ cap: Float, _ k: Float, _ out: inout [TrailVertex]) {
        let v0: Float = cap > 0.5 ? 1 : 0
        let v1: Float = 1
        let a = TrailVertex(pos: V4(p0.x, p0.y, p0.z, v0), color: c, extra: V4(u0, cap, k, 0))
        let b = TrailVertex(pos: V4(p1.x, p1.y, p1.z, v0), color: c, extra: V4(u1, cap, k, 0))
        let d = TrailVertex(pos: V4(p2.x, p2.y, p2.z, v1), color: c, extra: V4(u1, cap, k, 0))
        let e = TrailVertex(pos: V4(p3.x, p3.y, p3.z, v1), color: c, extra: V4(u0, cap, k, 0))
        out.append(a); out.append(b); out.append(d)
        out.append(a); out.append(d); out.append(e)
    }

    /// Closed or open polyline of plain positions (boundaries, barriers).
    static func appendLine(_ pts: [Vec3], color: Vec3, alpha: Float, height: Float, width: Float, intensity: Float,
                           closed: Bool, into out: inout [TrailVertex]) {
        var tp = pts.map { TrailPoint(p: $0, t: 0, w: width) }
        if closed, let f = tp.first { tp.append(f) }
        append(tp, color: color, alpha: alpha, height: height, intensity: intensity, into: &out)
    }
}
