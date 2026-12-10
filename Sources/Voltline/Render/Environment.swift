import Metal
import simd
import VoltlineCore

/// Static geometry of a scene: the Vault city, arena structures, race track dressing.
/// The menu's demo arena sits behind the hero bike, offset along -Z.
let menuArenaOffset: Float = 175

final class Environment {
    enum Kind: Equatable {
        case menu
        case arena(ArenaKind)
        case race(TrackKind)
    }

    let kind: Kind
    var buildings: MTLBuffer?
    var buildingCount = 0
    var signs: MTLBuffer?
    var signCount = 0
    var props: [(MeshKind, MTLBuffer, Int)] = []
    var arenaWalls: MTLBuffer?       // arena-space energy walls
    var arenaWallCount = 0
    var worldWalls: MTLBuffer?       // world-space energy walls (race barriers)
    var worldWallCount = 0
    var fogColor = Vec3(0.02, 0.035, 0.06)
    var fogDensity: Float = 0.0016
    var lightDir = simd_normalize(Vec3(0.35, 0.8, 0.25))
    var gridColor = Vec3(0.0, 0.6, 1.0)
    var gridIntensity: Float = 1

    init(kind: Kind) { self.kind = kind }

    static func build(kind: Kind, device: MTLDevice, preset: GraphicsPreset, seed: UInt64 = 42) -> Environment {
        let env = Environment(kind: kind)
        var rng = RNG(seed: seed)
        var clear: (Vec2) -> Float     // returns clearance distance requirement violation (>0 = blocked)
        var arena: Arena? = nil
        var track: Track? = nil
        switch kind {
        case .menu:
            // Hero platform at the origin plus the demo arena behind it (centered at z = -175).
            clear = { p in max(60 - simd_length(p), 132 - max(abs(p.x), abs(p.y + menuArenaOffset))) }
            env.gridColor = Vec3(0.0, 0.55, 1.0)
        case .arena(let k):
            let a = Arena(kind: k)
            arena = a
            env.gridColor = a.gridColor
            let h = a.half + 30
            clear = { p in a.isCircle ? (h - simd_length(p)) : min(h - abs(p.x), h - abs(p.y)) }
        case .race(let k):
            let t = Track(kind: k)
            track = t
            env.gridColor = Vec3(0.1, 0.5, 0.9)
            env.gridIntensity = 0.6
            clear = { p in (t.halfWidth + 14) - t.distanceToCenterline(p, stride: 4) }
        }

        // ---- City blocks
        var bld: [InstanceData] = []
        let edgeColors: [Vec3] = [Vec3(0.05, 0.75, 1.0), Vec3(0.05, 0.75, 1.0), Vec3(0.1, 0.55, 1.0),
                                  Vec3(0.9, 0.15, 0.85), Vec3(1.0, 0.55, 0.1), Vec3(0.55, 0.3, 1.0)]
        let block: Float = 36
        let extent: Float = 760
        var x = -extent
        while x <= extent {
            var z = -extent
            while z <= extent {
                let c = Vec2(x + rng.range(-6, 6), z + rng.range(-6, 6))
                let dist = simd_length(c)
                let foot = Vec2(rng.range(12, 26), rng.range(12, 26))
                let r = max(foot.x, foot.y) * 0.75
                if clear(c) + r > 0 || rng.float() > preset.buildingDensity * (dist < 400 ? 0.92 : 0.7) {
                    z += block
                    continue
                }
                let far = saturate((dist - 150) / 500)
                var height = rng.range(18, 70) + far * rng.range(40, 260)
                if rng.chance(0.06) { height *= 1.8 }
                let col = edgeColors[rng.int(edgeColors.count)]
                let intensity = rng.range(1.6, 3.6)
                let m = Mat4.translation(Vec3(c.x, height / 2, c.y)) * Mat4.scale(Vec3(foot.x, height, foot.y))
                bld.append(InstanceData(model: m, tint: V4(col.x, col.y, col.z, intensity),
                                        params: V4(1, rng.range(0.4, 1.0), rng.range(0, 100), 0)))
                // Occasional stacked setback tower on top
                if height > 90 && rng.chance(0.5) {
                    let h2 = height * rng.range(0.25, 0.5)
                    let f2 = foot * rng.range(0.45, 0.7)
                    let m2 = Mat4.translation(Vec3(c.x, height + h2 / 2, c.y)) * Mat4.scale(Vec3(f2.x, h2, f2.y))
                    bld.append(InstanceData(model: m2, tint: V4(col.x, col.y, col.z, intensity * 1.2),
                                            params: V4(1, 0.5, rng.range(0, 100), 0)))
                }
                z += block
            }
            x += block
        }
        // Giant processor pillars reaching the ceiling.
        for i in 0..<10 {
            let a = Float(i) / 10 * 2 * .pi + 0.3
            let r: Float = 1050 + rng.range(-60, 60)
            let p = Vec2(cosf(a), sinf(a)) * r
            let m = Mat4.translation(Vec3(p.x, 450, p.y)) * Mat4.scale(Vec3(70, 900, 70))
            bld.append(InstanceData(model: m, tint: V4(0.05, 0.7, 1.0, 3.0), params: V4(1, 1.0, Float(i) * 7, 0)))
        }
        env.buildingCount = bld.count
        env.buildings = device.makeBuffer(bytes: bld, length: MemoryLayout<InstanceData>.stride * max(1, bld.count))

        // ---- Holographic billboards facing the play area
        var signs: [InstanceData] = []
        let signCount = 14
        for i in 0..<signCount {
            var placed = false
            for _ in 0..<30 {
                let a = Float(i) / Float(signCount) * 2 * .pi + rng.range(-0.15, 0.15)
                let rad: Float
                switch kind {
                case .arena(let k): rad = Arena(kind: k).half + rng.range(60, 140)
                case .race: rad = rng.range(320, 420)
                case .menu: rad = rng.range(260, 360)
                }
                let p = Vec2(cosf(a), sinf(a)) * rad
                if clear(p) > -8 { continue }
                let w: Float = rng.range(36, 60)
                let h = w / 4
                let y = rng.range(28, 70)
                let yaw = atan2f(-p.x, -p.y)
                let m = Mat4.translation(Vec3(p.x, y, p.y)) * Mat4.rotationY(yaw) * Mat4.scale(Vec3(w, h, 1))
                let slot = i % TextureFactory.slotCount
                let bc = TextureFactory.brands[slot].color
                let col = V4(Float(bc.redComponent), Float(bc.greenComponent), Float(bc.blueComponent), Float(i) * 3.7)
                signs.append(InstanceData(model: m, tint: col, params: TextureFactory.rect(slot)))
                // Support pylon under the sign
                let pm = Mat4.translation(Vec3(p.x, (y - h / 2) / 2, p.y)) * Mat4.scale(Vec3(2.2, y - h / 2, 2.2))
                bld.append(InstanceData(model: pm, tint: V4(col.x, col.y, col.z, 2), params: V4(1, 0, 0, 0)))
                placed = true
                break
            }
            _ = placed
        }
        // Rebuild building buffer with pylons included.
        env.buildingCount = bld.count
        env.buildings = device.makeBuffer(bytes: bld, length: MemoryLayout<InstanceData>.stride * max(1, bld.count))
        env.signCount = signs.count
        if !signs.isEmpty {
            env.signs = device.makeBuffer(bytes: signs, length: MemoryLayout<InstanceData>.stride * signs.count)
        }

        // ---- Arena structures and walls
        var props: [MeshKind: [InstanceData]] = [:]
        var awalls: [TrailVertex] = []
        var wwalls: [TrailVertex] = []
        if let a = arena {
            let wc = a.wallColor
            if a.isCircle {
                var pts: [Vec3] = []
                for i in 0..<96 {
                    let ang = Float(i) / 96 * 2 * .pi
                    pts.append(Vec3(cosf(ang) * a.half, 0, sinf(ang) * a.half))
                }
                WallMesher.appendLine(pts, color: wc, alpha: 0.85, height: 6, width: 0.8, intensity: 1.2, closed: true, into: &awalls)
            } else if a.kind != .collapse {
                let h = a.half
                WallMesher.appendLine([Vec3(-h, 0, -h), Vec3(h, 0, -h), Vec3(h, 0, h), Vec3(-h, 0, h)],
                                      color: wc, alpha: 0.85, height: 6, width: 0.8, intensity: 1.2, closed: true, into: &awalls)
            }
            if !a.isCircle {
                let h = a.half + 4
                for sx: Float in [-1, 1] {
                    for sz: Float in [-1, 1] {
                        props[.cube, default: []].append(InstanceData(
                            model: Mat4.translation(Vec3(sx * h, 14, sz * h)) * Mat4.scale(Vec3(5, 28, 5)),
                            tint: V4(wc.x, wc.y, wc.z, 3), params: V4(1, 0.8, 3, 0)))
                    }
                }
            }
            for b in a.blocks {
                switch b.kind {
                case .box:
                    props[.cube, default: []].append(InstanceData(
                        model: Mat4.translation(b.center) * Mat4.scale(b.size),
                        tint: V4(wc.x, wc.y, wc.z, 2.5), params: V4(2, 0, 0, 0)))
                case .wedge:
                    let yaw = atan2f(-b.rise.y, b.rise.x)
                    props[.wedge, default: []].append(InstanceData(
                        model: Mat4.translation(b.center) * Mat4.rotationY(yaw) * Mat4.scale(b.size),
                        tint: V4(wc.x, wc.y, wc.z, 2.0), params: V4(2, 0.5, 0, 0)))
                }
            }
        }
        if let t = track {
            // Barrier walls along both track edges
            for side: Float in [-1, 1] {
                var pts: [Vec3] = []
                var i = 0
                while i < t.sampleCount {
                    let p = t.pts[i] + rightOf(t.tangents[i]) * (t.halfWidth + 0.4) * side
                    pts.append(Vec3(p.x, 0, p.y))
                    i += 3
                }
                WallMesher.appendLine(pts, color: Vec3(0.1, 0.6, 1.0), alpha: 0.7, height: 1.3, width: 0.5, intensity: 0.9,
                                      closed: true, into: &wwalls)
            }
            // Road dressing: center dashes and edge strips as thin glowing bars
            var i = 0
            while i < t.sampleCount {
                let p = t.pts[i], tg = t.tangents[i]
                let yaw = -headingFromDir(tg)
                if (i / 3) % 2 == 0 {
                    props[.glowCube, default: []].append(InstanceData(
                        model: Mat4.translation(Vec3(p.x, 0.02, p.y)) * Mat4.rotationY(yaw) * Mat4.scale(Vec3(4.5, 0.04, 0.25)),
                        tint: V4(0.3, 0.8, 1.0, 1.2)))
                }
                for side: Float in [-1, 1] {
                    let q = p + rightOf(tg) * (t.halfWidth - 0.6) * side
                    props[.glowCube, default: []].append(InstanceData(
                        model: Mat4.translation(Vec3(q.x, 0.02, q.y)) * Mat4.rotationY(yaw) * Mat4.scale(Vec3(6.2, 0.04, 0.18)),
                        tint: V4(0.1, 0.55, 1.0, 1.5)))
                }
                i += 3
            }
            // Start / finish line
            let s0 = t.pts[0], st = t.tangents[0]
            for k in -5...5 {
                let q = s0 + rightOf(st) * Float(k) * 2
                props[.glowCube, default: []].append(InstanceData(
                    model: Mat4.translation(Vec3(q.x, 0.03, q.y)) * Mat4.rotationY(-headingFromDir(st)) * Mat4.scale(Vec3(1.2, 0.05, 1.8)),
                    tint: k % 2 == 0 ? V4(1, 1, 1, 3) : V4(0.05, 0.7, 1, 3)))
            }
        }
        for (k, list) in props where !list.isEmpty {
            if let buf = device.makeBuffer(bytes: list, length: MemoryLayout<InstanceData>.stride * list.count) {
                env.props.append((k, buf, list.count))
            }
        }
        if !awalls.isEmpty {
            env.arenaWalls = device.makeBuffer(bytes: awalls, length: MemoryLayout<TrailVertex>.stride * awalls.count)
            env.arenaWallCount = awalls.count
        }
        if !wwalls.isEmpty {
            env.worldWalls = device.makeBuffer(bytes: wwalls, length: MemoryLayout<TrailVertex>.stride * wwalls.count)
            env.worldWallCount = wwalls.count
        }
        switch kind {
        case .arena(.collapse): env.fogColor = Vec3(0.05, 0.02, 0.04)
        case .arena(.rotor): env.fogColor = Vec3(0.045, 0.03, 0.025)
        case .arena(.stack): env.fogColor = Vec3(0.03, 0.025, 0.06)
        default: break
        }
        return env
    }
}
