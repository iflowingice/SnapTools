import Cocoa

struct DetectedWindowInfo {
    let windowID: CGWindowID
    let ownerName: String
    let title: String
    /// Quartz 屏幕坐标（原点在主屏左上角，Y 向下）
    let quartzFrame: CGRect
    /// Cocoa 屏幕坐标（原点在主屏左下角，Y 向上）
    let cocoaFrame: CGRect
}

enum WindowDetector {
    /// 获取当前屏幕上所有可见的应用窗口（按从前到后 Z 轴顺序）
    static func visibleWindows(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [DetectedWindowInfo] {
        guard let primaryScreen = NSScreen.screens.first else { return [] }
        let primaryHeight = primaryScreen.frame.height

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [DetectedWindowInfo] = []
        for dict in rawList {
            guard let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                  pid != excludingPID else { continue }

            // 仅保留正常应用窗口层级（layer == 0），过滤菜单栏、Dock、系统浮层
            let layer = (dict[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }

            let alpha = (dict[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let windowNumber = dict[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let qRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            // 过滤掉过小的不可见辅助窗口
            guard qRect.width >= 40, qRect.height >= 40 else { continue }

            let owner = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            if owner == "Window Server" || owner == "Dock" || owner == "Control Center" {
                continue
            }
            let title = (dict[kCGWindowName as String] as? String) ?? ""

            let cocoaY = primaryHeight - qRect.origin.y - qRect.height
            let cRect = CGRect(x: qRect.origin.x, y: cocoaY, width: qRect.width, height: qRect.height)

            result.append(DetectedWindowInfo(
                windowID: CGWindowID(windowNumber),
                ownerName: owner,
                title: title,
                quartzFrame: qRect,
                cocoaFrame: cRect
            ))
        }
        return result
    }

    /// 查找指定屏幕坐标（Cocoa 坐标）下最顶层的可见窗口
    static func window(atCocoaPoint point: CGPoint, in windows: [DetectedWindowInfo]) -> DetectedWindowInfo? {
        return windows.first(where: { $0.cocoaFrame.contains(point) })
    }
}
