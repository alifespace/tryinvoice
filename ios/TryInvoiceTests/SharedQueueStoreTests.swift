import Foundation
import XCTest
@testable import TryInvoice

final class SharedQueueStoreTests: XCTestCase {
    private var root: URL!
    private var queue: SharedQueueStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedQueueStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        queue = SharedQueueStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ data: Data, named name: String) throws -> URL {
        let directory = root.appendingPathComponent("in-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testEnqueueCopiesPayloadAndScanSortsByEnqueuedAt() throws {
        let batchId = UUID()
        let first = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "a.png"),
            originalName: "a.png",
            targetBatchId: batchId,
            now: Date(timeIntervalSince1970: 100)
        )
        let second = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.jpegData(), named: "b.jpg"),
            originalName: "b.jpg",
            targetBatchId: nil,
            now: Date(timeIntervalSince1970: 200)
        )

        let scan = queue.scanPending()
        XCTAssertEqual(scan.quarantinedCount, 0)
        XCTAssertEqual(scan.entries.map(\.id), [first.id, second.id])
        XCTAssertEqual(first.targetBatchId, batchId)
        XCTAssertEqual(first.fileExtension, "png")
        XCTAssertEqual(first.originalName, "a.png")
        XCTAssertGreaterThan(first.sizeBytes, 0)
        let payload = queue.payloadURL(for: first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: payload.path))
        XCTAssertEqual(try FileHasher.sha256(of: payload), first.sha256)
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.manifestURL(for: first).path))
    }

    func testRepeatedEnqueueWithSameContentAndBatchIsIdempotent() throws {
        let source = try write(SyntheticFixtures.pngData(), named: "same.png")
        let batchId = UUID()
        let first = try queue.enqueue(fileAt: source, originalName: "same.png", targetBatchId: batchId)
        let second = try queue.enqueue(fileAt: source, originalName: "same.png", targetBatchId: batchId)
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(queue.scanPending().entries.count, 1)

        let otherBatch = try queue.enqueue(
            fileAt: source,
            originalName: "same.png",
            targetBatchId: UUID()
        )
        XCTAssertNotEqual(otherBatch.id, first.id)
        XCTAssertEqual(queue.scanPending().entries.count, 2)
    }

    func testEnqueueRejectsUnsupportedOversizeEmptyAndBadMagic() throws {
        let text = try write(Data("plain text".utf8), named: "note.txt")
        XCTAssertThrowsError(try queue.enqueue(fileAt: text, originalName: "note.txt", targetBatchId: nil)) {
            XCTAssertEqual($0 as? ImportError, .unsupportedType)
        }

        let empty = try write(Data(), named: "empty.png")
        XCTAssertThrowsError(try queue.enqueue(fileAt: empty, originalName: "empty.png", targetBatchId: nil)) {
            XCTAssertEqual($0 as? ImportError, .fileTooLarge)
        }

        let oversize = try write(
            Data(repeating: 0x89, count: SharedQueueConstants.maxFileBytes + 1),
            named: "large.png"
        )
        XCTAssertThrowsError(try queue.enqueue(fileAt: oversize, originalName: "large.png", targetBatchId: nil)) {
            XCTAssertEqual($0 as? ImportError, .fileTooLarge)
        }

        let badMagic = try write(Data(repeating: 0x41, count: 64), named: "fake.png")
        XCTAssertThrowsError(try queue.enqueue(fileAt: badMagic, originalName: "fake.png", targetBatchId: nil)) {
            XCTAssertEqual($0 as? ImportError, .corruptFile)
        }
        XCTAssertEqual(queue.scanPending().entries.count, 0)
    }

    func testScanQuarantinesInterruptedCorruptAndOrphanArtifacts() throws {
        let valid = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "valid.png"),
            originalName: "valid.png",
            targetBatchId: nil
        )
        let pending = queue.pendingDirectory
        let encoder = JSONEncoder()
        try Data("partial".utf8).write(to: pending.appendingPathComponent(".tmp-interrupted"))
        try Data("{not-json".utf8).write(
            to: pending.appendingPathComponent("\(UUID().uuidString).json")
        )

        let missingPayloadId = UUID()
        let missingPayload = SharedQueueEntry(
            id: missingPayloadId, originalName: "gone.png", fileExtension: "png",
            sha256: String(repeating: "a", count: 64), sizeBytes: 10,
            targetBatchId: nil, enqueuedAt: Date(timeIntervalSince1970: 10)
        )
        try encoder.encode(missingPayload).write(
            to: pending.appendingPathComponent("\(missingPayloadId.uuidString).json")
        )

        let escapingId = UUID()
        let escaping = SharedQueueEntry(
            id: escapingId, originalName: "evil.png", fileExtension: "../evil",
            sha256: String(repeating: "b", count: 64), sizeBytes: 10,
            targetBatchId: nil, enqueuedAt: Date(timeIntervalSince1970: 20)
        )
        try encoder.encode(escaping).write(
            to: pending.appendingPathComponent("\(escapingId.uuidString).json")
        )
        try SyntheticFixtures.pngData().write(
            to: pending.appendingPathComponent("\(UUID().uuidString).png")
        )

        let scan = queue.scanPending()
        XCTAssertEqual(scan.entries.map(\.id), [valid.id])
        XCTAssertEqual(scan.quarantinedCount, 5)
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: queue.quarantineDirectory.path)
        XCTAssertEqual(quarantined.count, 5)
    }

    func testRemoveDeletesPayloadAndQuarantineMovesBothFiles() throws {
        let removed = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pngData(), named: "remove.png"),
            originalName: "remove.png",
            targetBatchId: nil
        )
        queue.remove(removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.payloadURL(for: removed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.manifestURL(for: removed).path))
        XCTAssertEqual(queue.scanPending().entries.count, 0)

        let quarantined = try queue.enqueue(
            fileAt: try write(SyntheticFixtures.pdfData(), named: "quarantine.pdf"),
            originalName: "quarantine.pdf",
            targetBatchId: nil
        )
        queue.quarantine(quarantined)
        XCTAssertEqual(queue.scanPending().entries.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.payloadURL(for: quarantined).path))
        let quarantinedNames = try FileManager.default.contentsOfDirectory(
            atPath: queue.quarantineDirectory.path
        )
        XCTAssertEqual(quarantinedNames.count, 2)
    }

    func testBatchSnapshotsRoundTripAndTolerateMissingOrCorruptFile() throws {
        XCTAssertEqual(queue.readBatchSnapshots(), [])
        let options = [
            SharedBatchOption(id: UUID(), title: "分享批次 A", batchDate: "2026-12-11"),
            SharedBatchOption(id: UUID(), title: "分享批次 B", batchDate: "2026-12-10"),
        ]
        try queue.writeBatchSnapshots(options)
        XCTAssertEqual(queue.readBatchSnapshots(), options)

        let snapshot = root
            .appendingPathComponent(SharedQueueConstants.queueDirectoryName, isDirectory: true)
            .appendingPathComponent(SharedQueueConstants.batchSnapshotFileName)
        try Data("broken".utf8).write(to: snapshot)
        XCTAssertEqual(queue.readBatchSnapshots(), [])
    }
}
