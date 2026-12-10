import SwiftUI
import VoltlineCore

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            MetalView(model: model)
                .ignoresSafeArea()
            overlay
            if let t = model.toast {
                Text(t).font(Theme.font(14, .heavy)).tracking(4).foregroundColor(.white)
                    .padding(.horizontal, 24).padding(.vertical, 10)
                    .background(Color.black.opacity(0.7))
                    .overlay(Rectangle().stroke(Theme.amber, lineWidth: 1))
                    .shadow(color: Theme.amber, radius: 8)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 30)
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .background(Color.black)
    }

    @ViewBuilder private var overlay: some View {
        switch model.screen {
        case .title:
            TitleView(model: model)
        case .arenaSetup:
            SetupView(model: model, title: "ARENA", subtitle: "LAST BIKE RUNNING  •  FIRST TO 3 ROUNDS",
                      side: AnyView(ControlsCard(race: false)))
        case .raceSetup:
            SetupView(model: model, title: "RACE", subtitle: "THROUGH THE VAULT  •  CHECKPOINTS  •  GHOST OF YOUR BEST LAP",
                      side: AnyView(ControlsCard(race: true)))
        case .versusSetup:
            SetupView(model: model, title: "SPLIT SCREEN", subtitle: "TWO RIDERS  •  ONE MAC",
                      side: AnyView(VersusSide(model: model)))
        case .garage:
            GarageView(model: model)
        case .settings:
            SetupView(model: model, title: "SETTINGS", subtitle: "GRAPHICS  •  AUDIO  •  CONTROLS")
        case .keys:
            SetupView(model: model, title: "KEY BINDINGS", subtitle: "SELECT AN ACTION, THEN PRESS THE NEW KEY  •  ESC CANCELS")
        case .inGame:
            ZStack {
                HUDView(hud: model.hud)
                if model.paused { PauseView(model: model) }
            }
        case .results:
            if let r = model.result { ResultsView(model: model, r: r) }
        }
    }
}
