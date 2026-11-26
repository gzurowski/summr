import SummrCore
import SwiftUI

/// Shows the algorithm of what the window shows, and chooses the algorithm of new checksum files.
/// While verifying, the checksum files decide, so it can't be changed.
struct AlgorithmPicker: View {
    let model: AppModel

    var body: some View {
        let picker = Picker("Algorithm", selection: selection) {
            ForEach(HashAlgorithm.allCases, id: \.self) { option in
                Text(option.name).tag(Optional(option))
            }
            if model.shownAlgorithm == nil {
                Text(model.isVerifyingPar2 ? "PAR2" : "Mixed").tag(HashAlgorithm?.none)
            }
        }
        if model.isVerifying {
            // SwiftUI can leave the keyboard focus on a disabled control, which then shows a focus ring.
            picker
                .disabled(true)
                .focusable(false)
                .help(model.isVerifyingPar2 ? "Set by the recovery set" : "Set by the checksum file")
        } else {
            picker
                .help("Algorithm for new checksum files")
        }
    }

    private var selection: Binding<HashAlgorithm?> {
        Binding {
            model.shownAlgorithm
        } set: { algorithm in
            guard let algorithm else {
                return
            }
            model.algorithm = algorithm
        }
    }
}

extension HashAlgorithm {
    /// As shown in the window, such as "Drop files to create MD5 checksums".
    var name: String {
        switch self {
        case .md5: "MD5"
        case .sha1: "SHA-1"
        case .sha256: "SHA-256"
        case .sha512: "SHA-512"
        case .crc32: "SFV"
        }
    }
}
