import QuickLook
import SwiftUI
import UIKit

/// QuickLook 单文件预览；只读取隔离目录内的导出文件，不触碰原始凭证。
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        controller.reloadData()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private let url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(
            _ controller: QLPreviewController,
            previewItemAt index: Int
        ) -> any QLPreviewItem {
            url as NSURL
        }
    }
}

/// 系统分享面板；完成与取消均在主线程一次性回调，由调用方负责关闭 Sheet。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: () -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let coordinator = context.coordinator
        controller.completionWithItemsHandler = { _, completed, _, _ in
            coordinator.finish(completed: completed)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete, onCancel: onCancel)
    }

    final class Coordinator {
        private let onComplete: () -> Void
        private let onCancel: () -> Void
        private var hasFinished = false

        init(onComplete: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.onComplete = onComplete
            self.onCancel = onCancel
        }

        /// 系统可能重复回调，这里保证只触发一次，且统一切回主线程。
        func finish(completed: Bool) {
            guard !hasFinished else {
                return
            }
            hasFinished = true
            DispatchQueue.main.async {
                if completed {
                    self.onComplete()
                } else {
                    self.onCancel()
                }
            }
        }
    }
}
