import Cocoa
import SwiftUI

// MARK: - 主窗口（左键点菜单栏图标显示/隐藏）

struct MainView: View {
    @ObservedObject var settings = SettingsStore.shared
    @ObservedObject var history = HistoryStore.shared
    @ObservedObject var perm = PermissionStore.shared
    @State private var input = ""
    @State private var output = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Toggle("置顶", isOn: $settings.pinned)
                Toggle("锁位置", isOn: $settings.locked)
                Spacer()
                Button("语言包…") { DownloadWindowController.shared.show(code: "en") }
                    .controlSize(.small)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if !perm.trusted {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("还没开启「辅助功能」权限，划词翻译用不了。截图翻译不受影响。")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("去开启权限") { perm.requestPrompt(); perm.openSettings() }
                            .controlSize(.small)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("按住 ⌘ 拖选文字，松开鼠标即翻译", isOn: $settings.cmdSelect)
                    Toggle("⌥D 快捷键：翻译当前选中的文字", isOn: $settings.hotkey)
                    Toggle("按住 ⌘ + SnapClip 截图后自动识别并翻译", isOn: $settings.screenshot)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            } label: { Text("触发方式") }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $input)
                        .font(.system(size: 13))
                        .frame(height: 56)
                        .scrollContentBackground(.hidden)
                        .background(Color(nsColor: .textBackgroundColor).opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 6))
                    HStack {
                        Button(busy ? "翻译中…" : "翻译") { manualTranslate() }
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Text("⌘↩").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    if !output.isEmpty {
                        Text(output).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(4)
            } label: { Text("手动输入翻译") }

            HStack(spacing: 8) {
                Text("翻译记录").font(.headline)
                Spacer()
                Picker("保留", selection: $settings.historyRetention) {
                    ForEach(HistoryRetention.allCases) { opt in
                        Text(opt.title).tag(opt)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                if !history.items.isEmpty {
                    Button("清空") { history.clear() }.controlSize(.small)
                }
            }
            if settings.historyRetention == .none {
                Text("已设为「不保存」翻译记录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                List(history.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.translated).textSelection(.enabled)
                        Text(item.original).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("复制译文") { copy(item.translated) }
                        Button("复制原文") { copy(item.original) }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .padding(14)
        .frame(minWidth: 380, minHeight: 480)
    }

    private func manualTranslate() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = Lang.detect(text)
        let targetCode = Lang.targetCode(for: code)
        busy = true
        Task {
            do {
                let r = try await TranslationBridge.shared.translate(text, sourceCode: code, targetCode: targetCode)
                output = r
                history.add(original: text, translated: r, source: code)
            } catch let e as TranslateError {
                output = e.message
                if let c = e.downloadCode { DownloadWindowController.shared.show(code: c) }
            } catch is CancellationError {
            } catch {
                output = "翻译失败：\(error.localizedDescription)"
            }
            busy = false
        }
    }

    private func copy(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        SelectionReader.ignoreChangeCount = pb.changeCount
    }
}

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "SnapTranslate 即时翻译"
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: MainView())
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(NSSize(width: 420, height: 600))
        if !window.setFrameUsingName("SnapTranslateMain") { window.center() }
        window.setFrameAutosaveName("SnapTranslateMain")
        window.delegate = self
    }

    var isVisible: Bool { window.isVisible }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        applyPin(SettingsStore.shared.pinned)
    }

    func hide() { window.orderOut(nil) }

    // 点红叉只隐藏
    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }

    func applyPin(_ on: Bool) {
        window.level = on ? .floating : .normal
        window.collectionBehavior = on ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed]
        window.hidesOnDeactivate = false
    }

    func applyLock(_ on: Bool) {
        window.isMovable = !on
        if on { window.styleMask.remove(.resizable) } else { window.styleMask.insert(.resizable) }
    }

    // 加固置顶：切应用、拖动、缩放后重新确认层级
    func windowDidResignKey(_ notification: Notification) { reassert() }
    func windowDidMove(_ notification: Notification) { reassert() }
    func windowDidEndLiveResize(_ notification: Notification) { reassert() }
    private func reassert() { if SettingsStore.shared.pinned { window.level = .floating } }
}
