import Cocoa
import ApplicationServices
import Carbon
import Vision

// MARK: - 读取当前选中的文字

@MainActor
enum SelectionReader {
    struct Result { let text: String; let axRect: NSRect? }

    /// 我们自己恢复剪贴板时产生的变更编号，截图监听要忽略它
    static var ignoreChangeCount = -1

    static func read(completion: @escaping (Result?) -> Void) {
        if let r = readAX() { completion(r); return }
        readViaCopy { text in
            completion(text.map { Result(text: $0, axRect: nil) })
        }
    }

    /// 方式一：通过辅助功能接口直接读选中文字和它在屏幕上的位置（最准，不碰剪贴板）
    static func readAX() -> Result? {
        guard AXIsProcessTrusted() else { return nil }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.35)
        if let app = NSWorkspace.shared.frontmostApplication {
            // 让 Chrome / Electron 类应用打开辅助功能树
            let appEl = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let el = f as! AXUIElement

        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let s = selected as? String,
              !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        var rect: NSRect?
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let range = rangeRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          range, &boundsRef) == .success,
               let b = boundsRef, CFGetTypeID(b) == AXValueGetTypeID() {
                var r = CGRect.zero
                if AXValueGetValue(b as! AXValue, .cgRect, &r), r.width > 1, r.height > 1, r.height < 3000 {
                    let c = Geo.cocoa(fromAX: r)
                    if NSScreen.screens.contains(where: { $0.frame.intersects(c) }) { rect = c }
                }
            }
        }
        return Result(text: s, axRect: rect)
    }

    /// 方式二（兜底）：模拟 ⌘C 复制选中文字，读完立刻把剪贴板恢复原样
    static func readViaCopy(completion: @escaping (String?) -> Void) {
        guard AXIsProcessTrusted() else { completion(nil); return }
        let pb = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let before = pb.changeCount
        postCopy()

        var tries = 0
        func poll() {
            if pb.changeCount != before {
                let text = pb.string(forType: .string)
                restore(saved)
                completion(text)
            } else if tries >= 10 {
                completion(nil)
            } else {
                tries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { MainActor.assumeIsolated { poll() } }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { MainActor.assumeIsolated { poll() } }
    }

    private static func restore(_ saved: [[(NSPasteboard.PasteboardType, Data)]]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let items: [NSPasteboardItem] = saved.map { pairs in
            let it = NSPasteboardItem()
            for (t, d) in pairs { it.setData(d, forType: t) }
            return it
        }
        if !items.isEmpty { pb.writeObjects(items) }
        ignoreChangeCount = pb.changeCount
    }

    private static func postCopy() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// 把译文推送到原应用输入框（通过 ⌘V 替换当前选中文字，并自动恢复原有剪贴板）
    static func replaceSelection(with text: String, in app: NSRunningApplication?) {
        guard AXIsProcessTrusted() else { return }
        let pb = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        ignoreChangeCount = pb.changeCount

        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            app.activate(options: [])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MainActor.assumeIsolated {
                let src = CGEventSource(stateID: .combinedSessionState)
                let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
                let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
                down?.flags = .maskCommand
                up?.flags = .maskCommand
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    MainActor.assumeIsolated { restore(saved) }
                }
            }
        }
    }
}

// MARK: - 全局鼠标跟踪（⌘ 划词 + 记录 ⌘ 截图拖拽区域 + 点外面关浮层）

@MainActor
final class MouseTracker {
    private(set) var downPoint: NSPoint = .zero
    private(set) var downTime = Date.distantPast
    private(set) var upPoint: NSPoint = .zero
    private(set) var upTime = Date.distantPast
    /// 最近一次鼠标拖拽/点击期间是否按住了 ⌘ 键（用于判断是否激活 SnapClip 截图翻译）
    private(set) var lastGestureUsedCommand = false
    private var downUsedCommand = false
    private var lastCommandPressTime = Date.distantPast

    var onDown: ((NSPoint) -> Void)?
    var onCommandSelect: ((NSRect) -> Void)?
    var onEscape: (() -> Void)?

    private var monitors: [Any] = []
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isTapActive: Bool { eventTap != nil }

    var dragRect: NSRect {
        NSRect(x: min(downPoint.x, upPoint.x), y: min(downPoint.y, upPoint.y),
               width: abs(downPoint.x - upPoint.x), height: abs(downPoint.y - upPoint.y))
    }

    /// 检查当前硬件层面是否按着 ⌘ 键
    var isCommandCurrentlyDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    }

    /// 本次截图动作期间是否按住了 ⌘ 键（按下时、拖动中、松开时或刚松开 0.8 秒内按过都算）
    var hadCommandForRecentScreenshot: Bool {
        lastGestureUsedCommand || isCommandCurrentlyDown || Date().timeIntervalSince(lastCommandPressTime) < 0.8
    }

    func start() {
        installEventTapIfNeeded()

        // 全局 NSEvent 监听作为未授权/未挂载 Tap 时的兜底
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { e in
            let hasCmd = e.modifierFlags.contains(.command)
            MainActor.assumeIsolated {
                guard !self.isTapActive else { return }
                if hasCmd {
                    self.lastCommandPressTime = Date()
                    self.downUsedCommand = true
                }
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { e in
            let hasCmd = e.modifierFlags.contains(.command)
            MainActor.assumeIsolated {
                guard !self.isTapActive else { return }
                self.handleDown(at: NSEvent.mouseLocation, eventHasCmd: hasCmd)
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { e in
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let clicks = e.clickCount
            MainActor.assumeIsolated {
                guard !self.isTapActive else { return }
                self.handleUp(at: NSEvent.mouseLocation, flags: flags, clicks: clicks)
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { e in
            let code = e.keyCode
            MainActor.assumeIsolated { if code == 53 { self.onEscape?() } }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in
            let code = e.keyCode
            MainActor.assumeIsolated { if code == 53 { self.onEscape?() } }
            return e
        }) { monitors.append(m) }
    }

    /// 挂载底层 CGEventTap（headInsert + listenOnly），在 screencapture 拦截前捕获真实框选坐标
    func installEventTapIfNeeded() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let tracker = Unmanaged<MouseTracker>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if let t = tracker.eventTap { CGEvent.tapEnable(tap: t, enable: true) }
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                let cgPt = event.location
                let cgFlags = event.flags
                let clicks = Int(event.getIntegerValueField(.mouseEventClickState))
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let pt = NSPoint(x: cgPt.x, y: Geo.primaryHeight - cgPt.y)
                        switch type {
                        case .flagsChanged:
                            if cgFlags.contains(.maskCommand) {
                                tracker.lastCommandPressTime = Date()
                                tracker.downUsedCommand = true
                            }
                        case .leftMouseDown:
                            tracker.handleDown(at: pt, eventHasCmd: cgFlags.contains(.maskCommand))
                        case .leftMouseUp:
                            var nsFlags: NSEvent.ModifierFlags = []
                            if cgFlags.contains(.maskCommand) { nsFlags.insert(.command) }
                            if cgFlags.contains(.maskAlternate) { nsFlags.insert(.option) }
                            if cgFlags.contains(.maskControl) { nsFlags.insert(.control) }
                            if cgFlags.contains(.maskShift) { nsFlags.insert(.shift) }
                            tracker.handleUp(at: pt, flags: nsFlags, clicks: clicks)
                        default:
                            break
                        }
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else { return }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handleDown(at pt: NSPoint, eventHasCmd: Bool) {
        downPoint = pt
        downTime = Date()
        let cmdNow = eventHasCmd || isCommandCurrentlyDown
        downUsedCommand = cmdNow
        if cmdNow { lastCommandPressTime = Date() }
        onDown?(downPoint)
    }

    private func handleUp(at pt: NSPoint, flags: NSEvent.ModifierFlags, clicks: Int) {
        upPoint = pt
        upTime = Date()
        let cmdNow = flags.contains(.command) || isCommandCurrentlyDown
        if cmdNow { lastCommandPressTime = Date() }
        lastGestureUsedCommand = cmdNow || downUsedCommand
        guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else { return }
        let dist = hypot(upPoint.x - downPoint.x, upPoint.y - downPoint.y)
        if dist >= 4 || clicks >= 2 { onCommandSelect?(dragRect) }
    }
}

// MARK: - ⌥D 全局快捷键（Carbon，不需要额外权限）

@MainActor
final class HotKey {
    static var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private static var installed = false

    func register() {
        guard ref == nil else { return }
        if !HotKey.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.handler?() } }
                return noErr
            }, 1, &spec, nil, nil)
            HotKey.installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x534E5450), id: 1)   // 'SNTP'
        RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

// MARK: - 剪贴板截图监听（SnapClip 截图会直接进剪贴板）

@MainActor
final class ScreenshotMonitor {
    var onImage: ((CGImage) -> Void)?
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?

    func start() {
        lastChange = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        let pb = NSPasteboard.general
        let c = pb.changeCount
        guard c != lastChange else { return }
        lastChange = c
        guard c != SelectionReader.ignoreChangeCount else { return }
        let types = pb.types ?? []
        guard types.contains(.png) || types.contains(.tiff), !types.contains(.fileURL) else { return }
        guard let img = NSImage(pasteboard: pb),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        onImage?(cg)
    }
}

// MARK: - 图片文字识别（苹果 Vision，离线）

enum OCR {
    static func recognize(_ cg: CGImage) async -> String {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                req.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])
                cont.resume(returning: assemble(req.results ?? []))
            }
        }
    }

    private struct Line { let text: String; let top: CGFloat; let bottom: CGFloat; let height: CGFloat }

    /// 把一行一行的识别结果拼回段落，翻译才通顺
    static func assemble(_ obs: [VNRecognizedTextObservation]) -> String {
        let lines: [Line] = obs.compactMap { o in
            guard let c = o.topCandidates(1).first else { return nil }
            let b = o.boundingBox
            return Line(text: c.string, top: b.maxY, bottom: b.minY, height: b.height)
        }.sorted { $0.top > $1.top }

        var paras: [String] = []
        var cur = ""
        var prev: Line?
        for l in lines {
            if let p = prev {
                let gap = p.bottom - l.top
                if gap > max(p.height, l.height) * 0.9 {
                    paras.append(cur); cur = l.text
                } else {
                    cur = join(cur, l.text)
                }
            } else {
                cur = l.text
            }
            prev = l
        }
        if !cur.isEmpty { paras.append(cur) }
        return paras.joined(separator: "\n\n")
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.hasSuffix("-"), a.count > 1 { return String(a.dropLast()) + b }
        if let x = a.unicodeScalars.last, let y = b.unicodeScalars.first, isCJK(x) || isCJK(y) { return a + b }
        return a + " " + b
    }

    private static func isCJK(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x3000...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xFF00...0xFFEF: return true
        default: return false
        }
    }
}
