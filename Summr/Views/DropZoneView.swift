import SummrCore
import SwiftUI

/// Allows the user to drop files or choose them via a file picker.
struct DropZoneView: View {
    let algorithm: HashAlgorithm
    let isTargeted: Bool
    let chooseFiles: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.document")
                .font(.system(size: 40))
                .foregroundStyle(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(spacing: 2) {
                Text("Drop files to create \(algorithm.name) checksums")
                Text("or a checksum file to verify")
            }
            .foregroundStyle(.secondary)
            Button("Choose Files…", action: chooseFiles)
                .padding(.top, 8)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
