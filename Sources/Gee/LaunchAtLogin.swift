import Foundation

/// 开机自启动：写一个用户级 LaunchAgent，登录时用 open 拉起 app 自身。
/// 用 LaunchAgent 而不是 SMAppService，是因为 Gee 是 ad-hoc 签名、且可能放在桌面或任意目录。
enum LaunchAtLogin {

    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.evan.gee.launcher.plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: agentURL.path)
    }

    /// 当前登记的启动路径（用于判断是否指向已被移动的旧位置）
    static var registeredAppPath: String? {
        guard let data = try? Data(contentsOf: agentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String]
        else { return nil }
        return args.last
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: agentURL)
            return true
        }

        let appPath = Bundle.main.bundlePath
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>com.evan.gee.launcher</string>
            <key>ProgramArguments</key>
            <array>
                <string>/usr/bin/open</string>
                <string>-a</string>
                <string>\(appPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
            <key>ProcessType</key>
            <string>Interactive</string>
        </dict>
        </plist>
        """

        do {
            try fm.createDirectory(at: agentURL.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try plist.write(to: agentURL, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// app 被移动过时，把启动路径更新到当前位置
    static func refreshIfNeeded() {
        guard isEnabled, registeredAppPath != Bundle.main.bundlePath else { return }
        setEnabled(true)
    }
}