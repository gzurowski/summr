import Testing
@testable import SummrCore

struct RemainingTimeEstimatorTests {
    private let start = ContinuousClock.now

    /// Records `processed[i]` at `i` seconds after `start`.
    private func estimator(processed: [Int]) -> RemainingTimeEstimator {
        var estimator = RemainingTimeEstimator()
        for (second, bytes) in processed.enumerated() {
            estimator.record(processedBytes: bytes, at: start + .seconds(second))
        }
        return estimator
    }

    @Test func waitsForTheWarmUp() {
        #expect(RemainingTimeEstimator().remainingTime(totalBytes: 100) == nil)
        #expect(estimator(processed: [0, 10, 20]).remainingTime(totalBytes: 100) == nil)
    }

    @Test func extrapolatesTheSpeed() {
        let estimator = estimator(processed: [0, 10, 20, 30, 40])
        #expect(estimator.remainingTime(totalBytes: 100) == .seconds(6))
    }

    @Test func followsTheRecentSpeed() {
        // 20 seconds at 10 bytes per second, then 10 seconds at 20.
        let slow = (0...20).map { $0 * 10 }
        let fast = (1...10).map { 200 + $0 * 20 }
        let estimator = estimator(processed: slow + fast)
        #expect(estimator.remainingTime(totalBytes: 1000) == .seconds(30))
    }

    @Test func hasNoEstimateWhileStalled() {
        let estimator = estimator(processed: [0, 10] + Array(repeating: 10, count: 11))
        #expect(estimator.remainingTime(totalBytes: 100) == nil)
    }
}
