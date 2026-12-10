import SwiftUI
import VoltlineCore

/// A vertical, focusable list of menu rows. Works with keyboard, controller and mouse.
struct MenuListView: View {
    @ObservedObject var model: AppModel
    let items: [MenuItem]
    let focus: Int
    var width: CGFloat = 460

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                MenuRow(item: item, focused: idx == focus)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside && item.enabled { model.hover(idx) } }
                    .onTapGesture { model.activate(idx) }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

struct MenuRow: View {
    let item: MenuItem
    let focused: Bool

    var body: some View {
        let accent = item.accent ?? Theme.cyan
        HStack(spacing: 12) {
            Rectangle()
                .fill(focused ? accent : Color.clear)
                .frame(width: 3, height: 22)
                .shadow(color: accent, radius: focused ? 6 : 0)
            Text(item.title)
                .font(Theme.font(item.isAction ? 17 : 15, focused ? .bold : .semibold))
                .tracking(2)
                .foregroundColor(item.enabled ? (focused ? .white : Theme.text.opacity(0.82)) : Theme.subtle.opacity(0.5))
                .shadow(color: focused ? accent.opacity(0.9) : .clear, radius: 8)
            Spacer(minLength: 8)
            if let v = item.value {
                HStack(spacing: 8) {
                    if item.onAdjust != nil && focused {
                        Text("‹").font(Theme.font(16, .bold)).foregroundColor(accent)
                    }
                    Text(v)
                        .font(Theme.font(13, .semibold))
                        .tracking(1.5)
                        .foregroundColor(item.accent ?? (focused ? .white : Theme.subtle))
                        .shadow(color: (item.accent ?? .clear).opacity(0.8), radius: 5)
                        .lineLimit(1)
                    if item.onAdjust != nil && focused {
                        Text("›").font(Theme.font(16, .bold)).foregroundColor(accent)
                    }
                }
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(
            ZStack {
                if focused {
                    LinearGradient(colors: [accent.opacity(0.28), accent.opacity(0.02)], startPoint: .leading, endPoint: .trailing)
                }
            }
        )
        .animation(.easeOut(duration: 0.12), value: focused)
    }
}

struct FooterHints: View {
    var text: String = "↑↓ SELECT   ←→ CHANGE   RETURN / Ⓐ CONFIRM   ESC / Ⓑ BACK"
    var body: some View {
        Text(text)
            .font(Theme.font(10, .semibold))
            .tracking(2)
            .foregroundColor(Theme.subtle.opacity(0.8))
    }
}

struct PointsBadge: View {
    let points: Int
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill").foregroundColor(Theme.amber).shadow(color: Theme.amber, radius: 4)
            Text("\(points) PTS").font(Theme.font(14, .bold)).tracking(2).foregroundColor(.white)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(CutCornerShape(cut: 8).fill(Theme.panel))
        .overlay(CutCornerShape(cut: 8).stroke(Theme.amber.opacity(0.6), lineWidth: 1))
    }
}

// MARK: Title

struct TitleView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let items = model.items()
        let focused = items.indices.contains(model.focus) ? items[model.focus] : nil
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color.black.opacity(0.75), Color.black.opacity(0.0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 720)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 4) {
                    GlowText(text: "VOLTLINE", size: 68, weight: .heavy, tracking: 10)
                    Text("LIGHT-BIKE COMBAT INSIDE THE VAULT")
                        .font(Theme.font(12, .semibold)).tracking(4).foregroundColor(Theme.subtle)
                }
                .padding(.top, 20)
                MenuListView(model: model, items: items, focus: model.focus, width: 380)
                Text(focused?.detail ?? " ")
                    .font(Theme.font(12, .regular)).tracking(1).foregroundColor(Theme.text.opacity(0.8))
                    .frame(width: 420, alignment: .leading)
                    .frame(height: 34, alignment: .topLeading)
                Spacer()
                HStack(spacing: 16) {
                    PointsBadge(points: model.save.points)
                    ControllerBadge(names: model.controllerNames)
                }
                FooterHints(text: "↑↓ SELECT   RETURN / Ⓐ CONFIRM")
            }
            .padding(.leading, 64)
            .padding(.vertical, 48)
        }
    }
}

struct ControllerBadge: View {
    let names: [String]
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: names.isEmpty ? "keyboard" : "gamecontroller.fill")
                .foregroundColor(names.isEmpty ? Theme.subtle : Theme.cyan)
            Text(names.isEmpty ? "KEYBOARD" : names.prefix(2).joined(separator: " + ").uppercased())
                .font(Theme.font(11, .semibold)).tracking(1.5).foregroundColor(Theme.subtle)
                .lineLimit(1)
        }
    }
}

// MARK: Generic setup / settings page

struct SetupView: View {
    @ObservedObject var model: AppModel
    let title: String
    let subtitle: String
    var side: AnyView? = nil

    var body: some View {
        let items = model.items()
        let focused = items.indices.contains(model.focus) ? items[model.focus] : nil
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    GlowText(text: title, size: 34, weight: .heavy, tracking: 6)
                    Text(subtitle).font(Theme.font(11, .semibold)).tracking(3).foregroundColor(Theme.subtle)
                }
                NeonPanel {
                    VStack(alignment: .leading, spacing: 14) {
                        MenuListView(model: model, items: items, focus: model.focus, width: 520)
                        Rectangle().fill(Theme.cyanDim).frame(height: 1)
                        Text(focused?.detail ?? " ")
                            .font(Theme.font(12, .regular)).tracking(1).foregroundColor(Theme.text.opacity(0.85))
                            .frame(width: 520, alignment: .leading)
                            .frame(minHeight: 30, alignment: .topLeading)
                    }
                }
                Spacer()
                FooterHints()
            }
            if let s = side { s }
            Spacer()
        }
        .padding(.leading, 64)
        .padding(.vertical, 48)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.7), Color.black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea()
        )
    }
}

struct VersusSide: View {
    @ObservedObject var model: AppModel
    var body: some View {
        NeonPanel(color: Theme.amber) {
            VStack(alignment: .leading, spacing: 10) {
                Text("CONTROLS").font(Theme.font(13, .bold)).tracking(3).foregroundColor(Theme.amber)
                row("PLAYER 1", model.controllerNames.count > 1 ? "KEYBOARD (WASD) or CONTROLLER 2" : "KEYBOARD  W A S D + C")
                row("PLAYER 2", model.controllerNames.isEmpty ? "KEYBOARD  ARROWS + /" : "CONTROLLER 1  (\(model.controllerNames[0].uppercased()))")
                Text("Left screen is Player 1, right screen is Player 2.")
                    .font(Theme.font(10, .regular)).foregroundColor(Theme.subtle).padding(.top, 4)
            }
            .frame(width: 330, alignment: .leading)
        }
        .padding(.top, 74)
    }

    private func row(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(a).font(Theme.font(11, .bold)).tracking(2).foregroundColor(.white)
            Text(b).font(Theme.font(10, .semibold)).tracking(1).foregroundColor(Theme.text.opacity(0.8))
        }
    }
}

struct ControlsCard: View {
    let race: Bool
    var body: some View {
        NeonPanel {
            VStack(alignment: .leading, spacing: 8) {
                Text("HOW TO RIDE").font(Theme.font(13, .bold)).tracking(3).foregroundColor(Theme.cyan)
                line("STEER / TURN", "A D  or  ← →   •  Stick / D-pad")
                line("BOOST", "W / SPACE / SHIFT  •  RT / Ⓐ")
                line("BRAKE", "S  or  ↓   •  LT / Ⓑ")
                line("CAMERA", "C  or  /   •  Ⓨ")
                line("PAUSE", "ESC  •  MENU")
                if !race {
                    Text("Ride over golden energy cells to refill boost. Boosting thins your trail.")
                        .font(Theme.font(10, .regular)).foregroundColor(Theme.subtle).padding(.top, 4)
                } else {
                    Text("Hit every checkpoint gate. Beat your ghost.")
                        .font(Theme.font(10, .regular)).foregroundColor(Theme.subtle).padding(.top, 4)
                }
            }
            .frame(width: 330, alignment: .leading)
        }
        .padding(.top, 74)
    }

    private func line(_ a: String, _ b: String) -> some View {
        HStack {
            Text(a).font(Theme.font(10, .bold)).tracking(1.5).foregroundColor(.white).frame(width: 100, alignment: .leading)
            Text(b).font(Theme.font(10, .semibold)).foregroundColor(Theme.text.opacity(0.8))
        }
    }
}

// MARK: Garage

struct GarageView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let spec = BikeCatalog.spec(model.garageBike)
        let items = model.items()
        let focused = items.indices.contains(model.focus) ? items[model.focus] : nil
        let col = Color(Palette.rgb(model.garageColor))
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    GlowText(text: "GARAGE", size: 34, weight: .heavy, tracking: 6)
                    Text("BIKES, CARS AND TRAIL COLORS").font(Theme.font(11, .semibold)).tracking(3).foregroundColor(Theme.subtle)
                }
                NeonPanel {
                    VStack(alignment: .leading, spacing: 14) {
                        MenuListView(model: model, items: items, focus: model.focus, width: 420)
                        Rectangle().fill(Theme.cyanDim).frame(height: 1)
                        Text(focused?.detail ?? " ")
                            .font(Theme.font(12, .regular)).foregroundColor(Theme.text.opacity(0.85))
                            .frame(width: 420, alignment: .leading)
                    }
                }
                Spacer()
                PointsBadge(points: model.save.points)
                FooterHints()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 14) {
                Text(spec.kind.title).font(Theme.font(12, .bold)).tracking(4).foregroundColor(col.opacity(0.9))
                GlowText(text: spec.name, size: 44, weight: .heavy, color: col, tracking: 8)
                Text(spec.tagline.uppercased()).font(Theme.font(11, .semibold)).tracking(2).foregroundColor(Theme.subtle)
                NeonPanel(color: col) {
                    VStack(spacing: 10) {
                        StatBar(label: "TOP SPEED", value: spec.speedRating, color: col)
                        StatBar(label: "HANDLING", value: spec.handlingRating, color: col)
                        StatBar(label: "BOOST", value: spec.boostRating, color: col)
                        StatBar(label: "ACCEL", value: max(0, min(1, (spec.accel - 15) / 8)), color: col)
                    }
                    .frame(width: 300)
                }
                if !model.save.unlockedBikes.contains(spec.id) {
                    Label("LOCKED  •  \(spec.cost) PTS", systemImage: "lock.fill")
                        .font(Theme.font(12, .bold)).foregroundColor(Theme.amber)
                }
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 64)
        .padding(.vertical, 48)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.65), Color.clear, Color.black.opacity(0.5)],
                           startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
        )
    }
}
