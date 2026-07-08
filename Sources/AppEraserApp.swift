import AppKit
import SwiftUI

@main
struct AppEraserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = ZapModel.shared

    var body: some Scene {
        WindowGroup("AppEraser") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 620, minHeight: 480)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open App…") { ZapModel.shared.chooseApp() }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Handles apps dragged onto the Dock icon or opened via "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "app" }) else { return }
        Task { @MainActor in
            ZapModel.shared.load(appURL: url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
