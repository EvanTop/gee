import AppKit

let application = NSApplication.shared

// 离屏渲染模式：Gee --render-preview <输出目录>
if let index = CommandLine.arguments.firstIndex(of: "--render-preview"),
   CommandLine.arguments.count > index + 1 {
    application.setActivationPolicy(.prohibited)
    let output = CommandLine.arguments[index + 1]
    exit(PreviewRenderer.run(outputDirectory: output))
}

// 排序自检：Gee --sort-test <目录>
if let index = CommandLine.arguments.firstIndex(of: "--sort-test"),
   CommandLine.arguments.count > index + 1 {
    let directory = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
    for mode in ZoneSortMode.allCases {
        for ascending in [true, false] {
            let names = FileOps.contents(of: directory, sort: mode, ascending: ascending)
                .prefix(4).map(\.lastPathComponent).joined(separator: " | ")
            print("\(mode.rawValue) \(mode.ascendingLabel(ascending)): \(names)")
        }
    }
    exit(0)
}

let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
