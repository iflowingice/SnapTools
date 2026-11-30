import AppKit
import SwiftUI

private struct ItemFramePreferenceKey: PreferenceKey {
    static var defaultValue: [URL: CGRect] = [:]
    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ContentView: View {
    @StateObject private var drawer = FloatingDrawerModel()
    @StateObject private var thumbs = ThumbnailCache()
    @StateObject private var theme = WindowThemeSettings()
    @StateObject private var spaceRules = SpaceRuleManager()

    @AppStorage("snapfinder.followAllSpaces") private var followAllSpaces: Bool = true
    @State private var showSearchField: Bool = false
    @State private var showThemePopover: Bool = false
    @State private var showSettingsPopover: Bool = false
    @State private var hoveredTabID: UUID? = nil

    // 0ms 秒选双击判定（避免 SwiftUI 双击手势造成 300ms 单击延迟）
    @State private var lastClickID: URL? = nil
    @State private var lastClickTime: Date = .distantPast
    @State private var keyMonitor: Any? = nil

    // 鼠标拖拽框选状态
    @State private var visibleItemFrames: [URL: CGRect] = [:]
    @State private var marqueeOrigin: CGPoint? = nil
    @State private var marqueeCurrent: CGPoint? = nil
    @State private var marqueeBaseSelection: Set<URL> = []
    @State private var marqueeAdditive: Bool = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 92, maximum: 112), spacing: 12)
    ]

    private var t: ResolvedTheme { theme.resolved }
    private var effectiveAlwaysOnTop: Bool { spaceRules.isTopEnabledOnCurrentSpace }
    private var effectivePositionLocked: Bool { spaceRules.isLockEnabledOnCurrentSpace }

    var body: some View {
        HStack(spacing: 0) {
            if drawer.showSidebar {
                finderSidebar
                Rectangle().fill(t.separator).frame(width: 1)
            }

            VStack(spacing: 0) {
                finderToolbar
                Rectangle().fill(t.separator).frame(height: 1)
                finderTabBar
                Rectangle().fill(t.separator).frame(height: 1)
                fileContentArea
                    .contextMenu {
                        backgroundContextMenu
                    }
                Rectangle().fill(t.separator).frame(height: 1)
                finderStatusBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.windowBg)
        }
        .foregroundColor(t.primaryText)
        .frame(minWidth: 680, minHeight: 460)
        .background(
            WindowAccessor(
                isAlwaysOnTop: effectiveAlwaysOnTop,
                isPositionLocked: effectivePositionLocked,
                followAllSpaces: followAllSpaces,
                opacity: theme.windowOpacity,
                appearance: t.effectiveAppearance
            )
        )
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
        }
        .onReceive(NotificationCenter.default.publisher(for: .snapFinderPreviewNavigate)) { note in
            guard let code = note.userInfo?["keyCode"] as? UInt16 else { return }
            if code == 125 || code == 124 {
                drawer.moveSelection(by: 1)
            } else if code == 126 || code == 123 {
                drawer.moveSelection(by: -1)
            }
        }
    }

    // MARK: - 0ms 瞬时点击处理（支持 ⌘加选 / ⇧连选 / 0ms单选 / 双击打开）
    private func handleInstantClick(on item: DrawerFileItem, columnIndex: Int? = nil) {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)

        if (cmd || shift) && columnIndex == nil {
            lastClickID = nil
            drawer.handleSelectionClick(on: item.id, commandPressed: cmd, shiftPressed: shift)
            return
        }

        let now = Date()
        let isDoubleClick = (lastClickID == item.id && now.timeIntervalSince(lastClickTime) < 0.35)
        lastClickID = item.id
        lastClickTime = now

        if isDoubleClick {
            drawer.openItem(item)
            lastClickID = nil
        } else {
            if let colIdx = columnIndex {
                drawer.selectInColumn(columnIndex: colIdx, item: item)
            } else {
                drawer.selectItem(item.id)
            }
        }
    }

    private var activeMarqueeRect: CGRect? {
        guard let start = marqueeOrigin, let end = marqueeCurrent else { return nil }
        return CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private var marqueeDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("fileAreaSpace"))
            .onChanged { value in
                if marqueeOrigin == nil {
                    marqueeOrigin = value.startLocation
                    let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    marqueeAdditive = flags.contains(.command) || flags.contains(.shift)
                    marqueeBaseSelection = marqueeAdditive ? drawer.selectedItemIDs : []
                }
                marqueeCurrent = value.location
                if let rect = activeMarqueeRect {
                    var hitIDs = Set<URL>()
                    for (id, frame) in visibleItemFrames {
                        if frame.intersects(rect) {
                            hitIDs.insert(id)
                        }
                    }
                    drawer.applyMarqueeSelection(hitIDs, baseSelection: marqueeBaseSelection, additive: marqueeAdditive)
                }
            }
            .onEnded { _ in
                marqueeOrigin = nil
                marqueeCurrent = nil
                marqueeBaseSelection = []
                marqueeAdditive = false
            }
    }

    // MARK: - 本地键盘监听（空格预览 + 方向键切图 + 回车打开 + ⌘1~4 切视图）
    private func installKeyboardMonitor() {
        removeKeyboardMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
                switch chars {
                case "1": drawer.viewMode = .icon; return nil
                case "2": drawer.viewMode = .list; return nil
                case "3": drawer.viewMode = .column; return nil
                case "4": drawer.viewMode = .gallery; return nil
                case "a":
                    drawer.selectAll()
                    return nil
                case "c":
                    let sel = drawer.selectedItems
                    if !sel.isEmpty {
                        drawer.copyFilesToPasteboard(sel.map { $0.url })
                        return nil
                    }
                case "v":
                    if drawer.canPasteFilesFromPasteboard {
                        drawer.pasteFilesIntoCurrentDirectory()
                        return nil
                    }
                case "i":
                    if let sel = drawer.selectedItem {
                        drawer.showFinderGetInfo(sel.url)
                        return nil
                    }
                default: break
                }
                if event.keyCode == 51 { // ⌘⌫ 批量移到废纸篓
                    let sel = drawer.selectedItems
                    if !sel.isEmpty {
                        drawer.moveItemsToTrash(sel)
                        return nil
                    }
                }
            }

            if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "n" {
                drawer.createNewFolder()
                return nil
            }

            if !flags.isEmpty && flags != .numericPad && flags != [.numericPad, .function] {
                return event
            }

            switch event.keyCode {
            case 49:
                drawer.toggleQuickLookForSelected()
                return nil
            case 125:
                drawer.moveSelection(by: 1)
                return nil
            case 126:
                drawer.moveSelection(by: -1)
                return nil
            case 124:
                if drawer.viewMode == .gallery || drawer.viewMode == .icon {
                    drawer.moveSelection(by: 1)
                    return nil
                }
            case 123:
                if drawer.viewMode == .gallery || drawer.viewMode == .icon {
                    drawer.moveSelection(by: -1)
                    return nil
                }
            case 36:
                drawer.openSelectedItem()
                return nil
            default:
                break
            }
            return event
        }
    }

    private func removeKeyboardMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    // MARK: - 左侧原生 Finder 侧边栏（自动同步系统个人收藏 + iCloud + 位置）
    private var finderSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Spacer().frame(height: 18)

                // 1. 个人收藏（100% 同步系统原生 Finder）
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("个人收藏")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(t.secondaryText)
                        Spacer()
                        Button {
                            drawer.refreshNativeSidebar()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundColor(t.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("重新同步原生 Finder 左侧栏")
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)

                    ForEach(drawer.nativeSidebar.favorites) { entry in
                        sidebarRow(
                            title: entry.title,
                            icon: entry.symbolName,
                            iconColor: t.accent,
                            isSelected: drawer.currentDirectory == entry.url
                        ) {
                            drawer.navigate(to: entry.url)
                        }
                        .contextMenu {
                            Button("在新标签页中打开") {
                                drawer.addNewTab(directory: entry.url)
                            }
                            Button("在原生 Finder 中显示") {
                                drawer.revealInFinder(entry.url)
                            }
                        }
                    }
                }

                // 2. iCloud
                if !drawer.nativeSidebar.icloud.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iCloud")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(t.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 3)

                        ForEach(drawer.nativeSidebar.icloud) { entry in
                            sidebarRow(
                                title: entry.title,
                                icon: entry.symbolName,
                                iconColor: .cyan,
                                isSelected: drawer.currentDirectory == entry.url
                            ) {
                                drawer.navigate(to: entry.url)
                            }
                            .contextMenu {
                                Button("在新标签页中打开") {
                                    drawer.addNewTab(directory: entry.url)
                                }
                            }
                        }
                    }
                }

                // 3. 位置（Google Drive / 外接磁盘等）
                VStack(alignment: .leading, spacing: 2) {
                    Text("位置")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(t.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 3)

                    ForEach(drawer.nativeSidebar.locations) { entry in
                        sidebarRow(
                            title: entry.title,
                            icon: entry.symbolName,
                            iconColor: t.secondaryText,
                            isSelected: drawer.currentDirectory == entry.url
                        ) {
                            drawer.navigate(to: entry.url)
                        }
                        .contextMenu {
                            Button("在新标签页中打开") {
                                drawer.addNewTab(directory: entry.url)
                            }
                            Button("在原生 Finder 中显示") {
                                drawer.revealInFinder(entry.url)
                            }
                        }
                    }

                    sidebarRow(
                        title: "浏览其他文件夹...",
                        icon: "folder.badge.plus",
                        iconColor: t.secondaryText,
                        isSelected: false
                    ) {
                        drawer.chooseFolderViaPanel(andPin: false)
                    }
                }

                // 4. 额外自定义快捷夹
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("额外收藏")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(t.secondaryText)
                        Spacer()
                        Button {
                            drawer.chooseFolderViaPanel(andPin: true)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(t.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("添加额外文件夹到侧边栏")
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)

                    ForEach(drawer.pinnedFolders, id: \.self) { pinned in
                        sidebarRow(
                            title: FileManager.default.displayName(atPath: pinned.path),
                            icon: "star.fill",
                            iconColor: .orange,
                            isSelected: drawer.currentDirectory == pinned
                        ) {
                            drawer.navigate(to: pinned)
                        }
                        .contextMenu {
                            Button("在新标签页中打开") {
                                drawer.addNewTab(directory: pinned)
                            }
                            Button("在原生 Finder 中显示") {
                                drawer.revealInFinder(pinned)
                            }
                            Divider()
                            Button("从额外收藏移除") {
                                drawer.removePinned(pinned)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .frame(width: 176)
        .background(
            Group {
                if t.useNativeColors {
                    VisualEffectBackground(material: .sidebar, blendingMode: .behindWindow)
                } else {
                    t.sidebarBg
                }
            }
        )
    }

    private func sidebarRow(
        title: String,
        icon: String,
        iconColor: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(isSelected ? t.accent : iconColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundColor(t.primaryText)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? t.accent.opacity(0.16) : Color.clear)
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧顶部原生 Finder 风格工具栏
    private var finderToolbar: some View {
        HStack(spacing: 8) {
            if !drawer.showSidebar {
                Spacer().frame(width: 66)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    drawer.showSidebar.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 14))
                    .foregroundColor(t.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 2)
            .help(drawer.showSidebar ? "隐藏边栏" : "显示边栏")

            // 后退 / 前进
            HStack(spacing: 10) {
                Button {
                    drawer.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(drawer.canGoBack ? t.primaryText : t.secondaryText.opacity(0.35))
                }
                .buttonStyle(.plain)
                .disabled(!drawer.canGoBack)
                .keyboardShortcut("[", modifiers: .command)
                .help("后退 (⌘[)")

                Button {
                    drawer.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(drawer.canGoForward ? t.primaryText : t.secondaryText.opacity(0.35))
                }
                .buttonStyle(.plain)
                .disabled(!drawer.canGoForward)
                .keyboardShortcut("]", modifiers: .command)
                .help("前进 (⌘])")
            }

            Text(drawer.activeTab.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(t.primaryText)
                .lineLimit(1)
                .padding(.leading, 4)

            Spacer()

            // 原生 Finder 四大视图切换控件（图标 | 列表 | 分栏 | 画廊）
            HStack(spacing: 0) {
                ForEach(Array(FinderViewMode.allCases.enumerated()), id: \.element.id) { idx, mode in
                    if idx > 0 {
                        Rectangle()
                            .fill(t.separator.opacity(0.8))
                            .frame(width: 1, height: 14)
                    }
                    let isSelected = (drawer.viewMode == mode)
                    Button {
                        drawer.viewMode = mode
                    } label: {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 13))
                            .foregroundColor(isSelected ? t.primaryText : t.secondaryText)
                            .frame(width: 28, height: 22)
                            .background(isSelected ? t.controlBg : Color.clear)
                            .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                    .help("\(mode.rawValue)视图 (⌘\(idx + 1))")
                }
            }
            .padding(.horizontal, 2)

            // 顶部原生排序下拉菜单按钮
            Menu {
                ForEach(FinderSortColumn.allCases) { col in
                    Button {
                        if drawer.sortColumn == col {
                            drawer.sortAscending.toggle()
                        } else {
                            drawer.sortColumn = col
                            drawer.sortAscending = (col == .name || col == .kind)
                        }
                    } label: {
                        if drawer.sortColumn == col {
                            Label(col.rawValue, systemImage: "checkmark")
                        } else {
                            Text(col.rawValue)
                        }
                    }
                }
                Divider()
                Button {
                    drawer.sortAscending = true
                } label: {
                    if drawer.sortAscending {
                        Label("升序（A → Z / 旧 → 新）", systemImage: "checkmark")
                    } else {
                        Text("升序（A → Z / 旧 → 新）")
                    }
                }
                Button {
                    drawer.sortAscending = false
                } label: {
                    if !drawer.sortAscending {
                        Label("降序（Z → A / 新 → 旧）", systemImage: "checkmark")
                    } else {
                        Text("降序（Z → A / 新 → 旧）")
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13))
                    .foregroundColor(t.secondaryText)
                    .frame(width: 24, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("排序方式（当前：\(drawer.sortColumn.rawValue) · \(drawer.sortAscending ? "升序" : "降序")）")

            // 置顶开关（与当前桌面的「置顶」复选框 100% 双向同步）
            Button {
                spaceRules.toggleTopOnCurrentSpace()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: effectiveAlwaysOnTop ? "pin.fill" : "pin")
                        .font(.system(size: 11))
                    Text(effectiveAlwaysOnTop ? "已置顶" : "置顶")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(effectiveAlwaysOnTop ? t.accent : t.controlBg)
                .foregroundColor(effectiveAlwaysOnTop ? t.accentText : t.primaryText)
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(effectiveAlwaysOnTop ? "当前桌面已开启置顶；点击取消当前桌面置顶" : "点击开启当前桌面置顶（与下方分桌面设置同步）")

            // 固定位置锁开关（与当前桌面的「锁位置」复选框 100% 双向同步）
            Button {
                spaceRules.toggleLockOnCurrentSpace()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: effectivePositionLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 11))
                    Text(effectivePositionLocked ? "已锁位置" : "锁位置")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(effectivePositionLocked ? Color.orange : t.controlBg)
                .foregroundColor(effectivePositionLocked ? .white : t.primaryText)
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(effectivePositionLocked ? "当前桌面已锁定位置（无法拖动）；点击解锁" : "点击锁死当前桌面窗口位置，防止误拖动")

            // 主题配色 & 透明度按钮
            Button {
                showThemePopover.toggle()
            } label: {
                Image(systemName: "paintpalette")
                    .font(.system(size: 14))
                    .foregroundColor(theme.selectedPresetID != "native" || theme.windowOpacity < 0.99 ? t.accent : t.secondaryText)
            }
            .buttonStyle(.plain)
            .help("窗口主题（背景 + 文字 + 强调色配套配色与透明度）")
            .popover(isPresented: $showThemePopover, arrowEdge: .bottom) {
                themePopoverContent
            }

            // 更多设置
            Button {
                spaceRules.refreshSpaces()
                showSettingsPopover.toggle()
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundColor(t.secondaryText)
            }
            .buttonStyle(.plain)
            .help("更多选项（所有桌面显示、分桌面规则、隐藏文件、收藏当前目录）")
            .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("更多设置")
                        .font(.headline)

                    Toggle("所有桌面显示", isOn: $followAllSpaces)
                        .font(.system(size: 12))
                        .help("开启后切换 macOS 桌面或全屏应用时，该窗口会在每个桌面自动显示")

                    Toggle("显示隐藏文件（以点开头）", isOn: $drawer.showHiddenFiles)
                        .font(.system(size: 12))

                    Divider()

                    // 分桌面独立开关：正向「置顶」与「锁位置」（与顶部按钮实时同步）
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("各桌面独立设置")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button {
                                spaceRules.refreshSpaces()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("刷新当前桌面列表")
                        }

                        if spaceRules.spaces.isEmpty {
                            Text("未检测到多个桌面")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        } else {
                            HStack(spacing: 6) {
                                Text("桌面")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("置顶")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .frame(width: 44, alignment: .center)
                                Text("锁位置")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .frame(width: 52, alignment: .center)
                            }

                            ForEach(spaceRules.spaces) { sp in
                                HStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        Text(sp.name)
                                            .font(.system(size: 11, weight: sp.isCurrent ? .semibold : .regular))
                                            .lineLimit(1)
                                        if sp.isCurrent {
                                            Text("当前")
                                                .font(.system(size: 9, weight: .medium))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.18))
                                                .foregroundColor(.accentColor)
                                                .cornerRadius(3)
                                        }
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { spaceRules.isTopEnabled(for: sp.id) },
                                        set: { spaceRules.setTopEnabled($0, for: sp.id) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.checkbox)
                                    .frame(width: 44, alignment: .center)

                                    Toggle("", isOn: Binding(
                                        get: { spaceRules.isLockEnabled(for: sp.id) },
                                        set: { spaceRules.setLockEnabled($0, for: sp.id) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.checkbox)
                                    .frame(width: 52, alignment: .center)
                                }
                                .padding(.vertical, 1)
                            }
                        }
                    }

                    Divider()

                    Button {
                        drawer.togglePinCurrentDirectory()
                    } label: {
                        Label(
                            drawer.isCurrentDirectoryPinned ? "取消收藏当前文件夹" : "收藏当前文件夹到侧边栏",
                            systemImage: drawer.isCurrentDirectoryPinned ? "star.slash" : "star"
                        )
                        .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)

                    Button {
                        drawer.revealInFinder(drawer.currentDirectory)
                    } label: {
                        Label("在原生 Finder 中打开此目录", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .frame(width: 268)
            }

            // 搜索按钮 / 展开搜索框
            if showSearchField || !drawer.searchText.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundColor(t.secondaryText)
                    TextField("搜索", text: Binding(
                        get: { drawer.searchText },
                        set: { drawer.searchText = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .foregroundColor(t.primaryText)
                    .font(.system(size: 12))
                    .frame(width: 110)

                    Button {
                        drawer.searchText = ""
                        showSearchField = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(t.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(t.controlBg)
                .cornerRadius(6)
            } else {
                Button {
                    showSearchField = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundColor(t.secondaryText)
                }
                .buttonStyle(.plain)
                .help("筛选当前标签页文件")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(t.chromeBg)
    }

    // MARK: - 分层配套 Theme 弹窗面板
    private var themePopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("窗口主题 Theme")
                    .font(.headline)
                Spacer()
                Button("恢复默认") {
                    theme.applyPreset(WindowThemeSettings.presets[0])
                    theme.appearanceMode = .system
                    theme.autoContrastText = true
                    theme.windowOpacity = 1.0
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }

            if theme.selectedPresetID == "native" {
                Picker("", selection: $theme.appearanceMode) {
                    ForEach(WindowAppearanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // 配套预设主题卡片（同时展示背景色 + 文字色 + 强调色三点）
            VStack(alignment: .leading, spacing: 6) {
                Text("配套主题（背景 + 文字 + 强调色）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) {
                    ForEach(WindowThemeSettings.presets) { preset in
                        let isSelected = (theme.selectedPresetID == preset.id)
                        Button {
                            theme.applyPreset(preset)
                        } label: {
                            HStack(spacing: 5) {
                                ZStack(alignment: .bottomTrailing) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(WindowThemeSettings.color(fromHex: preset.bgHex) ?? .white)
                                        .frame(width: 18, height: 14)
                                        .overlay(
                                            Text("A")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundColor(WindowThemeSettings.color(fromHex: preset.textHex) ?? .primary)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4)
                                                .stroke(Color.primary.opacity(0.22), lineWidth: 0.7)
                                        )
                                    Circle()
                                        .fill(WindowThemeSettings.color(fromHex: preset.accentHex) ?? .accentColor)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 2, y: 2)
                                }
                                Text(preset.name)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(isSelected ? Color.accentColor.opacity(0.18) : Color(NSColor.controlBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                            )
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            // 自定义配色区（背景 + 自动/手动文字 + 强调色）
            VStack(alignment: .leading, spacing: 8) {
                Text("自定义配色")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                HStack {
                    Text("窗口背景色")
                        .font(.system(size: 12))
                    Spacer()
                    ColorPicker("", selection: Binding(
                        get: { theme.customBgColor },
                        set: { theme.updateCustomBg($0) }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }

                HStack {
                    Text("高亮强调色")
                        .font(.system(size: 12))
                    Spacer()
                    ColorPicker("", selection: Binding(
                        get: { theme.customAccentColor },
                        set: { theme.updateCustomAccent($0) }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }

                Toggle("自动匹配高对比度文字色", isOn: $theme.autoContrastText)
                    .font(.system(size: 11))

                if !theme.autoContrastText {
                    HStack {
                        Text("自定义文字色")
                            .font(.system(size: 12))
                        Spacer()
                        ColorPicker("", selection: Binding(
                            get: { theme.customTextColor },
                            set: { theme.updateCustomText($0) }
                        ), supportsOpacity: false)
                        .labelsHidden()
                    }
                }
            }

            Divider()

            // 窗口整体透明度
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("窗口透明度")
                        .font(.system(size: 12))
                    Spacer()
                    Text("\(Int(theme.windowOpacity * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(value: $theme.windowOpacity, in: 0.45...1.0, step: 0.05)
            }
        }
        .padding(14)
        .frame(width: 282)
    }

    // MARK: - 原生 Finder 风格多标签页选项卡栏
    private var finderTabBar: some View {
        HStack(spacing: 0) {
            ForEach(drawer.tabs) { tab in
                let isActive = (tab.id == drawer.activeTabID)
                let isHovered = (hoveredTabID == tab.id)

                HStack(spacing: 4) {
                    if drawer.tabs.count > 1 && isHovered {
                        Button {
                            drawer.closeTab(tab.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(t.secondaryText)
                                .frame(width: 14, height: 14)
                                .background(t.controlBg)
                                .cornerRadius(3)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 14)
                    }

                    Spacer(minLength: 2)

                    Text(tab.title)
                        .font(.system(size: 12, weight: isActive ? .medium : .regular))
                        .foregroundColor(isActive ? t.primaryText : t.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 2)
                    Spacer().frame(width: 14)
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
                .background(isActive ? t.windowBg : t.chromeBg)
                .contentShape(Rectangle())
                .onTapGesture {
                    drawer.selectTab(tab.id)
                }
                .onHover { hovering in
                    hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
                }
                .contextMenu {
                    Button("新建标签页") {
                        drawer.addNewTab(directory: tab.directory)
                    }
                    if drawer.tabs.count > 1 {
                        Button("关闭此标签页") {
                            drawer.closeTab(tab.id)
                        }
                    }
                }

                Rectangle()
                    .fill(t.separator)
                    .frame(width: 1, height: 28)
            }

            Button {
                drawer.addNewTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(t.secondaryText)
                    .frame(width: 30, height: 28)
                    .background(t.chromeBg)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("t", modifiers: .command)
            .help("新建标签页 (⌘T)")
        }
        .frame(height: 28)
        .background(t.chromeBg)
    }

    // MARK: - 文件内容区（四大原生视图）
    @ViewBuilder
    private var fileContentArea: some View {
        if drawer.filteredItems.isEmpty && drawer.viewMode != .column {
            VStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 36))
                    .foregroundColor(t.secondaryText.opacity(0.5))
                Text(drawer.searchText.isEmpty ? "此文件夹为空" : "没有找到匹配的文件")
                    .font(.system(size: 13))
                    .foregroundColor(t.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.windowBg)
        } else {
            switch drawer.viewMode {
            case .icon:
                iconGridView
            case .list:
                listTableView
            case .column:
                columnBrowserView
            case .gallery:
                galleryBrowserView
            }
        }
    }

    // MARK: - 1. 图标视图（支持空白处拖拽蓝框框选 + 点击空白取消选中）
    private var iconGridView: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(drawer.filteredItems) { item in
                        gridItemCard(item)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 360, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture {
                    drawer.clearSelection()
                }
            }
            marqueeOverlayView
        }
        .coordinateSpace(name: "fileAreaSpace")
        .onPreferenceChange(ItemFramePreferenceKey.self) { frames in
            visibleItemFrames = frames
        }
        .gesture(marqueeDragGesture)
        .background(t.windowBg)
    }

    // MARK: - 2. 列表视图（支持空白处拖拽蓝框框选 + 点击空白取消选中）
    private var listTableView: some View {
        VStack(spacing: 0) {
            finderListHeader
            Rectangle().fill(t.separator).frame(height: 1)
            ZStack(alignment: .topLeading) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(drawer.filteredItems.enumerated()), id: \.element.id) { index, item in
                            finderListRow(item, isAlternate: index % 2 == 1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 340, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        drawer.clearSelection()
                    }
                }
                marqueeOverlayView
            }
            .coordinateSpace(name: "fileAreaSpace")
            .onPreferenceChange(ItemFramePreferenceKey.self) { frames in
                visibleItemFrames = frames
            }
            .gesture(marqueeDragGesture)
        }
        .background(t.windowBg)
    }

    @ViewBuilder
    private var marqueeOverlayView: some View {
        if let rect = activeMarqueeRect, rect.width > 2 || rect.height > 2 {
            Rectangle()
                .fill(t.accent.opacity(0.16))
                .overlay(
                    Rectangle()
                        .stroke(t.accent.opacity(0.8), lineWidth: 1)
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        }
    }

    // MARK: - 3. 分栏视图（Columns）
    private var columnBrowserView: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 0) {
                ForEach(Array(drawer.columnLevels.enumerated()), id: \.element.id) { colIdx, level in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(level.items) { item in
                                let isSelected = (level.selectedID == item.id)
                                HStack(spacing: 7) {
                                    Image(nsImage: thumbs.image(for: item.url, size: 32))
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 16, height: 16)
                                    Text(item.name)
                                        .font(.system(size: 12))
                                        .foregroundColor(isSelected ? t.accentText : t.primaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    if item.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(isSelected ? t.accentText.opacity(0.9) : t.secondaryText.opacity(0.7))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(isSelected ? t.accent : Color.clear)
                                .cornerRadius(4)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    handleInstantClick(on: item, columnIndex: colIdx)
                                }
                                .onDrag {
                                    NSItemProvider(object: item.url as NSURL)
                                }
                                .contextMenu {
                                    itemContextMenu(item)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(width: 215)
                    Rectangle().fill(t.separator).frame(width: 1)
                }

                if let item = drawer.selectedItem, !item.isDirectory {
                    filePreviewInspector(item)
                        .frame(width: 240)
                }
            }
        }
        .background(t.windowBg)
    }

    // MARK: - 4. 画廊视图（Gallery）
    private var galleryBrowserView: some View {
        let activeItem = drawer.selectedItem ?? drawer.filteredItems.first
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    t.windowBg
                    if let item = activeItem {
                        VStack(spacing: 10) {
                            Image(nsImage: thumbs.image(for: item.url, size: 420))
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(18)
                                .onTapGesture {
                                    handleInstantClick(on: item)
                                }
                                .onDrag {
                                    NSItemProvider(object: item.url as NSURL)
                                }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let item = activeItem {
                    Rectangle().fill(t.separator).frame(width: 1)
                    filePreviewInspector(item, showThumbnail: false)
                        .frame(width: 200)
                }
            }

            Rectangle().fill(t.separator).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    LazyHStack(spacing: 8) {
                        ForEach(drawer.filteredItems) { item in
                            let isSelected = (activeItem?.id == item.id)
                            VStack(spacing: 3) {
                                Image(nsImage: thumbs.image(for: item.url, size: 100))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 56, height: 56)
                                    .padding(3)
                                    .background(isSelected ? t.accent.opacity(0.2) : Color.clear)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(isSelected ? t.accent : Color.clear, lineWidth: 2)
                                    )
                                    .cornerRadius(6)
                            }
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                handleInstantClick(on: item)
                            }
                            .onDrag {
                                NSItemProvider(object: item.url as NSURL)
                            }
                            .contextMenu {
                                itemContextMenu(item)
                            }
                            .help(item.name)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .frame(height: 82)
                .background(t.chromeBg)
                .onChange(of: drawer.selectedItemID) { newID in
                    if let target = newID {
                        withAnimation(.easeInOut(duration: 0.12)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 右侧文件预览详情栏
    private func filePreviewInspector(_ item: DrawerFileItem, showThumbnail: Bool = true) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if showThumbnail {
                    HStack {
                        Spacer()
                        Image(nsImage: thumbs.image(for: item.url, size: 220))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 160, maxHeight: 160)
                            .cornerRadius(6)
                        Spacer()
                    }
                    .padding(.top, 8)
                }

                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(t.primaryText)
                    .lineLimit(3)

                Text("\(item.kindDescription) - \(item.formattedSize)")
                    .font(.system(size: 11))
                    .foregroundColor(t.secondaryText)

                Rectangle().fill(t.separator).frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    Text("信息")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(t.secondaryText)
                    inspectorRow(label: "修改时间", value: item.formattedDate)
                    inspectorRow(label: "大小", value: item.formattedSize)
                    inspectorRow(label: "种类", value: item.kindDescription)
                }

                Rectangle().fill(t.separator).frame(height: 1)

                HStack(spacing: 8) {
                    Button("快速查看") {
                        drawer.toggleQuickLookForSelected()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("打开") {
                        drawer.openItem(item)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(t.accent)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
        .background(t.chromeBg.opacity(0.65))
    }

    private func inspectorRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(t.secondaryText)
            Spacer()
            Text(value)
                .font(.system(size: 11))
                .foregroundColor(t.primaryText)
                .lineLimit(1)
        }
    }

    // MARK: - 原生 Finder 列表表头
    private var finderListHeader: some View {
        HStack(spacing: 0) {
            columnHeaderButton(.name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            columnDivider
            columnHeaderButton(.modifiedDate, alignment: .leading)
                .frame(width: 132, alignment: .leading)

            columnDivider
            columnHeaderButton(.size, alignment: .trailing)
                .frame(width: 76, alignment: .trailing)

            columnDivider
            columnHeaderButton(.kind, alignment: .leading)
                .frame(width: 106, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(t.windowBg)
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(t.separator.opacity(0.7))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 6)
    }

    private func columnHeaderButton(_ column: FinderSortColumn, alignment: Alignment) -> some View {
        let isSorted = (drawer.sortColumn == column)
        return Button {
            drawer.toggleSort(by: column)
        } label: {
            HStack(spacing: 4) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(column.rawValue)
                    .font(.system(size: 11, weight: isSorted ? .semibold : .regular))
                    .foregroundColor(isSorted ? t.primaryText : t.secondaryText)
                if isSorted {
                    Image(systemName: drawer.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(t.secondaryText)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func finderListRow(_ item: DrawerFileItem, isAlternate: Bool) -> some View {
        let isSelected = drawer.isSelected(item.id)
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: thumbs.image(for: item.url, size: 36))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                Text(item.name)
                    .font(.system(size: 12))
                    .foregroundColor(isSelected ? t.accentText : t.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer().frame(width: 13)
            Text(item.formattedDate)
                .font(.system(size: 11))
                .foregroundColor(isSelected ? t.accentText.opacity(0.9) : t.secondaryText)
                .lineLimit(1)
                .frame(width: 132, alignment: .leading)

            Spacer().frame(width: 13)
            Text(item.formattedSize)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(isSelected ? t.accentText.opacity(0.9) : t.secondaryText)
                .lineLimit(1)
                .frame(width: 76, alignment: .trailing)

            Spacer().frame(width: 13)
            Text(item.kindDescription)
                .font(.system(size: 11))
                .foregroundColor(isSelected ? t.accentText.opacity(0.9) : t.secondaryText)
                .lineLimit(1)
                .frame(width: 106, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(
            ZStack {
                isSelected
                    ? t.accent
                    : (isAlternate ? t.rowAlternateBg : Color.clear)
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ItemFramePreferenceKey.self,
                        value: [item.id: geo.frame(in: .named("fileAreaSpace"))]
                    )
                }
            }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            handleInstantClick(on: item)
        }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            itemContextMenu(item)
        }
    }

    private func gridItemCard(_ item: DrawerFileItem) -> some View {
        let isSelected = drawer.isSelected(item.id)
        return VStack(spacing: 5) {
            Image(nsImage: thumbs.image(for: item.url, size: 112))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)
                .cornerRadius(6)

            Text(item.name)
                .font(.system(size: 11))
                .foregroundColor(isSelected ? t.accentText : t.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(isSelected ? t.accent : Color.clear)
                .cornerRadius(4)
                .frame(height: 30, alignment: .top)
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: ItemFramePreferenceKey.self,
                    value: [item.id: geo.frame(in: .named("fileAreaSpace"))]
                )
            }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            handleInstantClick(on: item)
        }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            itemContextMenu(item)
        }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: DrawerFileItem) -> some View {
        let targets: [DrawerFileItem] = {
            if drawer.isSelected(item.id) && drawer.selectedItems.count > 1 {
                return drawer.selectedItems
            }
            return [item]
        }()
        let count = targets.count
        let suffix = count > 1 ? " (\(count) 项)" : ""

        Button("打开\(suffix)") {
            drawer.openItems(targets)
        }
        Button("快速查看\(suffix) (空格)") {
            if count == 1 {
                drawer.selectItem(item.id)
            }
            QuickLookCoordinator.shared.togglePreview(for: targets.map { $0.url })
        }
        if count == 1 && item.isDirectory {
            Button("在新标签页中打开") {
                drawer.addNewTab(directory: item.url)
            }
        }
        Divider()
        if count == 1 {
            Button("显示简介 (⌘I)") {
                drawer.showFinderGetInfo(item.url)
            }
            Button("重命名...") {
                drawer.renameItem(item)
            }
        }
        Button("复制副本\(suffix)") {
            drawer.duplicateItems(targets)
        }
        Divider()
        Button("拷贝\(suffix) (⌘C)") {
            drawer.copyFilesToPasteboard(targets.map { $0.url })
        }
        Button("拷贝路径名称\(suffix)") {
            drawer.copyPaths(targets.map { $0.url })
        }
        Button("在原生 Finder 中显示\(suffix)") {
            drawer.revealItemsInFinder(targets.map { $0.url })
        }
        Divider()
        Button("移到废纸篓\(suffix) (⌘⌫)") {
            drawer.moveItemsToTrash(targets)
        }
    }

    @ViewBuilder
    private var backgroundContextMenu: some View {
        Button("新建文件夹 (⇧⌘N)") {
            drawer.createNewFolder()
        }
        Button("粘贴项目 (⌘V)") {
            drawer.pasteFilesIntoCurrentDirectory()
        }
        .disabled(!drawer.canPasteFilesFromPasteboard)
        Divider()
        Menu("排序方式") {
            ForEach(FinderSortColumn.allCases) { col in
                Button {
                    drawer.toggleSort(by: col)
                } label: {
                    if drawer.sortColumn == col {
                        Label(col.rawValue, systemImage: "checkmark")
                    } else {
                        Text(col.rawValue)
                    }
                }
            }
            Divider()
            Button(drawer.sortAscending ? "✓ 升序" : "升序") {
                drawer.sortAscending = true
            }
            Button(!drawer.sortAscending ? "✓ 降序" : "降序") {
                drawer.sortAscending = false
            }
        }
        Menu("查看方式") {
            ForEach(FinderViewMode.allCases) { mode in
                Button {
                    drawer.viewMode = mode
                } label: {
                    if drawer.viewMode == mode {
                        Label(mode.rawValue, systemImage: "checkmark")
                    } else {
                        Text(mode.rawValue)
                    }
                }
            }
        }
        Divider()
        Button("刷新当前文件夹") {
            thumbs.clear()
            drawer.reloadActiveTab()
        }
        Button("在原生 Finder 中打开此文件夹") {
            drawer.revealInFinder(drawer.currentDirectory)
        }
    }

    // MARK: - 底部原生路径栏与状态栏
    private var finderStatusBar: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let parts = drawer.breadcrumbComponents
                    ForEach(Array(parts.enumerated()), id: \.element) { idx, part in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8))
                                .foregroundColor(t.secondaryText.opacity(0.6))
                        }
                        Button {
                            drawer.navigate(to: part)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: idx == 0 ? "internaldrive" : "folder.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(t.accent.opacity(0.85))
                                Text(part.lastPathComponent.isEmpty ? "Macintosh HD" : part.lastPathComponent)
                                    .font(.system(size: 11))
                                    .foregroundColor(idx == parts.count - 1 ? t.primaryText : t.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 8)

            let selectedCount = drawer.selectedItemIDs.count
            Text(
                selectedCount > 0
                    ? "已选 \(selectedCount) 项 / 共 \(drawer.filteredItems.count) 个项目 · 空格快速预览"
                    : "\(drawer.filteredItems.count) 个项目 · 空格快速预览"
            )
            .font(.system(size: 11))
            .foregroundColor(t.secondaryText)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(t.chromeBg)
    }
}
