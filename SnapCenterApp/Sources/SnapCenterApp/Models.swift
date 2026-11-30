import Foundation
import Carbon

/// 尺寸定义方式：固定像素 或 屏幕可见区域百分比
enum SizeMode: String, Codable, CaseIterable, Identifiable {
    case pixels
    case percentage

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pixels: return "固定像素 (px)"
        case .percentage: return "屏幕比例 (%)"
        }
    }
}

/// 一组窗口尺寸配置
struct WindowSizeSpec: Codable, Equatable, Hashable {
    var mode: SizeMode
    var width: Double
    var height: Double

    var displayText: String {
        switch mode {
        case .pixels:
            return "\(Int(width.rounded())) × \(Int(height.rounded())) px"
        case .percentage:
            return "\(Int(width.rounded()))% × \(Int(height.rounded()))%"
        }
    }

    /// 计算在指定屏幕可见区域内的目标像素尺寸（自动钳制不超出屏幕）
    func resolvedSize(for visibleSize: CGSize) -> CGSize {
        let rawW: CGFloat
        let rawH: CGFloat
        switch mode {
        case .pixels:
            rawW = CGFloat(width)
            rawH = CGFloat(height)
        case .percentage:
            rawW = visibleSize.width * CGFloat(width) / 100.0
            rawH = visibleSize.height * CGFloat(height) / 100.0
        }
        let clampedW = min(max(240, rawW.rounded()), visibleSize.width)
        let clampedH = min(max(180, rawH.rounded()), visibleSize.height)
        return CGSize(width: clampedW, height: clampedH)
    }
}

/// 常用尺寸预设
struct SizePreset: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var spec: WindowSizeSpec

    static let defaults: [SizePreset] = [
        SizePreset(name: "标准办公", spec: WindowSizeSpec(mode: .pixels, width: 1440, height: 900)),
        SizePreset(name: "宽屏设计", spec: WindowSizeSpec(mode: .pixels, width: 1680, height: 1050)),
        SizePreset(name: "紧凑阅读", spec: WindowSizeSpec(mode: .pixels, width: 1200, height: 800)),
        SizePreset(name: "舒适居中", spec: WindowSizeSpec(mode: .percentage, width: 80, height: 85)),
        SizePreset(name: "大屏专注", spec: WindowSizeSpec(mode: .percentage, width: 92, height: 92))
    ]
}

/// 单个软件的专属尺寸规则
struct AppSizeRule: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var bundleIdentifier: String
    var appName: String
    var spec: WindowSizeSpec
    var isEnabled: Bool = true
}

/// 左键单击菜单栏图标的行为
enum MenuBarLeftClickAction: String, Codable, CaseIterable, Identifiable {
    case centerActiveWindow
    case toggleControlPanel

    var id: String { rawValue }

    var label: String {
        switch self {
        case .centerActiveWindow: return "直接一键居中当前窗口（推荐）"
        case .toggleControlPanel: return "显示 / 隐藏控制面板"
        }
    }
}

/// 全局快捷键定义
struct HotKeyShortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// 默认快捷键：Control + Option + C
    static let defaultShortcut = HotKeyShortcut(
        keyCode: UInt32(kVK_ANSI_C),
        carbonModifiers: UInt32(controlKey | optionKey)
    )

    var displayString: String {
        var parts: [String] = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        parts.append(Self.keyCodeToString(keyCode))
        return parts.joined()
    }

    static func keyCodeToString(_ keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9",
            UInt32(kVK_Space): "Space",
            UInt32(kVK_Return): "↩",
            UInt32(kVK_Tab): "⇥",
            UInt32(kVK_Delete): "⌫",
            UInt32(kVK_Escape): "⎋",
            UInt32(kVK_LeftArrow): "←",
            UInt32(kVK_RightArrow): "→",
            UInt32(kVK_UpArrow): "↑",
            UInt32(kVK_DownArrow): "↓",
            UInt32(kVK_ANSI_Minus): "-",
            UInt32(kVK_ANSI_Equal): "=",
            UInt32(kVK_ANSI_LeftBracket): "[",
            UInt32(kVK_ANSI_RightBracket): "]",
            UInt32(kVK_ANSI_Semicolon): ";",
            UInt32(kVK_ANSI_Quote): "'",
            UInt32(kVK_ANSI_Comma): ",",
            UInt32(kVK_ANSI_Period): ".",
            UInt32(kVK_ANSI_Slash): "/",
            UInt32(kVK_ANSI_Backslash): "\\",
            UInt32(kVK_ANSI_Grave): "`"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }
}

/// 持久化配置总结构
struct AppConfiguration: Codable {
    var defaultSpec: WindowSizeSpec = WindowSizeSpec(mode: .pixels, width: 1440, height: 900)
    var presets: [SizePreset] = SizePreset.defaults
    var appRules: [AppSizeRule] = []
    var hotKeyEnabled: Bool = true
    var hotKey: HotKeyShortcut = .defaultShortcut
    var leftClickAction: MenuBarLeftClickAction = .centerActiveWindow
}
