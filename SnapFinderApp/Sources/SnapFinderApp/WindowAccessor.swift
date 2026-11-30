import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct WindowAccessor: NSViewRepresentable {
    let isAlwaysOnTop: Bool
    let isPositionLocked: Bool
    let followAllSpaces: Bool
    let opacity: Double
    let appearance: NSAppearance?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(
                    to: window,
                    isAlwaysOnTop: isAlwaysOnTop,
                    isPositionLocked: isPositionLocked,
                    followAllSpaces: followAllSpaces,
                    opacity: opacity,
                    appearance: appearance
                )
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                context.coordinator.attach(
                    to: window,
                    isAlwaysOnTop: isAlwaysOnTop,
                    isPositionLocked: isPositionLocked,
                    followAllSpaces: followAllSpaces,
                    opacity: opacity,
                    appearance: appearance
                )
            }
        }
    }

    final class Coordinator: NSObject {
        private weak var observedWindow: NSWindow?
        private var isAlwaysOnTop: Bool = true
        private var isPositionLocked: Bool = false
        private var followAllSpaces: Bool = false
        private var opacity: Double = 1.0
        private var appearance: NSAppearance? = nil
        private var lockedFrame: NSRect?
        private var observers: [NSObjectProtocol] = []
        private var didConfigureAutosave = false

        deinit {
            clearObservers()
        }

        func attach(
            to window: NSWindow,
            isAlwaysOnTop: Bool,
            isPositionLocked: Bool,
            followAllSpaces: Bool,
            opacity: Double,
            appearance: NSAppearance?
        ) {
            let wasLocked = self.isPositionLocked
            self.isAlwaysOnTop = isAlwaysOnTop
            self.isPositionLocked = isPositionLocked
            self.followAllSpaces = followAllSpaces
            self.opacity = opacity
            self.appearance = appearance

            if observedWindow !== window {
                clearObservers()
                observedWindow = window
                AppDelegate.shared?.registerMainWindow(window)
                if !didConfigureAutosave {
                    window.setFrameAutosaveName("SnapFinderNativeWindowFrame")
                    didConfigureAutosave = true
                }
                registerObservers(for: window)
            }

            if isPositionLocked && (!wasLocked || lockedFrame == nil) {
                lockedFrame = window.frame
            } else if !isPositionLocked {
                lockedFrame = nil
            }

            applyWindowState(to: window)
        }

        private func registerObservers(for window: NSWindow) {
            let nc = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didMoveNotification,
                NSWindow.didResizeNotification,
                NSWindow.didResignKeyNotification,
                NSApplication.didResignActiveNotification
            ]
            for name in names {
                let target: Any? = (name == NSApplication.didResignActiveNotification) ? NSApp : window
                let token = nc.addObserver(forName: name, object: target, queue: .main) { [weak self] _ in
                    guard let self = self, let win = self.observedWindow else { return }
                    self.applyWindowState(to: win)
                }
                observers.append(token)
            }
        }

        private func clearObservers() {
            let nc = NotificationCenter.default
            for token in observers {
                nc.removeObserver(token)
            }
            observers.removeAll()
        }

        private func applyWindowState(to window: NSWindow) {
            window.hidesOnDeactivate = false
            window.level = isAlwaysOnTop ? .floating : .normal
            window.alphaValue = CGFloat(max(0.45, min(1.0, opacity)))
            window.appearance = appearance
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true

            // 核心：位置锁定开关
            window.isMovable = !isPositionLocked
            window.isMovableByWindowBackground = false

            if isPositionLocked {
                window.styleMask.remove(.resizable)
                if let frame = lockedFrame, window.frame != frame {
                    window.setFrame(frame, display: true)
                }
            } else {
                if !window.styleMask.contains(.resizable) {
                    window.styleMask.insert(.resizable)
                }
            }

            var behavior = window.collectionBehavior
            if followAllSpaces {
                behavior.remove(.moveToActiveSpace)
                behavior.insert(.canJoinAllSpaces)
                behavior.insert(.fullScreenAuxiliary)
            } else {
                behavior.remove(.canJoinAllSpaces)
                behavior.remove(.fullScreenAuxiliary)
            }
            window.collectionBehavior = behavior
        }
    }
}
