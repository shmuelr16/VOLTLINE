import Foundation

public enum GraphicsPreset: String, Codable, CaseIterable {
    case low, medium, high, ultra
    public var title: String { rawValue.uppercased() }
    /// 3D render resolution relative to the window's backing (Retina) pixels.
    /// The SwiftUI interface stays at full resolution; only the 3D layer is scaled.
    public var renderScale: Float {
        switch self {
        case .low: return 0.4
        case .medium: return 0.5
        case .high: return 0.75
        case .ultra: return 1.0
        }
    }
    /// Floor reflection resolution relative to the 3D render resolution.
    public var reflectionScale: Float {
        switch self {
        case .low: return 0.4
        case .medium: return 0.5
        case .high: return 0.55
        case .ultra: return 0.65
        }
    }
    public var rainCount: Int {
        switch self {
        case .low: return 1200
        case .medium: return 2500
        case .high: return 4500
        case .ultra: return 7000
        }
    }
    public var bloomLevels: Int {
        switch self {
        case .low: return 4
        case .medium: return 5
        case .high: return 6
        case .ultra: return 6
        }
    }
    public var buildingDensity: Float {
        switch self {
        case .low: return 0.55
        case .medium: return 0.8
        case .high: return 1.0
        case .ultra: return 1.0
        }
    }
}

public enum CameraMode: Int, Codable, CaseIterable {
    case chase, tactical, cockpit
    public var title: String {
        switch self {
        case .chase: return "CHASE"
        case .tactical: return "TACTICAL"
        case .cockpit: return "COCKPIT"
        }
    }
    public var next: CameraMode { CameraMode(rawValue: (rawValue + 1) % 3) ?? .chase }
}

public enum BindAction: String, Codable, CaseIterable {
    case left, right, boost, brake, camera
    public var title: String {
        switch self {
        case .left: return "STEER / TURN LEFT"
        case .right: return "STEER / TURN RIGHT"
        case .boost: return "BOOST"
        case .brake: return "BRAKE"
        case .camera: return "CAMERA"
        }
    }
}

public struct KeyBindings: Codable, Equatable {
    public var keys: [String: UInt16]
    public init(keys: [String: UInt16]) { self.keys = keys }
    public func key(_ a: BindAction) -> UInt16 { keys[a.rawValue] ?? 0xFFFF }
    public mutating func set(_ a: BindAction, _ k: UInt16) { keys[a.rawValue] = k }

    // macOS virtual key codes
    public static let p1Default = KeyBindings(keys: ["left": 0, "right": 2, "boost": 13, "brake": 1, "camera": 8])
    public static let p2Default = KeyBindings(keys: ["left": 123, "right": 124, "boost": 126, "brake": 125, "camera": 44])
}

public struct GameSettings: Codable {
    public var graphics: GraphicsPreset = .medium
    public var fpsCap: Int = 60
    public var masterVolume: Float = 0.8
    public var musicVolume: Float = 0.7
    public var sfxVolume: Float = 0.9
    public var controlMode: ControlMode = .classic
    public var difficulty: Difficulty = .normal
    public var trailFade: Float = 0
    public var rivals: Int = 3
    public var laps: Int = 3
    public var camera: CameraMode = .chase
    public var motionBlur = true
    public var showFPS = false
    public var fullscreen = false
    public var p1Keys = KeyBindings.p1Default
    public var p2Keys = KeyBindings.p2Default
    public var lastArena: ArenaKind = .grid
    public var lastTrack: TrackKind = .vaultLoop
    public var versusRace = false
    /// Play the player's own files from the music folder (when it has any) instead of the built-in songs.
    public var customMusic = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GameSettings()
        graphics = (try? c.decodeIfPresent(GraphicsPreset.self, forKey: .graphics)) ?? d.graphics
        fpsCap = (try? c.decodeIfPresent(Int.self, forKey: .fpsCap)) ?? d.fpsCap
        masterVolume = (try? c.decodeIfPresent(Float.self, forKey: .masterVolume)) ?? d.masterVolume
        musicVolume = (try? c.decodeIfPresent(Float.self, forKey: .musicVolume)) ?? d.musicVolume
        sfxVolume = (try? c.decodeIfPresent(Float.self, forKey: .sfxVolume)) ?? d.sfxVolume
        controlMode = (try? c.decodeIfPresent(ControlMode.self, forKey: .controlMode)) ?? d.controlMode
        difficulty = (try? c.decodeIfPresent(Difficulty.self, forKey: .difficulty)) ?? d.difficulty
        trailFade = (try? c.decodeIfPresent(Float.self, forKey: .trailFade)) ?? d.trailFade
        rivals = (try? c.decodeIfPresent(Int.self, forKey: .rivals)) ?? d.rivals
        laps = (try? c.decodeIfPresent(Int.self, forKey: .laps)) ?? d.laps
        camera = (try? c.decodeIfPresent(CameraMode.self, forKey: .camera)) ?? d.camera
        motionBlur = (try? c.decodeIfPresent(Bool.self, forKey: .motionBlur)) ?? d.motionBlur
        showFPS = (try? c.decodeIfPresent(Bool.self, forKey: .showFPS)) ?? d.showFPS
        fullscreen = (try? c.decodeIfPresent(Bool.self, forKey: .fullscreen)) ?? d.fullscreen
        p1Keys = (try? c.decodeIfPresent(KeyBindings.self, forKey: .p1Keys)) ?? d.p1Keys
        p2Keys = (try? c.decodeIfPresent(KeyBindings.self, forKey: .p2Keys)) ?? d.p2Keys
        lastArena = (try? c.decodeIfPresent(ArenaKind.self, forKey: .lastArena)) ?? d.lastArena
        lastTrack = (try? c.decodeIfPresent(TrackKind.self, forKey: .lastTrack)) ?? d.lastTrack
        versusRace = (try? c.decodeIfPresent(Bool.self, forKey: .versusRace)) ?? d.versusRace
        customMusic = (try? c.decodeIfPresent(Bool.self, forKey: .customMusic)) ?? d.customMusic
    }
}

public struct SaveData: Codable {
    public var points: Int = 0
    public var lifetimePoints: Int = 0
    public var unlockedBikes: [String] = ["vanta"]
    public var unlockedColors: [Int] = []
    public var selectedBike: String = "vanta"
    public var selectedColor: Int = Palette.cyan
    public var p2Bike: String = "vanta"
    public var p2Color: Int = Palette.magenta
    public var settings = GameSettings()
    public var bestLaps: [String: Float] = [:]
    public var bestRaces: [String: Float] = [:]
    public var matchesPlayed = 0
    public var matchesWon = 0
    public var roundsWon = 0
    public var derezzes = 0
    public var racesWon = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SaveData()
        points = (try? c.decodeIfPresent(Int.self, forKey: .points)) ?? d.points
        lifetimePoints = (try? c.decodeIfPresent(Int.self, forKey: .lifetimePoints)) ?? d.lifetimePoints
        unlockedBikes = (try? c.decodeIfPresent([String].self, forKey: .unlockedBikes)) ?? d.unlockedBikes
        unlockedColors = (try? c.decodeIfPresent([Int].self, forKey: .unlockedColors)) ?? d.unlockedColors
        selectedBike = (try? c.decodeIfPresent(String.self, forKey: .selectedBike)) ?? d.selectedBike
        selectedColor = (try? c.decodeIfPresent(Int.self, forKey: .selectedColor)) ?? d.selectedColor
        p2Bike = (try? c.decodeIfPresent(String.self, forKey: .p2Bike)) ?? d.p2Bike
        p2Color = (try? c.decodeIfPresent(Int.self, forKey: .p2Color)) ?? d.p2Color
        settings = (try? c.decodeIfPresent(GameSettings.self, forKey: .settings)) ?? d.settings
        bestLaps = (try? c.decodeIfPresent([String: Float].self, forKey: .bestLaps)) ?? d.bestLaps
        bestRaces = (try? c.decodeIfPresent([String: Float].self, forKey: .bestRaces)) ?? d.bestRaces
        matchesPlayed = (try? c.decodeIfPresent(Int.self, forKey: .matchesPlayed)) ?? 0
        matchesWon = (try? c.decodeIfPresent(Int.self, forKey: .matchesWon)) ?? 0
        roundsWon = (try? c.decodeIfPresent(Int.self, forKey: .roundsWon)) ?? 0
        derezzes = (try? c.decodeIfPresent(Int.self, forKey: .derezzes)) ?? 0
        racesWon = (try? c.decodeIfPresent(Int.self, forKey: .racesWon)) ?? 0
        if !unlockedBikes.contains("vanta") { unlockedBikes.append("vanta") }
    }

    public func isColorUnlocked(_ i: Int) -> Bool {
        Palette.colors[i].cost == 0 || unlockedColors.contains(i)
    }
}

/// JSON persistence in ~/Library/Application Support/VOLTLINE.
public enum SaveStore {
    public static var directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("VOLTLINE", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var saveURL: URL { directory.appendingPathComponent("save.json") }

    public static func load() -> SaveData {
        guard let data = try? Data(contentsOf: saveURL),
              let s = try? JSONDecoder().decode(SaveData.self, from: data) else { return SaveData() }
        return s
    }

    public static func save(_ s: SaveData) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) { try? data.write(to: saveURL, options: .atomic) }
    }

    static func ghostURL(_ track: String) -> URL { directory.appendingPathComponent("ghost_\(track).json") }

    public static func loadGhost(track: String) -> GhostLap? {
        guard let data = try? Data(contentsOf: ghostURL(track)) else { return nil }
        return try? JSONDecoder().decode(GhostLap.self, from: data)
    }

    public static func saveGhost(_ g: GhostLap) {
        if let data = try? JSONEncoder().encode(g) { try? data.write(to: ghostURL(g.track), options: .atomic) }
    }
}
