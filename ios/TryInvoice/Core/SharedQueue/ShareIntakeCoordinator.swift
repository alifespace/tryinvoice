import Foundation
import UniformTypeIdentifiers

/// 系统分享面板中的一个附件。只包装 `NSItemProvider` 与展示名；真正入队必须发生在
/// provider 回调的同步期内，避免临时 URL 在回调返回后失效。
struct ShareAttachment {
    let provider: NSItemProvider
    let suggestedName: String?

    init(provider: NSItemProvider, suggestedName: String? = nil) {
        self.provider = provider
        self.suggestedName = suggestedName ?? provider.suggestedName
    }

    /// 仅用于表单展示；不参与文件名或类型判定。
    var displayName: String {
        guard let name = suggestedName, !name.isEmpty else { return "共享文件" }
        return name
    }

    /// 展开 `NSExtensionItem` 的附件列表；缺失附件的条目直接跳过。
    static func attachments(from items: [NSExtensionItem]) -> [ShareAttachment] {
        items.flatMap { item in
            (item.attachments ?? []).map { ShareAttachment(provider: $0) }
        }
    }
}

/// 一次分享导入的确定性汇总；数量之和等于提交的附件数。
struct ShareIntakeResult: Equatable, Sendable {
    let importedCount: Int
    let duplicateCount: Int
    let rejectedCount: Int
    let firstError: ImportError?

    static let empty = ShareIntakeResult(
        importedCount: 0,
        duplicateCount: 0,
        rejectedCount: 0,
        firstError: nil
    )
}

/// Share Extension 侧的入队协调器：只写 App Group 共享目录，不接触 SwiftData 或网络。
/// 主 App、单元测试与扩展共用同一份实现，保证可测试的确定性行为。
struct ShareIntakeCoordinator {
    typealias StoreProvider = () -> SharedQueueStore?

    private let storeProvider: StoreProvider

    /// 生产路径：使用 App Group 容器；容器不可用时保持关闭而不是崩溃。
    init() {
        storeProvider = { SharedQueueStore.appGroupStore() }
    }

    /// 测试或显式路径：直接使用给定队列。
    init(store: SharedQueueStore) {
        storeProvider = { store }
    }

    /// 可注入 provider，用于覆盖 App Group 不可用等降级分支。
    init(storeProvider: @escaping StoreProvider) {
        self.storeProvider = storeProvider
    }

    var isQueueAvailable: Bool {
        storeProvider() != nil
    }

    /// 读取主 App 同步的批次快照；缺失或损坏时返回空列表，由表单回退为默认批次。
    func loadBatchOptions() -> [SharedBatchOption] {
        storeProvider()?.readBatchSnapshots() ?? []
    }

    /// 顺序导入全部附件。入队前记录已有条目 ID，用于区分“新增”与“重复投递”。
    /// 空附件返回空结果；App Group 不可用时整批拒绝并携带 `.permissionDenied`。
    func ingest(attachments: [ShareAttachment], targetBatchId: UUID?) async -> ShareIntakeResult {
        guard !attachments.isEmpty else { return .empty }
        guard let store = storeProvider() else {
            return ShareIntakeResult(
                importedCount: 0,
                duplicateCount: 0,
                rejectedCount: attachments.count,
                firstError: .permissionDenied
            )
        }

        let knownIds = Set(store.scanPending().entries.map(\.id))
        var imported = 0
        var duplicates = 0
        var rejected = 0
        var firstError: ImportError?
        for attachment in attachments {
            switch await enqueue(attachment, into: store, targetBatchId: targetBatchId) {
            case .success(let entry):
                if knownIds.contains(entry.id) {
                    duplicates += 1
                } else {
                    imported += 1
                }
            case .failure(let error):
                rejected += 1
                if firstError == nil { firstError = error }
            }
        }
        return ShareIntakeResult(
            importedCount: imported,
            duplicateCount: duplicates,
            rejectedCount: rejected,
            firstError: firstError
        )
    }

    // MARK: - Provider loading

    private enum EnqueueOutcome {
        case success(SharedQueueEntry)
        case failure(ImportError)
    }

    private static let acceptedTypes: [UTType] = [.jpeg, .png, .heic, .pdf]

    /// 在 `loadFileRepresentation` 回调内部同步完成 `enqueue`，回调返回后临时 URL 即失效。
    private func enqueue(
        _ attachment: ShareAttachment,
        into store: SharedQueueStore,
        targetBatchId: UUID?
    ) async -> EnqueueOutcome {
        guard let typeIdentifier = Self.supportedTypeIdentifier(for: attachment.provider) else {
            return .failure(.unsupportedType)
        }
        return await withCheckedContinuation { continuation in
            attachment.provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                guard let url else {
                    continuation.resume(returning: .failure(Self.importError(from: error)))
                    return
                }
                let name = Self.displayName(for: attachment, url: url, typeIdentifier: typeIdentifier)
                do {
                    let entry = try store.enqueue(
                        fileAt: url,
                        originalName: name,
                        targetBatchId: targetBatchId
                    )
                    continuation.resume(returning: .success(entry))
                } catch let error as ImportError {
                    continuation.resume(returning: .failure(error))
                } catch {
                    continuation.resume(returning: .failure(.corruptFile))
                }
            }
        }
    }

    private static func supportedTypeIdentifier(for provider: NSItemProvider) -> String? {
        for identifier in provider.registeredTypeIdentifiers {
            guard let type = UTType(identifier) else { continue }
            if acceptedTypes.contains(where: { type.conforms(to: $0) }) {
                return identifier
            }
            if type.conforms(to: .fileURL) {
                return identifier
            }
        }
        return nil
    }

    /// 优先沿用实际临时文件扩展名；否则用类型推导扩展名，避免与内容魔数不一致。
    private static func displayName(
        for attachment: ShareAttachment,
        url: URL,
        typeIdentifier: String
    ) -> String {
        let fileName = url.lastPathComponent
        if !(fileName as NSString).pathExtension.isEmpty {
            return fileName
        }
        guard let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension else {
            return attachment.suggestedName ?? fileName
        }
        let suggestedBase = attachment.suggestedName.map { ($0 as NSString).deletingPathExtension }
        let base = suggestedBase.flatMap { $0.isEmpty ? nil : $0 } ?? "shared"
        return "\(base).\(fileExtension)"
    }

    private static func importError(from error: Error?) -> ImportError {
        guard let error = error as NSError? else { return .corruptFile }
        if error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError {
            return .cancelled
        }
        return .corruptFile
    }
}
