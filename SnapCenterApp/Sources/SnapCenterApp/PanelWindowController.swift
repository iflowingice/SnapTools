import AppKit
import SwiftUI

/// 控制面板窗口状态（供顶部工具栏按钮绑定）
final class PanelWindowState: ObservableObject {
    @Published var isPinned: Bool {
        didSet {
            UserDefaults.standard.set(isPinned, forKey: "SnapCenterApp.PanelPinned")
            onPinChanged?(isPinned)
        }
    }

    @Published var isLocked: Bool {
        didSet {
            UserDefaults.standard.set(isLocked, forKey: "SnapCenterApp.PanelLocked")
            onLockChanged?(isLocked)
        }
    }

    var onPinChanged: ((Bool) -> Void)?
    var onLockChanged: ((Bool) -> Void)?

    init() {
        self.isPinned = UserDefaults.standard.bool(forKey: "SnapCenterApp.PanelPinned")
        self.isLocked = UserDefaults.standard.bool(forKey: "SnapCenterApp.PanelLocked")
    }
}

/// 控制面板窗口控制器：加固版置顶 + 锁位置 + 位置记忆 + 点红叉仅隐藏到后台
final class PanelWindowController: NSWindowController, NSWindowDelegate {
    private let frameStorageKey = "SnapCenterApp.PanelFrame"
    private let windowState = PanelWindowState()
    private var lockedFrame: NSRect?
    private var isRestoringLock = false
    private var appObserver: NSObjectProtocol?

    init(store: SettingsStore) {
        let contentRect = NSRect(x: 0, y: 0, width: 720, height: 500)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = "SnapCenter"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 440)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let rootView = ControlPanelView(store: store, windowState: windowState)
        window.contentView = NSHostingView(rootView: rootView)

        super.init(window: window)
        window.delegate = self

        restoreWindowFrame()
        bindWindowState()
        applyPinnedState(windowState.isPinned)
        applyLockedState(windowState.isLocked)

        // 切换其他应用时重申置顶，确保加固版置顶永不掉落
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.windowState.isPinned else { return }
            self.enforcePinnedLevel()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let obs = appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    func toggleWindow() {
        guard let window else { return }
        if window.isVisible {
            window.orderOut(nil)
        } else {
            showWindowFront()
        }
    }

    func showWindowFront() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if windowState.isPinned {
            enforcePinnedLevel()
        }
    }

    // MARK: - Window State Binding

    private func bindWindowState() {
        windowState.onPinChanged = { [weak self] pinned in
            self?.applyPinnedState(pinned)
        }
        windowState.onLockChanged = { [weak self] locked in
            self?.applyLockedState(locked)
        }
    }

    private func applyPinnedState(_ pinned: Bool) {
        guard let window else { return }
        if pinned {
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            enforcePinnedLevel()
        } else {
            window.level = .normal
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        }
    }

    private func enforcePinnedLevel() {
        guard let window else { return }
        window.level = .floating
        window.hidesOnDeactivate = false
    }

    private func applyLockedState(_ locked: Bool) {
        guard let window else { return }
        if locked {
            lockedFrame = window.frame
            window.isMovable = false
            window.isMovableByWindowBackground = false
            window.styleMask.remove(.resizable)
        } else {
            lockedFrame = nil
            window.isMovable = true
            window.isMovableByWindowBackground = true
            window.styleMask.insert(.resizable)
        }
    }

    // MARK: - Frame Persistence

    private func restoreWindowFrame() {
        guard let window else { return }
        if let saved = UserDefaults.standard.string(forKey: frameStorageKey) {
            let rect = NSRectFromString(saved)
            if rect.width >= 500 && rect.height >= 360 {
                window.setFrame(rect, display: true)
                return
            }
        }
        window.center()
    }

    private func saveWindowFrame() {
        guard let window else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: frameStorageKey)
    }

    // MARK: - NSWindowDelegate

    /// 点左上角红叉仅隐藏到后台，保留全部状态
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func windowDidMove(_ notification: Notification) {
        guard let window else { return }
        if windowState.isLocked, let lockedFrame, !isRestoringLock {
            if window.frame != lockedFrame {
                isRestoringLock = true
                window.setFrame(lockedFrame, display: true)
                isRestoringLock = false
            }
            return
        }
        saveWindowFrame()
        if windowState.isPinned {
            enforcePinnedLevel()
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard let window else { return }
        if windowState.isLocked, let lockedFrame, !isRestoringLock {
            if window.frame != lockedFrame {
                isRestoringLock = true
                window.setFrame(lockedFrame, display: true)
                isRestoringLock = false
            }
            return
        }
        saveWindowFrame()
        if windowState.isPinned {
            enforcePinnedLevel()
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        if windowState.isLocked, let lockedFrame {
            return lockedFrame.size
        }
        return frameSize
    }
}
