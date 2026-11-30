import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var isCapturing = false

    private let customIconDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/snapclip", isDirectory: true)
    private var customIconURL: URL {
        customIconDir.appendingPathComponent("custom_icon.png")
    }
    private let useCameraDefaultsKey = "useCameraDefaultIcon"

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.toolTip = "左键：一键截屏到剪贴板\n右键：更多选项 / 更换图标"
            button.target = self
            button.action = #selector(handleButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        applyCurrentIcon()

        menu = NSMenu()
        let snapItem = NSMenuItem(title: "区域 / 窗口截图（进剪贴板）", action: #selector(captureNow), keyEquivalent: "")
        snapItem.target = self
        menu.addItem(snapItem)

        let delayItem = NSMenuItem(title: "延时 3 秒截图（进剪贴板）", action: #selector(captureDelayed), keyEquivalent: "")
        delayItem.target = self
        menu.addItem(delayItem)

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
        panel.allowedFileTypes = ["png", "jpg", "jpeg", "svg"]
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
            captureNow()
            return
        }
        if event.type == .rightMouseUp {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            captureNow()
        }
    }

    @objc private func captureNow() {
        runScreenCapture(args: ["-ic"])
    }

    @objc private func captureDelayed() {
        runScreenCapture(args: ["-ic", "-T", "3"])
    }

    private func runScreenCapture(args: [String]) {
        guard !isCapturing else { return }
        isCapturing = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = args
            try? process.run()
            process.waitUntilExit()

            DispatchQueue.main.async {
                self?.isCapturing = false
            }
        }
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
