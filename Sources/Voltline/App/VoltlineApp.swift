import AppKit
import SwiftUI
import VoltlineCore

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            exit(SelfTest.run(shotDir: value(after: "--shots", in: args)) ? 0 : 1)
        }
        VoltlineApp.main()
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Diagnostic runs (VOLTLINE_LOGFPS) stay in the background so they never steal keyboard focus.
        if ProcessInfo.processInfo.environment["VOLTLINE_LOGFPS"] == nil {
            NSApp.activate(ignoringOtherApps: true)
        }
        DispatchQueue.main.async {
            guard let w = NSApp.windows.first else { return }
            w.title = "VOLTLINE"
            w.backgroundColor = .black
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = false
            w.collectionBehavior.insert(.fullScreenPrimary)
            if AppModel.shared.settings.fullscreen && !w.styleMask.contains(.fullScreen) {
                w.toggleFullScreen(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.persist()
    }
}

struct VoltlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup("VOLTLINE") {
            ContentView(model: model)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .windowArrangement) {
                Button("Toggle Full Screen") { model.toggleFullScreen() }
                    .keyboardShortcut("f", modifiers: [.command, .control])
            }
        }
    }
}
