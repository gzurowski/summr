import SummrCore
import SwiftUI

@main
struct SummrApp: App {
    var body: some Scene {
        Window("Summr", id: "main") {
            Text(Placeholder.text)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .defaultSize(width: 520, height: 420)
    }
}
