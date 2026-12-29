import AppKit
import Foundation

/// 更新状态：检查中、已最新、有新版本、下载中、待安装、失败
enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case available(latest: String, download: URL?, page: URL)
    case downloading(latest: String, progress: Double)
    case ready(latest: String, file: URL)
    case failed(message: String)
}

/// 版本更新：从 GitHub Releases 读取最新版本，支持检查、下载、替换并重启。
final class UpdateChecker {

    static let shared = UpdateChecker()

    static let repositoryURL = URL(string: "https://github.com/EvanTop/gee")!
    static let releasesPageURL = URL(string: "https://github.com/EvanTop/gee/releases")!
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/EvanTop/gee/releases/latest")!
    /// 仓库内 releases/ 目录：在还没建 GitHub Release 时用作安装包来源
    private static let bundledDMGDirectoryAPI = URL(string: "https://api.github.com/repos/EvanTop/gee/contents/releases")!

    /// 状态变化通知（主线程投递）
    static let stateDidChange = Notification.Name("Gee.updateStateDidChange")

    private static let lastCheckKey = "Gee.lastUpdateCheckAt"
    /// 自动检查的最小间隔，避免每次启动都打 GitHub
    private static let automaticInterval: TimeInterval = 6 * 3600

    private(set) var state: UpdateState = .idle {
        didSet {
            NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        }
    }

    private var isBusy = false
    private var progressTimer: Timer?
    private var lastCheckedAt: TimeInterval = 0

    private init() {}

    // MARK: - 版本号

    /// 当前运行版本，取自 Info.plist，设置窗口与关于窗口共用同一来源
    static var currentVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if let short, !short.isEmpty { return short }
        return "1.0"
    }

    static var currentVersionText: String { "v\(currentVersion)" }

    /// 取出纯版本数字串：兼容 `v1.0`、`Gee_v1.0`、`Gee-1.0` 这类 tag
    private static func normalized(_ tag: String) -> String {
        let text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = text.firstIndex(where: { $0.isNumber }) else { return "" }
        return String(text[start...])
    }

    /// 逐段比较版本号，segment 多者更大
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let left = segments(of: candidate)
        let right = segments(of: current)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func segments(of version: String) -> [Int] {
        version
            .split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" })
            .map { part -> Int in
                let digits = part.prefix { $0.isNumber }
                return Int(digits) ?? 0
            }
    }

    // MARK: - 检查更新

    /// 启动时调用：距上次检查超过间隔才真正发起
    func checkAutomaticallyIfNeeded() {
        checkIfStale(Self.automaticInterval)
    }

    /// 面板打开时调用：距上次检查超过 interval 才真正发起，避免频繁打 GitHub
    func checkIfStale(_ interval: TimeInterval = 600) {
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        let now = Date().timeIntervalSince1970
        guard last <= 0 || now - last >= interval else {
            if case .idle = state { state = .upToDate(current: Self.currentVersion) }
            return
        }
        check()
    }

    func check() {
        guard !isBusy else { return }
        isBusy = true
        lastCheckedAt = Date().timeIntervalSince1970
        UserDefaults.standard.set(lastCheckedAt, forKey: Self.lastCheckKey)
        state = .checking

        // 两个来源同时查：GitHub Release（正式发布）与仓库内的 releases/ 目录（未建 Release 时的备用通道）
        let group = DispatchGroup()
        var release: RemoteRelease?
        var bundled: RemoteRelease?

        group.enter()
        fetchLatestRelease { result in
            release = try? result.get()
            group.leave()
        }
        group.enter()
        fetchBundledDMG { value in
            bundled = value
            group.leave()
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let candidates = [release, bundled].compactMap { $0 }
            let best = candidates.max { Self.isVersion($1.latest, newerThan: $0.latest) }
            self.isBusy = false
            guard let best else {
                // 两条通道都没有可用安装包：视为已是最新，不报错打扰用户
                self.state = .upToDate(current: Self.currentVersion)
                return
            }
            if Self.isVersion(best.latest, newerThan: Self.currentVersion) {
                self.state = .available(latest: best.latest, download: best.download, page: best.page)
            } else {
                self.state = .upToDate(current: Self.currentVersion)
            }
        }
    }

    private struct RemoteRelease {
        let latest: String
        let download: URL?
        let page: URL
    }

    /// 正式通道：GitHub Releases 的最新发布
    private func fetchLatestRelease(completion: @escaping (Result<RemoteRelease, Error>) -> Void) {
        var request = URLRequest(url: Self.latestReleaseAPI)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Gee/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                completion(.failure(UpdateError.invalidResponse))
                return
            }

            let latest = Self.normalized(tag)
            let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? Self.releasesPageURL

            var download: URL?
            for asset in (json["assets"] as? [[String: Any]] ?? []) {
                guard let name = asset["name"] as? String, name.lowercased().hasSuffix(".dmg") else { continue }
                if let raw = asset["browser_download_url"] as? String, let url = URL(string: raw) {
                    download = url
                    break
                }
            }
            completion(.success(RemoteRelease(latest: latest, download: download, page: page)))
        }.resume()
    }

    /// 备用通道：仓库 releases/ 目录里的 Gee-x.y.z.dmg（还没建 Release 时也能更新）
    private func fetchBundledDMG(completion: @escaping (RemoteRelease?) -> Void) {
        var request = URLRequest(url: Self.bundledDMGDirectoryAPI)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Gee/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, _, error in
            guard error == nil,
                  let data,
                  let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                completion(nil)
                return
            }

            var best: (version: String, url: URL)?
            for item in items {
                guard let name = item["name"] as? String,
                      name.lowercased().hasSuffix(".dmg"),
                      name.lowercased().hasPrefix("gee-"),
                      let raw = item["download_url"] as? String,
                      let url = URL(string: raw) else { continue }
                let base = (name as NSString).deletingPathExtension
                let version = Self.normalized(String(base.dropFirst(4)))
                guard !version.isEmpty else { continue }
                if let current = best, !Self.isVersion(version, newerThan: current.version) { continue }
                best = (version, url)
            }

            guard let best else {
                completion(nil)
                return
            }
            completion(RemoteRelease(latest: best.version, download: best.url, page: Self.releasesPageURL))
        }.resume()
    }

    private enum UpdateError: LocalizedError {
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "返回内容无法解析"
            }
        }
    }

    // MARK: - 下载

    func download() {
        guard case let .available(latest, url, _) = state else { return }
        guard let url else {
            openReleasesPage()
            return
        }
        state = .downloading(latest: latest, progress: 0)

        let task = URLSession.shared.downloadTask(with: url) { [weak self] tempURL, _, error in
            guard let self else { return }

            self.stopProgressPolling()

            func finish(_ next: UpdateState) {
                DispatchQueue.main.async { self.state = next }
            }

            if let error {
                finish(.failed(message: "下载失败：\(error.localizedDescription)"))
                return
            }
            guard let tempURL else {
                finish(.failed(message: "下载失败：安装包为空"))
                return
            }

            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("Gee-\(latest).dmg")
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.moveItem(at: tempURL, to: destination)
            } catch {
                do {
                    try FileManager.default.copyItem(at: tempURL, to: destination)
                } catch {
                    finish(.failed(message: "下载失败：无法保存安装包"))
                    return
                }
            }
            finish(.ready(latest: latest, file: destination))
        }
        startProgressPolling(task, latest: latest)
        task.resume()
    }

    private func startProgressPolling(_ task: URLSessionTask, latest: String) {
        stopProgressPolling()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self, weak task] _ in
            guard let self, let task else { return }
            let progress = task.progress.fractionCompleted
            DispatchQueue.main.async {
                if case let .downloading(current, _) = self.state, current == latest {
                    self.state = .downloading(latest: latest, progress: progress)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressPolling() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    // MARK: - 安装

    /// 下载完成后替换当前 app 并重启；失败时回滚保留原应用
    func installAndRelaunch() {
        guard case let .ready(latest, dmg) = state else { return }

        let target = Bundle.main.bundleURL
        let writable = FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path)
        guard writable else {
            state = .failed(message: "当前目录不可写，请把 Gee 放在 Applications 或个人文件夹后再更新")
            return
        }

        state = .downloading(latest: latest, progress: 1.0)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            guard let mount = Self.attach(dmg) else {
                DispatchQueue.main.async { self.state = .failed(message: "安装失败：更新包无法挂载") }
                return
            }
            guard let source = Self.appInside(volume: mount) else {
                _ = Self.detach(mount)
                DispatchQueue.main.async { self.state = .failed(message: "安装失败：更新包里没有 Gee.app") }
                return
            }

            do {
                let script = try Self.writeInstallScript(source: source, target: target, volume: mount)
                try Self.launchInstaller(script: script,
                                         arguments: ["\(ProcessInfo.processInfo.processIdentifier)",
                                                     source.path,
                                                     target.path,
                                                     mount.path])
                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            } catch {
                _ = Self.detach(mount)
                DispatchQueue.main.async {
                    self.state = .failed(message: "安装失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private static func attach(_ dmg: URL) -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", dmg.path, "-nobrowse", "-noautoopen", "-readonly", "-plist"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = try? PropertySetDecoder.decode(data) else { return nil }
        for entity in plist {
            guard let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty else { continue }
            return URL(fileURLWithPath: mountPoint, isDirectory: true)
        }
        return nil
    }

    private static func appInside(volume: URL) -> URL? {
        let contents = (try? FileManager.default.contentsOfDirectory(at: volume,
                                                                    includingPropertiesForKeys: nil)) ?? []
        return contents.first { $0.pathExtension == "app" }
    }

    @discardableResult
    private static func detach(_ volume: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["detach", volume.path, "-quiet"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func writeInstallScript(source: URL, target: URL, volume: URL) throws -> URL {
        let script = """
        #!/bin/sh
        # 由 Gee 更新流程生成：等旧进程退出后替换应用并重启
        PID="$1"
        SRC="$2"
        DEST="$3"
        VOL="$4"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -gt 150 ]; then break; fi
            sleep 0.2
        done

        BACKUP="${DEST}.old-$(date +%s)"
        if [ -d "$DEST" ]; then
            mv "$DEST" "$BACKUP" || exit 1
        fi

        if ! ditto "$SRC" "$DEST"; then
            if [ -d "$BACKUP" ] && [ ! -d "$DEST" ]; then
                mv "$BACKUP" "$DEST"
            fi
            exit 1
        fi

        xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
        hdiutil detach "$VOL" -quiet 2>/dev/null || true
        open "$DEST"

        if [ -d "$BACKUP" ]; then
            mkdir -p "$HOME/.Trash"
            mv "$BACKUP" "$HOME/.Trash/" 2>/dev/null || true
        fi
        """
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gee-install-\(UUID().uuidString).sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static func launchInstaller(script: URL, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    // MARK: - 外链

    func openReleasesPage() {
        open(Self.releasesPageURL)
    }

    func openRepository() {
        open(Self.repositoryURL)
    }

    private func open(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config) { _, _ in }
    }
}

/// hdiutil -plist 输出的最小解析封装
private enum PropertySetDecoder {
    static func decode(_ data: Data) throws -> [[String: Any]] {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        if let array = plist as? [[String: Any]] {
            return array
        }
        if let dict = plist as? [String: Any], let entities = dict["system-entities"] as? [[String: Any]] {
            return entities
        }
        return []
    }
}
