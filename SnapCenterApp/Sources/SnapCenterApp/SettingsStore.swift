import AppKit
import Combine
import Foundation

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let storageKey = "SnapCenterApp.Configuration.v1"
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.flowingice.SnapCenterApp"

    @Published var config: AppConfiguration {
        didSet {
            saveConfiguration()
            syncHotKey()
        }
    }

    @Published var hasAccessibilityPermission: Bool = false
    @Published var lastStatusMessage: String = "准备就绪：点击菜单栏图标或按快捷键即可居中当前窗口"
    @Published var lastStatusIsError: Bool = false
    @Published private(set) var lastExternalApp: NSRunningApplication?

    private var permissionTimer: Timer?
    private var workspaceObserver: NSObjectProtocol?

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AppConfiguration.self, from: data) {
            self.config = decoded
        } else {
            self.config = AppConfiguration()
        }

        refreshPermissionStatus()
        seedLastExternalApp()
        observeWorkspaceActivation()
        startPermissionPolling()
        syncHotKey()
    }

    deinit {
        permissionTimer?.invalidate()
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    // MARK: - Core Actions

    /// 居中当前活跃窗口（如果本应用在前台，则自动操作最近一个外部活跃软件）
    @discardableResult
    func centerCurrentWindow(overrideSpec: WindowSizeSpec? = nil) -> CenterResult {
        guard let targetApp = resolveTargetExternalApp() else {
            let res = CenterResult(
                success: false,
                message: "未检测到可操作的其他软件窗口，请先切到任意应用再试。",
                appName: nil,
                appliedSize: nil
            )
            updateStatus(from: res)
            return res
        }

        let spec: WindowSizeSpec
        if let overrideSpec {
            spec = overrideSpec
        } else if let bundleID = targetApp.bundleIdentifier,
                  let matchedRule = config.appRules.first(where: { $0.isEnabled && $0.bundleIdentifier == bundleID }) {
            spec = matchedRule.spec
        } else {
            spec = config.defaultSpec
        }

        let result = WindowCenterService.shared.centerWindow(for: targetApp, using: spec)
        refreshPermissionStatus()
        updateStatus(from: result)
        return result
    }

    /// 抓取当前外部活跃窗口的尺寸并更新到默认尺寸
    func captureCurrentWindowToDefault(mode: SizeMode) {
        guard let targetApp = resolveTargetExternalApp(),
              let captured = WindowCenterService.shared.captureWindowSize(for: targetApp) else {
            lastStatusMessage = "读取当前窗口尺寸失败，请确认已开启辅助功能权限且目标软件有打开窗口。"
            lastStatusIsError = true
            return
        }

        switch mode {
        case .pixels:
            config.defaultSpec = WindowSizeSpec(
                mode: .pixels,
                width: Double(captured.pixels.width),
                height: Double(captured.pixels.height)
            )
        case .percentage:
            config.defaultSpec = WindowSizeSpec(
                mode: .percentage,
                width: Double(captured.percentage.width),
                height: Double(captured.percentage.height)
            )
        }
        let name = targetApp.localizedName ?? "当前窗口"
        lastStatusMessage = "已读取「\(name)」的尺寸：\(config.defaultSpec.displayText)"
        lastStatusIsError = false
    }

    /// 一键记住当前外部活跃软件的当前窗口尺寸为它的专属规则
    func rememberCurrentAppRule() {
        guard let targetApp = resolveTargetExternalApp(),
              let bundleID = targetApp.bundleIdentifier else {
            lastStatusMessage = "未检测到其他软件，请先切到你想设置的软件再试。"
            lastStatusIsError = true
            return
        }

        let appName = targetApp.localizedName ?? bundleID
        let spec: WindowSizeSpec
        if let captured = WindowCenterService.shared.captureWindowSize(for: targetApp) {
            spec = WindowSizeSpec(
                mode: .pixels,
                width: Double(captured.pixels.width),
                height: Double(captured.pixels.height)
            )
        } else {
            spec = config.defaultSpec
        }

        upsertAppRule(bundleID: bundleID, appName: appName, spec: spec)
        lastStatusMessage = "已为「\(appName)」保存专属尺寸：\(spec.displayText)"
        lastStatusIsError = false
    }

    /// 添加或更新某个软件的专属规则
    func upsertAppRule(bundleID: String, appName: String, spec: WindowSizeSpec) {
        if let idx = config.appRules.firstIndex(where: { $0.bundleIdentifier == bundleID }) {
            config.appRules[idx].appName = appName
            config.appRules[idx].spec = spec
            config.appRules[idx].isEnabled = true
        } else {
            config.appRules.insert(
                AppSizeRule(bundleIdentifier: bundleID, appName: appName, spec: spec, isEnabled: true),
                at: 0
            )
        }
    }

    /// 从运行中的软件添加规则：优先直接抓取该软件当前的实际窗口尺寸
    func addRunningAppRule(app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return }
        let appName = app.localizedName ?? bundleID
        let spec: WindowSizeSpec
        if let captured = WindowCenterService.shared.captureWindowSize(for: app) {
            spec = WindowSizeSpec(
                mode: .pixels,
                width: Double(captured.pixels.width),
                height: Double(captured.pixels.height)
            )
        } else {
            spec = config.defaultSpec
        }
        upsertAppRule(bundleID: bundleID, appName: appName, spec: spec)
        lastStatusMessage = "已添加「\(appName)」专属尺寸：\(spec.displayText)"
        lastStatusIsError = false
    }

    /// 读取指定规则对应软件当前的实际窗口尺寸并保存更新
    func updateAppRuleFromCurrentWindow(ruleID: UUID) {
        guard let idx = config.appRules.firstIndex(where: { $0.id == ruleID }) else { return }
        let rule = config.appRules[idx]

        guard let runningApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == rule.bundleIdentifier && !$0.isTerminated
        }) else {
            lastStatusMessage = "「\(rule.appName)」当前未运行，无法读取窗口尺寸。"
            lastStatusIsError = true
            return
        }

        guard let captured = WindowCenterService.shared.captureWindowSize(for: runningApp) else {
            lastStatusMessage = "未能读取「\(rule.appName)」的窗口尺寸（可能未打开窗口或已最小化）。"
            lastStatusIsError = true
            return
        }

        let updatedSpec: WindowSizeSpec
        switch rule.spec.mode {
        case .pixels:
            updatedSpec = WindowSizeSpec(
                mode: .pixels,
                width: Double(captured.pixels.width),
                height: Double(captured.pixels.height)
            )
        case .percentage:
            updatedSpec = WindowSizeSpec(
                mode: .percentage,
                width: Double(captured.percentage.width),
                height: Double(captured.percentage.height)
            )
        }

        config.appRules[idx].spec = updatedSpec
        lastStatusMessage = "已更新并保存「\(rule.appName)」当前窗口尺寸：\(updatedSpec.displayText)"
        lastStatusIsError = false
    }

    func removeAppRule(id: UUID) {
        config.appRules.removeAll { $0.id == id }
    }

    func applyPreset(_ preset: SizePreset, immediatelyCenter: Bool = false) {
        config.defaultSpec = preset.spec
        if immediatelyCenter {
            centerCurrentWindow(overrideSpec: preset.spec)
        } else {
            lastStatusMessage = "已切换默认尺寸为「\(preset.name)」（\(preset.spec.displayText)）"
            lastStatusIsError = false
        }
    }

    func addCustomPreset(name: String, spec: WindowSizeSpec) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "自定义 \(spec.displayText)" : trimmed
        config.presets.append(SizePreset(name: finalName, spec: spec))
        lastStatusMessage = "已保存预设「\(finalName)」"
        lastStatusIsError = false
    }

    func removePreset(id: UUID) {
        config.presets.removeAll { $0.id == id }
    }

    func refreshPermissionStatus() {
        let granted = WindowCenterService.shared.hasAccessibilityPermission(promptIfNeeded: false)
        if granted != hasAccessibilityPermission {
            hasAccessibilityPermission = granted
        }
    }

    /// 列出当前正在运行的常规桌面应用（用于添加到软件专属规则）
    func runningDesktopApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && app.bundleIdentifier != nil
                    && app.bundleIdentifier != ownBundleID
                    && !(app.localizedName ?? "").isEmpty
            }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    // MARK: - Private

    private func resolveTargetExternalApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != ownBundleID,
           front.activationPolicy == .regular {
            lastExternalApp = front
            return front
        }
        if let last = lastExternalApp, !last.isTerminated {
            return last
        }
        return runningDesktopApps().first
    }

    private func seedLastExternalApp() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != ownBundleID,
           front.activationPolicy == .regular {
            lastExternalApp = front
        }
    }

    private func observeWorkspaceActivation() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != self.ownBundleID,
                  app.activationPolicy == .regular else {
                return
            }
            self.lastExternalApp = app
        }
    }

    private func startPermissionPolling() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshPermissionStatus()
        }
    }

    private func syncHotKey() {
        if config.hotKeyEnabled {
            HotKeyManager.shared.register(shortcut: config.hotKey) { [weak self] in
                self?.centerCurrentWindow()
            }
        } else {
            HotKeyManager.shared.unregister()
        }
    }

    private func saveConfiguration() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func updateStatus(from result: CenterResult) {
        lastStatusMessage = result.message
        lastStatusIsError = !result.success
    }
}
