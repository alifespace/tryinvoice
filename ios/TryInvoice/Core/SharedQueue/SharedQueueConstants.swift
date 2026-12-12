import Foundation

/// Share Extension 与主 App 之间的跨进程交接契约。仅使用 App Group 共享目录中的文件，
/// 不共享 SwiftData 容器，避免 SQLite 多进程锁冲突。
enum SharedQueueConstants {
    static let appGroupIdentifier = "group.com.tryinvoice.shared"
    static let queueDirectoryName = "SharedImportQueue"
    static let pendingDirectoryName = "pending"
    static let quarantineDirectoryName = "quarantine"
    static let batchSnapshotFileName = "batches.json"
    static let allowedExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "pdf"]
    static let heicBrands: Set<String> = ["heic", "heix", "mif1", "heif"]
    static let maxFileBytes = 20 * 1024 * 1024
    static let headerByteCount = 12
}
