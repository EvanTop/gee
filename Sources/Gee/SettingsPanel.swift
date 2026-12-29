import AppKit

/// 设置面板：分区底色、不透明度、圆角、新分区默认档位、收纳位置。
final class SettingsPanelController: NSWindowController {

    private let zoneController: ZoneController

    private let appearanceSegment = NSSegmentedControl()
    private let opacitySlider = NSSlider()
    private let opacityValueLabel = NSTextField(labelWithString: "")
    private let strengthSlider = NSSlider()
    private let strengthValueLabel = NSTextField(labelWithString: "")
    private let strengthRow = NSStackView()
    private let cornerSlider = NSSlider()
    private let cornerValueLabel = NSTextField(labelWithString: "")
    private let tierPopUp = NSPopUpButton()
    private let gapSlider = NSSlider()
    private let gapValueLabel = NSTextField(labelWithString: "")
    private let hideSwitch = NSSwitch()
    private let launchSwitch = NSSwitch()
    private let rootPathLabel = NSTextField(labelWithString: "")
    private let resetRootButton = NSButton()

    private let versionValueLabel = NSTextField(labelWithString: "")
    private let updateStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let updateButton = NSButton()
    private let repoButton = NSButton()
    private var updateObserver: NSObjectProtocol?

    private let panelWidth: CGFloat = 424

    init(zoneController: ZoneController) {
        self.zoneController = zoneController

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 424, height: 610),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Gee 设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        // 只保留左侧关闭按钮，最小化与缩放按钮不显示
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        super.init(window: window)
        buildContent()
        refresh()

        updateObserver = NotificationCenter.default.addObserver(
            forName: UpdateChecker.stateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshUpdateState()
        }
    }

    deinit {
        if let updateObserver {
            NotificationCenter.default.removeObserver(updateObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 界面

    private func buildContent() {
        guard let window else { return }

        let blur = NSVisualEffectView()
        blur.material = .underWindowBackground
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 13
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        window.contentView = blur

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: blur.topAnchor, constant: 40),
            stack.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: blur.bottomAnchor, constant: -20)
        ])

        // ---- 外观 ----
        stack.addArrangedSubview(groupTitle("外观"))
        stack.setCustomSpacing(10, after: stack.arrangedSubviews.last!)

        // 分区底色
        appearanceSegment.segmentCount = AppearanceMode.allCases.count
        for (index, mode) in AppearanceMode.allCases.enumerated() {
            appearanceSegment.setLabel(mode.segmentTitle, forSegment: index)
                appearanceSegment.setWidth(mode == .auto ? 76 : 52, forSegment: index)
        }
        appearanceSegment.controlSize = .small
        appearanceSegment.trackingMode = .selectOne
        appearanceSegment.target = self
        appearanceSegment.action = #selector(appearanceChanged(_:))
        stack.addArrangedSubview(row(label: "模式", control: appearanceSegment))
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)

        // 底色浓度
        strengthSlider.minValue = DefaultSettings.strengthRange.lowerBound
        strengthSlider.maxValue = DefaultSettings.strengthRange.upperBound
        strengthSlider.doubleValue = Double(DefaultSettings.tintStrength)
        strengthSlider.isContinuous = true
        strengthSlider.target = self
        strengthSlider.action = #selector(strengthChanged(_:))
        strengthSlider.controlSize = .small
        strengthSlider.widthAnchor.constraint(equalToConstant: 150).isActive = true

        strengthValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        strengthValueLabel.textColor = .secondaryLabelColor
        strengthValueLabel.alignment = .right
        strengthValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let strengthControl = NSStackView(views: [strengthSlider, strengthValueLabel])
        strengthControl.orientation = .horizontal
        strengthControl.alignment = .centerY
        strengthControl.spacing = 8

        let strengthLabels = row(label: "底色浓度", control: strengthControl)
        stack.addArrangedSubview(strengthLabels)
        stack.setCustomSpacing(12, after: strengthLabels)

        // 不透明度
        opacitySlider.minValue = ZoneController.opacityRange.lowerBound
        opacitySlider.maxValue = 1.0
        opacitySlider.isContinuous = true
        opacitySlider.target = self
        opacitySlider.action = #selector(opacityChanged(_:))
        opacitySlider.controlSize = .small
        opacitySlider.widthAnchor.constraint(equalToConstant: 150).isActive = true

        opacityValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        opacityValueLabel.textColor = .secondaryLabelColor
        opacityValueLabel.alignment = .right
        opacityValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let opacityControl = NSStackView(views: [opacitySlider, opacityValueLabel])
        opacityControl.orientation = .horizontal
        opacityControl.alignment = .centerY
        opacityControl.spacing = 8
        stack.addArrangedSubview(row(label: "不透明度", control: opacityControl))
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)

        // 四角弧度
        cornerSlider.minValue = DefaultSettings.cornerRange.lowerBound
        cornerSlider.maxValue = DefaultSettings.cornerRange.upperBound
        cornerSlider.doubleValue = Double(DefaultSettings.cornerRadius)
        cornerSlider.isContinuous = true
        cornerSlider.target = self
        cornerSlider.action = #selector(cornerChanged(_:))
        cornerSlider.controlSize = .small
        cornerSlider.widthAnchor.constraint(equalToConstant: 150).isActive = true

        cornerValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        cornerValueLabel.textColor = .secondaryLabelColor
        cornerValueLabel.alignment = .right
        cornerValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let cornerControl = NSStackView(views: [cornerSlider, cornerValueLabel])
        cornerControl.orientation = .horizontal
        cornerControl.alignment = .centerY
        cornerControl.spacing = 8
        stack.addArrangedSubview(row(label: "四角弧度", control: cornerControl))
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(separator())
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        // ---- 分区 ----
        stack.addArrangedSubview(groupTitle("分区"))
        stack.setCustomSpacing(10, after: stack.arrangedSubviews.last!)

        for tier in ZoneTier.allCases {
            tierPopUp.addItem(withTitle: "\(tier.displayName) · \(tier.shortDetail)")
        }
        tierPopUp.target = self
        tierPopUp.action = #selector(tierChanged(_:))
        tierPopUp.controlSize = .small
        tierPopUp.widthAnchor.constraint(equalToConstant: 150).isActive = true
        stack.addArrangedSubview(row(label: "默认档位", control: tierPopUp))
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)

        gapSlider.minValue = DefaultSettings.gapRange.lowerBound
        gapSlider.maxValue = DefaultSettings.gapRange.upperBound
        gapSlider.isContinuous = true
        gapSlider.target = self
        gapSlider.action = #selector(gapChanged(_:))
        gapSlider.controlSize = .small
        gapSlider.widthAnchor.constraint(equalToConstant: 150).isActive = true

        gapValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        gapValueLabel.textColor = .secondaryLabelColor
        gapValueLabel.alignment = .right
        gapValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let gapControl = NSStackView(views: [gapSlider, gapValueLabel])
        gapControl.orientation = .horizontal
        gapControl.alignment = .centerY
        gapControl.spacing = 8
        stack.addArrangedSubview(row(label: "吸附间距", control: gapControl))
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)

        hideSwitch.target = self
        hideSwitch.action = #selector(hideChanged(_:))
        stack.addArrangedSubview(row(label: "隐藏所有分区", control: hideSwitch))
        stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)

        launchSwitch.target = self
        launchSwitch.action = #selector(launchChanged(_:))
        stack.addArrangedSubview(row(label: "开机自启动", control: launchSwitch))
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(separator())
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        // ---- 收纳位置 ----
        stack.addArrangedSubview(groupTitle("收纳位置"))
        stack.setCustomSpacing(10, after: stack.arrangedSubviews.last!)

        rootPathLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        rootPathLabel.textColor = .secondaryLabelColor
        rootPathLabel.lineBreakMode = .byTruncatingMiddle
        stack.addArrangedSubview(rootPathLabel)
        rootPathLabel.widthAnchor.constraint(equalToConstant: panelWidth - 44).isActive = true
        stack.setCustomSpacing(10, after: rootPathLabel)

        let changeButton = NSButton(title: "更改…", target: self, action: #selector(changeRoot))
        changeButton.bezelStyle = .rounded
        changeButton.controlSize = .small

        resetRootButton.title = "恢复默认"
        resetRootButton.target = self
        resetRootButton.action = #selector(resetRoot)
        resetRootButton.bezelStyle = .rounded
        resetRootButton.controlSize = .small

        let openButton = NSButton(title: "打开", target: self, action: #selector(openRoot))
        openButton.bezelStyle = .rounded
        openButton.controlSize = .small

        let buttonRow = NSStackView(views: [changeButton, resetRootButton, openButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8
        stack.addArrangedSubview(buttonRow)
        stack.setCustomSpacing(18, after: buttonRow)

        stack.addArrangedSubview(separator())
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        // ---- 版本更新 ----
        stack.addArrangedSubview(groupTitle("版本更新"))
        stack.setCustomSpacing(10, after: stack.arrangedSubviews.last!)

        versionValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        versionValueLabel.textColor = .secondaryLabelColor
        versionValueLabel.stringValue = UpdateChecker.currentVersionText
        stack.addArrangedSubview(row(label: "当前版本", control: versionValueLabel))
        stack.setCustomSpacing(8, after: stack.arrangedSubviews.last!)

        updateStatusLabel.font = NSFont.systemFont(ofSize: 11.5)
        updateStatusLabel.textColor = .secondaryLabelColor
        updateStatusLabel.maximumNumberOfLines = 2
        updateStatusLabel.isSelectable = false
        updateStatusLabel.preferredMaxLayoutWidth = panelWidth - 44
        updateStatusLabel.widthAnchor.constraint(equalToConstant: panelWidth - 44).isActive = true
        stack.addArrangedSubview(updateStatusLabel)
        stack.setCustomSpacing(10, after: updateStatusLabel)

        updateButton.title = "检查更新"
        updateButton.bezelStyle = .rounded
        updateButton.controlSize = .small
        updateButton.target = self
        updateButton.action = #selector(updateAction)

        repoButton.title = "GitHub 仓库"
        repoButton.bezelStyle = .rounded
        repoButton.controlSize = .small
        repoButton.target = self
        repoButton.action = #selector(openRepository)

        let updateRow = NSStackView(views: [updateButton, repoButton])
        updateRow.orientation = .horizontal
        updateRow.alignment = .centerY
        updateRow.spacing = 8
        stack.addArrangedSubview(updateRow)
    }

    private func groupTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        return label
    }

    private func row(label text: String, control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let row = NSStackView(views: [label, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.widthAnchor.constraint(equalToConstant: panelWidth - 44).isActive = true
        return row
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: panelWidth - 44).isActive = true
        return box
    }

    // MARK: - 数据同步

    func refresh() {
        let opacity = zoneController.globalOpacity
        opacitySlider.doubleValue = opacity
        opacityValueLabel.stringValue = "\(Int((opacity * 100).rounded()))%"

        let mode = DefaultSettings.appearanceMode
        if let index = AppearanceMode.allCases.firstIndex(of: mode) {
            appearanceSegment.selectedSegment = index
        }

        strengthSlider.isEnabled = mode != .auto

        let strength = Double(DefaultSettings.tintStrength)
        strengthSlider.doubleValue = strength
        strengthValueLabel.stringValue = "\(Int((strength * 100).rounded()))%"

        let corner = Double(DefaultSettings.cornerRadius)
        cornerSlider.doubleValue = corner
        cornerValueLabel.stringValue = "\(Int(corner.rounded()))"

        let gap = Double(DefaultSettings.zoneGap)
        gapSlider.doubleValue = gap
        gapValueLabel.stringValue = "\(Int(gap.rounded()))"

        if let index = ZoneTier.allCases.firstIndex(of: DefaultSettings.tier) {
            tierPopUp.selectItem(at: index)
        }

        hideSwitch.state = zoneController.isHidden ? .on : .off
        launchSwitch.state = LaunchAtLogin.isEnabled ? .on : .off
        rootPathLabel.stringValue = zoneController.rootDirectory.path
        resetRootButton.isEnabled = !zoneController.isDefaultRoot
        refreshUpdateState()
    }

    /// 版本更新区：版本号与按钮标题都跟随 UpdateChecker 的状态
    private func refreshUpdateState() {
        versionValueLabel.stringValue = UpdateChecker.currentVersionText

        switch UpdateChecker.shared.state {
        case .idle:
            updateStatusLabel.stringValue = "尚未检查更新"
            updateButton.title = "检查更新"
            updateButton.isEnabled = true

        case .checking:
            updateStatusLabel.stringValue = "正在检查更新…"
            updateButton.title = "检查中…"
            updateButton.isEnabled = false

        case let .upToDate(current):
            updateStatusLabel.stringValue = "已是最新版本（v\(current)）"
            updateButton.title = "检查更新"
            updateButton.isEnabled = true

        case let .available(latest, download, _):
            if download == nil {
                updateStatusLabel.stringValue = "发现新版本 v\(latest)，该版本未附带安装包，可前往 GitHub 下载"
                updateButton.title = "打开发布页"
            } else {
                updateStatusLabel.stringValue = "发现新版本 v\(latest)，可下载安装包并替换当前应用"
                updateButton.title = "下载并更新"
            }
            updateButton.isEnabled = true

        case let .downloading(latest, progress):
            if progress >= 1 {
                updateStatusLabel.stringValue = "正在替换应用，随后会自动重启…"
            } else {
                updateStatusLabel.stringValue = "正在下载 v\(latest) · \(Int((progress * 100).rounded()))%"
            }
            updateButton.title = "更新中…"
            updateButton.isEnabled = false

        case let .ready(latest, _):
            updateStatusLabel.stringValue = "v\(latest) 已下载，点击安装会替换当前 Gee 并重启"
            updateButton.title = "安装并重启"
            updateButton.isEnabled = true

        case let .failed(message):
            updateStatusLabel.stringValue = message
            updateButton.title = "重试"
            updateButton.isEnabled = true
        }

        updateStatusLabel.sizeToFit()
    }

    func present() {
        refresh()
        UpdateChecker.shared.checkAutomaticallyIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - 动作

    @objc private func appearanceChanged(_ sender: NSSegmentedControl) {
        let modes = AppearanceMode.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < modes.count else { return }
        DefaultSettings.appearanceMode = modes[sender.selectedSegment]
        strengthSlider.isEnabled = modes[sender.selectedSegment] != .auto
        zoneController.applyAppearanceMode()
        window?.appearance = NSApp.appearance
        window?.contentView?.needsDisplay = true
    }

    @objc private func opacityChanged(_ sender: NSSlider) {
        zoneController.globalOpacity = sender.doubleValue
        opacityValueLabel.stringValue = "\(Int((sender.doubleValue * 100).rounded()))%"
    }

    @objc private func strengthChanged(_ sender: NSSlider) {
        DefaultSettings.tintStrength = CGFloat(sender.doubleValue)
        strengthValueLabel.stringValue = "\(Int((sender.doubleValue * 100).rounded()))%"
        zoneController.applyAppearanceMode()
    }

    @objc private func cornerChanged(_ sender: NSSlider) {
        DefaultSettings.cornerRadius = CGFloat(sender.doubleValue)
        cornerValueLabel.stringValue = "\(Int(sender.doubleValue.rounded()))"
        zoneController.applyCornerRadius()
    }

    @objc private func gapChanged(_ sender: NSSlider) {
        DefaultSettings.zoneGap = CGFloat(sender.doubleValue)
        gapValueLabel.stringValue = "\(Int(sender.doubleValue.rounded()))"
    }

    @objc private func tierChanged(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem >= 0,
              sender.indexOfSelectedItem < ZoneTier.allCases.count else { return }
        DefaultSettings.tier = ZoneTier.allCases[sender.indexOfSelectedItem]
    }

    @objc private func hideChanged(_ sender: NSSwitch) {
        zoneController.toggleAllHidden()
        hideSwitch.state = zoneController.isHidden ? .on : .off
    }

    @objc private func launchChanged(_ sender: NSSwitch) {
        let want = sender.state == .on
        if !LaunchAtLogin.setEnabled(want) {
            // 写入失败就回滚开关，避免界面与真实状态不一致
            sender.state = LaunchAtLogin.isEnabled ? .on : .off
            NSSound.beep()
            return
        }
        sender.state = LaunchAtLogin.isEnabled ? .on : .off
    }

    @objc private func changeRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = zoneController.rootDirectory
        panel.prompt = "设为收纳位置"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            zoneController.setRoot(url)
            refresh()
        }
    }

    @objc private func resetRoot() {
        zoneController.setRoot(nil)
        refresh()
    }

    @objc private func openRoot() {
        FileOps.openDirectory(zoneController.rootDirectory)
    }

    // MARK: - 版本更新动作

    @objc private func updateAction() {
        let checker = UpdateChecker.shared
        switch checker.state {
        case .available(_, nil, _):
            checker.openReleasesPage()
        case .available:
            checker.download()
        case .ready:
            confirmInstall()
        default:
            checker.check()
        }
    }

    private func confirmInstall() {
        guard case let .ready(latest, _) = UpdateChecker.shared.state else { return }
        let alert = NSAlert()
        alert.messageText = "更新到 v\(latest)？"
        alert.informativeText = "会用下载的版本替换当前 Gee.app，原应用移入废纸篓，随后 Gee 自动重启。"
        alert.addButton(withTitle: "更新并重启")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            UpdateChecker.shared.installAndRelaunch()
        }
    }

    @objc private func openRepository() {
        UpdateChecker.shared.openRepository()
    }
}

/// 轻量偏好读写
enum DefaultSettings {
    private static let appearanceKey = "Gee.appearanceMode"
    private static let cornerKey = "Gee.cornerRadius"
    private static let tierKey = "Gee.defaultTier"

    static let cornerRange: ClosedRange<Double> = 0...36
    private static let gapKey = "Gee.zoneGap"
    static let gapRange: ClosedRange<Double> = 0...40

    /// 分区吸附时保留的间距，默认 12
    static var zoneGap: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: gapKey) as? Double ?? 12
            return CGFloat(min(max(stored, gapRange.lowerBound), gapRange.upperBound))
        }
        set {
            let clamped = min(max(Double(newValue), gapRange.lowerBound), gapRange.upperBound)
            UserDefaults.standard.set(clamped, forKey: gapKey)
        }
    }
    static let strengthRange: ClosedRange<Double> = 0.3...2.0
    private static let strengthKey = "Gee.tintStrength"

    /// 分区底色：跟随壁纸 / 白底 / 黑底（独立于系统外观）
    static var appearanceMode: AppearanceMode {
        get { AppearanceMode.parse(UserDefaults.standard.string(forKey: appearanceKey)) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: appearanceKey) }
    }

    /// 底色浓度：只调整底板厚度，1.0 为默认
    static var tintStrength: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: strengthKey) as? Double ?? 1.0
            return CGFloat(min(max(stored, strengthRange.lowerBound), strengthRange.upperBound))
        }
        set {
            let clamped = min(max(Double(newValue), strengthRange.lowerBound), strengthRange.upperBound)
            UserDefaults.standard.set(clamped, forKey: strengthKey)
        }
    }

    /// 分区四角弧度，默认 18
    static var cornerRadius: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: cornerKey) as? Double ?? 18
            return CGFloat(min(max(stored, cornerRange.lowerBound), cornerRange.upperBound))
        }
        set {
            let clamped = min(max(Double(newValue), cornerRange.lowerBound), cornerRange.upperBound)
            UserDefaults.standard.set(clamped, forKey: cornerKey)
        }
    }

    static var tier: ZoneTier {
        get {
            let raw = UserDefaults.standard.string(forKey: tierKey) ?? ZoneTier.sand.rawValue
            return ZoneTier(rawValue: raw) ?? .sand
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: tierKey) }
    }
}