import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    /// The URLs of the latest open action. Temporary until step 5 replaces it with the job state.
    private(set) var receivedURLs: [URL] = []

    /// Entry point for all input: Finder, the Dock icon and, later, the window and the Open panel.
    func handle(_ urls: [URL]) {
        receivedURLs = urls
    }
}
