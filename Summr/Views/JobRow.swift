import AppKit
import SummrCore
import SwiftUI

/// One file of a job: a status symbol, its name, and its progress, digest or problem.
struct JobRow: View {
    enum Status {
        case waiting
        case running(fraction: Double)
        case matched, hashed, mismatch, missing, unreadable
    }

    let name: String
    let url: URL
    let status: Status
    var detail: String?
    /// For digests.
    var isMonospaced = false
    /// Shows a copy button for this text, the digest of a hashed file.
    var copyableText: String?

    /// Swaps the copy button's symbol for a checkmark briefly after copying.
    @State private var didCopy = false

    var body: some View {
        HStack(spacing: 8) {
            symbol
                .frame(width: 16)
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(url.path(percentEncoded: false))
            Spacer(minLength: 12)
            trailing
        }
        // One element per row, so VoiceOver reads the name and status together.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(statusDescription)
        .accessibilityActions {
            if exists {
                Button("Show in Finder") { Self.showInFinder([url]) }
            }
            if copyableText != nil {
                Button("Copy Hash", action: copy)
            }
        }
    }

    private var exists: Bool {
        if case .missing = status { false } else { true }
    }

    private var statusDescription: String {
        switch status {
        case .waiting: "Waiting"
        case .running(let fraction): "Hashing, \(fraction.formatted(.progressPercent))"
        case .matched: "Match"
        case .hashed: "Hashed"
        case .mismatch: "Mismatch"
        case .missing: "Missing"
        case .unreadable: ["Unreadable", detail].compactMap { $0 }.joined(separator: ", ")
        }
    }

    private func copy() {
        guard let copyableText else {
            return
        }
        Self.copyToPasteboard(copyableText)
        didCopy = true
        // The row hides its children from VoiceOver, so the symbol swap goes unnoticed there.
        AccessibilityNotification.Announcement("Hash copied").post()
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .waiting:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.mini)
        case .matched, .hashed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .mismatch:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .missing:
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        case .unreadable:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if case .running(let fraction) = status {
            ProgressView(value: fraction)
                .frame(width: 80)
        } else if let detail {
            Text(detail)
                .font(isMonospaced ? .body.monospaced() : .body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        if copyableText != nil {
            Button(action: copy) {
                // Sized by the copy symbol, so the shorter checkmark doesn't shrink the row.
                Image(systemName: "doc.on.doc")
                    .hidden()
                    .overlay {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace, options: .speed(2)))
                    }
            }
            .buttonStyle(.borderless)
            .help("Copy Hash")
            .task(id: didCopy) {
                guard didCopy else {
                    return
                }
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
        }
    }
}

extension JobRow {
    /// The context menu for the right-clicked rows: all selected rows if the clicked one is selected.
    @ViewBuilder
    static func menu(for rows: [JobRow]) -> some View {
        let urls = rows.filter(\.exists).map(\.url)
        if !rows.isEmpty {
            Button("Show in Finder") { showInFinder(urls) }
                .disabled(urls.isEmpty)
        }
        if rows.count == 1, let hash = rows[0].copyableText {
            Button("Copy Hash") { copyToPasteboard(hash) }
        }
    }

    private static func showInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private static func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    /// Bytes read of `size`, so a row's bar fills from its own file.
    private static func fraction(_ bytesRead: Int, of size: Int) -> Double {
        guard size > 0 else {
            return 0
        }
        return min(1, Double(bytesRead) / Double(size))
    }

    /// `isRunning` is false once the job has stopped, so files it was hashing show as waiting.
    init(item: VerifyJob.Item, status: VerifyJob.State.Status, isRunning: Bool) {
        name = item.path
        url = item.url
        switch status {
        case .running(let bytesRead) where isRunning:
            self.status = .running(fraction: Self.fraction(bytesRead, of: item.size))
        case .waiting, .running:
            self.status = .waiting
        case .finished(.match):
            self.status = .matched
        case .finished(.mismatch):
            self.status = .mismatch
            detail = "mismatch"
        case .finished(.missing):
            self.status = .missing
            detail = "missing"
        case .finished(.unreadable(let error)):
            self.status = .unreadable
            detail = error.reason
        }
    }

    init(file: InputScanner.File, status: CreateJob.State.Status, isRunning: Bool) {
        name = file.url.lastPathComponent
        url = file.url
        switch status {
        case .running(let bytesRead) where isRunning:
            self.status = .running(fraction: Self.fraction(bytesRead, of: file.size))
        case .waiting, .running:
            self.status = .waiting
        case .finished(.hashed(let digest)):
            self.status = .hashed
            detail = digest
            isMonospaced = true
            copyableText = digest
        case .finished(.unreadable(let error)):
            self.status = .unreadable
            detail = error.reason
        }
    }
}
