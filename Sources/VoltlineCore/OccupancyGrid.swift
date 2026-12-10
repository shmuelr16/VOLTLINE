import Foundation
import simd

/// Coarse 2D occupancy raster of the arena used by the AI to estimate how much
/// open space lies behind a decision (flood fill).
public final class OccupancyGrid {
    public let cell: Float = 2.5
    public let n: Int
    public let origin: Vec2
    private var staticMask: [UInt8]
    private var cells: [UInt8]
    private var visited: [UInt32]
    private var mark: UInt32 = 0
    private var queue: [Int32]
    public var stamp: Float = -1000

    public init(arena: Arena) {
        let extent = arena.half + 6
        n = Int(ceilf(2 * extent / cell))
        origin = Vec2(-extent, -extent)
        staticMask = [UInt8](repeating: 0, count: n * n)
        cells = staticMask
        visited = [UInt32](repeating: 0, count: n * n)
        queue = [Int32](repeating: 0, count: n * n)
        for j in 0..<n {
            for i in 0..<n {
                let p = center(i, j)
                var blocked = arena.isOutside(p, time: 0, margin: 1.0)
                if !blocked && arena.hasTerrain {
                    let h = arena.ground(p.x, p.y)
                    for o in [Vec2(cell, 0), Vec2(-cell, 0), Vec2(0, cell), Vec2(0, -cell)] {
                        let q = p + o
                        if abs(arena.ground(q.x, q.y) - h) > 1.0 { blocked = true; break }
                    }
                }
                staticMask[j * n + i] = blocked ? 1 : 0
            }
        }
        cells = staticMask
    }

    @inline(__always) func center(_ i: Int, _ j: Int) -> Vec2 {
        origin + Vec2(Float(i) + 0.5, Float(j) + 0.5) * cell
    }

    @inline(__always) func index(of p: Vec2) -> Int? {
        let q = (p - origin) / cell
        let i = Int(floorf(q.x)), j = Int(floorf(q.y))
        if i < 0 || j < 0 || i >= n || j >= n { return nil }
        return j * n + i
    }

    public func rebuild(walls: [WallSeg], arena: Arena, time: Float) {
        cells = staticMask
        if arena.kind == .collapse {
            let h = arena.currentHalf(time) - 1
            for j in 0..<n {
                for i in 0..<n {
                    let p = center(i, j)
                    if abs(p.x) > h || abs(p.y) > h { cells[j * n + i] = 1 }
                }
            }
        }
        let step = cell * 0.5
        for w in walls {
            let len = simd_distance(w.a, w.b)
            let steps = max(1, Int(len / step))
            for s in 0...steps {
                let p = w.a + (w.b - w.a) * (Float(s) / Float(steps))
                if let k = index(of: p) { cells[k] = 1 }
            }
        }
        stamp = time
    }

    public func isBlocked(_ p: Vec2) -> Bool {
        guard let k = index(of: p) else { return true }
        return cells[k] != 0
    }

    /// Number of reachable free cells from p, capped at `limit`.
    public func flood(from p: Vec2, limit: Int) -> Int {
        guard let start = index(of: p), cells[start] == 0 else { return 0 }
        mark &+= 1
        if mark == 0 { visited = [UInt32](repeating: 0, count: n * n); mark = 1 }
        var head = 0, tail = 0
        queue[tail] = Int32(start); tail += 1
        visited[start] = mark
        var count = 0
        while head < tail && count < limit {
            let k = Int(queue[head]); head += 1
            count += 1
            let i = k % n, j = k / n
            if i > 0 { visit(k - 1, &tail) }
            if i < n - 1 { visit(k + 1, &tail) }
            if j > 0 { visit(k - n, &tail) }
            if j < n - 1 { visit(k + n, &tail) }
        }
        return count
    }

    @inline(__always) private func visit(_ k: Int, _ tail: inout Int) {
        if cells[k] == 0 && visited[k] != mark {
            visited[k] = mark
            queue[tail] = Int32(k)
            tail += 1
        }
    }
}
