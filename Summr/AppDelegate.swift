import AppKit

/// Owns the model, because Finder can deliver files before the window exists.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    // A single window has no use for tabs; this also drops the tab items from the View menu.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    // Unlike SwiftUI's onOpenURL, this gets all files of one open action in a single call.
    func application(_ application: NSApplication, open urls: [URL]) {
        model.handle(urls)
    }

    // Summr has a single window, so closing it ends the job and the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
