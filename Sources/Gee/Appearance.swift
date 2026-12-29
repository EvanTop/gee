import AppKit

/// 分区密度档位。Gee 的视觉核心：常驻态几乎透明，只靠文件名立住。
enum ZoneTier: String, Codable, CaseIterable {
    case fog
    case sand
    case glass
    case list

    var displayName: String {
        switch self {
        case .fog: return "雾"
        case .sand: return "沙"
        case .glass: return "玻璃"
        case .list: return "列表"
        }
    }

    var detail: String {
        switch self {
        case .fog: return "底色 3% · 只有字"
        case .sand: return "底色 12% · 轻微毛玻璃"
        case .glass: return "底色 26% · 标准毛玻璃"
        case .list: return "无色块 · 只排文件名"
        }
    }

    /// 设置面板下拉里的短说明
    var shortDetail: String {
        switch self {
        case .fog: return "极轻"
        case .sand: return "默认"
        case .glass: return "偏实"
        case .list: return "列表"
        }
    }

    /// 是否以列表形态呈现
    var isList: Bool { self == .list }
}

/// 一套材质 token。亮/暗壁纸各一份，保证极透明下文字仍可读。
struct ZoneStyle {
    let idleFill: CGFloat
    let hoverFill: CGFloat
    let focusFill: CGFloat
    let idleStroke: CGFloat
    let hoverStroke: CGFloat
    let focusStroke: CGFloat
    let material: NSVisualEffectView.Material

    let idleTitle: CGFloat
    let hoverTitle: CGFloat
    let idleName: CGFloat
    let hoverName: CGFloat
    let idleIcon: CGFloat
    let hoverIcon: CGFloat

    static func style(for tier: ZoneTier) -> ZoneStyle {
        switch tier {
        case .fog:
            return ZoneStyle(idleFill: 0.03, hoverFill: 0.12, focusFill: 0.20,
                             idleStroke: 0.10, hoverStroke: 0.22, focusStroke: 0.32,
                             material: .hudWindow,
                             idleTitle: 0.66, hoverTitle: 0.96,
                             idleName: 0.70, hoverName: 0.95,
                             idleIcon: 0.66, hoverIcon: 1.0)
        case .sand:
            return ZoneStyle(idleFill: 0.12, hoverFill: 0.17, focusFill: 0.27,
                             idleStroke: 0.20, hoverStroke: 0.32, focusStroke: 0.44,
                             material: .underWindowBackground,
                             idleTitle: 0.78, hoverTitle: 0.98,
                             idleName: 0.90, hoverName: 0.98,
                             idleIcon: 0.78, hoverIcon: 1.0)
        case .glass:
            return ZoneStyle(idleFill: 0.26, hoverFill: 0.32, focusFill: 0.40,
                             idleStroke: 0.40, hoverStroke: 0.48, focusStroke: 0.56,
                             material: .popover,
                             idleTitle: 0.92, hoverTitle: 1.0,
                             idleName: 0.90, hoverName: 1.0,
                             idleIcon: 0.92, hoverIcon: 1.0)
        case .list:
            return ZoneStyle(idleFill: 0.0, hoverFill: 0.06, focusFill: 0.10,
                             idleStroke: 0.08, hoverStroke: 0.16, focusStroke: 0.22,
                             material: .hudWindow,
                             idleTitle: 0.64, hoverTitle: 0.94,
                             idleName: 0.88, hoverName: 0.97,
                             idleIcon: 0.70, hoverIcon: 1.0)
        }
    }
}

/// 外观：跟随系统 / 强制浅色 / 强制深色。
/// 同时决定设置面板的外观（NSApp.appearance）与分区底色（白雾/黑雾）。
enum AppearanceMode: String, Codable, CaseIterable {
    case auto
    case light
    case dark

    var displayName: String {
        switch self {
        case .auto: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var segmentTitle: String { displayName }

    /// 兼容旧配置：white → light，black → dark
    static func parse(_ raw: String?) -> AppearanceMode {
        guard let raw else { return .auto }
        switch raw {
        case "white": return .light
        case "black": return .dark
        default: return AppearanceMode(rawValue: raw) ?? .auto
        }
    }
}

/// app 级外观：系统浅色时也能整体切成深色
enum AppAppearance {
    static func apply(_ mode: AppearanceMode) {
        switch mode {
        case .auto:  NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:  NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// 前景色方案：根据壁纸亮度决定用深字还是浅字。
struct Foreground {
    let isLight: Bool   // true = 用深色字
    /// 底色来源：.auto 跟随壁纸、.light 白雾、.dark 黑雾
    var tintMode: AppearanceMode = .auto
    /// true 时底色用黑雾
    var usesDarkFill: Bool { tintMode == .dark }

    var titleColor: (CGFloat) -> NSColor {
        { alpha in self.isLight ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: alpha)
                                : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
    }
    var nameColor: (CGFloat) -> NSColor { titleColor }

    /// 极透明状态下文件名靠阴影立住；亮壁纸用白晕，暗壁纸用黑影。
    var nameShadow: NSShadow {
        let s = NSShadow()
        s.shadowBlurRadius = isLight ? 2.5 : 3.5
        s.shadowOffset = NSSize(width: 0, height: -1)
        s.shadowColor = isLight
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55)
        return s
    }

    var strokeColor: (CGFloat) -> NSColor {
        { alpha in self.isLight ? NSColor(white: 1.0, alpha: alpha) : NSColor(white: 1.0, alpha: alpha) }
    }

    /// 亮壁纸上的白色雾底更明显一点，否则分区会彻底消失。
    var fillScale: CGFloat { isLight ? 2.3 : 1.0 }
}

/// 布局常量
enum Metrics {
    /// 分区四角弧度，可在设置面板调整（0–36）
    static var cornerRadius: CGFloat { DefaultSettings.cornerRadius }
    static let padding: CGFloat = 11
    static let titleHeight: CGFloat = 20
    static let titleToGrid: CGFloat = 8
    static let iconSize: CGFloat = 46
    static let iconSpacingX: CGFloat = 6
    static let iconSpacingY: CGFloat = 8
    static let nameHeight: CGFloat = 26
    static let iconToName: CGFloat = 6
    static let minColumns = 2
    static let maxColumns = 8
    static let listRowHeight: CGFloat = 20
}
