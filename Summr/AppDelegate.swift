import AppKit

/// Owns the model, because Finder can deliver files before the window exists.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    // Unlike SwiftUI's onOpenURL, this gets all files of one open action in a single call.
    func application(_ application: NSApplication, open urls: [URL]) {
        model.handle(urls)
    }
}
