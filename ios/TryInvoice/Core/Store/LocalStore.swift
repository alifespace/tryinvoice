import Foundation
import SwiftData

enum LocalStoreError: Error, Equatable {
    case unsupportedFileType
    case conflictingServerId
}

/// 离线批次与上传队列的唯一写入入口。原始文件只经 RawVault 追加，LocalStore 不提供删除或改写 API。
@MainActor
final class LocalStore {
    typealias SaveOperation = (ModelContext) throws -> Void

    let container: ModelContainer
    let vault: RawVault

    private let saveOperation: SaveOperation

    init(
        container: ModelContainer,
        vault: RawVault,
        saveOperation: SaveOperation? = nil
    ) {
        self.container = container
        self.vault = vault
        self.saveOperation = saveOperation ?? { try $0.save() }
    }

    private var context: ModelContext {
        container.mainContext
    }

    static func makeContainer(storeURL: URL?) throws -> ModelContainer {
        let schema = Schema([LocalBatch.self, LocalDocument.self])
        let configuration: ModelConfiguration
        if let storeURL {
            let directory = storeURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            configuration = ModelConfiguration(schema: schema, url: storeURL)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        }
        return try ModelContainer(for: schema, configurations: configuration)
    }

    @discardableResult
    func createBatch(
        title: String,
        expenseType: String,
        templateId: UUID,
        batchDate: String
    ) throws -> LocalBatch {
        let batch = LocalBatch(
            title: title,
            expenseType: expenseType,
            templateId: templateId,
            batchDate: batchDate
        )
        context.insert(batch)
        try save()
        return batch
    }

    @discardableResult
    func addDocument(
        to batch: LocalBatch,
        fileAt fileURL: URL,
        originalName: String,
        ocrJSON: String? = nil
    ) throws -> LocalDocument {
        let file = try vault.store(
            fileAt: fileURL,
            batchId: batch.id,
            originalName: originalName
        )
        let mimeType = try Self.mimeType(
            forExtension: (originalName as NSString).pathExtension
        )
        let document = LocalDocument(
            relativePath: file.relativePath,
            sha256: file.sha256,
            sizeBytes: file.sizeBytes,
            mimeType: mimeType,
            originalName: originalName,
            ocrJSON: ocrJSON
        )
        document.batch = batch
        context.insert(document)
        try save()
        return document
    }

    func uploadCandidates() -> [LocalDocument] {
        guard let documents = try? context.fetch(FetchDescriptor<LocalDocument>()) else {
            return []
        }
        return documents
            .filter { $0.state == .pending || $0.state == .retryableFailed }
            .sorted {
                ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
            }
    }

    /// 只读：已回填服务端 ID 的批次，按创建时间倒序。
    func syncedBatches() -> [LocalBatch] {
        guard let batches = try? context.fetch(FetchDescriptor<LocalBatch>()) else {
            return []
        }
        return batches
            .filter { $0.serverId != nil }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 只读：全部本地批次，按创建时间倒序；供共享导入解析与批次快照同步使用。
    func allBatches() -> [LocalBatch] {
        guard let batches = try? context.fetch(FetchDescriptor<LocalBatch>()) else {
            return []
        }
        return batches.sorted {
            ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString)
        }
    }

    /// 只读：按本地批次 ID 查找；不存在返回 nil，由调用方决定回退策略。
    func batch(byId id: UUID) -> LocalBatch? {
        guard let batches = try? context.fetch(FetchDescriptor<LocalBatch>()) else {
            return nil
        }
        return batches.first { $0.id == id }
    }

    /// 只读：某批次已回填服务端 ID 的文档，按创建时间升序；供复核页关联候选使用。
    func linkCandidates(forBatchServerId id: UUID) -> [(id: UUID, name: String)] {
        guard let documents = try? context.fetch(FetchDescriptor<LocalDocument>()) else {
            return []
        }
        return documents
            .filter { $0.batch?.serverId == id && $0.serverDocumentId != nil }
            .sorted {
                ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
            }
            .compactMap { document in
                document.serverDocumentId.map { (id: $0, name: document.originalName) }
            }
    }

    /// 只读：按服务端文档 ID 查本地原件相对路径；不写盘、不删除。
    func relativePath(forServerDocumentId id: UUID) -> String? {
        guard let documents = try? context.fetch(FetchDescriptor<LocalDocument>()) else {
            return nil
        }
        return documents.first { $0.serverDocumentId == id }?.relativePath
    }

    func apply(
        _ event: UploadEvent,
        to document: LocalDocument,
        maxAttempts: Int = 5
    ) throws {
        let current = document.state
        guard !current.isTerminal else { return }
        let next = current.next(
            event,
            attempt: document.attempt,
            maxAttempts: maxAttempts
        )
        guard next != current else { return }
        document.stateRaw = next.rawValue
        if case .failed(.retryable) = event {
            document.attempt += 1
        }
        try save()
    }

    @discardableResult
    func recoverOnLaunch() throws -> Int {
        let documents = try context.fetch(FetchDescriptor<LocalDocument>())
        let interrupted = documents.filter { $0.state == .uploading }
        guard !interrupted.isEmpty else { return 0 }
        for document in interrupted {
            document.stateRaw = document.state.next(
                .launchRecovery,
                attempt: document.attempt
            ).rawValue
        }
        try save()
        return interrupted.count
    }

    func backfill(serverId: UUID, for batch: LocalBatch) throws {
        if let existing = batch.serverId {
            guard existing == serverId else {
                throw LocalStoreError.conflictingServerId
            }
            return
        }
        batch.serverId = serverId
        try save()
    }

    func backfill(serverDocumentId: UUID, for document: LocalDocument) throws {
        if let existing = document.serverDocumentId {
            guard existing == serverDocumentId else {
                throw LocalStoreError.conflictingServerId
            }
            return
        }
        document.serverDocumentId = serverDocumentId
        try save()
    }

    static func mimeType(forExtension fileExtension: String) throws -> String {
        switch fileExtension.lowercased() {
        case "jpg", "jpeg":
            return "image/jpeg"
        case "png":
            return "image/png"
        case "heic":
            return "image/heic"
        case "pdf":
            return "application/pdf"
        default:
            throw LocalStoreError.unsupportedFileType
        }
    }

    private func save() throws {
        do {
            try saveOperation(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
