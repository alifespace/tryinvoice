import Foundation
import XCTest
@testable import TryInvoice

final class ExportTempStoreTests: XCTestCase {
    private var root: URL!
    private var exports: URL { root.appendingPathComponent("Exports") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportTempStoreTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testWriteExportPersistsBytesInsideRootAndRemovesIdempotently() throws {
        let store = ExportTempStore(root: exports)
        let payload = Data("zip-synthetic".utf8)
        let url = try store.writeExport(data: payload, suggestedFilename: "报销凭证.zip")

        XCTAssertEqual(try Data(contentsOf: url), payload)
        XCTAssertTrue(url.lastPathComponent.hasSuffix("-报销凭证.zip"))
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL,
                       exports.standardizedFileURL)
        XCTAssertEqual(store.activeFiles(), [url])

        store.remove(at: url); store.remove(at: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(store.activeFiles(), [])
    }

    func testFilenameSanitizationAndRemoveStayInsideRoot() throws {
        let store = ExportTempStore(root: exports)
        let traversal = try store.writeExport(
            data: Data("x".utf8), suggestedFilename: "../../etc/exports.zip"
        )
        XCTAssertTrue(traversal.lastPathComponent.hasSuffix("-exports.zip"))
        XCTAssertEqual(traversal.deletingLastPathComponent().standardizedFileURL,
                       exports.standardizedFileURL)
        for name in ["", "   ", ".."] {
            let fallback = try store.writeExport(data: Data(), suggestedFilename: name)
            XCTAssertTrue(fallback.lastPathComponent.hasSuffix("-export.zip"))
        }

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("outside.zip")
        try Data("keep".utf8).write(to: outside)
        store.remove(at: outside)
        XCTAssertEqual(try Data(contentsOf: outside), Data("keep".utf8))
    }

    func testCleanupAllIsIdempotentAndLeavesRawVaultIntact() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = try RawVault(root: root.appendingPathComponent("RawVault"))
        let source = root.appendingPathComponent("source.jpg")
        try Data("jpeg-synthetic".utf8).write(to: source)
        let stored = try vault.store(
            fileAt: source, batchId: UUID(), originalName: "synthetic.jpg"
        )

        let store = ExportTempStore(root: exports)
        _ = try store.writeExport(data: Data("a".utf8), suggestedFilename: "a.zip")
        _ = try store.writeExport(data: Data("b".utf8), suggestedFilename: "b.zip")
        XCTAssertEqual(store.activeFiles().count, 2)

        store.cleanupAll()
        store.cleanupAll()

        XCTAssertEqual(store.activeFiles(), [])
        XCTAssertEqual(try vault.read(stored.relativePath), Data("jpeg-synthetic".utf8))
        XCTAssertNotEqual(ExportTempStore.defaultRoot.standardizedFileURL,
                          RawVault.defaultRoot.standardizedFileURL)
    }
}
