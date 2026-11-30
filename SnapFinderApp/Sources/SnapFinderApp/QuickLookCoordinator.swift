import AppKit
import Quartz

final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()

    private var previewURLs: [URL] = []

    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    func togglePreview(for urls: [URL]) {
        guard !urls.isEmpty else {
            closeIfVisible()
            return
        }

        if isVisible {
            if previewURLs == urls {
                QLPreviewPanel.shared().orderOut(nil)
                return
            } else {
                previewURLs = urls
                QLPreviewPanel.shared().reloadData()
                elevatePanel()
                return
            }
        }

        previewURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        elevatePanel()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    func updateIfVisible(for urls: [URL]) {
        guard isVisible, !urls.isEmpty else { return }
        previewURLs = urls
        QLPreviewPanel.shared().reloadData()
        elevatePanel()
    }

    func closeIfVisible() {
        if isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }
    }

    private func elevatePanel() {
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    }

    // MARK: - QLPreviewPanelDataSource
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard index >= 0 && index < previewURLs.count else { return nil }
        return previewURLs[index] as NSURL
    }

    // MARK: - QLPreviewPanelDelegate
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown {
            // 空格或 Esc 关闭预览
            if event.keyCode == 49 || event.keyCode == 53 {
                panel.orderOut(nil)
                return true
            }
            // 单文件预览时，上下左右方向键切换主列表文件；多文件预览时交还给原生面板翻页
            if previewURLs.count <= 1 && [123, 124, 125, 126].contains(event.keyCode) {
                NotificationCenter.default.post(
                    name: .snapFinderPreviewNavigate,
                    object: nil,
                    userInfo: ["keyCode": event.keyCode]
                )
                return true
            }
        }
        return false
    }
}

extension Notification.Name {
    static let snapFinderPreviewNavigate = Notification.Name("snapFinderPreviewNavigate")
}
