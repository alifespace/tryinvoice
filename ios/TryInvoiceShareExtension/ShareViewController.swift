import SwiftUI
import UIKit

/// Share Extension 的 UIKit 入口：承载 SwiftUI 表单并结束系统请求。
/// 所有文件入队都交给 `ShareIntakeCoordinator`，本文件不读写业务存储。
final class ShareViewController: UIViewController {
    private let coordinator = ShareIntakeCoordinator()
    private var attachments: [ShareAttachment] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        attachments = ShareAttachment.attachments(from: items)
        embedForm()
    }

    private func embedForm() {
        let form = ShareSheetView(
            attachments: attachments,
            batchOptions: coordinator.loadBatchOptions(),
            isQueueAvailable: coordinator.isQueueAvailable,
            onImport: { [weak self] targetBatchId in
                guard let self = self else { return .empty }
                return await self.importAttachments(targetBatchId: targetBatchId)
            },
            onCancel: { [weak self] in self?.cancelImport() },
            onFinish: { [weak self] in self?.finishImport() }
        )
        let host = UIHostingController(rootView: form)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    private func importAttachments(targetBatchId: UUID?) async -> ShareIntakeResult {
        await coordinator.ingest(attachments: attachments, targetBatchId: targetBatchId)
    }

    private func finishImport() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func cancelImport() {
        extensionContext?.cancelRequest(
            withError: NSError(domain: "TryInvoiceShareExtension", code: NSUserCancelledError)
        )
    }
}
