import AppKit

/// 离屏渲染：把真实的 ZoneContentView 画进 PNG，用于视觉校验。
/// 用法：Gee --render-preview <输出目录>
enum PreviewRenderer {

    static func run(outputDirectory: String) -> Int32 {
        let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 用户偏好先存下来，渲染会临时改，结束后原样还回去
        let savedMode = DefaultSettings.appearanceMode
        let savedStrength = DefaultSettings.tintStrength
        let savedCorner = DefaultSettings.cornerRadius
        defer {
            DefaultSettings.appearanceMode = savedMode
            DefaultSettings.tintStrength = savedStrength
            DefaultSettings.cornerRadius = savedCorner
        }

        // 准备一个带文件的真实分区目录
        let sampleRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("gee-preview", isDirectory: true)
        try? FileManager.default.createDirectory(at: sampleRoot, withIntermediateDirectories: true)
        seedSamples(in: sampleRoot)

        let cases: [(String, ZoneTier, Bool, Bool, Bool, CGFloat)] = [
            // 文件名, 档位, 悬停, 聚焦, 亮壁纸, 不透明度
            ("01-sand-idle-dark", .sand, false, false, false, 1.0),
            ("02-sand-hover-dark", .sand, true, false, false, 1.0),
            ("03-fog-idle-dark", .fog, false, false, false, 1.0),
            ("04-list-idle-dark", .list, false, false, false, 1.0),
            ("05-sand-idle-light", .sand, false, false, true, 1.0),
            ("06-glass-idle-dark", .glass, false, false, false, 1.0),
            ("07-opacity-100", .sand, false, false, false, 1.0),
            ("08-opacity-70", .sand, false, false, false, 0.7),
            ("09-opacity-50", .sand, false, false, false, 0.5),
            ("10-opacity-30", .sand, false, false, false, 0.3),
            // 层级校验：毛玻璃可见时，内容仍必须在它之上
            ("11-layer-check", .sand, false, false, false, 1.0),
            ("12-selection-neutral", .sand, false, false, false, 1.0),
            ("13-corner-0", .sand, false, false, false, 1.0),
            ("14-corner-36", .sand, false, false, false, 1.0),
            ("15-dark-mode", .sand, false, false, false, 1.0),
            ("16-dark-mode-light-wall", .sand, false, false, true, 1.0),
            ("17-white-mode", .sand, false, false, true, 1.0),
            ("18-black-strength-50", .sand, false, false, true, 1.0),
            ("19-black-strength-200", .sand, false, false, true, 1.0)
        ]

        for (name, tier, hovering, focused, lightWall, opacity) in cases {
            let zone = Zone.make(name: tier == .list ? "归档 · 列表" : "项目 · Gee",
                                 directory: sampleRoot,
                                 x: 0, y: 0, width: 460, height: 300,
                                 tier: tier, columns: 5)
            WallpaperSampler.forceLight = lightWall
            let hideBlur = name != "11-layer-check"
            let selection: Set<Int> = name == "12-selection-neutral" ? [0, 1, 2] : []
            if name == "13-corner-0" { DefaultSettings.cornerRadius = 0 }
            if name == "14-corner-36" { DefaultSettings.cornerRadius = 36 }
            if name.hasPrefix("17-white") {
                DefaultSettings.appearanceMode = .light
            } else if name.hasPrefix("18-black") || name.hasPrefix("19-black") || name.hasPrefix("15-dark") || name.hasPrefix("16-dark") {
                DefaultSettings.appearanceMode = .dark
            } else {
                DefaultSettings.appearanceMode = .auto
            }
            DefaultSettings.tintStrength = name.hasPrefix("18-black") ? 0.5 : (name.hasPrefix("19-black") ? 2.0 : 1.0)
            let image = render(zone: zone, hovering: hovering, focused: focused,
                               lightWall: lightWall, opacity: opacity, hideBlur: hideBlur,
                               selection: selection)
            let url = directory.appendingPathComponent("\(name).png")
            if let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
                print("written \(url.path)")
            }
        }
        WallpaperSampler.forceLight = nil
        return 0
    }

    private static func seedSamples(in directory: URL) {
        let fm = FileManager.default
        let names = ["产品需求 V3.docx", "2026 合同.pdf", "首页稿.png", "会议纪要.md",
                     "排期表.xlsx", "设计演示.key", "zones.json", "构建产物", "图标草图.png"]
        let existing = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        // 清空后重建，保证顺序稳定
        for item in existing {
            try? fm.removeItem(at: directory.appendingPathComponent(item))
        }
        for (index, name) in names.enumerated() {
            let url = directory.appendingPathComponent(name)
            if name.contains(".") {
                let body = Data("Gee preview sample \(index)".utf8)
                try? body.write(to: url)
            } else {
                try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
    }

    private static func render(zone: Zone, hovering: Bool, focused: Bool,
                               lightWall: Bool, opacity: CGFloat, hideBlur: Bool = true,
                               selection: Set<Int> = []) -> NSImage {
        let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 380))
        canvas.wantsLayer = true
        canvas.layer?.backgroundFilters = nil

        // 模拟壁纸
        let wall = WallpaperLayerView(frame: canvas.bounds, light: lightWall)
        canvas.addSubview(wall)

        let view = ZoneContentView(zone: zone)
        view.frame = NSRect(x: 50, y: 40, width: zone.width, height: zone.height)
        view.setPreviewState(hovering: hovering, focused: focused, hideBlur: hideBlur)
        view.setPreviewSelection(selection)
        view.alphaValue = opacity
        canvas.addSubview(view)

        canvas.layoutSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()

        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else {
            return NSImage(size: canvas.bounds.size)
        }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let image = NSImage(size: canvas.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

/// 模拟桌面壁纸的渐变底
private final class WallpaperLayerView: NSView {
    private let light: Bool
    init(frame: NSRect, light: Bool) {
        self.light = light
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let colors: [CGColor]
        if light {
            colors = [
                NSColor(srgbRed: 0.95, green: 0.96, blue: 0.99, alpha: 1).cgColor,
                NSColor(srgbRed: 0.90, green: 0.92, blue: 0.97, alpha: 1).cgColor,
                NSColor(srgbRed: 0.93, green: 0.90, blue: 0.95, alpha: 1).cgColor
            ]
        } else {
            colors = [
                NSColor(srgbRed: 0.10, green: 0.12, blue: 0.26, alpha: 1).cgColor,
                NSColor(srgbRed: 0.22, green: 0.20, blue: 0.40, alpha: 1).cgColor,
                NSColor(srgbRed: 0.34, green: 0.18, blue: 0.34, alpha: 1).cgColor
            ]
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: [0, 0.55, 1]) else { return }
        ctx.drawLinearGradient(gradient,
                               start: CGPoint(x: 0, y: bounds.maxY),
                               end: CGPoint(x: bounds.maxX, y: 0),
                               options: [])
    }
}
