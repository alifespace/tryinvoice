import Combine
import SwiftUI
import UIKit

/// 导出页：状态展示、预览/分享前过期校验与退出清理；不承载任何业务规则。
struct ExportView: View {
    @StateObject private var viewModel: ExportViewModel
    @Environment(\.dismiss) private var dismiss
    private let batchId: UUID
    private let batchTitle: String
    @State private var sheet: ExportSheet?

    init(batchId: UUID, batchTitle: String, api: any ExportAPI) {
        _viewModel = StateObject(wrappedValue: ExportViewModel(api: api))
        self.batchId = batchId
        self.batchTitle = batchTitle
    }

    var body: some View {
        Form {
            Section {
                Text(batchTitle)
                    .accessibilityIdentifier("export.batchTitle")
                stateContent
            }
        }
        .navigationTitle("导出")
        .sheet(item: $sheet) { item in
            switch item {
            case let .preview(url):
                previewSheet(url)
            case let .share(url):
                shareSheet(url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willTerminateNotification
        )) { _ in
            sheet = nil
            viewModel.handleAppExit()
        }
        .onDisappear {
            guard sheet == nil else {
                return
            }
            viewModel.reset()
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch viewModel.state {
        case .idle:
            idleContent
        case .triggering, .polling, .downloading:
            busyContent
        case .ready:
            readyContent
        case let .failed(error):
            failedContent(error)
        }
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("开始导出") {
                Task { await viewModel.startExport(batchId: batchId) }
            }
            .accessibilityIdentifier("export.start")
        }
    }

    private var busyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case let .polling(_, progress, _) = viewModel.state {
                ProgressView(value: Double(progress), total: 100)
            } else {
                ProgressView()
            }
            Text(statusText)
                .font(.callout)
                .accessibilityIdentifier("export.status")
            Button("取消") {
                viewModel.cancel()
            }
            .accessibilityIdentifier("export.cancel")
        }
    }

    private var statusText: String {
        switch viewModel.state {
        case .triggering:
            "正在启动导出…"
        case let .polling(_, progress, _):
            "正在导出 \(progress)%"
        case .downloading:
            "正在下载导出文件…"
        case .idle, .ready, .failed:
            ""
        }
    }

    @ViewBuilder
    private var readyContent: some View {
        if case let .ready(artifact) = viewModel.state {
            VStack(alignment: .leading, spacing: 8) {
                Text("导出文件已就绪")
                    .accessibilityIdentifier("export.ready")
                Text(artifact.fileURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(countText(artifact))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("预览") {
                presentPreview()
            }
            .accessibilityIdentifier("export.preview")
            Button("分享或保存") {
                presentShare()
            }
            .accessibilityIdentifier("export.share")
            Button("重新导出") {
                Task { await viewModel.retry(batchId: batchId) }
            }
            .accessibilityIdentifier("export.restart")
        }
    }

    private func countText(_ artifact: ExportArtifact) -> String {
        let transactions = artifact.transactionsCount.map { "\($0) 笔" } ?? "—"
        let vouchers = artifact.vouchersCount.map { "\($0) 张" } ?? "—"
        return "交易 \(transactions) · 凭证 \(vouchers)"
    }

    private func failedContent(_ error: ExportError) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(error.userMessage)
                .foregroundStyle(.red)
                .accessibilityIdentifier("export.error")
            Button("重试") {
                Task { await viewModel.retry(batchId: batchId) }
            }
            .accessibilityIdentifier("export.retry")
            Button("返回") {
                viewModel.reset()
                dismiss()
            }
            .accessibilityIdentifier("export.exit")
        }
    }

    private func presentPreview() {
        guard let url = viewModel.validateBeforeShare() else {
            return
        }
        sheet = .preview(url)
    }

    private func presentShare() {
        guard let url = viewModel.validateBeforeShare() else {
            return
        }
        sheet = .share(url)
    }

    private func previewSheet(_ url: URL) -> some View {
        NavigationStack {
            QuickLookPreview(url: url)
                .ignoresSafeArea()
                .navigationTitle("预览")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") {
                            sheet = nil
                        }
                        .accessibilityIdentifier("export.preview.close")
                    }
                }
        }
    }

    private func shareSheet(_ url: URL) -> some View {
        ShareSheet(items: [url]) {
            sheet = nil
            viewModel.handleShareCompleted()
        } onCancel: {
            sheet = nil
            viewModel.handleShareCancelled()
        }
    }

    private enum ExportSheet: Identifiable {
        case preview(URL)
        case share(URL)

        var id: String {
            switch self {
            case let .preview(url):
                "preview-\(url.absoluteString)"
            case let .share(url):
                "share-\(url.absoluteString)"
            }
        }
    }
}
