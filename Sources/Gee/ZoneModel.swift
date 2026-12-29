import AppKit

/// 分区内的排列方式
enum ZoneSortMode: String, Codable, CaseIterable {
    case name
    case dateModified
    case kind
    case size
    case manual

    var displayName: String {
        switch self {
        case .name: return "按名称"
        case .dateModified: return "按修改日期"
        case .kind: return "按类型"
        case .size: return "按大小"
        case .manual: return "保持原顺序"
        }
    }

    func ascendingLabel(_ ascending: Bool) -> String {
        switch self {
        case .name, .kind:
            return ascending ? "升序 A → Z" : "降序 Z → A"
        case .dateModified:
            return ascending ? "旧 → 新" : "新 → 旧"
        case .size:
            return ascending ? "小 → 大" : "大 → 小"
        case .manual:
            return ascending ? "文件系统顺序" : "文件系统顺序（反向）"
        }
    }
}

/// 一个桌面分区：绑定一个真实文件夹，拖入即真实移动。
struct Zone: Codable, Identifiable {
    var id: UUID
    var name: String
    var directoryPath: String
    var x: Double
    var y: Double          // 以「距屏幕顶部」记录，避免多屏坐标混淆
    var width: Double
    var height: Double
    var tier: ZoneTier
    var columns: Int
    var hidden: Bool
    /// 单块不透明度（1.0 = 按档位原样显示）。缺失时按 1.0 处理，兼容旧配置。
    var opacity: Double?
    /// 排列方式，缺失时按名称升序
    var sortMode: ZoneSortMode?
    var sortAscending: Bool?

    var effectiveSort: (mode: ZoneSortMode, ascending: Bool) {
        (sortMode ?? .name, sortAscending ?? true)
    }

    /// 实际使用的单块不透明度
    var effectiveOpacity: CGFloat { CGFloat(opacity ?? 1.0) }

    var directory: URL { URL(fileURLWithPath: directoryPath) }

    var frameInScreenCoords: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }

    static func make(name: String, directory: URL, x: Double, y: Double,
                     width: Double = 460, height: Double = 340,
                     tier: ZoneTier = .sand, columns: Int = 5) -> Zone {
        Zone(id: UUID(), name: name, directoryPath: directory.path,
             x: x, y: y, width: width, height: height,
             tier: tier, columns: columns, hidden: false, opacity: nil,
             sortMode: .name, sortAscending: true)
    }
}

final class ZoneStore {
    static let shared = ZoneStore()

    private(set) var zones: [Zone] = []
    private static let rootKey = "Gee.rootPath"
    private let fileURL: URL
    private let workDirectory: URL

    /// 出厂默认收纳位置：~/Desktop/Gee
    static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/Gee", isDirectory: true)
    }

    private init() {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Gee", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        fileURL = appSupport.appendingPathComponent("zones.json")

        workDirectory = appSupport
        load()
    }

    /// 当前收纳根目录（可自定义）
    var root: URL {
        if let path = UserDefaults.standard.string(forKey: Self.rootKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return Self.defaultRoot
    }

    var isUsingDefaultRoot: Bool {
        (UserDefaults.standard.string(forKey: Self.rootKey) ?? "").isEmpty
    }

    /// 设置收纳根目录，传 nil 恢复默认
    func setRoot(_ url: URL?) {
        if let url {
            UserDefaults.standard.set(url.path, forKey: Self.rootKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.rootKey)
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Zone].self, from: data)
        else {
            zones = []
            return
        }
        zones = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(zones) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func upsert(_ zone: Zone) {
        if let index = zones.firstIndex(where: { $0.id == zone.id }) {
            zones[index] = zone
        } else {
            zones.append(zone)
        }
        save()
    }

    func remove(id: UUID) {
        zones.removeAll { $0.id == id }
        save()
    }

    /// 在收纳根目录下建一个真实子文件夹，并同步创建一个分区。
    @discardableResult
    func createZone(named name: String, tier: ZoneTier = .sand) -> Zone? {
        let fm = FileManager.default
        let base = root
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)

        var candidate = name.isEmpty ? "未命名分区" : name
        var dir = base.appendingPathComponent(candidate, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: dir.path) {
            candidate = "\(name) \(suffix)"
            dir = base.appendingPathComponent(candidate, isDirectory: true)
            suffix += 1
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        // 找一块桌面空闲位置：按已有分区数量铺排
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let screenHeight = NSScreen.main?.frame.height ?? 900
        let perRow = max(1, Int(screen.width / 430))
        let index = zones.count
        let col = index % perRow
        let row = index / perRow
        let originX = screen.minX + 60 + Double(col) * 430
        let originTop = Double(row) * 320 + 90

        let zone = Zone.make(name: candidate, directory: dir,
                             x: originX, y: originTop,
                             tier: tier, columns: 5)
        zones.append(zone)
        save()
        return zone
    }
}

/// 壁纸亮度采样：决定分区用深字还是浅字。
enum WallpaperSampler {
    private static var cache: [String: Bool] = [:]

    /// 离屏渲染时强制指定明暗（生产路径为 nil）
    static var forceLight: Bool?

    static func isLightBackground(near screenPoint: NSPoint) -> Bool {
        if let forceLight { return forceLight }
        let screen = NSScreen.screens.first { $0.frame.contains(screenPoint) } ?? NSScreen.main
        guard let screen else { return false }
        let key = screen.localizedName + "|" + screen.frame.debugDescription
        if let cached = cache[key] { return cached }

        let result = sample(screen: screen)
        cache[key] = result
        return result
    }

    static func invalidate() { cache.removeAll() }

    private static func sample(screen: NSScreen) -> Bool {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            // 拿不到壁纸时按系统外观判断
            let appearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return appearance == .aqua
        }

        // 缩到 16x16 取平均亮度，足够判断明暗
        let size = 16
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(data: &pixels, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

        var total: Double = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]) / 255
            let g = Double(pixels[index + 1]) / 255
            let b = Double(pixels[index + 2]) / 255
            total += 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        let average = total / Double(size * size)
        return average > 0.55
    }
}
