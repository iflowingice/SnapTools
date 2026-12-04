import Cocoa

enum ScrollCaptureMode {
    case region
    case window
}

// MARK: - 阶段一：选定滚动区域或目标窗口（100% 原亮度不黑屏）

private final class ScrollSelectWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ScrollSelectView: NSView {
    private var mode: ScrollCaptureMode
    private let screenOrigin: CGPoint
    private let windowsOnScreen: [DetectedWindowInfo]
    private var hoveredWindow: DetectedWindowInfo?
    private var dragStart: CGPoint?
    private var selectionRect: CGRect = .zero

    var onRectSelected: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    init(frame: NSRect, mode: ScrollCaptureMode, screenOrigin: CGPoint, windowsOnScreen: [DetectedWindowInfo]) {
        self.mode = mode
        self.screenOrigin = screenOrigin
        self.windowsOnScreen = windowsOnScreen
        super.init(frame: frame)
        if mode == .window {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: mode == .window ? .pointingHand : .crosshair)
    }

    private func updateHoveredWindow(atCocoaPoint cocoaPoint: CGPoint) {
        guard mode == .window else { return }
        if let win = WindowDetector.window(atCocoaPoint: cocoaPoint, in: windowsOnScreen) {
            hoveredWindow = win
            let local = CGRect(
                x: win.cocoaFrame.origin.x - screenOrigin.x,
                y: win.cocoaFrame.origin.y - screenOrigin.y,
                width: win.cocoaFrame.width,
                height: win.cocoaFrame.height
            ).intersection(bounds)
            selectionRect = local.isNull ? .zero : local
        } else {
            hoveredWindow = nil
            selectionRect = .zero
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 填充肉眼不可见的极微弱不透明度（alpha=0.004），防止 macOS 将纯透明区域判定为鼠标穿透
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.004).cgColor)
        ctx.fill(bounds)
        ctx.restoreGState()

        // 顶部轻提示胶囊
        let hint = (mode == .window)
            ? "滚动长截图（窗口）：点击目标窗口锁定 · 空格切换区域 · Esc 取消"
            : "滚动长截图（区域）：拖框锁定滚动区域 · 空格切换窗口 · Esc 取消"
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let hintSize = (hint as NSString).size(withAttributes: hintAttrs)
        let pillRect = CGRect(
            x: (bounds.width - hintSize.width - 24) / 2,
            y: bounds.height - 68,
            width: hintSize.width + 24,
            height: hintSize.height + 12
        )
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.05, green: 0.52, blue: 0.32, alpha: 0.90).setFill()
        pillPath.fill()
        (hint as NSString).draw(at: NSPoint(x: pillRect.minX + 12, y: pillRect.minY + 6), withAttributes: hintAttrs)

        guard selectionRect.width > 2, selectionRect.height > 2 else { return }

        ctx.saveGState()
        let fillAlpha: CGFloat = (mode == .window) ? 0.14 : 0.08
        ctx.setFillColor(NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: fillAlpha).cgColor)
        ctx.fill(selectionRect)
        ctx.setStrokeColor(NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 0.95).cgColor)
        ctx.setLineWidth(2.0)
        ctx.stroke(selectionRect)
        ctx.restoreGState()

        // 尺寸与窗口名角标
        let w = Int(round(selectionRect.width))
        let h = Int(round(selectionRect.height))
        var badgeText = "\(w) × \(h)"
        if mode == .window, let name = hoveredWindow?.ownerName, !name.isEmpty {
            badgeText = "\(name) · \(badgeText)"
        }
        let bAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let bSize = (badgeText as NSString).size(withAttributes: bAttrs)
        let bw = bSize.width + 14
        let bh = bSize.height + 8
        let bx = max(8, min(selectionRect.minX, bounds.maxX - bw - 8))
        var by = selectionRect.maxY + 6
        if by + bh > bounds.maxY - 8 { by = selectionRect.maxY - bh - 6 }
        let bRect = CGRect(x: bx, y: by, width: bw, height: bh)
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: bRect, xRadius: 5, yRadius: 5).fill()
        (badgeText as NSString).draw(at: NSPoint(x: bRect.minX + 7, y: bRect.minY + 4), withAttributes: bAttrs)
    }

    override func mouseMoved(with event: NSEvent) {
        if mode == .window {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
        }
        super.mouseMoved(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if mode == .window {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
            return
        }
        dragStart = p
        selectionRect = CGRect(origin: p, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if mode == .window {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
            return
        }
        guard let start = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        let clamped = CGPoint(
            x: max(bounds.minX, min(p.x, bounds.maxX)),
            y: max(bounds.minY, min(p.y, bounds.maxY))
        )
        selectionRect = CGRect(
            x: min(start.x, clamped.x),
            y: min(start.y, clamped.y),
            width: abs(clamped.x - start.x),
            height: abs(clamped.y - start.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if selectionRect.width >= 40 && selectionRect.height >= 40 {
            let cocoaRect = selectionRect.offsetBy(dx: screenOrigin.x, dy: screenOrigin.y)
            onRectSelected?(cocoaRect)
        } else {
            selectionRect = .zero
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onCancel?()
            return
        }
        if event.keyCode == 49 { // Space 切换区域/窗口模式
            mode = (mode == .region) ? .window : .region
            dragStart = nil
            if mode == .window {
                updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
            } else {
                hoveredWindow = nil
                selectionRect = .zero
                needsDisplay = true
            }
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - 阶段二：穿透取景框 + 迷你控制条（完全不拦截鼠标滚轮/触控板）

private final class ScrollBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        ctx.setStrokeColor(NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 0.95).cgColor)
        ctx.setLineWidth(2.5)
        ctx.setLineDash(phase: 0, lengths: [7, 4])
        ctx.stroke(rect)
        ctx.restoreGState()
    }
}

private final class ScrollHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 滚动长截图总控（支持「框选区域」与「单窗口」两种模式，手动匀速滚动 + 自动智能拼接）
final class ScrollCaptureController {
    private var selectWindow: ScrollSelectWindow?
    private var borderWindow: NSWindow?
    private var hudPanel: ScrollHUDPanel?
    private var hudEffectView: NSVisualEffectView?
    private var statusLabel: NSTextField?
    private var isFinishing = false

    private var captureTimer: Timer?
    private var isGrabbingFrame = false
    private var stitcher: ScrollStitcher?
    private var targetQuartzRect: CGRect = .zero
    private var targetScreen: NSScreen?
    private var backingScale: CGFloat = 2.0
    private var previousFrontApp: NSRunningApplication?

    private(set) var isActive = false
    var onImageCaptured: ((NSImage, Data?, NSScreen?) -> Void)?

    func start(mode: ScrollCaptureMode) {
        guard !isActive else { return }

        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            showPermissionAlert()
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else {
            return
        }

        isActive = true
        targetScreen = screen
        backingScale = screen.backingScaleFactor
        previousFrontApp = NSWorkspace.shared.frontmostApplication

        let windowsSnapshot = WindowDetector.visibleWindows()
        let win = ScrollSelectWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        win.setFrame(screen.frame, display: true)
        win.level = .screenSaver
        win.isOpaque = false
        win.backgroundColor = NSColor.black.withAlphaComponent(0.004)
        win.hasShadow = false
        win.ignoresMouseEvents = false
        win.acceptsMouseMovedEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ScrollSelectView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            mode: mode,
            screenOrigin: screen.frame.origin,
            windowsOnScreen: windowsSnapshot
        )
        view.onCancel = { [weak self] in
            self?.cancelAll()
        }
        view.onRectSelected = { [weak self] cocoaRect in
            self?.beginScrollingCapture(cocoaRect: cocoaRect, on: screen)
        }

        win.contentView = view
        self.selectWindow = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(view)
        win.invalidateCursorRects(for: view)
        (mode == .window ? NSCursor.pointingHand : NSCursor.crosshair).set()
    }

    private func beginScrollingCapture(cocoaRect: CGRect, on screen: NSScreen) {
        selectWindow?.orderOut(nil)
        selectWindow = nil

        guard let primaryScreen = NSScreen.screens.first else {
            cancelAll()
            return
        }
        let primaryHeight = primaryScreen.frame.height
        let qx = round(cocoaRect.origin.x)
        let qy = round(primaryHeight - cocoaRect.maxY)
        let qw = round(cocoaRect.width)
        let qh = round(cocoaRect.height)
        targetQuartzRect = CGRect(x: qx, y: qy, width: qw, height: qh)

        stitcher = ScrollStitcher()

        // 1. 建立穿透取景框（画在截取区外侧 3pt，并设置 sharingType = .none 彻底防拍入）
        let borderFrame = cocoaRect.insetBy(dx: -3, dy: -3)
        let bWin = NSWindow(
            contentRect: borderFrame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        bWin.setFrame(borderFrame, display: true)
        bWin.level = .floating
        bWin.isOpaque = false
        bWin.backgroundColor = .clear
        bWin.hasShadow = false
        bWin.sharingType = .none
        bWin.ignoresMouseEvents = true
        bWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        bWin.contentView = ScrollBorderView(frame: NSRect(origin: .zero, size: borderFrame.size))
        bWin.orderFrontRegardless()
        self.borderWindow = bWin

        // 2. 建立迷你控制条（置于取景框正上方，空间不足放下方，且设置 sharingType = .none 绝不被拍进长图）
        buildHUDPanel(near: cocoaRect, on: screen)

        // 把焦点还给原前台应用，方便用户直接滚轮/触控板滚动页面
        if let prevApp = previousFrontApp, prevApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            prevApp.activate(options: [])
        }

        // 3. 立即抓基准帧，随后每 0.18 秒在 .common RunLoop 模式下抓帧智能拼接
        grabOneFrame()
        let timer = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
            self?.grabOneFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }

    private func buildHUDPanel(near cocoaRect: CGRect, on screen: NSScreen) {
        let hudW: CGFloat = 436
        let hudH: CGFloat = 42
        let visible = screen.visibleFrame

        var x = cocoaRect.midX - hudW / 2
        x = max(visible.minX + 10, min(x, visible.maxX - hudW - 10))
        var y = cocoaRect.maxY + 10
        if y + hudH > visible.maxY - 8 {
            let below = cocoaRect.minY - hudH - 10
            y = (below >= visible.minY + 8) ? below : (visible.maxY - hudH - 12)
        }

        let panel = ScrollHUDPanel(
            contentRect: NSRect(x: x, y: y, width: hudW, height: hudH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: hudW, height: hudH))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1.2
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        self.hudEffectView = effect

        let label = NSTextField(labelWithString: "准备中… 请稍候")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 14, y: 12, width: hudW - 150, height: 18)
        effect.addSubview(label)
        self.statusLabel = label

        let cancelBtn = NSButton(frame: NSRect(x: hudW - 128, y: 7, width: 54, height: 28))
        cancelBtn.isBordered = false
        cancelBtn.wantsLayer = true
        cancelBtn.layer?.cornerRadius = 7
        cancelBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        cancelBtn.title = "取消"
        cancelBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        cancelBtn.contentTintColor = .white
        cancelBtn.target = self
        cancelBtn.action = #selector(handleCancelClick)
        effect.addSubview(cancelBtn)

        let doneBtn = NSButton(frame: NSRect(x: hudW - 68, y: 7, width: 58, height: 28))
        doneBtn.isBordered = false
        doneBtn.wantsLayer = true
        doneBtn.layer?.cornerRadius = 7
        doneBtn.layer?.backgroundColor = NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 1.0).cgColor
        doneBtn.title = "完成"
        doneBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        doneBtn.contentTintColor = .white
        doneBtn.target = self
        doneBtn.action = #selector(handleFinishClick)
        effect.addSubview(doneBtn)

        panel.contentView = effect
        panel.orderFrontRegardless()
        self.hudPanel = panel
    }

    private func grabOneFrame(completion: (() -> Void)? = nil) {
        guard isActive, let stitcher = stitcher else {
            completion?()
            return
        }
        if isGrabbingFrame && completion == nil { return }
        isGrabbingFrame = true

        let rect = targetQuartzRect
        let scale = backingScale
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapclip_scroll_\(UUID().uuidString).bmp")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [
                "-x", "-t", "bmp",
                "-R", "\(Int(rect.origin.x)),\(Int(rect.origin.y)),\(Int(rect.width)),\(Int(rect.height))",
                tempURL.path
            ]
            try? process.run()
            process.waitUntilExit()

            let data = try? Data(contentsOf: tempURL)
            try? FileManager.default.removeItem(at: tempURL)

            var result: ScrollAppendResult = .unchanged
            var updatedCount = stitcher.stitchedFrameCount
            var updatedHeight = stitcher.totalPixelHeight

            if let data = data,
               let nsImg = NSImage(data: data),
               let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                result = stitcher.appendFrame(cgImg, backingScale: scale)
                updatedCount = stitcher.stitchedFrameCount
                updatedHeight = stitcher.totalPixelHeight
            }

            DispatchQueue.main.async {
                guard let self = self else {
                    completion?()
                    return
                }
                self.isGrabbingFrame = false
                let wPx = Int(round(rect.width * scale))
                switch result {
                case .initialFrame:
                    self.hudEffectView?.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
                    self.statusLabel?.textColor = .white
                    self.statusLabel?.stringValue = "就绪 · 请向下匀速滚动 (\(wPx)×\(updatedHeight))"
                case .stitched:
                    self.hudEffectView?.layer?.borderColor = NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 0.85).cgColor
                    self.statusLabel?.textColor = .white
                    self.statusLabel?.stringValue = "已拼 \(updatedCount) 帧 · \(wPx)×\(updatedHeight) px"
                case .scrolledUp:
                    self.hudEffectView?.layer?.borderColor = NSColor.white.withAlphaComponent(0.30).cgColor
                    self.statusLabel?.textColor = NSColor.white.withAlphaComponent(0.82)
                    self.statusLabel?.stringValue = "向上回滚已忽略 · 继续向下滚衔接 (\(updatedCount) 帧)"
                case .lostTrack:
                    self.hudEffectView?.layer?.borderColor = NSColor(srgbRed: 0.96, green: 0.55, blue: 0.12, alpha: 0.95).cgColor
                    self.statusLabel?.textColor = NSColor(srgbRed: 1.0, green: 0.78, blue: 0.35, alpha: 1.0)
                    self.statusLabel?.stringValue = "滚得太快，请稍微往回滑一点衔接"
                case .unchanged:
                    break
                }
                completion?()
            }
        }
    }

    @objc private func handleFinishClick() {
        finishAndExport()
    }

    @objc private func handleCancelClick() {
        cancelAll()
    }

    private func finishAndExport() {
        guard !isFinishing else { return }
        isFinishing = true
        captureTimer?.invalidate()
        captureTimer = nil
        statusLabel?.stringValue = "正在合成高清长图…"

        // 先补抓最后一帧，确保刚停下滚轮就点「完成」也不会漏掉最底端内容
        grabOneFrame { [weak self] in
            guard let self = self else { return }
            let currentStitcher = self.stitcher
            let screen = self.targetScreen
            self.cleanupWindows()

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let built = currentStitcher?.buildFinalImage()
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let result = built {
                        self.playShutterSound()
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        if let png = result.pngData {
                            pasteboard.setData(png, forType: .png)
                        }
                        pasteboard.writeObjects([result.image])
                        self.onImageCaptured?(result.image, result.pngData, screen)
                    }
                    self.stitcher = nil
                    self.isActive = false
                    self.isFinishing = false
                }
            }
        }
    }

    private func cancelAll() {
        captureTimer?.invalidate()
        captureTimer = nil
        cleanupWindows()
        stitcher = nil
        isActive = false
        isFinishing = false
        NSCursor.arrow.set()
    }

    private func cleanupWindows() {
        selectWindow?.orderOut(nil)
        selectWindow = nil
        borderWindow?.orderOut(nil)
        borderWindow = nil
        hudPanel?.orderOut(nil)
        hudPanel = nil
        hudEffectView = nil
        statusLabel = nil
        isGrabbingFrame = false
    }

    private func playShutterSound() {
        let shutterPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if let sound = NSSound(contentsOfFile: shutterPath, byReference: true) {
            sound.play()
        } else {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
    }

    private func showPermissionAlert() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "需要开启「屏幕录制」权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选 SnapClipApp 开关，然后重试滚动长截图。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
