import Cocoa
import AudioToolbox

private final class OptionDragOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class OptionDragOverlayView: NSView {
    private var dragStart: CGPoint?
    private var selectionRect: CGRect = .zero
    private let backingScale: CGFloat

    var onCaptureRect: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    var isDraggingSelection: Bool { dragStart != nil }

    init(frame frameRect: NSRect, backingScale: CGFloat) {
        self.backingScale = backingScale
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard selectionRect.width >= 2 && selectionRect.height >= 2 else { return }

        NSColor(srgbRed: 0.10, green: 0.50, blue: 0.95, alpha: 0.12).setFill()
        NSBezierPath(rect: selectionRect).fill()

        let border = NSBezierPath(rect: selectionRect)
        border.lineWidth = 1.5
        NSColor(srgbRed: 0.10, green: 0.50, blue: 0.95, alpha: 0.95).setStroke()
        border.stroke()

        drawSizeBadge()
    }

    private func drawSizeBadge() {
        let pixelW = Int(round(selectionRect.width * backingScale))
        let pixelH = Int(round(selectionRect.height * backingScale))
        let text = "\(pixelW) × \(pixelH) · 临时剪切板"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let badgeW = size.width + 14
        let badgeH = size.height + 8
        var badgeX = selectionRect.minX
        var badgeY = selectionRect.maxY + 6
        if badgeY + badgeH > bounds.maxY - 6 {
            badgeY = selectionRect.maxY - badgeH - 6
        }
        badgeX = max(6, min(badgeX, bounds.maxX - badgeW - 6))

        let pillRect = CGRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
        NSColor(srgbRed: 0.10, green: 0.50, blue: 0.95, alpha: 0.92).setFill()
        path.fill()
        (text as NSString).draw(
            at: NSPoint(x: pillRect.minX + 7, y: pillRect.minY + 4),
            withAttributes: attrs
        )
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        dragStart = pt
        selectionRect = CGRect(origin: pt, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let cur = convert(event.locationInWindow, from: nil)
        selectionRect = CGRect(
            x: min(start.x, cur.x),
            y: min(start.y, cur.y),
            width: abs(cur.x - start.x),
            height: abs(cur.y - start.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        let finalRect = selectionRect
        selectionRect = .zero
        needsDisplay = true

        if finalRect.width >= 8 && finalRect.height >= 8 {
            onCaptureRect?(finalRect)
        } else {
            onCancel?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            dragStart = nil
            selectionRect = .zero
            onCancel?()
        }
    }
}

/// 仅在临时剪切板打开期间启用：按住 ⌥ Option + 鼠标左键直接拉框截屏并放入临时剪切板
final class OptionDragCaptureController {
    var onImageCaptured: ((NSImage, Data?, NSScreen?) -> Void)?
    var isBlockedByOtherCapture: (() -> Bool)?

    private var isMonitoring = false
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    private var overlayWindow: OptionDragOverlayWindow?
    private var overlayView: OptionDragOverlayView?
    private var activeScreen: NSScreen?
    private weak var previousFrontApp: NSRunningApplication?

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            self?.cancelIfNotDragging()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.cancelIfNotDragging()
            return event
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        if let m = globalKeyMonitor { NSEvent.removeMonitor(m); globalKeyMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        dismissOverlay()
    }

    private func cancelIfNotDragging() {
        if overlayView?.isDraggingSelection != true {
            dismissOverlay()
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard isMonitoring else { return }
        if isBlockedByOtherCapture?() == true {
            dismissOverlay()
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .option {
            if overlayWindow == nil {
                presentTransparentOverlay()
            }
        } else if !flags.contains(.option) {
            if overlayView?.isDraggingSelection != true {
                dismissOverlay()
            }
        } else {
            // 按下了其他修饰键（如 Option + Command / Option + Shift），撤回以免冲突
            if overlayView?.isDraggingSelection != true {
                dismissOverlay()
            }
        }
    }

    private func presentTransparentOverlay() {
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let window = OptionDragOverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.setFrame(screen.frame, display: true)
        // 层级略低于 .floating，让右下角悬浮临时剪切板保持在最上方可随时点击/关闭
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.ignoresMouseEvents = false

        let view = OptionDragOverlayView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            backingScale: screen.backingScaleFactor
        )
        view.onCancel = { [weak self] in
            self?.dismissOverlay()
        }
        view.onCaptureRect = { [weak self] viewRect in
            self?.performCapture(viewRect: viewRect, on: screen)
        }

        window.contentView = view
        self.overlayWindow = window
        self.overlayView = view
        self.activeScreen = screen
        self.previousFrontApp = NSWorkspace.shared.frontmostApplication

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        window.invalidateCursorRects(for: view)
        NSCursor.crosshair.set()
    }

    private func dismissOverlay() {
        let shouldRestoreFocus = (overlayWindow != nil)
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        overlayView = nil
        activeScreen = nil
        if shouldRestoreFocus {
            NSCursor.arrow.set()
            previousFrontApp?.activate(options: [])
            previousFrontApp = nil
        }
    }

    private func performCapture(viewRect: CGRect, on screen: NSScreen) {
        dismissOverlay()

        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return
        }

        guard let primaryScreen = NSScreen.screens.first else { return }
        let screenRect = CGRect(
            x: screen.frame.origin.x + viewRect.origin.x,
            y: screen.frame.origin.y + viewRect.origin.y,
            width: viewRect.width,
            height: viewRect.height
        )
        let primaryHeight = primaryScreen.frame.height
        let quartzX = Int(round(screenRect.origin.x))
        let quartzY = Int(round(primaryHeight - screenRect.maxY))
        let width = max(1, Int(round(screenRect.width)))
        let height = max(1, Int(round(screenRect.height)))

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapclip_opt_\(UUID().uuidString).png")

        // 稍微等待 20ms 确保透明框选边框已完全从屏幕撤出
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.02) { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-t", "png", "-R", "\(quartzX),\(quartzY),\(width),\(height)", tempURL.path]
            try? process.run()
            process.waitUntilExit()

            let imageData = try? Data(contentsOf: tempURL)
            try? FileManager.default.removeItem(at: tempURL)

            guard let data = imageData, let image = NSImage(data: data) else { return }
            image.size = screenRect.size

            DispatchQueue.main.async {
                AudioServicesPlaySystemSound(1108)
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setData(data, forType: .png)
                pasteboard.writeObjects([image])

                self?.onImageCaptured?(image, data, screen)
            }
        }
    }
}
