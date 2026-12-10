import SwiftUI
import VoltlineCore

struct ResultsView: View {
    @ObservedObject var model: AppModel
    let r: MatchResult

    var body: some View {
        let color = Color(r.championColor)
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                GlowText(text: r.title, size: 54, weight: .heavy, color: r.humanWon ? color : Theme.danger, tracking: 10)
                Text(r.subtitle).font(Theme.font(12, .semibold)).tracking(3).foregroundColor(Theme.subtle)
            }
            NeonPanel(color: color) {
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(Theme.cyanDim).frame(height: 1).padding(.vertical, 6)
                    ForEach(r.rows) { row in rowView(row) }
                }
                .frame(width: 860)
            }
            HStack(spacing: 30) {
                VStack(spacing: 2) {
                    Text("+\(r.pointsEarned)").font(Theme.font(30, .heavy)).foregroundColor(Theme.amber)
                        .shadow(color: Theme.amber, radius: 6)
                    Text("POINTS EARNED").font(Theme.font(10, .bold)).tracking(3).foregroundColor(Theme.subtle)
                }
                VStack(spacing: 2) {
                    Text("\(model.save.points)").font(Theme.font(30, .heavy)).foregroundColor(.white)
                    Text("TOTAL POINTS").font(Theme.font(10, .bold)).tracking(3).foregroundColor(Theme.subtle)
                }
                if r.isRace && r.bestLap.isFinite {
                    VStack(spacing: 2) {
                        Text(formatTime(r.bestLap)).font(Theme.mono(26, .bold)).foregroundColor(r.newRecord ? Theme.amber : .white)
                        Text(r.newRecord ? "NEW TRACK RECORD" : "YOUR BEST LAP").font(Theme.font(10, .bold)).tracking(3)
                            .foregroundColor(r.newRecord ? Theme.amber : Theme.subtle)
                    }
                }
            }
            MenuListView(model: model, items: model.items(), focus: model.resultFocus, width: 300)
            FooterHints(text: "↑↓ SELECT   RETURN / Ⓐ CONFIRM")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.62).ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            cell(r.isRace ? "POS" : "#", 50, .leading)
            cell("RIDER", 170, .leading)
            if r.isRace {
                cell("TIME", 130)
                cell("BEST LAP", 130)
            } else {
                cell("ROUNDS", 90)
                cell("DEREZZES", 100)
                cell("SURVIVED", 100)
            }
            cell("TOP SPEED", 110)
            cell("DISTANCE", 100)
            cell("BOOST", 80)
        }
        .font(Theme.font(10, .bold)).tracking(2).foregroundColor(Theme.subtle)
    }

    private func rowView(_ row: ResultRow) -> some View {
        let c = Color(row.color)
        let idx = (r.rows.firstIndex { $0.id == row.id } ?? 0) + 1
        return HStack {
            cell(r.isRace ? "P\(row.place)" : "\(idx)", 50, .leading)
            HStack(spacing: 8) {
                Circle().fill(c).frame(width: 9, height: 9).shadow(color: c, radius: 4)
                Text(row.name).font(Theme.font(13, row.isHuman ? .heavy : .semibold)).tracking(2)
                    .foregroundColor(row.isHuman ? .white : Theme.text)
            }
            .frame(width: 170, alignment: .leading)
            if r.isRace {
                cell(row.finished ? formatTime(row.finishTime) : "DNF", 130)
                cell(formatTime(row.bestLap), 130)
            } else {
                cell("\(row.wins)", 90)
                cell("\(row.kills)", 100)
                cell(String(format: "%.0fs", row.survival), 100)
            }
            cell("\(row.topSpeed)", 110)
            cell(String(format: "%.2f km", row.distanceKm), 100)
            cell(String(format: "%.0fs", row.boostTime), 80)
        }
        .font(Theme.mono(13, .semibold))
        .foregroundColor(.white)
        .padding(.vertical, 6)
        .background(row.isHuman ? c.opacity(0.12) : Color.clear)
    }

    private func cell(_ s: String, _ w: CGFloat, _ a: Alignment = .trailing) -> some View {
        Text(s).frame(width: w, alignment: a).lineLimit(1)
    }
}

struct PauseView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 22) {
            GlowText(text: "PAUSED", size: 46, weight: .heavy, tracking: 12)
            NeonPanel {
                MenuListView(model: model, items: model.items(), focus: model.pauseFocus, width: 420)
            }
            FooterHints()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55).ignoresSafeArea())
    }
}
