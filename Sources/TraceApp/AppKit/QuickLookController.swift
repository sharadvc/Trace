import AppKit
import Quartz

/// Native macOS Quick Look controller backed by `QLPreviewPanel`.
@MainActor
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookController()

    private var previewURLs: [URL] = []

    func togglePreview(for url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSSound.beep()
            return
        }
        guard let panel = QLPreviewPanel.shared() else { return }

        if panel.isVisible, previewURLs.first == url {
            panel.orderOut(nil)
            return
        }

        previewURLs = [url]
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func updateIfVisible(for url: URL?) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            panel.orderOut(nil)
            return
        }
        previewURLs = [url]
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let url: URL? = MainActor.assumeIsolated {
            guard index >= 0 && index < previewURLs.count else { return nil }
            return previewURLs[index]
        }
        return url as NSURL?
    }
}
