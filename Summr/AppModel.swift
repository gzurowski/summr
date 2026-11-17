import Foundation
import Observation
import SummrCore

@MainActor
@Observable
final class AppModel {
    enum Job {
        case verify(checksumFiles: [URL], VerifyJob.State)
        case create(CreateJob.State)
    }

    enum Phase {
        case running, finished, stopped
    }

    /// Keeps jobs with thousands of files from flooding the main thread.
    private static let publishInterval: Duration = .milliseconds(100)

    /// Nil until the first input arrives.
    private(set) var job: Job?
    private(set) var phase = Phase.finished
    /// Input that arrived during a run, waiting for the user to confirm replacing the job.
    var pendingURLs: [URL]?
    /// Shows the file picker; set by the Choose Files button and File ▸ Open.
    var isChoosingFiles = false

    private var task: Task<Void, Never>?
    /// Identifies the current job, so a replaced job's task can't publish over its successor.
    private var generation = 0

    var title: String {
        guard case .verify(let checksumFiles, _) = job, let first = checksumFiles.first else {
            return "Summr"
        }
        if checksumFiles.count > 1 {
            return "\(first.lastPathComponent) and \(checksumFiles.count - 1) more"
        }
        return first.lastPathComponent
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

    func stop() {
        guard phase == .running else {
            return
        }
        task?.cancel()
        phase = .stopped
    }

    /// Only `.md5` files start a verify job; anything else starts a create job for everything given.
    private func start(_ urls: [URL]) {
        task?.cancel()
        generation += 1
        let generation = generation
        let algorithm = HashAlgorithm.md5
        phase = .running

        if urls.allSatisfy({ $0.pathExtension.lowercased() == algorithm.fileExtension }) {
            job = .verify(checksumFiles: urls, VerifyJob.State())
            let events = VerifyJob.events(for: urls, algorithm: algorithm)
            task = Task {
                await run(events, generation: generation) { self.job = .verify(checksumFiles: urls, $0) }
            }
            return
        }
        job = .create(CreateJob.State())
        let events = CreateJob.events(for: urls, algorithm: algorithm)
        task = Task {
            await run(events, generation: generation) { self.job = .create($0) }
        }
    }

    /// Applies the job's events to a local state and publishes it at most every `publishInterval`.
    private func run<Preparation, Outcome>(
        _ events: AsyncStream<JobEvent<Preparation, Outcome>>, generation: Int,
        publish: (JobState<Preparation, Outcome>) -> Void
    ) async {
        var state = JobState<Preparation, Outcome>()
        var lastPublish = ContinuousClock.now
        for await event in events {
            state.apply(event)
            let now = ContinuousClock.now
            guard generation == self.generation, now - lastPublish >= Self.publishInterval else {
                continue
            }
            lastPublish = now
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
