import AppKit
import SummrCore

/// Owns the model, because Finder can deliver files before the window exists.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.servicesProvider = self
        NSApp.appearance = model.settings.appearance.nsAppearance
    }

    // Unlike SwiftUI's onOpenURL, this gets all files of one open action in a single call.
    func application(_ application: NSApplication, open urls: [URL]) {
        model.handle(urls)
    }

    // Summr has a single window, so closing it ends the job and the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// The "Verify with Summr" service (right-click menu), declared under NSServices in project.yml.
    @objc func verifyChecksumFiles(
        _ pasteboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls =
            pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []

        let checksumFiles = urls.filter { HashAlgorithm(checksumFile: $0) != nil }
        guard !checksumFiles.isEmpty else {
            error.pointee = "Choose checksum files to verify, such as .md5, .sha256 or .sfv files."
            return
        }

        NSWorkspace.shared.open(
            checksumFiles, withApplicationAt: Bundle.main.bundleURL,
            configuration: NSWorkspace.OpenConfiguration())
    }
}
