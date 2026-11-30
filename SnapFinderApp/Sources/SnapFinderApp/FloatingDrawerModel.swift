import AppKit
import Foundation
import QuickLookThumbnailing

enum FinderViewMode: String, CaseIterable, Identifiable {
    case icon = "图标"
    case list = "列表"
    case column = "分栏"
    case gallery = "画廊"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .icon: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .column: return "rectangle.split.3x1"
        case .gallery: return "squares.below.rectangle"
        }
    }
}

enum FinderSortColumn: String, CaseIterable, Identifiable {
    case name = "名称"
    case modifiedDate = "修改日期"
    case size = "大小"
    case kind = "种类"

    var id: String { rawValue }
}

struct DrawerFileItem: Identifiable, Hashable {
    let id: URL
    let url: URL
    let name: String
    let isDirectory: Bool
    let fileSize: Int64
    let modifiedDate: Date?
    let kindDescription: String

    var formattedSize: String {
        if isDirectory { return "--" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    var formattedDate: String {
        guard let date = modifiedDate else { return "--" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "今天 HH:mm"
        } else if Calendar.current.isDateInYesterday(date) {
            formatter.dateFormat = "昨天 HH:mm"
        } else {
            formatter.dateFormat = "yyyy/MM/dd HH:mm"
        }
        return formatter.string(from: date)
    }
}

struct ColumnLevel: Identifiable {
    let id: URL
    let directory: URL
    var items: [DrawerFileItem]
    var selectedID: URL?
}

struct FinderTab: Identifiable, Equatable {
    let id: UUID
    var directory: URL
    var backStack: [URL]
    var forwardStack: [URL]
    var searchText: String

    var title: String {
        if directory.pathExtension.lowercased() == "savedsearch" {
            let raw = directory.lastPathComponent
            return raw.hasSuffix(".savedSearch") ? String(raw.dropLast(".savedSearch".count)) : raw
        }
        let name = FileManager.default.displayName(atPath: directory.path)
        return name.isEmpty ? "/" : name
    }

    init(directory: URL) {
        self.id = UUID()
        self.directory = directory
        self.backStack = []
        self.forwardStack = []
        self.searchText = ""
    }
}

final class ThumbnailCache: ObservableObject {
    private struct CacheKey: Hashable {
        let url: URL
        let bucket: Int
    }

    @Published private var cache: [CacheKey: NSImage] = [:]
    private var inFlight: Set<CacheKey> = []

    func image(for url: URL, size: CGFloat = 96) -> NSImage {
        let bucket = size <= 48 ? 48 : (size <= 160 ? 140 : 512)
        let key = CacheKey(url: url, bucket: bucket)
        if let cached = cache[key] {
            return cached
        }
        if !inFlight.contains(key) {
            inFlight.insert(key)
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            let reqSize = CGFloat(bucket)
            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: CGSize(width: reqSize, height: reqSize),
                scale: scale,
                representationTypes: .thumbnail
            )
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
                DispatchQueue.main.async {
                    self?.inFlight.remove(key)
                    if let cgImage = rep?.cgImage {
                        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: reqSize, height: reqSize))
                        self?.cache[key] = nsImage
                    }
                }
            }
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    func clear() {
        cache.removeAll()
        inFlight.removeAll()
    }
}

final class FloatingDrawerModel: ObservableObject {
    @Published var tabs: [FinderTab] = []
    @Published var activeTabID: UUID = UUID()
    @Published var items: [DrawerFileItem] = []
    @Published var selectedItemID: URL? = nil
    @Published var selectedItemIDs: Set<URL> = []
    @Published var columnLevels: [ColumnLevel] = []

    private var selectionAnchorID: URL? = nil

    @Published var viewMode: FinderViewMode = .list {
        didSet {
            UserDefaults.standard.set(viewMode.rawValue, forKey: viewModeKey)
            if viewMode == .column {
                rebuildColumnsFromActiveDir()
            } else if viewMode == .gallery && selectedItemID == nil {
                selectedItemID = filteredItems.first?.id
            }
        }
    }
    @Published var showHiddenFiles: Bool = false {
        didSet { reloadActiveTab() }
    }
    @Published var sortColumn: FinderSortColumn = .name {
        didSet {
            UserDefaults.standard.set(sortColumn.rawValue, forKey: sortColKey)
            reloadActiveTab()
        }
    }
    @Published var sortAscending: Bool = true {
        didSet {
            UserDefaults.standard.set(sortAscending, forKey: sortAscKey)
            reloadActiveTab()
        }
    }
    @Published var showSidebar: Bool = true
    @Published var pinnedFolders: [URL] = []
    @Published var nativeSidebar: NativeSidebarData = NativeSidebarData(favorites: [], icloud: [], locations: [])

    private let pinnedKey = "snapfinder.pinnedFolders"
    private let savedTabsKey = "snapfinder.savedTabs"
    private let sortColKey = "snapfinder.sortColumn"
    private let sortAscKey = "snapfinder.sortAscending"
    private let viewModeKey = "snapfinder.viewMode"
    private var isReady = false

    init() {
        let fm = FileManager.default
        let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? desktop

        // 优先初始化 tabs，避免任何属性 didSet 访问空 tabs
        if let savedTabPaths = UserDefaults.standard.stringArray(forKey: savedTabsKey) {
            let validTabs = savedTabPaths
                .filter { fm.fileExists(atPath: $0) }
                .map { FinderTab(directory: URL(fileURLWithPath: $0)) }
            if !validTabs.isEmpty {
                self.tabs = validTabs
                self.activeTabID = validTabs[0].id
            }
        }
        if self.tabs.isEmpty {
            let t1 = FinderTab(directory: downloads)
            let t2 = FinderTab(directory: desktop)
            self.tabs = [t1, t2]
            self.activeTabID = t1.id
        }

        if let savedMode = UserDefaults.standard.string(forKey: viewModeKey),
           let parsedMode = FinderViewMode(rawValue: savedMode) {
            self.viewMode = parsedMode
        }
        if let savedCol = UserDefaults.standard.string(forKey: sortColKey),
           let parsed = FinderSortColumn(rawValue: savedCol) {
            self.sortColumn = parsed
        }
        if UserDefaults.standard.object(forKey: sortAscKey) != nil {
            self.sortAscending = UserDefaults.standard.bool(forKey: sortAscKey)
        }

        if let savedPinned = UserDefaults.standard.stringArray(forKey: pinnedKey) {
            self.pinnedFolders = savedPinned
                .filter { fm.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
        }

        isReady = true
        refreshNativeSidebar()
        reloadActiveTab()
    }

    func refreshNativeSidebar() {
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = NativeSidebarLoader.load()
            DispatchQueue.main.async {
                self.nativeSidebar = loaded
            }
        }
    }

    var activeTabIndex: Int? {
        tabs.firstIndex { $0.id == activeTabID }
    }

    var activeTab: FinderTab {
        if let idx = activeTabIndex {
            return tabs[idx]
        }
        return tabs[0]
    }

    var currentDirectory: URL {
        activeTab.directory
    }

    var canGoBack: Bool {
        !activeTab.backStack.isEmpty
    }

    var canGoForward: Bool {
        !activeTab.forwardStack.isEmpty
    }

    var searchText: String {
        get { activeTab.searchText }
        set {
            guard let idx = activeTabIndex else { return }
            tabs[idx].searchText = newValue
        }
    }

    var filteredItems: [DrawerFileItem] {
        let trimmed = activeTab.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var selectedItem: DrawerFileItem? {
        guard let id = selectedItemID else { return nil }
        if let found = items.first(where: { $0.id == id }) {
            return found
        }
        for col in columnLevels {
            if let found = col.items.first(where: { $0.id == id }) {
                return found
            }
        }
        return nil
    }

    var selectedItems: [DrawerFileItem] {
        guard !selectedItemIDs.isEmpty else {
            if let single = selectedItem { return [single] }
            return []
        }
        let ordered = filteredItems.filter { selectedItemIDs.contains($0.id) }
        if !ordered.isEmpty { return ordered }
        var fallback: [DrawerFileItem] = []
        for col in columnLevels {
            for item in col.items where selectedItemIDs.contains(item.id) {
                fallback.append(item)
            }
        }
        return fallback
    }

    func isSelected(_ id: URL) -> Bool {
        selectedItemIDs.contains(id) || selectedItemID == id
    }

    var quickShortcuts: [(title: String, icon: String, url: URL)] {
        let fm = FileManager.default
        var list: [(String, String, URL)] = []
        if let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first {
            list.append(("桌面", "menubar.dock.rectangle", desktop))
        }
        if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            list.append(("下载", "arrow.down.circle", downloads))
        }
        if let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            list.append(("文稿", "doc.text", documents))
        }
        if let pictures = fm.urls(for: .picturesDirectory, in: .userDomainMask).first {
            list.append(("图片", "photo", pictures))
        }
        let apps = URL(fileURLWithPath: "/Applications")
        if fm.fileExists(atPath: apps.path) {
            list.append(("应用程序", "square.grid.2x2", apps))
        }
        list.append(("主目录", "house", URL(fileURLWithPath: NSHomeDirectory())))
        return list
    }

    var isCurrentDirectoryPinned: Bool {
        pinnedFolders.contains(currentDirectory)
    }

    var breadcrumbComponents: [URL] {
        var result: [URL] = []
        var cur = currentDirectory.standardizedFileURL
        while result.count < 64 {
            result.insert(cur, at: 0)
            if cur.path == "/" || cur.path.isEmpty { break }
            let parent = cur.deletingLastPathComponent().standardizedFileURL
            if parent.path == cur.path { break }
            cur = parent
        }
        return result
    }

    // MARK: - 秒级多选、框选与键盘导航
    func selectItem(_ id: URL?) {
        if let id = id {
            selectedItemID = id
            selectedItemIDs = [id]
            selectionAnchorID = id
            QuickLookCoordinator.shared.updateIfVisible(for: [id])
        } else {
            clearSelection()
        }
    }

    func clearSelection() {
        if selectedItemID != nil || !selectedItemIDs.isEmpty {
            selectedItemID = nil
            selectedItemIDs.removeAll()
            selectionAnchorID = nil
        }
    }

    func selectAll() {
        let allIDs = filteredItems.map { $0.id }
        guard !allIDs.isEmpty else { return }
        selectedItemIDs = Set(allIDs)
        selectedItemID = allIDs.first
        selectionAnchorID = allIDs.first
    }

    func handleSelectionClick(on id: URL, commandPressed: Bool, shiftPressed: Bool) {
        let list = filteredItems
        if shiftPressed,
           let anchor = selectionAnchorID ?? selectedItemID,
           let startIdx = list.firstIndex(where: { $0.id == anchor }),
           let endIdx = list.firstIndex(where: { $0.id == id }) {
            let low = min(startIdx, endIdx)
            let high = max(startIdx, endIdx)
            let rangeIDs = Set(list[low...high].map { $0.id })
            if commandPressed {
                selectedItemIDs.formUnion(rangeIDs)
            } else {
                selectedItemIDs = rangeIDs
            }
            selectedItemID = id
        } else if commandPressed {
            if selectedItemIDs.contains(id) {
                selectedItemIDs.remove(id)
                if selectedItemID == id {
                    selectedItemID = selectedItemIDs.first
                }
            } else {
                selectedItemIDs.insert(id)
                selectedItemID = id
                selectionAnchorID = id
            }
        } else {
            selectedItemIDs = [id]
            selectedItemID = id
            selectionAnchorID = id
        }

        let previewList = selectedItems.map { $0.url }
        QuickLookCoordinator.shared.updateIfVisible(for: previewList)
    }

    func applyMarqueeSelection(_ ids: Set<URL>, baseSelection: Set<URL>, additive: Bool) {
        let next = additive ? baseSelection.union(ids) : ids
        if next != selectedItemIDs {
            selectedItemIDs = next
            if let firstOrdered = filteredItems.first(where: { next.contains($0.id) }) {
                selectedItemID = firstOrdered.id
                selectionAnchorID = firstOrdered.id
            } else {
                selectedItemID = nil
            }
        }
    }

    func moveSelection(by delta: Int) {
        let list: [DrawerFileItem]
        if viewMode == .column, let lastCol = columnLevels.last, !lastCol.items.isEmpty {
            list = lastCol.items
        } else {
            list = filteredItems
        }
        guard !list.isEmpty else { return }

        let targetItem: DrawerFileItem
        if let currentID = selectedItemID,
           let idx = list.firstIndex(where: { $0.id == currentID }) {
            let nextIdx = max(0, min(list.count - 1, idx + delta))
            targetItem = list[nextIdx]
        } else {
            targetItem = delta >= 0 ? list[0] : list[list.count - 1]
        }

        if viewMode == .column, !columnLevels.isEmpty {
            let colIdx = columnLevels.count - 1
            selectInColumn(columnIndex: colIdx, item: targetItem)
        } else {
            selectItem(targetItem.id)
        }
    }

    func openSelectedItem() {
        let list = selectedItems
        if list.count > 1 {
            openItems(list)
        } else if let item = list.first {
            openItem(item)
        }
    }

    func toggleQuickLookForSelected() {
        let urls = selectedItems.map { $0.url }
        QuickLookCoordinator.shared.togglePreview(for: urls)
    }

    // MARK: - 分栏视图操作
    func selectInColumn(columnIndex: Int, item: DrawerFileItem) {
        guard columnIndex >= 0 && columnIndex < columnLevels.count else { return }
        columnLevels[columnIndex].selectedID = item.id
        selectItem(item.id)

        // 截断右侧更深层级的列
        if columnLevels.count > columnIndex + 1 {
            columnLevels.removeSubrange((columnIndex + 1)...)
        }

        if item.isDirectory {
            let includeHidden = showHiddenFiles
            let col = sortColumn
            let asc = sortAscending
            let targetDir = item.url
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = self.loadDirectorySync(dir: targetDir, includeHidden: includeHidden, col: col, asc: asc)
                DispatchQueue.main.async {
                    guard columnIndex < self.columnLevels.count,
                          self.columnLevels[columnIndex].selectedID == targetDir else { return }
                    let newLevel = ColumnLevel(id: targetDir, directory: targetDir, items: loaded, selectedID: nil)
                    if self.columnLevels.count > columnIndex + 1 {
                        self.columnLevels.removeSubrange((columnIndex + 1)...)
                    }
                    self.columnLevels.append(newLevel)
                }
            }
        }
    }

    private func rebuildColumnsFromActiveDir() {
        let dir = currentDirectory
        let rootLevel = ColumnLevel(id: dir, directory: dir, items: items, selectedID: selectedItemID)
        columnLevels = [rootLevel]
    }

    // MARK: - 标签页管理
    func selectTab(_ id: UUID) {
        guard activeTabID != id, tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        clearSelection()
        reloadActiveTab()
    }

    func addNewTab(directory: URL? = nil) {
        let targetDir = directory ?? currentDirectory
        let newTab = FinderTab(directory: targetDir)
        tabs.append(newTab)
        activeTabID = newTab.id
        clearSelection()
        persistTabs()
        reloadActiveTab()
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closingActive = (id == activeTabID)
        tabs.remove(at: idx)
        if closingActive {
            let nextIdx = min(idx, tabs.count - 1)
            activeTabID = tabs[nextIdx].id
            clearSelection()
            reloadActiveTab()
        }
        persistTabs()
    }

    func closeActiveTab() {
        closeTab(activeTabID)
    }

    // MARK: - 导航与历史
    func navigate(to url: URL) {
        let isSmart = (url.pathExtension.lowercased() == "savedsearch")
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        guard exists && (isDir.boolValue || isSmart) else {
            return
        }
        guard let idx = activeTabIndex else { return }
        if tabs[idx].directory != url {
            tabs[idx].backStack.append(tabs[idx].directory)
            tabs[idx].forwardStack.removeAll()
            tabs[idx].directory = url
            tabs[idx].searchText = ""
            clearSelection()
            persistTabs()
        }
        reloadActiveTab()
    }

    func goBack() {
        guard let idx = activeTabIndex, let prev = tabs[idx].backStack.popLast() else { return }
        tabs[idx].forwardStack.append(tabs[idx].directory)
        tabs[idx].directory = prev
        clearSelection()
        persistTabs()
        reloadActiveTab()
    }

    func goForward() {
        guard let idx = activeTabIndex, let next = tabs[idx].forwardStack.popLast() else { return }
        tabs[idx].backStack.append(tabs[idx].directory)
        tabs[idx].directory = next
        clearSelection()
        persistTabs()
        reloadActiveTab()
    }

    func toggleSort(by column: FinderSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = (column == .name || column == .kind)
        }
    }

    func chooseFolderViaPanel(andPin: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = andPin ? "添加到收藏" : "打开此文件夹"
        panel.directoryURL = currentDirectory
        if panel.runModal() == .OK, let url = panel.url {
            if andPin && !pinnedFolders.contains(url) {
                pinnedFolders.append(url)
                UserDefaults.standard.set(pinnedFolders.map { $0.path }, forKey: pinnedKey)
            }
            navigate(to: url)
        }
    }

    func togglePinCurrentDirectory() {
        if let idx = pinnedFolders.firstIndex(of: currentDirectory) {
            pinnedFolders.remove(at: idx)
        } else {
            pinnedFolders.append(currentDirectory)
        }
        UserDefaults.standard.set(pinnedFolders.map { $0.path }, forKey: pinnedKey)
    }

    func removePinned(_ url: URL) {
        pinnedFolders.removeAll { $0 == url }
        UserDefaults.standard.set(pinnedFolders.map { $0.path }, forKey: pinnedKey)
    }

    func reloadActiveTab() {
        guard isReady, !tabs.isEmpty else { return }
        let dir = currentDirectory
        let includeHidden = showHiddenFiles
        let col = sortColumn
        let asc = sortAscending
        let targetTabID = activeTabID

        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = self.loadDirectorySync(dir: dir, includeHidden: includeHidden, col: col, asc: asc)
            DispatchQueue.main.async {
                if self.activeTabID == targetTabID {
                    self.items = loaded
                    if self.viewMode == .column {
                        self.rebuildColumnsFromActiveDir()
                    } else if self.viewMode == .gallery && self.selectedItemID == nil {
                        self.selectedItemID = loaded.first?.id
                    }
                }
            }
        }
    }

    private func loadDirectorySync(
        dir: URL,
        includeHidden: Bool,
        col: FinderSortColumn,
        asc: Bool
    ) -> [DrawerFileItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .localizedTypeDescriptionKey
        ]

        let urls: [URL]
        if dir.pathExtension.lowercased() == "savedsearch" {
            urls = NativeSidebarLoader.querySmartFolder(at: dir)
        } else {
            let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
            guard let dirURLs = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: keys,
                options: options
            ) else {
                return []
            }
            urls = dirURLs
        }

        return urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let size = Int64(values?.fileSize ?? 0)
            let kind = values?.localizedTypeDescription ?? (isDir ? "文件夹" : "文稿")
            return DrawerFileItem(
                id: url,
                url: url,
                name: url.lastPathComponent,
                isDirectory: isDir,
                fileSize: size,
                modifiedDate: values?.contentModificationDate,
                kindDescription: kind
            )
        }
        .sorted { lhs, rhs in
            let result: Bool
            switch col {
            case .name:
                result = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .modifiedDate:
                let d1 = lhs.modifiedDate ?? .distantPast
                let d2 = rhs.modifiedDate ?? .distantPast
                if d1 != d2 {
                    result = d1 < d2
                } else {
                    result = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            case .size:
                if lhs.fileSize != rhs.fileSize {
                    result = lhs.fileSize < rhs.fileSize
                } else {
                    result = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            case .kind:
                let cmp = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
                if cmp != .orderedSame {
                    result = cmp == .orderedAscending
                } else {
                    result = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }
            return asc ? result : !result
        }
    }

    func openItem(_ item: DrawerFileItem) {
        if item.isDirectory {
            navigate(to: item.url)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func openItems(_ targets: [DrawerFileItem]) {
        guard !targets.isEmpty else { return }
        if targets.count == 1 {
            openItem(targets[0])
            return
        }
        for item in targets {
            if item.isDirectory {
                addNewTab(directory: item.url)
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealItemsInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
    }

    func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map { $0.path }.joined(separator: "\n"), forType: .string)
    }

    // MARK: - 原生 Finder 风格文件操作（支持单选与批量多选）
    func copyFileToPasteboard(_ url: URL) {
        copyFilesToPasteboard([url])
    }

    func copyFilesToPasteboard(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
    }

    var canPasteFilesFromPasteboard: Bool {
        let pb = NSPasteboard.general
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return !(urls?.isEmpty ?? true) && currentDirectory.pathExtension.lowercased() != "savedsearch"
    }

    func pasteFilesIntoCurrentDirectory() {
        guard currentDirectory.pathExtension.lowercased() != "savedsearch" else { return }
        let pb = NSPasteboard.general
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }

        let fm = FileManager.default
        let targetDir = currentDirectory
        for src in urls {
            let dest = uniqueDestinationURL(in: targetDir, baseName: src.deletingPathExtension().lastPathComponent, ext: src.pathExtension)
            try? fm.copyItem(at: src, to: dest)
        }
        reloadActiveTab()
    }

    func createNewFolder() {
        guard currentDirectory.pathExtension.lowercased() != "savedsearch" else { return }
        let alert = NSAlert()
        alert.messageText = "新建文件夹"
        alert.informativeText = "请输入新文件夹的名称："
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = "未命名文件夹"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            let rawName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawName.isEmpty else { return }
            let dest = uniqueDestinationURL(in: currentDirectory, baseName: rawName, ext: "")
            do {
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false, attributes: nil)
                reloadActiveTab()
                selectedItemID = dest
            } catch {
                NSSound.beep()
            }
        }
    }

    func renameItem(_ item: DrawerFileItem) {
        let alert = NSAlert()
        alert.messageText = "重命名"
        alert.informativeText = "请输入新的名称："
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = item.name
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        if alert.runModal() == .alertFirstButtonReturn {
            let newName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty, newName != item.name, !newName.contains("/") else { return }
            let dest = item.url.deletingLastPathComponent().appendingPathComponent(newName)
            do {
                try FileManager.default.moveItem(at: item.url, to: dest)
                selectedItemID = dest
                reloadActiveTab()
            } catch {
                NSSound.beep()
            }
        }
    }

    func duplicateItem(_ item: DrawerFileItem) {
        duplicateItems([item])
    }

    func duplicateItems(_ targets: [DrawerFileItem]) {
        guard !targets.isEmpty else { return }
        var created: Set<URL> = []
        for item in targets {
            let parent = item.url.deletingLastPathComponent()
            let base = item.isDirectory ? item.url.lastPathComponent : item.url.deletingPathExtension().lastPathComponent
            let ext = item.isDirectory ? "" : item.url.pathExtension
            let dest = uniqueDestinationURL(in: parent, baseName: "\(base) 副本", ext: ext)
            if (try? FileManager.default.copyItem(at: item.url, to: dest)) != nil {
                created.insert(dest)
            }
        }
        if !created.isEmpty {
            selectedItemIDs = created
            selectedItemID = created.first
            reloadActiveTab()
        }
    }

    func moveToTrash(_ item: DrawerFileItem) {
        moveItemsToTrash([item])
    }

    func moveItemsToTrash(_ targets: [DrawerFileItem]) {
        guard !targets.isEmpty else { return }
        var removedAny = false
        for item in targets {
            var resultingURL: NSURL?
            if (try? FileManager.default.trashItem(at: item.url, resultingItemURL: &resultingURL)) != nil {
                selectedItemIDs.remove(item.id)
                if selectedItemID == item.id {
                    selectedItemID = nil
                }
                removedAny = true
            }
        }
        if removedAny {
            if selectedItemIDs.isEmpty {
                QuickLookCoordinator.shared.closeIfVisible()
            }
            reloadActiveTab()
        } else {
            NSSound.beep()
        }
    }

    func showFinderGetInfo(_ url: URL) {
        let escapedPath = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Finder"
            open information window of (POSIX file "\(escapedPath)" as alias)
            activate
        end tell
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            try? process.run()
        }
    }

    private func uniqueDestinationURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        let makeName: (Int) -> String = { idx in
            let suffix = idx == 0 ? "" : " \(idx + 1)"
            return ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
        }
        var index = 0
        while index < 999 {
            let candidate = directory.appendingPathComponent(makeName(index))
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
        return directory.appendingPathComponent(makeName(Int(Date().timeIntervalSince1970)))
    }

    private func persistTabs() {
        let paths = tabs.map { $0.directory.path }
        UserDefaults.standard.set(paths, forKey: savedTabsKey)
    }
}
