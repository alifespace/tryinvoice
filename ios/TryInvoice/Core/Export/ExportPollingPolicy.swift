import Foundation

/// 有上限的指数退避轮询策略；所有数值均有界，避免无限等待或整数溢出。
struct ExportPollingPolicy: Equatable, Sendable {
    var initialDelayNanoseconds: UInt64 = 500_000_000
    var maxDelayNanoseconds: UInt64 = 5_000_000_000
    var backoffMultiplier: Double = 2.0
    var maxAttempts: Int = 20
    var maxDurationSeconds: TimeInterval = 60

    static let defaultPolicy = ExportPollingPolicy()

    /// `attempt` 从 1 开始；非法倍率按 1.0 处理，结果封顶于 `maxDelayNanoseconds`。
    func delayNanoseconds(forAttempt attempt: Int) -> UInt64 {
        let initial = min(initialDelayNanoseconds, maxDelayNanoseconds)
        guard attempt > 1 else { return initial }
        let multiplier = (backoffMultiplier.isFinite && backoffMultiplier > 1) ? backoffMultiplier : 1
        let exponent = Double(min(attempt - 1, 32))
        let scaled = Double(initial) * pow(multiplier, exponent)
        guard scaled.isFinite, scaled < Double(maxDelayNanoseconds) else {
            return maxDelayNanoseconds
        }
        return UInt64(scaled)
    }
}
