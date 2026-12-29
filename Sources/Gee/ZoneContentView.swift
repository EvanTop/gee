import AppKit

protocol ZoneContentViewDelegate: AnyObject {
    func zoneContentDidIngest(_ records: [FileOps.MoveRecord], in view: ZoneContentView)
    func zoneContentDidRequestMenu(_ view: ZoneContentView, at point: NSPoint)
    func zoneContentDidChangeTier(_ view: ZoneContentView, tier: ZoneTier)
    func zoneContentDidResize(_ view: ZoneContentView, by delta: NSSize)
    func zoneContentDidRequestOpen(_ view: ZoneContentView)
    func zoneContentDidFinishResize(_ view: ZoneContentView, size: NSSize)
    /// 拖动分区时请求吸附后的原点（AppKit 坐标）
    func zoneContent(_ view: ZoneContentView, snappedOrigin origin: NSPoint, size: NSSize) -> NSPoint
    /// 拖动结束，落位并持久化
    func zoneContentDidFinishMove(_ view: ZoneContentView)
    /// 请求把选中的文件移到废纸篓（由控制器做二次确认）
    func zoneContentDidRequestDelete(_ view: ZoneContentView)
    /// 分区内拖拽重排后，手动顺序已经写盘
    func zoneContentDidReorder(_ view: ZoneContentView)
}

/// 极轻分区视图：自绘材质、标题、图标网格，负责拖入收纳与拖出。
final class ZoneContentView: NSView {

    weak var delegate: ZoneContentViewDelegate?
    private(set) var zone: Zone
    private let blurView = NSVisualEffectView()
    /// NSView 自身的 draw 永远在 subview 之下，所以内容必须画在独立的上层面里，
    /// 否则会被毛玻璃材质整块盖住。这一层 hitTest 返回 nil，事件全部透给父视图。
    private let surface = DrawingSurface()

    private var items: [URL] = []
    private var hoveredIndex: Int?
    private var scrollOffset = 0
    private var isResizing = false
    private var resizeStartFrame: NSRect = .zero
    private var resizeStartPoint: NSPoint = .zero
    private var isHoveringResizeHandle = false

    // 选择与拖拽状态（对齐 Finder 逻辑）
    private var selection: Set<Int> = []
    private var selectionAnchor: Int?
    private var isMarqueeActive = false
    private var marqueeStartPoint: NSPoint = .zero
    private var marqueeCurrentPoint: NSPoint = .zero
    private var pendingItemDragIndex: Int?
    private var dragStartPoint: NSPoint = .zero
    private var didStartDrag = false
    private var windowDragOrigin: NSPoint?
    private var windowDragMouseStart: NSPoint = .zero
    /// 右下角缩放热区：比可见小标大一圈，好抓
    static let resizeHandleSize: CGFloat = 30
    /// 拖放时的落点高亮（可见 slot）
    private var dropHighlightSlot: Int?
    private var isHovering = false
    private var isDropTarget = false
    private var isFocused = false
    private var trackingArea: NSTrackingArea?

    init(zone: Zone) {
        self.zone = zone
        super.init(frame: NSRect(x: 0, y: 0, width: zone.width, height: zone.height))
        wantsLayer = true
        layer?.masksToBounds = false
        setupBlur()
        registerForDraggedTypes([.fileURL])
        reloadItems()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: - 外观

    private func setupBlur() {
        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = Metrics.cornerRadius
        blurView.layer?.cornerCurve = .continuous
        blurView.layer?.masksToBounds = true
        blurView.frame = bounds
        blurView.autoresizingMask = [.width, .height]
        blurView.frame = bounds
        blurView.autoresizingMask = [.width, .height]
        addSubview(blurView)

        surface.owner = self
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
    }

    private var style: ZoneStyle { ZoneStyle.style(for: zone.tier) }
    private var foreground: Foreground {
        switch DefaultSettings.appearanceMode {
        case .light:
            return Foreground(isLight: true, tintMode: .light)
        case .dark:
            return Foreground(isLight: false, tintMode: .dark)
        case .auto:
            let origin = window?.frame.origin ?? .zero
            return Foreground(isLight: WallpaperSampler.isLightBackground(near: origin),
                              tintMode: .auto)
        }
    }

    func update(zone: Zone) {
        let needsReload = self.zone.directoryPath != zone.directoryPath
        self.zone = zone
        if needsReload { reloadItems() }
        blurView.material = style.material
        blurView.layer?.cornerRadius = Metrics.cornerRadius
        invalidate()
    }

    func reloadItems() {
        let sort = zone.effectiveSort
        // 手动排过的顺序只在「保持原顺序」下生效，别的排列方式照常按规则排
        let manualOrder = sort.mode == .manual ? ItemOrder.order(for: zone.directory) : []
        items = FileOps.contents(of: zone.directory,
                                 sort: sort.mode,
                                 ascending: sort.ascending,
                                 preferredOrder: manualOrder)
        selection = selection.filter { $0 < items.count }
        selectionAnchor = selectionAnchor.flatMap { $0 < items.count ? $0 : nil }
        scrollOffset = min(scrollOffset, max(0, items.count - max(visibleCapacity, 1)))
        invalidate()
    }

    /// 当前选中的文件（真实 URL），供删除等操作使用
    var selectedURLs: [URL] {
        selection.sorted().compactMap { $0 >= 0 && $0 < items.count ? items[$0] : nil }
    }

    func refreshAppearance() {
        blurView.material = style.material
        blurView.layer?.cornerRadius = Metrics.cornerRadius
        invalidate()
    }

    func setFocused(_ focused: Bool) {
        isFocused = focused
        invalidate()
    }

    /// 真实窗口快照用：把 behindWindow 材质切成窗内材质，缓存渲染才画得出来
    func prepareForSnapshot() {
        blurView.blendingMode = .withinWindow
        blurView.material = style.material
        blurView.state = .active
        blurView.isHidden = false
        invalidate()
    }

    func restoreAfterSnapshot() {
        blurView.blendingMode = .behindWindow
        invalidate()
    }

    /// 离屏渲染用：注入选中项
    func setPreviewSelection(_ indices: Set<Int>) {
        selection = indices
        invalidate()
    }

    /// 离屏渲染用：直接给定状态，并隐藏 behindWindow 模糊层
    func setPreviewState(hovering: Bool, focused: Bool, hideBlur: Bool = true) {
        isHovering = hovering
        isFocused = focused
        blurView.isHidden = hideBlur
        invalidate()
    }

    // MARK: - 布局计算

    private var contentRect: NSRect {
        bounds.insetBy(dx: Metrics.padding, dy: Metrics.padding)
    }

    private var gridRect: NSRect {
        let c = contentRect
        return NSRect(x: c.minX,
                      y: c.minY + Metrics.titleHeight + Metrics.titleToGrid,
                      width: c.width,
                      height: max(0, c.height - Metrics.titleHeight - Metrics.titleToGrid))
    }

    private var columnCount: Int {
        zone.tier.isList ? 1 : max(Metrics.minColumns, min(Metrics.maxColumns, zone.columns))
    }

    private func cellHeight() -> CGFloat {
        zone.tier.isList
            ? Metrics.listRowHeight
            : Metrics.iconSize + Metrics.iconToName + Metrics.nameHeight
    }

    private var cellWidth: CGFloat {
        zone.tier.isList ? gridRect.width : gridRect.width / CGFloat(columnCount)
    }

    private var visibleRows: Int {
        Int(max(0, gridRect.height / cellHeight()))
    }

    private var visibleCapacity: Int {
        zone.tier.isList ? visibleRows : visibleRows * columnCount
    }

    private func rect(forItemAt index: Int) -> NSRect {
        let row = zone.tier.isList ? index : index / columnCount
        let column = zone.tier.isList ? 0 : index % columnCount
        return NSRect(x: gridRect.minX + CGFloat(column) * cellWidth,
                      y: gridRect.minY + CGFloat(row) * cellHeight(),
                      width: cellWidth,
                      height: cellHeight())
    }

    private func index(at point: NSPoint) -> Int? {
        let capacity = max(visibleCapacity, 0)
        guard capacity > 0 else { return nil }
        let visibleCount = min(capacity, max(0, items.count - scrollOffset))
        for slot in 0..<visibleCount where rect(forItemAt: slot).insetBy(dx: 1, dy: 1).contains(point) {
            return scrollOffset + slot
        }
        return nil
    }

    private var maxScrollOffset: Int { max(0, items.count - max(visibleCapacity, 1)) }

    override func scrollWheel(with event: NSEvent) {
        guard maxScrollOffset > 0 else {
            super.scrollWheel(with: event)
            return
        }
        let raw = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 30 : event.scrollingDeltaY
        let step = Int(raw.rounded())
        guard step != 0 else { return }
        let updated = min(max(scrollOffset - step, 0), maxScrollOffset)
        if updated != scrollOffset {
            scrollOffset = updated
            selection.removeAll()
            selectionAnchor = nil
            invalidate()
        }
    }

    // MARK: - 绘制

    /// 只允许通过绘制面触发重绘
    private func invalidate() {
        surface.needsDisplay = true
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
        surface.setNeedsDisplay(invalidRect)
    }

    func renderContent() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let style = self.style
        let fg = self.foreground

        let container = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = Metrics.cornerRadius
        let path = CGPath(roundedRect: container, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 底色：三档状态 常驻 / 悬停 / 聚焦
        let fillAlpha: CGFloat
        if isFocused { fillAlpha = style.focusFill }
        else if isHovering || isDropTarget { fillAlpha = style.hoverFill }
        else { fillAlpha = style.idleFill }

        if fillAlpha > 0.001 {
            // 底色浓度：只影响底板，不影响文字与图标的清晰度
            let strength = DefaultSettings.tintStrength
            let base: NSColor
            switch fg.tintMode {
            case .dark:
                base = NSColor(srgbRed: 0, green: 0, blue: 0,
                               alpha: min(0.88, fillAlpha * 1.7 * strength))
            case .light:
                base = NSColor(srgbRed: 1, green: 1, blue: 1,
                               alpha: min(0.95, fillAlpha * fg.fillScale * strength))
            case .auto:
                base = fg.isLight
                    ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: min(0.92, fillAlpha * fg.fillScale))
                    : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: min(0.92, fillAlpha))
            }
            context.addPath(path)
            context.setFillColor(base.cgColor)
            context.fillPath()
        }

        // 描边：0.5pt 高光，常驻态只到 10%
        let strokeAlpha: CGFloat
        if isDropTarget { strokeAlpha = 0.95 }
        else if isFocused { strokeAlpha = style.focusStroke }
        else if isHovering { strokeAlpha = style.hoverStroke }
        else { strokeAlpha = style.idleStroke }

        context.addPath(path)
        let strokeColor: CGColor
        if fg.usesDarkFill {
            strokeColor = NSColor(white: 1.0, alpha: min(0.26, strokeAlpha * 0.9)).cgColor
        } else if fg.isLight {
            strokeColor = NSColor(white: 0.0, alpha: min(0.30, strokeAlpha * 0.75)).cgColor
        } else {
            strokeColor = NSColor(white: 1.0, alpha: strokeAlpha).cgColor
        }
        context.setStrokeColor(strokeColor)
        context.setLineWidth(isDropTarget ? 1.6 : 0.5)
        context.strokePath()

        // 标题行
        drawTitle(style: style, foreground: fg)

        // 内容
        if items.isEmpty {
            drawEmptyState(style: style, foreground: fg)
        } else {
            drawItems(style: style, foreground: fg)
        }
    }

    /// flipped 视图里 NSImage 会被上下画反，绘制前把坐标系翻回来
    private func drawIcon(_ image: NSImage, in rect: NSRect, fraction: CGFloat = 1.0) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: fraction)
        ctx.restoreGState()
    }

    private func drawTitle(style: ZoneStyle, foreground fg: Foreground) {
        let titleAlpha = (isHovering || isFocused || isDropTarget) ? style.hoverTitle : style.idleTitle
        let row = NSRect(x: contentRect.minX, y: contentRect.minY,
                         width: contentRect.width, height: Metrics.titleHeight)

        // 符号图标
        let symbolName: String
        switch zone.tier {
        case .list: symbolName = "list.bullet"
        case .fog: symbolName = "clock"
        default: symbolName = "square.on.square"
        }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig) {
            let tinted = symbol.tinted(color: fg.titleColor(titleAlpha * 0.85))
            drawIcon(tinted, in: NSRect(x: row.minX, y: row.minY + 3, width: 14, height: 14))
        }

        // 名称
        let titleString = NSMutableAttributedString(
            string: zone.name,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: fg.titleColor(titleAlpha),
                .kern: 0.2
            ]
        )
        if !fg.isLight {
            titleString.addAttribute(.shadow, value: fg.nameShadow, range: NSRange(location: 0, length: titleString.length))
        }
        let titleSize = titleString.size()
        titleString.draw(in: NSRect(x: row.minX + 20,
                                    y: row.minY + (Metrics.titleHeight - titleSize.height) / 2 - 1,
                                    width: max(0, row.width - 20),
                                    height: titleSize.height))

        // 计数胶囊
        let countText = "\(items.count)"
        let countAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: fg.titleColor(titleAlpha * 0.72)
        ]
        let countString = NSAttributedString(string: countText, attributes: countAttrs)
        let countSize = countString.size()
        let pillWidth = countSize.width + 10
        let pillX = min(row.minX + 20 + titleSize.width + 8, row.maxX - pillWidth - 2)
        let pillRect = NSRect(x: pillX,
                              y: row.minY + (Metrics.titleHeight - 15) / 2,
                              width: pillWidth, height: 15)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.addPath(pillPath)
            ctx.setFillColor(fg.isLight
                ? NSColor(white: 0, alpha: 0.05).cgColor
                : NSColor(white: 1, alpha: 0.10).cgColor)
            ctx.fillPath()
        }
        countString.draw(at: NSPoint(x: pillRect.minX + 5,
                                     y: pillRect.minY + (15 - countSize.height) / 2))

        // 悬停时右上角的两个操作点
        if isHovering || isFocused {
            drawHoverActions(in: row, foreground: fg)
        }
    }

    private func drawHoverActions(in row: NSRect, foreground fg: Foreground) {
        let symbols = ["plus", "ellipsis"]
        var x = row.maxX - 20
        for symbolName in symbols.reversed() {
            let rect = NSRect(x: x, y: row.minY + 1, width: 18, height: 18)
            let pill = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.addPath(pill)
                ctx.setFillColor(fg.isLight
                    ? NSColor(white: 0, alpha: 0.07).cgColor
                    : NSColor(white: 1, alpha: 0.16).cgColor)
                ctx.fillPath()
            }
            let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let tinted = symbol.tinted(color: fg.titleColor(0.8))
                let size = tinted.size
                drawIcon(tinted, in: NSRect(x: rect.midX - size.width / 2,
                                            y: rect.midY - size.height / 2,
                                            width: size.width, height: size.height))
            }
            x -= 22
        }
    }

    private func drawItems(style: ZoneStyle, foreground fg: Foreground) {
        let iconAlpha = (isHovering || isFocused) ? style.hoverIcon : style.idleIcon
        let nameAlpha = (isHovering || isFocused) ? style.hoverName : style.idleName
        let capacity = max(visibleCapacity, 0)
        let visibleCount = min(capacity, max(0, items.count - scrollOffset))

        for slot in 0..<visibleCount {
            let index = scrollOffset + slot
            let url = items[index]
            let selected = selection.contains(index)
            let itemIconAlpha = selected ? style.hoverIcon : iconAlpha
            let itemNameAlpha = selected ? style.hoverName : nameAlpha
            let cell = rect(forItemAt: slot)
            let isHovered = hoveredIndex == index

            if selection.contains(index) {
                // 选中不用彩色：亮壁纸压一层淡黑雾，暗壁纸提一层白雾，外加一根细描边
                let radius = min(9, Metrics.cornerRadius * 0.5)
                let highlight = CGPath(roundedRect: cell.insetBy(dx: 1, dy: 1),
                                       cornerWidth: radius, cornerHeight: radius, transform: nil)
                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.addPath(highlight)
                    ctx.setFillColor(fg.isLight
                        ? NSColor(white: 0, alpha: 0.055).cgColor
                        : NSColor(white: 1, alpha: 0.085).cgColor)
                    ctx.fillPath()
                    ctx.addPath(highlight)
                    ctx.setStrokeColor(fg.isLight
                        ? NSColor(white: 0, alpha: 0.26).cgColor
                        : NSColor(white: 1, alpha: 0.42).cgColor)
                    ctx.setLineWidth(0.75)
                    ctx.strokePath()
                }
            } else if isHovered && (isHovering || isFocused) {
                let radius = min(9, Metrics.cornerRadius * 0.5)
                let highlight = CGPath(roundedRect: cell.insetBy(dx: 1, dy: 1),
                                       cornerWidth: radius, cornerHeight: radius, transform: nil)
                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.addPath(highlight)
                    ctx.setFillColor(fg.isLight
                        ? NSColor(white: 0, alpha: 0.06).cgColor
                        : NSColor(white: 1, alpha: 0.12).cgColor)
                    ctx.fillPath()
                }
            }

            if zone.tier.isList {
                let iconSize: CGFloat = 14
                let image = FileOps.icon(for: url, size: iconSize)
                drawIcon(image, in: NSRect(x: cell.minX + 2, y: cell.midY - iconSize / 2,
                                           width: iconSize, height: iconSize),
                         fraction: itemIconAlpha)

                let name = NSAttributedString(string: url.lastPathComponent, attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: fg.nameColor(itemNameAlpha)
                ])
                name.draw(in: NSRect(x: cell.minX + iconSize + 7, y: cell.midY - 7,
                                     width: cell.width - iconSize - 10, height: 15))
            } else {
                let size = Metrics.iconSize
                let image = FileOps.icon(for: url, size: size)
                let iconRect = NSRect(x: cell.midX - size / 2, y: cell.minY + 2,
                                      width: size, height: size)
                drawIcon(image, in: iconRect, fraction: itemIconAlpha)

                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byTruncatingTail
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: fg.nameColor(itemNameAlpha),
                    .paragraphStyle: paragraph
                ]
                let text = NSMutableAttributedString(string: url.lastPathComponent, attributes: attrs)
                if !fg.isLight {
                    text.addAttribute(.shadow, value: fg.nameShadow,
                                      range: NSRange(location: 0, length: text.length))
                }
                let nameRect = NSRect(x: cell.minX + 1,
                                      y: cell.minY + Metrics.iconSize + Metrics.iconToName,
                                      width: cell.width - 2,
                                      height: Metrics.nameHeight)
                text.draw(with: nameRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
        }

        // 框选矩形
        if isMarqueeActive {
            let area = marqueeRect
            if area.width > 1 || area.height > 1, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.setFillColor(NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.13).cgColor)
                ctx.fill(area)
                ctx.setStrokeColor(NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.85).cgColor)
                ctx.setLineWidth(1)
                ctx.stroke(area)
            }
        }

        // 落点提示：拖拽排序时标出将插入的位置（不带颜色，只用一根高亮描边）
        if let slot = dropHighlightSlot, let ctx = NSGraphicsContext.current?.cgContext,
           slot >= 0, slot < visibleCount {
            let cell = rect(forItemAt: slot)
            let radius = min(9, Metrics.cornerRadius * 0.5)
            ctx.addPath(CGPath(roundedRect: cell.insetBy(dx: 1, dy: 1),
                               cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setStrokeColor(fg.isLight
                ? NSColor(white: 0, alpha: 0.45).cgColor
                : NSColor(white: 1, alpha: 0.62).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
        }

        // 右下角缩放握把：鼠标不在这个区域里就什么都不画，停留时才显出小标
        if isHoveringResizeHandle {
            let gripAlpha: CGFloat = 0.9
            let baseX = bounds.maxX - 9
            let baseY = bounds.maxY - 9
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.setStrokeColor((fg.isLight
                    ? NSColor(white: 0, alpha: gripAlpha * 0.8)
                    : NSColor(white: 1, alpha: gripAlpha)).cgColor)
                ctx.setLineWidth(1.6)
                ctx.setLineCap(.round)
                for offset in stride(from: CGFloat(0), through: 13, by: 4.33) {
                    ctx.move(to: CGPoint(x: baseX - offset, y: baseY))
                    ctx.addLine(to: CGPoint(x: baseX, y: baseY - offset))
                    ctx.strokePath()
                }
            }
        }

        // 溢出提示：滚动位置 / 总数。只有数字，没有底纹
        if items.count > capacity && capacity > 0 {
            let first = scrollOffset + 1
            let last = min(scrollOffset + capacity, items.count)
            let more = "\(first)–\(last) / \(items.count)"
            let countAlpha: CGFloat = scrollOffset > 0 || last < items.count ? 0.4 : 0.3
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                .foregroundColor: fg.titleColor(countAlpha)
            ]
            let text = NSAttributedString(string: more, attributes: attrs)
            let size = text.size()
            // 握把显出来时把数字往上让一点，两者不重叠
            let bottomInset: CGFloat = isHoveringResizeHandle ? 22 : 8
            text.draw(at: NSPoint(x: bounds.maxX - size.width - 10,
                                  y: bounds.maxY - size.height - bottomInset))
        }
    }

    private func drawEmptyState(style: ZoneStyle, foreground fg: Foreground) {
        let rect = gridRect.insetBy(dx: 2, dy: 2)
        guard rect.height > 24 else { return }
        let path = CGPath(roundedRect: rect, cornerWidth: 11, cornerHeight: 11, transform: nil)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(white: 1.0, alpha: fg.isLight ? 0.5 : 0.14).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let message: String
        if isDropTarget {
            message = "松手收纳到「\(zone.name)」"
        } else {
            message = "把文件拖到这里\n真实移动到 \(zone.name)/"
        }
        let text = NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: fg.titleColor(isDropTarget ? 0.9 : 0.42),
            .paragraphStyle: paragraph
        ])
        let size = text.boundingRect(with: NSSize(width: rect.width, height: rect.height),
                                     options: [.usesLineFragmentOrigin])
        text.draw(with: NSRect(x: rect.minX,
                               y: rect.midY - size.height / 2,
                               width: rect.width,
                               height: size.height),
                  options: [.usesLineFragmentOrigin])
    }

    /// 右下角缩放热区（isFlipped 下 maxY 是底部）
    private var resizeRect: NSRect {
        NSRect(x: bounds.maxX - Self.resizeHandleSize,
               y: bounds.maxY - Self.resizeHandleSize,
               width: Self.resizeHandleSize,
               height: Self.resizeHandleSize)
    }

    // MARK: - 鼠标与悬停

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(resizeRect, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        withAnimation { isHovering = true }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        isHoveringResizeHandle = false
        withAnimation { isHovering = false }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let newIndex = index(at: point)
        let hoveringHandle = resizeRect.contains(point)
        if newIndex != hoveredIndex || hoveringHandle != isHoveringResizeHandle {
            // 停在缩放区时不再高亮底下的文件，避免两个提示打架
            hoveredIndex = hoveringHandle ? nil : newIndex
            isHoveringResizeHandle = hoveringHandle
            if hoveringHandle { NSCursor.crosshair.set() }
            invalidate()
        }
    }

    private func withAnimation(_ block: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            block()
        }
        invalidate()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        didStartDrag = false

        // 右下角缩放
        if resizeRect.contains(point), let window {
            isResizing = true
            resizeStartFrame = window.frame
            resizeStartPoint = NSEvent.mouseLocation
            return
        }

        let modifiers = event.modifierFlags

        // 命中某一项
        if let index = index(at: point) {
            // 点中文件后接管键盘，Delete 才有落脚点（分区窗口本身不抢焦点）
            activateForKeyboard()
            if event.clickCount >= 2 {
                openItem(at: index)
                pendingItemDragIndex = nil
                return
            }
            if modifiers.contains(.command) {
                toggleSelection(index)
            } else if modifiers.contains(.shift), let anchor = selectionAnchor {
                selectRange(from: anchor, to: index)
            } else if !selection.contains(index) {
                selection = [index]
                selectionAnchor = index
            } else {
                selectionAnchor = index
            }
            pendingItemDragIndex = index
            dragStartPoint = point
            invalidate()
            return
        }

        // 空白区域
        if !modifiers.contains(.command) && !modifiers.contains(.shift) {
            selection.removeAll()
            selectionAnchor = nil
            invalidate()
        }

        if event.clickCount >= 2 {
            delegate?.zoneContentDidRequestOpen(self)
            return
        }

        if modifiers.contains(.option), let window {
            // ⌥ 拖空白 = 移动分区（Finder 里 ⌥ 拖空白也是拖窗口）
            windowDragOrigin = window.frame.origin
            windowDragMouseStart = NSEvent.mouseLocation
            return
        }

        // 标题行：按住即拖动整个分区（修复加了框选后拖不动的问题）
        if point.y < gridRect.minY, let window {
            windowDragOrigin = window.frame.origin
            windowDragMouseStart = NSEvent.mouseLocation
            return
        }

        isMarqueeActive = true
        marqueeStartPoint = point
        marqueeCurrentPoint = point
        invalidate()
    }

    private func openItem(at index: Int) {
        guard index < items.count else { return }
        NSWorkspace.shared.open(items[index])
    }

    // MARK: - 键盘（Delete 移入废纸篓）

    /// 点中文件后才让本窗口接管键盘：既让 Delete 生效，又不让分区平时抢焦点
    private func activateForKeyboard() {
        guard let window else { return }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKey()
        window.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:   // delete / forward delete
            if selection.isEmpty {
                NSSound.beep()
            } else {
                delegate?.zoneContentDidRequestDelete(self)
            }
        case 53:        // esc：先取消选择
            if !selection.isEmpty {
                selection.removeAll()
                selectionAnchor = nil
                invalidate()
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if !selection.isEmpty {
            selection.removeAll()
            selectionAnchor = nil
            invalidate()
        }
    }

    private func toggleSelection(_ index: Int) {
        if selection.contains(index) { selection.remove(index) } else { selection.insert(index) }
        selectionAnchor = index
    }

    private func selectRange(from anchor: Int, to target: Int) {
        let lower = min(anchor, target)
        let upper = max(anchor, target)
        selection = Set(lower...upper)
    }

    override func mouseUp(with event: NSEvent) {
        if isResizing {
            isResizing = false
            if let window {
                delegate?.zoneContentDidFinishResize(self, size: window.frame.size)
            }
            return
        }
        pendingItemDragIndex = nil
        isMarqueeActive = false
        if windowDragOrigin != nil {
            windowDragOrigin = nil
            delegate?.zoneContentDidFinishMove(self)
        }
        windowDragOrigin = nil
        invalidate()
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = index(at: point), !selection.contains(index) {
            selection = [index]
            selectionAnchor = index
            invalidate()
        }
        delegate?.zoneContentDidRequestMenu(self, at: point)
    }

    // MARK: - 拖入收纳

    private func draggedURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options)
        return (objects as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !draggedURLs(sender).isEmpty else { return [] }
        isDropTarget = true
        updateDropHighlight(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDropTarget = true
        updateDropHighlight(for: sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
        dropHighlightSlot = nil
        invalidate()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !draggedURLs(sender).isEmpty
    }

    /// 落点：离鼠标最近的格子；左半 / 上半算插到它前面，右半 / 下半算插到它后面
    private func dropIndex(for point: NSPoint) -> Int {
        let capacity = max(visibleCapacity, 0)
        let visibleCount = capacity > 0 ? min(capacity, max(0, items.count - scrollOffset)) : 0
        guard visibleCount > 0 else { return items.count }
        var bestSlot = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for slot in 0..<visibleCount {
            let cell = rect(forItemAt: slot)
            let dx = point.x - cell.midX
            let dy = point.y - cell.midY
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                bestSlot = slot
            }
        }
        let cell = rect(forItemAt: bestSlot)
        let after = zone.tier.isList ? point.y > cell.midY
                                    : (point.x - cell.minX) / max(cell.width, 1) > 0.5
        return min(scrollOffset + bestSlot + (after ? 1 : 0), items.count)
    }

    private func updateDropHighlight(for sender: NSDraggingInfo) {
        let target = dropIndex(for: convert(sender.draggingLocation, from: nil))
        let capacity = max(visibleCapacity, 0)
        let visibleCount = capacity > 0 ? min(capacity, max(0, items.count - scrollOffset)) : 0
        var slot: Int?
        if visibleCount > 0 {
            slot = min(max(target - scrollOffset, 0), visibleCount - 1)
        }
        dropHighlightSlot = slot
        invalidate()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = draggedURLs(sender)
        let point = convert(sender.draggingLocation, from: nil)
        let target = dropIndex(for: point)
        isDropTarget = false
        dropHighlightSlot = nil
        guard !urls.isEmpty else {
            invalidate()
            return false
        }

        // 分区内部拖动 = 排序，文件本身不动
        let ownPath = zone.directory.standardizedFileURL.path
        let sameZone = urls.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL.path == ownPath
        }
        if sameZone {
            reorderExisting(urls, to: target)
            return true
        }

        let before = items.map { $0.lastPathComponent }
        let records = FileOps.ingest(urls, into: zone.directory)
        guard !records.isEmpty else {
            invalidate()
            return false
        }
        // 从别的分区拖进来：按落点插进目标分区的顺序表
        let inserted = records.map { $0.to.lastPathComponent }
        var order = before
        order.removeAll { inserted.contains($0) }
        order.insert(contentsOf: inserted, at: min(max(target, 0), order.count))
        ItemOrder.setOrder(order, for: zone.directory)
        reloadItems()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        delegate?.zoneContentDidIngest(records, in: self)
        delegate?.zoneContentDidReorder(self)
        return true
    }

    /// 分区内拖拽排序：重写顺序表，磁盘上什么都不改
    private func reorderExisting(_ urls: [URL], to target: Int) {
        let movingNames = Set(urls.map { $0.lastPathComponent })
        let names = items.map { $0.lastPathComponent }
        guard !movingNames.isEmpty, names.count > 1 else {
            invalidate()
            return
        }
        var removedBefore = 0
        for (offset, name) in names.enumerated() where movingNames.contains(name) && offset < target {
            removedBefore += 1
        }
        let moving = names.filter { movingNames.contains($0) }
        var rest = names.filter { !movingNames.contains($0) }
        rest.insert(contentsOf: moving, at: min(max(target - removedBefore, 0), rest.count))
        guard rest != names else {
            invalidate()
            return
        }
        ItemOrder.setOrder(rest, for: zone.directory)
        delegate?.zoneContentDidReorder(self)
        reloadItems()
        // 排完仍保持这几项被选中，方便接着拖
        selection = Set(rest.enumerated().filter { movingNames.contains($0.element) }.map { $0.offset })
        if let first = selection.min() { selectionAnchor = first }
        invalidate()
    }

    // MARK: - 拖出 / 框选

    private var marqueeRect: NSRect {
        NSRect(x: min(marqueeStartPoint.x, marqueeCurrentPoint.x),
               y: min(marqueeStartPoint.y, marqueeCurrentPoint.y),
               width: abs(marqueeCurrentPoint.x - marqueeStartPoint.x),
               height: abs(marqueeCurrentPoint.y - marqueeStartPoint.y))
    }

    private func updateMarqueeSelection() {
        let area = marqueeRect
        var next = Set<Int>()
        let capacity = max(visibleCapacity, 0)
        let visibleCount = min(capacity, max(0, items.count - scrollOffset))
        for slot in 0..<visibleCount {
            let cell = rect(forItemAt: slot)
            if cell.intersects(area) { next.insert(scrollOffset + slot) }
        }
        selection = next
        if let first = next.min() { selectionAnchor = first }
    }

    private func startDraggingSelection(event: NSEvent) {
        let indices: [Int]
        if let pending = pendingItemDragIndex, selection.contains(pending) {
            indices = selection.sorted()
        } else if let pending = pendingItemDragIndex {
            indices = [pending]
        } else {
            indices = selection.sorted()
        }
        guard !indices.isEmpty else { return }

        var draggingItems: [NSDraggingItem] = []
        let size = Metrics.iconSize
        for itemIndex in indices where itemIndex < items.count {
            let url = items[itemIndex]
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let slot = max(0, itemIndex - scrollOffset)
            var frame = rect(forItemAt: slot)
            frame.size = NSSize(width: size, height: size)
            item.setDraggingFrame(frame, contents: FileOps.icon(for: url, size: size))
            draggingItems.append(item)
        }
        guard !draggingItems.isEmpty else { return }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    override func mouseDragged(with event: NSEvent) {
        if isResizing, let window {
            let current = NSEvent.mouseLocation
            let dx = current.x - resizeStartPoint.x
            let dy = current.y - resizeStartPoint.y
            let minWidth: CGFloat = 200
            let minHeight: CGFloat = 140
            let width = max(minWidth, resizeStartFrame.width + dx)
            let height = max(minHeight, resizeStartFrame.height - dy)
            let frame = NSRect(x: resizeStartFrame.minX,
                               y: resizeStartFrame.maxY - height,
                               width: width,
                               height: height)
            window.setFrame(frame, display: true)
            invalidate()
            return
        }

        let point = convert(event.locationInWindow, from: nil)

        // 拖动选中项（含多选）
        if pendingItemDragIndex != nil {
            let dx = point.x - dragStartPoint.x
            let dy = point.y - dragStartPoint.y
            if !didStartDrag && (dx * dx + dy * dy) < 9 { return }
            didStartDrag = true
            startDraggingSelection(event: event)
            pendingItemDragIndex = nil
            return
        }

        // ⌥ 拖空白移动分区
        if let origin = windowDragOrigin, let window {
            let current = NSEvent.mouseLocation
            let dx = current.x - windowDragMouseStart.x
            let dy = current.y - windowDragMouseStart.y
            let raw = NSPoint(x: origin.x + dx, y: origin.y + dy)
            let target = delegate?.zoneContent(self, snappedOrigin: raw, size: window.frame.size) ?? raw
            window.setFrameOrigin(target)
            return
        }

        // 框选
        if isMarqueeActive {
            marqueeCurrentPoint = point
            updateMarqueeSelection()
            invalidate()
            return
        }

        super.mouseDragged(with: event)
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        blurView.frame = bounds
    }
}

/// 只负责绘制、不接收任何事件的透明层
final class DrawingSurface: NSView {
    weak var owner: ZoneContentView?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        owner?.renderContent()
    }
}

extension ZoneContentView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // 跟系统一致：同卷默认移动，跨卷或按住 ⌥ 复制
        [.copy, .move]
    }
}

extension NSImage {
    /// 给模板符号上色
    func tinted(color: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.set()
        let rect = NSRect(origin: .zero, size: size)
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        rect.fill(using: .sourceAtop)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}
