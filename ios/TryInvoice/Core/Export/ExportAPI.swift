import Foundation

/// 导出接口的最小协议面，便于用确定性桩替换真实网络。
protocol ExportAPI: Sendable {
    func triggerExport(batchId: UUID) async throws -> ExportOut
    func getExportJob(jobId: UUID) async throws -> JobOut
    func downloadExport(from url: URL) async throws -> Data
}
