import AppKit
import SummrCore
import SwiftUI

/// One file of a job: a status symbol, its name, and its progress, digest or problem.
struct JobRow: View {
    enum Status {
        case waiting
        case running(fraction: Double)
        case passed, mismatch, missing, unreadable
    }

    let name: String
    let path: String
    let status: Status
    var detail: String?
    /// For digests.
    var isMonospaced = false
    /// Shows a copy button for this text, the digest of a hashed file.
    var copyableText: String?

    var body: some View {
        HStack(spacing: 8) {
            symbol
                .frame(width: 16)
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(path)
            Spacer(minLength: 12)
            trailing
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .waiting:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary).accessibilityLabel("Waiting")
        case .running:
            ProgressView().controlSize(.mini).accessibilityLabel("Hashing")
        case .passed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done")
        case .mismatch:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Mismatch")
        case .missing:
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Missing")
        case .unreadable:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Unreadable")
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if case .running(let fraction) = status {
            ProgressView(value: fraction)
                .frame(width: 80)
            Text(fraction, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        } else if let detail {
            Text(detail)
                .font(isMonospaced ? .body.monospaced() : .body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        if let copyableText {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyableText, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .accessibilityLabel("Copy Hash")
            }
            .buttonStyle(.borderless)
            .help("Copy Hash")
        }
    }
}

extension JobRow {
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
        path = item.url.path(percentEncoded: false)
        switch status {
        case .running(let bytesRead) where isRunning:
            self.status = .running(fraction: Self.fraction(bytesRead, of: item.size))
        case .waiting, .running:
            self.status = .waiting
        case .finished(.match):
            self.status = .passed
        case .finished(.mismatch):
            self.status = .mismatch
            detail = "mismatch"
        case .finished(.missing):
            self.status = .missing
            detail = "missing"
        case .finished(.unreadable(let reason)):
            self.status = .unreadable
            detail = reason
        }
    }

    init(file: InputScanner.File, status: CreateJob.State.Status, isRunning: Bool) {
        name = file.url.lastPathComponent
        path = file.url.path(percentEncoded: false)
        switch status {
        case .running(let bytesRead) where isRunning:
            self.status = .running(fraction: Self.fraction(bytesRead, of: file.size))
        case .waiting, .running:
            self.status = .waiting
        case .finished(.hashed(let digest)):
            self.status = .passed
            detail = digest
            isMonospaced = true
            copyableText = digest
        case .finished(.unreadable(let reason)):
            self.status = .unreadable
            detail = reason
        }
    }
}
