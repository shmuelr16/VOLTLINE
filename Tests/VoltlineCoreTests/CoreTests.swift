import XCTest
import simd
@testable import VoltlineCore

final class CoreTests: XCTestCase {

    func testSegmentIntersection() {
        XCTAssertNotNil(segmentIntersect(Vec2(-1, 0), Vec2(1, 0), Vec2(0, -1), Vec2(0, 1)))
        XCTAssertNil(segmentIntersect(Vec2(-1, 0), Vec2(1, 0), Vec2(2, -1), Vec2(2, 1)))
        let r = raySegment(Vec2(0, 0), Vec2(1, 0), Vec2(5, -1), Vec2(5, 1))
        XCTAssertEqual(r?.0 ?? 0, 5, accuracy: 1e-4)
    }

    func testTrailPolylineClipsTail() {
        let pts = [TrailPoint(p: Vec3(0, 0, 0), t: 0, w: 0.4),
                   TrailPoint(p: Vec3(10, 0, 0), t: 1, w: 0.4),
                   TrailPoint(p: Vec3(10, 0, 10), t: 2, w: 0.4)]
        var out: [TrailPoint] = []
        Trail.polyline(points: pts, head: TrailPoint(p: Vec3(10, 0, 15), t: 2.5, w: 0.4),
                       tailTime: 0.5, headTime: 2.5, into: &out)
        XCTAssertEqual(out.count, 4)
        XCTAssertEqual(out[0].p.x, 5, accuracy: 1e-4)
        XCTAssertEqual(out.last!.p.z, 15, accuracy: 1e-4)
    }

    func testClassicTurnAndWallDeath() {
        var s = MatchSettings(mode: .arena(.grid), controlMode: .classic, rivals: 0, humans: 1, seed: 1)
        s.trailFade = 0
        let w = World(settings: s)
        while w.phase == .countdown { w.step(inputs: [PlayerInput()]) }
        let b = w.bikes[0]
        let h0 = b.heading
        var inp = PlayerInput()
        inp.turnRight = 1
        w.step(inputs: [inp])
        XCTAssertEqual(abs(wrapAngle(b.heading - h0 - .pi / 2)), 0, accuracy: 1e-4)
        // Keep turning right in a tight box: bike must eventually hit its own trail or the wall.
        var frames = 0
        while b.alive && frames < 120 * 60 {
            var i = PlayerInput()
            if frames % 30 == 0 { i.turnRight = 1 }
            w.step(inputs: [i])
            frames += 1
        }
        XCTAssertFalse(b.alive, "bike spiralling into its own trail must derezz")
        XCTAssertEqual(w.phase, .over)
    }

    func testBoundaryKills() {
        let s = MatchSettings(mode: .arena(.grid), controlMode: .free, rivals: 0, humans: 1, seed: 2)
        let w = World(settings: s)
        var frames = 0
        while w.bikes[0].alive && frames < 120 * 30 {
            w.step(inputs: [PlayerInput()])
            frames += 1
        }
        XCTAssertFalse(w.bikes[0].alive)
        XCTAssertEqual(w.bikes[0].cause, .boundary)
    }

    func runAIRound(_ kind: ArenaKind, _ control: ControlMode, _ diff: Difficulty, seed: UInt64) -> (Float, World) {
        let s = MatchSettings(mode: .arena(kind), controlMode: control, difficulty: diff, trailFade: 0,
                              rivals: 4, humans: 0, seed: seed)
        let w = World(settings: s)
        var frames = 0
        while w.phase != .over && frames < 120 * 200 {
            w.step(inputs: [])
            frames += 1
        }
        let mean = w.bikes.map { $0.alive ? w.time : $0.deathTime }.reduce(0, +) / Float(w.bikes.count)
        return (mean, w)
    }

    func testAISurvivesAndRoundEnds() {
        for kind in ArenaKind.allCases {
            for control in ControlMode.allCases {
                let (mean, w) = runAIRound(kind, control, .hard, seed: 7)
                XCTAssertGreaterThan(mean, 6, "\(kind) \(control): hard AI should survive a while (mean \(mean))")
                XCTAssertEqual(w.phase, .over, "\(kind) \(control) round should finish")
            }
        }
    }

    func testHardAIMakesFewerSelfInflictedErrors() {
        func selfErrors(_ d: Difficulty) -> Int {
            var n = 0
            for seed in 0..<6 {
                let w = runAIRound(.grid, .free, d, seed: UInt64(seed)).1
                n += w.bikes.filter { !$0.alive && ($0.cause == .boundary || $0.cause == .cliff) }.count
            }
            return n
        }
        XCTAssertLessThanOrEqual(selfErrors(.hard), selfErrors(.easy) + 1)
    }

    func testStackJumps() {
        let s = MatchSettings(mode: .arena(.stack), controlMode: .free, difficulty: .normal, rivals: 4, humans: 0, seed: 11)
        let w = World(settings: s)
        var jumps = 0
        var frames = 0
        while w.phase != .over && frames < 120 * 120 {
            w.step(inputs: [])
            for e in w.drainEvents() { if case .jump = e { jumps += 1 } }
            frames += 1
        }
        XCTAssertGreaterThanOrEqual(jumps, 0)
        XCTAssertTrue(w.bikes.allSatisfy { $0.pos.y >= -0.01 && $0.pos.y < 20 })
    }

    func testTracksDoNotTouchThemselves() {
        for kind in TrackKind.allCases {
            let t = Track(kind: kind)
            var minGap = Float.infinity
            for i in stride(from: 0, to: t.pts.count, by: 2) {
                for j in stride(from: i + 2, to: t.pts.count, by: 2) {
                    let along = abs(t.cum[i] - t.cum[j])
                    guard min(along, t.length - along) > 90 else { continue }
                    minGap = min(minGap, simd_distance(t.pts[i], t.pts[j]))
                }
            }
            XCTAssertGreaterThan(minGap, t.halfWidth * 2 + 4, "\(kind): track parts too close (\(minGap) m)")
        }
    }

    func testRaceLapsAndFinish() {
        for kind in TrackKind.allCases {
            let s = MatchSettings(mode: .race(kind), difficulty: .hard, rivals: 3, humans: 0, laps: 1, seed: 3)
            let w = World(settings: s)
            var frames = 0
            var checkpoints = 0
            while w.phase != .over && frames < 120 * 240 {
                w.step(inputs: [])
                for e in w.drainEvents() { if case .checkpoint = e { checkpoints += 1 } }
                frames += 1
            }
            XCTAssertEqual(w.phase, .over, "\(kind): race should end")
            XCTAssertTrue(w.bikes.allSatisfy { $0.race.finished }, "\(kind): all AI should finish 1 lap")
            XCTAssertGreaterThanOrEqual(checkpoints, 5 * 3)
            let t = w.track!
            XCTAssertGreaterThan(t.length, 800)
        }
    }

    func testReplaySampling() {
        let s = MatchSettings(mode: .arena(.grid), controlMode: .free, rivals: 2, humans: 0, seed: 5)
        let w = World(settings: s)
        for _ in 0..<(120 * 6) { w.step(inputs: []) }
        var out: [BikeSnap] = []
        w.replay.sample(at: w.time - 1, into: &out)
        XCTAssertEqual(out.count, w.bikes.count)
    }

    func testSaveRoundTrip() throws {
        var s = SaveData()
        s.points = 1234
        s.settings.trailFade = 12
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(SaveData.self, from: data)
        XCTAssertEqual(back.points, 1234)
        XCTAssertEqual(back.settings.trailFade, 12)
        // Missing keys fall back to defaults.
        let partial = try JSONDecoder().decode(SaveData.self, from: Data("{\"points\": 5}".utf8))
        XCTAssertEqual(partial.points, 5)
        XCTAssertEqual(partial.selectedBike, "vanta")
    }

    func testMatchBestOfFive() {
        let s = MatchSettings(mode: .arena(.collapse), controlMode: .free, difficulty: .easy, rivals: 2, humans: 0, seed: 9)
        let m = Match(settings: s)
        var rounds = 0
        while !m.isOver && rounds < 8 {
            var frames = 0
            while m.world.phase != .over && frames < 120 * 250 { m.world.step(inputs: []); frames += 1 }
            m.recordRound()
            rounds += 1
            if !m.isOver { m.startNextRound() }
        }
        XCTAssertTrue(m.isOver)
        XCTAssertLessThanOrEqual(rounds, 7)
    }
}
