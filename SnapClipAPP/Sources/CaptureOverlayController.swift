import Cocoa

private final class CaptureOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private enum CustomCursors {
    /// 传统四向移动箭头（黑芯白边，Retina 清晰）
    static let fourWayMove: NSCursor = {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let cx = rect.midX
            let cy = rect.midY

            func buildCrossArrowPath() -> CGMutablePath {
                let p = CGMutablePath()
                // 上箭头
                p.move(to: CGPoint(x: cx, y: cy - 9.5))
                p.addLine(to: CGPoint(x: cx + 3.4, y: cy - 5.2))
                p.addLine(to: CGPoint(x: cx + 1.3, y: cy - 5.2))
                p.addLine(to: CGPoint(x: cx + 1.3, y: cy - 1.3))
                // 右箭头
                p.addLine(to: CGPoint(x: cx + 5.2, y: cy - 1.3))
                p.addLine(to: CGPoint(x: cx + 5.2, y: cy - 3.4))
                p.addLine(to: CGPoint(x: cx + 9.5, y: cy))
                p.addLine(to: CGPoint(x: cx + 5.2, y: cy + 3.4))
                p.addLine(to: CGPoint(x: cx + 5.2, y: cy + 1.3))
                p.addLine(to: CGPoint(x: cx + 1.3, y: cy + 1.3))
                // 下箭头
                p.addLine(to: CGPoint(x: cx + 1.3, y: cy + 5.2))
                p.addLine(to: CGPoint(x: cx + 3.4, y: cy + 5.2))
                p.addLine(to: CGPoint(x: cx, y: cy + 9.5))
                p.addLine(to: CGPoint(x: cx - 3.4, y: cy + 5.2))
                p.addLine(to: CGPoint(x: cx - 1.3, y: cy + 5.2))
                p.addLine(to: CGPoint(x: cx - 1.3, y: cy + 1.3))
                // 左箭头
                p.addLine(to: CGPoint(x: cx - 5.2, y: cy + 1.3))
                p.addLine(to: CGPoint(x: cx - 5.2, y: cy + 3.4))
                p.addLine(to: CGPoint(x: cx - 9.5, y: cy))
                p.addLine(to: CGPoint(x: cx - 5.2, y: cy - 3.4))
                p.addLine(to: CGPoint(x: cx - 5.2, y: cy - 1.3))
                p.addLine(to: CGPoint(x: cx - 1.3, y: cy - 1.3))
                p.addLine(to: CGPoint(x: cx - 1.3, y: cy - 5.2))
                p.addLine(to: CGPoint(x: cx - 3.4, y: cy - 5.2))
                p.closeSubpath()
                return p
            }

            let path = buildCrossArrowPath()
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.4)
            ctx.addPath(path)
            ctx.strokePath()

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 11, y: 11))
    }()

    /// 传统左上-右下对角缩放双箭头（↖↘，黑芯白边）
    static let resizeNWSE: NSCursor = {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: CGFloat.pi / 4.0)

            let p = CGMutablePath()
            // 水平双头箭头（旋转 45° 后成为左上-右下 ↖↘）
            p.move(to: CGPoint(x: -9.0, y: 0))
            p.addLine(to: CGPoint(x: -4.2, y: -3.8))
            p.addLine(to: CGPoint(x: -4.2, y: -1.35))
            p.addLine(to: CGPoint(x: 4.2, y: -1.35))
            p.addLine(to: CGPoint(x: 4.2, y: -3.8))
            p.addLine(to: CGPoint(x: 9.0, y: 0))
            p.addLine(to: CGPoint(x: 4.2, y: 3.8))
            p.addLine(to: CGPoint(x: 4.2, y: 1.35))
            p.addLine(to: CGPoint(x: -4.2, y: 1.35))
            p.addLine(to: CGPoint(x: -4.2, y: 3.8))
            p.closeSubpath()

            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.4)
            ctx.addPath(p)
            ctx.strokePath()

            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(p)
            ctx.fillPath()
            ctx.restoreGState()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 11, y: 11))
    }()
}

private final class CaptureOverlayView: NSView, AnnotationToolbarDelegate {
    enum Phase {
        case selecting
        case annotating
    }

    enum AnnotateDragAction {
        case none
        case moveSelection
        case resizeBottomRight
        case drawAnnotation
    }

    private let screenImage: NSImage
    private let screenCGImage: CGImage
    private let screenOrigin: CGPoint
    private let windowsOnScreen: [DetectedWindowInfo]
    private let backingScale: CGFloat
    private let forceAnnotate: Bool

    private var phase: Phase = .selecting
    private var isWindowPickMode: Bool = false
    private var hoveredWindow: DetectedWindowInfo?
    private var dragStart: CGPoint?
    private var selectionRect: CGRect = .zero
    private var isShiftDown: Bool = false
    private var isOptionDown: Bool = false
    private var isCommandDown: Bool = false
    private var shouldSendToFloatingBoard: Bool = false

    private var currentTool: AnnotationTool? = AnnotationPreferences.lastTool
    private var currentStrokeIndex: Int = AnnotationPreferences.lastStrokeIndex
    private var currentColor: NSColor = kColorPresets[AnnotationPreferences.lastColorIndex].color

    private var dragAction: AnnotateDragAction = .none
    private var moveLastPoint: CGPoint = .zero
    private var resizeAnchorTopLeft: CGPoint = .zero

    private var items: [AnnotationItem] = []
    private var activeItem: AnnotationItem?

    private let toolbar = AnnotationToolbarView()

    var onFinish: (() -> Void)?
    var onImageCaptured: ((NSImage, Data?, Bool) -> Void)?

    private var willAnnotateOnRelease: Bool {
        forceAnnotate || isShiftDown || NSEvent.modifierFlags.contains(.shift)
    }

    private var willSendToFloatingOnRelease: Bool {
        shouldSendToFloatingBoard || isOptionDown || NSEvent.modifierFlags.contains(.option)
    }

    private var willTranslateOnRelease: Bool {
        isCommandDown || NSEvent.modifierFlags.contains(.command)
    }

    /// 右下角缩放手柄的可视绘制区域（10×10）
    private var resizeHandleVisualRect: CGRect {
        CGRect(x: selectionRect.maxX - 5, y: selectionRect.minY - 5, width: 10, height: 10)
    }

    /// 右下角缩放手柄的鼠标命中热区（18×18，便于精准抓取）
    private var resizeHandleHitRect: CGRect {
        CGRect(x: selectionRect.maxX - 9, y: selectionRect.minY - 9, width: 18, height: 18)
    }

    init(
        frame: NSRect,
        screenOrigin: CGPoint,
        windowsOnScreen: [DetectedWindowInfo],
        screenImage: NSImage,
        screenCGImage: CGImage,
        forceAnnotate: Bool,
        forceFloatingBoard: Bool = false,
        initialWindowPick: Bool = false
    ) {
        self.screenImage = screenImage
        self.screenCGImage = screenCGImage
        self.screenOrigin = screenOrigin
        self.windowsOnScreen = windowsOnScreen
        self.backingScale = CGFloat(screenCGImage.width) / max(frame.width, 1.0)
        self.forceAnnotate = forceAnnotate
        self.shouldSendToFloatingBoard = forceFloatingBoard
        self.isWindowPickMode = initialWindowPick
        self.isShiftDown = NSEvent.modifierFlags.contains(.shift)
        self.isOptionDown = NSEvent.modifierFlags.contains(.option)
        self.isCommandDown = NSEvent.modifierFlags.contains(.command)
        super.init(frame: frame)

        toolbar.delegate = self
        toolbar.isHidden = true
        addSubview(toolbar)

        if initialWindowPick {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        switch phase {
        case .selecting:
            addCursorRect(bounds, cursor: isWindowPickMode ? .pointingHand : .crosshair)
        case .annotating:
            addCursorRect(bounds, cursor: .arrow)
            if selectionRect.width > 1 && selectionRect.height > 1 {
                if currentTool == nil {
                    addCursorRect(selectionRect, cursor: CustomCursors.fourWayMove)
                } else {
                    addCursorRect(selectionRect, cursor: .crosshair)
                }
                addCursorRect(resizeHandleHitRect, cursor: CustomCursors.resizeNWSE)
            }
            if !toolbar.isHidden {
                addCursorRect(toolbar.frame, cursor: .arrow)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. 绘制全屏原始底图（选区阶段保持 100% 原始亮度，不加黑屏遮罩，不影响查看内容）
        screenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)

        // 2. 仅在截屏完成后（涂鸦阶段）对除截屏区域外的部分叠加半透明黑色遮罩
        if phase == .annotating && selectionRect.width > 1 && selectionRect.height > 1 {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.56).cgColor)
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(selectionRect)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }

        guard selectionRect.width > 1 && selectionRect.height > 1 else {
            return
        }

        // 选区拖拽或单窗口吸附时画一层柔和的选区提示，保持画面通透
        if phase == .selecting {
            ctx.saveGState()
            let fillColor = isWindowPickMode
                ? NSColor.systemBlue.withAlphaComponent(0.14)
                : NSColor.white.withAlphaComponent(0.08)
            ctx.setFillColor(fillColor.cgColor)
            ctx.fill(selectionRect)
            ctx.restoreGState()
        }

        // 3. 在截屏区域内裁剪并绘制所有涂鸦标注
        ctx.saveGState()
        ctx.clip(to: selectionRect)
        for item in items {
            item.draw(in: ctx)
        }
        if let active = activeItem {
            active.draw(in: ctx)
        }
        ctx.restoreGState()

        // 4. 绘制截屏区域高亮边框（涂鸦阶段采用参考图同款清透翠绿细框 + 右下角缩放手柄）
        ctx.saveGState()
        let borderColor = (phase == .selecting)
            ? NSColor.systemBlue.withAlphaComponent(0.95)
            : NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 0.95)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(selectionRect.insetBy(dx: -0.75, dy: -0.75))

        if phase == .annotating {
            let handleRect = resizeHandleVisualRect
            let handlePath = CGPath(roundedRect: handleRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
            ctx.setFillColor(NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 1.0).cgColor)
            ctx.addPath(handlePath)
            ctx.fillPath()
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(handlePath)
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 5. 选区或移动/缩放时显示实时像素尺寸角标
        if phase == .selecting || dragAction == .moveSelection || dragAction == .resizeBottomRight {
            drawSizeBadge()
        }
    }

    private func drawSizeBadge() {
        let pixelW = Int(round(selectionRect.width * backingScale))
        let pixelH = Int(round(selectionRect.height * backingScale))
        let annotateActive = (phase == .selecting) && willAnnotateOnRelease
        let floatingActive = (phase == .selecting) && willSendToFloatingOnRelease
        let translateActive = (phase == .selecting) && willTranslateOnRelease
        var text = "\(pixelW) × \(pixelH)"
        if phase == .selecting && isWindowPickMode {
            let winName = hoveredWindow?.ownerName ?? ""
            text = winName.isEmpty ? "单窗口 · \(text)" : "\(winName) · \(text)"
        }
        if annotateActive { text += " · 涂鸦" }
        if floatingActive { text += " · 临时剪切板" }
        if translateActive { text += " · 翻译" }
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
        let bgColor: NSColor
        if annotateActive && floatingActive {
            bgColor = NSColor(srgbRed: 0.45, green: 0.35, blue: 0.90, alpha: 0.92)
        } else if annotateActive {
            bgColor = NSColor(srgbRed: 0.92, green: 0.45, blue: 0.08, alpha: 0.90)
        } else if floatingActive {
            bgColor = NSColor(srgbRed: 0.10, green: 0.50, blue: 0.95, alpha: 0.92)
        } else {
            bgColor = NSColor.black.withAlphaComponent(0.75)
        }
        bgColor.setFill()
        path.fill()
        (text as NSString).draw(
            at: NSPoint(x: pillRect.minX + 7, y: pillRect.minY + 4),
            withAttributes: attrs
        )
    }

    private func updateHoveredWindow(atCocoaPoint cocoaPoint: CGPoint) {
        guard isWindowPickMode, phase == .selecting else { return }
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

    override func mouseMoved(with event: NSEvent) {
        if phase == .selecting && isWindowPickMode {
            updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
        }
        super.mouseMoved(with: event)
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        switch phase {
        case .selecting:
            if isWindowPickMode {
                updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
                return
            }
            dragStart = point
            selectionRect = CGRect(origin: point, size: .zero)
            needsDisplay = true

        case .annotating:
            // 如果点击落在工具栏上，交给工具栏自身处理
            if !toolbar.isHidden && toolbar.frame.contains(point) {
                super.mouseDown(with: event)
                return
            }

            // 1. 优先命中右下角缩放手柄（任何工具状态下都可随时自由缩放）
            if resizeHandleHitRect.contains(point) {
                dragAction = .resizeBottomRight
                resizeAnchorTopLeft = CGPoint(x: selectionRect.minX, y: selectionRect.maxY)
                CustomCursors.resizeNWSE.push()
                needsDisplay = true
                return
            }

            guard selectionRect.contains(point) else {
                dragAction = .none
                return
            }

            // 2. 未选择涂鸦工具时，在框内拖动即可平移截屏框
            if let tool = currentTool {
                dragAction = .drawAnnotation
                let lineWidth = kStrokePresets[currentStrokeIndex].lineWidth
                activeItem = AnnotationItem(
                    tool: tool,
                    color: currentColor,
                    lineWidth: lineWidth,
                    startPoint: point,
                    endPoint: point,
                    points: [point]
                )
            } else {
                dragAction = .moveSelection
                moveLastPoint = point
                CustomCursors.fourWayMove.push()
            }
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let rawPoint = convert(event.locationInWindow, from: nil)

        switch phase {
        case .selecting:
            if isWindowPickMode {
                updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
                return
            }
            guard let start = dragStart else { return }
            let clamped = CGPoint(
                x: max(bounds.minX, min(rawPoint.x, bounds.maxX)),
                y: max(bounds.minY, min(rawPoint.y, bounds.maxY))
            )
            selectionRect = CGRect(
                x: min(start.x, clamped.x),
                y: min(start.y, clamped.y),
                width: abs(clamped.x - start.x),
                height: abs(clamped.y - start.y)
            )
            needsDisplay = true

        case .annotating:
            switch dragAction {
            case .moveSelection:
                let dx = rawPoint.x - moveLastPoint.x
                let dy = rawPoint.y - moveLastPoint.y
                var newX = selectionRect.origin.x + dx
                var newY = selectionRect.origin.y + dy
                newX = max(bounds.minX, min(newX, bounds.maxX - selectionRect.width))
                newY = max(bounds.minY, min(newY, bounds.maxY - selectionRect.height))
                let actualDX = newX - selectionRect.origin.x
                let actualDY = newY - selectionRect.origin.y
                selectionRect.origin = CGPoint(x: newX, y: newY)
                // 若已有涂鸦，同步随选区平移
                if actualDX != 0 || actualDY != 0 {
                    for i in 0..<items.count {
                        items[i].startPoint.x += actualDX
                        items[i].startPoint.y += actualDY
                        items[i].endPoint.x += actualDX
                        items[i].endPoint.y += actualDY
                        items[i].points = items[i].points.map { CGPoint(x: $0.x + actualDX, y: $0.y + actualDY) }
                    }
                }
                moveLastPoint = rawPoint
                positionToolbarAboveSelection()
                needsDisplay = true

            case .resizeBottomRight:
                let minSide: CGFloat = 20
                let newRight = max(resizeAnchorTopLeft.x + minSide, min(rawPoint.x, bounds.maxX))
                let newBottom = min(resizeAnchorTopLeft.y - minSide, max(rawPoint.y, bounds.minY))
                selectionRect = CGRect(
                    x: resizeAnchorTopLeft.x,
                    y: newBottom,
                    width: newRight - resizeAnchorTopLeft.x,
                    height: resizeAnchorTopLeft.y - newBottom
                )
                positionToolbarAboveSelection()
                needsDisplay = true

            case .drawAnnotation:
                guard var item = activeItem else { return }
                let clamped = CGPoint(
                    x: max(selectionRect.minX, min(rawPoint.x, selectionRect.maxX)),
                    y: max(selectionRect.minY, min(rawPoint.y, selectionRect.maxY))
                )

                switch item.tool {
                case .rectangle, .ellipse:
                    var endPt = clamped
                    if event.modifierFlags.contains(.shift) {
                        let dx = endPt.x - item.startPoint.x
                        let dy = endPt.y - item.startPoint.y
                        let side = max(abs(dx), abs(dy))
                        endPt = CGPoint(
                            x: item.startPoint.x + (dx >= 0 ? side : -side),
                            y: item.startPoint.y + (dy >= 0 ? side : -side)
                        )
                    }
                    item.endPoint = endPt

                case .brush:
                    if let last = item.points.last {
                        let dist = hypot(clamped.x - last.x, clamped.y - last.y)
                        if dist >= 1.5 {
                            item.points.append(clamped)
                        }
                    } else {
                        item.points.append(clamped)
                    }
                }

                activeItem = item
                needsDisplay = true

            case .none:
                break
            }
        }
    }

    private func playShutterSound() {
        let shutterPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if let sound = NSSound(contentsOfFile: shutterPath, byReference: true) {
            sound.play()
        } else {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if phase == .selecting {
            let shiftNow = event.modifierFlags.contains(.shift)
            let optionNow = event.modifierFlags.contains(.option)
            let cmdNow = event.modifierFlags.contains(.command)
            if shiftNow != isShiftDown || optionNow != isOptionDown || cmdNow != isCommandDown {
                isShiftDown = shiftNow
                isOptionDown = optionNow
                isCommandDown = cmdNow
                needsDisplay = true
            }
        }
        super.flagsChanged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        switch phase {
        case .selecting:
            dragStart = nil
            if selectionRect.width >= 8 && selectionRect.height >= 8 {
                playShutterSound()
                if isOptionDown || event.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.option) {
                    shouldSendToFloatingBoard = true
                }
                let shouldAnnotate = forceAnnotate
                    || isShiftDown
                    || event.modifierFlags.contains(.shift)
                    || NSEvent.modifierFlags.contains(.shift)
                if shouldAnnotate {
                    phase = .annotating
                    positionToolbarAboveSelection()
                    toolbar.isHidden = false
                    needsDisplay = true
                } else {
                    saveAnnotatedImageToClipboard()
                }
            } else {
                selectionRect = .zero
                needsDisplay = true
            }

        case .annotating:
            switch dragAction {
            case .moveSelection, .resizeBottomRight:
                NSCursor.pop()
                dragAction = .none
                window?.invalidateCursorRects(for: self)
                needsDisplay = true

            case .drawAnnotation:
                if let item = activeItem {
                    let isValid: Bool
                    switch item.tool {
                    case .rectangle, .ellipse:
                        let r = item.normalizedRect()
                        isValid = (r.width >= 2 || r.height >= 2)
                    case .brush:
                        isValid = !item.points.isEmpty
                    }
                    if isValid {
                        items.append(item)
                        toolbar.updateUndoEnabled(!items.isEmpty)
                    }
                    activeItem = nil
                }
                dragAction = .none
                needsDisplay = true

            case .none:
                break
            }
        }
    }

    // MARK: - Keyboard Events

    override func keyDown(with event: NSEvent) {
        // Esc 取消
        if event.keyCode == 53 {
            onFinish?()
            return
        }
        // Space 空格：选区阶段在「区域框选」与「单窗口精准吸附」间一键切换
        if event.keyCode == 49, phase == .selecting {
            isWindowPickMode.toggle()
            dragStart = nil
            if isWindowPickMode {
                updateHoveredWindow(atCocoaPoint: NSEvent.mouseLocation)
            } else {
                hoveredWindow = nil
                selectionRect = .zero
                needsDisplay = true
            }
            window?.invalidateCursorRects(for: self)
            return
        }
        // Enter / Return 保存到剪贴板
        if (event.keyCode == 36 || event.keyCode == 76), phase == .annotating {
            saveAnnotatedImageToClipboard()
            return
        }
        // Cmd+Z 撤销
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z",
           phase == .annotating {
            toolbarDidClickUndo()
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Toolbar Layout

    private func positionToolbarAboveSelection() {
        let tbSize = toolbar.frame.size
        let margin: CGFloat = 10
        let edgePad: CGFloat = 12

        // 默认放在截屏区域上方居中
        var x = selectionRect.midX - tbSize.width / 2.0
        x = max(edgePad, min(x, bounds.maxX - tbSize.width - edgePad))

        var y = selectionRect.maxY + margin
        // 若截屏上方空间不够，自动回退到截屏下方；若下方也不够，浮在截屏内部顶部
        if y + tbSize.height > bounds.maxY - edgePad {
            let belowY = selectionRect.minY - tbSize.height - margin
            if belowY >= edgePad {
                y = belowY
            } else {
                y = min(selectionRect.maxY - tbSize.height - 12, bounds.maxY - tbSize.height - edgePad)
            }
        }

        toolbar.frame = NSRect(x: round(x), y: round(y), width: tbSize.width, height: tbSize.height)
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - AnnotationToolbarDelegate

    func toolbarDidSelectTool(_ tool: AnnotationTool?) {
        currentTool = tool
        window?.invalidateCursorRects(for: self)
    }

    func toolbarDidSelectStrokeIndex(_ index: Int) {
        guard index >= 0 && index < kStrokePresets.count else { return }
        currentStrokeIndex = index
    }

    func toolbarDidSelectColor(_ color: NSColor) {
        currentColor = color
    }

    func toolbarDidClickUndo() {
        guard !items.isEmpty else { return }
        items.removeLast()
        toolbar.updateUndoEnabled(!items.isEmpty)
        needsDisplay = true
    }

    func toolbarDidClickCancel() {
        onFinish?()
    }

    func toolbarDidClickSave() {
        saveAnnotatedImageToClipboard()
    }

    // MARK: - High-DPI Export to Clipboard

    private func saveAnnotatedImageToClipboard() {
        let scaleX = CGFloat(screenCGImage.width) / max(bounds.width, 1.0)
        let scaleY = CGFloat(screenCGImage.height) / max(bounds.height, 1.0)

        let cropX = max(0, floor(selectionRect.minX * scaleX))
        let cropY = max(0, floor(CGFloat(screenCGImage.height) - selectionRect.maxY * scaleY))
        let cropW = min(CGFloat(screenCGImage.width) - cropX, ceil(selectionRect.width * scaleX))
        let cropH = min(CGFloat(screenCGImage.height) - cropY, ceil(selectionRect.height * scaleY))

        let pixelW = max(1, Int(cropW))
        let pixelH = max(1, Int(cropH))
        let cropRect = CGRect(x: cropX, y: cropY, width: CGFloat(pixelW), height: CGFloat(pixelH))

        guard let croppedBG = screenCGImage.cropping(to: cropRect) else {
            onFinish?()
            return
        }

        let colorSpace = screenCGImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            onFinish?()
            return
        }

        ctx.interpolationQuality = .high
        ctx.draw(croppedBG, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        // 将所有矢量形状与画笔按高清像素比例叠加绘制到截屏底图上
        for item in items {
            item.draw(in: ctx, offset: selectionRect.origin, scale: scaleX)
        }

        guard let finalCGImage = ctx.makeImage() else {
            onFinish?()
            return
        }

        let bitmapRep = NSBitmapImageRep(cgImage: finalCGImage)
        bitmapRep.size = selectionRect.size
        let finalImage = NSImage(size: selectionRect.size)
        finalImage.addRepresentation(bitmapRep)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let pngData = bitmapRep.representation(using: .png, properties: [:])
        if let pngData = pngData {
            pasteboard.setData(pngData, forType: .png)
        }
        pasteboard.writeObjects([finalImage])

        let sendToFloating = shouldSendToFloatingBoard || NSEvent.modifierFlags.contains(.option)
        onImageCaptured?(finalImage, pngData, sendToFloating)
        onFinish?()
    }
}

final class CaptureOverlayController {
    private var overlayWindow: CaptureOverlayWindow?
    private var isActive = false
    var isCapturing: Bool { isActive }
    var onImageCaptured: ((NSImage, Data?, NSScreen?, Bool) -> Void)?

    func startCapture(delaySeconds: TimeInterval = 0, forceAnnotate: Bool = false, forceFloatingBoard: Bool = false, initialWindowPick: Bool = false) {
        guard !isActive else { return }

        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            showPermissionAlert()
            return
        }

        isActive = true

        if delaySeconds > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delaySeconds) { [weak self] in
                self?.captureCurrentScreenAndPresent(
                    forceAnnotate: forceAnnotate,
                    forceFloatingBoard: forceFloatingBoard,
                    initialWindowPick: initialWindowPick
                )
            }
        } else {
            captureCurrentScreenAndPresent(
                forceAnnotate: forceAnnotate,
                forceFloatingBoard: forceFloatingBoard,
                initialWindowPick: initialWindowPick
            )
        }
    }

    private func showPermissionAlert() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "需要开启「屏幕录制」权限"
            alert.informativeText = "由于 SnapClipApp 刚更新版本，请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中重新勾选 SnapClipApp 开关（若已在列表中，先关闭再打开一次），然后重新截屏即可。"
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

    private func captureCurrentScreenAndPresent(forceAnnotate: Bool, forceFloatingBoard: Bool, initialWindowPick: Bool) {
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen = targetScreen, let primaryScreen = NSScreen.screens.first else {
            isActive = false
            return
        }

        let windowsSnapshot = WindowDetector.visibleWindows()
        let screenFrame = screen.frame
        let primaryHeight = primaryScreen.frame.height
        let quartzX = Int(round(screenFrame.origin.x))
        let quartzY = Int(round(primaryHeight - screenFrame.maxY))
        let width = Int(round(screenFrame.width))
        let height = Int(round(screenFrame.height))

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapclip_\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-t", "png", "-R", "\(quartzX),\(quartzY),\(width),\(height)", tempURL.path]
            try? process.run()
            process.waitUntilExit()

            let imageData = try? Data(contentsOf: tempURL)
            try? FileManager.default.removeItem(at: tempURL)

            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let data = imageData,
                      let nsImage = NSImage(data: data),
                      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    self.isActive = false
                    return
                }
                self.presentOverlay(
                    on: screen,
                    windowsOnScreen: windowsSnapshot,
                    nsImage: nsImage,
                    cgImage: cgImage,
                    forceAnnotate: forceAnnotate,
                    forceFloatingBoard: forceFloatingBoard,
                    initialWindowPick: initialWindowPick
                )
            }
        }
    }

    private func presentOverlay(
        on screen: NSScreen,
        windowsOnScreen: [DetectedWindowInfo],
        nsImage: NSImage,
        cgImage: CGImage,
        forceAnnotate: Bool,
        forceFloatingBoard: Bool,
        initialWindowPick: Bool
    ) {
        let window = CaptureOverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.setFrame(screen.frame, display: true)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.ignoresMouseEvents = false

        let overlayView = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screenOrigin: screen.frame.origin,
            windowsOnScreen: windowsOnScreen,
            screenImage: nsImage,
            screenCGImage: cgImage,
            forceAnnotate: forceAnnotate,
            forceFloatingBoard: forceFloatingBoard,
            initialWindowPick: initialWindowPick
        )
        overlayView.onImageCaptured = { [weak self] image, pngData, sendToFloating in
            self?.onImageCaptured?(image, pngData, screen, sendToFloating)
        }
        overlayView.onFinish = { [weak self] in
            self?.dismissOverlay()
        }

        window.contentView = overlayView
        self.overlayWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(overlayView)
    }

    private func dismissOverlay() {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        isActive = false
    }
}
