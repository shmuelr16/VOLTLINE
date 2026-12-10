import Foundation
import simd

public struct BikeSnap {
    public var pos: Vec3 = .zero
    public var heading: Float = 0
    public var lean: Float = 0
    public var riderLean: Float = 0
    public var surge: Float = 0
    public var pitch: Float = 0
    public var speed: Float = 0
    public var wheelSpin: Float = 0
    public var alive = false
    public var boosting = false
    public init() {}
}

/// Ring buffer of bike states for the post-round replay camera.
public final class ReplayRecorder {
    public let bikeCount: Int
    public let capacity: Int
    private var times: [Float]
    private var snaps: [BikeSnap]
    private var start = 0
    public private(set) var count = 0

    public init(bikeCount: Int, seconds: Float = 14, rate: Float = 60) {
        self.bikeCount = bikeCount
        capacity = Int(seconds * rate)
        times = [Float](repeating: 0, count: capacity)
        snaps = [BikeSnap](repeating: BikeSnap(), count: capacity * max(1, bikeCount))
    }

    public var earliest: Float { count == 0 ? 0 : times[start] }
    public var latest: Float { count == 0 ? 0 : times[(start + count - 1) % capacity] }

    public func record(time: Float, bikes: [Bike]) {
        let slot: Int
        if count < capacity {
            slot = (start + count) % capacity
            count += 1
        } else {
            slot = start
            start = (start + 1) % capacity
        }
        times[slot] = time
        for (i, b) in bikes.enumerated() where i < bikeCount {
            var s = BikeSnap()
            s.pos = b.pos
            s.heading = b.visualHeading
            s.lean = b.lean
            s.riderLean = b.riderLean
            s.surge = b.surge
            s.pitch = b.pitch
            s.speed = b.speed
            s.wheelSpin = b.wheelSpin
            s.alive = b.alive
            s.boosting = b.boosting
            snaps[slot * bikeCount + i] = s
        }
    }

    /// Interpolated bike states at time t.
    public func sample(at t: Float, into out: inout [BikeSnap]) {
        out.removeAll(keepingCapacity: true)
        guard count > 0 else { return }
        var lo = 0, hi = count - 1
        let tt = clampf(t, earliest, latest)
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if times[(start + mid) % capacity] <= tt { lo = mid } else { hi = mid - 1 }
        }
        let i0 = (start + lo) % capacity
        let i1 = (start + min(lo + 1, count - 1)) % capacity
        let t0 = times[i0], t1 = times[i1]
        let f = t1 > t0 ? (tt - t0) / (t1 - t0) : 0
        for b in 0..<bikeCount {
            let a = snaps[i0 * bikeCount + b]
            let c = snaps[i1 * bikeCount + b]
            var s = a
            if a.alive && c.alive {
                s.pos = a.pos + (c.pos - a.pos) * f
                s.heading = a.heading + wrapAngle(c.heading - a.heading) * f
                s.lean = a.lean + (c.lean - a.lean) * f
                s.riderLean = a.riderLean + (c.riderLean - a.riderLean) * f
                s.surge = a.surge + (c.surge - a.surge) * f
                s.pitch = a.pitch + (c.pitch - a.pitch) * f
                s.speed = a.speed + (c.speed - a.speed) * f
                s.wheelSpin = a.wheelSpin + (c.wheelSpin - a.wheelSpin) * f
            }
            out.append(s)
        }
    }
}

// MARK: Ghost (race best lap)

public struct GhostSample: Codable {
    public var t: Float
    public var x: Float
    public var y: Float
    public var z: Float
    public var h: Float
    public var lean: Float
}

public struct GhostLap: Codable {
    public var track: String
    public var lapTime: Float
    public var bikeId: String
    public var color: Int
    public var samples: [GhostSample]

    public init(track: String, lapTime: Float, bikeId: String, color: Int, samples: [GhostSample]) {
        self.track = track
        self.lapTime = lapTime
        self.bikeId = bikeId
        self.color = color
        self.samples = samples
    }

    /// Interpolated ghost pose at lap time t.
    public func pose(at t: Float) -> GhostSample? {
        guard let first = samples.first, let last = samples.last, t >= first.t, t <= last.t else { return nil }
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if samples[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let a = samples[lo], b = samples[min(lo + 1, samples.count - 1)]
        let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
        return GhostSample(t: t, x: lerpf(a.x, b.x, f), y: lerpf(a.y, b.y, f), z: lerpf(a.z, b.z, f),
                           h: a.h + wrapAngle(b.h - a.h) * f, lean: lerpf(a.lean, b.lean, f))
    }
}

public final class GhostRecorder {
    public let trackId: String
    public let bikeId: String
    public let color: Int
    /// Best lap known (loaded from disk or set this session). Played back as the ghost.
    public var best: GhostLap?
    public private(set) var newRecord = false
    private var current: [GhostSample] = []
    private var accum: Float = 0

    public init(trackId: String, bikeId: String, color: Int, best: GhostLap?) {
        self.trackId = trackId
        self.bikeId = bikeId
        self.color = color
        self.best = best
    }

    func record(bike: Bike, lapTime: Float, dt: Float) {
        accum += dt
        if accum >= 0.05 || current.isEmpty {
            accum = 0
            current.append(GhostSample(t: lapTime, x: bike.pos.x, y: bike.pos.y, z: bike.pos.z,
                                       h: bike.visualHeading, lean: bike.lean))
        }
    }

    func lapCompleted(bike: Bike, lapTime: Float) {
        current.append(GhostSample(t: lapTime, x: bike.pos.x, y: bike.pos.y, z: bike.pos.z,
                                   h: bike.visualHeading, lean: bike.lean))
        if lapTime < (best?.lapTime ?? .infinity) {
            best = GhostLap(track: trackId, lapTime: lapTime, bikeId: bikeId, color: color, samples: current)
            newRecord = true
        }
        current.removeAll(keepingCapacity: true)
        accum = 0
    }
}
