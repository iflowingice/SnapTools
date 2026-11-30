import AppKit
import SwiftUI

enum WindowAppearanceMode: String, CaseIterable, Identifiable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    var id: String { rawValue }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct ResolvedTheme {
    let useNativeColors: Bool
    let windowBg: Color
    let chromeBg: Color
    let sidebarBg: Color
    let rowAlternateBg: Color
    let controlBg: Color
    let primaryText: Color
    let secondaryText: Color
    let accent: Color
    let accentText: Color
    let separator: Color
    let effectiveAppearance: NSAppearance?
}

struct ThemePreset: Identifiable, Hashable {
    let id: String
    let name: String
    let bgHex: String
    let chromeHex: String
    let sidebarHex: String
    let textHex: String
    let secondaryTextHex: String
    let accentHex: String
    let isDark: Bool
    let isNative: Bool
}

final class WindowThemeSettings: ObservableObject {
    static let presets: [ThemePreset] = [
        ThemePreset(
            id: "native",
            name: "原生默认",
            bgHex: "#FFFFFF",
            chromeHex: "#F3F3F3",
            sidebarHex: "#EAEAEA",
            textHex: "#1D1D1F",
            secondaryTextHex: "#6E6E73",
            accentHex: "#007AFF",
            isDark: false,
            isNative: true
        ),
        ThemePreset(
            id: "warm-paper",
            name: "暖纸护眼",
            bgHex: "#FAF6EE",
            chromeHex: "#F1E9DA",
            sidebarHex: "#EAE0CE",
            textHex: "#3A2F24",
            secondaryTextHex: "#7A6A58",
            accentHex: "#C46A2B",
            isDark: false,
            isNative: false
        ),
        ThemePreset(
            id: "ice-blue",
            name: "清爽冰蓝",
            bgHex: "#F3F8FD",
            chromeHex: "#E4EFFA",
            sidebarHex: "#DAE8F7",
            textHex: "#1B2D40",
            secondaryTextHex: "#5A728A",
            accentHex: "#2574D9",
            isDark: false,
            isNative: false
        ),
        ThemePreset(
            id: "sage-green",
            name: "莫兰迪绿",
            bgHex: "#F3F8F5",
            chromeHex: "#E4EFE9",
            sidebarHex: "#D9E8E0",
            textHex: "#1D342A",
            secondaryTextHex: "#5A7568",
            accentHex: "#2B825B",
            isDark: false,
            isNative: false
        ),
        ThemePreset(
            id: "lavender",
            name: "柔雾淡紫",
            bgHex: "#F8F5FC",
            chromeHex: "#ECE5F7",
            sidebarHex: "#E3DAF2",
            textHex: "#2B223B",
            secondaryTextHex: "#6D6085",
            accentHex: "#7950D6",
            isDark: false,
            isNative: false
        ),
        ThemePreset(
            id: "midnight",
            name: "暗夜深蓝",
            bgHex: "#111827",
            chromeHex: "#1A2334",
            sidebarHex: "#151D2C",
            textHex: "#EEF2F7",
            secondaryTextHex: "#94A3B8",
            accentHex: "#38BDF8",
            isDark: true,
            isNative: false
        ),
        ThemePreset(
            id: "graphite",
            name: "高级石墨",
            bgHex: "#1C1D20",
            chromeHex: "#25272B",
            sidebarHex: "#202226",
            textHex: "#F1F3F5",
            secondaryTextHex: "#9BA1A8",
            accentHex: "#5E9BFF",
            isDark: true,
            isNative: false
        )
    ]

    @Published var appearanceMode: WindowAppearanceMode = .system {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: appearanceKey) }
    }
    @Published var selectedPresetID: String = "native" {
        didSet { UserDefaults.standard.set(selectedPresetID, forKey: presetKey) }
    }
    @Published var customBgColor: Color = Color(red: 0.98, green: 0.96, blue: 0.93) {
        didSet { saveHex(customBgColor, key: bgHexKey) }
    }
    @Published var customTextColor: Color = Color(red: 0.15, green: 0.15, blue: 0.16) {
        didSet { saveHex(customTextColor, key: textHexKey) }
    }
    @Published var customAccentColor: Color = .accentColor {
        didSet { saveHex(customAccentColor, key: accentHexKey) }
    }
    @Published var autoContrastText: Bool = true {
        didSet { UserDefaults.standard.set(autoContrastText, forKey: autoTextKey) }
    }
    @Published var windowOpacity: Double = 1.0 {
        didSet { UserDefaults.standard.set(windowOpacity, forKey: opacityKey) }
    }

    private let appearanceKey = "snapfinder.theme.appearance"
    private let presetKey = "snapfinder.theme.preset"
    private let bgHexKey = "snapfinder.theme.customBg"
    private let textHexKey = "snapfinder.theme.customText"
    private let accentHexKey = "snapfinder.theme.customAccent"
    private let autoTextKey = "snapfinder.theme.autoText"
    private let opacityKey = "snapfinder.theme.opacity"

    init() {
        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: appearanceKey),
           let parsed = WindowAppearanceMode(rawValue: raw) {
            self.appearanceMode = parsed
        }
        if let pid = ud.string(forKey: presetKey) {
            self.selectedPresetID = pid
        }
        if let hex = ud.string(forKey: bgHexKey), let c = Self.color(fromHex: hex) {
            self.customBgColor = c
        }
        if let hex = ud.string(forKey: textHexKey), let c = Self.color(fromHex: hex) {
            self.customTextColor = c
        }
        if let hex = ud.string(forKey: accentHexKey), let c = Self.color(fromHex: hex) {
            self.customAccentColor = c
        }
        if ud.object(forKey: autoTextKey) != nil {
            self.autoContrastText = ud.bool(forKey: autoTextKey)
        }
        if ud.object(forKey: opacityKey) != nil {
            self.windowOpacity = max(0.45, min(1.0, ud.double(forKey: opacityKey)))
        }
    }

    var resolved: ResolvedTheme {
        if selectedPresetID == "native" {
            return ResolvedTheme(
                useNativeColors: true,
                windowBg: Color(NSColor.textBackgroundColor),
                chromeBg: Color(NSColor.windowBackgroundColor),
                sidebarBg: .clear,
                rowAlternateBg: Color.primary.opacity(0.03),
                controlBg: Color(NSColor.controlBackgroundColor),
                primaryText: .primary,
                secondaryText: .secondary,
                accent: .accentColor,
                accentText: .white,
                separator: Color(NSColor.separatorColor),
                effectiveAppearance: appearanceMode.nsAppearance
            )
        }

        if let preset = Self.presets.first(where: { $0.id == selectedPresetID }), !preset.isNative {
            let bg = Self.color(fromHex: preset.bgHex) ?? .white
            let chrome = Self.color(fromHex: preset.chromeHex) ?? bg
            let sidebar = Self.color(fromHex: preset.sidebarHex) ?? chrome
            let text = Self.color(fromHex: preset.textHex) ?? .primary
            let secText = Self.color(fromHex: preset.secondaryTextHex) ?? .secondary
            let accent = Self.color(fromHex: preset.accentHex) ?? .accentColor
            let accentText: Color = Self.isDarkColor(accent) ? .white : .black
            let altBg = preset.isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.028)
            let ctrlBg = preset.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
            let sep = preset.isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.11)
            let appMode = NSAppearance(named: preset.isDark ? .darkAqua : .aqua)

            return ResolvedTheme(
                useNativeColors: false,
                windowBg: bg,
                chromeBg: chrome,
                sidebarBg: sidebar,
                rowAlternateBg: altBg,
                controlBg: ctrlBg,
                primaryText: text,
                secondaryText: secText,
                accent: accent,
                accentText: accentText,
                separator: sep,
                effectiveAppearance: appMode
            )
        }

        // 自定义配色：从背景色自动推导配套工具栏、侧边栏、高对比度文字与分割线
        let isDarkBg = Self.isDarkColor(customBgColor)
        let chrome = Self.adjustBrightness(of: customBgColor, delta: isDarkBg ? 0.05 : -0.045)
        let sidebar = Self.adjustBrightness(of: customBgColor, delta: isDarkBg ? 0.03 : -0.075)
        let primaryText: Color = autoContrastText
            ? (isDarkBg ? Color(red: 0.94, green: 0.95, blue: 0.97) : Color(red: 0.13, green: 0.14, blue: 0.16))
            : customTextColor
        let secondaryText: Color = primaryText.opacity(isDarkBg ? 0.65 : 0.62)
        let accentText: Color = Self.isDarkColor(customAccentColor) ? .white : .black
        let altBg = isDarkBg ? Color.white.opacity(0.04) : Color.black.opacity(0.03)
        let ctrlBg = isDarkBg ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        let sep = isDarkBg ? Color.white.opacity(0.13) : Color.black.opacity(0.12)
        let appMode = NSAppearance(named: isDarkBg ? .darkAqua : .aqua)

        return ResolvedTheme(
            useNativeColors: false,
            windowBg: customBgColor,
            chromeBg: chrome,
            sidebarBg: sidebar,
            rowAlternateBg: altBg,
            controlBg: ctrlBg,
            primaryText: primaryText,
            secondaryText: secondaryText,
            accent: customAccentColor,
            accentText: accentText,
            separator: sep,
            effectiveAppearance: appMode
        )
    }

    func applyPreset(_ preset: ThemePreset) {
        selectedPresetID = preset.id
        if !preset.isNative {
            if let bg = Self.color(fromHex: preset.bgHex) { customBgColor = bg }
            if let tx = Self.color(fromHex: preset.textHex) { customTextColor = tx }
            if let ac = Self.color(fromHex: preset.accentHex) { customAccentColor = ac }
        }
    }

    func updateCustomBg(_ color: Color) {
        selectedPresetID = "custom"
        customBgColor = color
    }

    func updateCustomText(_ color: Color) {
        selectedPresetID = "custom"
        autoContrastText = false
        customTextColor = color
    }

    func updateCustomAccent(_ color: Color) {
        selectedPresetID = "custom"
        customAccentColor = color
    }

    private func saveHex(_ color: Color, key: String) {
        if let hex = Self.hexString(from: color) {
            UserDefaults.standard.set(hex, forKey: key)
        }
    }

    static func isDarkColor(_ color: Color) -> Bool {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return false }
        let lum = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return lum < 0.52
    }

    static func adjustBrightness(of color: Color, delta: CGFloat) -> Color {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let r = max(0, min(1, rgb.redComponent + delta))
        let g = max(0, min(1, rgb.greenComponent + delta))
        let b = max(0, min(1, rgb.blueComponent + delta))
        return Color(red: Double(r), green: Double(g), blue: Double(b))
    }

    static func color(fromHex hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func hexString(from color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
