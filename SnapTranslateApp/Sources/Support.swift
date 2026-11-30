import Cocoa
import Combine
import NaturalLanguage

// MARK: - 语言工具

enum Lang {
    /// 根据原文语言自动决定目标语言：中文 → 英文，其它语言 → 简体中文
    static func targetCode(for sourceCode: String) -> String {
        (sourceCode == "zh-Hans" || sourceCode == "zh-Hant") ? "en" : "zh-Hans"
    }

    /// 识别文字语言，返回语言代码（如 en / ja / zh-Hans）
    static func detect(_ text: String) -> String {
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let d = r.dominantLanguage else { return "en" }
        switch d {
        case .simplifiedChinese: return "zh-Hans"
        case .traditionalChinese: return "zh-Hant"
        default: return d.rawValue
        }
    }

    static func name(_ code: String) -> String {
        Locale(identifier: "zh-Hans").localizedString(forIdentifier: code) ?? code
    }

    /// 下载窗口里可选的常用语言
    static let common: [String] = ["en", "ja", "ko", "fr", "de", "es", "it", "pt", "ru", "zh-Hant",
                                   "ar", "th", "vi", "id", "nl", "pl", "tr", "uk", "hi"]
}

// MARK: - 坐标工具（辅助功能 API 用左上角原点，Cocoa 用左下角原点）

@MainActor
enum Geo {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func cocoa(fromAX r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func screen(containing p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    /// 以鼠标位置做一个小锚点矩形，浮层会出现在它下面
    static func pointAnchor(_ p: NSPoint) -> NSRect {
        NSRect(x: p.x - 8, y: p.y - 12, width: 16, height: 24)
    }
}

// MARK: - 历史记录保存时长

enum HistoryRetention: Int, CaseIterable, Identifiable {
    case oneDay = 1
    case threeDays = 3
    case sevenDays = 7
    case none = 0

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .oneDay: return "一天"
        case .threeDays: return "三天"
        case .sevenDays: return "七天"
        case .none: return "不保存"
        }
    }
}

// MARK: - 设置

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private let d = UserDefaults.standard

    @Published var cmdSelect: Bool { didSet { d.set(cmdSelect, forKey: "cmdSelect") } }
    @Published var hotkey: Bool { didSet { d.set(hotkey, forKey: "hotkey") } }
    @Published var screenshot: Bool { didSet { d.set(screenshot, forKey: "screenshot") } }
    @Published var pinned: Bool { didSet { d.set(pinned, forKey: "pinned") } }
    @Published var locked: Bool { didSet { d.set(locked, forKey: "locked") } }
    @Published var historyRetention: HistoryRetention {
        didSet {
            d.set(historyRetention.rawValue, forKey: "historyRetention")
            HistoryStore.shared.prune(retention: historyRetention)
        }
    }

    private init() {
        d.register(defaults: ["cmdSelect": true, "hotkey": true, "screenshot": true,
                              "pinned": false, "locked": false, "historyRetention": HistoryRetention.sevenDays.rawValue])
        cmdSelect = d.bool(forKey: "cmdSelect")
        hotkey = d.bool(forKey: "hotkey")
        screenshot = d.bool(forKey: "screenshot")
        pinned = d.bool(forKey: "pinned")
        locked = d.bool(forKey: "locked")
        historyRetention = HistoryRetention(rawValue: d.integer(forKey: "historyRetention")) ?? .sevenDays
    }
}

// MARK: - 翻译记录

struct HistoryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var original: String
    var translated: String
    var source: String
    var date = Date()
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var items: [HistoryItem] = []
    private let key = "history"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([HistoryItem].self, from: data) {
            items = list
        }
        let raw = UserDefaults.standard.object(forKey: "historyRetention") as? Int ?? HistoryRetention.sevenDays.rawValue
        prune(retention: HistoryRetention(rawValue: raw) ?? .sevenDays)
    }

    func add(original: String, translated: String, source: String) {
        let retention = SettingsStore.shared.historyRetention
        if retention == .none {
            if !items.isEmpty { clear() }
            return
        }
        prune(retention: retention)
        if items.first?.original == original { return }
        items.insert(HistoryItem(original: original, translated: translated, source: source), at: 0)
        if items.count > 100 { items.removeLast(items.count - 100) }
        save()
    }

    func prune(retention: HistoryRetention) {
        if retention == .none {
            if !items.isEmpty { items = []; save() }
            return
        }
        let cutoff = Date().addingTimeInterval(-Double(retention.rawValue) * 86400)
        let filtered = items.filter { $0.date >= cutoff }
        if filtered.count != items.count {
            items = filtered
            save()
        }
    }

    func clear() { items = []; save() }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: - 辅助功能权限状态

@MainActor
final class PermissionStore: ObservableObject {
    static let shared = PermissionStore()
    @Published private(set) var trusted = AXIsProcessTrusted()
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = AXIsProcessTrusted()
                if now != self.trusted { self.trusted = now }
            }
        }
    }

    func requestPrompt() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
