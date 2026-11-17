import SwiftUI

@main
struct SummrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Summr", id: "main") {
            JobView(model: appDelegate.model)
        }
        .defaultSize(width: 520, height: 420)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    appDelegate.model.isChoosingFiles = true
                }
                .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save .md5…") {
                    Task { await appDelegate.model.save() }
                }
                .keyboardShortcut("s")
                .disabled(!appDelegate.model.canSave)
            }
        }
    }
}
