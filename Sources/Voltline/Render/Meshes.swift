import Metal
import simd
import VoltlineCore

struct MeshVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var color: SIMD3<Float>
    var glow: Float
}

final class Mesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int

    init?(device: MTLDevice, builder: MeshBuilder, label: String) {
        guard !builder.vertices.isEmpty,
              let vb = device.makeBuffer(bytes: builder.vertices, length: MemoryLayout<MeshVertex>.stride * builder.vertices.count),
              let ib = device.makeBuffer(bytes: builder.indices, length: MemoryLayout<UInt32>.stride * builder.indices.count)
        else { return nil }
        vb.label = label
        vertexBuffer = vb
        indexBuffer = ib
        indexCount = builder.indices.count
    }
}

/// Procedural geometry builder. Flat faces are oriented away from a reference center,
/// so convex primitives always get outward normals regardless of winding.
final class MeshBuilder {
    var vertices: [MeshVertex] = []
    var indices: [UInt32] = []

    func tri(_ a: Vec3, _ b: Vec3, _ c: Vec3, color: Vec3, glow: Float, outwardFrom center: Vec3? = nil) {
        var n = simd_cross(b - a, c - a)
        let len = simd_length(n)
        if len < 1e-10 { return }
        n /= len
        if let ctr = center, simd_dot(n, (a + b + c) / 3 - ctr) < 0 { n = -n }
        let base = UInt32(vertices.count)
        vertices.append(MeshVertex(position: a, normal: n, color: color, glow: glow))
        vertices.append(MeshVertex(position: b, normal: n, color: color, glow: glow))
        vertices.append(MeshVertex(position: c, normal: n, color: color, glow: glow))
        indices += [base, base + 1, base + 2]
    }

    func quad(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, color: Vec3, glow: Float, outwardFrom center: Vec3? = nil) {
        tri(a, b, c, color: color, glow: glow, outwardFrom: center)
        tri(a, c, d, color: color, glow: glow, outwardFrom: center)
    }

    /// Unit cube [-0.5, 0.5]^3 transformed by m.
    func box(_ m: Mat4, color: Vec3, glow: Float) {
        let c = m.transformPoint(.zero)
        func p(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { m.transformPoint(Vec3(x, y, z)) }
        let h: Float = 0.5
        quad(p(-h, -h, h), p(h, -h, h), p(h, h, h), p(-h, h, h), color: color, glow: glow, outwardFrom: c)
        quad(p(-h, -h, -h), p(-h, h, -h), p(h, h, -h), p(h, -h, -h), color: color, glow: glow, outwardFrom: c)
        quad(p(h, -h, -h), p(h, h, -h), p(h, h, h), p(h, -h, h), color: color, glow: glow, outwardFrom: c)
        quad(p(-h, -h, -h), p(-h, -h, h), p(-h, h, h), p(-h, h, -h), color: color, glow: glow, outwardFrom: c)
        quad(p(-h, h, -h), p(-h, h, h), p(h, h, h), p(h, h, -h), color: color, glow: glow, outwardFrom: c)
        quad(p(-h, -h, -h), p(h, -h, -h), p(h, -h, h), p(-h, -h, h), color: color, glow: glow, outwardFrom: c)
    }

    func box(center: Vec3, size: Vec3, color: Vec3, glow: Float) {
        box(Mat4.translation(center) * Mat4.scale(size), color: color, glow: glow)
    }

    /// Unit wedge: footprint [-0.5, 0.5]^2, top surface rises from y=0 at x=-0.5 to y=1 at x=+0.5.
    func wedge(_ m: Mat4, color: Vec3, glow: Float) {
        func p(_ x: Float, _ y: Float, _ z: Float) -> Vec3 { m.transformPoint(Vec3(x, y, z)) }
        let c = m.transformPoint(Vec3(0.17, 0.33, 0))
        let h: Float = 0.5
        quad(p(-h, 0, -h), p(h, 0, -h), p(h, 0, h), p(-h, 0, h), color: color, glow: glow, outwardFrom: c)       // bottom
        quad(p(-h, 0, -h), p(-h, 0, h), p(h, 1, h), p(h, 1, -h), color: color, glow: glow, outwardFrom: c)       // slope
        quad(p(h, 0, -h), p(h, 1, -h), p(h, 1, h), p(h, 0, h), color: color, glow: glow, outwardFrom: c)         // back
        tri(p(-h, 0, h), p(h, 0, h), p(h, 1, h), color: color, glow: glow, outwardFrom: c)
        tri(p(-h, 0, -h), p(h, 1, -h), p(h, 0, -h), color: color, glow: glow, outwardFrom: c)
    }

    /// Extrudes a convex side profile (x, y) between z0 and z1.
    func extrude(_ profile: [Vec2], z0: Float, z1: Float, transform m: Mat4 = .identity, color: Vec3, glow: Float) {
        let n = profile.count
        guard n >= 3 else { return }
        var cx = Vec2(0, 0)
        for p in profile { cx += p }
        cx /= Float(n)
        let center = m.transformPoint(Vec3(cx.x, cx.y, (z0 + z1) / 2))
        func p(_ v: Vec2, _ z: Float) -> Vec3 { m.transformPoint(Vec3(v.x, v.y, z)) }
        for i in 0..<n {
            let a = profile[i], b = profile[(i + 1) % n]
            quad(p(a, z0), p(b, z0), p(b, z1), p(a, z1), color: color, glow: glow, outwardFrom: center)
            tri(p(cx, z1), p(a, z1), p(b, z1), color: color, glow: glow, outwardFrom: center)
            tri(p(cx, z0), p(b, z0), p(a, z0), color: color, glow: glow, outwardFrom: center)
        }
    }

    /// Cylinder along local Z (radius 1, z in [-0.5, 0.5]) with smooth sides and flat caps.
    func cylinderZ(_ m: Mat4, segments: Int, color: Vec3, glow: Float, capColor: Vec3? = nil, capGlow: Float? = nil) {
        let base = UInt32(vertices.count)
        for i in 0...segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            let n = m.transformDir(Vec3(cosf(a), sinf(a), 0))
            let nn = simd_normalize(n)
            vertices.append(MeshVertex(position: m.transformPoint(Vec3(cosf(a), sinf(a), -0.5)), normal: nn, color: color, glow: glow))
            vertices.append(MeshVertex(position: m.transformPoint(Vec3(cosf(a), sinf(a), 0.5)), normal: nn, color: color, glow: glow))
        }
        for i in 0..<UInt32(segments) {
            let k = base + i * 2
            indices += [k, k + 2, k + 1, k + 1, k + 2, k + 3]
        }
        let cc = capColor ?? color, cg = capGlow ?? glow
        for zSide: Float in [-0.5, 0.5] {
            let ctr = m.transformPoint(Vec3(0, 0, zSide))
            let n = simd_normalize(m.transformDir(Vec3(0, 0, zSide)))
            let cb = UInt32(vertices.count)
            vertices.append(MeshVertex(position: ctr, normal: n, color: cc, glow: cg))
            for i in 0...segments {
                let a = Float(i) / Float(segments) * 2 * .pi
                vertices.append(MeshVertex(position: m.transformPoint(Vec3(cosf(a), sinf(a), zSide)), normal: n, color: cc, glow: cg))
            }
            for i in 0..<UInt32(segments) { indices += [cb, cb + 1 + i, cb + 2 + i] }
        }
    }

    /// Torus around local Z axis (ring in the XY plane).
    func torusZ(_ m: Mat4, major R: Float, minor r: Float, segU: Int, segV: Int, color: Vec3, glow: Float) {
        let base = UInt32(vertices.count)
        for i in 0...segU {
            let u = Float(i) / Float(segU) * 2 * .pi
            let cu = cosf(u), su = sinf(u)
            for j in 0...segV {
                let v = Float(j) / Float(segV) * 2 * .pi
                let cv = cosf(v), sv = sinf(v)
                let p = Vec3((R + r * cv) * cu, (R + r * cv) * su, r * sv)
                let n = Vec3(cv * cu, cv * su, sv)
                vertices.append(MeshVertex(position: m.transformPoint(p), normal: simd_normalize(m.transformDir(n)), color: color, glow: glow))
            }
        }
        let row = UInt32(segV + 1)
        for i in 0..<UInt32(segU) {
            for j in 0..<UInt32(segV) {
                let a = base + i * row + j, b = a + row
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
    }

    func octahedron(_ m: Mat4, color: Vec3, glow: Float) {
        let c = m.transformPoint(.zero)
        let px = m.transformPoint(Vec3(1, 0, 0)), nx = m.transformPoint(Vec3(-1, 0, 0))
        let py = m.transformPoint(Vec3(0, 1, 0)), ny = m.transformPoint(Vec3(0, -1, 0))
        let pz = m.transformPoint(Vec3(0, 0, 1)), nz = m.transformPoint(Vec3(0, 0, -1))
        for (a, b) in [(px, pz), (pz, nx), (nx, nz), (nz, px)] {
            tri(a, b, py, color: color, glow: glow, outwardFrom: c)
            tri(a, b, ny, color: color, glow: glow, outwardFrom: c)
        }
    }

    func tetra(_ m: Mat4, color: Vec3, glow: Float) {
        let p0 = m.transformPoint(Vec3(1, 1, 1)), p1 = m.transformPoint(Vec3(-1, -1, 1))
        let p2 = m.transformPoint(Vec3(-1, 1, -1)), p3 = m.transformPoint(Vec3(1, -1, -1))
        let c = (p0 + p1 + p2 + p3) / 4
        tri(p0, p1, p2, color: color, glow: glow, outwardFrom: c)
        tri(p0, p3, p1, color: color, glow: glow, outwardFrom: c)
        tri(p0, p2, p3, color: color, glow: glow, outwardFrom: c)
        tri(p1, p3, p2, color: color, glow: glow, outwardFrom: c)
    }

    /// Unit quad in XY plane, uv stored in color.xy.
    func uvQuad() {
        let n = Vec3(0, 0, 1)
        let base = UInt32(vertices.count)
        vertices.append(MeshVertex(position: Vec3(-0.5, -0.5, 0), normal: n, color: Vec3(0, 1, 0), glow: 1))
        vertices.append(MeshVertex(position: Vec3(0.5, -0.5, 0), normal: n, color: Vec3(1, 1, 0), glow: 1))
        vertices.append(MeshVertex(position: Vec3(0.5, 0.5, 0), normal: n, color: Vec3(1, 0, 0), glow: 1))
        vertices.append(MeshVertex(position: Vec3(-0.5, 0.5, 0), normal: n, color: Vec3(0, 0, 0), glow: 1))
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }
}

// MARK: Bike designs (all original)

struct BikeDesign {
    var wheelRadius: Float
    var halfBase: Float
    var wheelWidth: Float
    var hull: [Vec2]
    var hullWidth: Float
    var canopy: [Vec2]
    var canopyWidth: Float
    var stripY: Float
    var extras: (MeshBuilder, Vec3, Vec3) -> Void

    static let hullColor = Vec3(0.018, 0.02, 0.026)
    static let canopyColor = Vec3(0.03, 0.045, 0.06)
    static let trimColor = Vec3(0.08, 0.085, 0.1)

    static func design(for id: String) -> BikeDesign {
        switch id {
        case "lancer":
            return BikeDesign(
                wheelRadius: 0.6, halfBase: 1.32, wheelWidth: 0.46,
                hull: [Vec2(-2.15, 0.4), Vec2(2.2, 0.4), Vec2(2.55, 0.55), Vec2(1.9, 0.86), Vec2(0.4, 1.12),
                       Vec2(-0.9, 1.16), Vec2(-1.85, 1.02), Vec2(-2.25, 0.72)],
                hullWidth: 0.32,
                canopy: [Vec2(-0.95, 0.98), Vec2(0.95, 0.98), Vec2(0.5, 1.28), Vec2(-0.2, 1.4), Vec2(-0.85, 1.32)],
                canopyWidth: 0.46, stripY: 0.58,
                extras: { b, _, glow in
                    // Long nose lance with a glowing tip
                    b.box(center: Vec3(2.4, 0.62, 0), size: Vec3(0.6, 0.05, 0.05), color: glow, glow: 1)
                    b.box(center: Vec3(-1.4, 1.2, 0), size: Vec3(0.9, 0.04, 0.4), color: BikeDesign.trimColor, glow: 0)
                })
        case "helix":
            return BikeDesign(
                wheelRadius: 0.66, halfBase: 1.08, wheelWidth: 0.52,
                hull: [Vec2(-1.9, 0.44), Vec2(1.8, 0.44), Vec2(2.1, 0.66), Vec2(1.5, 1.0), Vec2(0.5, 1.2),
                       Vec2(-0.7, 1.24), Vec2(-1.6, 1.1), Vec2(-2.0, 0.8)],
                hullWidth: 0.36,
                canopy: [Vec2(-0.7, 1.02), Vec2(0.8, 1.02), Vec2(0.5, 1.36), Vec2(-0.15, 1.5), Vec2(-0.65, 1.42)],
                canopyWidth: 0.52, stripY: 0.62,
                extras: { b, _, _ in
                    // Twin reactor pods on the flanks with glowing rings
                    for z: Float in [-0.3, 0.3] {
                        b.cylinderZ(Mat4.translation(Vec3(-0.55, 0.78, z)) * Mat4.rotationY(.pi / 2) * Mat4.scale(Vec3(0.16, 0.16, 0.9)),
                                    segments: 14, color: BikeDesign.trimColor, glow: 0)
                        b.torusZ(Mat4.translation(Vec3(-1.0, 0.78, z)) * Mat4.rotationY(.pi / 2), major: 0.16, minor: 0.03,
                                 segU: 16, segV: 6, color: Vec3(1, 1, 1), glow: 1)
                    }
                })
        case "nova":
            return BikeDesign(
                wheelRadius: 0.58, halfBase: 0.9, wheelWidth: 0.5,
                hull: [Vec2(-1.6, 0.42), Vec2(1.55, 0.42), Vec2(1.8, 0.66), Vec2(1.3, 1.02), Vec2(0.3, 1.25),
                       Vec2(-0.7, 1.26), Vec2(-1.4, 1.1), Vec2(-1.7, 0.78)],
                hullWidth: 0.38,
                canopy: [Vec2(-0.75, 1.0), Vec2(0.75, 1.0), Vec2(0.55, 1.4), Vec2(0.0, 1.58), Vec2(-0.6, 1.48)],
                canopyWidth: 0.56, stripY: 0.6,
                extras: { b, _, glow in
                    b.box(center: Vec3(-1.62, 1.12, 0), size: Vec3(0.3, 0.05, 0.62), color: glow, glow: 1)
                })
        case "wraith":
            return BikeDesign(
                wheelRadius: 0.66, halfBase: 1.15, wheelWidth: 0.5,
                hull: [Vec2(-2.0, 0.4), Vec2(1.95, 0.4), Vec2(2.35, 0.58), Vec2(1.7, 0.92), Vec2(0.5, 1.14),
                       Vec2(-0.8, 1.2), Vec2(-1.75, 1.1), Vec2(-2.15, 0.74)],
                hullWidth: 0.34,
                canopy: [Vec2(-0.85, 1.0), Vec2(0.9, 1.0), Vec2(0.4, 1.3), Vec2(-0.3, 1.42), Vec2(-0.85, 1.34)],
                canopyWidth: 0.5, stripY: 0.6,
                extras: { b, _, glow in
                    // Swept tail fin and side blades
                    b.extrude([Vec2(-2.05, 1.05), Vec2(-1.3, 1.15), Vec2(-1.85, 1.75)], z0: -0.03, z1: 0.03,
                              color: BikeDesign.trimColor, glow: 0)
                    b.box(center: Vec3(-1.75, 1.45, 0), size: Vec3(0.04, 0.5, 0.07), color: glow, glow: 1)
                    for z: Float in [-0.27, 0.27] {
                        b.box(Mat4.translation(Vec3(0.2, 0.9, z)) * Mat4.rotationZ(-0.25) * Mat4.scale(Vec3(1.4, 0.06, 0.04)),
                              color: glow, glow: 1)
                    }
                })
        default:
            return BikeDesign(
                wheelRadius: 0.62, halfBase: 1.05, wheelWidth: 0.5,
                hull: [Vec2(-1.85, 0.42), Vec2(1.75, 0.42), Vec2(2.05, 0.62), Vec2(1.55, 0.95), Vec2(0.6, 1.18),
                       Vec2(-0.6, 1.22), Vec2(-1.5, 1.08), Vec2(-1.95, 0.78)],
                hullWidth: 0.34,
                canopy: [Vec2(-0.75, 1.0), Vec2(0.85, 1.0), Vec2(0.55, 1.32), Vec2(-0.1, 1.48), Vec2(-0.7, 1.4)],
                canopyWidth: 0.5, stripY: 0.6,
                extras: { _, _, _ in })
        }
    }

    /// Body mesh (everything except wheels). Glowing parts use glow=1 and take the racer color.
    func buildBody() -> MeshBuilder {
        let b = MeshBuilder()
        let white = Vec3(1, 1, 1)
        b.extrude(hull, z0: -hullWidth / 2, z1: hullWidth / 2, color: BikeDesign.hullColor, glow: 0)
        // The canopy is drawn separately as glass (buildCanopy); the rider sits inside it.
        let minX = hull.map { $0.x }.min() ?? -2, maxX = hull.map { $0.x }.max() ?? 2
        let cMin = canopy.map { $0.x }.min() ?? -1, cMax = canopy.map { $0.x }.max() ?? 1
        let cY = canopy.map { $0.y }.min() ?? 1
        for side: Float in [-1, 1] {
            // Side energy strip along the hull
            b.box(center: Vec3((minX + maxX) / 2 + 0.05, stripY, side * (hullWidth / 2 + 0.012)),
                  size: Vec3(maxX - minX - 0.25, 0.05, 0.02), color: white, glow: 1)
            // Canopy seam
            b.box(center: Vec3((cMin + cMax) / 2, cY + 0.02, side * (canopyWidth / 2 + 0.01)),
                  size: Vec3(cMax - cMin - 0.1, 0.035, 0.02), color: white, glow: 1)
            // Lower sill
            b.box(center: Vec3((minX + maxX) / 2, 0.47, side * (hullWidth / 2 + 0.01)),
                  size: Vec3(maxX - minX - 0.6, 0.02, 0.015), color: white, glow: 0.6)
        }
        // Canopy spine and visor glow
        let top = canopy.max { $0.y < $1.y } ?? Vec2(0, 1.4)
        b.box(center: Vec3(top.x - 0.1, top.y + 0.01, 0), size: Vec3(0.9, 0.025, 0.06), color: white, glow: 1)
        // Canopy floor (seat pan) so the glass has something to sit on
        b.box(center: Vec3((cMin + cMax) / 2, cY - 0.01, 0), size: Vec3(cMax - cMin - 0.05, 0.03, canopyWidth - 0.02),
              color: BikeDesign.trimColor, glow: 0)
        buildRider(b, top: top, cMin: cMin, cMax: cMax, cY: cY)
        // Nose and tail lights
        b.box(center: Vec3(maxX - 0.02, 0.56, 0), size: Vec3(0.05, 0.06, hullWidth * 0.8), color: white, glow: 1)
        b.box(center: Vec3(minX + 0.02, 0.82, 0), size: Vec3(0.05, 0.22, hullWidth * 0.7), color: white, glow: 1)
        // Wheel forks
        for x: Float in [-halfBase, halfBase] {
            b.box(center: Vec3(x, wheelRadius + 0.05, 0), size: Vec3(0.5, 0.12, hullWidth + 0.04), color: BikeDesign.trimColor, glow: 0)
        }
        extras(b, Vec3(0, 0, 0), white)
        return b
    }

    /// Rider in a sport crouch: helmet with glowing visor, torso, arms to the bars, suit light lines.
    private func buildRider(_ b: MeshBuilder, top: Vec2, cMin: Float, cMax: Float, cY: Float) {
        let suit = Vec3(0.022, 0.025, 0.032)
        let helmetCol = Vec3(0.035, 0.04, 0.05)
        let white = Vec3(1, 1, 1)
        let half = min(0.17, canopyWidth / 2 - 0.06)
        // Helmet: rounded side profile extruded across the canopy
        let hc = Vec2(top.x + 0.08, top.y - 0.17)
        var helmet: [Vec2] = []
        for k in 0..<12 {
            let a = Float(k) / 12 * 2 * .pi
            helmet.append(hc + Vec2(cosf(a) * 0.17, sinf(a) * 0.14))
        }
        b.extrude(helmet, z0: -half * 0.8, z1: half * 0.8, color: helmetCol, glow: 0)
        b.box(center: Vec3(hc.x + 0.14, hc.y + 0.0, 0), size: Vec3(0.06, 0.09, half * 1.6), color: white, glow: 1)
        for side: Float in [-1, 1] {
            b.torusZ(Mat4.translation(Vec3(hc.x, hc.y, side * half * 0.8)) * Mat4.scale(Vec3(1, 0.85, 1)), major: 0.15, minor: 0.014,
                     segU: 20, segV: 4, color: white, glow: 1)
        }
        b.box(center: Vec3(hc.x - 0.02, hc.y + 0.14, 0), size: Vec3(0.24, 0.03, 0.05), color: white, glow: 1)
        // Torso from hips to shoulders, leaning forward
        let hips = Vec2(top.x - 0.62, cY - 0.02)
        let shoulders = Vec2(hc.x - 0.12, hc.y - 0.12)
        func segment(_ a: Vec2, _ c: Vec2, thick: Float, width: Float, z: Float, color: Vec3, glow: Float) {
            let d = c - a
            let len = simd_length(d)
            let ang = atan2f(d.y, d.x)
            let mid = (a + c) / 2
            b.box(Mat4.translation(Vec3(mid.x, mid.y, z)) * Mat4.rotationZ(ang) * Mat4.scale(Vec3(len, thick, width)),
                  color: color, glow: glow)
        }
        segment(hips, shoulders, thick: 0.24, width: half * 2, z: 0, color: suit, glow: 0)
        segment(hips + Vec2(0, 0.11), shoulders + Vec2(0, 0.11), thick: 0.035, width: half * 2 + 0.02, z: 0, color: white, glow: 1)
        // Arms reaching the handlebars
        let bars = Vec2(min(cMax - 0.08, hc.x + 0.45), cY + 0.04)
        for side: Float in [-1, 1] {
            let z = side * (half - 0.03)
            let elbow = (shoulders + bars) / 2 + Vec2(0, -0.04)
            segment(shoulders, elbow, thick: 0.08, width: 0.08, z: z, color: suit, glow: 0)
            segment(elbow, bars, thick: 0.07, width: 0.07, z: z, color: suit, glow: 0)
            segment(shoulders + Vec2(0, 0.04), elbow + Vec2(0, 0.04), thick: 0.025, width: 0.09, z: z, color: white, glow: 1)
        }
        b.box(center: Vec3(bars.x, bars.y, 0), size: Vec3(0.05, 0.05, half * 2 + 0.06), color: BikeDesign.trimColor, glow: 0)
        _ = cMin
    }

    /// Glass canopy shell (drawn translucent).
    func buildCanopy() -> MeshBuilder {
        let b = MeshBuilder()
        b.extrude(canopy, z0: -canopyWidth / 2, z1: canopyWidth / 2, color: Vec3(1, 1, 1), glow: 0)
        return b
    }

    static func buildWheel() -> MeshBuilder {
        // Unit wheel: radius 1, width 1 along Z.
        let b = MeshBuilder()
        let dark = Vec3(0.012, 0.013, 0.016)
        b.cylinderZ(.identity, segments: 40, color: dark, glow: 0, capColor: Vec3(0.02, 0.022, 0.028), capGlow: 0)
        for z: Float in [-0.5, 0.5] {
            b.torusZ(Mat4.translation(Vec3(0, 0, z)), major: 0.9, minor: 0.05, segU: 48, segV: 6, color: Vec3(1, 1, 1), glow: 1)
            b.torusZ(Mat4.translation(Vec3(0, 0, z)), major: 0.28, minor: 0.035, segU: 24, segV: 6, color: Vec3(1, 1, 1), glow: 0.8)
            // Rotating segments (make spin visible)
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi
                b.box(Mat4.translation(Vec3(0, 0, z)) * Mat4.rotationZ(a) * Mat4.translation(Vec3(0.6, 0, 0)) *
                      Mat4.scale(Vec3(0.34, 0.06, 0.04)), color: Vec3(1, 1, 1), glow: 0.7)
            }
        }
        return b
    }
}
