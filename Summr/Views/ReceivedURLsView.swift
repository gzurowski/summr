import SwiftUI

/// Temporary view that lists what Finder or the Dock delivered.
struct ReceivedURLsView: View {
    let model: AppModel

    var body: some View {
        if model.receivedURLs.isEmpty {
            Text("Open a file or drop it on the Dock icon")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(model.receivedURLs, id: \.self) { url in
                Text(url.path(percentEncoded: false))
                    .textSelection(.enabled)
            }
        }
    }
}
