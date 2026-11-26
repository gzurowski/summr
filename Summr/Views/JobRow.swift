import AppKit
import SummrCore
import SwiftUI

/// One file of a job: a status, its name, and its progress, digest or problem.
struct JobRow: Identifiable {
    enum Status {
        case waiting
        case running(fraction: Double)
        case matched, intact, hashed, mismatch, damaged, missing, unreadable

        /// Sorts problems first, then finished files, then those still to come.
        var rank: Int {
            switch self {
            case .mismatch, .damaged: 0
            case .missing: 1
            case .unreadable: 2
            case .matched, .intact, .hashed: 3
            case .running: 4
            case .waiting: 5
            }
        }
    }

    /// The file's index in the job.
    let id: Int
    let name: String
    let url: URL
    let status: Status
    var detail: String?
    /// For digests.
    var isMonospaced = false
    /// Shows a copy button for this text, the digest of a hashed file.
    var copyableText: String?

    var statusRank: Int { status.rank }

    fileprivate var exists: Bool {
        if case .missing = status { false } else { true }
    }

    fileprivate var statusDescription: String {
        switch status {
        case .waiting: "Waiting"
        case .running(let fraction): "Hashing, \(fraction.formatted(.progressPercent))"
        case .matched: "Match"
        case .intact: "Intact"
        case .hashed: "Hashed"
        case .mismatch: "Mismatch"
        case .damaged: detail ?? "Damaged"
        case .missing: "Missing"
        case .unreadable: ["Unreadable", detail].compactMap { $0 }.joined(separator: ", ")
        }
    }
}

extension JobRow {
    struct NameCell: View {
        let row: JobRow

        var body: some View {
            HStack(spacing: 8) {
                symbol
                    .frame(width: 16)
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.url.path(percentEncoded: false))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.name)
            .accessibilityValue(row.statusDescription)
            .accessibilityActions {
                if row.exists {
                    Button("Show in Finder") { JobRow.showInFinder([row.url]) }
                }
                if let hash = row.copyableText {
                    Button("Copy Hash") { JobRow.copyHash(hash) }
                }
            }
        }

        @ViewBuilder
        private var symbol: some View {
            switch row.status {
            case .waiting:
                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
            case .running:
                ProgressView().controlSize(.mini)
            case .matched, .intact, .hashed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .mismatch, .damaged:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .missing:
                Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
            case .unreadable:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    /// The result column: the progress, digest or problem.
    struct ResultCell: View {
        let row: JobRow

        /// Swaps the copy button's symbol for a checkmark briefly after copying.
        @State private var didCopy = false

        var body: some View {
            HStack(spacing: 8) {
                if case .running(let fraction) = row.status {
                    ProgressView(value: fraction)
                        .frame(width: 80)
                } else if let detail = row.detail {
                    Text(detail)
                        .font(row.isMonospaced ? .body.monospaced() : .body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let hash = row.copyableText {
                    copyButton(hash)
                }
            }
        }

        private func copyButton(_ hash: String) -> some View {
            Button {
                JobRow.copyHash(hash)
                didCopy = true
            } label: {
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
            .accessibilityLabel("Copy Hash")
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

    private static func copyHash(_ hash: String) {
        copyToPasteboard(hash)
        // VoiceOver doesn't notice the copy button's symbol swap.
        AccessibilityNotification.Announcement("Hash copied").post()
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
    init(index: Int, item: VerifyJob.Item, status: VerifyJob.State.Status, isRunning: Bool) {
        id = index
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
            detail = "Mismatch"
        case .finished(.missing):
            self.status = .missing
            detail = "Missing"
        case .finished(.unreadable(let error)):
            self.status = .unreadable
            detail = error.reason
        }
    }

    init(index: Int, item: Par2VerifyJob.Item, status: Par2VerifyJob.State.Status, isRunning: Bool) {
        id = index
        name = item.file.name
        url = item.url
        switch status {
        case .running(let bytesRead) where isRunning:
            self.status = .running(fraction: Self.fraction(bytesRead, of: item.size))
        case .waiting, .running:
            self.status = .waiting
        case .finished(.intact):
            self.status = .intact
        case .finished(.damaged(let damagedSlices)):
            self.status = .damaged
            let slices = item.file.slices?.count ?? 0
            detail =
                switch damagedSlices {
                case 0: "Extra data at the end"
                case let damaged? where slices > 1: "\(damaged) of \(slices) blocks damaged"
                default: "Damaged"
                }
        case .finished(.missing):
            self.status = .missing
            detail = "Missing"
        case .finished(.unreadable(let error)):
            self.status = .unreadable
            detail = error.reason
        }
    }

    init(index: Int, file: InputScanner.File, status: CreateJob.State.Status, isRunning: Bool) {
        id = index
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
