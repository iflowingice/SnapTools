import Cocoa
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let settings = SettingsStore.shared
    private let overlay = OverlayController()
    private let mouse = MouseTracker()
    private let hotKey = HotKey()
    private let shots = ScreenshotMonitor()
    private var mainWindow: MainWindowController!
    private var bag = Set<AnyCancellable>()
    private var task: Task<Void, Never>?
    private var lastSourceApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        TranslationBridge.shared.install()
        mainWindow = MainWindowController()
        setupStatusItem()

        overlay.onDownload = { code in DownloadWindowController.shared.show(code: code) }
        overlay.onReplace = { [weak self] translated in
            SelectionReader.replaceSelection(with: translated, in: self?.lastSourceApp)
        }

        mouse.onDown = { [weak self] p in
            guard let self, self.overlay.isVisible, !self.overlay.frame.contains(p) else { return }
            self.overlay.hide()
        }
        mouse.onEscape = { [weak self] in self?.overlay.hide() }
        mouse.onCommandSelect = { [weak self] drag in self?.handleCommandSelect(drag) }
        mouse.start()

        HotKey.handler = { [weak self] in self?.handleHotKey() }
        shots.onImage = { [weak self] cg in self?.handleScreenshot(cg) }
        shots.start()

        settings.$hotkey.sink { [weak self] on in on ? self?.hotKey.register() : self?.hotKey.unregister() }
            .store(in: &bag)
        settings.$pinned.sink { [weak self] on in self?.mainWindow.applyPin(on) }.store(in: &bag)
        settings.$locked.sink { [weak self] on in self?.mainWindow.applyLock(on) }.store(in: &bag)
        PermissionStore.shared.$trusted.sink { [weak self] ok in
            if ok { self?.mouse.installEventTapIfNeeded() }
        }.store(in: &bag)

        if !AXIsProcessTrusted() { PermissionStore.shared.requestPrompt() }
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            mainWindow.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show(); return true
    }

    // MARK: 菜单栏图标

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            let img = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "SnapTranslate")
            img?.isTemplate = true
            b.image = img
            b.target = self
            b.action = #selector(statusClicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            mainWindow.toggle()
        }
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: mainWindow.isVisible ? "隐藏主窗口" : "显示主窗口",
                  action: #selector(toggleWindow), keyEquivalent: "").target = self
        m.addItem(.separator())
        addToggle(m, "按住 ⌘ 划词翻译", settings.cmdSelect, #selector(toggleCmd))
        addToggle(m, "⌥D 快捷键翻译", settings.hotkey, #selector(toggleHotkey))
        addToggle(m, "按住 ⌘ 截图自动翻译", settings.screenshot, #selector(toggleShot))
        m.addItem(.separator())
        m.addItem(withTitle: "下载离线语言包…", action: #selector(openDownload), keyEquivalent: "").target = self
        m.addItem(withTitle: "辅助功能权限设置…", action: #selector(openPerm), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "退出 SnapTranslate", action: #selector(quit), keyEquivalent: "q").target = self
        return m
    }

    private func addToggle(_ m: NSMenu, _ title: String, _ on: Bool, _ sel: Selector) {
        let it = m.addItem(withTitle: title, action: sel, keyEquivalent: "")
        it.target = self
        it.state = on ? .on : .off
    }

    @objc private func toggleWindow() { mainWindow.toggle() }
    @objc private func toggleCmd() { settings.cmdSelect.toggle() }
    @objc private func toggleHotkey() { settings.hotkey.toggle() }
    @objc private func toggleShot() { settings.screenshot.toggle() }
    @objc private func openDownload() { DownloadWindowController.shared.show(code: "en") }
    @objc private func openPerm() { PermissionStore.shared.requestPrompt(); PermissionStore.shared.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: 三种触发方式

    /// 按住 ⌘ 拖选文字后松开
    private func handleCommandSelect(_ drag: NSRect) {
        guard settings.cmdSelect else { return }
        let up = mouse.upPoint
        let pbBefore = NSPasteboard.general.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            MainActor.assumeIsolated {
                // 如果刚刚松手后剪贴板立刻进了截图（按住 ⌘ 用 SnapClip 截屏），交由截图翻译处理，不误读背景选字
                let pb = NSPasteboard.general
                if pb.changeCount != pbBefore,
                   let types = pb.types, types.contains(.png) || types.contains(.tiff) {
                    return
                }
                SelectionReader.read { [weak self] r in
                    guard let self, let r else { return }
                    var anchor = NSRect(x: drag.minX, y: drag.minY - 10,
                                        width: max(drag.width, 1), height: drag.height + 20)
                    if let ax = r.axRect, ax.insetBy(dx: -300, dy: -300).contains(up) { anchor = ax }
                    self.translate(r.text, anchor: anchor, fromScreenshot: false)
                }
            }
        }
    }

    /// ⌥D 快捷键
    private func handleHotKey() {
        guard settings.hotkey else { return }
        let p = NSEvent.mouseLocation
        SelectionReader.read { [weak self] r in
            guard let self else { return }
            guard let r else {
                if !AXIsProcessTrusted() {
                    self.overlay.showMessage("需要先开启「辅助功能」权限才能读取选中的文字。", isError: true,
                                             original: "", label: "SnapTranslate", anchor: Geo.pointAnchor(p))
                }
                return
            }
            self.translate(r.text, anchor: r.axRect ?? Geo.pointAnchor(p), fromScreenshot: false)
        }
    }

    /// SnapClip 截图进了剪贴板（需要截屏期间按住 ⌘ 键才触发翻译）
    private func handleScreenshot(_ cg: CGImage) {
        guard settings.screenshot else { return }
        // 只处理截屏期间按住了 ⌘ 键的图，普通截图和复制图片不打扰
        guard mouse.hadCommandForRecentScreenshot else { return }

        let nowMouse = NSEvent.mouseLocation
        let recentDrag = Date().timeIntervalSince(mouse.upTime) < 4
        let refPoint = recentDrag ? mouse.upPoint : nowMouse
        let scale = Geo.screen(containing: refPoint)?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        let drag = mouse.dragRect

        // 判断记录到的框选区域是否确实匹配本次截图，且不是停留在菜单栏上的旧点击坐标
        let dragMatchesSize = recentDrag && drag.width >= 10 && drag.height >= 10
            && abs(drag.width - size.width) < max(48, size.width * 0.25)
            && abs(drag.height - size.height) < max(48, size.height * 0.25)
        let dragNearMouse = recentDrag && drag.insetBy(dx: -160, dy: -160).contains(nowMouse)

        let anchor: NSRect
        if dragMatchesSize {
            anchor = drag                                   // 框选截图：精准贴在原截图区域正下方（或正上方）
        } else if let win = windowRect(at: nowMouse, size: size) {
            anchor = win                                    // 空格选窗口截图：贴在原窗口正下方
        } else if dragNearMouse && drag.width >= 10 && drag.height >= 10 {
            anchor = drag                                   // 兜底：附近有拖拽框就用拖拽框
        } else {
            // 极端兜底：如果没抓到拖拽起点，以当前鼠标（通常停在框选右下角）反推原截图区域，绝不跑回菜单栏
            anchor = NSRect(x: nowMouse.x - size.width, y: nowMouse.y, width: size.width, height: size.height)
        }
        Task { [weak self] in
            let text = await OCR.recognize(cg)
            guard let self, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.translate(text, anchor: anchor, fromScreenshot: true)
        }
    }

    /// 找到鼠标下方、尺寸和截图差不多的窗口
    private func windowRect(at p: NSPoint, size: NSSize) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let bd = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd) else { continue }
            let c = Geo.cocoa(fromAX: r)
            guard c.contains(p) else { continue }
            if abs(c.width - size.width) < 120, abs(c.height - size.height) < 120 { return c }
            return nil
        }
        return nil
    }

    // MARK: 翻译并显示浮层

    private func translate(_ raw: String, anchor: NSRect, fromScreenshot: Bool) {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))
        guard !text.isEmpty else { return }
        if !fromScreenshot {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                lastSourceApp = front
            }
        }
        let code = Lang.detect(text)
        let targetCode = Lang.targetCode(for: code)
        overlay.showLoading(original: text, label: "\(Lang.name(code)) → \(Lang.name(targetCode))",
                            anchor: anchor, canReplace: !fromScreenshot)
        task?.cancel()
        task = Task { [weak self] in
            do {
                let r = try await TranslationBridge.shared.translate(text, sourceCode: code, targetCode: targetCode)
                guard !Task.isCancelled, let self else { return }
                self.overlay.showResult(r)
                HistoryStore.shared.add(original: text, translated: r, source: code)
            } catch is CancellationError {
            } catch let e as TranslateError {
                self?.overlay.showMessage(e.message, isError: true, downloadCode: e.downloadCode)
            } catch {
                if Task.isCancelled { return }
                self?.overlay.showMessage("翻译失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}
