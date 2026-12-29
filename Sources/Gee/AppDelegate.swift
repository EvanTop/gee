import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var controller: ZoneController?
    private var statusItem: NSStatusItem?
    private var settingsPanel: SettingsPanelController?
    private var aboutPanel: AboutPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 系统是浅色时也能整体切成深色
        AppAppearance.apply(DefaultSettings.appearanceMode)

        let controller = ZoneController()
        self.controller = controller

        // 首次运行：直接给一块分区，让用户马上看懂它是干什么的
        if ZoneStore.shared.zones.isEmpty {
            _ = controller.createZone(named: "今日", tier: DefaultSettings.tier)
        }

        buildStatusItem()

        // 启动后静默检查一次更新（内部按 6 小时节流，不干扰启动）
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            UpdateChecker.shared.checkAutomaticallyIfNeeded()
        }

        // app 被移动过时，把开机自启动的登记路径更新到当前位置
        LaunchAtLogin.refreshIfNeeded()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenConfigurationChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot"),
           CommandLine.arguments.count > index + 1 {
            let dir = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                let files = controller.snapshotWindows(to: dir)
                for file in files { print("snapshot: \(file.path)") }
                NSApp.terminate(nil)
            }
        }

        if let index = CommandLine.arguments.firstIndex(of: "--render-settings"),
           CommandLine.arguments.count > index + 1 {
            let dir = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.openSettings()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let content = self?.settingsPanel?.window?.contentView {
                        content.layoutSubtreeIfNeeded()
                        if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                            content.cacheDisplay(in: content.bounds, to: rep)
                            if let png = rep.representation(using: .png, properties: [:]) {
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                try? png.write(to: dir.appendingPathComponent("settings-panel.png"))
                                print("settings snapshot ok")
                            }
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        if let index = CommandLine.arguments.firstIndex(of: "--render-about"),
           CommandLine.arguments.count > index + 1 {
            let dir = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.showAbout()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let content = self?.aboutPanel?.window?.contentView {
                        content.layoutSubtreeIfNeeded()
                        if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                            content.cacheDisplay(in: content.bounds, to: rep)
                            if let png = rep.representation(using: .png, properties: [:]) {
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                try? png.write(to: dir.appendingPathComponent("about-panel.png"))
                                print("about snapshot ok")
                            }
                        }
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        if CommandLine.arguments.contains("--open-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.openSettings()
            }
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(appearanceChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.persistFrames()
    }

    @objc private func screenConfigurationChanged() {
        WallpaperSampler.invalidate()
        controller?.syncAll()
    }

    @objc private func appearanceChanged() {
        if DefaultSettings.appearanceMode == .auto {
            AppAppearance.apply(.auto)
        }
        WallpaperSampler.invalidate()
        controller?.syncAll()
    }

    // MARK: - 菜单栏

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            let image = NSImage(systemSymbolName: "square.on.square.dashed",
                                accessibilityDescription: "Gee")?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Gee · 桌面分区"
        }
        item.menu = buildMenu()
        statusItem = item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let newItem = NSMenuItem(title: "新建分区", action: #selector(createZone), keyEquivalent: "n")
        newItem.target = self
        menu.addItem(newItem)

        let hideItem = NSMenuItem(title: "显示 / 隐藏所有分区",
                                  action: #selector(toggleAll), keyEquivalent: "d")
        hideItem.keyEquivalentModifierMask = [.command, .shift]
        hideItem.target = self
        menu.addItem(hideItem)

        let undoItem = NSMenuItem(title: "撤销上次收纳", action: #selector(undo), keyEquivalent: "z")
        undoItem.target = self
        menu.addItem(undoItem)

        menu.addItem(.separator())

        let tierMenu = NSMenu()
        for tier in ZoneTier.allCases {
            let item = NSMenuItem(title: "\(tier.displayName) — \(tier.detail)",
                                  action: #selector(pickDefaultTier(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tier.rawValue
            item.state = tier == DefaultSettings.tier ? .on : .off
            tierMenu.addItem(item)
        }
        let tierParent = NSMenuItem(title: "新分区默认档位", action: nil, keyEquivalent: "")
        tierParent.submenu = tierMenu
        menu.addItem(tierParent)

        let rootItem = NSMenuItem(title: "打开收纳根目录", action: #selector(openRoot), keyEquivalent: "")
        rootItem.target = self
        menu.addItem(rootItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: "关于 Gee", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "退出 Gee", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func createZone() {
        guard let controller else { return }
        let alert = NSAlert()
        alert.messageText = "新建分区"
        alert.informativeText = "会在 ~/Desktop/Gee/ 下建一个同名文件夹，拖进去的文件真实移动到这个文件夹里。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "分区名称，例如：项目、发票、待归档"
        alert.accessoryView = field
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            _ = controller.createZone(named: field.stringValue, tier: DefaultSettings.tier)
        }
    }

    @objc private func toggleAll() {
        controller?.toggleAllHidden()
    }

    @objc private func undo() {
        controller?.undoLastIngest()
    }

    @objc private func pickDefaultTier(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let tier = ZoneTier(rawValue: raw) else { return }
        DefaultSettings.tier = tier
        statusItem?.menu = buildMenu()
    }

    @objc private func openRoot() {
        controller?.revealRoot()
    }

    @objc private func openSettings() {
        guard let controller else { return }
        if settingsPanel == nil {
            settingsPanel = SettingsPanelController(zoneController: controller)
        }
        settingsPanel?.present()
    }

    @objc private func showAbout() {
        if aboutPanel == nil {
            aboutPanel = AboutPanelController()
        }
        aboutPanel?.present()
    }

    @objc private func quit() {
        controller?.persistFrames()
        NSApp.terminate(nil)
    }
}
