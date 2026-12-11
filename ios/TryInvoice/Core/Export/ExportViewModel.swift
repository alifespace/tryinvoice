import Combine
import Foundation

/// 已落盘、可预览分享的导出产物；`expiresAt` 只由预签名链接有效期推导。
struct ExportArtifact: Equatable, Sendable {
    let jobId: UUID
    let fileURL: URL
    let expiresAt: Date
    let transactionsCount: Int?
    let vouchersCount: Int?
}

/// 导出页状态机：触发、退避轮询、下载落盘与临时文件生命周期，不触碰原始凭证仓库。
@MainActor
final class ExportViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case triggering
        case polling(jobId: UUID, progress: Int, attempt: Int)
        case downloading(jobId: UUID)
        case ready(ExportArtifact)
        case failed(ExportError)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var errorMessage: String?

    private let api: any ExportAPI
    private let tempStore: ExportTempStore
    private let policy: ExportPollingPolicy
    private let sleep: @Sendable (UInt64) async throws -> Void
    private let now: @Sendable () -> Date
    private var activeTask: Task<Void, Never>?
    private var runId = 0

    init(
        api: any ExportAPI,
        tempStore: ExportTempStore = ExportTempStore(),
        policy: ExportPollingPolicy = .defaultPolicy,
        sleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.tempStore = tempStore
        self.policy = policy
        self.sleep = sleep
        self.now = now
    }

    var isBusy: Bool {
        switch state {
        case .triggering, .polling, .downloading: return true
        case .idle, .ready, .failed: return false
        }
    }

    var activeFileURL: URL? {
        guard case .ready(let artifact) = state else { return nil }
        return artifact.fileURL
    }

    /// 忙态直接忽略，防止重复点击；新导出先删除上一份可分享文件。
    func startExport(batchId: UUID) async {
        guard !isBusy else { return }
        clearReadyArtifact()
        state = .triggering
        errorMessage = nil
        runId += 1
        let token = runId
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runExport(batchId: batchId, token: token)
        }
        activeTask = task
        await task.value
    }

    /// 取消在途任务并进入可重试的取消态；已被新运行取代的回写会被丢弃。
    func cancel() {
        guard isBusy else { return }
        invalidateActiveRun()
        finish(.cancelled)
    }

    private func runExport(batchId: UUID, token: Int) async {
        defer { if token == runId { activeTask = nil } }
        do {
            try Task.checkCancellation()
            let out = try await api.triggerExport(batchId: batchId)
            try Task.checkCancellation()
            guard let jobId = UUID(uuidString: out.jobId) else { throw ExportError.notFound }
            if out.status == "failed" { throw ExportError.jobFailed("") }
            if out.status == "succeeded", !out.downloadUrl.isEmpty {
                try await downloadAndStore(
                    urlString: out.downloadUrl, batchId: batchId, jobId: jobId,
                    expiresIn: out.expiresIn, counts: (out.transactions, out.vouchers))
                return
            }
            try await pollUntilReady(out: out, batchId: batchId, jobId: jobId)
        } catch {
            guard token == runId else { return }
            finish(Self.normalize(error))
        }
    }

    private func pollUntilReady(out: ExportOut, batchId: UUID, jobId: UUID) async throws {
        let startedAt = now()
        var attempt = 0
        var progress = 0
        while true {
            try Task.checkCancellation()
            attempt += 1
            guard attempt <= policy.maxAttempts,
                  now().timeIntervalSince(startedAt) < policy.maxDurationSeconds else {
                throw ExportError.timeout
            }
            state = .polling(jobId: jobId, progress: progress, attempt: attempt)
            try await sleep(policy.delayNanoseconds(forAttempt: attempt))
            try Task.checkCancellation()
            let job = try await api.getExportJob(jobId: jobId)
            try Task.checkCancellation()
            progress = min(max(job.progress, 0), 100)
            if job.status == "failed" { throw ExportError.jobFailed(job.errorMessage ?? "") }
            if job.status == "succeeded" {
                try await downloadAndStore(
                    urlString: job.downloadUrl ?? "", batchId: batchId, jobId: jobId,
                    expiresIn: job.expiresIn ?? 0, counts: (out.transactions, out.vouchers))
                return
            }
        }
    }

    private func downloadAndStore(
        urlString: String, batchId: UUID, jobId: UUID, expiresIn: Int, counts: (Int?, Int?)
    ) async throws {
        guard expiresIn > 0 else { throw ExportError.urlExpired }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { throw ExportError.downloadFailed }
        state = .downloading(jobId: jobId)
        let data = try await api.downloadExport(from: url)
        try Task.checkCancellation()
        let fileURL = try tempStore.writeExport(
            data: data, suggestedFilename: "batch-\(batchId.uuidString.lowercased()).zip")
        state = .ready(ExportArtifact(
            jobId: jobId, fileURL: fileURL,
            expiresAt: now().addingTimeInterval(TimeInterval(expiresIn)),
            transactionsCount: counts.0, vouchersCount: counts.1))
        errorMessage = nil
    }

    func isArtifactExpired() -> Bool {
        guard case .ready(let artifact) = state else { return false }
        return now() >= artifact.expiresAt
    }

    /// 分享前校验有效期；过期即删除临时文件并转 `.urlExpired`。
    func validateBeforeShare() -> URL? {
        guard case .ready(let artifact) = state else { return nil }
        guard now() < artifact.expiresAt else {
            tempStore.remove(at: artifact.fileURL)
            finish(.urlExpired)
            return nil
        }
        return artifact.fileURL
    }

    func handleShareCompleted() { discardReadyArtifact() }

    func handleShareCancelled() { discardReadyArtifact() }

    /// 应用退出：取消在途任务并清空隔离导出目录，原始凭证仓库不受影响。
    func handleAppExit() {
        invalidateActiveRun()
        tempStore.cleanupAll()
        state = .idle
        errorMessage = nil
    }

    func retry(batchId: UUID) async {
        guard !isBusy else { return }
        reset()
        await startExport(batchId: batchId)
    }

    func reset() {
        invalidateActiveRun()
        clearReadyArtifact()
        state = .idle
        errorMessage = nil
    }

    private func invalidateActiveRun() {
        runId += 1
        activeTask?.cancel()
        activeTask = nil
    }

    private func discardReadyArtifact() {
        clearReadyArtifact()
        state = .idle
        errorMessage = nil
    }

    private func clearReadyArtifact() {
        guard case .ready(let artifact) = state else { return }
        tempStore.remove(at: artifact.fileURL)
    }

    private func finish(_ error: ExportError) {
        state = .failed(error)
        errorMessage = error.userMessage
    }

    private static func normalize(_ error: Error) -> ExportError {
        if error is CancellationError || Task.isCancelled { return .cancelled }
        if let exportError = error as? ExportError { return exportError }
        if let appError = error as? AppError { return .app(appError) }
        return .app(.unknown)
    }
}
