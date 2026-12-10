import AppKit
import GameController
import VoltlineCore

/// Unified keyboard + game controller input with edge detection and rebindable keys.
final class InputManager {
    static let shared = InputManager()

    struct MenuInput {
        var up = false, down = false, left = false, right = false
        var confirm = false, back = false, pause = false
        var any: Bool { up || down || left || right || confirm || back || pause }
    }

    struct PlayerFrame {
        var input = PlayerInput()
        var camera = false
        var pause = false
        var skip = false
    }

    private(set) var keysDown = Set<UInt16>()
    private var pressedEdges: [UInt16] = []
    var p1Keys = KeyBindings.p1Default
    var p2Keys = KeyBindings.p2Default
    /// When set, the next key press is delivered here instead of the game (key rebinding).
    var captureHandler: ((UInt16) -> Void)?
    /// True while gameplay is running: keyboard events are swallowed to avoid system beeps.
    var swallowKeys = true
    private var monitor: Any?
    private(set) var controllers: [GCController] = []
    private var prevButtons: [ObjectIdentifier: [String: Bool]] = [:]
    private var stickRepeat: [ObjectIdentifier: (dir: Int, timer: Float)] = [:]
    private var lastStickSide: [ObjectIdentifier: Int] = [:]

    var controllerCount: Int { controllers.count }
    var onControllersChanged: (() -> Void)?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] ev in
            guard let self = self else { return ev }
            return self.handle(ev)
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshControllers()
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshControllers()
        }
        GCController.shouldMonitorBackgroundEvents = false
        GCController.startWirelessControllerDiscovery {}
        refreshControllers()
    }

    private func refreshControllers() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        onControllersChanged?()
    }

    private func handle(_ ev: NSEvent) -> NSEvent? {
        if ev.modifierFlags.contains(.command) { return ev }
        switch ev.type {
        case .keyDown:
            if let cap = captureHandler {
                captureHandler = nil
                cap(ev.keyCode)
                return nil
            }
            if !ev.isARepeat { pressedEdges.append(ev.keyCode) }
            keysDown.insert(ev.keyCode)
            return swallowKeys ? nil : ev
        case .keyUp:
            keysDown.remove(ev.keyCode)
            return swallowKeys ? nil : ev
        case .flagsChanged:
            // Shift keys as extra boost keys (56 left shift, 60 right shift)
            let code = ev.keyCode
            if code == 56 || code == 60 {
                if ev.modifierFlags.contains(.shift) {
                    if !keysDown.contains(code) { pressedEdges.append(code) }
                    keysDown.insert(code)
                } else {
                    keysDown.remove(code)
                }
            }
            return ev
        default:
            return ev
        }
    }

    func isDown(_ k: UInt16) -> Bool { keysDown.contains(k) }

    // MARK: Per-frame sampling

    private var frameEdges: Set<UInt16> = []
    private var padEdges: [ObjectIdentifier: Set<String>] = [:]
    private var padState: [ObjectIdentifier: [String: Bool]] = [:]

    /// Must be called once per frame before reading inputs.
    func beginFrame(dt: Float) {
        frameEdges = Set(pressedEdges)
        pressedEdges.removeAll(keepingCapacity: true)
        padEdges.removeAll(keepingCapacity: true)
        for c in controllers {
            guard let g = c.extendedGamepad else { continue }
            let id = ObjectIdentifier(c)
            let lx = g.leftThumbstick.xAxis.value, ly = g.leftThumbstick.yAxis.value
            var s: [String: Bool] = [
                "a": g.buttonA.isPressed, "b": g.buttonB.isPressed, "x": g.buttonX.isPressed, "y": g.buttonY.isPressed,
                "rt": g.rightTrigger.value > 0.3, "lt": g.leftTrigger.value > 0.3,
                "rb": g.rightShoulder.isPressed, "lb": g.leftShoulder.isPressed,
                "menu": g.buttonMenu.isPressed, "options": g.buttonOptions?.isPressed ?? false,
                "dl": g.dpad.left.isPressed, "dr": g.dpad.right.isPressed,
                "du": g.dpad.up.isPressed, "dd": g.dpad.down.isPressed,
                "sl": lx < -0.6, "sr": lx > 0.6, "su": ly > 0.6, "sd": ly < -0.6
            ]
            s["rs"] = g.rightThumbstickButton?.isPressed ?? false
            let prev = padState[id] ?? [:]
            var edges = Set<String>()
            for (k, v) in s where v && !(prev[k] ?? false) { edges.insert(k) }
            // Menu auto-repeat on held stick / dpad
            let vdir = (s["du"]! || s["su"]!) ? -1 : ((s["dd"]! || s["sd"]!) ? 1 : 0)
            var rep = stickRepeat[id] ?? (0, 0)
            if vdir != 0 {
                if rep.dir != vdir { rep = (vdir, 0.45) } else {
                    rep.timer -= dt
                    if rep.timer <= 0 { rep.timer = 0.12; edges.insert(vdir < 0 ? "repU" : "repD") }
                }
            } else { rep = (0, 0) }
            stickRepeat[id] = rep
            padEdges[id] = edges
            padState[id] = s
        }
    }

    private func edge(_ k: UInt16) -> Bool { frameEdges.contains(k) }

    func menuInput() -> MenuInput {
        var m = MenuInput()
        // arrows, WASD, enter/space, escape/backspace
        m.up = edge(126) || edge(13)
        m.down = edge(125) || edge(1)
        m.left = edge(123) || edge(0)
        m.right = edge(124) || edge(2)
        m.confirm = edge(36) || edge(49) || edge(76)
        m.back = edge(53) || edge(51)
        m.pause = edge(53)
        for (_, e) in padEdges {
            m.up = m.up || e.contains("du") || e.contains("su") || e.contains("repU")
            m.down = m.down || e.contains("dd") || e.contains("sd") || e.contains("repD")
            m.left = m.left || e.contains("dl") || e.contains("sl")
            m.right = m.right || e.contains("dr") || e.contains("sr")
            m.confirm = m.confirm || e.contains("a")
            m.back = m.back || e.contains("b")
            m.pause = m.pause || e.contains("menu")
        }
        return m
    }

    /// Controller assigned to a player: P1 gets controller 0 in single player; in split screen
    /// P2 gets controller 0 and P1 gets controller 1 (if present) plus the keyboard.
    private func controller(for player: Int, players: Int) -> GCController? {
        if players <= 1 { return player == 0 ? controllers.first : nil }
        if player == 1 { return controllers.first }
        return controllers.count > 1 ? controllers[1] : nil
    }

    func playerFrame(_ player: Int, players: Int, classic: Bool) -> PlayerFrame {
        var f = PlayerFrame()
        var keySets: [KeyBindings] = []
        if players <= 1 {
            keySets = [p1Keys, p2Keys]          // single player: both layouts work
        } else {
            keySets = player == 0 ? [p1Keys] : (controllers.isEmpty ? [p2Keys] : [p2Keys])
        }
        var steer: Float = 0
        for ks in keySets {
            if isDown(ks.key(.left)) { steer -= 1 }
            if isDown(ks.key(.right)) { steer += 1 }
            if edge(ks.key(.left)) { f.input.turnLeft += 1 }
            if edge(ks.key(.right)) { f.input.turnRight += 1 }
            if isDown(ks.key(.boost)) { f.input.boost = true }
            if isDown(ks.key(.brake)) { f.input.brake = true }
            if edge(ks.key(.camera)) { f.camera = true }
        }
        if player == 0 {
            if isDown(49) || isDown(56) { f.input.boost = true }   // space / left shift
            if players <= 1 && isDown(60) { f.input.boost = true }
            if edge(53) { f.pause = true }
            if edge(36) { f.skip = true }
        }
        if let c = controller(for: player, players: players), let g = c.extendedGamepad {
            let id = ObjectIdentifier(c)
            let e = padEdges[id] ?? []
            let lx = g.leftThumbstick.xAxis.value
            let dz: Float = 0.18
            if abs(lx) > dz { steer += (abs(lx) - dz) / (1 - dz) * (lx > 0 ? 1 : -1) }
            if g.dpad.left.isPressed { steer -= 1 }
            if g.dpad.right.isPressed { steer += 1 }
            if e.contains("dl") || e.contains("lb") { f.input.turnLeft += 1 }
            if e.contains("dr") || e.contains("rb") { f.input.turnRight += 1 }
            // Stick flick turns in classic mode
            let side = lx < -0.65 ? -1 : (lx > 0.65 ? 1 : 0)
            let last = lastStickSide[id] ?? 0
            if classic && side != 0 && side != last {
                if side < 0 { f.input.turnLeft += 1 } else { f.input.turnRight += 1 }
            }
            lastStickSide[id] = side
            if g.rightTrigger.value > 0.25 || g.buttonA.isPressed { f.input.boost = true }
            if g.leftTrigger.value > 0.25 || g.buttonB.isPressed { f.input.brake = true }
            if e.contains("y") { f.camera = true }
            if e.contains("menu") { f.pause = true }
            if e.contains("x") { f.skip = true }
        }
        f.input.steer = max(-1, min(1, steer))
        return f
    }

    static func keyName(_ k: UInt16) -> String {
        let names: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
            14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K",
            45: "N", 46: "M", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
            36: "RETURN", 48: "TAB", 49: "SPACE", 51: "DELETE", 53: "ESC", 56: "L-SHIFT", 60: "R-SHIFT",
            123: "←", 124: "→", 125: "↓", 126: "↑", 43: ",", 47: ".", 44: "/", 41: ";", 39: "'", 33: "[", 30: "]",
            82: "NUM 0", 83: "NUM 1", 84: "NUM 2", 85: "NUM 3", 86: "NUM 4", 87: "NUM 5", 88: "NUM 6", 89: "NUM 7",
            91: "NUM 8", 92: "NUM 9", 58: "L-OPT", 61: "R-OPT", 59: "L-CTRL", 62: "R-CTRL"
        ]
        return names[k] ?? "KEY \(k)"
    }
}
