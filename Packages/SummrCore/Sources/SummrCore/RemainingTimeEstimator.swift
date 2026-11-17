/// Estimates how long a job has left from how fast it processed bytes lately.
public struct RemainingTimeEstimator: Sendable {
    /// Long enough to even out bursts, short enough to follow a change in speed, such as from
    /// cached files to a slow disk.
    static let window: Duration = .seconds(10)
    /// The first seconds are too short to judge the speed.
    static let warmUp: Duration = .seconds(3)

    /// Oldest first, spanning the whole window once there's enough history.
    private var samples: [(time: ContinuousClock.Instant, bytes: Int)] = []

    public init() {}

    public mutating func record(processedBytes: Int, at time: ContinuousClock.Instant) {
        samples.append((time, processedBytes))
        // Keeps the newest sample from before the window, so the samples cover all of it.
        while samples.count > 1, samples[1].time <= time - Self.window {
            samples.removeFirst()
        }
    }

    /// Nil during the warm-up and while nothing gets processed.
    public func remainingTime(totalBytes: Int) -> Duration? {
        guard let first = samples.first, let last = samples.last, last.time - first.time >= Self.warmUp else {
            return nil
        }
        let bytes = last.bytes - first.bytes
        guard bytes > 0 else {
            return nil
        }
        return (last.time - first.time) * (Double(totalBytes - last.bytes) / Double(bytes))
    }
}
