import AppKit
import Observation
import SummrCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppModel {
    enum Job {
        case verify(checksumFiles: [URL], VerifyJob.State)
        case par2(par2File: URL, Par2VerifyJob.State)
        case create(inputs: [URL], CreateJob.State)
    }

    enum Phase {
        case running, finished, stopped
    }

    /// Keeps jobs with thousands of files from flooding the main thread.
    private static let publishInterval: Duration = .milliseconds(100)
    private static let algorithmKey = "algorithm"

    /// The algorithm of new checksum files, remembered across launches.
    /// Changing it hashes the files of the current create job again.
    var algorithm =
        UserDefaults.standard.string(forKey: algorithmKey).flatMap(
            HashAlgorithm.init(fileExtension:)) ?? .md5
    {
        didSet {
            guard algorithm != oldValue else {
                return
            }
            UserDefaults.standard.set(algorithm.fileExtension, forKey: Self.algorithmKey)
            guard case .create(let inputs, _) = job else {
                return
            }
            start(inputs)
        }
    }

    let settings = AppSettings()

    /// Nil until the first input arrives.
    private(set) var job: Job?
    private(set) var phase = Phase.finished
    /// Set while a job runs, once its speed is known.
    private(set) var remainingTime: Duration?
    /// Input that arrived during a run, waiting for the user to confirm replacing the job.
    var pendingURLs: [URL]?
    /// Shows the file picker; set by the Choose Files button and File ▸ Open.
    var isChoosingFiles = false
    /// Indices of the selected rows of the current job.
    var selectedRows: Set<Int> = []

    private var task: Task<Void, Never>?
    /// Identifies the current job, so a replaced job's task can't publish over its successor
    /// and its table starts afresh.
    private(set) var generation = 0

    var title: String {
        if case .par2(let par2File, _) = job {
            return par2File.lastPathComponent
        }
        guard case .verify(let checksumFiles, _) = job, let first = checksumFiles.first else {
            return "Summr"
        }
        if checksumFiles.count > 1 {
            return "\(first.lastPathComponent) and \(checksumFiles.count - 1) more"
        }
        return first.lastPathComponent
    }

    var isVerifying: Bool {
        switch job {
        case .verify, .par2: true
        case .create, nil: false
        }
    }

    var isVerifyingPar2: Bool {
        if case .par2 = job { true } else { false }
    }

    /// The algorithm of what the window shows: the checksum files' while verifying, nil if they
    /// use several or it's a PAR2 recovery set, and otherwise the algorithm of new checksum files.
    var shownAlgorithm: HashAlgorithm? {
        if isVerifyingPar2 {
            return nil
        }
        guard case .verify(let checksumFiles, _) = job else {
            return algorithm
        }
        let algorithms = Set(
            checksumFiles.compactMap { HashAlgorithm(checksumFile: $0) })
        return algorithms.count == 1 ? algorithms.first : nil
    }

    /// Entry point for all input: Finder, the Dock icon, the window and the file picker.
    func handle(_ urls: [URL]) {
        guard !urls.isEmpty else {
            return
        }
        if phase == .running {
            pendingURLs = urls
            return
        }
        start(urls)
    }

    func replaceRunningJob() {
        guard let urls = pendingURLs else {
            return
        }
        pendingURLs = nil
        start(urls)
    }

    var canSave: Bool {
        phase == .finished && !hashedFiles.isEmpty
    }

    private var hashedFiles: [ChecksumExport.HashedFile] {
        guard case .create(_, let state) = job else {
            return []
        }
        return state.hashedFiles
    }

    /// Asks where to save the hashed files' checksums, defaulting to the folder that contains them all.
    func save() async {
        let files = hashedFiles
        guard canSave else {
            return
        }
        let panel = NSSavePanel()
        panel.directoryURL = ChecksumExport.defaultFolder(for: files.map(\.url))
        panel.nameFieldStringValue = ChecksumExport.defaultFileName(
            for: files.map(\.url), algorithm: algorithm)
        panel.allowedContentTypes = [UTType(filenameExtension: algorithm.fileExtension)].compactMap
        { $0 }
        panel.canCreateDirectories = true
        let saveOptions = NSHostingView(rootView: SaveOptionsView(settings: settings))
        saveOptions.frame.size = saveOptions.fittingSize
        panel.accessoryView = saveOptions
        let response =
            if let window = NSApp.keyWindow {
                await panel.beginSheetModal(for: window)
            } else {
                panel.runModal()
            }
        guard response == .OK, let url = panel.url else {
            return
        }

        let list = ChecksumExport.list(
            files, savedIn: url.deletingLastPathComponent(), algorithm: algorithm)
        var options = settings.writeOptions(for: algorithm)
        options.platform = settings.savePlatform
        let text = ChecksumFormat.serialize(
            list, options: options, comment: settings.comment(for: algorithm))
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// The selected hashed files as checksum lines in the line style and letter case of saved files,
    /// with paths relative to the folder that contains them all. Nil if none of the selected files is hashed.
    var selectedChecksumLines: String? {
        guard case .create(_, let state) = job else {
            return nil
        }
        let files = state.hashedFiles(at: selectedRows.filter(state.statuses.indices.contains))
        guard !files.isEmpty else {
            return nil
        }
        let folder = ChecksumExport.defaultFolder(for: files.map(\.url))
        let list = ChecksumExport.list(files, savedIn: folder, algorithm: algorithm)
        let options = settings.writeOptions(for: algorithm)
        return String(ChecksumFormat.serialize(list, options: options).dropLast())
    }

    func stop() {
        guard phase == .running else {
            return
        }
        task?.cancel()
        phase = .stopped
    }

    /// Only checksum files start a verify job, and only .par2 files a PAR2 job, which verifies the
    /// set of the first; anything else starts a create job for everything given.
    private func start(_ urls: [URL]) {
        task?.cancel()
        generation += 1
        let generation = generation
        phase = .running
        remainingTime = nil
        selectedRows = []

        if let par2File = urls.first, urls.allSatisfy(Par2Set.isPar2File) {
            job = .par2(par2File: par2File, Par2VerifyJob.State())
            let events = Par2VerifyJob.events(for: par2File, parallelism: settings.parallelism)
            task = Task {
                await run(events, generation: generation) {
                    self.job = .par2(par2File: par2File, $0)
                }
            }
            return
        }
        if urls.allSatisfy({ HashAlgorithm(checksumFile: $0) != nil }) {
            job = .verify(checksumFiles: urls, VerifyJob.State())
            let events = VerifyJob.events(for: urls, parallelism: settings.parallelism)
            task = Task {
                await run(events, generation: generation) {
                    self.job = .verify(checksumFiles: urls, $0)
                }
            }
            return
        }
        job = .create(inputs: urls, CreateJob.State())
        let events = CreateJob.events(
            for: urls, algorithm: algorithm, parallelism: settings.parallelism)
        task = Task {
            await run(events, generation: generation) { self.job = .create(inputs: urls, $0) }
        }
    }

    /// Applies the job's events to a local state and publishes it, with the time left, at most
    /// every `publishInterval`.
    private func run<Preparation, Outcome>(
        _ events: AsyncStream<JobEvent<Preparation, Outcome>>, generation: Int,
        publish: (JobState<Preparation, Outcome>) -> Void
    ) async {
        var state = JobState<Preparation, Outcome>()
        var estimator = RemainingTimeEstimator()
        var lastPublish = ContinuousClock.now
        for await event in events {
            state.apply(event)
            let now = ContinuousClock.now
            guard generation == self.generation, now - lastPublish >= Self.publishInterval else {
                continue
            }
            lastPublish = now
            // Not while looking for files, which would count as a slow start.
            if state.preparation != nil {
                estimator.record(processedBytes: state.processedBytes, at: now)
            }
            remainingTime = estimator.remainingTime(totalBytes: state.totalBytes)
            publish(state)
        }

        guard generation == self.generation else {
            return
        }
        publish(state)
        if !Task.isCancelled {
            phase = .finished
        }
    }
}
