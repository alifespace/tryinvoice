import Foundation
import XCTest
@testable import TryInvoice

final class ExportViewModelTests: XCTestCase {
    private let batchId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let jobId = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    @MainActor
    func testFastPathDownloadAndShareExpiry() async throws {
        let api = StubExportAPI(); api.triggers = [.success(exportOut("succeeded"))]
        let clock = TestClock(); let store = makeStore()
        let vm = makeViewModel(api, store: store, clock: clock)
        await vm.startExport(batchId: batchId)
        let artifact = try XCTUnwrap(ready(vm))
        XCTAssertEqual(artifact.jobId, jobId)
        XCTAssertEqual(artifact.expiresAt, clock.current.addingTimeInterval(300))
        XCTAssertEqual(artifact.transactionsCount, 3); XCTAssertEqual(artifact.vouchersCount, 2)
        XCTAssertEqual(api.jobCalls, 0); XCTAssertEqual(clock.delays, [])
        XCTAssertEqual(store.activeFiles(), [artifact.fileURL])
        XCTAssertEqual(vm.validateBeforeShare(), artifact.fileURL)
        clock.advance(301)
        XCTAssertTrue(vm.isArtifactExpired()); XCTAssertNil(vm.validateBeforeShare())
        failed(vm, .urlExpired); XCTAssertNil(vm.activeFileURL)
        XCTAssertEqual(store.activeFiles().count, 0)
    }
    @MainActor
    func testDownloadRejectsExpiredOrUnsafeUrls() async {
        let cases: [(Result<Data, Error>, Int, String, ExportError)] = [
            (.success(Data()), 0, "https://example.test/e.zip", .urlExpired),
            (.success(Data()), -5, "https://example.test/e.zip", .urlExpired),
            (.success(Data()), 60, "file:///tmp/e.zip", .downloadFailed),
            (.failure(ExportError.urlExpired), 60, "https://example.test/e.zip", .urlExpired),
        ]
        for (result, expiresIn, url, expected) in cases {
            let api = StubExportAPI()
            api.triggers = [.success(exportOut("succeeded", url: url, expiresIn: expiresIn))]
            api.download = result
            let store = makeStore()
            let vm = makeViewModel(api, store: store)
            await vm.startExport(batchId: batchId)
            failed(vm, expected)
            XCTAssertEqual(store.activeFiles().count, 0)
        }
    }
    @MainActor
    func testPollingBackoffSucceedsAndStopsAtLimits() async throws {
        let policy = ExportPollingPolicy(
            initialDelayNanoseconds: 100, maxDelayNanoseconds: 1_000,
            backoffMultiplier: 2, maxAttempts: 5, maxDurationSeconds: 1)
        XCTAssertEqual([0, 1, 2, 4, 99].map(policy.delayNanoseconds(forAttempt:)),
                       [100, 100, 200, 800, 1_000])
        let api = StubExportAPI()
        api.triggers = [.success(exportOut("queued", url: "", expiresIn: 0))]
        api.jobs = [
            .success(job("running", progress: 20)), .success(job("running", progress: 60)),
            .success(job("succeeded", progress: 100, url: "https://example.test/export.zip", expiresIn: 60)),
        ]
        let clock = TestClock(); let store = makeStore()
        let vm = makeViewModel(api, store: store, clock: clock)
        await vm.startExport(batchId: batchId)
        let artifact = try XCTUnwrap(ready(vm))
        XCTAssertEqual(clock.delays, [500_000_000, 1_000_000_000, 2_000_000_000])
        XCTAssertEqual(artifact.expiresAt, clock.current.addingTimeInterval(60))
        let limits: [(ExportPollingPolicy, Int)] = [
            (ExportPollingPolicy(maxAttempts: 2, maxDurationSeconds: 60), 2),
            (ExportPollingPolicy(initialDelayNanoseconds: 2_000_000_000,
                                 maxDelayNanoseconds: 2_000_000_000, maxDurationSeconds: 5), 3),
        ]
        for (limit, calls) in limits {
            let limited = StubExportAPI()
            limited.triggers = [.success(exportOut("queued", url: "", expiresIn: 0))]
            limited.jobs = Array(repeating: .success(job("running")), count: 5)
            let limitedVM = makeViewModel(limited, store: makeStore(), policy: limit)
            await limitedVM.startExport(batchId: batchId)
            failed(limitedVM, .timeout)
            XCTAssertEqual(limited.jobCalls, calls)
        }
    }
    @MainActor
    func testFailuresAreSanitizedAndRetryRecovers() async throws {
        let api = StubExportAPI()
        api.triggers = [.failure(ExportError.conflict),
                        .success(exportOut("queued", url: "", expiresIn: 0)),
                        .success(exportOut("succeeded"))]
        api.jobs = [.success(job("failed", error: "https://example.test/token?sig=abc"))]
        let store = makeStore()
        let vm = makeViewModel(api, store: store)
        await vm.startExport(batchId: batchId)
        failed(vm, .conflict)
        await vm.retry(batchId: batchId)
        failed(vm, .jobFailed("https://example.test/token?sig=abc"))
        XCTAssertFalse(vm.errorMessage?.contains("token") ?? true)
        await vm.retry(batchId: batchId)
        XCTAssertEqual(api.triggerCalls, 3)
        XCTAssertEqual(store.activeFiles(), [try XCTUnwrap(vm.activeFileURL)])
    }
    @MainActor
    func testDuplicateStartIsIgnoredAndPollingCancelResets() async {
        let api = StubExportAPI()
        api.triggers = [.success(exportOut("queued", url: "", expiresIn: 0))]
        api.jobs = [.success(job("running"))]
        let triggerGate = StubExportAPI.Gate(); let jobGate = StubExportAPI.Gate()
        defer { triggerGate.open(); jobGate.open() }
        api.triggerGate = triggerGate; api.jobGate = jobGate
        let store = makeStore()
        let vm = makeViewModel(api, store: store)
        let task = Task { await vm.startExport(batchId: batchId) }
        await waitUntil { api.triggerCalls == 1 && triggerGate.isWaiting }
        await vm.startExport(batchId: batchId)
        XCTAssertEqual(api.triggerCalls, 1); XCTAssertEqual(vm.state, .triggering)
        triggerGate.open()
        await waitUntil { api.jobCalls == 1 && jobGate.isWaiting }
        vm.cancel()
        failed(vm, .cancelled)
        jobGate.open()
        await task.value
        failed(vm, .cancelled)
        XCTAssertEqual(store.activeFiles().count, 0)
        vm.reset()
        XCTAssertEqual(vm.state, .idle)
    }
    @MainActor
    func testShareAndExitCleanupKeepRawVaultIntact() async throws {
        let vault = try RawVault(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("RawVault-\(UUID().uuidString)", isDirectory: true))
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("source-\(UUID().uuidString).jpg")
        let rawBytes = Data("raw-synthetic".utf8)
        try rawBytes.write(to: source)
        let raw = try vault.store(fileAt: source, batchId: batchId, originalName: "receipt.jpg")
        let api = StubExportAPI()
        api.triggers = Array(repeating: .success(exportOut("succeeded")), count: 3)
        let store = makeStore()
        let vm = makeViewModel(api, store: store)
        let handlers: [(ExportViewModel) -> Void] = [
            { $0.handleShareCompleted() }, { $0.handleShareCancelled() }, { $0.handleAppExit() },
        ]
        for handler in handlers {
            await vm.startExport(batchId: batchId)
            XCTAssertEqual(store.activeFiles().count, 1)
            handler(vm)
            XCTAssertEqual(vm.state, .idle)
            XCTAssertEqual(store.activeFiles().count, 0)
            XCTAssertEqual(try vault.read(raw.relativePath), rawBytes)
        }
    }
    private func exportOut(_ status: String, url: String = "https://example.test/export.zip",
                           expiresIn: Int = 300) -> ExportOut {
        ExportOut(downloadUrl: url, expiresIn: expiresIn, jobId: jobId.uuidString,
                  status: status, transactions: 3, vouchers: 2)
    }
    private func job(_ status: String, progress: Int = 10, url: String? = nil,
                     expiresIn: Int? = nil, error: String? = nil) -> JobOut {
        JobOut(batchId: batchId.uuidString, downloadUrl: url, errorMessage: error,
               expiresIn: expiresIn, jobId: jobId.uuidString, jobType: "export",
               progress: progress, status: status)
    }
    private func makeStore() -> ExportTempStore {
        ExportTempStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(
            "ExportVM-\(UUID().uuidString)", isDirectory: true))
    }
    @MainActor
    private func makeViewModel(_ api: StubExportAPI, store: ExportTempStore,
                               policy: ExportPollingPolicy = .defaultPolicy,
                               clock: TestClock = TestClock()) -> ExportViewModel {
        ExportViewModel(api: api, tempStore: store, policy: policy, sleep: { clock.tick($0) },
                        now: { clock.current })
    }
    @MainActor
    private func ready(_ vm: ExportViewModel) -> ExportArtifact? {
        guard case .ready(let artifact) = vm.state else {
            XCTFail("expected ready, got \(vm.state)")
            return nil
        }
        return artifact
    }
    @MainActor
    private func failed(_ vm: ExportViewModel, _ expected: ExportError) {
        XCTAssertEqual(vm.state, .failed(expected))
        XCTAssertEqual(vm.errorMessage, expected.userMessage)
    }
    @MainActor
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition(), "condition not met within 5s")
    }
}
private final class TestClock: @unchecked Sendable {
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    var delays: [UInt64] = []
    func advance(_ seconds: TimeInterval) { current = current.addingTimeInterval(seconds) }
    func tick(_ delay: UInt64) {
        delays.append(delay)
        advance(Double(delay) / 1_000_000_000)
    }
}
private final class StubExportAPI: ExportAPI, @unchecked Sendable {
    /// Sticky, lock-protected one-shot gate: `open()` before `wait()` never loses the signal.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isOpen = false
        private var waiter: CheckedContinuation<Void, Never>?

        var isWaiting: Bool {
            lock.lock(); defer { lock.unlock() }
            return waiter != nil
        }

        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if isOpen {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                waiter = continuation
                lock.unlock()
            }
        }

        func open() {
            lock.lock()
            isOpen = true
            let pending = waiter
            waiter = nil
            lock.unlock()
            pending?.resume()
        }
    }
    var triggers: [Result<ExportOut, Error>] = []
    var jobs: [Result<JobOut, Error>] = []
    var download: Result<Data, Error> = .success(Data("PK-synthetic".utf8))
    var triggerGate: Gate?; var jobGate: Gate?
    private let lock = NSLock()
    private var triggerCount = 0; private var jobCount = 0
    var triggerCalls: Int { lock.lock(); defer { lock.unlock() }; return triggerCount }
    var jobCalls: Int { lock.lock(); defer { lock.unlock() }; return jobCount }
    func triggerExport(batchId: UUID) async throws -> ExportOut {
        lock.lock(); triggerCount += 1; lock.unlock()
        if let triggerGate { await triggerGate.wait() }
        lock.lock()
        let result = triggers.isEmpty ? nil : triggers.removeFirst()
        lock.unlock()
        guard let result else { throw ExportError.notFound }
        return try result.get()
    }
    func getExportJob(jobId: UUID) async throws -> JobOut {
        lock.lock(); jobCount += 1; lock.unlock()
        if let jobGate { await jobGate.wait() }
        lock.lock()
        let result = jobs.isEmpty ? nil : jobs.removeFirst()
        lock.unlock()
        guard let result else { throw ExportError.notFound }
        return try result.get()
    }
    func downloadExport(from url: URL) async throws -> Data { try download.get() }
}
