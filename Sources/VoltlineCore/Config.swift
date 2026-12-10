import Foundation

public enum ControlMode: String, Codable, CaseIterable {
    case classic, free
    public var title: String { self == .classic ? "CLASSIC 90°" : "FREE STEER" }
}

public enum Difficulty: String, Codable, CaseIterable {
    case easy, normal, hard
    public var title: String {
        switch self {
        case .easy: return "ROOKIE"
        case .normal: return "RUNNER"
        case .hard: return "APEX"
        }
    }
    public var pointsMultiplier: Float {
        switch self {
        case .easy: return 0.75
        case .normal: return 1.0
        case .hard: return 1.5
        }
    }
}

public enum ArenaKind: String, Codable, CaseIterable {
    case grid, stack, rotor, collapse
    public var title: String {
        switch self {
        case .grid: return "GRID CORE"
        case .stack: return "STACK TERMINAL"
        case .rotor: return "ROTOR"
        case .collapse: return "COLLAPSE"
        }
    }
    public var subtitle: String {
        switch self {
        case .grid: return "Flat open grid. Pure reflexes."
        case .stack: return "Raised deck, ramps and jump kickers."
        case .rotor: return "The floor spins. Sweeper beams patrol."
        case .collapse: return "Firewalls close in every second."
        }
    }
}

public enum TrackKind: String, Codable, CaseIterable {
    case vaultLoop, cacheRun, neonOval, skylineSprint, serpent
    public var title: String {
        switch self {
        case .vaultLoop: return "VAULT LOOP"
        case .cacheRun: return "CACHE RUN"
        case .neonOval: return "NEON OVAL"
        case .skylineSprint: return "SKYLINE SPRINT"
        case .serpent: return "SERPENT"
        }
    }
    public var subtitle: String {
        switch self {
        case .vaultLoop: return "Fast sweepers around the core district."
        case .cacheRun: return "Tight switchbacks through the cache blocks."
        case .neonOval: return "Flat-out superspeedway. Draft, then slingshot past."
        case .skylineSprint: return "Long straights, hairpins at both ends, a chicane."
        case .serpent: return "Flowing esses along the data river."
        }
    }
}

public enum GameMode: Equatable {
    case arena(ArenaKind)
    case race(TrackKind)
    case showcase

    public var isRace: Bool { if case .race = self { return true }; return false }
    public var isArena: Bool { if case .arena = self { return true }; return false }
}

/// Gameplay stats of a bike model. Visual design lives in the renderer (keyed by `id`).
/// Vehicle body type. All vehicles share the same simulation; the kind changes looks and camera.
public enum VehicleKind: String, Codable {
    case bike, car
    public var title: String { self == .bike ? "LIGHT BIKE" : "LIGHT CAR" }
}

public struct BikeSpec: Equatable {
    public let id: String
    public let name: String
    public let tagline: String
    public var kind: VehicleKind = .bike
    public let cost: Int
    public let topSpeed: Float      // m/s
    public let accel: Float         // m/s^2
    public let turnRate: Float      // rad/s at full steer (free mode)
    public let boostDrain: Float    // energy per second while boosting
    public let boostMultiplier: Float

    // Normalized 0...1 for UI bars.
    public var speedRating: Float { saturate((topSpeed - 28) / 8) }
    public var handlingRating: Float { saturate((turnRate - 2.0) / 1.2) }
    public var boostRating: Float { saturate((0.42 - boostDrain) / 0.2 * 0.6 + (boostMultiplier - 1.45) / 0.2 * 0.4) }
}

public enum BikeCatalog {
    public static let all: [BikeSpec] = [
        BikeSpec(id: "vanta", name: "VANTA", tagline: "Factory runner. Balanced, honest, deadly.",
                 cost: 0, topSpeed: 30, accel: 18, turnRate: 2.5, boostDrain: 0.32, boostMultiplier: 1.55),
        BikeSpec(id: "lancer", name: "ARC LANCER", tagline: "Long wheelbase spear. Built for straights.",
                 cost: 1500, topSpeed: 33, accel: 17, turnRate: 2.2, boostDrain: 0.34, boostMultiplier: 1.55),
        BikeSpec(id: "helix", name: "HELIX", tagline: "Twin-cell reactor. Boost for days.",
                 cost: 3000, topSpeed: 30.5, accel: 19, turnRate: 2.6, boostDrain: 0.24, boostMultiplier: 1.6),
        BikeSpec(id: "nova", name: "NOVA RAY", tagline: "Short, twitchy, turns on a pixel.",
                 cost: 5000, topSpeed: 31, accel: 22, turnRate: 3.1, boostDrain: 0.3, boostMultiplier: 1.55),
        BikeSpec(id: "wraith", name: "WRAITH-X", tagline: "Prototype hull. Top of every chart.",
                 cost: 8000, topSpeed: 34, accel: 21, turnRate: 2.9, boostDrain: 0.25, boostMultiplier: 1.65),
        BikeSpec(id: "phantom", name: "PHANTOM GT", tagline: "Glass-roof coupe. Two seats, one purpose.", kind: .car,
                 cost: 4000, topSpeed: 32, accel: 18, turnRate: 2.45, boostDrain: 0.28, boostMultiplier: 1.58),
        BikeSpec(id: "monolith", name: "MONOLITH", tagline: "Armored grand tourer. Heavy, fast, unbothered.", kind: .car,
                 cost: 10000, topSpeed: 35, accel: 17, turnRate: 2.3, boostDrain: 0.24, boostMultiplier: 1.62)
    ]
    public static func spec(_ id: String) -> BikeSpec { all.first { $0.id == id } ?? all[0] }
    public static func index(of id: String) -> Int { all.firstIndex { $0.id == id } ?? 0 }
}

public struct RacerColor {
    public let name: String
    public let rgb: Vec3
    public let cost: Int
}

public enum Palette {
    public static let colors: [RacerColor] = [
        RacerColor(name: "ELECTRIC CYAN", rgb: Vec3(0.05, 0.85, 1.0), cost: 0),
        RacerColor(name: "MAGENTA", rgb: Vec3(1.0, 0.12, 0.82), cost: 0),
        RacerColor(name: "LIME", rgb: Vec3(0.5, 1.0, 0.12), cost: 0),
        RacerColor(name: "AMBER", rgb: Vec3(1.0, 0.55, 0.06), cost: 0),
        RacerColor(name: "WHITE", rgb: Vec3(0.92, 0.95, 1.0), cost: 0),
        RacerColor(name: "VIOLET", rgb: Vec3(0.58, 0.25, 1.0), cost: 0),
        RacerColor(name: "CRIMSON", rgb: Vec3(1.0, 0.1, 0.16), cost: 0),
        RacerColor(name: "GOLD", rgb: Vec3(1.0, 0.82, 0.3), cost: 600),
        RacerColor(name: "PRISM", rgb: Vec3(1.0, 1.0, 1.0), cost: 2500)
    ]
    public static let cyan = 0, magenta = 1, lime = 2, amber = 3, white = 4
    public static let prism = 8
    /// Default rival order requested by design: magenta, lime, amber, white.
    public static let rivalOrder = [magenta, lime, amber, white, 5, 6, cyan, 7]

    /// Resolves a color index (prism cycles hue over time).
    public static func rgb(_ index: Int, time: Float = 0) -> Vec3 {
        if index == prism {
            let h = fmodf(time * 0.15, 1)
            return hsv(h, 0.85, 1)
        }
        return colors[max(0, min(colors.count - 1, index))].rgb
    }

    public static func hsv(_ h: Float, _ s: Float, _ v: Float) -> Vec3 {
        let i = floorf(h * 6)
        let f = h * 6 - i
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch Int(i) % 6 {
        case 0: return Vec3(v, t, p)
        case 1: return Vec3(q, v, p)
        case 2: return Vec3(p, v, t)
        case 3: return Vec3(p, q, v)
        case 4: return Vec3(t, p, v)
        default: return Vec3(v, p, q)
        }
    }
}

/// Everything needed to set up a match.
public struct MatchSettings {
    public var mode: GameMode
    public var controlMode: ControlMode
    public var difficulty: Difficulty
    /// Seconds a trail stays alive. 0 = never fades.
    public var trailFade: Float
    public var rivals: Int
    public var humans: Int
    public var humanBikes: [String]
    public var humanColors: [Int]
    public var laps: Int
    public var roundsToWin: Int
    public var seed: UInt64

    public init(mode: GameMode, controlMode: ControlMode = .classic, difficulty: Difficulty = .normal,
                trailFade: Float = 0, rivals: Int = 3, humans: Int = 1,
                humanBikes: [String] = ["vanta", "vanta"], humanColors: [Int] = [Palette.cyan, Palette.magenta],
                laps: Int = 3, roundsToWin: Int = 3, seed: UInt64 = UInt64(Date().timeIntervalSince1970)) {
        self.mode = mode
        self.controlMode = controlMode
        self.difficulty = difficulty
        self.trailFade = trailFade
        self.rivals = rivals
        self.humans = humans
        self.humanBikes = humanBikes
        self.humanColors = humanColors
        self.laps = laps
        self.roundsToWin = roundsToWin
        self.seed = seed
    }
}

/// Per-frame control state for one bike.
public struct PlayerInput {
    public var steer: Float = 0          // -1 left ... +1 right (free mode)
    public var turnLeft: Int = 0         // classic mode: queued 90° taps
    public var turnRight: Int = 0
    public var boost = false
    public var brake = false
    public init() {}
}
