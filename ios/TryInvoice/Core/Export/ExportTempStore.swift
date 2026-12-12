import Foundation

/// 导出文件的隔离临时目录。与只读原始凭证仓库 `RawVault` 完全分离，可整体清理。
struct ExportTempStore: Sendable {
    static let directoryName = "TryInvoiceExports"
    static let fallbackFilename = "export.zip"

    let root: URL
    private let idProvider: @Sendable () -> UUID

    static var defaultRoot: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    init(
        root: URL = ExportTempStore.defaultRoot,
        idProvider: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.root = root
        self.idProvider = idProvider
    }

    /// 写入导出数据，返回隔离目录内的文件 URL；文件名只保留安全末段并加 UUID 前缀。
    func writeExport(data: Data, suggestedFilename: String) throws -> URL {
        do {
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
        } catch {
            throw ExportError.downloadFailed
        }
        let prefix = idProvider().uuidString.lowercased()
        let url = root.appendingPathComponent("\(prefix)-\(Self.safeFilename(suggestedFilename))")
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            throw ExportError.downloadFailed
        }
        return url
    }

    /// 仅删除隔离目录内的文件；越界路径直接忽略，重复删除幂等。
    func remove(at url: URL) {
        guard isInsideRoot(url) else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    /// 清空隔离目录内的全部条目；目录不存在时幂等无操作。
    func cleanupAll() {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        )) ?? []
        for entry in entries {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// 当前可分享的临时文件，按文件名排序以便确定性断言。
    func activeFiles() -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        )) ?? []
        return entries
            .filter { isRegularFile($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private func isInsideRoot(_ candidate: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        return candidatePath.hasPrefix(rootPath + "/")
    }

    /// 去掉目录成分，拒绝 `.`、`..` 与空白名，防止路径穿越与空文件名。
    private static func safeFilename(_ suggested: String) -> String {
        let candidate = (suggested as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, candidate != ".", candidate != ".." else {
            return fallbackFilename
        }
        return candidate
    }
}
