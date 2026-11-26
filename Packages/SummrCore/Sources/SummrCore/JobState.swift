/// What a job found to hash, as far as measuring its progress is concerned.
public protocol JobPreparation: Sendable {
    /// In bytes, in item order.
    var itemSizes: [Int] { get }
}

extension [InputScanner.File]: JobPreparation {
    public var itemSizes: [Int] { map(\.size) }
}

extension VerifyJob.Preparation: JobPreparation {
    public var itemSizes: [Int] { items.map(\.size) }
}

extension Par2VerifyJob.Preparation: JobPreparation {
    public var itemSizes: [Int] { items.map(\.size) }
}

/// The state of a job, built up from its events.
public struct JobState<Preparation: JobPreparation, Outcome: Sendable>: Sendable {
    public enum Status: Sendable {
        case waiting
        case running(bytesRead: Int)
        case finished(Outcome)
    }

    /// What the job has read to find its items, see `JobEvent.preparing`.
    /// 0 of 0 for jobs that don't report it.
    public private(set) var preparationBytesRead = 0
    public private(set) var preparationTotalBytes = 0
    /// Nil until the job has found its items.
    public private(set) var preparation: Preparation?
    /// In item order.
    public private(set) var statuses: [Status] = []
    /// In bytes, in item order.
    public private(set) var sizes: [Int] = []
    public private(set) var finishedCount = 0
    public private(set) var totalBytes = 0
    /// Bytes of finished items plus those read so far of running items, never more than an item's size.
    public private(set) var processedBytes = 0

    public init() {}

    /// Byte-based, unless all items are empty.
    public var fractionCompleted: Double {
        if totalBytes > 0 {
            return Double(processedBytes) / Double(totalBytes)
        }
        if statuses.isEmpty {
            return 0
        }
        return Double(finishedCount) / Double(statuses.count)
    }

    public mutating func apply(_ event: JobEvent<Preparation, Outcome>) {
        switch event {
        case .preparing(let bytesRead, let totalBytes):
            preparationBytesRead = bytesRead
            preparationTotalBytes = totalBytes
        case .prepared(let preparation):
            self.preparation = preparation
            sizes = preparation.itemSizes
            statuses = Array(repeating: .waiting, count: sizes.count)
            totalBytes = sizes.reduce(0, +)
        case .started(let index):
            statuses[index] = .running(bytesRead: 0)
        case .progress(let index, let bytesRead):
            setProcessedBytes(of: index, to: bytesRead)
            statuses[index] = .running(bytesRead: bytesRead)
        case .finished(let index, let outcome):
            setProcessedBytes(of: index, to: sizes[index])
            statuses[index] = .finished(outcome)
            finishedCount += 1
        }
    }

    // Capped at the item's size: a file can grow between scanning and hashing.
    private mutating func setProcessedBytes(of index: Int, to bytes: Int) {
        processedBytes += min(bytes, sizes[index]) - countedBytes(of: index)
    }

    private func countedBytes(of index: Int) -> Int {
        guard case .running(let bytesRead) = statuses[index] else {
            return 0
        }
        return min(bytesRead, sizes[index])
    }
}

extension JobState.Status: Equatable where Outcome: Equatable {}
