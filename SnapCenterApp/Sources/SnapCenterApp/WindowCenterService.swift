import AppKit
import ApplicationServices
import Foundation

struct CenterResult {
    let success: Bool
    let message: String
    let appName: String?
    let appliedSize: CGSize?
}

final class WindowCenterService {
    static let shared = WindowCenterService()

    private init() {}

    /// 检查是否已获得 macOS「辅助功能」权限
    func hasAccessibilityPermission(promptIfNeeded: Bool = false) -> Bool {
        if promptIfNeeded {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// 打开系统设置 -> 隐私与安全性 -> 辅助功能
    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 将指定应用的当前窗口移到所在屏幕正中间并按 spec 调整大小
    func centerWindow(for app: NSRunningApplication, using spec: WindowSizeSpec) -> CenterResult {
        guard hasAccessibilityPermission(promptIfNeeded: true) else {
            return CenterResult(
                success: false,
                message: "需要先在「系统设置 → 隐私与安全性 → 辅助功能」中允许 SnapCenter 控制窗口。",
                appName: app.localizedName,
                appliedSize: nil
            )
        }

        let appName = app.localizedName ?? "当前窗口"
        guard let windowElement = resolveTargetWindow(for: app) else {
            return CenterResult(
                success: false,
                message: "未找到「\(appName)」的可调整窗口（可能已最小化或暂无打开的窗口）。",
                appName: appName,
                appliedSize: nil
            )
        }

        // 若窗口处于全屏状态，跳过以免打断全屏空间
        if isFullScreen(windowElement) {
            return CenterResult(
                success: false,
                message: "「\(appName)」当前处于全屏模式，请先退出全屏后再居中。",
                appName: appName,
                appliedSize: nil
            )
        }

        guard let primaryScreen = NSScreen.screens.first else {
            return CenterResult(
                success: false,
                message: "未能读取显示器信息。",
                appName: appName,
                appliedSize: nil
            )
        }

        let primaryHeight = primaryScreen.frame.height
        let currentFrameAX = getWindowFrameAX(windowElement)
        let targetScreen = resolveScreen(forAXFrame: currentFrameAX, primaryHeight: primaryHeight)

        // 将目标屏幕的 visibleFrame（已自动避开菜单栏和 Dock）换算为 AX 坐标系（左上角原点）
        let visible = targetScreen.visibleFrame
        let axVisibleX = visible.minX
        let axVisibleY = primaryHeight - visible.maxY
        let axVisibleSize = visible.size

        let desiredSize = spec.resolvedSize(for: axVisibleSize)
        let desiredOrigin = CGPoint(
            x: (axVisibleX + (axVisibleSize.width - desiredSize.width) / 2.0).rounded(),
            y: (axVisibleY + (axVisibleSize.height - desiredSize.height) / 2.0).rounded()
        )

        // 三步稳健调整：先定位 -> 调尺寸 -> 读实际生效尺寸后二次精确居中
        setWindowPosition(windowElement, point: desiredOrigin)
        setWindowSize(windowElement, size: desiredSize)

        let actualSize = getWindowSize(windowElement) ?? desiredSize
        let finalOrigin = CGPoint(
            x: (axVisibleX + (axVisibleSize.width - actualSize.width) / 2.0).rounded(),
            y: (axVisibleY + (axVisibleSize.height - actualSize.height) / 2.0).rounded()
        )
        setWindowPosition(windowElement, point: finalOrigin)

        return CenterResult(
            success: true,
            message: "已将「\(appName)」居中并调整为 \(Int(actualSize.width)) × \(Int(actualSize.height))",
            appName: appName,
            appliedSize: actualSize
        )
    }

    /// 读取指定应用当前窗口的实际尺寸（以及占所在屏幕可见区域的比例）
    func captureWindowSize(for app: NSRunningApplication) -> (pixels: CGSize, percentage: CGSize)? {
        guard hasAccessibilityPermission(promptIfNeeded: false),
              let windowElement = resolveTargetWindow(for: app),
              let frameAX = getWindowFrameAX(windowElement),
              let primaryScreen = NSScreen.screens.first else {
            return nil
        }
        let targetScreen = resolveScreen(forAXFrame: frameAX, primaryHeight: primaryScreen.frame.height)
        let visibleSize = targetScreen.visibleFrame.size
        let pctW = min(100, max(10, (frameAX.width / max(1, visibleSize.width) * 100.0).rounded()))
        let pctH = min(100, max(10, (frameAX.height / max(1, visibleSize.height) * 100.0).rounded()))
        return (
            pixels: CGSize(width: frameAX.width.rounded(), height: frameAX.height.rounded()),
            percentage: CGSize(width: pctW, height: pctH)
        )
    }

    // MARK: - Private AX Helpers

    private func resolveTargetWindow(for app: NSRunningApplication) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        // 1. 优先获取当前焦点窗口
        if let focused = copyAXElementAttribute(axApp, attribute: kAXFocusedWindowAttribute as CFString),
           isValidWindow(focused) {
            return focused
        }

        // 2. 其次尝试主窗口
        if let main = copyAXElementAttribute(axApp, attribute: kAXMainWindowAttribute as CFString),
           isValidWindow(main) {
            return main
        }

        // 3. 回退到窗口列表中的第一个标准可见窗口
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
        if err == .success, let windows = value as? [AXUIElement] {
            for win in windows {
                if isValidWindow(win) {
                    return win
                }
            }
        }
        return nil
    }

    private func isValidWindow(_ element: AXUIElement) -> Bool {
        // 忽略最小化的窗口
        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let isMin = minimizedRef as? Bool, isMin {
            return false
        }
        // 确认有合理尺寸
        if let size = getWindowSize(element) {
            return size.width >= 80 && size.height >= 80
        }
        return true
    }

    private func isFullScreen(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let attr = "AXFullScreen" as CFString
        if AXUIElementCopyAttributeValue(element, attr, &value) == .success,
           let full = value as? Bool {
            return full
        }
        return false
    }

    private func copyAXElementAttribute(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success, let raw = value else { return nil }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    private func getWindowPosition(_ element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let axVal = value,
              CFGetTypeID(axVal) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        let typed = unsafeBitCast(axVal, to: AXValue.self)
        guard AXValueGetValue(typed, .cgPoint, &point) else { return nil }
        return point
    }

    private func getWindowSize(_ element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let axVal = value,
              CFGetTypeID(axVal) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        let typed = unsafeBitCast(axVal, to: AXValue.self)
        guard AXValueGetValue(typed, .cgSize, &size) else { return nil }
        return size
    }

    private func getWindowFrameAX(_ element: AXUIElement) -> CGRect? {
        guard let pos = getWindowPosition(element),
              let size = getWindowSize(element) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    private func setWindowPosition(_ element: AXUIElement, point: CGPoint) {
        var mutablePoint = point
        if let axValue = AXValueCreate(.cgPoint, &mutablePoint) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, axValue)
        }
    }

    private func setWindowSize(_ element: AXUIElement, size: CGSize) {
        var mutableSize = size
        if let axValue = AXValueCreate(.cgSize, &mutableSize) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, axValue)
        }
    }

    /// 根据窗口当前位置（AX 坐标系）识别它所在的显示器
    private func resolveScreen(forAXFrame frameAX: CGRect?, primaryHeight: CGFloat) -> NSScreen {
        guard let frameAX else {
            return NSScreen.main ?? NSScreen.screens.first!
        }

        // 把窗口从 AX 坐标系转换为 AppKit 坐标系
        let appKitRect = CGRect(
            x: frameAX.origin.x,
            y: primaryHeight - frameAX.origin.y - frameAX.height,
            width: frameAX.width,
            height: frameAX.height
        )
        let center = CGPoint(x: appKitRect.midX, y: appKitRect.midY)

        // 1. 中心点直接落在某个屏幕上
        if let matched = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return matched
        }

        // 2. 按相交面积最大的屏幕匹配
        var bestScreen = NSScreen.main ?? NSScreen.screens.first!
        var maxArea: CGFloat = 0
        for screen in NSScreen.screens {
            let inter = screen.frame.intersection(appKitRect)
            if !inter.isNull {
                let area = inter.width * inter.height
                if area > maxArea {
                    maxArea = area
                    bestScreen = screen
                }
            }
        }
        return bestScreen
    }
}
