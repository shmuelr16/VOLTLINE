import Foundation

/// Best-of-5 arena match (first to `roundsToWin`) or a single race.
public final class Match {
    public let settings: MatchSettings
    public private(set) var round = 0
    public private(set) var world: World
    public private(set) var wins: [Int]
    public private(set) var roundWinners: [Int?] = []
    public private(set) var totals: [BikeStats]
    public let maxRounds = 7

    public init(settings: MatchSettings) {
        self.settings = settings
        world = World(settings: settings, roundIndex: 0)
        wins = [Int](repeating: 0, count: world.bikes.count)
        totals = [BikeStats](repeating: BikeStats(), count: world.bikes.count)
    }

    public var bikeCount: Int { wins.count }

    /// Records the finished round. Call once when world.phase becomes .over.
    public func recordRound() {
        let w = world.winner
        roundWinners.append(w)
        if let w = w, w < wins.count { wins[w] += 1 }
        for b in world.bikes where b.id < totals.count {
            totals[b.id].add(b.stats)
        }
    }

    public var isOver: Bool {
        if settings.mode.isRace { return !roundWinners.isEmpty }
        if wins.contains(where: { $0 >= settings.roundsToWin }) { return true }
        return roundWinners.count >= maxRounds
    }

    public var champion: Int? {
        if settings.mode.isRace { return world.winner }
        guard let m = wins.max(), m > 0 else { return nil }
        let leaders = wins.indices.filter { wins[$0] == m }
        return leaders.count == 1 ? leaders[0] : nil
    }

    public func startNextRound() {
        round += 1
        world = World(settings: settings, roundIndex: round)
    }

    /// Restarts the whole match with the same settings.
    public func restart() -> Match { Match(settings: settings) }
}
