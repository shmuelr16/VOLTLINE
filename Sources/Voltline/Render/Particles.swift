import simd
import VoltlineCore

/// CPU particle effects in world space: derezz shards, sparks, flashes.
final class Effects {
    struct Spark {
        var pos: Vec3
        var vel: Vec3
        var life: Float
        var maxLife: Float
        var size: Float
        var color: Vec3
        var intensity: Float
        var streak: Bool
        var gravity: Float
        var drag: Float
    }

    struct Shard {
        var pos: Vec3
        var vel: Vec3
        var axis: Vec3
        var angle: Float
        var spin: Float
        var life: Float
        var maxLife: Float
        var scale: Vec3
        var color: Vec3
    }

    struct Ring {
        var pos: Vec3
        var life: Float
        var maxLife: Float
        var color: Vec3
        var radius: Float
    }

    private(set) var sparks: [Spark] = []
    private(set) var shards: [Shard] = []
    private(set) var rings: [Ring] = []
    var flash: Float = 0
    private var rng = RNG(seed: 99)

    func clear() {
        sparks.removeAll()
        shards.removeAll()
        rings.removeAll()
        flash = 0
    }

    func derezz(at p: Vec3, color: Vec3, velocity: Vec3, big: Bool = true) {
        let n = big ? 90 : 40
        for _ in 0..<n {
            let dir = simd_normalize(Vec3(rng.range(-1, 1), rng.range(0.1, 1.2), rng.range(-1, 1)))
            let sp = rng.range(4, 22)
            shards.append(Shard(pos: p + Vec3(rng.range(-0.8, 0.8), rng.range(0.3, 1.3), rng.range(-1.5, 1.5)),
                                vel: dir * sp + velocity * 0.35,
                                axis: simd_normalize(Vec3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) + 1e-3),
                                angle: rng.range(0, 6), spin: rng.range(-12, 12),
                                life: 0, maxLife: rng.range(1.6, 3.2),
                                scale: Vec3(rng.range(0.12, 0.42), rng.range(0.05, 0.25), rng.range(0.12, 0.42)),
                                color: rng.chance(0.15) ? Vec3(1, 1, 1) : color))
        }
        for _ in 0..<(big ? 160 : 60) {
            let dir = simd_normalize(Vec3(rng.range(-1, 1), rng.range(-0.2, 1.4), rng.range(-1, 1)))
            sparks.append(Spark(pos: p + Vec3(0, 0.8, 0), vel: dir * rng.range(8, 40) + velocity * 0.2,
                                life: 0, maxLife: rng.range(0.4, 1.3), size: rng.range(0.05, 0.12),
                                color: rng.chance(0.3) ? Vec3(1, 1, 1) : color, intensity: rng.range(4, 9),
                                streak: true, gravity: 18, drag: 1.5))
        }
        sparks.append(Spark(pos: p + Vec3(0, 1, 0), vel: .zero, life: 0, maxLife: 0.45, size: 9,
                            color: color, intensity: 6, streak: false, gravity: 0, drag: 0))
        rings.append(Ring(pos: p, life: 0, maxLife: 0.9, color: color, radius: 0))
        flash = max(flash, big ? 0.35 : 0.15)
    }

    func sparksBurst(at p: Vec3, color: Vec3, count: Int, speed: Float = 12) {
        for _ in 0..<count {
            let dir = simd_normalize(Vec3(rng.range(-1, 1), rng.range(0.2, 1.2), rng.range(-1, 1)))
            sparks.append(Spark(pos: p, vel: dir * rng.range(speed * 0.3, speed), life: 0, maxLife: rng.range(0.2, 0.6),
                                size: rng.range(0.04, 0.08), color: color, intensity: rng.range(3, 7),
                                streak: true, gravity: 20, drag: 2))
        }
    }

    func pickup(at p: Vec3, color: Vec3) {
        for i in 0..<40 {
            let a = Float(i) / 40 * 2 * .pi
            sparks.append(Spark(pos: p, vel: Vec3(cosf(a), rng.range(0.2, 1.5), sinf(a)) * 10, life: 0, maxLife: 0.6,
                                size: 0.08, color: color, intensity: 6, streak: true, gravity: 4, drag: 3))
        }
        sparks.append(Spark(pos: p, vel: .zero, life: 0, maxLife: 0.3, size: 5, color: color, intensity: 4,
                            streak: false, gravity: 0, drag: 0))
    }

    func update(dt: Float) {
        flash = max(0, flash - dt * 1.6)
        var i = 0
        while i < sparks.count {
            sparks[i].life += dt
            if sparks[i].life >= sparks[i].maxLife {
                sparks.swapAt(i, sparks.count - 1)
                sparks.removeLast()
                continue
            }
            sparks[i].vel.y -= sparks[i].gravity * dt
            sparks[i].vel *= max(0, 1 - sparks[i].drag * dt)
            sparks[i].pos += sparks[i].vel * dt
            if sparks[i].pos.y < 0.02 && sparks[i].vel.y < 0 {
                sparks[i].pos.y = 0.02
                sparks[i].vel.y *= -0.35
            }
            i += 1
        }
        i = 0
        while i < shards.count {
            shards[i].life += dt
            if shards[i].life >= shards[i].maxLife {
                shards.swapAt(i, shards.count - 1)
                shards.removeLast()
                continue
            }
            shards[i].vel.y -= 14 * dt
            shards[i].vel *= max(0, 1 - 0.8 * dt)
            shards[i].pos += shards[i].vel * dt
            shards[i].angle += shards[i].spin * dt
            if shards[i].pos.y < 0.05 {
                shards[i].pos.y = 0.05
                shards[i].vel.y = abs(shards[i].vel.y) * 0.3
                shards[i].vel.x *= 0.7
                shards[i].vel.z *= 0.7
                shards[i].spin *= 0.6
            }
            i += 1
        }
        i = 0
        while i < rings.count {
            rings[i].life += dt
            rings[i].radius += dt * 30
            if rings[i].life >= rings[i].maxLife {
                rings.swapAt(i, rings.count - 1)
                rings.removeLast()
                continue
            }
            i += 1
        }
    }

    func emit(into frame: RenderFrame) {
        for s in sparks {
            let f = 1 - s.life / s.maxLife
            let a = s.streak ? s.vel * 0.04 : Vec3(0, 0, 0)
            frame.particles.append(ParticleGPU(posSize: V4(s.pos.x, s.pos.y, s.pos.z, s.size * (s.streak ? 1 : (0.6 + f))),
                                               color: V4(s.color.x, s.color.y, s.color.z, s.intensity * f),
                                               params: V4(s.streak ? 1 : 0, a.x, a.y, a.z)))
        }
        for s in shards {
            let f = 1 - s.life / s.maxLife
            let m = Mat4.translation(s.pos) * Mat4.rotation(axis: s.axis, angle: s.angle) * Mat4.scale(s.scale)
            frame.add(.shard, InstanceData(model: m, tint: V4(s.color.x, s.color.y, s.color.z, 5 * f * f + 0.2), params: .zero))
        }
        for r in rings {
            let f = 1 - r.life / r.maxLife
            let m = Mat4.translation(r.pos + Vec3(0, 0.1, 0)) * Mat4.rotationX(.pi / 2) * Mat4.scale(Vec3(r.radius, r.radius, 2))
            frame.add(.ring, InstanceData(model: m, tint: V4(r.color.x, r.color.y, r.color.z, 6 * f), params: .zero))
        }
        frame.flash = max(frame.flash, flash)
    }
}
