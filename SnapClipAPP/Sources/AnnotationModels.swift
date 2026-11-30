import Cocoa

enum AnnotationTool: String, Equatable {
    case rectangle = "rectangle"
    case ellipse = "ellipse"
    case brush = "brush"
}

enum AnnotationPreferences {
    private static let toolKey = "snapclip.lastAnnotationTool"
    private static let strokeIndexKey = "snapclip.lastStrokeIndex"
    private static let colorIndexKey = "snapclip.lastColorIndex"

    static var lastTool: AnnotationTool? {
        get {
            guard let raw = UserDefaults.standard.string(forKey: toolKey) else {
                return .rectangle // 首次默认选中第 1 个方框
            }
            if raw == "none" {
                return nil
            }
            return AnnotationTool(rawValue: raw) ?? .rectangle
        }
        set {
            UserDefaults.standard.set(newValue?.rawValue ?? "none", forKey: toolKey)
        }
    }

    static var lastStrokeIndex: Int {
        get {
            guard UserDefaults.standard.object(forKey: strokeIndexKey) != nil else { return 1 }
            let idx = UserDefaults.standard.integer(forKey: strokeIndexKey)
            return max(0, min(idx, kStrokePresets.count - 1))
        }
        set {
            UserDefaults.standard.set(max(0, min(newValue, kStrokePresets.count - 1)), forKey: strokeIndexKey)
        }
    }

    static var lastColorIndex: Int {
        get {
            guard UserDefaults.standard.object(forKey: colorIndexKey) != nil else { return 0 }
            let idx = UserDefaults.standard.integer(forKey: colorIndexKey)
            return max(0, min(idx, kColorPresets.count - 1))
        }
        set {
            UserDefaults.standard.set(max(0, min(newValue, kColorPresets.count - 1)), forKey: colorIndexKey)
        }
    }
}

struct StrokePreset {
    let lineWidth: CGFloat
    let dotDiameter: CGFloat
    let label: String
}

let kStrokePresets: [StrokePreset] = [
    StrokePreset(lineWidth: 2.0,  dotDiameter: 5,  label: "极细"),
    StrokePreset(lineWidth: 4.0,  dotDiameter: 8,  label: "细"),
    StrokePreset(lineWidth: 6.5,  dotDiameter: 11, label: "中"),
    StrokePreset(lineWidth: 10.0, dotDiameter: 14, label: "粗"),
    StrokePreset(lineWidth: 15.0, dotDiameter: 17, label: "极粗")
]

struct ColorPreset {
    let name: String
    let color: NSColor
}

let kColorPresets: [ColorPreset] = [
    ColorPreset(name: "鲜红", color: NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1.0)),
    ColorPreset(name: "橙色", color: NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1.0)),
    ColorPreset(name: "明黄", color: NSColor(srgbRed: 1.00, green: 0.84, blue: 0.04, alpha: 1.0)),
    ColorPreset(name: "翠绿", color: NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1.0)),
    ColorPreset(name: "天蓝", color: NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1.0)),
    ColorPreset(name: "紫色", color: NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1.0)),
    ColorPreset(name: "纯白", color: NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0)),
    ColorPreset(name: "炭黑", color: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0))
]

struct AnnotationItem {
    var tool: AnnotationTool
    var color: NSColor
    var lineWidth: CGFloat
    /// 视图坐标系（原点在左下角，或与渲染上下文一致的局部坐标系）
    var startPoint: CGPoint
    var endPoint: CGPoint
    var points: [CGPoint]

    func normalizedRect() -> CGRect {
        let minX = min(startPoint.x, endPoint.x)
        let minY = min(startPoint.y, endPoint.y)
        let width = abs(endPoint.x - startPoint.x)
        let height = abs(endPoint.y - startPoint.y)
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    func draw(in ctx: CGContext, offset: CGPoint = .zero, scale: CGFloat = 1.0) {
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth * scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch tool {
        case .rectangle:
            let raw = normalizedRect()
            let rect = CGRect(
                x: (raw.origin.x - offset.x) * scale,
                y: (raw.origin.y - offset.y) * scale,
                width: raw.size.width * scale,
                height: raw.size.height * scale
            )
            if rect.width > 0.5 || rect.height > 0.5 {
                ctx.stroke(rect)
            }

        case .ellipse:
            let raw = normalizedRect()
            let rect = CGRect(
                x: (raw.origin.x - offset.x) * scale,
                y: (raw.origin.y - offset.y) * scale,
                width: raw.size.width * scale,
                height: raw.size.height * scale
            )
            if rect.width > 0.5 || rect.height > 0.5 {
                ctx.strokeEllipse(in: rect)
            }

        case .brush:
            guard !points.isEmpty else { break }
            if points.count == 1 {
                let p = CGPoint(
                    x: (points[0].x - offset.x) * scale,
                    y: (points[0].y - offset.y) * scale
                )
                let r = (lineWidth * scale) / 2.0
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            } else {
                let mapped = points.map {
                    CGPoint(x: ($0.x - offset.x) * scale, y: ($0.y - offset.y) * scale)
                }
                ctx.beginPath()
                ctx.move(to: mapped[0])
                if mapped.count == 2 {
                    ctx.addLine(to: mapped[1])
                } else {
                    for i in 1..<(mapped.count - 1) {
                        let mid = CGPoint(
                            x: (mapped[i].x + mapped[i + 1].x) * 0.5,
                            y: (mapped[i].y + mapped[i + 1].y) * 0.5
                        )
                        ctx.addQuadCurve(to: mid, control: mapped[i])
                    }
                    if let last = mapped.last {
                        ctx.addLine(to: last)
                    }
                }
                ctx.strokePath()
            }
        }

        ctx.restoreGState()
    }
}
