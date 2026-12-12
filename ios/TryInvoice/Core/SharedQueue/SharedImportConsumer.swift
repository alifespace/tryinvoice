import Foundation

/// 一次共享队列消费的确定性结果；`didRun == false` 表示已有消费在途。
struct SharedConsumeReport: Equatable, Sendable {
    let didRun: Bool
    let imported: Int
    let duplicates: Int
    let quarantined: Int
    let retained: Int

    static let skipped = SharedConsumeReport(
        didRun: false,
        imported: 0,
        duplicates: 0,
        quarantined: 0,
        retained: 0
    )
}

/// 主 App 侧共享队列消费者：逐条导入到目标批次，成功即清理，损坏即隔离，
/// OCR 失败或取消则保留待下次前台重试。
@MainActor
final class SharedImportConsumer {
    static let draftBatchPrefix = "分享导入"

    private let queue: SharedQueueStore
    private let store: LocalStore
    private let pipeline: ImportPipeline
    private let now: () -> Date

    private var isDraining = false
    private var draftBatch: LocalBatch?

    init(
        queue: SharedQueueStore,
        store: LocalStore,
        pipeline: ImportPipeline,
        now: @escaping () -> Date = Date.init
    ) {
        self.queue = queue
        self.store = store
        self.pipeline = pipeline
        self.now = now
    }

    /// 防重入地消费整个待处理队列；结束后同步批次快照供扩展选择。
    func drain() async -> SharedConsumeReport {
        guard !isDraining else { return .skipped }
        isDraining = true
        defer { isDraining = false }

        let scan = queue.scanPending()
        var imported = 0
        var duplicates = 0
        var quarantined = scan.quarantinedCount
        var retained = 0
        for entry in scan.entries {
            switch await consume(entry) {
            case .imported:
                imported += 1
            case .duplicate:
                duplicates += 1
            case .quarantined:
                quarantined += 1
            case .retained:
                retained += 1
            }
        }
        syncBatchSnapshots()
        return SharedConsumeReport(
            didRun: true,
            imported: imported,
            duplicates: duplicates,
            quarantined: quarantined,
            retained: retained
        )
    }

    private enum Outcome {
        case imported
        case duplicate
        case quarantined
        case retained
    }

    private func consume(_ entry: SharedQueueEntry) async -> Outcome {
        guard let batch = resolveBatch(for: entry) else {
            queue.quarantine(entry)
            return .quarantined
        }
        let item = ImportItem(
            fileURL: queue.payloadURL(for: entry),
            originalName: entry.originalName
        )
        do {
            _ = try await pipeline.importFile(item, into: batch)
            queue.remove(entry)
            return .imported
        } catch let error as ImportError {
            switch error {
            case .duplicate:
                queue.remove(entry)
                return .duplicate
            case .unsupportedType, .fileTooLarge, .corruptFile:
                queue.quarantine(entry)
                return .quarantined
            case .ocrFailed, .cancelled, .permissionDenied:
                return .retained
            }
        } catch {
            return .retained
        }
    }

    /// 指定批次缺失时回退到当日草稿批次，保证扩展写入的目标 ID 失效也不会丢文件。
    private func resolveBatch(for entry: SharedQueueEntry) -> LocalBatch? {
        if let targetBatchId = entry.targetBatchId,
           let batch = store.batch(byId: targetBatchId) {
            return batch
        }
        return draftBatchForToday()
    }

    private func draftBatchForToday() -> LocalBatch? {
        let batchDate = Self.dayString(from: now())
        if let draftBatch, draftBatch.batchDate == batchDate {
            return draftBatch
        }
        let title = "\(Self.draftBatchPrefix) \(batchDate)"
        if let existing = store.allBatches().first(where: {
            $0.title == title && $0.expenseType == CaptureViewModel.draftDefaults.expenseType
        }) {
            draftBatch = existing
            return existing
        }
        guard let created = try? store.createBatch(
            title: title,
            expenseType: CaptureViewModel.draftDefaults.expenseType,
            templateId: CaptureViewModel.draftDefaults.templateId,
            batchDate: batchDate
        ) else {
            return nil
        }
        draftBatch = created
        return created
    }

    private func syncBatchSnapshots() {
        let options = store.allBatches().map {
            SharedBatchOption(id: $0.id, title: $0.title, batchDate: $0.batchDate)
        }
        try? queue.writeBatchSnapshots(options)
    }

    private static func dayString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
