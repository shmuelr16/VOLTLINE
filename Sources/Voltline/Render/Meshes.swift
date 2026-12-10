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
    let vertexCount: Int
    /// Optional morph targets: position + normal (6 floats) per vertex, one block per target, same topology.
    private(set) var morphBuffer: MTLBuffer?

    /// Mesh whose first pose is `poses[0]`; the rest become GPU morph targets (skipped if topology differs).
    convenience init?(device: MTLDevice, poses: [MeshBuilder], label: String) {
        guard let base = poses.first else { return nil }
        self.init(device: device, builder: base, label: label)
        let rest = poses.dropFirst()
        guard !rest.isEmpty, rest.allSatisfy({ $0.vertices.count == vertexCount }) else {
            if !rest.isEmpty { NSLog("VOLTLINE: morph targets of %@ differ in topology; pose blending off", label) }
            return
        }
        var data: [Float] = []
        data.reserveCapacity(vertexCount * 6 * rest.count)
        for m in rest {
            for v in m.vertices {
                data += [v.position.x, v.position.y, v.position.z, v.normal.x, v.normal.y, v.normal.z]
            }
        }
        morphBuffer = device.makeBuffer(bytes: data, length: data.count * MemoryLayout<Float>.stride)
    }

    init?(device: MTLDevice, builder: MeshBuilder, label: String) {
        guard !builder.vertices.isEmpty,
              let vb = device.makeBuffer(bytes: builder.vertices, length: MemoryLayout<MeshVertex>.stride * builder.vertices.count),
              let ib = device.makeBuffer(bytes: builder.indices, length: MemoryLayout<UInt32>.stride * builder.indices.count)
        else { return nil }
        vb.label = label
        vertexBuffer = vb
        indexBuffer = ib
        indexCount = builder.indices.count
        vertexCount = builder.vertices.count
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

// MARK: Smooth primitives used by the vehicles and riders

/// One cross-section of a sweep: center, half-width along the side axis, half-height along the up axis.
struct Section {
    var c: Vec3
    var w: Float
    var h: Float
    init(_ c: Vec3, _ w: Float, _ h: Float) { self.c = c; self.w = w; self.h = h }
    init(_ x: Float, _ y: Float, _ w: Float, _ h: Float, z: Float = 0) { c = Vec3(x, y, z); self.w = w; self.h = h }
}

extension MeshBuilder {
    /// Ellipsoid with smooth normals (unit sphere scaled by radii, then transformed by m).
    func ellipsoid(_ m: Mat4, radii r: Vec3, segU: Int = 18, segV: Int = 12, color: Vec3, glow: Float) {
        let base = UInt32(vertices.count)
        for j in 0...segV {
            let v = Float(j) / Float(segV) * .pi
            let sv = sinf(v), cv = cosf(v)
            for i in 0...segU {
                let u = Float(i) / Float(segU) * 2 * .pi
                let unit = Vec3(sv * cosf(u), cv, sv * sinf(u))
                let n = simd_normalize(m.transformDir(unit / r))
                vertices.append(MeshVertex(position: m.transformPoint(unit * r), normal: n, color: color, glow: glow))
            }
        }
        let row = UInt32(segU + 1)
        for j in 0..<UInt32(segV) {
            for i in 0..<UInt32(segU) {
                let a = base + j * row + i, b = a + row
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
    }

    func ellipsoid(center: Vec3, radii: Vec3, rotation: Mat4 = .identity, segU: Int = 18, segV: Int = 12, color: Vec3, glow: Float) {
        ellipsoid(Mat4.translation(center) * rotation, radii: radii, segU: segU, segV: segV, color: color, glow: glow)
    }

    /// Sweeps superellipse cross-sections along a path of sections.
    /// The side axis follows `side` (made perpendicular to the path); the height axis is side x tangent.
    /// `arc` limits the cross-section to an angle range (0 = side, pi/2 = top) for open shells.
    func sweep(_ secs: [Section], exponent n: Float = 2, sides: Int = 16, side ref: Vec3 = Vec3(0, 0, 1),
               upHint: Vec3? = Vec3(0, 1, 0), arc: (Float, Float)? = nil, caps: Bool = true, color: Vec3, glow: Float) {
        guard secs.count >= 2 else { return }
        let e = 2 / n
        let a0 = arc?.0 ?? 0, a1 = arc?.1 ?? 2 * .pi
        let closed = arc == nil
        var frames: [(Vec3, Vec3, Vec3)] = []   // tangent, side, up
        for i in 0..<secs.count {
            let p0 = secs[max(0, i - 1)].c, p1 = secs[min(secs.count - 1, i + 1)].c
            var t = p1 - p0
            if simd_length_squared(t) < 1e-10 { t = Vec3(1, 0, 0) }
            t = simd_normalize(t)
            var s = ref - t * simd_dot(ref, t)
            if simd_length_squared(s) < 1e-6 {
                let alt = abs(t.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
                s = alt - t * simd_dot(alt, t)
            }
            s = simd_normalize(s)
            var u = simd_normalize(simd_cross(s, t))
            if let hint = upHint, simd_dot(u, hint) < 0 { u = -u }
            frames.append((t, s, u))
        }
        func spow(_ v: Float, _ p: Float) -> Float { v < 0 ? -powf(-v, p) : powf(v, p) }
        let base = UInt32(vertices.count)
        for (i, sc) in secs.enumerated() {
            let (_, s, u) = frames[i]
            for j in 0...sides {
                let a = a0 + (a1 - a0) * Float(j) / Float(sides)
                let c = cosf(a), sn = sinf(a)
                let x = sc.w * spow(c, e), y = sc.h * spow(sn, e)
                let nx = spow(c, 2 - e) / max(sc.w, 1e-4), ny = spow(sn, 2 - e) / max(sc.h, 1e-4)
                var nrm = s * nx + u * ny
                if simd_length_squared(nrm) < 1e-12 { nrm = u }
                vertices.append(MeshVertex(position: sc.c + s * x + u * y, normal: simd_normalize(nrm), color: color, glow: glow))
            }
        }
        let row = UInt32(sides + 1)
        for i in 0..<UInt32(secs.count - 1) {
            for j in 0..<UInt32(sides) {
                let a = base + i * row + j, b = a + row
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        guard closed && caps else { return }
        for (idx, sign) in [(0, Float(-1)), (secs.count - 1, Float(1))] {
            let t = frames[idx].0 * sign
            let cb = UInt32(vertices.count)
            vertices.append(MeshVertex(position: secs[idx].c, normal: t, color: color, glow: glow))
            let ring = base + UInt32(idx) * row
            for j in 0...sides {
                var v = vertices[Int(ring) + j]
                v.normal = t
                vertices.append(v)
            }
            for j in 0..<UInt32(sides) { indices += [cb, cb + 1 + j, cb + 2 + j] }
        }
    }

    /// Round tube through points with per-point radius (smooth, capped).
    func tube(_ pts: [Vec3], radius: [Float], sides: Int = 10, side: Vec3 = Vec3(0, 0, 1), color: Vec3, glow: Float) {
        var secs: [Section] = []
        for (i, p) in pts.enumerated() {
            let r = radius[min(i, radius.count - 1)]
            secs.append(Section(p, r, r))
        }
        sweep(secs, exponent: 2, sides: sides, side: side, color: color, glow: glow)
    }

    func tube(_ a: Vec3, _ b: Vec3, r0: Float, r1: Float, sides: Int = 10, color: Vec3, glow: Float) {
        let d = simd_normalize(b - a)
        let side: Vec3 = abs(d.z) > 0.9 ? Vec3(0, 1, 0) : Vec3(0, 0, 1)
        tube([a, b], radius: [r0, r1], sides: sides, side: side, color: color, glow: glow)
    }

    /// Surface of revolution around local Z. `strip` holds (radius, z) points with their 2D normals (nr, nz).
    func revolve(_ m: Mat4, strip: [(Vec2, Vec2)], from a0: Float = 0, to a1: Float = 2 * .pi, segments: Int,
                 color: Vec3, glow: Float) {
        let base = UInt32(vertices.count)
        for (p, nn) in strip {
            for i in 0...segments {
                let a = a0 + (a1 - a0) * Float(i) / Float(segments)
                let ca = cosf(a), sa = sinf(a)
                let pos = Vec3(p.x * ca, p.x * sa, p.y)
                let n = Vec3(nn.x * ca, nn.x * sa, nn.y)
                vertices.append(MeshVertex(position: m.transformPoint(pos), normal: simd_normalize(m.transformDir(n)),
                                           color: color, glow: glow))
            }
        }
        let row = UInt32(segments + 1)
        for k in 0..<UInt32(strip.count - 1) {
            for i in 0..<UInt32(segments) {
                let a = base + k * row + i, b = a + row
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
    }

    /// Curved block: rectangle (r0...r1, z0...z1) revolved from a0 to a1 around local Z, with end caps.
    func arcBlock(_ m: Mat4, r0: Float, r1: Float, z0: Float, z1: Float, from a0: Float, to a1: Float, segments: Int,
                  color: Vec3, glow: Float) {
        revolve(m, strip: [(Vec2(r1, z0), Vec2(1, 0)), (Vec2(r1, z1), Vec2(1, 0))], from: a0, to: a1, segments: segments, color: color, glow: glow)
        revolve(m, strip: [(Vec2(r0, z0), Vec2(-1, 0)), (Vec2(r0, z1), Vec2(-1, 0))], from: a0, to: a1, segments: segments, color: color, glow: glow)
        revolve(m, strip: [(Vec2(r0, z1), Vec2(0, 1)), (Vec2(r1, z1), Vec2(0, 1))], from: a0, to: a1, segments: segments, color: color, glow: glow)
        revolve(m, strip: [(Vec2(r0, z0), Vec2(0, -1)), (Vec2(r1, z0), Vec2(0, -1))], from: a0, to: a1, segments: segments, color: color, glow: glow)
        for a in [a0, a1] {
            let d = Vec3(cosf(a), sinf(a), 0)
            func p(_ r: Float, _ z: Float) -> Vec3 { m.transformPoint(d * r + Vec3(0, 0, z)) }
            let ctr = m.transformPoint(d * ((r0 + r1) / 2) + Vec3(0, 0, (z0 + z1) / 2) +
                                       Vec3(-sinf(a), cosf(a), 0) * (a == a0 ? 0.01 : -0.01))
            quad(p(r0, z0), p(r1, z0), p(r1, z1), p(r0, z1), color: color, glow: glow, outwardFrom: ctr)
        }
    }

    /// Flat panel quad given by four corners (two-sided lighting is handled in the shader).
    func panel(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, color: Vec3, glow: Float) {
        quad(a, b, c, d, color: color, glow: glow)
    }
}
