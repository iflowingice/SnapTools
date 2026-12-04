import Cocoa
import UniformTypeIdentifiers

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private let captureController = CaptureOverlayController()
    private let scrollCaptureController = ScrollCaptureController()
    private let floatingDropController = FloatingDropController()
    private let hotkeyManager = GlobalHotkeyManager()
    private let optionDragCapture = OptionDragCaptureController()
    private var alwaysFloatingItem: NSMenuItem!
    private var hotkeyToggleItem: NSMenuItem!
    private let alwaysFloatingDefaultsKey = "alwaysSendToFloatingBoard"

    private var alwaysSendToFloating: Bool {
        get { UserDefaults.standard.bool(forKey: alwaysFloatingDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: alwaysFloatingDefaultsKey) }
    }

    private let customIconDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/snapclip", isDirectory: true)
    private var customIconURL: URL {
        customIconDir.appendingPathComponent("custom_icon.png")
    }
    private let useCameraDefaultsKey = "useCameraDefaultIcon"

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.toolTip = "左键或按 ⌥ Option + S：开始截屏\n框选时按 ⇧ Shift 涂鸦 / ⌥ Option 进临时剪切板 / ⌘ Command 翻译"
            button.target = self
            button.action = #selector(handleButtonClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        }

        hotkeyManager.onTrigger = { [weak self] in
            guard let self = self else { return }
            let boardIsOpen = self.floatingDropController.isShowing
            self.captureController.startCapture(delaySeconds: 0, forceAnnotate: false, forceFloatingBoard: boardIsOpen)
        }
        hotkeyManager.start()

        captureController.onImageCaptured = { [weak self] image, pngData, screen, sendToFloating in
            guard let self = self else { return }
            if sendToFloating || self.alwaysSendToFloating {
                self.floatingDropController.show(image: image, pngData: pngData, onScreen: screen)
            }
        }

        optionDragCapture.isBlockedByOtherCapture = { [weak self] in
            guard let self = self else { return false }
            return self.captureController.isCapturing || self.scrollCaptureController.isActive
        }

        scrollCaptureController.onImageCaptured = { [weak self] image, pngData, screen in
            guard let self = self else { return }
            // 滚动长截图完成后自动保存到悬浮临时剪切板，方便预览、拖放或存为本地文件
            self.floatingDropController.show(image: image, pngData: pngData, onScreen: screen)
        }
        optionDragCapture.onImageCaptured = { [weak self] image, pngData, screen in
            self?.floatingDropController.show(image: image, pngData: pngData, onScreen: screen)
        }
        floatingDropController.onStateChanged = { [weak self] isOpen in
            if isOpen {
                self?.optionDragCapture.startMonitoring()
            } else {
                self?.optionDragCapture.stopMonitoring()
            }
        }

        applyCurrentIcon()

        menu = NSMenu()
        let quickItem = NSMenuItem(title: "开始截屏（⇧ Shift 涂鸦 / ⌥ Option 进临时剪切板）", action: #selector(captureNormal), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)

        let floatingCaptureItem = NSMenuItem(title: "截屏并放入临时剪切板（⌥ Option + 左键）", action: #selector(captureToFloatingBoard), keyEquivalent: "")
        floatingCaptureItem.target = self
        menu.addItem(floatingCaptureItem)

        let annotateItem = NSMenuItem(title: "直接进入涂鸦截屏（⇧ Shift + 左键）", action: #selector(captureWithAnnotation), keyEquivalent: "")
        annotateItem.target = self
        menu.addItem(annotateItem)

        let windowItem = NSMenuItem(title: "单窗口精准截图（选区中按空格可切换）", action: #selector(captureSingleWindow), keyEquivalent: "")
        windowItem.target = self
        menu.addItem(windowItem)

        menu.addItem(NSMenuItem.separator())

        let scrollRegionItem = NSMenuItem(title: "滚动长截图（框选区域）", action: #selector(captureScrollRegion), keyEquivalent: "")
        scrollRegionItem.target = self
        menu.addItem(scrollRegionItem)

        let scrollWindowItem = NSMenuItem(title: "滚动长截图（单窗口）", action: #selector(captureScrollWindow), keyEquivalent: "")
        scrollWindowItem.target = self
        menu.addItem(scrollWindowItem)

        menu.addItem(NSMenuItem.separator())

        let delayQuickItem = NSMenuItem(title: "延时 3 秒截屏", action: #selector(captureDelayedNormal), keyEquivalent: "")
        delayQuickItem.target = self
        menu.addItem(delayQuickItem)

        let delayAnnotateItem = NSMenuItem(title: "延时 3 秒涂鸦截屏", action: #selector(captureDelayedWithAnnotation), keyEquivalent: "")
        delayAnnotateItem.target = self
        menu.addItem(delayAnnotateItem)

        menu.addItem(NSMenuItem.separator())

        hotkeyToggleItem = NSMenuItem(title: "全局快速截屏快捷键（⌥ Option + S）", action: #selector(toggleOptionSHotkey), keyEquivalent: "")
        hotkeyToggleItem.target = self
        hotkeyToggleItem.state = hotkeyManager.isEnabled ? .on : .off
        menu.addItem(hotkeyToggleItem)

        alwaysFloatingItem = NSMenuItem(title: "每次截屏自动放入临时剪切板", action: #selector(toggleAlwaysFloating), keyEquivalent: "")
        alwaysFloatingItem.target = self
        alwaysFloatingItem.state = alwaysSendToFloating ? .on : .off
        menu.addItem(alwaysFloatingItem)

        let clearFloatingItem = NSMenuItem(title: "清空并关闭临时剪切板", action: #selector(clearFloatingBoard), keyEquivalent: "")
        clearFloatingItem.target = self
        menu.addItem(clearFloatingItem)

        menu.addItem(NSMenuItem.separator())

        let pickIconItem = NSMenuItem(title: "更换自定义图标…", action: #selector(chooseCustomIcon), keyEquivalent: "")
        pickIconItem.target = self
        menu.addItem(pickIconItem)

        let resetIconItem = NSMenuItem(title: "恢复相机图标", action: #selector(useCameraIcon), keyEquivalent: "")
        resetIconItem.target = self
        menu.addItem(resetIconItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 SnapClip", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func applyCurrentIcon() {
        guard let button = statusItem.button else { return }

        if !UserDefaults.standard.bool(forKey: useCameraDefaultsKey),
           FileManager.default.fileExists(atPath: customIconURL.path),
           let customImg = NSImage(contentsOf: customIconURL) {
            customImg.size = NSSize(width: 18, height: 18)
            customImg.isTemplate = true
            button.image = customImg
            return
        }

        if !UserDefaults.standard.bool(forKey: useCameraDefaultsKey),
           let bundledImg = Bundle.main.image(forResource: "trayTemplate") {
            bundledImg.size = NSSize(width: 22, height: 22)
            bundledImg.isTemplate = true
            button.image = bundledImg
            return
        }

        if let symbolImg = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "一键截屏到剪贴板") {
            symbolImg.isTemplate = true
            button.image = symbolImg
        } else {
            button.title = "📷"
        }
    }

    @objc private func chooseCustomIcon() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择菜单栏图标（推荐透明底 PNG）"
        panel.allowedContentTypes = [.png, .jpeg, .svg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            try? FileManager.default.createDirectory(at: customIconDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: customIconURL.path) {
                try? FileManager.default.removeItem(at: customIconURL)
            }
            try? FileManager.default.copyItem(at: url, to: customIconURL)
            UserDefaults.standard.set(false, forKey: useCameraDefaultsKey)
            applyCurrentIcon()
        }
    }

    @objc private func useCameraIcon() {
        try? FileManager.default.removeItem(at: customIconURL)
        UserDefaults.standard.set(true, forKey: useCameraDefaultsKey)
        applyCurrentIcon()
    }

    @objc private func handleButtonClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            captureNormal()
            return
        }
        if event.type == .rightMouseUp {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            let isShiftAlreadyDown = event.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.shift)
            let isOptionAlreadyDown = event.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.option)
            captureController.startCapture(delaySeconds: 0, forceAnnotate: isShiftAlreadyDown, forceFloatingBoard: isOptionAlreadyDown)
        }
    }

    @objc private func captureNormal() {
        captureController.startCapture(delaySeconds: 0, forceAnnotate: false, forceFloatingBoard: false)
    }

    @objc private func captureToFloatingBoard() {
        captureController.startCapture(delaySeconds: 0, forceAnnotate: false, forceFloatingBoard: true)
    }

    @objc private func captureWithAnnotation() {
        captureController.startCapture(delaySeconds: 0, forceAnnotate: true, forceFloatingBoard: false)
    }

    @objc private func captureSingleWindow() {
        let boardIsOpen = floatingDropController.isShowing
        captureController.startCapture(delaySeconds: 0, forceAnnotate: false, forceFloatingBoard: boardIsOpen, initialWindowPick: true)
    }

    @objc private func captureScrollRegion() {
        scrollCaptureController.start(mode: .region)
    }

    @objc private func captureScrollWindow() {
        scrollCaptureController.start(mode: .window)
    }

    @objc private func captureDelayedNormal() {
        captureController.startCapture(delaySeconds: 3, forceAnnotate: false, forceFloatingBoard: false)
    }

    @objc private func captureDelayedWithAnnotation() {
        captureController.startCapture(delaySeconds: 3, forceAnnotate: true, forceFloatingBoard: false)
    }

    @objc private func toggleOptionSHotkey() {
        hotkeyManager.isEnabled.toggle()
        hotkeyToggleItem.state = hotkeyManager.isEnabled ? .on : .off
    }

    @objc private func toggleAlwaysFloating() {
        alwaysSendToFloating.toggle()
        alwaysFloatingItem.state = alwaysSendToFloating ? .on : .off
    }

    @objc private func clearFloatingBoard() {
        floatingDropController.dismissAndClear()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
