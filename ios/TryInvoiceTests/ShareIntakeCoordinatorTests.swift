import Foundation
import XCTest
@testable import TryInvoice

final class ShareIntakeCoordinatorTests: XCTestCase {
    private var root: URL!
    private var queue: SharedQueueStore!
    private var fixtures: FixtureDirectory!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareIntakeCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        queue = SharedQueueStore(root: root)
        fixtures = try FixtureDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        fixtures.remove()
        try super.tearDownWithError()
    }

    private func attachment(
        named name: String,
        data: Data,
        suggestedName: String? = nil
    ) throws -> ShareAttachment {
        let url = try fixtures.write(data, named: name)
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: url))
        return ShareAttachment(provider: provider, suggestedName: suggestedName ?? name)
    }

    private func coordinator() -> ShareIntakeCoordinator {
        ShareIntakeCoordinator(store: queue)
    }

    private func ingestSinglePNG(suggestedName: String) async throws -> SharedQueueEntry? {
        let attachment = try attachment(
            named: "temp.png",
            data: try SyntheticFixtures.pngData(),
            suggestedName: suggestedName
        )
        let result = await coordinator().ingest(attachments: [attachment], targetBatchId: nil)
        XCTAssertEqual(result.importedCount, 1)
        return queue.scanPending().entries.first
    }

    func testIngestSingleJPEGEnqueuesIntoRequestedBatch() async throws {
        let batchId = UUID()
        let result = await coordinator().ingest(
            attachments: [try attachment(named: "receipt.jpg", data: try SyntheticFixtures.jpegData())],
            targetBatchId: batchId
        )

        XCTAssertEqual(
            result,
            ShareIntakeResult(importedCount: 1, duplicateCount: 0, rejectedCount: 0, firstError: nil)
        )
        let entries = queue.scanPending().entries
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.targetBatchId, batchId)
        XCTAssertEqual(entries.first?.fileExtension, "jpg")
        XCTAssertEqual(entries.first?.originalName, "receipt.jpg")
    }

    func testIngestAddsExtensionWhenSuggestedNameHasNone() async throws {
        let entry = try await ingestSinglePNG(suggestedName: "uber-trip")
        XCTAssertEqual(entry?.originalName, "uber-trip.png")
        XCTAssertEqual(entry?.fileExtension, "png")
    }

    func testIngestNormalizesIncompatibleSuggestedExtension() async throws {
        let entry = try await ingestSinglePNG(suggestedName: "scan.txt")
        XCTAssertEqual(entry?.originalName, "scan.png")
        XCTAssertEqual(entry?.fileExtension, "png")
    }

    func testIngestFallsBackWhenSuggestedNameIsBlank() async throws {
        let entry = try await ingestSinglePNG(suggestedName: "   ")
        XCTAssertEqual(entry?.fileExtension, "png")
        XCTAssertEqual((entry?.originalName as NSString?)?.pathExtension.lowercased(), "png")
    }

    func testIngestMultipleAttachmentsImportsImageAndPDF() async throws {
        let result = await coordinator().ingest(
            attachments: [
                try attachment(named: "page.png", data: try SyntheticFixtures.pngData()),
                try attachment(named: "batch.pdf", data: SyntheticFixtures.pdfData()),
            ],
            targetBatchId: nil
        )

        XCTAssertEqual(
            result,
            ShareIntakeResult(importedCount: 2, duplicateCount: 0, rejectedCount: 0, firstError: nil)
        )
        let entries = queue.scanPending().entries
        XCTAssertEqual(Set(entries.map(\.fileExtension)), ["png", "pdf"])
        XCTAssertTrue(entries.allSatisfy { $0.targetBatchId == nil })
    }

    func testIngestDuplicateContentIsReportedAsDuplicate() async throws {
        let batchId = UUID()
        let first = await coordinator().ingest(
            attachments: [try attachment(named: "same.png", data: try SyntheticFixtures.pngData())],
            targetBatchId: batchId
        )
        XCTAssertEqual(first.importedCount, 1)

        let second = await coordinator().ingest(
            attachments: [try attachment(named: "same.png", data: try SyntheticFixtures.pngData())],
            targetBatchId: batchId
        )
        XCTAssertEqual(
            second,
            ShareIntakeResult(importedCount: 0, duplicateCount: 1, rejectedCount: 0, firstError: nil)
        )
        XCTAssertEqual(queue.scanPending().entries.count, 1)
    }

    func testIngestRejectsUnsupportedAndCorruptAttachments() async throws {
        let result = await coordinator().ingest(
            attachments: [
                try attachment(named: "note.txt", data: Data("plain text".utf8)),
                try attachment(named: "fake.png", data: Data(repeating: 0x41, count: 64)),
            ],
            targetBatchId: nil
        )

        XCTAssertEqual(result.importedCount, 0)
        XCTAssertEqual(result.duplicateCount, 0)
        XCTAssertEqual(result.rejectedCount, 2)
        XCTAssertEqual(result.firstError, .unsupportedType)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }

    func testIngestEmptyAttachmentsReturnsEmptyResult() async {
        let result = await coordinator().ingest(attachments: [], targetBatchId: UUID())
        XCTAssertEqual(result, .empty)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }

    func testLoadBatchOptionsReadsSyncedSnapshots() throws {
        let options = [
            SharedBatchOption(id: UUID(), title: "分享批次 A", batchDate: "2026-12-11"),
            SharedBatchOption(id: UUID(), title: "分享批次 B", batchDate: "2026-12-10"),
        ]
        try queue.writeBatchSnapshots(options)
        XCTAssertEqual(coordinator().loadBatchOptions(), options)
        XCTAssertTrue(coordinator().isQueueAvailable)
    }

    func testUnavailableQueueDegradesWithoutTouchingStorage() async throws {
        let unavailable = ShareIntakeCoordinator(storeProvider: { nil })
        XCTAssertFalse(unavailable.isQueueAvailable)
        XCTAssertEqual(unavailable.loadBatchOptions(), [])

        let result = await unavailable.ingest(
            attachments: [try attachment(named: "receipt.png", data: try SyntheticFixtures.pngData())],
            targetBatchId: nil
        )
        XCTAssertEqual(
            result,
            ShareIntakeResult(importedCount: 0, duplicateCount: 0, rejectedCount: 1, firstError: .permissionDenied)
        )
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }
}
