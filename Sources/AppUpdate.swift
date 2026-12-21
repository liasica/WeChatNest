import Foundation

struct AppUpdate: Identifiable {
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int
            let digest: String?
        }

        let tagName: String
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private static let identifier = "com.liasica.wxnest"
    private static let repository = "liasica/WeChatNest"
    let version: String
    let notes: [String]
    var id: String { version }
    var releaseURL: URL { URL(string: "https://github.com/\(Self.repository)/releases/tag/v\(version)")! }
    private let archive: URL
    private let size: Int
    private let digest: String
    private var reminderKey: String { "appUpdate.remindAfter.\(version)" }
    var deferred: Bool {
        let date = UserDefaults.standard.object(forKey: reminderKey) as? Date
        return (date ?? .distantPast) > Date()
    }

    func remindLater() {
        UserDefaults.standard.set(Date().addingTimeInterval(24 * 3600), forKey: reminderKey)
    }

    static func latest() async throws -> AppUpdate? {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("WeChatNest/\(current)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Problem("无法获取 GitHub 发布信息，请稍后重试。")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let release = try? decoder.decode(Release.self, from: data),
              !release.draft, !release.prerelease,
              release.tagName.wholeMatch(of: #/v[0-9]+\.[0-9]+\.[0-9]+/#) != nil,
              current.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil else {
            throw Problem("无法识别微信分身的版本信息。")
        }
        let version = String(release.tagName.dropFirst())
        guard version.compare(current, options: .numeric) == .orderedDescending else { return nil }
        let name = "WeChatNest_\(version).zip"
        guard let asset = release.assets.first(where: { $0.name == name }),
              asset.size > 0, let digest = asset.digest,
              digest.wholeMatch(of: #/sha256:[a-f0-9]{64}/#) != nil else {
            throw Problem("微信分身 \(version) 缺少安装包或 SHA-256 校验值。")
        }
        let archive = URL(string: "https://github.com/\(repository)/releases/download/\(release.tagName)/\(name)")!
        return AppUpdate(version: version, notes: releaseNotes(release.body), archive: archive, size: asset.size, digest: digest)
    }

    private static func releaseNotes(_ body: String?) -> [String] {
        let lines = (body ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let start = lines.firstIndex(of: "## 更新内容").map { $0 + 1 } ?? 0
        return lines.dropFirst(start)
            .prefix { $0 != "## 安装说明" && !$0.hasPrefix("**Full Changelog**") }
            .filter { !$0.isEmpty && !$0.hasPrefix("适用于 macOS ") }
            .map { $0.replacingOccurrences(of: "`", with: "") }
    }

    func install(progress: @MainActor (String) -> Void) async throws {
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        guard target.pathExtension == "app", files.isWritableFile(atPath: parent.path) else {
            throw Problem("当前位置无法安装更新，请将「微信分身」移到可写的「应用程序」文件夹后重试。")
        }
        let (zip, response) = try await URLSession.shared.download(for: URLRequest(url: archive, timeoutInterval: 60))
        defer { try? files.removeItem(at: zip) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
            throw Problem("无法下载微信分身 \(version)，请稍后重试。")
        }
        await progress("正在校验微信分身 \(version)")
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        guard data.count == size, "sha256:" + data.fingerprint == digest else {
            throw Problem("安装包的大小或 SHA-256 校验值不符，请重新检查更新。")
        }

        let folder = parent.appendingPathComponent(".wxnest-update-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var cleanup = true
        defer { if cleanup { try? files.removeItem(at: folder) } }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        let staged = folder.appendingPathComponent("微信分身.app")
        try Self.verify(staged, version: version)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=identifier \"\(Self.identifier)\"", staged.path])

        await progress("正在安装并重新打开微信分身")
        try Installer.exclusive {
            try Self.verify(target, version: Self.current)
            guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw Problem("无法替换微信分身，\(String(cString: strerror(errno)))")
            }
            do {
                try run("/usr/bin/open", ["-n", target.path])
            } catch {
                guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                    cleanup = false
                    throw Problem("新版启动失败，无法恢复原版本。请在访达中取回原应用，路径为 \(staged.path)")
                }
                throw Problem("新版启动失败，已恢复原版本。\(error.localizedDescription)")
            }
        }
    }

    private static func verify(_ app: URL, version: String) throws {
        let info = try plist(app.appendingPathComponent("Contents/Info.plist"))
        let executable = app.appendingPathComponent("Contents/MacOS/微信分身")
        guard app.resolvingSymlinksInPath().path == app.path,
              executable.resolvingSymlinksInPath().path == executable.path,
              files.isExecutableFile(atPath: executable.path),
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleIdentifier"] as? String == identifier,
              info["CFBundleExecutable"] as? String == "微信分身",
              info["CFBundleShortVersionString"] as? String == version else {
            throw Problem("微信分身的应用标识、路径或版本不符，已取消更新。")
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        if let minimum = info["LSMinimumSystemVersion"] as? String,
           minimum.compare(system, options: .numeric) == .orderedDescending {
            throw Problem("微信分身 \(version) 需要 macOS \(minimum) 或更高版本。")
        }
    }
}
