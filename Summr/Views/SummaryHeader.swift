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
    /// While the job looks for what to hash, or reads what it needs first. The bar is grey and
    /// without a percentage then, so it doesn't look like going back when the hashing starts over.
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
                            .tint(summary.isPreparing ? .gray : nil)
                            // A new bar once preparing is done, rather than one animating back.
                            .id(summary.isPreparing)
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

    static func par2(
        _ state: Par2VerifyJob.State, par2File: URL, phase: AppModel.Phase, remainingTime: Duration?
    ) -> Summary {
        let count = state.statuses.count
        let tally = Par2VerifyJob.tally(state)
        let unknownFiles = state.preparation?.set?.unknownFiles.count ?? 0
        let failed = tally.failed + unknownFiles
        var details: [String] = []
        let breakdown = [
            counted(tally.damaged, "damaged", "damaged"),
            counted(tally.missing, "missing", "missing"),
            counted(tally.unreadable, "unreadable", "unreadable"),
        ].compactMap { $0 }
        if !breakdown.isEmpty {
            details.append(breakdown.joined(separator: ", "))
        }
        if unknownFiles > 0 {
            details.append("\(files(unknownFiles)) couldn't be checked: the set's details are damaged")
        }
        // "No PAR2 recovery set found" comes without a code, and would repeat the title.
        if let failure = state.preparation?.failure, failure.code != nil {
            details.append("\(par2File.lastPathComponent): \(failure.reason)")
        }
        if phase == .finished, failed > 0 {
            details.append(repairDetail(tally))
        }

        var summary: Summary =
            switch phase {
            case .running where state.preparation == nil:
                readingSummary(state)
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
            case .finished where state.preparation?.set == nil:
                Summary(verdict: .empty, title: "No recovery set found", details: details)
            case .finished where count + unknownFiles == 0:
                Summary(verdict: .empty, title: "No files in the recovery set")
            case .finished where failed == 0:
                Summary(
                    verdict: .passed,
                    title: count == 1 ? "The file is intact" : "All \(count) files are intact")
            case .finished:
                Summary(
                    verdict: .failed, title: "\(failed) of \(files(count + unknownFiles)) failed",
                    details: details)
            }
        summary.isAccessBlocked =
            state.statuses.contains(where: isBlockedByPrivacySettings)
            || state.preparation?.failure?.isBlockedByPrivacySettings == true
        return summary
    }

    /// Reading the .par2 files, which reports its progress once it knows their size.
    private static func readingSummary(_ state: Par2VerifyJob.State) -> Summary {
        let totalBytes = state.preparationTotalBytes
        guard totalBytes > 0 else {
            return Summary(title: "Reading recovery set…", progress: 0, isPreparing: true)
        }
        let bytesRead = state.preparationBytesRead
        return Summary(
            title: "Reading recovery set…", progress: Double(bytesRead) / Double(totalBytes),
            progressDetail: progressDetail(bytesRead, of: totalBytes, remainingTime: nil),
            isPreparing: true)
    }

    /// Whether the set's recovery blocks suffice to repair its failed files. PAR2 tools say
    /// "blocks" where the specification says "slices".
    private static func repairDetail(_ tally: Par2VerifyJob.Tally) -> String {
        if tally.hasUnknownRecoverableFiles {
            return "Repair needs the details of every file in the set"
        }
        if tally.unrecoverable > 0 {
            return "\(files(tally.unrecoverable)) can't be repaired: the set only verifies them"
        }
        // Such as for a file with only extra data at its end.
        if tally.neededSlices == 0 {
            return "Repair needs no recovery blocks"
        }
        if tally.hasEnoughRecoverySlices {
            return "Repair needs \(tally.neededSlices) of \(blocks(tally.recoverySlices))"
        }
        let available = tally.recoverySlices == 0 ? "none" : "only \(tally.recoverySlices)"
        return "Repair needs \(blocks(tally.neededSlices)), but the set has \(available)"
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

    private static func isBlockedByPrivacySettings(_ status: Par2VerifyJob.State.Status) -> Bool {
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

    private static func blocks(_ count: Int) -> String {
        count == 1 ? "1 recovery block" : "\(count) recovery blocks"
    }

    /// "2 mismatches", or nil for none.
    private static func counted(_ count: Int, _ singular: String, _ plural: String) -> String? {
        guard count > 0 else {
            return nil
        }
        return "\(count) \(count == 1 ? singular : plural)"
    }
}
