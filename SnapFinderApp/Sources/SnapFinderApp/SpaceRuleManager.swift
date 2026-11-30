import AppKit
import Foundation

struct DesktopSpaceInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let isCurrent: Bool
    let isFullScreen: Bool
}

final class SpaceRuleManager: ObservableObject {
    @Published var spaces: [DesktopSpaceInfo] = []
    @Published var currentSpaceUUID: String = ""
    /// 每个桌面独立的「置顶」开关状态（正向：true = 该桌面置顶，false = 不置顶）
    @Published var topEnabledBySpace: [String: Bool] = [:]
    /// 每个桌面独立的「锁位置」开关状态（正向：true = 该桌面锁位置，false = 不锁位置）
    @Published var lockEnabledBySpace: [String: Bool] = [:]

    private let topMapKey = "snapfinder.spaces.topEnabledMap"
    private let lockMapKey = "snapfinder.spaces.lockEnabledMap"
    private let defaultTop: Bool = true
    private let defaultLock: Bool = false
    private var spaceObserver: NSObjectProtocol?

    private typealias CGSConnectionID = UInt32
    private typealias CGSDefaultConnectionFunc = @convention(c) () -> CGSConnectionID
    private typealias CGSCopyManagedDisplaySpacesFunc = @convention(c) (CGSConnectionID) -> CFArray

    private var getConn: CGSDefaultConnectionFunc?
    private var copySpaces: CGSCopyManagedDisplaySpacesFunc?

    init() {
        if let savedTop = UserDefaults.standard.dictionary(forKey: topMapKey) as? [String: Bool] {
            topEnabledBySpace = savedTop
        }
        if let savedLock = UserDefaults.standard.dictionary(forKey: lockMapKey) as? [String: Bool] {
            lockEnabledBySpace = savedLock
        }

        if let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
           let connSym = dlsym(handle, "_CGSDefaultConnection"),
           let spacesSym = dlsym(handle, "CGSCopyManagedDisplaySpaces") {
            getConn = unsafeBitCast(connSym, to: CGSDefaultConnectionFunc.self)
            copySpaces = unsafeBitCast(spacesSym, to: CGSCopyManagedDisplaySpacesFunc.self)
        }

        refreshSpaces()

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshSpaces()
        }
    }

    deinit {
        if let obs = spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    // MARK: - 正向读写：指定桌面的置顶 / 锁位置状态
    func isTopEnabled(for spaceID: String) -> Bool {
        guard !spaceID.isEmpty else { return defaultTop }
        return topEnabledBySpace[spaceID] ?? defaultTop
    }

    func isLockEnabled(for spaceID: String) -> Bool {
        guard !spaceID.isEmpty else { return defaultLock }
        return lockEnabledBySpace[spaceID] ?? defaultLock
    }

    func setTopEnabled(_ enabled: Bool, for spaceID: String) {
        let key = spaceID.isEmpty ? "__fallback__" : spaceID
        topEnabledBySpace[key] = enabled
        UserDefaults.standard.set(topEnabledBySpace, forKey: topMapKey)
    }

    func setLockEnabled(_ enabled: Bool, for spaceID: String) {
        let key = spaceID.isEmpty ? "__fallback__" : spaceID
        lockEnabledBySpace[key] = enabled
        UserDefaults.standard.set(lockEnabledBySpace, forKey: lockMapKey)
    }

    // MARK: - 当前桌面状态（与顶部工具栏按钮 100% 双向同步）
    var isTopEnabledOnCurrentSpace: Bool {
        let key = currentSpaceUUID.isEmpty ? "__fallback__" : currentSpaceUUID
        return topEnabledBySpace[key] ?? defaultTop
    }

    var isLockEnabledOnCurrentSpace: Bool {
        let key = currentSpaceUUID.isEmpty ? "__fallback__" : currentSpaceUUID
        return lockEnabledBySpace[key] ?? defaultLock
    }

    func toggleTopOnCurrentSpace() {
        setTopEnabled(!isTopEnabledOnCurrentSpace, for: currentSpaceUUID)
    }

    func toggleLockOnCurrentSpace() {
        setLockEnabled(!isLockEnabledOnCurrentSpace, for: currentSpaceUUID)
    }

    func refreshSpaces() {
        guard let getConn = getConn, let copySpaces = copySpaces else { return }
        let cid = getConn()
        guard let displays = copySpaces(cid) as? [[String: Any]] else { return }

        var list: [DesktopSpaceInfo] = []
        var activeUUID = ""
        var desktopIndex = 1
        var fullScreenIndex = 1

        for (dIdx, disp) in displays.enumerated() {
            let curUUID = (disp["Current Space"] as? [String: Any])?["uuid"] as? String ?? ""
            if dIdx == 0 && !curUUID.isEmpty {
                activeUUID = curUUID
            }
            let rawSpaces = disp["Spaces"] as? [[String: Any]] ?? []
            for sp in rawSpaces {
                guard let uuid = sp["uuid"] as? String, !uuid.isEmpty else { continue }
                let type = sp["type"] as? Int ?? 0
                let isFS = (type == 4)
                let label: String
                if isFS {
                    label = "全屏空间 \(fullScreenIndex)"
                    fullScreenIndex += 1
                } else {
                    label = displays.count > 1 ? "屏\(dIdx + 1)-桌面 \(desktopIndex)" : "桌面 \(desktopIndex)"
                    desktopIndex += 1
                }
                let isCur = (uuid == curUUID)
                if isCur && activeUUID.isEmpty {
                    activeUUID = uuid
                }
                list.append(DesktopSpaceInfo(id: uuid, name: label, isCurrent: isCur, isFullScreen: isFS))
            }
        }

        self.spaces = list
        self.currentSpaceUUID = activeUUID
    }
}
