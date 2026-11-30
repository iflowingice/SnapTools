import AppKit
import Carbon
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case presets = "尺寸与预设"
    case appRules = "软件专属尺寸"
    case general = "快捷键与通用"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .presets: return "rectangle.center.inset.filled"
        case .appRules: return "app.badge"
        case .general: return "command.square"
        }
    }
}

struct ControlPanelView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var windowState: PanelWindowState

    @State private var selectedTab: SidebarTab = .presets

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                detailArea
            }
            Divider()
            statusBar
        }
        .frame(minWidth: 640, minHeight: 440)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.center.inset.filled")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SnapCenter")
                        .font(.system(size: 14, weight: .semibold))
                    Text("窗口居中轻应用")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 30)
            .padding(.bottom, 12)

            ForEach(SidebarTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.icon)
                            .frame(width: 18)
                        Text(tab.rawValue)
                            .font(.system(size: 13))
                            .lineLimit(1)
                        Spacer()
                        if tab == .appRules && !store.config.appRules.isEmpty {
                            Text("\(store.config.appRules.count)")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.18), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        selectedTab == tab ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .foregroundStyle(selectedTab == tab ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }

            Spacer()

            // 权限快捷提示徽标
            if !store.hasAccessibilityPermission {
                Button {
                    WindowCenterService.shared.openAccessibilitySettings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("需开启辅助功能权限")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 196)
        .background(.ultraThinMaterial)
    }

    // MARK: - Detail Area

    private var detailArea: some View {
        VStack(spacing: 0) {
            // 顶部原生风格工具栏（含置顶、锁位置、立即居中测试）
            HStack(spacing: 8) {
                Text(selectedTab.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()

                Button {
                    store.centerCurrentWindow()
                } label: {
                    Label("居中上一个窗口", systemImage: "viewfinder")
                        .font(.system(size: 12))
                }
                .controlSize(.small)
                .help("把刚才使用的软件窗口立刻移到屏幕正中间并按设定缩放")

                Toggle(isOn: $windowState.isPinned) {
                    Label("置顶", systemImage: windowState.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("开启后本面板始终保持在最前，拖动或切应用不掉置顶")

                Toggle(isOn: $windowState.isLocked) {
                    Label("锁位置", systemImage: windowState.isLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 12))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("开启后锁定面板位置与大小，防止误拖动")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                Group {
                    switch selectedTab {
                    case .presets:
                        PresetsTabView(store: store)
                    case .appRules:
                        AppRulesTabView(store: store)
                    case .general:
                        GeneralTabView(store: store)
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: - Bottom Status Bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.lastStatusIsError ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text(store.lastStatusMessage)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if store.config.hotKeyEnabled {
                Text("快捷键 \(store.config.hotKey.displayString)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Tab 1: 尺寸与预设

private struct PresetsTabView: View {
    @ObservedObject var store: SettingsStore
    @State private var newPresetName: String = ""

    private var widthBinding: Binding<Double> {
        Binding(
            get: { store.config.defaultSpec.width },
            set: { val in
                let maxVal = store.config.defaultSpec.mode == .pixels ? 6000.0 : 100.0
                let minVal = store.config.defaultSpec.mode == .pixels ? 240.0 : 20.0
                store.config.defaultSpec.width = min(max(val, minVal), maxVal)
            }
        )
    }

    private var heightBinding: Binding<Double> {
        Binding(
            get: { store.config.defaultSpec.height },
            set: { val in
                let maxVal = store.config.defaultSpec.mode == .pixels ? 4000.0 : 100.0
                let minVal = store.config.defaultSpec.mode == .pixels ? 180.0 : 20.0
                store.config.defaultSpec.height = min(max(val, minVal), maxVal)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 默认自定义尺寸卡片
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("默认窗口尺寸")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Picker("", selection: $store.config.defaultSpec.mode) {
                        ForEach(SizeMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .onChange(of: store.config.defaultSpec.mode) { newMode in
                        // 切换单位时自动给合理默认值，避免像素直接当百分比
                        if newMode == .percentage && (store.config.defaultSpec.width > 100 || store.config.defaultSpec.height > 100) {
                            store.config.defaultSpec.width = 80
                            store.config.defaultSpec.height = 85
                        } else if newMode == .pixels && (store.config.defaultSpec.width <= 100 || store.config.defaultSpec.height <= 100) {
                            store.config.defaultSpec.width = 1440
                            store.config.defaultSpec.height = 900
                        }
                    }
                }

                HStack(spacing: 16) {
                    sizeNumberField(
                        title: "宽度",
                        unit: store.config.defaultSpec.mode == .pixels ? "px" : "%",
                        value: widthBinding
                    )
                    Text("×")
                        .foregroundStyle(.secondary)
                    sizeNumberField(
                        title: "高度",
                        unit: store.config.defaultSpec.mode == .pixels ? "px" : "%",
                        value: heightBinding
                    )
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button {
                        store.captureCurrentWindowToDefault(mode: store.config.defaultSpec.mode)
                    } label: {
                        Label("读取上一个窗口尺寸", systemImage: "eyedropper")
                            .font(.system(size: 12))
                    }
                    .controlSize(.small)

                    Spacer()

                    TextField("输入预设名称（可选）", text: $newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                        .controlSize(.small)

                    Button("存为预设") {
                        store.addCustomPreset(name: newPresetName, spec: store.config.defaultSpec)
                        newPresetName = ""
                    }
                    .controlSize(.small)
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 常用预设网格
            VStack(alignment: .leading, spacing: 10) {
                Text("常用尺寸预设（点击设为默认）")
                    .font(.system(size: 13, weight: .semibold))

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(store.config.presets) { preset in
                        let isSelected = (store.config.defaultSpec == preset.spec)
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.name)
                                    .font(.system(size: 13, weight: .medium))
                                Text(preset.spec.displayText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                store.applyPreset(preset, immediatelyCenter: true)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("立刻用此尺寸居中上一个窗口")

                            Button {
                                store.removePreset(id: preset.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("删除此预设")
                        }
                        .padding(10)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.applyPreset(preset, immediatelyCenter: false)
                        }
                    }
                }
            }
        }
    }

    private func sizeNumberField(title: String, unit: String, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("", value: value, format: .number.grouping(.never).precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
                .multilineTextAlignment(.trailing)
            Text(unit)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Tab 2: 软件专属尺寸

private struct AppRulesTabView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Button {
                    store.rememberCurrentAppRule()
                } label: {
                    Label("记住上一个软件的当前尺寸", systemImage: "plus.circle.fill")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Menu {
                    let apps = store.runningDesktopApps()
                    if apps.isEmpty {
                        Text("暂无其他运行中的软件")
                    } else {
                        ForEach(apps, id: \.processIdentifier) { app in
                            Button(app.localizedName ?? "未知软件") {
                                store.addRunningAppRule(app: app)
                            }
                        }
                    }
                } label: {
                    Label("从运行中的软件添加", systemImage: "macwindow.badge.plus")
                        .font(.system(size: 12))
                }
                .controlSize(.small)

                Spacer()
            }

            Text("当以下软件位于前台时，点击菜单栏图标或按快捷键会自动优先套用它的专属尺寸；未单独配置的软件走默认尺寸。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            if store.config.appRules.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("还没有软件专属规则")
                        .font(.system(size: 13, weight: .medium))
                    Text("你可以把 Figma、Chrome 等软件拖成喜欢的尺寸后，点击上方蓝色按钮一键记住。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 8) {
                    ForEach($store.config.appRules) { $rule in
                        AppRuleRow(
                            rule: $rule,
                            onCaptureCurrent: {
                                store.updateAppRuleFromCurrentWindow(ruleID: rule.id)
                            },
                            onDelete: {
                                store.removeAppRule(id: rule.id)
                            }
                        )
                    }
                }
            }
        }
    }
}

private struct AppRuleRow: View {
    @Binding var rule: AppSizeRule
    var onCaptureCurrent: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            appIcon(for: rule.bundleIdentifier)
                .resizable()
                .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.appName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(rule.bundleIdentifier)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 100, alignment: .leading)

            Spacer()

            Picker("", selection: $rule.spec.mode) {
                Text("px").tag(SizeMode.pixels)
                Text("%").tag(SizeMode.percentage)
            }
            .pickerStyle(.segmented)
            .frame(width: 72)
            .onChange(of: rule.spec.mode) { newMode in
                if newMode == .percentage && (rule.spec.width > 100 || rule.spec.height > 100) {
                    rule.spec.width = 80
                    rule.spec.height = 85
                } else if newMode == .pixels && (rule.spec.width <= 100 || rule.spec.height <= 100) {
                    rule.spec.width = 1440
                    rule.spec.height = 900
                }
            }

            TextField("", value: $rule.spec.width, format: .number.grouping(.never).precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 54)
                .multilineTextAlignment(.trailing)

            Text("×")
                .foregroundStyle(.secondary)

            TextField("", value: $rule.spec.height, format: .number.grouping(.never).precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 54)
                .multilineTextAlignment(.trailing)

            Button(action: onCaptureCurrent) {
                Label("更新", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("读取该软件当前的实际窗口尺寸并立刻保存更新")

            Toggle("", isOn: $rule.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("删除此规则")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func appIcon(for bundleID: String) -> Image {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
        }
        return Image(systemName: "app.fill")
    }
}

// MARK: - Tab 3: 快捷键与通用

private struct GeneralTabView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 辅助功能权限卡片
            HStack(spacing: 12) {
                Image(systemName: store.hasAccessibilityPermission ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(store.hasAccessibilityPermission ? .green : .orange)

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.hasAccessibilityPermission ? "辅助功能权限已开启" : "尚未开启辅助功能权限")
                        .font(.system(size: 13, weight: .semibold))
                    Text(store.hasAccessibilityPermission
                         ? "SnapCenter 已可以顺畅调整任意软件窗口的位置与大小。"
                         : "macOS 需要你在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 SnapCenter，开启后会自动生效。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !store.hasAccessibilityPermission {
                    Button("前往开启") {
                        WindowCenterService.shared.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 全局快捷键卡片
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局一键居中快捷键")
                            .font(.system(size: 13, weight: .semibold))
                        Text("在任意软件里按下此组合键，无需点菜单栏即可居中并缩放")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $store.config.hotKeyEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HStack(spacing: 10) {
                    HotKeyRecorderButton(shortcut: $store.config.hotKey)
                        .disabled(!store.config.hotKeyEnabled)

                    Button("恢复默认 (⌃⌥C)") {
                        store.config.hotKey = .defaultShortcut
                    }
                    .controlSize(.small)
                    .disabled(!store.config.hotKeyEnabled)
                }
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            // 菜单栏点击行为卡片
            VStack(alignment: .leading, spacing: 10) {
                Text("菜单栏图标左键点击行为")
                    .font(.system(size: 13, weight: .semibold))

                Picker("", selection: $store.config.leftClickAction) {
                    ForEach(MenuBarLeftClickAction.allCases) { action in
                        Text(action.label).tag(action)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                Text("提示：无论左键设为哪种行为，右键单击菜单栏图标都随时可以切换尺寸预设、打开本面板或退出应用。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }
}

// MARK: - 快捷键录制控件

private struct HotKeyRecorderButton: View {
    @Binding var shortcut: HotKeyShortcut
    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isRecording ? "record.circle.fill" : "keyboard")
                    .foregroundStyle(isRecording ? .red : .secondary)
                Text(isRecording ? "请直接按下组合键（需含 ⌃/⌥/⇧/⌘）…" : shortcut.displayString)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isRecording ? Color.red.opacity(0.12) : Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isRecording ? Color.red : Color.primary.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }

            // 要求至少包含一个修饰键，防止把普通打字键劫持掉
            if carbonMods != 0 {
                shortcut = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods)
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
