import SwiftUI

/// Share Extension 轻量表单：展示附件数、可选目标批次与导入结果，不访问网络。
struct ShareSheetView: View {
    let attachments: [ShareAttachment]
    let batchOptions: [SharedBatchOption]
    let isQueueAvailable: Bool
    let onImport: (UUID?) async -> ShareIntakeResult
    let onCancel: () -> Void
    let onFinish: () -> Void

    @State private var selectedBatchId: UUID?
    @State private var phase: Phase = .idle

    private enum Phase: Equatable {
        case idle
        case importing
        case finished(ShareIntakeResult)

        var isImporting: Bool {
            if case .importing = self { return true }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                attachmentsSection
                batchSection
                if !isQueueAvailable {
                    Section {
                        Text("共享队列暂不可用，请先在主 App 登录并完成一次启动后再试。")
                            .foregroundStyle(.secondary)
                    }
                }
                if case .finished(let result) = phase {
                    resultSection(result)
                }
            }
            .navigationTitle("导入 TryInvoice")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    actionButton
                }
            }
        }
    }

    private var attachmentsSection: some View {
        Section("待导入") {
            if attachments.isEmpty {
                Text("没有可导入的附件。")
            } else {
                LabeledContent("附件数量", value: "\(attachments.count)")
                ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
                    Text(attachment.displayName)
                        .lineLimit(1)
                }
            }
        }
    }

    private var batchSection: some View {
        Section("目标批次") {
            Picker("批次", selection: $selectedBatchId) {
                Text("自动归入当日待处理批次").tag(UUID?.none)
                ForEach(batchOptions, id: \.id) { option in
                    Text(option.title).tag(UUID?.some(option.id))
                }
            }
        }
    }

    private func resultSection(_ result: ShareIntakeResult) -> some View {
        Section("导入结果") {
            Text("新增 \(result.importedCount) 个，重复 \(result.duplicateCount) 个，未导入 \(result.rejectedCount) 个。")
            if let error = result.firstError {
                Text(error.userMessage)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if case .finished = phase {
            Button("完成", action: onFinish)
        } else {
            Button("导入") {
                Task { await runImport() }
            }
            .disabled(!canImport)
        }
    }

    private var canImport: Bool {
        isQueueAvailable && !attachments.isEmpty && !phase.isImporting
    }

    private func runImport() async {
        phase = .importing
        phase = .finished(await onImport(selectedBatchId))
    }
}
