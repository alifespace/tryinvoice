import Foundation

/// 共享队列中的一条待入库记录；JSON 清单与同名 payload 共同构成一条有效条目。
struct SharedQueueEntry: Codable, Equatable, Sendable {
    let id: UUID
    let originalName: String
    let fileExtension: String
    let sha256: String
    let sizeBytes: Int
    let targetBatchId: UUID?
    let enqueuedAt: Date
}

/// Share Extension 展示给用户的目标批次快照；只含展示与本地 ID，不含票据内容。
struct SharedBatchOption: Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let batchDate: String
}

/// 一次队列扫描的结果：有效条目按入队时间升序，异常产物已移入隔离目录。
struct SharedQueueScanResult: Equatable, Sendable {
    let entries: [SharedQueueEntry]
    let quarantinedCount: Int

    static let empty = SharedQueueScanResult(entries: [], quarantinedCount: 0)
}

/// App Group 共享待入库队列。仅使用 Foundation 原子文件操作与 `FileHasher`，
/// 严禁 `import SwiftData`；主 App 消费后再写入自己的离线库。
struct SharedQueueStore {
    let root: URL
    private let fileManager: FileManager

    init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    /// App Group 容器不可用时返回 nil（如未签名模拟器），调用方应保持功能关闭而非崩溃。
    static func appGroupStore(fileManager: FileManager = .default) -> SharedQueueStore? {
        guard let container = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: SharedQueueConstants.appGroupIdentifier
        ) else {
            return nil
        }
        return SharedQueueStore(root: container, fileManager: fileManager)
    }

    var queueDirectory: URL {
        root.appendingPathComponent(SharedQueueConstants.queueDirectoryName, isDirectory: true)
    }

    var pendingDirectory: URL {
        queueDirectory.appendingPathComponent(SharedQueueConstants.pendingDirectoryName, isDirectory: true)
    }

    var quarantineDirectory: URL {
        queueDirectory.appendingPathComponent(SharedQueueConstants.quarantineDirectoryName, isDirectory: true)
    }

    private var snapshotURL: URL {
        queueDirectory.appendingPathComponent(SharedQueueConstants.batchSnapshotFileName)
    }

    func payloadURL(for entry: SharedQueueEntry) -> URL {
        pendingDirectory.appendingPathComponent(
            "\(entry.id.uuidString).\(entry.fileExtension.lowercased())"
        )
    }

    func manifestURL(for entry: SharedQueueEntry) -> URL {
        pendingDirectory.appendingPathComponent("\(entry.id.uuidString).json")
    }

    /// 校验扩展名、大小（1 字节…20MB）与文件头魔数后，原子写入 payload 与 JSON 清单。
    /// 同哈希 + 同目标批次已存在有效条目时直接返回既有条目，保证重复投递幂等。
    @discardableResult
    func enqueue(
        fileAt source: URL,
        originalName: String,
        targetBatchId: UUID?,
        now: Date = Date()
    ) throws -> SharedQueueEntry {
        let fileExtension = (originalName as NSString).pathExtension.lowercased()
        guard SharedQueueConstants.allowedExtensions.contains(fileExtension) else {
            throw ImportError.unsupportedType
        }
        let sizeBytes = try fileSize(at: source)
        guard sizeBytes > 0, sizeBytes <= SharedQueueConstants.maxFileBytes else {
            throw ImportError.fileTooLarge
        }
        try validateMagic(at: source, fileExtension: fileExtension)
        let sha256 = try hash(of: source)
        try createDirectories()
        if let existing = existingEntry(sha256: sha256, targetBatchId: targetBatchId) {
            return existing
        }

        let entry = SharedQueueEntry(
            id: UUID(),
            originalName: Self.sanitizedName(originalName, fileExtension: fileExtension),
            fileExtension: fileExtension,
            sha256: sha256,
            sizeBytes: sizeBytes,
            targetBatchId: targetBatchId,
            enqueuedAt: now
        )
        let payload = payloadURL(for: entry)
        let temp = pendingDirectory.appendingPathComponent(".tmp-\(UUID().uuidString)")
        do {
            try fileManager.copyItem(at: source, to: temp)
            try fileManager.moveItem(at: temp, to: payload)
            try writeManifest(entry)
        } catch {
            try? fileManager.removeItem(at: temp)
            try? fileManager.removeItem(at: payload)
            try? fileManager.removeItem(at: manifestURL(for: entry))
            throw ImportError.corruptFile
        }
        return entry
    }

    /// 扫描待处理目录：有效条目按 `enqueuedAt` 升序返回；半写临时文件、坏 JSON、
    /// 缺失 payload、路径逃逸清单与孤立 payload 全部移入隔离目录并计数。
    func scanPending() -> SharedQueueScanResult {
        guard (try? createDirectories()) != nil,
              let names = try? fileManager.contentsOfDirectory(atPath: pendingDirectory.path)
        else {
            return .empty
        }

        let inventory = inventoryPending(names: names)
        var scanned = collectEntries(from: inventory)
        var quarantinedCount = inventory.quarantinedCount + scanned.quarantinedCount
        for name in inventory.payloads.subtracting(scanned.referencedPayloads) {
            quarantinedCount += quarantineFile(named: name) ? 1 : 0
        }

        scanned.entries.sort {
            ($0.enqueuedAt, $0.id.uuidString) < ($1.enqueuedAt, $1.id.uuidString)
        }
        return SharedQueueScanResult(entries: scanned.entries, quarantinedCount: quarantinedCount)
    }

    /// 删除已消费条目的 payload 与清单；缺失视为已清理。
    func remove(_ entry: SharedQueueEntry) {
        try? fileManager.removeItem(at: payloadURL(for: entry))
        try? fileManager.removeItem(at: manifestURL(for: entry))
    }

    /// 将不可恢复条目移入隔离目录；保留现场供后续诊断，不影响其他条目。
    func quarantine(_ entry: SharedQueueEntry) {
        _ = quarantineFile(at: payloadURL(for: entry))
        _ = quarantineFile(at: manifestURL(for: entry))
    }

    /// 原子写批次快照供 Share Extension 选择目标批次。
    func writeBatchSnapshots(_ options: [SharedBatchOption]) throws {
        try createDirectories()
        let data: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            data = try encoder.encode(options)
        } catch {
            throw ImportError.corruptFile
        }

        let temp = queueDirectory.appendingPathComponent(".tmp-\(UUID().uuidString)")
        do {
            try data.write(to: temp)
            if fileManager.fileExists(atPath: snapshotURL.path) {
                _ = try fileManager.replaceItemAt(snapshotURL, withItemAt: temp)
            } else {
                try fileManager.moveItem(at: temp, to: snapshotURL)
            }
        } catch {
            try? fileManager.removeItem(at: temp)
            throw ImportError.corruptFile
        }
    }

    /// 缺失或损坏的快照一律返回空列表，由调用方回退为默认待处理队列。
    func readBatchSnapshots() -> [SharedBatchOption] {
        guard let data = try? Data(contentsOf: snapshotURL),
              let options = try? JSONDecoder().decode([SharedBatchOption].self, from: data)
        else {
            return []
        }
        return options
    }

    // MARK: - Manifest

    private struct PendingInventory {
        var manifests: [String] = []
        var payloads = Set<String>()
        var quarantinedCount = 0
    }

    private struct ScannedManifests {
        var entries: [SharedQueueEntry] = []
        var referencedPayloads = Set<String>()
        var quarantinedCount = 0
    }

    private func inventoryPending(names: [String]) -> PendingInventory {
        var inventory = PendingInventory()
        for name in names.sorted() {
            if name.hasPrefix(".tmp-") {
                inventory.quarantinedCount += quarantineFile(named: name) ? 1 : 0
            } else if name.hasSuffix(".json") {
                inventory.manifests.append(name)
            } else {
                inventory.payloads.insert(name)
            }
        }
        return inventory
    }

    private func collectEntries(from inventory: PendingInventory) -> ScannedManifests {
        var scanned = ScannedManifests()
        for name in inventory.manifests {
            guard let entry = decodeManifest(named: name),
                  entryMatchesFile(named: name, entry: entry),
                  let payloadName = servablePayloadName(entry: entry),
                  inventory.payloads.contains(payloadName)
            else {
                scanned.quarantinedCount += quarantineFile(named: name) ? 1 : 0
                continue
            }
            scanned.referencedPayloads.insert(payloadName)
            scanned.entries.append(entry)
        }
        return scanned
    }

    private func writeManifest(_ entry: SharedQueueEntry) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(entry)
        let temp = pendingDirectory.appendingPathComponent(".tmp-\(UUID().uuidString).json")
        try data.write(to: temp)
        try fileManager.moveItem(at: temp, to: manifestURL(for: entry))
    }

    private func decodeManifest(named name: String) -> SharedQueueEntry? {
        let url = pendingDirectory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SharedQueueEntry.self, from: data)
    }

    private func entryMatchesFile(named name: String, entry: SharedQueueEntry) -> Bool {
        (name as NSString).deletingPathExtension == entry.id.uuidString
    }

    /// 计算 payload 文件名并拒绝任何可逃逸待处理目录的扩展名。
    private func servablePayloadName(entry: SharedQueueEntry) -> String? {
        let fileExtension = entry.fileExtension.lowercased()
        guard SharedQueueConstants.allowedExtensions.contains(fileExtension),
              !fileExtension.contains("/"),
              !fileExtension.contains("..")
        else {
            return nil
        }
        let payloadName = "\(entry.id.uuidString).\(fileExtension)"
        guard payloadMatches(entry, named: payloadName) else { return nil }
        return payloadName
    }

    private func payloadMatches(_ entry: SharedQueueEntry, named name: String) -> Bool {
        let url = pendingDirectory.appendingPathComponent(name)
        guard url.standardizedFileURL.path.hasPrefix(pendingDirectory.standardizedFileURL.path + "/"),
              let size = try? fileSize(at: url)
        else {
            return false
        }
        return size == entry.sizeBytes
    }

    private func existingEntry(sha256: String, targetBatchId: UUID?) -> SharedQueueEntry? {
        guard let names = try? fileManager.contentsOfDirectory(atPath: pendingDirectory.path) else {
            return nil
        }
        for name in names.sorted() where name.hasSuffix(".json") {
            guard let entry = decodeManifest(named: name),
                  entry.sha256 == sha256,
                  entry.targetBatchId == targetBatchId,
                  entryMatchesFile(named: name, entry: entry),
                  fileManager.fileExists(atPath: payloadURL(for: entry).path)
            else {
                continue
            }
            return entry
        }
        return nil
    }

    // MARK: - File helpers

    private func createDirectories() throws {
        try fileManager.createDirectory(at: pendingDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
    }

    /// 隔离目录内使用随机前缀避免同名冲突；返回是否真的发生了移动。
    private func quarantineFile(named name: String) -> Bool {
        quarantineFile(at: pendingDirectory.appendingPathComponent(name))
    }

    private func quarantineFile(at url: URL) -> Bool {
        guard fileManager.fileExists(atPath: url.path),
              (try? fileManager.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)) != nil
        else {
            return false
        }
        let destination = quarantineDirectory.appendingPathComponent(
            "\(UUID().uuidString)-\(url.lastPathComponent)"
        )
        do {
            try fileManager.moveItem(at: url, to: destination)
            return true
        } catch {
            return false
        }
    }

    private func fileSize(at url: URL) throws -> Int {
        do {
            let target = url.resolvingSymlinksInPath()
            let values = try target.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let size = values.fileSize else {
                throw ImportError.corruptFile
            }
            return size
        } catch let error as ImportError {
            throw error
        } catch {
            throw ImportError.corruptFile
        }
    }

    private func hash(of url: URL) throws -> String {
        do {
            return try FileHasher.sha256(of: url)
        } catch {
            throw ImportError.corruptFile
        }
    }

    private func validateMagic(at url: URL, fileExtension: String) throws {
        let header: [UInt8]
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: SharedQueueConstants.headerByteCount) else {
                throw ImportError.corruptFile
            }
            header = [UInt8](data)
        } catch let error as ImportError {
            throw error
        } catch {
            throw ImportError.corruptFile
        }
        guard Self.matchesMagic(header, fileExtension: fileExtension) else {
            throw ImportError.corruptFile
        }
    }

    private static func matchesMagic(_ header: [UInt8], fileExtension: String) -> Bool {
        switch fileExtension {
        case "jpg", "jpeg":
            return header.starts(with: [0xFF, 0xD8, 0xFF])
        case "png":
            return header.starts(with: [0x89, 0x50, 0x4E, 0x47])
        case "pdf":
            return header.starts(with: Array("%PDF-".utf8))
        case "heic":
            guard header.count >= 12, Array(header[4..<8]) == Array("ftyp".utf8) else {
                return false
            }
            return SharedQueueConstants.heicBrands.contains(
                String(decoding: header[8..<12], as: UTF8.self)
            )
        default:
            return false
        }
    }

    /// 清单中的原文件名只用于展示与扩展名校验；去掉路径成分并确保扩展名与 payload 一致。
    private static func sanitizedName(_ name: String, fileExtension: String) -> String {
        let base = (name as NSString).lastPathComponent
        guard !base.isEmpty else { return "shared.\(fileExtension)" }
        guard (base as NSString).pathExtension.lowercased() != fileExtension else { return base }
        return "\(base).\(fileExtension)"
    }
}
