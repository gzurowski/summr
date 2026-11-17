import SummrCore
import SwiftUI

/// What the header says about a job: progress while it runs, then the verdict.
struct Summary {
    enum Verdict {
        case passed, failed, empty, stopped
    }

    /// Nil while the job runs.
    var verdict: Verdict?
    var title: String
    var details: [String] = []
    /// Set while the job runs.
    var progress: Double?
    /// Under the progress bar: the bytes processed and, once known, the time left.
    var progressDetail: String?
    /// While the job looks for what to hash, before there's a total to measure progress against.
    var isPreparing = false
    /// macOS privacy settings kept Summr from reading some files.
    var isAccessBlocked = false
}

struct SummaryHeader: View {
    let summary: Summary
    let stop: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let verdict = summary.verdict {
                verdictSymbol(verdict)
                    .font(.title2)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title)
                    .font(.headline)
                ForEach(summary.details, id: \.self) { detail in
                    Text(detail)
                        .foregroundStyle(.secondary)
                }
                if let progress = summary.progress {
                    HStack(spacing: 12) {
                        ProgressView(value: progress)
                        // Takes its space while preparing too, so the bar doesn't shrink when it appears.
                        PercentLabel(fraction: progress)
                            .opacity(summary.isPreparing ? 0 : 1)
                        Button("Stop", action: stop)
                    }
                    // Takes its line while preparing too, so the rows don't move down when it appears.
                    Text(summary.progressDetail ?? " ")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if summary.isAccessBlocked {
                    privacyHint
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
    }

    private var privacyHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                "macOS blocked access to some files. Allow Summr under Files and Folders, then open them again.",
                systemImage: "lock.fill")
            Button("Open Privacy Settings") {
                NSWorkspace.shared.open(Self.filesAndFoldersSettings)
            }
        }
    }

    private static let filesAndFoldersSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    @ViewBuilder
    private func verdictSymbol(_ verdict: Summary.Verdict) -> some View {
        switch verdict {
        case .passed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(
                "Passed")
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel(
                "Failed")
        case .empty:
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.secondary)
                .accessibilityLabel("Empty")
        case .stopped:
            Image(systemName: "stop.circle.fill").foregroundStyle(.secondary).accessibilityLabel(
                "Stopped")
        }
    }
}

extension Summary {
    static func verify(_ state: VerifyJob.State, phase: AppModel.Phase, remainingTime: Duration?)
        -> Summary
    {
        let count = state.statuses.count
        let tally = VerifyJob.tally(state)
        var details: [String] = []
        let breakdown = [
            counted(tally.mismatched, "mismatch", "mismatches"),
            counted(tally.missing, "missing", "missing"),
            counted(tally.unreadable, "unreadable", "unreadable"),
        ].compactMap { $0 }
        if !breakdown.isEmpty {
            details.append(breakdown.joined(separator: ", "))
        }
        let checksumFiles = state.preparation?.checksumFiles ?? []
        let unreadableLines = checksumFiles.map(\.unreadableLines.count).reduce(0, +)
        if unreadableLines > 0 {
            details.append("\(lines(unreadableLines)) couldn't be read")
        }
        for file in checksumFiles {
            guard let failure = file.failure else {
                continue
            }
            details.append("\(file.url.lastPathComponent): \(failure.reason)")
        }

        var summary: Summary =
            switch phase {
            case .running where state.preparation == nil:
                Summary(title: "Reading checksums…", progress: 0, isPreparing: true)
            case .running:
                Summary(
                    title: "\(state.finishedCount) of \(files(count)) checked", details: details,
                    progress: state.fractionCompleted,
                    progressDetail: progressDetail(
                        state.processedBytes, of: state.totalBytes, remainingTime: remainingTime))
            case .stopped:
                Summary(
                    verdict: .stopped,
                    title: "Stopped after \(state.finishedCount) of \(files(count))",
                    details: details)
            case .finished where count == 0:
                Summary(verdict: .empty, title: "No checksums found", details: details)
            case .finished where tally.failed == 0:
                Summary(
                    verdict: .passed,
                    title: count == 1 ? "The file matches" : "All \(count) files match",
                    details: details)
            case .finished:
                Summary(
                    verdict: .failed, title: "\(tally.failed) of \(files(count)) failed",
                    details: details)
            }
        summary.isAccessBlocked =
            state.statuses.contains(where: isBlockedByPrivacySettings)
            || checksumFiles.contains { $0.failure?.isBlockedByPrivacySettings == true }
        return summary
    }

    static func create(_ state: CreateJob.State, phase: AppModel.Phase, remainingTime: Duration?)
        -> Summary
    {
        let count = state.statuses.count
        let unreadable = state.statuses.filter {
            if case .finished(.unreadable) = $0 { true } else { false }
        }.count
        let details = [counted(unreadable, "unreadable", "unreadable")].compactMap { $0 }

        var summary: Summary =
            switch phase {
            case .running where state.preparation == nil:
                Summary(title: "Looking for files…", progress: 0, isPreparing: true)
            case .running:
                Summary(
                    title: "\(state.finishedCount) of \(files(count)) hashed", details: details,
                    progress: state.fractionCompleted,
                    progressDetail: progressDetail(
                        state.processedBytes, of: state.totalBytes, remainingTime: remainingTime))
            case .stopped:
                Summary(
                    verdict: .stopped,
                    title: "Stopped after \(state.finishedCount) of \(files(count))",
                    details: details)
            case .finished where count == 0:
                Summary(verdict: .empty, title: "No files found")
            case .finished where unreadable == 0:
                Summary(verdict: .passed, title: "\(files(count)) hashed")
            case .finished:
                Summary(
                    verdict: .failed, title: "\(count - unreadable) of \(files(count)) hashed",
                    details: details)
            }
        summary.isAccessBlocked = state.statuses.contains(where: isBlockedByPrivacySettings)
        return summary
    }

    private static func isBlockedByPrivacySettings(_ status: VerifyJob.State.Status) -> Bool {
        guard case .finished(.unreadable(let error)) = status else {
            return false
        }
        return error.isBlockedByPrivacySettings
    }

    private static func isBlockedByPrivacySettings(_ status: CreateJob.State.Status) -> Bool {
        guard case .finished(.unreadable(let error)) = status else {
            return false
        }
        return error.isBlockedByPrivacySettings
    }

    /// Generates a human-readable progress detail string.
    /// For example, "1.2 GB of 5.4 GB – About 2 minutes remaining".
    private static func progressDetail(
        _ processedBytes: Int, of totalBytes: Int, remainingTime: Duration?
    ) -> String {
        let bytes = "\(byteCount(processedBytes)) of \(byteCount(totalBytes))"
        guard let remainingTime else {
            return bytes
        }
        let time = coarse(remainingTime).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
        return "\(bytes) – About \(time) remaining"
    }

    /// Zero-padded as in Finder, such as "1.00 GB", so the text keeps its width while it counts up.
    private static func byteCount(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytes))
    }

    /// Steps of 5 seconds below a minute, whole minutes above, so the estimate doesn't flicker.
    private static func coarse(_ duration: Duration) -> Duration {
        let seconds = duration / .seconds(1)
        if seconds < 60 {
            return .seconds(max(5, (seconds / 5).rounded(.up) * 5))
        }
        return .seconds((seconds / 60).rounded() * 60)
    }

    private static func files(_ count: Int) -> String {
        count == 1 ? "1 file" : "\(count) files"
    }

    private static func lines(_ count: Int) -> String {
        count == 1 ? "1 line" : "\(count) lines"
    }

    /// "2 mismatches", or nil for none.
    private static func counted(_ count: Int, _ singular: String, _ plural: String) -> String? {
        guard count > 0 else {
            return nil
        }
        return "\(count) \(count == 1 ? singular : plural)"
    }
}
