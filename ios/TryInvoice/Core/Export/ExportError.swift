import Foundation

/// 导出流程可展示错误。文案固定，不携带预签名 URL、Token、路径或票据原文。
enum ExportError: Error, Equatable, Sendable {
    case conflict
    case notFound
    case urlExpired
    case jobFailed(String)
    case timeout
    case cancelled
    case downloadFailed
    case app(AppError)

    var userMessage: String {
        switch self {
        case .conflict:
            "该批次已导出或正在导出，请稍后重试。"
        case .notFound:
            "导出任务或批次不存在，请刷新后重试。"
        case .urlExpired:
            "下载链接已过期，请重新发起导出。"
        case .jobFailed:
            "导出失败，请检查该批次后重试。"
        case .timeout:
            "导出耗时过长，请稍后重试。"
        case .cancelled:
            "导出已取消。"
        case .downloadFailed:
            "导出文件下载失败，请稍后重试。"
        case .app(let error):
            error.userMessage
        }
    }
}
