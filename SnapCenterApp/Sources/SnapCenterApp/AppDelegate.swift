import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panelController: PanelWindowController!
    private let store = SettingsStore.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 纯顶部菜单栏轻应用形态：无 Dock 图标、不占 ⌘Tab
        NSApp.setActivationPolicy(.accessory)

        panelController = PanelWindowController(store: store)
        setupStatusItem()

        // 首次启动若尚未开启辅助功能权限，弹出控制面板引导授权
        if !store.hasAccessibilityPermission {
            panelController.showWindowFront()
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        setStatusIcon(symbolName: "rectangle.center.inset.filled")
        button.toolTip = "SnapCenter：左键一键居中当前窗口，右键打开菜单"
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func setStatusIcon(symbolName: String) {
        guard let button = statusItem.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SnapCenter")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        let isRightClick = event.type == .rightMouseUp || event.modifierFlags.contains(.control) || event.modifierFlags.contains(.option)

        if isRightClick {
            showContextMenu()
            return
        }

        switch store.config.leftClickAction {
        case .centerActiveWindow:
            let result = store.centerCurrentWindow()
            flashIconFeedback(success: result.success)
            if !result.success && !store.hasAccessibilityPermission {
                panelController.showWindowFront()
            }
        case .toggleControlPanel:
            panelController.toggleWindow()
        }
    }

    private func flashIconFeedback(success: Bool) {
        setStatusIcon(symbolName: success ? "checkmark.circle.fill" : "exclamationmark.circle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            self?.setStatusIcon(symbolName: "rectangle.center.inset.filled")
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        // 1. 立刻居中当前窗口
        let shortcutHint = store.config.hotKeyEnabled ? "  (\(store.config.hotKey.displayString))" : ""
        let centerItem = NSMenuItem(
            title: "立刻居中当前窗口\(shortcutHint)",
            action: #selector(menuCenterNow),
            keyEquivalent: ""
        )
        centerItem.target = self
        menu.addItem(centerItem)

        // 2. 常用尺寸预设子菜单
        let presetsMenu = NSMenu()
        for preset in store.config.presets {
            let item = NSMenuItem(
                title: "\(preset.name)  (\(preset.spec.displayText))",
                action: #selector(menuSelectPreset(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.id
            if preset.spec == store.config.defaultSpec {
                item.state = .on
            }
            presetsMenu.addItem(item)
        }
        let presetsRoot = NSMenuItem(title: "切换常用尺寸预设", action: nil, keyEquivalent: "")
        presetsRoot.submenu = presetsMenu
        menu.addItem(presetsRoot)

        // 3. 记住当前软件尺寸
        let rememberItem = NSMenuItem(
            title: "记住当前软件的窗口尺寸",
            action: #selector(menuRememberCurrentApp),
            keyEquivalent: ""
        )
        rememberItem.target = self
        menu.addItem(rememberItem)

        menu.addItem(.separator())

        // 4. 打开 / 隐藏控制面板
        let toggleTitle = (panelController.window?.isVisible == true) ? "隐藏控制面板" : "打开控制面板与设置…"
        let panelItem = NSMenuItem(title: toggleTitle, action: #selector(menuTogglePanel), keyEquivalent: ",")
        panelItem.target = self
        menu.addItem(panelItem)

        menu.addItem(.separator())

        // 5. 彻底退出
        let quitItem = NSMenuItem(title: "退出 SnapCenter", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuCenterNow() {
        let result = store.centerCurrentWindow()
        flashIconFeedback(success: result.success)
    }

    @objc private func menuSelectPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let preset = store.config.presets.first(where: { $0.id == id }) else {
            return
        }
        store.applyPreset(preset, immediatelyCenter: true)
    }

    @objc private func menuRememberCurrentApp() {
        store.rememberCurrentAppRule()
        flashIconFeedback(success: !store.lastStatusIsError)
    }

    @objc private func menuTogglePanel() {
        panelController.toggleWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
