import Cocoa
import Carbon

/// 使用系统原生 Carbon HotKey 注册 ⌥ Option + S 全局启动截屏（免辅助功能权限）
final class GlobalHotkeyManager {
    private static let enabledDefaultsKey = "optionSHotkeyEnabled"
    private static weak var sharedInstance: GlobalHotkeyManager?

    var onTrigger: (() -> Void)?

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledDefaultsKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledDefaultsKey)
            if newValue {
                start()
            } else {
                stop()
            }
        }
    }

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    deinit {
        stop()
    }

    func start() {
        guard isEnabled, hotKeyRef == nil else { return }
        Self.sharedInstance = self

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, _, _ -> OSStatus in
            DispatchQueue.main.async {
                GlobalHotkeyManager.sharedInstance?.onTrigger?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x534E4350), id: 1) // 'SNCP'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func stop() {
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let eh = eventHandlerRef {
            RemoveEventHandler(eh)
            eventHandlerRef = nil
        }
    }
}
