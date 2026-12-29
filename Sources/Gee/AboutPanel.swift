import AppKit

/// 关于面板：一句话说明 + 设计者外链。与设置面板同一套磨砂卡片语言。
final class AboutPanelController: NSWindowController {

    private let panelWidth: CGFloat = 332
    private let versionLink = LinkButton(frame: .zero)
    private var updateObserver: NSObjectProtocol?

    init() {
        let window = AboutWindow(
            contentRect: NSRect(x: 0, y: 0, width: 332, height: 136),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "关于 Gee"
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

        updateObserver = NotificationCenter.default.addObserver(
            forName: UpdateChecker.stateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshVersionLink()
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

        // 标题行：图标 + Gee
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 34).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let title = NSTextField(labelWithString: "Gee")
        title.font = NSFont.systemFont(ofSize: 20, weight: .semibold)

        let titleRow = NSStackView(views: [icon, title])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 11
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(titleRow)

        // 描述
        let description = NSTextField(wrappingLabelWithString: "把桌面变成文件夹的收纳分区，拖入即移动 —— 不留副本，不占 Dock。")
        description.font = NSFont.systemFont(ofSize: 12.5)
        description.textColor = .secondaryLabelColor
        description.isSelectable = false
        description.maximumNumberOfLines = 0
        description.preferredMaxLayoutWidth = panelWidth - 48
        description.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(description)

        // 设计者：Evan（外链）
        let prefix = NSTextField(labelWithString: "设计者：")
        prefix.font = NSFont.systemFont(ofSize: 12)
        prefix.textColor = .tertiaryLabelColor
        prefix.setContentHuggingPriority(.required, for: .horizontal)

        let link = LinkButton(title: "Evan", target: self, action: #selector(openDesignerSite))
        link.isBordered = false
        link.focusRingType = .none
        link.attributedTitle = NSAttributedString(string: "Evan", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.linkColor
        ])
        link.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // 版本：vX.Y（仓库外链），同一行贴最左
        let versionPrefix = NSTextField(labelWithString: "版本：")
        versionPrefix.font = NSFont.systemFont(ofSize: 12)
        versionPrefix.textColor = .tertiaryLabelColor
        versionPrefix.setContentHuggingPriority(.required, for: .horizontal)

        let versionLink = self.versionLink
        versionLink.title = versionText
        versionLink.isBordered = false
        versionLink.focusRingType = .none
        versionLink.target = self
        versionLink.action = #selector(openReleases)
        versionLink.setContentHuggingPriority(.required, for: .horizontal)
        refreshVersionLink()

        let versionRow = NSStackView(views: [versionPrefix, versionLink])
        versionRow.orientation = .horizontal
        versionRow.alignment = .centerY
        versionRow.spacing = 2
        versionRow.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(versionRow)

        let creditRow = NSStackView(views: [prefix, link])
        creditRow.orientation = .horizontal
        creditRow.alignment = .centerY
        creditRow.spacing = 2
        creditRow.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(creditRow)

        NSLayoutConstraint.activate([
            titleRow.topAnchor.constraint(equalTo: blur.topAnchor, constant: 27),
            titleRow.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 24),
            titleRow.trailingAnchor.constraint(lessThanOrEqualTo: blur.trailingAnchor, constant: -24),

            description.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 16),
            description.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 24),
            description.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -24),

            creditRow.topAnchor.constraint(equalTo: description.bottomAnchor, constant: 16),
            creditRow.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -24),
            creditRow.bottomAnchor.constraint(equalTo: blur.bottomAnchor, constant: -20),

            versionRow.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 24),
            versionRow.centerYAnchor.constraint(equalTo: creditRow.centerYAnchor),
            creditRow.leadingAnchor.constraint(greaterThanOrEqualTo: versionRow.trailingAnchor, constant: 8)
        ])
    }

    private var versionText: String {
        var text = UpdateChecker.currentVersionText
        if case let .available(latest, _, _) = UpdateChecker.shared.state {
            text += " → v\(latest)"
        }
        return text
    }

    /// 版本号与设置窗口同源：都读 Info.plist，检测到新版本时追加箭头提示
    private func refreshVersionLink() {
        versionLink.attributedTitle = NSAttributedString(string: versionText, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.linkColor
        ])
        versionLink.sizeToFit()
    }

    // MARK: - 展示

    func present() {
        refreshVersionLink()
        UpdateChecker.shared.checkAutomaticallyIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openDesignerSite() {
        guard let url = URL(string: "https://evan.top") else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config) { _, _ in }
    }

    @objc private func openReleases() {
        UpdateChecker.shared.openReleasesPage()
    }
}

/// 关于窗口：Esc 关闭
private final class AboutWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

/// 无边框文字按钮，悬停显示手型指针
final class LinkButton: NSButton {
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}