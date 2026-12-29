import AppKit

/// 所有分区窗口的生命周期与交互编排。
final class ZoneController: NSObject {

    private let store = ZoneStore.shared
    private var windows: [UUID: ZoneWindow] = [:]
    private var views: [UUID: ZoneContentView] = [:]
    private var undoStack: [[FileOps.MoveRecord]] = []
    private var refreshTimer: Timer?
    private var directoryStamps: [UUID: Date] = [:]
    private(set) var isHidden = false
    private static let globalOpacityKey = "Gee.globalOpacity"
    static let opacityRange: ClosedRange<Double> = 0.15...1.0

    override init() {
        super.init()
        syncAll()
        startWatching()
    }

    // MARK: - 同步

    func syncAll() {
        let existing = Set(store.zones.map(\.id))

        // 移除已删除的分区
        for (id, window) in windows where !existing.contains(id) {
            window.orderOut(nil)
            window.close()
            windows[id] = nil
            views[id] = nil
            directoryStamps[id] = nil
        }

        for zone in store.zones {
            if let window = windows[zone.id], let view = views[zone.id] {
                view.update(zone: zone)
                let frame = ScreenGeometry.appKitFrame(
                    forTopOrigin: NSPoint(x: zone.x, y: zone.y),
                    size: NSSize(width: zone.width, height: zone.height))
                if window.frame != frame {
                    window.setFrame(frame, display: true)
                }
                applyAlpha(to: window, zone: zone)
            } else {
                let view = ZoneContentView(zone: zone)
                view.delegate = self
                let window = ZoneWindow(zone: zone, contentView: view)
                applyAlpha(to: window, zone: zone)
                window.orderFront(nil)
                windows[zone.id] = window
                views[zone.id] = view
                directoryStamps[zone.id] = directoryStamp(of: zone.directory)
            }
        }
    }

    // MARK: - 目录监听（轮询 modification date，够轻）

    private func startWatching() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 1.6, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func directoryStamp(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private func tick() {
        for zone in store.zones {
            let stamp = directoryStamp(of: zone.directory)
            if directoryStamps[zone.id] != stamp {
                directoryStamps[zone.id] = stamp
                views[zone.id]?.reloadItems()
            }
            views[zone.id]?.refreshAppearance()
        }
    }

    // MARK: - 透明度

    var globalOpacity: Double {
        get {
            let stored = UserDefaults.standard.object(forKey: Self.globalOpacityKey) as? Double
            return min(max(stored ?? 1.0, Self.opacityRange.lowerBound), 1.0)
        }
        set {
            let clamped = min(max(newValue, Self.opacityRange.lowerBound), 1.0)
            UserDefaults.standard.set(clamped, forKey: Self.globalOpacityKey)
            applyAllAlpha()
        }
    }

    private func applyAlpha(to window: NSWindow, zone: Zone) {
        let target = zone.hidden || isHidden ? 0.0 : Double(zone.effectiveOpacity) * globalOpacity
        window.alphaValue = CGFloat(target)
    }

    func applyAppearanceMode() {
        AppAppearance.apply(DefaultSettings.appearanceMode)
        WallpaperSampler.invalidate()
        for view in views.values { view.refreshAppearance() }
    }

    func applyCornerRadius() {
        for view in views.values { view.refreshAppearance() }
    }

    func applyAllAlpha() {
        for zone in store.zones {
            guard let window = windows[zone.id] else { continue }
            applyAlpha(to: window, zone: zone)
        }
    }

    func setOpacity(_ opacity: Double?, for zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.opacity = opacity.map { min(max($0, Self.opacityRange.lowerBound), 1.0) }
        store.upsert(zone)
        if let window = windows[zoneID] {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                applyAlpha(to: window, zone: zone)
            }
        }
    }

    // MARK: - 操作

    @discardableResult
    func createZone(named name: String = "新分区", tier: ZoneTier = .sand) -> Zone? {
        guard let zone = store.createZone(named: name, tier: tier) else { return nil }
        syncAll()
        return zone
    }

    func setTier(_ tier: ZoneTier, for zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.tier = tier
        store.upsert(zone)
        views[zoneID]?.update(zone: zone)
        store.save()
    }

    func setColumns(_ columns: Int, for zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.columns = max(Metrics.minColumns, min(Metrics.maxColumns, columns))
        store.upsert(zone)
        views[zoneID]?.update(zone: zone)
    }

    var rootDirectory: URL { store.root }
    var isDefaultRoot: Bool { store.isUsingDefaultRoot }

    /// 设定收纳根目录（只影响之后新建的分区，已有分区不动）
    func setRoot(_ url: URL?) {
        store.setRoot(url)
    }

    /// 把一个已存在的文件夹直接绑成某个分区的收纳目录
    func bindZone(_ zoneID: UUID, to directory: URL) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.directoryPath = directory.path
        let name = directory.lastPathComponent
        if !name.isEmpty { zone.name = name }
        store.upsert(zone)
        views[zoneID]?.update(zone: zone)
        views[zoneID]?.reloadItems()
    }

    /// 把分区的文件夹整体搬到新位置，并重新绑定（文件随之移动，不复制）
    @discardableResult
    func relocateZone(_ zoneID: UUID, toParent parent: URL) -> Bool {
        guard let zone = store.zones.first(where: { $0.id == zoneID }) else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let target = FileOps.uniqueDestination(for: zone.name, in: parent)
        do {
            try fm.moveItem(at: zone.directory, to: target)
        } catch {
            return false
        }
        var updated = zone
        updated.directoryPath = target.path
        store.upsert(updated)
        views[zoneID]?.update(zone: updated)
        views[zoneID]?.reloadItems()
        return true
    }

    func setSort(mode: ZoneSortMode, ascending: Bool, for zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.sortMode = mode
        zone.sortAscending = ascending
        store.upsert(zone)
        views[zoneID]?.update(zone: zone)
        views[zoneID]?.reloadItems()
    }

    /// 按当前内容量把分区撑到合适尺寸（行数 × 列数），上限为屏幕可视高度 72%
    func fitSizeToContent(_ zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        let count = FileOps.contents(of: zone.directory).count
        let columns = max(Metrics.minColumns, min(Metrics.maxColumns, zone.columns))
        let rows: Int
        if zone.tier.isList {
            rows = max(1, count)
        } else {
            rows = max(1, Int(ceil(Double(count) / Double(columns))))
        }
        let cellHeight: CGFloat = zone.tier.isList
            ? Metrics.listRowHeight
            : Metrics.iconSize + Metrics.iconToName + Metrics.nameHeight
        let chrome = Metrics.padding * 2 + Metrics.titleHeight + Metrics.titleToGrid + 4
        var height = chrome + CGFloat(rows) * cellHeight
        let maxHeight = (NSScreen.main?.visibleFrame.height ?? 800) * 0.72
        height = min(max(height, 140), maxHeight)

        zone.height = Double(height)
        zone.width = Double(max(Double(zone.width), 220))
        store.upsert(zone)
        syncAll()
    }

    func rename(_ zoneID: UUID, to name: String) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        zone.name = trimmed.isEmpty ? zone.name : trimmed
        store.upsert(zone)
        views[zoneID]?.update(zone: zone)
    }

    func toggleHidden(_ zoneID: UUID) {
        guard var zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        zone.hidden.toggle()
        store.upsert(zone)
        syncAll()
    }

    /// 只移除分区，绝不动磁盘上的文件。
    func removeZone(_ zoneID: UUID) {
        guard let zone = store.zones.first(where: { $0.id == zoneID }) else { return }
        let alert = NSAlert()
        alert.messageText = "移除分区「\(zone.name)」？"
        alert.informativeText = "只会移除桌面上的分区，文件夹和里面的文件保持不变。\n\n文件夹位置：\n\(zone.directory.path)"
        alert.addButton(withTitle: "移除分区")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.remove(id: zoneID)
        syncAll()
    }

    func toggleAllHidden() {
        isHidden.toggle()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            for window in windows.values {
                window.animator().alphaValue = isHidden ? 0 : 1
            }
        }
    }

    func persistFrames() {
        for (id, window) in windows {
            guard var zone = store.zones.first(where: { $0.id == id }) else { continue }
            let topOrigin = ScreenGeometry.topOrigin(fromAppKit: window.frame)
            zone.x = topOrigin.x
            zone.y = topOrigin.y
            zone.width = window.frame.width
            zone.height = window.frame.height
            store.upsert(zone)
        }
    }

    func undoLastIngest() {
        guard let records = undoStack.popLast() else {
            NSSound.beep()
            return
        }
        FileOps.undo(records)
        for view in views.values { view.reloadItems() }
    }

    var canUndo: Bool { !undoStack.isEmpty }

    /// 自检：把真实窗口内容渲染成 PNG（不依赖屏幕录制权限）
    @discardableResult
    func snapshotWindows(to directory: URL) -> [URL] {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var outputs: [URL] = []
        for (id, window) in windows {
            guard let content = window.contentView,
                  let view = views[id] else { continue }
            view.prepareForSnapshot()
            content.layoutSubtreeIfNeeded()
            if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    let name = "zone-\(view.zone.name)-\(Int(window.alphaValue * 100)).png"
                    let url = directory.appendingPathComponent(name)
                    try? png.write(to: url)
                    outputs.append(url)
                }
            }
            view.restoreAfterSnapshot()
        }
        return outputs
    }

    func revealRoot() {
        FileOps.openDirectory(store.root)
    }
}

extension ZoneController: ZoneContentViewDelegate {
    func zoneContentDidIngest(_ records: [FileOps.MoveRecord], in view: ZoneContentView) {
        undoStack.append(records)
        if undoStack.count > 20 { undoStack.removeFirst() }
    }

    func zoneContentDidChangeTier(_ view: ZoneContentView, tier: ZoneTier) {
        setTier(tier, for: view.zone.id)
    }

    func zoneContentDidResize(_ view: ZoneContentView, by delta: NSSize) {
        // 预留：拖拽右下角调整尺寸
    }

    func zoneContentDidRequestOpen(_ view: ZoneContentView) {
        FileOps.openDirectory(view.zone.directory)
    }

    /// Delete 键：把选中项移到废纸篓，先明确确认一次（可从废纸篓恢复）
    func zoneContentDidRequestDelete(_ view: ZoneContentView) {
        let urls = view.selectedURLs
        guard !urls.isEmpty else {
            NSSound.beep()
            return
        }
        let alert = NSAlert()
        if urls.count == 1 {
            alert.messageText = "把「\(urls[0].lastPathComponent)」移到废纸篓？"
        } else {
            alert.messageText = "把选中的 \(urls.count) 个项目移到废纸篓？"
        }
        let preview = urls.prefix(6).map { "· " + $0.lastPathComponent }.joined(separator: "\n")
        let more = urls.count > 6 ? "\n…以及另外 \(urls.count - 6) 项" : ""
        alert.informativeText = "这些项目会移到废纸篓，可以在废纸篓里恢复。\n\n\(preview)\(more)"
        alert.addButton(withTitle: "移到废纸篓")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var trashed = 0
        var failed: [String] = []
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                trashed += 1
            } catch {
                failed.append(url.lastPathComponent)
            }
        }
        if trashed > 0 {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if !failed.isEmpty {
            let report = NSAlert()
            report.messageText = "有 \(failed.count) 个项目没能移到废纸篓"
            report.informativeText = failed.prefix(6).joined(separator: "\n")
            report.addButton(withTitle: "好")
            report.runModal()
        }
        view.reloadItems()
    }

    /// 分区内拖拽排过序：把该分区的排列方式切到「手动」，避免下次刷新又被打回原样
    func zoneContentDidReorder(_ view: ZoneContentView) {
        guard var zone = store.zones.first(where: { $0.id == view.zone.id }) else { return }
        guard zone.sortMode != .manual else { return }
        zone.sortMode = .manual
        store.upsert(zone)
        views[zone.id]?.update(zone: zone)
    }

    func zoneContentDidFinishResize(_ view: ZoneContentView, size: NSSize) {
        guard var zone = store.zones.first(where: { $0.id == view.zone.id }) else { return }
        zone.width = Double(size.width)
        zone.height = Double(size.height)
        if let window = windows[zone.id] {
            let topOrigin = ScreenGeometry.topOrigin(fromAppKit: window.frame)
            zone.x = topOrigin.x
            zone.y = topOrigin.y
        }
        store.upsert(zone)
    }

    func zoneContentDidRequestMenu(_ view: ZoneContentView, at point: NSPoint) {
        let zone = view.zone
        let menu = NSMenu()

        let newFolderItem = NSMenuItem(title: "新建文件夹", action: #selector(menuNewFolder(_:)), keyEquivalent: "")
        newFolderItem.target = self
        newFolderItem.representedObject = zone.id
        menu.addItem(newFolderItem)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "在 Finder 中打开", action: #selector(menuOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = zone.id
        menu.addItem(openItem)

        let revealItem = NSMenuItem(title: "在 Finder 中显示分区文件夹", action: #selector(menuReveal(_:)), keyEquivalent: "")
        revealItem.target = self
        revealItem.representedObject = zone.id
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let tierMenu = NSMenu()
        for tier in ZoneTier.allCases {
            let item = NSMenuItem(title: "\(tier.displayName) — \(tier.detail)",
                                  action: #selector(menuTier(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["zone": zone.id.uuidString, "tier": tier.rawValue]
            item.state = zone.tier == tier ? .on : .off
            tierMenu.addItem(item)
        }
        let tierParent = NSMenuItem(title: "分区档位", action: nil, keyEquivalent: "")
        tierParent.submenu = tierMenu
        menu.addItem(tierParent)

        let sortMenu = NSMenu()
        let (currentMode, currentAscending) = zone.effectiveSort
        for mode in ZoneSortMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(menuSort(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["zone": zone.id.uuidString,
                                      "mode": mode.rawValue,
                                      "ascending": currentAscending]
            item.state = currentMode == mode ? .on : .off
            sortMenu.addItem(item)
        }
        sortMenu.addItem(.separator())
        for ascending in [true, false] {
            let item = NSMenuItem(title: currentMode.ascendingLabel(ascending),
                                  action: #selector(menuSort(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["zone": zone.id.uuidString,
                                      "mode": currentMode.rawValue,
                                      "ascending": ascending]
            item.state = currentAscending == ascending ? .on : .off
            sortMenu.addItem(item)
        }
        let sortParent = NSMenuItem(title: "排列方式", action: nil, keyEquivalent: "")
        sortParent.submenu = sortMenu
        menu.addItem(sortParent)
        menu.addItem(.separator())

        let opacityMenu = NSMenu()
        let presets: [(String, Double?)] = [
            ("跟随全局（默认）", nil),
            ("不透明度 100%", 1.0),
            ("不透明度 80%", 0.8),
            ("不透明度 60%", 0.6),
            ("不透明度 40%", 0.4),
            ("不透明度 25%", 0.25)
        ]
        for (title, value) in presets {
            let item = NSMenuItem(title: title, action: #selector(menuOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["zone": zone.id.uuidString, "value": value as Any]
            let current = zone.opacity
            if value == nil {
                item.state = current == nil ? .on : .off
            } else {
                item.state = (current != nil && abs((current ?? -1) - value!) < 0.001) ? .on : .off
            }
            opacityMenu.addItem(item)
        }
        let opacityParent = NSMenuItem(title: "此分区不透明度", action: nil, keyEquivalent: "")
        opacityParent.submenu = opacityMenu
        menu.addItem(opacityParent)

        let bindItem = NSMenuItem(title: "指定文件夹…", action: #selector(menuBindFolder(_:)), keyEquivalent: "")
        bindItem.target = self
        bindItem.representedObject = zone.id
        menu.addItem(bindItem)

        let relocateItem = NSMenuItem(title: "移动文件夹到…", action: #selector(menuRelocate(_:)), keyEquivalent: "")
        relocateItem.target = self
        relocateItem.representedObject = zone.id
        menu.addItem(relocateItem)

        menu.addItem(.separator())

        let fitItem = NSMenuItem(title: "按内容调整尺寸", action: #selector(menuFitSize(_:)), keyEquivalent: "")
        fitItem.target = self
        fitItem.representedObject = zone.id
        menu.addItem(fitItem)

        let columnMenu = NSMenu()
        for columns in Metrics.minColumns...Metrics.maxColumns {
            let item = NSMenuItem(title: "\(columns) 列", action: #selector(menuColumns(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["zone": zone.id.uuidString, "columns": columns]
            item.state = zone.columns == columns ? .on : .off
            columnMenu.addItem(item)
        }
        let columnParent = NSMenuItem(title: "图标列数", action: nil, keyEquivalent: "")
        columnParent.submenu = columnMenu
        menu.addItem(columnParent)

        menu.addItem(.separator())

        let renameItem = NSMenuItem(title: "重命名分区…", action: #selector(menuRename(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = zone.id
        menu.addItem(renameItem)

        let hideItem = NSMenuItem(title: zone.hidden ? "显示分区" : "隐藏分区",
                                  action: #selector(menuToggleHidden(_:)), keyEquivalent: "")
        hideItem.target = self
        hideItem.representedObject = zone.id
        menu.addItem(hideItem)

        if canUndo {
            let undoItem = NSMenuItem(title: "撤销上次收纳", action: #selector(menuUndo(_:)), keyEquivalent: "")
            undoItem.target = self
            menu.addItem(undoItem)
        }

        menu.addItem(.separator())

        let removeItem = NSMenuItem(title: "移除分区（文件保留）", action: #selector(menuRemove(_:)), keyEquivalent: "")
        removeItem.target = self
        removeItem.representedObject = zone.id
        menu.addItem(removeItem)

        menu.popUp(positioning: nil, at: point, in: view)
    }

    @objc private func menuNewFolder(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let zone = store.zones.first(where: { $0.id == id }) else { return }
        let base = "未命名文件夹"
        var target = zone.directory.appendingPathComponent(base, isDirectory: true)
        var index = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = zone.directory.appendingPathComponent("\(base) \(index)", isDirectory: true)
            index += 1
        }
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            directoryStamps[id] = directoryStamp(of: zone.directory)
            views[id]?.reloadItems()
            NSWorkspace.shared.selectFile(target.path, inFileViewerRootedAtPath: zone.directory.path)
        } catch {
            NSSound.beep()
        }
    }

    @objc private func menuOpen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let zone = store.zones.first(where: { $0.id == id }) else { return }
        FileOps.openDirectory(zone.directory)
    }

    @objc private func menuReveal(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let zone = store.zones.first(where: { $0.id == id }) else { return }
        FileOps.reveal(zone.directory)
    }

    @objc private func menuTier(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? [String: String],
              let idString = payload["zone"], let id = UUID(uuidString: idString),
              let tierString = payload["tier"], let tier = ZoneTier(rawValue: tierString) else { return }
        setTier(tier, for: id)
    }

    @objc private func menuColumns(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? [String: Any],
              let idString = payload["zone"] as? String,
              let id = UUID(uuidString: idString),
              let columns = payload["columns"] as? Int else { return }
        setColumns(columns, for: id)
    }

    @objc private func menuBindFolder(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "绑为收纳目录"
        panel.message = "选一个已存在的文件夹，分区会直接显示并收纳到它里面"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        bindZone(id, to: url)
    }

    @objc private func menuRelocate(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let zone = store.zones.first(where: { $0.id == id }) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "移动到这里"
        panel.message = "「\(zone.name)」文件夹会整体移动到所选位置，分区自动跟随"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !relocateZone(id, toParent: url) {
            let alert = NSAlert()
            alert.messageText = "移动失败"
            alert.informativeText = "可能是目标位置不可写，或跨越了只读卷。文件夹仍留在原处。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    @objc private func menuSort(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? [String: Any],
              let idString = payload["zone"] as? String,
              let id = UUID(uuidString: idString),
              let modeString = payload["mode"] as? String,
              let mode = ZoneSortMode(rawValue: modeString),
              let ascending = payload["ascending"] as? Bool else { return }
        setSort(mode: mode, ascending: ascending, for: id)
    }

    @objc private func menuFitSize(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        fitSizeToContent(id)
    }

    @objc private func menuOpacity(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? [String: Any],
              let idString = payload["zone"] as? String,
              let id = UUID(uuidString: idString) else { return }
        let value = payload["value"] as? Double
        setOpacity(value, for: id)
    }

    @objc private func menuRename(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let zone = store.zones.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "重命名分区"
        alert.informativeText = "只改桌面上的显示名，文件夹名不变。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = zone.name
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            rename(id, to: field.stringValue)
        }
    }

    @objc private func menuToggleHidden(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        toggleHidden(id)
    }

    @objc private func menuUndo(_ sender: NSMenuItem) {
        undoLastIngest()
    }

    @objc private func menuRemove(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        removeZone(id)
    }

    // MARK: - 拖动吸附

    /// 拖动时的边缘吸附：与其它分区对齐，或贴着分区 / 屏幕边缘留出设定间距
    func zoneContent(_ view: ZoneContentView, snappedOrigin origin: NSPoint, size: NSSize) -> NSPoint {
        let gap = DefaultSettings.zoneGap
        let threshold: CGFloat = 10
        let others = windows
            .filter { $0.key != view.zone.id }
            .map { $0.value.frame }

        var bestX = origin.x
        var bestXDelta = threshold
        var bestY = origin.y
        var bestYDelta = threshold

        func considerX(_ candidate: CGFloat) {
            let delta = abs(candidate - origin.x)
            if delta < bestXDelta { bestXDelta = delta; bestX = candidate }
        }
        func considerY(_ candidate: CGFloat) {
            let delta = abs(candidate - origin.y)
            if delta < bestYDelta { bestYDelta = delta; bestY = candidate }
        }

        for frame in others {
            // 左右对齐
            considerX(frame.minX)
            considerX(frame.maxX - size.width)
            // 贴着放，留出间距
            considerX(frame.maxX + gap)
            considerX(frame.minX - gap - size.width)
            // 上下对齐
            considerY(frame.minY)
            considerY(frame.maxY - size.height)
            considerY(frame.maxY + gap)
            considerY(frame.minY - gap - size.height)
        }

        // 屏幕边缘：留出同样间距
        let screen = NSScreen.screens.first { $0.frame.intersects(NSRect(origin: origin, size: size)) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            considerX(visible.minX + gap)
            considerX(visible.maxX - gap - size.width)
            considerY(visible.minY + gap)
            considerY(visible.maxY - gap - size.height)
        }

        return NSPoint(x: bestX, y: bestY)
    }

    /// 拖动结束：把当前窗口位置写回配置
    func zoneContentDidFinishMove(_ view: ZoneContentView) {
        guard let window = windows[view.zone.id],
              var zone = store.zones.first(where: { $0.id == view.zone.id }) else { return }
        let topOrigin = ScreenGeometry.topOrigin(fromAppKit: window.frame)
        zone.x = topOrigin.x
        zone.y = topOrigin.y
        zone.width = window.frame.width
        zone.height = window.frame.height
        store.upsert(zone)
    }
}
