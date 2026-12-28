import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.busy { NSSound.beep(); return .terminateCancel }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ sender: NSApplication, open urls: [URL]) {
        if let url = urls.first { model.select(url) }
    }
}

@main
struct RufusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Rufus " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""), id: "rufus") {
            ContentView(model: delegate.model)
        }
        .windowResizability(.contentSize)
        .commands { AppCommands(model: delegate.model) }

        Window(tr("About Rufus", "Mengenai Rufus"), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .handlesExternalEvents(matching: [])
        .commandsRemoved()
    }
}

private struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let model: Model

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(tr("About Rufus", "Mengenai Rufus")) { openWindow(id: "about") }
            Divider()
            Button(tr("Check for Updates…", "Periksa Pembaruan…")) {
                NotificationCenter.default.post(name: AppUpdate.checkNotification, object: nil)
            }.disabled(model.busy)
        }
        CommandGroup(replacing: .newItem) {
            Button(tr("Open image…", "Buka image…")) {
                if !model.busy { model.browse() }
            }.keyboardShortcut("o")
        }
    }
}
