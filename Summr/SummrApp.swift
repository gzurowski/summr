import SwiftUI

@main
struct SummrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Summr", id: "main") {
            ReceivedURLsView(model: appDelegate.model)
        }
        .defaultSize(width: 520, height: 420)
    }
}
