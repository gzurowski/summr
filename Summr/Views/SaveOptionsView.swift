import SummrCore
import SwiftUI

/// Below the save panel's file browser.
struct SaveOptionsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Picker("Compatible with:", selection: $settings.savePlatform) {
            ForEach(ChecksumFormat.Platform.allCases, id: \.self) { platform in
                Text(platform.name).tag(platform)
            }
        }
        .fixedSize()
        .padding()
    }
}

extension ChecksumFormat.Platform {
    /// As shown in the save panel.
    var name: String {
        switch self {
        case .unix: "Unix (LF, /)"
        case .windows: #"Windows (CRLF, \)"#
        }
    }
}
