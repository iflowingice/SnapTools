import AppKit
import Foundation

struct SidebarEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let url: URL
    let symbolName: String
    let isSmartFolder: Bool
    let isCloud: Bool
}

struct NativeSidebarData {
    var favorites: [SidebarEntry]
    var icloud: [SidebarEntry]
    var locations: [SidebarEntry]
}

enum NativeSidebarLoader {
    static func load() -> NativeSidebarData {
        let favorites = loadFavoriteItems()
        let icloud = loadICloudItems()
        let locations = loadLocationItems()
        return NativeSidebarData(favorites: favorites, icloud: icloud, locations: locations)
    }

    private static func loadFavoriteItems() -> [SidebarEntry] {
        let baseDir = NSHomeDirectory() + "/Library/Application Support/com.apple.sharedfilelist"
        let candidates = [
            "com.apple.LSSharedFileList.FavoriteItems.sfl4",
            "com.apple.LSSharedFileList.FavoriteItems.sfl3",
            "com.apple.LSSharedFileList.FavoriteItems.sfl2"
        ]

        var result: [SidebarEntry] = []
        let fm = FileManager.default

        for fileName in candidates {
            let path = "\(baseDir)/\(fileName)"
            guard fm.fileExists(atPath: path),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                continue
            }

            if let root = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? [String: Any],
               let items = root["items"] as? [[String: Any]] {
                for item in items {
                    guard let bm = item["Bookmark"] as? Data else { continue }
                    var stale = false
                    guard let url = try? URL(
                        resolvingBookmarkData: bm,
                        options: [.withoutUI, .withoutMounting],
                        relativeTo: nil,
                        bookmarkDataIsStale: &stale
                    ) else { continue }

                    guard fm.fileExists(atPath: url.path) else { continue }
                    let isSmart = (url.pathExtension.lowercased() == "savedsearch")
                    var displayName = fm.displayName(atPath: url.path)
                    if isSmart && displayName.hasSuffix(".savedSearch") {
                        displayName = String(displayName.dropLast(".savedSearch".count))
                    }
                    let icon = symbolForFavorite(url: url, isSmartFolder: isSmart)
                    let entry = SidebarEntry(
                        id: "fav:\(url.path)",
                        title: displayName,
                        url: url,
                        symbolName: icon,
                        isSmartFolder: isSmart,
                        isCloud: false
                    )
                    if !result.contains(where: { $0.id == entry.id }) {
                        result.append(entry)
                    }
                }
                if !result.isEmpty {
                    return result
                }
            }
        }

        // 兜底默认项
        return fallbackFavorites()
    }

    private static func fallbackFavorites() -> [SidebarEntry] {
        let fm = FileManager.default
        var list: [SidebarEntry] = []
        let home = URL(fileURLWithPath: NSHomeDirectory())
        list.append(SidebarEntry(id: "fav:\(home.path)", title: home.lastPathComponent, url: home, symbolName: "house", isSmartFolder: false, isCloud: false))
        if let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first {
            list.append(SidebarEntry(id: "fav:\(desktop.path)", title: fm.displayName(atPath: desktop.path), url: desktop, symbolName: "menubar.dock.rectangle", isSmartFolder: false, isCloud: false))
        }
        if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            list.append(SidebarEntry(id: "fav:\(downloads.path)", title: fm.displayName(atPath: downloads.path), url: downloads, symbolName: "arrow.down.circle", isSmartFolder: false, isCloud: false))
        }
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            list.append(SidebarEntry(id: "fav:\(docs.path)", title: fm.displayName(atPath: docs.path), url: docs, symbolName: "doc", isSmartFolder: false, isCloud: false))
        }
        if let pics = fm.urls(for: .picturesDirectory, in: .userDomainMask).first {
            list.append(SidebarEntry(id: "fav:\(pics.path)", title: fm.displayName(atPath: pics.path), url: pics, symbolName: "photo", isSmartFolder: false, isCloud: false))
        }
        return list
    }

    private static func loadICloudItems() -> [SidebarEntry] {
        let fm = FileManager.default
        var list: [SidebarEntry] = []
        let icloudPath = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"
        if fm.fileExists(atPath: icloudPath) {
            let url = URL(fileURLWithPath: icloudPath)
            list.append(SidebarEntry(
                id: "icloud:\(url.path)",
                title: "iCloud 云盘",
                url: url,
                symbolName: "icloud",
                isSmartFolder: false,
                isCloud: true
            ))
        }
        return list
    }

    private static func loadLocationItems() -> [SidebarEntry] {
        let fm = FileManager.default
        var list: [SidebarEntry] = []

        // 读取 CloudStorage（如 Google Drive、OneDrive、Dropbox 等）
        let cloudStorageDir = URL(fileURLWithPath: NSHomeDirectory() + "/Library/CloudStorage")
        if let urls = try? fm.contentsOfDirectory(at: cloudStorageDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let raw = url.lastPathComponent
                if raw.contains("iCloud") { continue }
                let friendly: String
                if raw.hasPrefix("GoogleDrive") {
                    friendly = "Google Drive"
                } else if raw.hasPrefix("OneDrive") {
                    friendly = "OneDrive"
                } else if raw.hasPrefix("Dropbox") {
                    friendly = "Dropbox"
                } else {
                    friendly = fm.displayName(atPath: url.path)
                }
                list.append(SidebarEntry(
                    id: "loc:\(url.path)",
                    title: friendly,
                    url: url,
                    symbolName: "externaldrive.badge.icloud",
                    isSmartFolder: false,
                    isCloud: true
                ))
            }
        }

        // 读取外接磁盘 /Volumes（跳过隐藏卷与根目录软链）
        let volumesDir = URL(fileURLWithPath: "/Volumes")
        if let urls = try? fm.contentsOfDirectory(at: volumesDir, includingPropertiesForKeys: [.isVolumeKey], options: [.skipsHiddenFiles]) {
            for url in urls {
                let resolved = url.resolvingSymlinksInPath()
                if resolved.path == "/" { continue }
                list.append(SidebarEntry(
                    id: "vol:\(url.path)",
                    title: fm.displayName(atPath: url.path),
                    url: url,
                    symbolName: "externaldrive",
                    isSmartFolder: false,
                    isCloud: false
                ))
            }
        }

        return list
    }

    private static func symbolForFavorite(url: URL, isSmartFolder: Bool) -> String {
        if isSmartFolder { return "gearshape" }
        let path = url.standardizedFileURL.path
        let home = NSHomeDirectory()
        if path == home { return "house" }
        if path == "/Applications" { return "app.badge" }
        if path == "/Library" || path == "\(home)/Library" { return "building.columns" }
        if path == "\(home)/Desktop" { return "menubar.dock.rectangle" }
        if path == "\(home)/Downloads" { return "arrow.down.circle" }
        if path == "\(home)/Documents" { return "doc" }
        if path == "\(home)/Pictures" { return "photo" }
        if path == "\(home)/Movies" { return "film" }
        if path == "\(home)/Music" { return "music.note" }
        return "folder"
    }

    // MARK: - 解析智能文件夹（.savedSearch）并通过 mdfind 实时获取匹配文件
    static func querySmartFolder(at url: URL) -> [URL] {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let rawQuery = plist["RawQuery"] as? String,
              !rawQuery.isEmpty else {
            return []
        }

        var args: [String] = []
        if let criteria = plist["SearchCriteria"] as? [String: Any],
           let scopes = criteria["FXScopeArrayOfPaths"] as? [String] {
            for scope in scopes {
                if scope == "kMDQueryScopeHome" {
                    args.append(contentsOf: ["-onlyin", NSHomeDirectory()])
                } else if scope.hasPrefix("/") {
                    args.append(contentsOf: ["-onlyin", scope])
                }
            }
        }
        args.append(rawQuery)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let text = String(data: outData, encoding: .utf8) else { return [] }
            let fm = FileManager.default
            return text
                .split(separator: "\n")
                .prefix(400)
                .map { String($0) }
                .filter { fm.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
        } catch {
            return []
        }
    }
}
