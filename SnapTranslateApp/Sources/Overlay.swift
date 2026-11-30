import Cocoa
import SwiftUI

// MARK: - 浮层窗口

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 10
        v.layer?.masksToBounds = true
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct OverlayState {
    enum Phase { case loading, done, info, error }
    var phase: Phase = .loading
    var label = ""
    var original = ""
    var translated = ""
    var message = ""
    var downloadCode: String?
    var showOriginal = false
    var canReplace = false
    var width: CGFloat = 360
    var scrollable = false
    var maxHeight: CGFloat = 440
}

struct OverlayView: View {
    let s: OverlayState
    let onClose: () -> Void
    let onCopy: () -> Void
    let onReplace: () -> Void
    let onToggleOriginal: () -> Void
    let onDownload: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if s.scrollable {
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                content
            }
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 12, trailing: 12))
        .frame(width: s.width, height: s.scrollable ? s.maxHeight : nil, alignment: .topLeading)
        .background(VisualEffectView(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "character.bubble")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(s.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if s.phase == .done && s.canReplace {
                iconButton("arrow.uturn.up", help: "替换选中的原文", action: onReplace)
            }
            iconButton(s.showOriginal ? "text.quote" : "text.alignleft",
                       help: s.showOriginal ? "隐藏原文" : "显示原文", action: onToggleOriginal)
            if s.phase == .done {
                iconButton("doc.on.doc", help: "复制译文", action: onCopy)
            }
            iconButton("xmark", help: "关闭（Esc）", action: onClose)
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch s.phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("翻译中…").foregroundStyle(.secondary)
                }
            case .done:
                Text(s.translated)
                    .font(.system(size: 15))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .info, .error:
                Text(s.message)
                    .font(.system(size: 13))
                    .foregroundStyle(s.phase == .error ? Color.orange : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let code = s.downloadCode {
                    Button("下载「\(Lang.name(code))」语言包") { onDownload(code) }
                        .controlSize(.small)
                }
            }
            if s.showOriginal, !s.original.isEmpty {
                Divider()
                Text(s.original)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 浮层控制器：负责显示、定位到原文正下方、自适应高度

@MainActor
final class OverlayController {
    private let panel: OverlayPanel
    private let hosting: NSHostingView<OverlayView>
    private var state = OverlayState()
    private var anchor: NSRect = .zero
    var onDownload: ((String) -> Void)?
    var onReplace: ((String) -> Void)?

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    init() {
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 80),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hosting = NSHostingView(rootView: OverlayView(s: OverlayState(), onClose: {}, onCopy: {},
                                                      onReplace: {}, onToggleOriginal: {}, onDownload: { _ in }))
        panel.contentView = hosting
    }

    func showLoading(original: String, label: String, anchor: NSRect, canReplace: Bool = false) {
        state.phase = .loading
        state.original = original
        state.translated = ""
        state.message = ""
        state.downloadCode = nil
        state.canReplace = canReplace
        state.label = label
        present(anchor)
    }

    func showResult(_ text: String) {
        state.phase = .done
        state.translated = text
        relayout()
    }

    func showMessage(_ msg: String, isError: Bool, downloadCode: String? = nil,
                     original: String? = nil, label: String? = nil, anchor: NSRect? = nil) {
        state.phase = isError ? .error : .info
        state.message = msg
        state.downloadCode = downloadCode
        if let original { state.original = original }
        if let label { state.label = label }
        if let anchor { present(anchor) } else { relayout() }
    }

    func hide() { panel.orderOut(nil) }

    private func present(_ a: NSRect) {
        anchor = a
        state.width = min(max(a.width, 320), 560)
        relayout()
        panel.orderFrontRegardless()
    }

    private func render() {
        hosting.rootView = OverlayView(
            s: state,
            onClose: { [weak self] in self?.hide() },
            onCopy: { [weak self] in self?.copy() },
            onReplace: { [weak self] in
                guard let self else { return }
                let text = self.state.translated
                self.hide()
                self.onReplace?(text)
            },
            onToggleOriginal: { [weak self] in
                guard let self else { return }
                self.state.showOriginal.toggle()
                self.relayout()
            },
            onDownload: { [weak self] code in self?.onDownload?(code) })
    }

    private func relayout() {
        state.scrollable = false
        state.maxHeight = 440
        render()
        hosting.layoutSubtreeIfNeeded()
        var size = hosting.fittingSize
        if size.height > state.maxHeight {
            state.scrollable = true
            render()
            size.height = state.maxHeight
        }
        size.width = state.width
        position(size)
    }

    private func position(_ size: NSSize) {
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor.insetBy(dx: -1, dy: -1)) }
            ?? Geo.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        var finalSize = size
        let gap: CGFloat = 6
        let margin: CGFloat = 4
        let spaceBelow = anchor.minY - gap - (vf.minY + margin)
        let spaceAbove = (vf.maxY - margin) - (anchor.maxY + gap)

        var y: CGFloat
        if spaceBelow >= finalSize.height {
            // 下方放得下：贴在原文 / 原截图正下方
            y = anchor.minY - gap - finalSize.height
        } else if spaceAbove >= finalSize.height {
            // 下方高度不足、上方放得下：直接翻到正上方紧贴显示
            y = anchor.maxY + gap
        } else if spaceAbove > spaceBelow {
            // 上下都放不下（超长译文）：选空间更大的上方并启用滚动
            let h = max(80, spaceAbove)
            finalSize.height = h
            state.scrollable = true
            state.maxHeight = h
            render()
            y = anchor.maxY + gap
        } else {
            // 上下都放不下且下方空间更大：贴在下方并启用滚动
            let h = max(80, spaceBelow)
            finalSize.height = h
            state.scrollable = true
            state.maxHeight = h
            render()
            y = anchor.minY - gap - finalSize.height
        }

        var x = anchor.minX
        x = min(max(x, vf.minX + margin), vf.maxX - finalSize.width - margin)
        panel.setFrame(NSRect(x: x, y: y, width: finalSize.width, height: finalSize.height), display: true)
    }

    private func copy() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(state.translated, forType: .string)
        SelectionReader.ignoreChangeCount = pb.changeCount
    }
}
