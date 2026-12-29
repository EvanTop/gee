import AppKit

/// 贴在桌面上的无边框面板：不抢焦点，跟随所有桌面空间。
final class ZoneWindow: NSPanel {

    let zoneID: UUID

    init(zone: Zone, contentView: ZoneContentView) {
        self.zoneID = zone.id
        let frame = ScreenGeometry.appKitFrame(forTopOrigin: NSPoint(x: zone.x, y: zone.y),
                                               size: NSSize(width: zone.width, height: zone.height))
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        level = ScreenGeometry.desktopLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        self.contentView = contentView
    }

    /// 允许在点中文件后成为 key window，才能收到 Delete 键；nonactivatingPanel 保证点击不激活 app
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum ScreenGeometry {
    /// 桌面图标层 +1：压在壁纸和图标之上，但仍在普通窗口之下
    static var desktopLevel: NSWindow.Level {
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        return NSWindow.Level(rawValue: iconLevel + 1)
    }

    /// 把「距屏幕顶部」的坐标换算成 AppKit 的左下原点坐标
    static func appKitFrame(forTopOrigin origin: NSPoint, size: NSSize) -> NSRect {
        let screen = NSScreen.screens.first { $0.frame.minX <= origin.x && origin.x < $0.frame.maxX } ?? NSScreen.main
        guard let screen else { return NSRect(origin: origin, size: size) }
        let y = screen.frame.maxY - origin.y - size.height
        return NSRect(x: origin.x, y: y, width: size.width, height: size.height)
    }

    /// AppKit 的窗口原点换算回「距屏幕顶部」的 y
    static func topOrigin(fromAppKit frame: NSRect) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main
        guard let screen else { return frame.origin }
        return NSPoint(x: frame.origin.x, y: screen.frame.maxY - frame.maxY)
    }
}
