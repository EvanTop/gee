import AppKit

/// 文件收纳：真实移动，不建副本，不覆盖同名文件。
enum FileOps {
    struct MoveRecord {
        let from: URL
        let to: URL
    }

    /// 把外部拖入的文件/文件夹移动到分区目录，返回可撤销的移动记录。
    static func ingest(_ urls: [URL], into directory: URL) -> [MoveRecord] {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

        var records: [MoveRecord] = []
        for url in urls {
            // 已经在目标目录里的就跳过，避免自己拖自己
            if url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
                continue
            }
            let destination = uniqueDestination(for: url.lastPathComponent, in: directory)
            do {
                try fm.moveItem(at: url, to: destination)
                records.append(MoveRecord(from: url, to: destination))
            } catch {
                // 跨卷等情况退回复制 + 删除源（仍然算真实收纳，但保留源文件更安全：只在复制成功后移除）
                if (try? fm.copyItem(at: url, to: destination)) != nil {
                    try? fm.trashItem(at: url, resultingItemURL: nil)
                    records.append(MoveRecord(from: url, to: destination))
                }
            }
        }
        return records
    }

    static func undo(_ records: [MoveRecord]) {
        let fm = FileManager.default
        for record in records.reversed() {
            guard fm.fileExists(atPath: record.to.path) else { continue }
            var target = record.from
            if fm.fileExists(atPath: target.path) {
                target = uniqueDestination(for: record.from.lastPathComponent,
                                           in: record.from.deletingLastPathComponent())
            }
            try? fm.moveItem(at: record.to, to: target)
        }
    }

    static func uniqueDestination(for name: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var destination = directory.appendingPathComponent(name)
        guard fm.fileExists(atPath: destination.path) else { return destination }

        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var index = 2
        while true {
            let candidateName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            destination = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: destination.path) { return destination }
            index += 1
            if index > 999 { return destination }
        }
    }

    /// 读取分区目录内容（不含隐藏文件），按指定方式排列。
    /// preferredOrder 非空时以它为准（拖拽排过序的分区），没列到的文件按原顺序追加。
    static func contents(of directory: URL,
                         sort: ZoneSortMode = .name,
                         ascending: Bool = true,
                         preferredOrder: [String] = []) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .nameKey,
                                      .contentModificationDateKey, .fileSizeKey]
        guard let raw = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        if sort == .manual {
            return ascending ? raw : raw.reversed()
        }

        func name(_ url: URL) -> String { url.lastPathComponent }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
        }
        func size(_ url: URL) -> Int {
            (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        func kind(_ url: URL) -> String {
            let ext = url.pathExtension
            return ext.isEmpty ? "0_folder" : ext.lowercased()
        }

        let sorted: [URL]
        switch sort {
        case .name:
            sorted = raw.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        case .dateModified:
            sorted = raw.sorted { modified($0) < modified($1) }
        case .kind:
            sorted = raw.sorted {
                let l = kind($0), r = kind($1)
                if l == r { return name($0).localizedStandardCompare(name($1)) == .orderedAscending }
                return l.localizedStandardCompare(r) == .orderedAscending
            }
        case .size:
            sorted = raw.sorted {
                let l = size($0), r = size($1)
                if l == r { return name($0).localizedStandardCompare(name($1)) == .orderedAscending }
                return l < r
            }
        case .manual:
            sorted = raw
        }
        // 手动排过的顺序优先，新文件（顺序表里没有）按当前排列方式追加在后面
        if !preferredOrder.isEmpty {
            return ordered(sorted, by: preferredOrder)
        }
        return ascending ? sorted : sorted.reversed()
    }

    /// 按保存的顺序名列表重排；顺序表里已不存在的名字自动忽略
    static func ordered(_ urls: [URL], by names: [String]) -> [URL] {
        guard !names.isEmpty else { return urls }
        var buckets: [String: URL] = [:]
        for url in urls { buckets[url.lastPathComponent] = url }
        var result: [URL] = []
        var used = Set<String>()
        result.reserveCapacity(urls.count)
        for name in names {
            if let url = buckets[name] {
                result.append(url)
                used.insert(name)
            }
        }
        for url in urls where !used.contains(url.lastPathComponent) {
            result.append(url)
        }
        return result
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openDirectory(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// 文件图标：直接用系统真实图标，视觉立刻成立。
    static func icon(for url: URL, size: CGFloat) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: size, height: size)
        return image
    }
}

/// 手动排序结果：分区目录 → 文件名顺序，存 ~/Library/Application Support/Gee/order.json
enum ItemOrder {
    private static var cache: [String: [String]]?

    private static let fileURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Gee", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("order.json")
    }()

    private static func all() -> [String: [String]] {
        if let cache { return cache }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data)
        else {
            cache = [:]
            return [:]
        }
        cache = decoded
        return decoded
    }

    private static func save(_ value: [String: [String]]) {
        cache = value
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func order(for directory: URL) -> [String] {
        all()[directory.standardizedFileURL.path] ?? []
    }

    static func setOrder(_ names: [String], for directory: URL) {
        var value = all()
        value[directory.standardizedFileURL.path] = names
        save(value)
    }
}
