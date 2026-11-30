import Cocoa
import SwiftUI
import Translation

enum TranslateError: Error {
    case unsupported(String, String)
    case notInstalled(String, String)
    case timeout

    var message: String {
        switch self {
        case .unsupported(let s, let t): return "苹果离线翻译暂不支持「\(Lang.name(s))」→ \(Lang.name(t))。"
        case .notInstalled(let s, let t): return "还没下载「\(Lang.name(s)) ↔ \(Lang.name(t))」离线语言包，下载一次以后就能秒翻。"
        case .timeout: return "翻译超时，请再试一次。"
        }
    }

    var downloadCode: String? {
        if case .notInstalled(let s, let t) = self {
            return (s == "zh-Hans" || s == "zh-Hant") ? t : s
        }
        return nil
    }
}

/// 苹果系统翻译（Translation 框架）只能通过 SwiftUI 视图拿到翻译会话，
/// 所以这里放一个看不见的小窗口专门“托管”翻译会话，其它地方通过 translate() 调用。
@MainActor
final class TranslationBridge: ObservableObject {
    static let shared = TranslationBridge()

    @Published var config: TranslationSession.Configuration?
    private var currentSource: String?
    private var currentTarget: String?
    private var pending: (id: UUID, text: String, cont: CheckedContinuation<String, Error>)?
    private var hostWindow: NSWindow?

    func install() {
        guard hostWindow == nil else { return }
        let w = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 4, height: 4),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.ignoresMouseEvents = true
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: TranslationHostView(bridge: self))
        w.orderFrontRegardless()
        hostWindow = w
    }

    func translate(_ text: String, sourceCode: String, targetCode: String) async throws -> String {
        let src = Locale.Language(identifier: sourceCode)
        let dst = Locale.Language(identifier: targetCode)
        let status = await LanguageAvailability().status(from: src, to: dst)
        switch status {
        case .installed: break
        case .supported: throw TranslateError.notInstalled(sourceCode, targetCode)
        case .unsupported: throw TranslateError.unsupported(sourceCode, targetCode)
        @unknown default: break
        }
        try Task.checkCancellation()

        // 新请求顶掉旧请求
        if let old = pending { pending = nil; old.cont.resume(throwing: CancellationError()) }
        let id = UUID()
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            self.start(id: id, text: text, sourceCode: sourceCode, targetCode: targetCode, cont: cont)
        }
    }

    private func start(id: UUID, text: String, sourceCode: String, targetCode: String,
                       cont: CheckedContinuation<String, Error>) {
        pending = (id, text, cont)
        if config == nil || currentSource != sourceCode || currentTarget != targetCode {
            currentSource = sourceCode
            currentTarget = targetCode
            config = TranslationSession.Configuration(source: Locale.Language(identifier: sourceCode),
                                                      target: Locale.Language(identifier: targetCode))
        } else {
            config?.invalidate()   // 同一语言对：触发会话再跑一次
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, let p = self.pending, p.id == id else { return }
            self.pending = nil
            p.cont.resume(throwing: TranslateError.timeout)
        }
    }

    func run(_ session: TranslationSession) async {
        guard let p = pending else { return }
        do {
            let r = try await session.translate(p.text)
            if pending?.id == p.id { pending = nil; p.cont.resume(returning: r.targetText) }
        } catch {
            if pending?.id == p.id { pending = nil; p.cont.resume(throwing: error) }
        }
    }
}

struct TranslationHostView: View {
    @ObservedObject var bridge: TranslationBridge
    var body: some View {
        Color.clear
            .frame(width: 4, height: 4)
            .translationTask(bridge.config) { session in
                await bridge.run(session)
            }
    }
}

// MARK: - 语言包下载窗口

@MainActor
final class DownloadWindowController: NSObject, NSWindowDelegate {
    static let shared = DownloadWindowController()
    private var window: NSWindow?

    func show(code: String) {
        let view = DownloadView(selected: Lang.common.contains(code) ? code : "en")
        let host = NSHostingController(rootView: view)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "下载离线语言包"
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.delegate = self
            window = w
        }
        window?.contentViewController = host
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct DownloadView: View {
    @State var selected: String
    @State private var config: TranslationSession.Configuration?
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("苹果离线翻译需要先下载对应语言包（每种语言只需下载一次，之后不联网也能翻译）。")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Picker("原文语言", selection: $selected) {
                ForEach(Lang.common, id: \.self) { Text(Lang.name($0)).tag($0) }
            }
            Text("↔ 双向互译（中文→英文 / 外文→简体中文）").foregroundStyle(.secondary)
            HStack {
                Button("开始下载") {
                    status = "请在弹出的系统窗口里点「下载」…"
                    config = TranslationSession.Configuration(source: Locale.Language(identifier: selected),
                                                              target: Locale.Language(identifier: "zh-Hans"))
                    config?.invalidate()
                }
                .buttonStyle(.borderedProminent)
                Button("打开系统「翻译语言」设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if !status.isEmpty {
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 380, height: 260)
        .translationTask(config) { session in
            do {
                try await session.prepareTranslation()
                status = "✅ 「\(Lang.name(selected))」语言包已就绪，可以回去重新翻译了。"
            } catch {
                status = "未完成：\(error.localizedDescription)"
            }
        }
    }
}
