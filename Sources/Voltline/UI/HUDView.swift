import SwiftUI
import VoltlineCore

struct HUDView: View {
    @ObservedObject var hud: HUDModel

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Per-player panels
                HStack(spacing: 0) {
                    ForEach(hud.players) { p in
                        PlayerPanel(p: p, isRace: hud.isRace, split: hud.splitScreen)
                            .frame(width: geo.size.width / CGFloat(max(1, hud.players.count)))
                    }
                }
                if hud.splitScreen {
                    Rectangle().fill(Color.black).frame(width: 4)
                        .overlay(Rectangle().fill(Theme.cyan.opacity(0.5)).frame(width: 1))
                }
                // Top center: round + scores
                VStack(spacing: 6) {
                    Text(hud.roundText).font(Theme.font(12, .bold)).tracking(3).foregroundColor(Theme.text)
                        .shadow(color: .black, radius: 4)
                    if !hud.isRace {
                        ScoreStrip(scores: hud.scores)
                    }
                    if hud.spectating {
                        Text("HOLD ON — SIMULATION FAST-FORWARDING  •  RETURN / Ⓧ TO SKIP")
                            .font(Theme.font(10, .semibold)).tracking(2).foregroundColor(Theme.amber)
                            .padding(.top, 4)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 18)

                // Kill feed
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach(hud.messages) { m in
                        Text(m.text).font(Theme.font(12, .bold)).tracking(2).foregroundColor(.white)
                            .shadow(color: m.color, radius: 6)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.black.opacity(0.45))
                            .opacity(Double(min(1, m.ttl * 2)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hud.splitScreen ? .top : .topTrailing)
                .padding(.top, hud.splitScreen ? 70 : 20)
                .padding(.trailing, 24)

                // Minimap
                Minimap(data: hud.minimap, isRace: hud.isRace)
                    .frame(width: 170, height: 170)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: hud.splitScreen ? .bottom : .bottomTrailing)
                    .padding(hud.splitScreen ? 12 : 22)

                if let c = hud.countdown {
                    GlowText(text: c, size: c == "GO" ? 110 : 130, weight: .heavy, color: c == "GO" ? Theme.amber : Theme.cyan,
                             tracking: 8)
                        .transition(.scale)
                        .id(c)
                }
                if let b = hud.banner {
                    VStack(spacing: 10) {
                        GlowText(text: b, size: 44, weight: .heavy, color: hud.bannerColor, tracking: 6)
                        if let s = hud.bannerSub {
                            Text(s).font(Theme.font(14, .semibold)).tracking(3).foregroundColor(Theme.text)
                        }
                    }
                    .padding(.vertical, 26).padding(.horizontal, 60)
                    .background(Color.black.opacity(0.55))
                    .overlay(Rectangle().stroke(hud.bannerColor.opacity(0.6), lineWidth: 1))
                }
                if hud.replay {
                    VStack {
                        HStack(spacing: 10) {
                            Circle().fill(Theme.danger).frame(width: 10, height: 10).shadow(color: Theme.danger, radius: 4)
                            Text("REPLAY").font(Theme.font(18, .heavy)).tracking(6).foregroundColor(.white)
                        }
                        Spacer()
                        Text("RETURN / Ⓧ  SKIP").font(Theme.font(11, .semibold)).tracking(3).foregroundColor(Theme.subtle)
                    }
                    .padding(.vertical, 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(LetterBox())
                }
                if let f = hud.fps {
                    Text("\(f) FPS").font(Theme.mono(11)).foregroundColor(.green)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(8)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct LetterBox: View {
    var body: some View {
        VStack {
            Rectangle().fill(Color.black).frame(height: 28)
            Spacer()
            Rectangle().fill(Color.black).frame(height: 28)
        }
        .ignoresSafeArea()
    }
}

struct ScoreStrip: View {
    let scores: [ScoreEntry]
    var body: some View {
        HStack(spacing: 14) {
            ForEach(scores) { s in
                HStack(spacing: 6) {
                    Circle().fill(s.alive ? s.color : Color.gray.opacity(0.4)).frame(width: 8, height: 8)
                        .shadow(color: s.alive ? s.color : .clear, radius: 4)
                    Text(s.name).font(Theme.font(10, s.isHuman ? .heavy : .semibold)).tracking(1.5)
                        .foregroundColor(s.alive ? .white : .gray)
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { i in
                            Rectangle().fill(i < s.wins ? s.color : Color.white.opacity(0.15)).frame(width: 7, height: 7)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color.black.opacity(0.45))
    }
}

struct PlayerPanel: View {
    let p: PlayerHUD
    let isRace: Bool
    let split: Bool

    var body: some View {
        ZStack {
            if p.danger > 0.05 {
                RadialGradient(colors: [.clear, Theme.danger.opacity(Double(p.danger) * 0.45)], center: .center,
                               startRadius: 200, endRadius: 700)
            }
            if p.cockpit {
                CockpitFrame(color: p.color)
            }
            // Speed + energy (bottom left)
            VStack(alignment: .leading, spacing: 6) {
                if split {
                    Text(p.name).font(Theme.font(12, .heavy)).tracking(3).foregroundColor(p.color).shadow(color: p.color, radius: 4)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(p.speed)").font(.system(size: split ? 40 : 54, weight: .heavy, design: .default).width(.condensed))
                        .foregroundColor(.white).shadow(color: p.color, radius: 8)
                        .monospacedDigit()
                    Text("KM/H").font(Theme.font(11, .bold)).tracking(2).foregroundColor(Theme.subtle)
                }
                EnergyBar(value: p.energy, color: p.color, boosting: p.boosting)
                    .frame(width: split ? 200 : 260, height: 10)
                Text("BOOST").font(Theme.font(9, .bold)).tracking(3).foregroundColor(Theme.subtle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 26).padding(.bottom, 24)

            // Race info (top left)
            if isRace {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("P\(p.place)").font(Theme.font(36, .heavy)).foregroundColor(.white).shadow(color: p.color, radius: 6)
                        Text("/ \(p.total)").font(Theme.font(14, .bold)).foregroundColor(Theme.subtle)
                    }
                    Text("LAP \(p.lap) / \(p.laps)").font(Theme.font(14, .bold)).tracking(2).foregroundColor(.white)
                    Text(formatTime(p.lapTime)).font(Theme.mono(18, .bold)).foregroundColor(.white)
                    Text("BEST  \(formatTime(p.bestLap))").font(Theme.mono(12)).foregroundColor(Theme.amber)
                    if p.lastLap > 0 {
                        Text("LAST  \(formatTime(p.lastLap))").font(Theme.mono(12)).foregroundColor(Theme.subtle)
                    }
                }
                .padding(10)
                .background(Color.black.opacity(0.35))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 20).padding(.top, split ? 54 : 20)
            }

            // Camera label (bottom right of the panel)
            Text(p.camera).font(Theme.font(9, .bold)).tracking(3).foregroundColor(Theme.subtle.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: split ? .bottomTrailing : .bottomLeading)
                .padding(.leading, split ? 0 : 300).padding(.trailing, 20).padding(.bottom, 26)

            if let s = p.status {
                Text(s).font(Theme.font(16, .heavy)).tracking(4).foregroundColor(.white)
                    .shadow(color: p.finished ? p.color : Theme.danger, radius: 8)
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Color.black.opacity(0.5))
                    .frame(maxHeight: .infinity, alignment: .center)
                    .offset(y: 90)
            }
        }
    }
}

struct EnergyBar: View {
    let value: Float
    let color: Color
    let boosting: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                CutCornerShape(cut: 4).fill(Color.white.opacity(0.1))
                CutCornerShape(cut: 4).fill(value < 0.2 ? Theme.danger : color)
                    .frame(width: g.size.width * CGFloat(max(0, min(1, value))))
                    .shadow(color: color, radius: boosting ? 10 : 4)
                HStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { _ in
                        Rectangle().fill(Color.clear).frame(maxWidth: .infinity)
                            .overlay(Rectangle().fill(Color.black.opacity(0.5)).frame(width: 1), alignment: .trailing)
                    }
                }
            }
        }
    }
}

struct CockpitFrame: View {
    let color: Color
    var body: some View {
        GeometryReader { g in
            Path { p in
                let w = g.size.width, h = g.size.height
                p.move(to: CGPoint(x: 0, y: h * 0.78))
                p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.9))
                p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.9))
                p.addLine(to: CGPoint(x: w, y: h * 0.78))
                p.addLine(to: CGPoint(x: w, y: h))
                p.addLine(to: CGPoint(x: 0, y: h))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [Color.black.opacity(0.75), Color.black.opacity(0.95)], startPoint: .top, endPoint: .bottom))
            Path { p in
                let w = g.size.width, h = g.size.height
                p.move(to: CGPoint(x: 0, y: h * 0.78))
                p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.9))
                p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.9))
                p.addLine(to: CGPoint(x: w, y: h * 0.78))
            }
            .stroke(color, lineWidth: 2)
            .shadow(color: color, radius: 6)
        }
    }
}

struct Minimap: View {
    let data: MinimapData
    let isRace: Bool

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 6
            func map(_ p: CGPoint) -> CGPoint { CGPoint(x: c.x + p.x * r, y: c.y + p.y * r) }
            let bg = Path(ellipseIn: CGRect(x: c.x - r - 4, y: c.y - r - 4, width: (r + 4) * 2, height: (r + 4) * 2))
            if !isRace {
                let frame = data.circle ? Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    : Path(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.fill(frame, with: .color(.black.opacity(0.55)))
                let h = CGFloat(data.half) * r
                let bound = data.circle ? Path(ellipseIn: CGRect(x: c.x - h, y: c.y - h, width: h * 2, height: h * 2))
                    : Path(CGRect(x: c.x - h, y: c.y - h, width: h * 2, height: h * 2))
                ctx.stroke(bound, with: .color(Theme.cyan.opacity(0.7)), lineWidth: 1)
            } else {
                ctx.fill(bg, with: .color(.black.opacity(0.5)))
                if data.track.count > 2 {
                    var p = Path()
                    p.move(to: map(data.track[0]))
                    for q in data.track.dropFirst() { p.addLine(to: map(q)) }
                    p.closeSubpath()
                    ctx.stroke(p, with: .color(Theme.cyan.opacity(0.55)), lineWidth: 3)
                }
            }
            for (col, pts) in data.trails where pts.count > 1 {
                var p = Path()
                p.move(to: map(pts[0]))
                for q in pts.dropFirst() { p.addLine(to: map(q)) }
                ctx.stroke(p, with: .color(col.opacity(0.85)), lineWidth: 1.2)
            }
            for (col, pt, alive) in data.bikes {
                let m = map(pt)
                let s: CGFloat = alive ? 6 : 4
                ctx.fill(Path(ellipseIn: CGRect(x: m.x - s / 2, y: m.y - s / 2, width: s, height: s)),
                         with: .color(alive ? col : .gray))
            }
        }
    }
}
