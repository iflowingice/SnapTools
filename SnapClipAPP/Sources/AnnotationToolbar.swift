import Cocoa

protocol AnnotationToolbarDelegate: AnyObject {
    func toolbarDidSelectTool(_ tool: AnnotationTool?)
    func toolbarDidSelectStrokeIndex(_ index: Int)
    func toolbarDidSelectColor(_ color: NSColor)
    func toolbarDidClickUndo()
    func toolbarDidClickCancel()
    func toolbarDidClickSave()
}

private enum VectorIconKind {
    case rect
    case circle
    case pencil
    case undo
    case cancel
    case confirm
}

private let kAccentGreen = NSColor(srgbRed: 0.03, green: 0.76, blue: 0.38, alpha: 1.0) // #07C160
private let kCancelRed   = NSColor(srgbRed: 0.98, green: 0.32, blue: 0.32, alpha: 1.0) // #FA5151
private let kIconInk     = NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1.0) // #242426
private let kIconMuted   = NSColor(srgbRed: 0.76, green: 0.76, blue: 0.78, alpha: 1.0) // #C2C2C7

private final class VectorToolbarButton: NSButton {
    let iconKind: VectorIconKind
    var isPicked: Bool = false {
        didSet { needsDisplay = true }
    }
    private var isHovered: Bool = false {
        didSet { needsDisplay = true }
    }
    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, kind: VectorIconKind) {
        self.iconKind = kind
        super.init(frame: frame)
        isBordered = false
        title = ""
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()

        // 悬停或选中时的柔和浅底色
        if isPicked {
            let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            kAccentGreen.withAlphaComponent(0.12).setFill()
            bg.fill()
        } else if isHovered && isEnabled {
            let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            NSColor.black.withAlphaComponent(0.055).setFill()
            bg.fill()
        }

        let strokeColor: NSColor
        switch iconKind {
        case .cancel:
            strokeColor = kCancelRed
        case .confirm:
            strokeColor = kAccentGreen
        case .undo:
            strokeColor = isEnabled ? kIconInk : kIconMuted
        case .rect, .circle, .pencil:
            strokeColor = isPicked ? kAccentGreen : kIconInk
        }

        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let cx = bounds.midX
        let cy = bounds.midY

        switch iconKind {
        case .rect:
            ctx.setLineWidth(1.6)
            let r = CGRect(x: cx - 8.5, y: cy - 7.5, width: 17, height: 15)
            let path = CGPath(roundedRect: r, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()

        case .circle:
            ctx.setLineWidth(1.6)
            let r = CGRect(x: cx - 8.5, y: cy - 8.5, width: 17, height: 17)
            ctx.strokeEllipse(in: r)

        case .pencil:
            // 参考图同款 45° 细线铅笔（左下笔尖，右上笔尾）
            ctx.setLineWidth(1.55)
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: -CGFloat.pi / 4.0)
            // 笔身矩形（去掉左端封闭改为笔尖）
            let body = CGMutablePath()
            body.move(to: CGPoint(x: -5.5, y: -2.6))
            body.addLine(to: CGPoint(x: 6.8, y: -2.6))
            body.addLine(to: CGPoint(x: 6.8, y: 2.6))
            body.addLine(to: CGPoint(x: -5.5, y: 2.6))
            body.addLine(to: CGPoint(x: -9.8, y: 0.0))
            body.closeSubpath()
            ctx.addPath(body)
            ctx.strokePath()

            // 笔尖分隔线与笔尾橡皮擦分隔线
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -5.2, y: -2.5))
            ctx.addLine(to: CGPoint(x: -5.2, y: 2.5))
            ctx.move(to: CGPoint(x: 3.8, y: -2.5))
            ctx.addLine(to: CGPoint(x: 3.8, y: 2.5))
            ctx.strokePath()

        case .undo:
            // 参考图同款精致左回弯撤销箭头（NSButton 为 flipped 坐标系，Y 轴向下）
            ctx.setLineWidth(1.6)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - 6.5, y: cy + 6.5))
            ctx.addLine(to: CGPoint(x: cx + 1.5, y: cy + 6.5))
            ctx.addArc(
                center: CGPoint(x: cx + 1.5, y: cy + 1.2),
                radius: 5.3,
                startAngle: CGFloat.pi / 2.0,
                endAngle: -CGFloat.pi / 2.0,
                clockwise: true
            )
            ctx.addLine(to: CGPoint(x: cx - 5.8, y: cy - 4.1))
            ctx.strokePath()

            // 左上箭头尖
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - 2.3, y: cy - 7.5))
            ctx.addLine(to: CGPoint(x: cx - 6.2, y: cy - 4.1))
            ctx.addLine(to: CGPoint(x: cx - 2.3, y: cy - 0.7))
            ctx.strokePath()

        case .cancel:
            // 参考图同款珊瑚红细线 ×
            ctx.setLineWidth(1.75)
            let d: CGFloat = 6.5
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - d, y: cy - d))
            ctx.addLine(to: CGPoint(x: cx + d, y: cy + d))
            ctx.move(to: CGPoint(x: cx - d, y: cy + d))
            ctx.addLine(to: CGPoint(x: cx + d, y: cy - d))
            ctx.strokePath()

        case .confirm:
            // 参考图同款翠绿细线 ✓（Y 轴向下：左中 → 左下折点 → 右上）
            ctx.setLineWidth(1.9)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - 7.5, y: cy - 0.2))
            ctx.addLine(to: CGPoint(x: cx - 2.2, y: cy + 5.5))
            ctx.addLine(to: CGPoint(x: cx + 8.0, y: cy - 5.8))
            ctx.strokePath()
        }

        ctx.restoreGState()
    }
}

private final class StrokeDotButton: NSButton {
    var dotDiameter: CGFloat = 8
    var dotColor: NSColor = kIconInk
    var isPicked: Bool = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()

        if isPicked {
            let ringRect = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setFillColor(kAccentGreen.withAlphaComponent(0.12).cgColor)
            ctx.fillEllipse(in: ringRect)
            ctx.setStrokeColor(kAccentGreen.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: ringRect)
        }

        let r = dotDiameter / 2.0
        let dotRect = CGRect(
            x: bounds.midX - r,
            y: bounds.midY - r,
            width: dotDiameter,
            height: dotDiameter
        )
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: dotRect)

        // 若当前选了纯白色，加一圈细灰边防止在白底工具栏里看不清
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: dotRect)

        ctx.restoreGState()
    }
}

private final class ColorSwatchButton: NSButton {
    var swatchColor: NSColor = .red
    var isPicked: Bool = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()

        let swatchRect = bounds.insetBy(dx: 4, dy: 4)
        ctx.setFillColor(swatchColor.cgColor)
        ctx.fillEllipse(in: swatchRect)

        // 浅色（如纯白）加细灰内描边
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.16).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: swatchRect)

        if isPicked {
            let ringRect = bounds.insetBy(dx: 1.5, dy: 1.5)
            ctx.setStrokeColor(kAccentGreen.cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: ringRect)
        }

        ctx.restoreGState()
    }
}

final class AnnotationToolbarView: NSView {
    weak var delegate: AnnotationToolbarDelegate?

    private var rectButton: VectorToolbarButton!
    private var ellipseButton: VectorToolbarButton!
    private var brushButton: VectorToolbarButton!
    private var strokeButtons: [StrokeDotButton] = []
    private var colorButtons: [ColorSwatchButton] = []
    private var undoButton: VectorToolbarButton!
    private var cancelButton: VectorToolbarButton!
    private var saveButton: VectorToolbarButton!

    private var selectedTool: AnnotationTool? = AnnotationPreferences.lastTool
    private var selectedStrokeIndex: Int = AnnotationPreferences.lastStrokeIndex
    private var selectedColor: NSColor = kColorPresets[AnnotationPreferences.lastColorIndex].color

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 580, height: 46))
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.black.withAlphaComponent(0.07).cgColor
        layer?.masksToBounds = false

        // 柔和悬浮投影
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.withAlphaComponent(0.22).cgColor
        layer?.shadowOpacity = 1.0
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        setupControls()
        syncSelectionUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateUndoEnabled(_ enabled: Bool) {
        undoButton.isEnabled = enabled
        undoButton.needsDisplay = true
    }

    private func setupControls() {
        var x: CGFloat = 12
        let h: CGFloat = 46
        let btnSize: CGFloat = 32

        // 1. 矢量形状（方框、圆/椭圆）+ 画笔
        rectButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .rect)
        rectButton.toolTip = "矢量方框（按住 Shift 画正方形）"
        rectButton.target = self
        rectButton.action = #selector(onSelectRect)
        addSubview(rectButton)
        x += 36

        ellipseButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .circle)
        ellipseButton.toolTip = "矢量圆 / 椭圆（按住 Shift 画正圆）"
        ellipseButton.target = self
        ellipseButton.action = #selector(onSelectEllipse)
        addSubview(ellipseButton)
        x += 36

        brushButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .pencil)
        brushButton.toolTip = "画笔自由涂鸦"
        brushButton.target = self
        brushButton.action = #selector(onSelectBrush)
        addSubview(brushButton)
        x += 38

        addSeparator(at: x, height: h)
        x += 10

        // 2. 粗细（5 档圆圈大小直观表示）
        for (idx, preset) in kStrokePresets.enumerated() {
            let btn = StrokeDotButton(frame: NSRect(x: x, y: (h - 24) / 2, width: 24, height: 24))
            btn.dotDiameter = preset.dotDiameter
            btn.dotColor = selectedColor
            btn.tag = idx
            btn.toolTip = "粗细：\(preset.label)（\(Int(preset.lineWidth))px）"
            btn.target = self
            btn.action = #selector(onSelectStroke(_:))
            addSubview(btn)
            strokeButtons.append(btn)
            x += 25
        }
        x += 5

        addSeparator(at: x, height: h)
        x += 10

        // 3. 颜色选择
        for (idx, preset) in kColorPresets.enumerated() {
            let btn = ColorSwatchButton(frame: NSRect(x: x, y: (h - 22) / 2, width: 22, height: 22))
            btn.swatchColor = preset.color
            btn.tag = idx
            btn.toolTip = "颜色：\(preset.name)"
            btn.target = self
            btn.action = #selector(onSelectColor(_:))
            addSubview(btn)
            colorButtons.append(btn)
            x += 23
        }
        x += 6

        addSeparator(at: x, height: h)
        x += 10

        // 4. 撤销、取消（红 ×）、保存进剪贴板（绿 ✓）
        undoButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .undo)
        undoButton.toolTip = "撤销上一步（⌘Z）"
        undoButton.target = self
        undoButton.action = #selector(onUndo)
        undoButton.isEnabled = false
        addSubview(undoButton)
        x += 36

        cancelButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .cancel)
        cancelButton.toolTip = "取消截屏（Esc）"
        cancelButton.target = self
        cancelButton.action = #selector(onCancel)
        addSubview(cancelButton)
        x += 36

        saveButton = VectorToolbarButton(frame: NSRect(x: x, y: (h - btnSize) / 2, width: btnSize, height: btnSize), kind: .confirm)
        saveButton.toolTip = "保存涂鸦结果到剪贴板（Enter）"
        saveButton.target = self
        saveButton.action = #selector(onSave)
        addSubview(saveButton)
        x += 44

        setFrameSize(NSSize(width: x, height: h))
    }

    private func addSeparator(at x: CGFloat, height: CGFloat) {
        let sep = NSView(frame: NSRect(x: x, y: (height - 18) / 2, width: 1, height: 18))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.11).cgColor
        addSubview(sep)
    }

    private func syncSelectionUI() {
        rectButton.isPicked = (selectedTool == .rectangle)
        ellipseButton.isPicked = (selectedTool == .ellipse)
        brushButton.isPicked = (selectedTool == .brush)

        for (idx, btn) in strokeButtons.enumerated() {
            btn.isPicked = (idx == selectedStrokeIndex)
            btn.dotColor = selectedColor
            btn.needsDisplay = true
        }
        for (idx, btn) in colorButtons.enumerated() {
            btn.isPicked = (kColorPresets[idx].color == selectedColor)
        }
    }

    @objc private func onSelectRect() {
        selectedTool = (selectedTool == .rectangle) ? nil : .rectangle
        AnnotationPreferences.lastTool = selectedTool
        syncSelectionUI()
        delegate?.toolbarDidSelectTool(selectedTool)
    }

    @objc private func onSelectEllipse() {
        selectedTool = (selectedTool == .ellipse) ? nil : .ellipse
        AnnotationPreferences.lastTool = selectedTool
        syncSelectionUI()
        delegate?.toolbarDidSelectTool(selectedTool)
    }

    @objc private func onSelectBrush() {
        selectedTool = (selectedTool == .brush) ? nil : .brush
        AnnotationPreferences.lastTool = selectedTool
        syncSelectionUI()
        delegate?.toolbarDidSelectTool(selectedTool)
    }

    @objc private func onSelectStroke(_ sender: NSButton) {
        selectedStrokeIndex = sender.tag
        AnnotationPreferences.lastStrokeIndex = sender.tag
        syncSelectionUI()
        delegate?.toolbarDidSelectStrokeIndex(sender.tag)
    }

    @objc private func onSelectColor(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < kColorPresets.count else { return }
        selectedColor = kColorPresets[idx].color
        AnnotationPreferences.lastColorIndex = idx
        syncSelectionUI()
        delegate?.toolbarDidSelectColor(selectedColor)
    }

    @objc private func onUndo() {
        delegate?.toolbarDidClickUndo()
    }

    @objc private func onCancel() {
        delegate?.toolbarDidClickCancel()
    }

    @objc private func onSave() {
        delegate?.toolbarDidClickSave()
    }
}
