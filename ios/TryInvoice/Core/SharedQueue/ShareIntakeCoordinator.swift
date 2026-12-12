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

    /// 优先保留用户可见的文件名（含扩展名）；系统临时名（如 `JPEG image.jpeg`）只在
    /// 没有可用建议名时作为回退，避免覆盖分享来源的原始文件名。
    private static func displayName(
        for attachment: ShareAttachment,
        url: URL,
        typeIdentifier: String
    ) -> String {
        let fileName = url.lastPathComponent
        let resolvedExt = resolveExtension(url: url, typeIdentifier: typeIdentifier)
        let suggested = attachment.suggestedName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let suggested, !suggested.isEmpty else {
            return fallbackName(fileName: fileName, resolvedExt: resolvedExt)
        }
        let candidate = (suggested as NSString).lastPathComponent
        let suggestedExt = (candidate as NSString).pathExtension.lowercased()
        guard let resolvedExt else {
            return SharedQueueConstants.allowedExtensions.contains(suggestedExt)
                ? candidate
                : fallbackName(fileName: fileName, resolvedExt: nil)
        }
        if isCompatibleExtension(suggestedExt, with: resolvedExt) {
            return candidate
        }
        let base = (candidate as NSString).deletingPathExtension
        return base.isEmpty ? "shared.\(resolvedExt)" : "\(base).\(resolvedExt)"
    }

    /// 实际临时文件扩展名优先；不可用时退回类型推导扩展名，两者都须在允许集内。
    private static func resolveExtension(url: URL, typeIdentifier: String) -> String? {
        let urlExt = url.pathExtension.lowercased()
        if !urlExt.isEmpty, SharedQueueConstants.allowedExtensions.contains(urlExt) {
            return urlExt
        }
        let typeExt = UTType(typeIdentifier)?.preferredFilenameExtension?.lowercased()
        if let typeExt, SharedQueueConstants.allowedExtensions.contains(typeExt) {
            return typeExt
        }
        return nil
    }

    private static func fallbackName(fileName: String, resolvedExt: String?) -> String {
        let urlExt = (fileName as NSString).pathExtension.lowercased()
        if !urlExt.isEmpty, SharedQueueConstants.allowedExtensions.contains(urlExt) {
            return fileName
        }
        guard let resolvedExt else { return fileName }
        return "shared.\(resolvedExt)"
    }

    /// `jpg` 与 `jpeg` 视为同一格式；其余只接受完全相等，空扩展名视为不兼容。
    private static func isCompatibleExtension(_ lhs: String, with rhs: String) -> Bool {
        guard !lhs.isEmpty else { return false }
        if lhs == rhs { return true }
        return Set([lhs, rhs]) == Set(["jpg", "jpeg"])
    }

    private static func importError(from error: Error?) -> ImportError {
        guard let error = error as NSError? else { return .corruptFile }
        if error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError {
            return .cancelled
        }
        return .corruptFile
    }
}
