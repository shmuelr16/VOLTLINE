import AppKit
import MetalKit
import SwiftUI
import VoltlineCore

enum Screen: Equatable {
    case title, arenaSetup, raceSetup, versusSetup, garage, settings, keys, inGame, results
}

/// One row of a controller / keyboard navigable menu.
struct MenuItem: Identifiable {
    let id: String
    var title: String
    var value: String? = nil
    var detail: String? = nil
    var enabled = true
    var accent: Color? = nil
    var isAction = false
    var onConfirm: (() -> Void)? = nil
    var onAdjust: ((Int) -> Void)? = nil
}

/// Central app state: screens, save data, settings, the running session and the frame loop.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var screen: Screen = .title
    @Published var save: SaveData
    @Published var focus = 0
    @Published var paused = false
    @Published var pauseFocus = 0
    @Published var result: MatchResult?
    @Published var resultFocus = 0
    @Published var capturing: String? = nil
    @Published var toast: String? = nil
    @Published var controllerNames: [String] = []
    @Published var versusMode = 0          // 0 arena, 1 race
    @Published var garagePlayer = 0        // 0 = P1, 1 = P2
    @Published var garageBike: String
    @Published var garageColor: Int

    let hud = HUDModel()
    var renderer: Renderer?
    weak var mtkView: MTKView?
    private(set) var session: GameSession?
    private let menuScene = MenuScene()
    private var envCache: [String: Environment] = [:]
    private var envPreset: GraphicsPreset?
    private let frame = RenderFrame()
    private var toastTimer: Float = 0
    private var screenStack: [Screen] = []
    private var lastSettings: MatchSettings?

    private init() {
        let firstLaunch = !FileManager.default.fileExists(atPath: SaveStore.directory.appendingPathComponent("save.json").path)
        var s = SaveStore.load()
        if firstLaunch, let dev = MTLCreateSystemDefaultDevice() {
            // Apple Silicon GPUs get High by default; Intel / AMD start on Medium.
            s.settings.graphics = dev.name.hasPrefix("Apple") ? .high : .medium
        }
        save = s
        garageBike = s.selectedBike
        garageColor = s.selectedColor
        let input = InputManager.shared
        input.p1Keys = s.settings.p1Keys
        input.p2Keys = s.settings.p2Keys
        input.onControllersChanged = { [weak self] in
            self?.controllerNames = InputManager.shared.controllers.map { $0.vendorName ?? "CONTROLLER" }
        }
    }

    var settings: GameSettings { save.settings }

    // MARK: Lifecycle

    func attach(view: MTKView, renderer: Renderer) {
        self.renderer = renderer
        self.mtkView = view
        renderer.preset = settings.graphics
        renderer.motionBlurEnabled = settings.motionBlur
        view.preferredFramesPerSecond = settings.fpsCap
        renderer.frameProvider = { [weak self] dt in self?.tick(dt: dt) }
        InputManager.shared.start()
        AudioEngine.shared.start()
        applyAudio()
        AudioEngine.shared.music(.menu)
        if let auto = ProcessInfo.processInfo.environment["VOLTLINE_AUTOPLAY"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.autoplay(auto) }
        }
    }

    /// Diagnostics: starts a match with AI-driven humans (VOLTLINE_AUTOPLAY=arena|race|split).
    private func autoplay(_ what: String) {
        switch what {
        case "race": startRace(humans: 1)
        case "split": startArena(humans: 2)
        default: startArena(humans: 1)
        }
        session?.demoMode = true
    }

    func environment(_ kind: Environment.Kind) -> Environment {
        guard let r = renderer else { return Environment(kind: kind) }
        if envPreset != settings.graphics {
            envCache.removeAll()
            envPreset = settings.graphics
        }
        let key = "\(kind)"
        if let e = envCache[key] { return e }
        let e = Environment.build(kind: kind, device: r.device, preset: settings.graphics)
        envCache[key] = e
        return e
    }

    func persist() { SaveStore.save(save) }

    private func applyAudio() {
        AudioEngine.shared.setVolumes(master: settings.masterVolume, music: settings.musicVolume, sfx: settings.sfxVolume)
        AudioEngine.shared.setMusicSource(custom: settings.customMusic)
    }

    private func musicSourceItem(_ s: GameSettings) -> MenuItem {
        let n = CustomMusicPlayer.tracks().count
        let value = s.customMusic ? (n > 0 ? "MY FILES (\(n))" : "MY FILES (FOLDER EMPTY)") : "BUILT-IN"
        let detail = s.customMusic && n == 0 ? "FOLDER IS EMPTY: THE BUILT-IN SONGS PLAY" : "YOUR FILES OR THE BUILT-IN SYNTH SONGS"
        return MenuItem(id: "musicsrc", title: "MUSIC", value: value, detail: detail,
                        onAdjust: { [unowned self] _ in updateSettings { $0.customMusic.toggle() }; applyAudio() })
    }

    func showToast(_ s: String) {
        toast = s
        toastTimer = 2.2
    }

    // MARK: Frame loop

    private var diagTimer: Float = 0
    private var diagFrames = 0
    private let diagEnabled = ProcessInfo.processInfo.environment["VOLTLINE_LOGFPS"] != nil

    private func tick(dt: Float) -> RenderFrame {
        let input = InputManager.shared
        input.beginFrame(dt: dt)
        if diagEnabled {
            diagTimer += dt
            diagFrames += 1
            if diagTimer >= 5 {
                let size = mtkView?.drawableSize ?? .zero
                NSLog("VOLTLINE diag: %.1f fps, drawable %.0fx%.0f, screen %@", Double(diagFrames) / Double(diagTimer),
                      size.width, size.height, "\(screen)")
                diagTimer = 0
                diagFrames = 0
            }
        }
        frame.reset()
        if toastTimer > 0 {
            toastTimer -= dt
            if toastTimer <= 0 { toast = nil }
        }
        if screen == .inGame || screen == .results, let s = session {
            if screen == .inGame && !paused && capturing == nil {
                s.update(dt: dt, input: input, paused: false, frame: frame)
                if s.pauseRequested {
                    s.pauseRequested = false
                    setPaused(true)
                }
            } else {
                s.update(dt: dt, input: input, paused: screen == .inGame, frame: frame)
                handleMenuInput(input.menuInput())
            }
            frame.rainAlpha = 1
        } else {
            menuScene.shot = screen == .garage ? .garage : (screen == .title || screen == .settings || screen == .keys ? .title : .setup)
            if screen == .garage {
                menuScene.heroBike = garageBike
                menuScene.heroColor = garageColor
            } else {
                menuScene.heroBike = save.selectedBike
                menuScene.heroColor = save.selectedColor
            }
            menuScene.update(dt: dt, frame: frame, environment: environment(.menu))
            if capturing == nil { handleMenuInput(input.menuInput()) }
        }
        return frame
    }

    // MARK: Menu navigation

    func items() -> [MenuItem] {
        switch screen {
        case .title: return titleItems()
        case .arenaSetup: return arenaItems()
        case .raceSetup: return raceItems()
        case .versusSetup: return versusItems()
        case .garage: return garageItems()
        case .settings: return settingsItems()
        case .keys: return keyItems()
        case .inGame: return paused ? pauseItems() : []
        case .results: return resultItems()
        }
    }

    private var currentFocus: Int {
        get {
            switch screen {
            case .inGame: return pauseFocus
            case .results: return resultFocus
            default: return focus
            }
        }
        set {
            switch screen {
            case .inGame: pauseFocus = newValue
            case .results: resultFocus = newValue
            default: focus = newValue
            }
        }
    }

    private func handleMenuInput(_ m: InputManager.MenuInput) {
        guard m.any else { return }
        if screen == .inGame && !paused { return }
        let list = items()
        if m.back || (m.pause && screen == .inGame) {
            back()
            return
        }
        guard !list.isEmpty else { return }
        var f = min(max(0, currentFocus), list.count - 1)
        if m.up || m.down {
            let d = m.up ? -1 : 1
            var n = f
            for _ in 0..<list.count {
                n = (n + d + list.count) % list.count
                if list[n].enabled { break }
            }
            if n != f {
                f = n
                currentFocus = f
                AudioEngine.shared.play(.uiMove, volume: 0.5)
            }
        }
        if m.left || m.right {
            if let adj = list[f].onAdjust, list[f].enabled {
                adj(m.left ? -1 : 1)
                AudioEngine.shared.play(.uiMove, volume: 0.6, pitch: m.left ? 0.9 : 1.1)
            }
        }
        if m.confirm {
            activate(f)
        }
    }

    func activate(_ index: Int) {
        let list = items()
        guard index >= 0 && index < list.count else { return }
        currentFocus = index
        let it = list[index]
        guard it.enabled else {
            AudioEngine.shared.play(.uiBack, volume: 0.5)
            return
        }
        if let c = it.onConfirm {
            AudioEngine.shared.play(.uiSelect, volume: 0.6)
            c()
        } else if let a = it.onAdjust {
            AudioEngine.shared.play(.uiMove, volume: 0.6, pitch: 1.1)
            a(1)
        }
    }

    func hover(_ index: Int) {
        if currentFocus != index { currentFocus = index }
    }

    func go(_ s: Screen) {
        screenStack.append(screen)
        screen = s
        focus = 0
        if s == .garage {
            garagePlayer = 0
            garageBike = save.selectedBike
            garageColor = save.selectedColor
        }
    }

    func back() {
        AudioEngine.shared.play(.uiBack, volume: 0.6)
        switch screen {
        case .title:
            break
        case .inGame:
            setPaused(!paused)
        case .results:
            toMenu()
        case .keys:
            capturing = nil
            InputManager.shared.captureHandler = nil
            screen = screenStack.popLast() ?? .settings
            focus = 0
        default:
            screen = screenStack.popLast() ?? .title
            focus = 0
        }
    }

    private func updateSettings(_ f: (inout GameSettings) -> Void) {
        f(&save.settings)
        persist()
    }

    private func cycle<T: Equatable>(_ list: [T], _ cur: T, _ d: Int) -> T {
        let i = list.firstIndex(of: cur) ?? 0
        return list[(i + d + list.count) % list.count]
    }

    private static let fadeOptions: [Float] = [0, 5, 10, 20, 40]
    private func fadeTitle(_ f: Float) -> String { f <= 0 ? "PERMANENT" : "\(Int(f)) SEC" }

    // MARK: Title

    private func titleItems() -> [MenuItem] {
        [
            MenuItem(id: "arena", title: "ARENA", detail: "Last bike running wins the round. Best of five.", isAction: true,
                     onConfirm: { [unowned self] in go(.arenaSetup) }),
            MenuItem(id: "race", title: "RACE", detail: "Checkpoints, lap times and a ghost of your best lap.", isAction: true,
                     onConfirm: { [unowned self] in go(.raceSetup) }),
            MenuItem(id: "versus", title: "SPLIT SCREEN", detail: "Two players on one Mac: keyboard + controller.", isAction: true,
                     onConfirm: { [unowned self] in go(.versusSetup) }),
            MenuItem(id: "garage", title: "GARAGE", detail: "Pick a bike and trail color. Unlock more with points.", isAction: true,
                     onConfirm: { [unowned self] in go(.garage) }),
            MenuItem(id: "settings", title: "SETTINGS", detail: "Graphics, audio, frame rate and key bindings.", isAction: true,
                     onConfirm: { [unowned self] in go(.settings) }),
            MenuItem(id: "quit", title: "QUIT", isAction: true, onConfirm: { NSApp.terminate(nil) })
        ]
    }

    // MARK: Setups

    private func arenaItems() -> [MenuItem] {
        let s = settings
        return [
            MenuItem(id: "arena", title: "ARENA", value: s.lastArena.title, detail: s.lastArena.subtitle,
                     onAdjust: { [unowned self] d in updateSettings { $0.lastArena = cycle(ArenaKind.allCases, $0.lastArena, d) } }),
            MenuItem(id: "controls", title: "STEERING", value: s.controlMode.title,
                     detail: s.controlMode == .classic ? "Snap 90° turns on each tap." : "Smooth analog steering.",
                     onAdjust: { [unowned self] d in updateSettings { $0.controlMode = cycle(ControlMode.allCases, $0.controlMode, d) } }),
            MenuItem(id: "difficulty", title: "RIVAL SKILL", value: s.difficulty.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.difficulty = cycle(Difficulty.allCases, $0.difficulty, d) } }),
            MenuItem(id: "rivals", title: "RIVALS", value: "\(s.rivals)",
                     onAdjust: { [unowned self] d in updateSettings { $0.rivals = max(1, min(4, $0.rivals + d)) } }),
            MenuItem(id: "fade", title: "TRAIL LIFETIME", value: fadeTitle(s.trailFade),
                     onAdjust: { [unowned self] d in updateSettings { $0.trailFade = cycle(AppModel.fadeOptions, $0.trailFade, d) } }),
            MenuItem(id: "camera", title: "CAMERA", value: s.camera.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.camera = cycle(CameraMode.allCases, $0.camera, d) } }),
            MenuItem(id: "start", title: "START MATCH", accent: .cyan, isAction: true,
                     onConfirm: { [unowned self] in startArena(humans: 1) }),
            MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() })
        ]
    }

    private func raceItems() -> [MenuItem] {
        let s = settings
        let best = save.bestLaps[s.lastTrack.rawValue]
        return [
            MenuItem(id: "track", title: "TRACK", value: s.lastTrack.title,
                     detail: s.lastTrack.subtitle + (best.map { "  Best lap \(formatTime($0))" } ?? ""),
                     onAdjust: { [unowned self] d in updateSettings { $0.lastTrack = cycle(TrackKind.allCases, $0.lastTrack, d) } }),
            MenuItem(id: "laps", title: "LAPS", value: "\(s.laps)",
                     onAdjust: { [unowned self] d in updateSettings { $0.laps = max(1, min(6, $0.laps + d)) } }),
            MenuItem(id: "difficulty", title: "RIVAL SKILL", value: s.difficulty.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.difficulty = cycle(Difficulty.allCases, $0.difficulty, d) } }),
            MenuItem(id: "rivals", title: "RIVALS", value: "\(s.rivals)",
                     detail: s.rivals == 0 ? "Time trial: just you and your ghost." : nil,
                     onAdjust: { [unowned self] d in updateSettings { $0.rivals = max(0, min(5, $0.rivals + d)) } }),
            MenuItem(id: "camera", title: "CAMERA", value: s.camera.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.camera = cycle(CameraMode.allCases, $0.camera, d) } }),
            MenuItem(id: "start", title: "START RACE", accent: .cyan, isAction: true,
                     onConfirm: { [unowned self] in startRace(humans: 1) }),
            MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() })
        ]
    }

    private func versusItems() -> [MenuItem] {
        let s = settings
        let isRace = versusMode == 1
        var list: [MenuItem] = [
            MenuItem(id: "mode", title: "MODE", value: isRace ? "RACE" : "ARENA",
                     onAdjust: { [unowned self] _ in versusMode = 1 - versusMode })
        ]
        if isRace {
            list.append(MenuItem(id: "track", title: "TRACK", value: s.lastTrack.title, detail: s.lastTrack.subtitle,
                                 onAdjust: { [unowned self] d in updateSettings { $0.lastTrack = cycle(TrackKind.allCases, $0.lastTrack, d) } }))
            list.append(MenuItem(id: "laps", title: "LAPS", value: "\(s.laps)",
                                 onAdjust: { [unowned self] d in updateSettings { $0.laps = max(1, min(6, $0.laps + d)) } }))
        } else {
            list.append(MenuItem(id: "arena", title: "ARENA", value: s.lastArena.title, detail: s.lastArena.subtitle,
                                 onAdjust: { [unowned self] d in updateSettings { $0.lastArena = cycle(ArenaKind.allCases, $0.lastArena, d) } }))
            list.append(MenuItem(id: "controls", title: "STEERING", value: s.controlMode.title,
                                 onAdjust: { [unowned self] d in updateSettings { $0.controlMode = cycle(ControlMode.allCases, $0.controlMode, d) } }))
            list.append(MenuItem(id: "fade", title: "TRAIL LIFETIME", value: fadeTitle(s.trailFade),
                                 onAdjust: { [unowned self] d in updateSettings { $0.trailFade = cycle(AppModel.fadeOptions, $0.trailFade, d) } }))
        }
        let rivalCount = min(s.rivals, isRace ? 4 : 2)
        list.append(MenuItem(id: "rivals", title: "AI RIVALS", value: "\(rivalCount)",
                             onAdjust: { [unowned self] d in updateSettings { $0.rivals = max(0, min(isRace ? 4 : 2, rivalCount + d)) } }))
        list.append(MenuItem(id: "difficulty", title: "RIVAL SKILL", value: s.difficulty.title,
                             onAdjust: { [unowned self] d in updateSettings { $0.difficulty = cycle(Difficulty.allCases, $0.difficulty, d) } }))
        list.append(MenuItem(id: "p2", title: "PLAYER 2 BIKE", value: BikeCatalog.spec(save.p2Bike).name,
                             detail: "Player 2 can ride any bike player 1 has unlocked.",
                             onAdjust: { [unowned self] d in
                                 let owned = BikeCatalog.all.filter { save.unlockedBikes.contains($0.id) }.map { $0.id }
                                 save.p2Bike = cycle(owned, owned.contains(save.p2Bike) ? save.p2Bike : owned[0], d)
                                 persist()
                             }))
        list.append(MenuItem(id: "p2c", title: "PLAYER 2 COLOR", value: Palette.colors[save.p2Color].name,
                             accent: Color(Palette.rgb(save.p2Color)),
                             onAdjust: { [unowned self] d in
                                 let owned = Palette.colors.indices.filter { save.isColorUnlocked($0) && $0 != save.selectedColor }
                                 save.p2Color = cycle(owned, owned.contains(save.p2Color) ? save.p2Color : owned[0], d)
                                 persist()
                             }))
        list.append(MenuItem(id: "start", title: "START", accent: .cyan, isAction: true,
                             onConfirm: { [unowned self] in
                                 if versusMode == 1 { startRace(humans: 2) } else { startArena(humans: 2) }
                             }))
        list.append(MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() }))
        return list
    }

    // MARK: Garage

    private func garageItems() -> [MenuItem] {
        let spec = BikeCatalog.spec(garageBike)
        let owned = save.unlockedBikes.contains(spec.id)
        let selected = save.selectedBike == spec.id
        let colorOwned = save.isColorUnlocked(garageColor)
        let c = Palette.colors[garageColor]
        var bikeValue = spec.name
        if !owned { bikeValue += "  •  \(spec.cost) PTS" }
        var colorValue = c.name
        if !colorOwned { colorValue += "  •  \(c.cost) PTS" }
        let bikeAction: String = owned ? (selected ? "RIDING" : "RIDE THIS BIKE") : (save.points >= spec.cost ? "UNLOCK FOR \(spec.cost)" : "NEED \(spec.cost - save.points) MORE PTS")
        let colorAction: String = colorOwned ? (save.selectedColor == garageColor ? "EQUIPPED" : "EQUIP COLOR") : (save.points >= c.cost ? "UNLOCK FOR \(c.cost)" : "NEED \(c.cost - save.points) MORE PTS")
        return [
            MenuItem(id: "bike", title: "BIKE", value: bikeValue, detail: spec.tagline,
                     onAdjust: { [unowned self] d in garageBike = cycle(BikeCatalog.all.map { $0.id }, garageBike, d) }),
            MenuItem(id: "bikeAct", title: bikeAction, enabled: !(owned && selected) && (owned || save.points >= spec.cost),
                     accent: owned ? .cyan : .yellow, isAction: true,
                     onConfirm: { [unowned self] in buyOrSelectBike() }),
            MenuItem(id: "color", title: "TRAIL COLOR", value: colorValue, accent: Color(Palette.rgb(garageColor)),
                     onAdjust: { [unowned self] d in garageColor = (garageColor + d + Palette.colors.count) % Palette.colors.count }),
            MenuItem(id: "colorAct", title: colorAction,
                     enabled: !(colorOwned && save.selectedColor == garageColor) && (colorOwned || save.points >= c.cost),
                     accent: colorOwned ? .cyan : .yellow, isAction: true,
                     onConfirm: { [unowned self] in buyOrSelectColor() }),
            MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() })
        ]
    }

    private func buyOrSelectBike() {
        let spec = BikeCatalog.spec(garageBike)
        if !save.unlockedBikes.contains(spec.id) {
            guard save.points >= spec.cost else { return }
            save.points -= spec.cost
            save.unlockedBikes.append(spec.id)
            AudioEngine.shared.play(.newRecord, volume: 0.7)
            showToast("\(spec.name) UNLOCKED")
        }
        save.selectedBike = spec.id
        persist()
    }

    private func buyOrSelectColor() {
        let c = Palette.colors[garageColor]
        if !save.isColorUnlocked(garageColor) {
            guard save.points >= c.cost else { return }
            save.points -= c.cost
            save.unlockedColors.append(garageColor)
            AudioEngine.shared.play(.newRecord, volume: 0.7)
            showToast("\(c.name) UNLOCKED")
        }
        save.selectedColor = garageColor
        if save.p2Color == garageColor {
            save.p2Color = garageColor == Palette.magenta ? Palette.lime : Palette.magenta
        }
        persist()
    }

    // MARK: Settings

    private func pct(_ v: Float) -> String { "\(Int((v * 10).rounded()))" }

    private func settingsItems() -> [MenuItem] {
        let s = settings
        let fpsOptions = [30, 60, 120]
        return [
            MenuItem(id: "gfx", title: "GRAPHICS", value: s.graphics.title,
                     detail: "Low/Medium favor frame rate, High/Ultra favor image quality.",
                     onAdjust: { [unowned self] d in
                         updateSettings { $0.graphics = cycle(GraphicsPreset.allCases, $0.graphics, d) }
                         renderer?.preset = settings.graphics
                         (mtkView as? GameMTKView)?.drawableScale = CGFloat(settings.graphics.renderScale)
                     }),
            MenuItem(id: "fps", title: "FRAME RATE CAP", value: "\(s.fpsCap) FPS",
                     onAdjust: { [unowned self] d in
                         updateSettings { $0.fpsCap = cycle(fpsOptions, $0.fpsCap, d) }
                         mtkView?.preferredFramesPerSecond = settings.fpsCap
                     }),
            MenuItem(id: "blur", title: "MOTION BLUR", value: s.motionBlur ? "ON" : "OFF",
                     onAdjust: { [unowned self] _ in
                         updateSettings { $0.motionBlur.toggle() }
                         renderer?.motionBlurEnabled = settings.motionBlur
                     }),
            MenuItem(id: "showfps", title: "SHOW FPS", value: s.showFPS ? "ON" : "OFF",
                     onAdjust: { [unowned self] _ in updateSettings { $0.showFPS.toggle() } }),
            MenuItem(id: "full", title: "FULL SCREEN", value: isFullScreen ? "ON" : "OFF",
                     onAdjust: { [unowned self] _ in toggleFullScreen() }),
            MenuItem(id: "master", title: "MASTER VOLUME", value: pct(s.masterVolume),
                     onAdjust: { [unowned self] d in updateSettings { $0.masterVolume = max(0, min(1, $0.masterVolume + Float(d) * 0.1)) }; applyAudio() }),
            MenuItem(id: "music", title: "MUSIC VOLUME", value: pct(s.musicVolume),
                     onAdjust: { [unowned self] d in updateSettings { $0.musicVolume = max(0, min(1, $0.musicVolume + Float(d) * 0.1)) }; applyAudio() }),
            MenuItem(id: "sfx", title: "EFFECTS VOLUME", value: pct(s.sfxVolume),
                     onAdjust: { [unowned self] d in
                         updateSettings { $0.sfxVolume = max(0, min(1, $0.sfxVolume + Float(d) * 0.1)) }
                         applyAudio()
                         AudioEngine.shared.play(.pickup, volume: 0.6)
                     }),
            musicSourceItem(s),
            MenuItem(id: "musicdir", title: "OPEN MUSIC FOLDER", detail: "PUT YOUR OWN MP3 / M4A / WAV / FLAC FILES HERE",
                     isAction: true, onConfirm: {
                         CustomMusicPlayer.ensureFolder()
                         NSWorkspace.shared.open(CustomMusicPlayer.folder)
                     }),
            MenuItem(id: "camera", title: "DEFAULT CAMERA", value: s.camera.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.camera = cycle(CameraMode.allCases, $0.camera, d) } }),
            MenuItem(id: "keys", title: "KEY BINDINGS", isAction: true, onConfirm: { [unowned self] in go(.keys) }),
            MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() })
        ]
    }

    var isFullScreen: Bool { NSApp.windows.first { $0.isVisible }?.styleMask.contains(.fullScreen) ?? false }

    func toggleFullScreen() {
        guard let w = NSApp.windows.first(where: { $0.isVisible }) else { return }
        w.toggleFullScreen(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { return }
            self.updateSettings { $0.fullscreen = self.isFullScreen }
            self.objectWillChange.send()
        }
    }

    private func keyItems() -> [MenuItem] {
        var list: [MenuItem] = []
        for p in 0..<2 {
            let kb = p == 0 ? settings.p1Keys : settings.p2Keys
            for a in BindAction.allCases {
                let id = "p\(p)-\(a.rawValue)"
                let waiting = capturing == id
                list.append(MenuItem(id: id, title: "P\(p + 1)  \(a.title)",
                                     value: waiting ? "PRESS A KEY…" : InputManager.keyName(kb.key(a)),
                                     accent: waiting ? .yellow : nil,
                                     onConfirm: { [unowned self] in beginCapture(player: p, action: a, id: id) }))
            }
        }
        list.append(MenuItem(id: "reset", title: "RESET TO DEFAULTS", isAction: true, onConfirm: { [unowned self] in
            updateSettings {
                $0.p1Keys = KeyBindings.p1Default
                $0.p2Keys = KeyBindings.p2Default
            }
            InputManager.shared.p1Keys = settings.p1Keys
            InputManager.shared.p2Keys = settings.p2Keys
            showToast("KEYS RESET")
        }))
        list.append(MenuItem(id: "back", title: "BACK", isAction: true, onConfirm: { [unowned self] in back() }))
        return list
    }

    private func beginCapture(player: Int, action: BindAction, id: String) {
        capturing = id
        InputManager.shared.captureHandler = { [weak self] key in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.capturing = nil
                if key == 53 { return }   // Esc cancels
                self.updateSettings {
                    if player == 0 { $0.p1Keys.keys[action.rawValue] = key } else { $0.p2Keys.keys[action.rawValue] = key }
                }
                InputManager.shared.p1Keys = self.settings.p1Keys
                InputManager.shared.p2Keys = self.settings.p2Keys
                AudioEngine.shared.play(.uiSelect, volume: 0.6)
            }
        }
    }

    // MARK: Matches

    private func startArena(humans: Int) {
        let s = settings
        let ms = MatchSettings(mode: .arena(s.lastArena), controlMode: s.controlMode, difficulty: s.difficulty,
                               trailFade: s.trailFade, rivals: humans > 1 ? min(2, s.rivals) : max(1, s.rivals),
                               humans: humans, humanBikes: [save.selectedBike, save.p2Bike],
                               humanColors: [save.selectedColor, save.p2Color], laps: s.laps, roundsToWin: 3)
        start(ms)
    }

    private func startRace(humans: Int) {
        let s = settings
        let ms = MatchSettings(mode: .race(s.lastTrack), controlMode: .free, difficulty: s.difficulty, trailFade: 0,
                               rivals: humans > 1 ? min(4, s.rivals) : s.rivals, humans: humans,
                               humanBikes: [save.selectedBike, save.p2Bike],
                               humanColors: [save.selectedColor, save.p2Color], laps: s.laps)
        start(ms)
    }

    private func start(_ ms: MatchSettings) {
        var ms = ms
        ms.seed = UInt64(Date().timeIntervalSince1970 * 1000) & 0xFFFF_FFFF
        lastSettings = ms
        var ghost: GhostLap? = nil
        if case .race(let k) = ms.mode { ghost = SaveStore.loadGhost(track: k.rawValue) }
        let s = GameSession(settings: ms, cameraMode: settings.camera, ghost: ghost, hud: hud,
                            envProvider: { [unowned self] k in environment(k) })
        s.showFPS = settings.showFPS
        s.fpsProvider = { [weak self] in self?.renderer?.fps ?? 0 }
        s.onFinished = { [weak self] r in
            DispatchQueue.main.async { self?.finished(r) }
        }
        session = s
        paused = false
        result = nil
        screenStack = [.title]
        screen = .inGame
    }

    private func finished(_ r: MatchResult) {
        save.points += r.pointsEarned
        save.lifetimePoints += r.pointsEarned
        save.matchesPlayed += 1
        if r.humanWon { save.matchesWon += 1 }
        if r.isRace && r.humanWon { save.racesWon += 1 }
        save.roundsWon += r.humanRoundWins
        save.derezzes += r.humanDerezzes
        if case .race(let k) = r.settings.mode {
            if r.bestLap.isFinite {
                let old = save.bestLaps[k.rawValue] ?? .infinity
                save.bestLaps[k.rawValue] = min(old, r.bestLap)
            }
            if let me = r.rows.first(where: { $0.isHuman }), me.finished, me.finishTime > 0 {
                let key = "\(k.rawValue)-\(r.settings.laps)"
                save.bestRaces[key] = min(save.bestRaces[key] ?? .infinity, me.finishTime)
            }
            if let g = r.ghost { SaveStore.saveGhost(g) }
        }
        persist()
        result = r
        resultFocus = 0
        screen = .results
        AudioEngine.shared.music(.results)
    }

    private func pauseItems() -> [MenuItem] {
        let s = settings
        return [
            MenuItem(id: "resume", title: "RESUME", isAction: true, onConfirm: { [unowned self] in setPaused(false) }),
            MenuItem(id: "restart", title: "RESTART MATCH", isAction: true, onConfirm: { [unowned self] in
                if let ls = lastSettings { start(ls) }
            }),
            MenuItem(id: "camera", title: "DEFAULT CAMERA", value: s.camera.title,
                     onAdjust: { [unowned self] d in updateSettings { $0.camera = cycle(CameraMode.allCases, $0.camera, d) } }),
            MenuItem(id: "music", title: "MUSIC VOLUME", value: pct(s.musicVolume),
                     onAdjust: { [unowned self] d in updateSettings { $0.musicVolume = max(0, min(1, $0.musicVolume + Float(d) * 0.1)) }; applyAudio() }),
            MenuItem(id: "sfx", title: "EFFECTS VOLUME", value: pct(s.sfxVolume),
                     onAdjust: { [unowned self] d in updateSettings { $0.sfxVolume = max(0, min(1, $0.sfxVolume + Float(d) * 0.1)) }; applyAudio() }),
            MenuItem(id: "quit", title: "QUIT TO MENU", isAction: true, onConfirm: { [unowned self] in toMenu() })
        ]
    }

    func setPaused(_ p: Bool) {
        paused = p
        pauseFocus = 0
        if p {
            AudioEngine.shared.silenceEngines()
            AudioEngine.shared.duckMusic(0.4)
        } else {
            AudioEngine.shared.duckMusic(1)
        }
    }

    private func resultItems() -> [MenuItem] {
        [
            MenuItem(id: "again", title: "PLAY AGAIN", accent: .cyan, isAction: true, onConfirm: { [unowned self] in
                if let ls = lastSettings { start(ls) }
            }),
            MenuItem(id: "garage", title: "GARAGE", isAction: true, onConfirm: { [unowned self] in
                toMenu()
                go(.garage)
            }),
            MenuItem(id: "menu", title: "MAIN MENU", isAction: true, onConfirm: { [unowned self] in toMenu() })
        ]
    }

    func toMenu() {
        session = nil
        paused = false
        result = nil
        screenStack = []
        screen = .title
        focus = 0
        AudioEngine.shared.silenceEngines()
        AudioEngine.shared.duckMusic(1)
        AudioEngine.shared.music(.menu)
    }
}
