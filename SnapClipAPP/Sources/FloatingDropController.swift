import Cocoa
import UniformTypeIdentifiers

private final class FloatingDropPanel: NSPanel {
    var onSpaceKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?
    var onArrowKey: ((Int) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: // Space
            onSpaceKey?()
        case 53: // Esc
            onEscapeKey?()
        case 123, 126: // Left / Up
            onArrowKey?(-1)
        case 124, 125: // Right / Down
            onArrowKey?(1)
        default:
            super.keyDown(with: event)
        }
    }
}

private final class PreviewImageView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image = image else { return }
        let imgSize = image.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }

        let inset = bounds.insetBy(dx: 12, dy: 12)
        let scale = min(inset.width / imgSize.width, inset.height / imgSize.height, 1.0)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: inset.minX + (inset.width - drawW) / 2,
            y: inset.minY + (inset.height - drawH) / 2,
            width: drawW,
            height: drawH
        )
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

private final class ClipPreviewPanel: NSPanel {
    var onClose: (() -> Void)?
    var onStep: ((Int) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let prevBtn = NSButton()
    private let nextBtn = NSButton()
    private let closeBtn = NSButton()
    private let imageView = PreviewImageView()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = NSColor.labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        effect.addSubview(titleLabel)

        prevBtn.bezelStyle = .inline
        prevBtn.isBordered = false
        prevBtn.title = ""
        prevBtn.toolTip = "上一张（←）"
        prevBtn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "上一张")
        prevBtn.contentTintColor = NSColor.secondaryLabelColor
        prevBtn.target = self
        prevBtn.action = #selector(handlePrev)
        effect.addSubview(prevBtn)

        nextBtn.bezelStyle = .inline
        nextBtn.isBordered = false
        nextBtn.title = ""
        nextBtn.toolTip = "下一张（→）"
        nextBtn.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "下一张")
        nextBtn.contentTintColor = NSColor.secondaryLabelColor
        nextBtn.target = self
        nextBtn.action = #selector(handleNext)
        effect.addSubview(nextBtn)

        closeBtn.bezelStyle = .inline
        closeBtn.isBordered = false
        closeBtn.title = ""
        closeBtn.toolTip = "关闭预览（空格 / Esc）"
        closeBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭预览")
        closeBtn.contentTintColor = NSColor.tertiaryLabelColor
        closeBtn.target = self
        closeBtn.action = #selector(handleDismissPreview)
        effect.addSubview(closeBtn)

        effect.addSubview(imageView)
        contentView = effect
    }

    func update(image: NSImage, index: Int, total: Int, onScreen screen: NSScreen?) {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let headerH: CGFloat = 34
        let maxW = visible.width * 0.82
        let maxH = visible.height * 0.82 - headerH
        let imgW = max(image.size.width, 1)
        let imgH = max(image.size.height, 1)
        let scale = min(maxW / imgW, maxH / imgH, 1.0)

        let winW = max(340, min(maxW, ceil(imgW * scale) + 28))
        let winH = max(220, min(visible.height * 0.82, ceil(imgH * scale) + headerH + 24))
        let originX = visible.midX - winW / 2
        let originY = visible.midY - winH / 2
        setFrame(NSRect(x: originX, y: originY, width: winW, height: winH), display: true)

        contentView?.frame = NSRect(x: 0, y: 0, width: winW, height: winH)
        titleLabel.frame = NSRect(x: 14, y: winH - headerH + 7, width: winW - 96, height: 18)
        let pxW = Int(round(image.representations.first.map { CGFloat($0.pixelsWide) } ?? imgW))
        let pxH = Int(round(image.representations.first.map { CGFloat($0.pixelsHigh) } ?? imgH))
        let countText = total > 1 ? " (\(index + 1)/\(total))" : ""
        titleLabel.stringValue = "预览\(countText) · \(pxW) × \(pxH) · 空格/Esc 关闭"

        let showNav = total > 1
        prevBtn.isHidden = !showNav
        nextBtn.isHidden = !showNav
        prevBtn.frame = NSRect(x: winW - 74, y: winH - headerH + 7, width: 20, height: 20)
        nextBtn.frame = NSRect(x: winW - 52, y: winH - headerH + 7, width: 20, height: 20)
        closeBtn.frame = NSRect(x: winW - 28, y: winH - headerH + 7, width: 20, height: 20)

        imageView.frame = NSRect(x: 0, y: 0, width: winW, height: winH - headerH)
        imageView.image = image
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49, 53: // Space / Esc
            onClose?()
        case 123, 126: // Left / Up
            onStep?(-1)
        case 124, 125: // Right / Down
            onStep?(1)
        default:
            super.keyDown(with: event)
        }
    }

    @objc private func handlePrev() { onStep?(-1) }
    @objc private func handleNext() { onStep?(1) }
    @objc private func handleDismissPreview() { onClose?() }
}

private struct ClipItem {
    let id = UUID()
    let image: NSImage
    let pngData: Data?
}

private final class ClipCardView: NSView, NSDraggingSource {
    let item: ClipItem
    var onRemove: ((UUID) -> Void)?
    var onSingleClick: ((ClipItem) -> Void)?
    var onDoubleClick: ((ClipItem) -> Void)?
    var onToggleSelect: ((UUID) -> Void)?
    var onRangeSelect: ((UUID) -> Void)?
    var onResolveDragItems: ((ClipItem) -> [ClipItem])?
    var onSaveAs: ((ClipItem) -> Void)?
    var onQuickSave: ((ClipItem) -> Void)?

    var isSelected: Bool = false {
        didSet { updateBorderAndBadge() }
    }

    private var mouseDownEvent: NSEvent?
    private var didStartDrag = false
    private var activeTempURLs: [URL] = []
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    private let removeBtn = NSButton()
    private let selectedBadge = NSImageView()

    override var mouseDownCanMoveWindow: Bool { false }

    init(frame frameRect: NSRect, item: ClipItem, isSelected: Bool = false) {
        self.item = item
        self.isSelected = isSelected
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.16).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

        // 左上角多选勾选角标
        selectedBadge.frame = NSRect(x: 5, y: frameRect.height - 23, width: 18, height: 18)
        selectedBadge.autoresizingMask = [.maxXMargin, .minYMargin]
        if let sym = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "已选中") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            selectedBadge.image = sym.withSymbolConfiguration(cfg)
            selectedBadge.contentTintColor = NSColor.controlAccentColor
        }
        selectedBadge.wantsLayer = true
        selectedBadge.layer?.backgroundColor = NSColor.white.cgColor
        selectedBadge.layer?.cornerRadius = 9
        selectedBadge.isHidden = !isSelected
        addSubview(selectedBadge)

        removeBtn.frame = NSRect(x: frameRect.width - 22, y: frameRect.height - 22, width: 18, height: 18)
        removeBtn.autoresizingMask = [.minXMargin, .minYMargin]
        removeBtn.bezelStyle = .inline
        removeBtn.isBordered = false
        removeBtn.title = ""
        if let sym = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "移除此图") {
            removeBtn.image = sym
            removeBtn.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        } else {
            removeBtn.title = "×"
        }
        removeBtn.target = self
        removeBtn.action = #selector(handleRemove)
        removeBtn.isHidden = true
        addSubview(removeBtn)

        updateBorderAndBadge()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderAndBadge() {
        selectedBadge.isHidden = !isSelected
        if isSelected {
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.borderWidth = 2.5
        } else if isHovered {
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
            layer?.borderWidth = 1.5
        } else {
            layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            layer?.borderWidth = 1
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        removeBtn.isHidden = false
        updateBorderAndBadge()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        removeBtn.isHidden = true
        updateBorderAndBadge()
    }

    @objc private func handleRemove() {
        onRemove?(item.id)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()

        let saveAsItem = NSMenuItem(title: "保存图片…（选择位置）", action: #selector(handleContextSaveAs), keyEquivalent: "")
        saveAsItem.target = self
        m.addItem(saveAsItem)

        let quickSaveItem = NSMenuItem(title: "快速保存到默认截屏目录", action: #selector(handleContextQuickSave), keyEquivalent: "")
        quickSaveItem.target = self
        m.addItem(quickSaveItem)

        m.addItem(NSMenuItem.separator())

        let previewItem = NSMenuItem(title: "预览大图", action: #selector(handleContextPreview), keyEquivalent: "")
        previewItem.target = self
        m.addItem(previewItem)

        let copyItem = NSMenuItem(title: "复制到剪贴板", action: #selector(handleContextCopy), keyEquivalent: "")
        copyItem.target = self
        m.addItem(copyItem)

        m.addItem(NSMenuItem.separator())

        let removeItem = NSMenuItem(title: "移除此图", action: #selector(handleRemove), keyEquivalent: "")
        removeItem.target = self
        m.addItem(removeItem)

        return m
    }

    @objc private func handleContextSaveAs() {
        onSaveAs?(item)
    }

    @objc private func handleContextQuickSave() {
        onQuickSave?(item)
    }

    @objc private func handleContextPreview() {
        onDoubleClick?(item)
    }

    @objc private func handleContextCopy() {
        onSingleClick?(item)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let imgSize = item.image.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }

        let insetBounds = bounds.insetBy(dx: 4, dy: 4)
        let scale = min(insetBounds.width / imgSize.width, insetBounds.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: insetBounds.minX + (insetBounds.width - drawW) / 2,
            y: insetBounds.minY + (insetBounds.height - drawH) / 2,
            width: drawW,
            height: drawH
        )
        item.image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        didStartDrag = false
        NSCursor.closedHand.push()
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        if !didStartDrag {
            if event.modifierFlags.contains(.command) {
                onToggleSelect?(item.id)
            } else if event.modifierFlags.contains(.shift) {
                onRangeSelect?(item.id)
            } else if event.clickCount == 2 {
                onDoubleClick?(item)
            } else {
                onSingleClick?(item)
            }
        }
        mouseDownEvent = nil
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let startEvent = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - startEvent.locationInWindow.x
        let dy = event.locationInWindow.y - startEvent.locationInWindow.y
        if hypot(dx, dy) < 3 { return }

        didStartDrag = true
        let dragTargets = onResolveDragItems?(item) ?? [item]
        var tempEntries: [(ClipItem, URL)] = []
        for (idx, target) in dragTargets.enumerated() {
            if let url = writeTempPNG(for: target, index: idx) {
                tempEntries.append((target, url))
            }
        }
        guard !tempEntries.isEmpty else { return }
        activeTempURLs = tempEntries.map { $0.1 }

        let allPaths = activeTempURLs.map { $0.path }
        var draggingItems: [NSDraggingItem] = []

        for (idx, entry) in tempEntries.enumerated() {
            let (clip, url) = entry
            let pbItem = NSPasteboardItem()
            pbItem.setData(url.dataRepresentation, forType: .fileURL)
            if idx == 0 {
                pbItem.setPropertyList(allPaths, forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
            }
            if let data = clip.pngData {
                pbItem.setData(data, forType: .png)
            }

            let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
            let offsetX = CGFloat(min(idx, 4)) * 7.0
            let offsetY = -CGFloat(min(idx, 4)) * 6.0
            let previewFrame = NSRect(origin: NSPoint(x: offsetX, y: offsetY), size: bounds.size)
            draggingItem.setDraggingFrame(previewFrame, contents: clip.image)
            draggingItems.append(draggingItem)
        }

        beginDraggingSession(with: draggingItems, event: startEvent, source: self)
    }

    private func writeTempPNG(for clip: ClipItem, index: Int) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let fileName = "SnapClip_\(formatter.string(from: Date()))_\(index + 1).png"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        if let data = clip.pngData {
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }

        if let tiff = clip.image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let data = rep.representation(using: .png, properties: [:]) {
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }
        return nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return [.copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        NSCursor.pop()
        mouseDownEvent = nil
        didStartDrag = false

        let urlsToClean = activeTempURLs
        activeTempURLs = []
        if !urlsToClean.isEmpty {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6.0) {
                for url in urlsToClean {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }
}

/// 清空后保留的空图片占位格（居中显示灰色图片图标）
private final class EmptyPlaceholderCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.10).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 柔和虚线内边框
        ctx.saveGState()
        let insetRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let borderPath = CGPath(roundedRect: insetRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.addPath(borderPath)
        ctx.strokePath()
        ctx.restoreGState()

        // 居中绘制灰色图片图标
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 28, weight: .light)
        if let baseImg = NSImage(systemSymbolName: "photo", accessibilityDescription: "暂无截图"),
           let configured = baseImg.withSymbolConfiguration(symbolConfig) {
            let iconSize = configured.size
            let drawRect = NSRect(
                x: (bounds.width - iconSize.width) / 2,
                y: (bounds.height - iconSize.height) / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            // 着色为柔和灰色
            let tinted = NSImage(size: iconSize)
            tinted.lockFocus()
            configured.draw(in: NSRect(origin: .zero, size: iconSize), from: .zero, operation: .sourceOver, fraction: 1.0)
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).set()
            NSRect(origin: .zero, size: iconSize).fill(using: .sourceAtop)
            tinted.unlockFocus()
            tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }
}

/// 截屏后的悬浮临时剪切板：可多次截屏暂存，拖动任意一张到 Antigravity 聊天框，关闭即清空
final class FloatingDropController {
    private static let enabledDefaultsKey = "floatingDropCardEnabled"
    private static let horizontalDefaultsKey = "floatingDropHorizontalMode"

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledDefaultsKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledDefaultsKey)
            if !newValue {
                dismissAndClear()
            }
        }
    }

    var isHorizontal: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.horizontalDefaultsKey) == nil {
                return true // 默认横式，放在屏幕底部居中
            }
            return UserDefaults.standard.bool(forKey: Self.horizontalDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.horizontalDefaultsKey)
            if isShowing {
                relayoutAndPresent(resetPosition: true)
            }
        }
    }

    var onStateChanged: ((Bool) -> Void)?

    var isShowing: Bool {
        return panel?.isVisible == true
    }

    private var items: [ClipItem] = []
    private var selectedIDs: Set<UUID> = []
    private var savedIDs: Set<UUID> = []
    private var lastSelectedAnchorID: UUID?
    private var panel: FloatingDropPanel?
    private var previewPanel: ClipPreviewPanel?
    private var previewingItemID: UUID?
    private var titleLabel: NSTextField?
    private var saveBtn: NSButton?
    private var clearBtn: NSButton?
    private var layoutToggleBtn: NSButton?
    private var closeBtn: NSButton?
    private var scrollView: NSScrollView?
    private var stackDocumentView: NSView?
    private var lastScreen: NSScreen?

    func show(image: NSImage, pngData: Data?, onScreen screen: NSScreen? = nil) {
        guard isEnabled else { return }

        if let s = screen {
            lastScreen = s
        }
        let newItem = ClipItem(image: image, pngData: pngData)
        items.insert(newItem, at: 0)

        relayoutAndPresent()
    }

    func dismiss() {
        dismissAndClear()
    }

    func dismissAndClear() {
        closePreview()
        items.removeAll()
        selectedIDs.removeAll()
        savedIDs.removeAll()
        lastSelectedAnchorID = nil
        panel?.orderOut(nil)
        panel = nil
        titleLabel = nil
        saveBtn = nil
        clearBtn = nil
        layoutToggleBtn = nil
        closeBtn = nil
        scrollView = nil
        stackDocumentView = nil
        onStateChanged?(false)
    }

    /// 一键清空内容，但保留窗口与 1 个灰色图片占位格，方便继续按 ⌥ 截新图
    func clearItemsKeepingWindow() {
        guard !items.isEmpty else { return }
        closePreview()
        items.removeAll()
        selectedIDs.removeAll()
        savedIDs.removeAll()
        lastSelectedAnchorID = nil
        relayoutAndPresent()
    }

    private func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
        selectedIDs.remove(id)
        savedIDs.remove(id)
        if lastSelectedAnchorID == id {
            lastSelectedAnchorID = nil
        }
        if previewingItemID == id {
            closePreview()
        }
        relayoutAndPresent()
    }

    private func toggleSelectItem(id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
            lastSelectedAnchorID = id
        }
        panel?.makeKey()
        syncSelectionUI()
    }

    private func rangeSelectItem(to targetID: UUID) {
        guard let targetIdx = items.firstIndex(where: { $0.id == targetID }) else { return }
        guard let anchorID = lastSelectedAnchorID,
              let anchorIdx = items.firstIndex(where: { $0.id == anchorID }) else {
            selectedIDs = [targetID]
            lastSelectedAnchorID = targetID
            panel?.makeKey()
            syncSelectionUI()
            return
        }
        let lower = min(anchorIdx, targetIdx)
        let upper = max(anchorIdx, targetIdx)
        for i in lower...upper {
            selectedIDs.insert(items[i].id)
        }
        panel?.makeKey()
        syncSelectionUI()
    }

    private func togglePreviewForCurrentSelection() {
        if previewPanel?.isVisible == true {
            closePreview()
            return
        }
        guard !items.isEmpty else { return }
        if let anchor = lastSelectedAnchorID,
           let item = items.first(where: { $0.id == anchor && selectedIDs.contains($0.id) }) {
            openPreview(for: item)
        } else if let firstSelected = items.first(where: { selectedIDs.contains($0.id) }) {
            openPreview(for: firstSelected)
        } else if let first = items.first {
            openPreview(for: first)
        }
    }

    private func openPreview(for item: ClipItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        previewingItemID = item.id

        let pp = previewPanel ?? {
            let created = ClipPreviewPanel()
            created.onClose = { [weak self] in
                self?.closePreview()
            }
            created.onStep = { [weak self] delta in
                self?.stepPreview(by: delta)
            }
            self.previewPanel = created
            return created
        }()

        pp.update(image: item.image, index: idx, total: items.count, onScreen: lastScreen)
        pp.makeKeyAndOrderFront(nil)
    }

    private func stepPreview(by delta: Int) {
        guard !items.isEmpty else {
            closePreview()
            return
        }
        let currentIdx = previewingItemID.flatMap { id in items.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIdx = (currentIdx + delta + items.count) % items.count
        let nextItem = items[nextIdx]
        selectedIDs = [nextItem.id]
        lastSelectedAnchorID = nextItem.id
        syncSelectionUI()
        openPreview(for: nextItem)
    }

    private func closePreview() {
        previewPanel?.orderOut(nil)
        previewingItemID = nil
        if panel?.isVisible == true {
            panel?.makeKey()
        }
    }

    private func resolveDragItems(startingFrom draggedItem: ClipItem) -> [ClipItem] {
        if selectedIDs.contains(draggedItem.id) && selectedIDs.count > 1 {
            // 按当前列表顺序返回所有已选截图，支持一次拖入多张
            let ordered = items.filter { selectedIDs.contains($0.id) }
            return ordered.isEmpty ? [draggedItem] : ordered
        }
        return [draggedItem]
    }

    private func currentHeaderTitle() -> String {
        if selectedIDs.isEmpty {
            return "临时剪切板 (\(items.count))"
        }
        return "临时剪切板 (\(items.count)) · 已选 \(selectedIDs.count)"
    }

    /// 获取 macOS 系统默认截屏保存目录（未自定义时默认桌面）
    private func systemScreenshotDirectory() -> URL {
        if let customLoc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !customLoc.isEmpty {
            let expanded = (customLoc as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private func pngData(for item: ClipItem) -> Data? {
        if let data = item.pngData { return data }
        if let tiff = item.image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    private func makeUniqueFileURL(in dir: URL, baseName: String) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(baseName).png")
        var idx = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName)_\(idx).png")
            idx += 1
        }
        return candidate
    }

    private func flashStatusMessage(_ message: String) {
        titleLabel?.stringValue = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.isShowing else { return }
            self.titleLabel?.stringValue = self.currentHeaderTitle()
        }
    }

    /// 保存当前已选图片（若未选中则保存全部）到系统默认截屏目录；已保存过的图片不再重复写入并给出提示
    private func saveSelectedOrAllToDefaultDirectory() {
        guard !items.isEmpty else { return }
        let targets: [ClipItem]
        if !selectedIDs.isEmpty {
            let ordered = items.filter { selectedIDs.contains($0.id) }
            targets = ordered.isEmpty ? items : ordered
        } else {
            targets = items
        }

        let unsaved = targets.filter { !savedIDs.contains($0.id) }
        if unsaved.isEmpty {
            flashStatusMessage("图片已保存 ✓")
            return
        }

        let dir = systemScreenshotDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())

        var savedCount = 0
        for (idx, clip) in unsaved.enumerated() {
            guard let data = pngData(for: clip) else { continue }
            let base = unsaved.count > 1 ? "SnapClip_\(stamp)_\(idx + 1)" : "SnapClip_\(stamp)"
            let url = makeUniqueFileURL(in: dir, baseName: base)
            if (try? data.write(to: url, options: .atomic)) != nil {
                savedIDs.insert(clip.id)
                savedCount += 1
            }
        }

        if savedCount > 0 {
            let folderName = FileManager.default.displayName(atPath: dir.path)
            let skipped = targets.count - unsaved.count
            if skipped > 0 {
                flashStatusMessage("已保存 \(savedCount) 张至\(folderName)（\(skipped) 张已保存）✓")
            } else {
                flashStatusMessage("已保存 \(savedCount) 张至\(folderName) ✓")
            }
        }
    }

    /// 快速保存单张到系统默认截屏目录
    private func quickSaveSingleItem(_ item: ClipItem) {
        if savedIDs.contains(item.id) {
            flashStatusMessage("该图片已保存 ✓")
            return
        }
        guard let data = pngData(for: item) else { return }
        let dir = systemScreenshotDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let url = makeUniqueFileURL(in: dir, baseName: "SnapClip_\(formatter.string(from: Date()))")
        if (try? data.write(to: url, options: .atomic)) != nil {
            savedIDs.insert(item.id)
            let folderName = FileManager.default.displayName(atPath: dir.path)
            flashStatusMessage("已保存至\(folderName) ✓")
        }
    }

    /// 右键另存为：弹出系统保存对话框自由选择保存位置
    private func saveItemWithDialog(_ item: ClipItem) {
        guard let data = pngData(for: item) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let savePanel = NSSavePanel()
        savePanel.title = "保存截图"
        savePanel.directoryURL = systemScreenshotDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        savePanel.nameFieldStringValue = "SnapClip_\(formatter.string(from: Date())).png"
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true

        if savePanel.runModal() == .OK, let destURL = savePanel.url {
            if (try? data.write(to: destURL, options: .atomic)) != nil {
                savedIDs.insert(item.id)
                flashStatusMessage("已保存 ✓")
            }
        }
    }

    private func syncSelectionUI() {
        titleLabel?.stringValue = currentHeaderTitle()
        guard let docView = stackDocumentView else { return }
        for subview in docView.subviews {
            if let card = subview as? ClipCardView {
                card.isSelected = selectedIDs.contains(card.item.id)
            }
        }
    }

    private func handleSingleClickItem(_ item: ClipItem) {
        // 单击即选中该图（方便紧接着按住 ⌘/⇧ 连选或按空格预览），同时设为当前剪贴板
        selectedIDs = [item.id]
        lastSelectedAnchorID = item.id
        panel?.makeKey()
        syncSelectionUI()

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let data = item.pngData {
            pasteboard.setData(data, forType: .png)
        }
        pasteboard.writeObjects([item.image])

        titleLabel?.stringValue = "已选 1 张 · 已设为剪贴板 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self, self.isShowing else { return }
            self.titleLabel?.stringValue = self.currentHeaderTitle()
        }
    }

    private func relayoutAndPresent(resetPosition: Bool = false) {
        let targetScreen = lastScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let validScreen = targetScreen else { return }

        let visible = validScreen.visibleFrame
        let spacing: CGFloat = 8
        let padding: CGFloat = 10
        let headerH: CGFloat = 30
        let maxVisibleCards = 5

        let horizontal = isHorizontal
        let thumbW: CGFloat = horizontal ? 148 : 180
        let thumbH: CGFloat = horizontal ? 92 : 104

        let displayCount = max(1, items.count)
        let visibleCount = min(displayCount, maxVisibleCards)
        let cardW: CGFloat
        let cardH: CGFloat
        let listVisibleW: CGFloat
        let listVisibleH: CGFloat
        let totalDocW: CGFloat
        let totalDocH: CGFloat

        if horizontal {
            let maxAllowedW = max(thumbW + padding * 2, visible.width - 36)
            let rawListW = CGFloat(visibleCount) * thumbW + CGFloat(max(0, visibleCount - 1)) * spacing
            listVisibleW = min(rawListW, maxAllowedW - padding * 2)
            listVisibleH = thumbH
            cardW = max(248, listVisibleW + padding * 2)
            cardH = headerH + listVisibleH + padding
            totalDocW = CGFloat(displayCount) * thumbW + CGFloat(max(0, displayCount - 1)) * spacing
            totalDocH = thumbH
        } else {
            let maxAllowedH = max(thumbH + headerH + padding, visible.height - 36)
            let rawListH = CGFloat(visibleCount) * thumbH + CGFloat(max(0, visibleCount - 1)) * spacing
            listVisibleW = thumbW
            listVisibleH = min(rawListH, maxAllowedH - headerH - padding)
            cardW = max(232, thumbW + padding * 2)
            cardH = headerH + listVisibleH + padding
            totalDocW = thumbW
            totalDocH = CGFloat(displayCount) * thumbH + CGFloat(max(0, displayCount - 1)) * spacing
        }

        let targetFrame: NSRect
        if let existingPanel = panel, !resetPosition {
            let old = existingPanel.frame
            if horizontal {
                // 横式保持水平居中感或按用户拖过的位置居中微调
                let centerX = old.midX
                let newX = min(max(centerX - cardW / 2, visible.minX + 8), visible.maxX - cardW - 8)
                let newY = min(max(old.origin.y, visible.minY + 8), visible.maxY - cardH - 8)
                targetFrame = NSRect(x: newX, y: newY, width: cardW, height: cardH)
            } else {
                let newX = min(max(old.origin.x, visible.minX + 8), visible.maxX - cardW - 8)
                let newY = min(max(old.origin.y, visible.minY + 8), visible.maxY - cardH - 8)
                targetFrame = NSRect(x: newX, y: newY, width: cardW, height: cardH)
            }
        } else if horizontal {
            // 横式默认屏幕底部居中
            let originX = visible.midX - cardW / 2
            let originY = visible.minY + 14
            targetFrame = NSRect(x: originX, y: originY, width: cardW, height: cardH)
        } else {
            // 竖式默认屏幕右下角
            let originX = visible.maxX - cardW - 18
            let originY = visible.minY + 18
            targetFrame = NSRect(x: originX, y: originY, width: cardW, height: cardH)
        }

        if panel == nil {
            buildPanel(frame: targetFrame)
        } else {
            panel?.setFrame(targetFrame, display: true)
        }

        guard let panel = panel,
              let titleLabel = titleLabel,
              let saveBtn = saveBtn,
              let clearBtn = clearBtn,
              let layoutBtn = layoutToggleBtn,
              let closeBtn = closeBtn,
              let scrollView = scrollView,
              let docView = stackDocumentView else { return }

        panel.contentView?.frame = NSRect(origin: .zero, size: targetFrame.size)
        titleLabel.frame = NSRect(x: 10, y: cardH - headerH + 5, width: cardW - 106, height: 18)
        titleLabel.stringValue = currentHeaderTitle()

        saveBtn.frame = NSRect(x: cardW - 92, y: cardH - headerH + 5, width: 18, height: 18)
        saveBtn.isEnabled = !items.isEmpty
        saveBtn.alphaValue = items.isEmpty ? 0.35 : 1.0

        clearBtn.frame = NSRect(x: cardW - 70, y: cardH - headerH + 5, width: 18, height: 18)
        clearBtn.isEnabled = !items.isEmpty
        clearBtn.alphaValue = items.isEmpty ? 0.35 : 1.0

        layoutBtn.frame = NSRect(x: cardW - 48, y: cardH - headerH + 5, width: 18, height: 18)
        layoutBtn.toolTip = horizontal ? "切换为竖式窗口（右下角）" : "切换为横式窗口（底部居中）"
        if let sym = NSImage(
            systemSymbolName: horizontal ? "rectangle.split.1x2" : "rectangle.split.2x1",
            accessibilityDescription: "切换横竖排"
        ) {
            layoutBtn.image = sym
        }

        closeBtn.frame = NSRect(x: cardW - 26, y: cardH - headerH + 5, width: 18, height: 18)

        scrollView.hasVerticalScroller = !horizontal
        scrollView.hasHorizontalScroller = horizontal
        let scrollX = (cardW - listVisibleW) / 2
        scrollView.frame = NSRect(x: scrollX, y: padding, width: listVisibleW, height: listVisibleH)
        docView.frame = NSRect(x: 0, y: 0, width: totalDocW, height: totalDocH)
        docView.subviews.forEach { $0.removeFromSuperview() }

        if items.isEmpty {
            let placeholderFrame = NSRect(x: 0, y: 0, width: thumbW, height: thumbH)
            let placeholderView = EmptyPlaceholderCardView(frame: placeholderFrame)
            docView.addSubview(placeholderView)
        } else {
            for (idx, item) in items.enumerated() {
                let itemFrame: NSRect
                if horizontal {
                    let x = CGFloat(idx) * (thumbW + spacing)
                    itemFrame = NSRect(x: x, y: 0, width: thumbW, height: thumbH)
                } else {
                    let y = totalDocH - CGFloat(idx + 1) * thumbH - CGFloat(idx) * spacing
                    itemFrame = NSRect(x: 0, y: y, width: thumbW, height: thumbH)
                }
                let itemView = ClipCardView(
                    frame: itemFrame,
                    item: item,
                    isSelected: selectedIDs.contains(item.id)
                )
                itemView.onRemove = { [weak self] id in
                    self?.removeItem(id: id)
                }
                itemView.onSingleClick = { [weak self] clip in
                    self?.handleSingleClickItem(clip)
                }
                itemView.onDoubleClick = { [weak self] clip in
                    self?.selectedIDs = [clip.id]
                    self?.lastSelectedAnchorID = clip.id
                    self?.syncSelectionUI()
                    self?.openPreview(for: clip)
                }
                itemView.onToggleSelect = { [weak self] id in
                    self?.toggleSelectItem(id: id)
                }
                itemView.onRangeSelect = { [weak self] id in
                    self?.rangeSelectItem(to: id)
                }
                itemView.onResolveDragItems = { [weak self] clip in
                    return self?.resolveDragItems(startingFrom: clip) ?? [clip]
                }
                itemView.onSaveAs = { [weak self] clip in
                    self?.saveItemWithDialog(clip)
                }
                itemView.onQuickSave = { [weak self] clip in
                    self?.quickSaveSingleItem(clip)
                }
                docView.addSubview(itemView)
            }
        }

        if horizontal {
            docView.scroll(NSPoint(x: 0, y: 0))
        } else if totalDocH > listVisibleH {
            docView.scroll(NSPoint(x: 0, y: totalDocH - listVisibleH))
        }

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
        }
        onStateChanged?(true)
    }

    private func buildPanel(frame: NSRect) {
        let p = FloatingDropPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = true
        p.onSpaceKey = { [weak self] in
            self?.togglePreviewForCurrentSelection()
        }
        p.onEscapeKey = { [weak self] in
            self?.closePreview()
        }
        p.onArrowKey = { [weak self] delta in
            guard let self = self, self.previewPanel?.isVisible == true else { return }
            self.stepPreview(by: delta)
        }

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let label = NSTextField(labelWithString: "临时剪切板 (1)")
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = NSColor.secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        effectView.addSubview(label)

        let saveButton = NSButton(frame: NSRect(x: frame.width - 92, y: frame.height - 24, width: 18, height: 18))
        saveButton.bezelStyle = .inline
        saveButton.isBordered = false
        saveButton.title = ""
        saveButton.toolTip = "保存到系统默认截屏目录（有选中存选中，未选中存全部）"
        if let sym = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "保存图片") {
            saveButton.image = sym
            saveButton.contentTintColor = NSColor.tertiaryLabelColor
        } else {
            saveButton.title = "存"
        }
        saveButton.target = self
        saveButton.action = #selector(handleSaveClick)
        effectView.addSubview(saveButton)

        let clearButton = NSButton(frame: NSRect(x: frame.width - 70, y: frame.height - 24, width: 18, height: 18))
        clearButton.bezelStyle = .inline
        clearButton.isBordered = false
        clearButton.title = ""
        clearButton.toolTip = "一键清空全部截图（保留空位继续截屏）"
        if let sym = NSImage(systemSymbolName: "trash", accessibilityDescription: "一键清空") {
            clearButton.image = sym
            clearButton.contentTintColor = NSColor.tertiaryLabelColor
        } else {
            clearButton.title = "清"
        }
        clearButton.target = self
        clearButton.action = #selector(handleClearClick)
        effectView.addSubview(clearButton)

        let layoutBtn = NSButton(frame: NSRect(x: frame.width - 48, y: frame.height - 24, width: 18, height: 18))
        layoutBtn.bezelStyle = .inline
        layoutBtn.isBordered = false
        layoutBtn.title = ""
        layoutBtn.contentTintColor = NSColor.tertiaryLabelColor
        layoutBtn.target = self
        layoutBtn.action = #selector(handleLayoutToggleClick)
        effectView.addSubview(layoutBtn)

        let btn = NSButton(frame: NSRect(x: frame.width - 26, y: frame.height - 24, width: 18, height: 18))
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.title = ""
        btn.toolTip = "关闭并清空临时剪切板"
        if let sym = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭并清空") {
            btn.image = sym
            btn.contentTintColor = NSColor.tertiaryLabelColor
        } else {
            btn.title = "×"
        }
        btn.target = self
        btn.action = #selector(handleCloseClick)
        effectView.addSubview(btn)

        let sv = NSScrollView(frame: .zero)
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.drawsBackground = false
        sv.borderType = .noBorder

        let doc = NSView(frame: .zero)
        sv.documentView = doc
        effectView.addSubview(sv)

        p.contentView = effectView
        self.panel = p
        self.titleLabel = label
        self.saveBtn = saveButton
        self.clearBtn = clearButton
        self.layoutToggleBtn = layoutBtn
        self.closeBtn = btn
        self.scrollView = sv
        self.stackDocumentView = doc
    }

    @objc private func handleSaveClick() {
        saveSelectedOrAllToDefaultDirectory()
    }

    @objc private func handleClearClick() {
        clearItemsKeepingWindow()
    }

    @objc private func handleLayoutToggleClick() {
        isHorizontal.toggle()
    }

    @objc private func handleCloseClick() {
        dismissAndClear()
    }
}
