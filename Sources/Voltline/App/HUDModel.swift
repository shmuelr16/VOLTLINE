import SwiftUI
import VoltlineCore

struct PlayerHUD: Identifiable {
    var id: Int
    var name: String
    var color: Color
    var speed: Int = 0
    var energy: Float = 1
    var boosting = false
    var alive = true
    var camera = "CHASE"
    var lap = 0
    var laps = 3
    var lapTime: Float = 0
    var bestLap: Float = .infinity
    var lastLap: Float = 0
    var place = 1
    var total = 1
    var danger: Float = 0
    var status: String? = nil
    var cockpit = false
    var finished = false
}

struct ScoreEntry: Identifiable {
    var id: Int
    var name: String
    var color: Color
    var wins: Int
    var alive: Bool
    var isHuman: Bool
}

struct HUDMessage: Identifiable {
    let id = UUID()
    var text: String
    var color: Color
    var ttl: Float
}

struct MinimapData {
    var half: Float = 110
    var circle = false
    var trails: [(Color, [CGPoint])] = []
    var bikes: [(Color, CGPoint, Bool)] = []
    var track: [CGPoint] = []
}

final class HUDModel: ObservableObject {
    @Published var players: [PlayerHUD] = []
    @Published var countdown: String? = nil
    @Published var banner: String? = nil
    @Published var bannerSub: String? = nil
    @Published var bannerColor: Color = .cyan
    @Published var messages: [HUDMessage] = []
    @Published var scores: [ScoreEntry] = []
    @Published var roundText = ""
    @Published var isRace = false
    @Published var replay = false
    @Published var spectating = false
    @Published var fps: Int? = nil
    @Published var minimap = MinimapData()
    @Published var splitScreen = false
}

extension Color {
    init(_ v: Vec3) { self.init(red: Double(min(1, v.x)), green: Double(min(1, v.y)), blue: Double(min(1, v.z))) }
}

func formatTime(_ t: Float) -> String {
    guard t.isFinite, t >= 0 else { return "--:--.--" }
    let m = Int(t / 60)
    let s = t - Float(m * 60)
    return String(format: "%d:%05.2f", m, s)
}
