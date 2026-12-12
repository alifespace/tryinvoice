import Foundation
import XCTest
@testable import TryInvoice

final class SharedImportConsumerTests: XCTestCase {
    private var root: URL!
    private var queue: SharedQueueStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedImportConsumerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        queue = SharedQueueStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    private func makeStore() throws -> LocalStore {
        LocalStore(
            container: try LocalStore.makeContainer(storeURL: nil),
            vault: try RawVault(root: root.appendingPathComponent("vault-\(UUID().uuidString)"))
        )
    }

    private func write(_ data: Data, named name: String) throws -> URL {
        let directory = root.appendingPathComponent("in-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @MainActor
    func testDrainImportsIntoRequestedBatchAndClearsQueue() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "合成出差", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-01"
        )
        let consumer = SharedImportConsumer(
            queue: queue, store: store, pipeline: ImportPipeline(store: store, engine: SharedFakeOCREngine())
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "receipt.png"),
            originalName: "receipt.png",
            targetBatchId: batch.id
        )

        let report = await consumer.drain()

        XCTAssertEqual(
            report,
            SharedConsumeReport(didRun: true, imported: 1, duplicates: 0, quarantined: 0, retained: 0)
        )
        XCTAssertEqual(batch.documents.count, 1)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }

    @MainActor
    func testDrainFallsBackToDailyDraftBatchForMissingOrNilTargets() async throws {
        let store = try makeStore()
        let fixed = Date(timeIntervalSince1970: 1_765_000_000)
        let consumer = SharedImportConsumer(
            queue: queue,
            store: store,
            pipeline: ImportPipeline(store: store, engine: SharedFakeOCREngine()),
            now: { fixed }
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "one.png"),
            originalName: "one.png",
            targetBatchId: UUID()
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pdfData(), named: "two.pdf"),
            originalName: "two.pdf",
            targetBatchId: nil
        )

        let report = await consumer.drain()

        XCTAssertEqual(report.imported, 2)
        let batches = try store.allBatches()
        XCTAssertEqual(batches.count, 1)
        let draft = try XCTUnwrap(batches.first)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        XCTAssertEqual(draft.title, "分享导入 \(formatter.string(from: fixed))")
        XCTAssertEqual(draft.expenseType, "unassigned")
        XCTAssertEqual(draft.templateId, CaptureViewModel.draftDefaults.templateId)
        XCTAssertEqual(draft.documents.count, 2)
    }

    @MainActor
    func testDuplicateEntryIsRemovedWithoutSecondDocument() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "合成批次", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-02"
        )
        let engine = SharedFakeOCREngine()
        let pipeline = ImportPipeline(store: store, engine: engine)
        let source = try write(SyntheticFixtures.pngData(), named: "dup.png")
        _ = try await pipeline.importFile(
            ImportItem(fileURL: source, originalName: "dup.png"), into: batch
        )
        _ = try queue.enqueue(fileAt: source, originalName: "dup.png", targetBatchId: batch.id)
        let consumer = SharedImportConsumer(queue: queue, store: store, pipeline: pipeline)

        let report = await consumer.drain()

        XCTAssertEqual(report.imported, 0)
        XCTAssertEqual(report.duplicates, 1)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
        XCTAssertEqual(batch.documents.count, 1)
    }

    @MainActor
    func testCorruptPayloadIsQuarantinedWithoutDocument() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "合成批次", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-03"
        )
        let consumer = SharedImportConsumer(
            queue: queue, store: store, pipeline: ImportPipeline(store: store, engine: SharedFakeOCREngine())
        )
        let entry = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "broken.png"),
            originalName: "broken.png",
            targetBatchId: batch.id
        )
        // 保持字节数不变，只破坏魔数，确保扫描阶段仍视为有效条目。
        try Data(repeating: 0x41, count: entry.sizeBytes).write(to: queue.payloadURL(for: entry))

        let report = await consumer.drain()

        XCTAssertEqual(report.imported, 0)
        XCTAssertEqual(report.quarantined, 1)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
        XCTAssertTrue(batch.documents.isEmpty)
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: queue.quarantineDirectory.path)
        XCTAssertEqual(quarantined.count, 2)
    }

    @MainActor
    func testOCRFailureIsRetainedThenImportedOnNextDrain() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "合成批次", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-04"
        )
        let engine = SharedFakeOCREngine()
        engine.failuresRemaining = 1
        let consumer = SharedImportConsumer(
            queue: queue, store: store, pipeline: ImportPipeline(store: store, engine: engine)
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "flaky.png"),
            originalName: "flaky.png",
            targetBatchId: batch.id
        )

        let firstReport = await consumer.drain()
        XCTAssertEqual(firstReport.retained, 1)
        XCTAssertEqual(firstReport.imported, 0)
        XCTAssertEqual(queue.scanPending().entries.count, 1)
        XCTAssertTrue(batch.documents.isEmpty)

        let secondReport = await consumer.drain()
        XCTAssertEqual(secondReport.imported, 1)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
        XCTAssertEqual(batch.documents.count, 1)
    }

    @MainActor
    func testConcurrentDrainIsSkippedWhileFirstRunIsInFlight() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "合成批次", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-05"
        )
        let engine = SharedFakeOCREngine()
        var entered: CheckedContinuation<Void, Never>?
        var gate: CheckedContinuation<Void, Never>?
        engine.beforeStoreOCR = {
            entered?.resume()
            entered = nil
            await withCheckedContinuation { gate = $0 }
        }
        let consumer = SharedImportConsumer(
            queue: queue, store: store, pipeline: ImportPipeline(store: store, engine: engine)
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "gated.png"),
            originalName: "gated.png",
            targetBatchId: batch.id
        )

        let firstRun = Task { @MainActor in await consumer.drain() }
        await withCheckedContinuation { entered = $0 }
        let skipped = await consumer.drain()
        XCTAssertEqual(skipped, .skipped)
        gate?.resume()
        let report = await firstRun.value
        XCTAssertTrue(report.didRun)
        XCTAssertEqual(report.imported, 1)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }

    @MainActor
    func testDrainSyncsBatchSnapshots() async throws {
        let store = try makeStore()
        let batch = try store.createBatch(
            title: "快照批次", expenseType: "meal", templateId: UUID(), batchDate: "2026-12-06"
        )
        let consumer = SharedImportConsumer(
            queue: queue, store: store, pipeline: ImportPipeline(store: store, engine: SharedFakeOCREngine())
        )
        _ = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "snapshot.png"),
            originalName: "snapshot.png",
            targetBatchId: batch.id
        )

        _ = await consumer.drain()

        XCTAssertEqual(
            queue.readBatchSnapshots(),
            [SharedBatchOption(id: batch.id, title: batch.title, batchDate: batch.batchDate)]
        )
    }
}

private final class SharedFakeOCREngine: OCREngine {
    var failuresRemaining = 0
    var beforeStoreOCR: (() async -> Void)?
    private(set) var recognizedNames: [String] = []

    func recognize(fileAt url: URL, kind: ValidatedFile.Kind) async throws -> OCRDocument {
        recognizedNames.append(url.lastPathComponent)
        if let beforeStoreOCR { await beforeStoreOCR() }
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw ImportError.ocrFailed
        }
        return OCRDocument(
            lines: [OCRLine(
                text: SyntheticFixtures.totalLine, confidence: 0.9,
                box: OCRBox(x: 0.1, y: 0.2, width: 0.5, height: 0.1), page: 0
            )],
            pageCount: 1, truncated: false
        )
    }
}
