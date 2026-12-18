import AppKit
import Foundation

let applicationFolder = URL(fileURLWithPath: "/Applications", isDirectory: true)
let primaryURL = applicationFolder.appendingPathComponent("WeChat.app")
let officialID = "com.tencent.xinWeChat"
let team = "5A4RE8SF68"
let markerPath = "Contents/Resources/WeChatXIcons.json"
let files = FileManager.default

typealias Plist = [String: Any]

func plist(_ url: URL) throws -> Plist {
    let data = try Data(contentsOf: url)
    guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? Plist else {
        throw Problem("无法读取 \(url.lastPathComponent)")
    }
    return dict
}

func save(_ dict: Plist, to url: URL) throws {
    try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: url, options: .atomic)
}

@discardableResult
func run(_ path: String, _ args: [String], stdoutOnly: Bool = false) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = stdoutOnly ? FileHandle.nullDevice : pipe
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let reason = result.split(separator: "\n").last.map(String.init) ?? "退出码 \(process.terminationStatus)"
        throw Problem("\(URL(fileURLWithPath: path).lastPathComponent) 执行失败，\(reason)")
    }
    return result
}

struct Version: Equatable, Comparable {
    let release: String
    let build: String
    var label: String { "\(release)（\(build)）" }

    init(_ app: URL, expected: String) throws {
        let info = try plist(app.appendingPathComponent("Contents/Info.plist"))
        guard info["CFBundleIdentifier"] as? String == expected,
              info["CFBundleExecutable"] as? String == "WeChat",
              let release = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String,
              !release.isEmpty, !build.isEmpty else {
            throw Problem("\(app.lastPathComponent) 的应用标识或版本无效")
        }
        self.release = release
        self.build = build
    }

    static func < (lhs: Version, rhs: Version) -> Bool {
        let order = lhs.release.compare(rhs.release, options: .numeric)
        return (order == .orderedSame ? lhs.build.compare(rhs.build, options: .numeric) : order) == .orderedAscending
    }

    static func primary() throws -> Version {
        guard files.fileExists(atPath: primaryURL.path) else { throw Problem("请将官方微信安装到「应用程序」文件夹。") }
        return try Version(primaryURL, expected: officialID)
    }
}

struct Clone: Identifiable, Equatable {
    let id: String
    let version: Version
    let inode: UInt64
    let manifest: [String: String]
    var chat: URL? {
        guard let path = manifest["chat"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    var display: String { manifest["chinese"] ?? id }
    var url: URL { Self.url(for: id) }
    var bundleID: String { "com.tencent." + id }

    static func url(for name: String) -> URL { applicationFolder.appendingPathComponent(name + ".app") }

    static func valid(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil
            && !["wechat", "xinwechat"].contains(name.lowercased()) && name.utf8.count <= 240
    }

    static func read(_ name: String) throws -> Clone {
        let path = url(for: name)
        guard valid(name), path.resolvingSymlinksInPath().path == path.path,
              let attributes = try? files.attributesOfItem(atPath: path.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let owner = attributes[.ownerAccountID] as? NSNumber, owner.uint32Value == getuid(),
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw Problem("无法确认 \(name) 的位置或所有者")
        }
        let marker = path.appendingPathComponent(markerPath)
        guard marker.resolvingSymlinksInPath().path == marker.path,
              let bytes = try? Data(contentsOf: marker),
              let dict = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let app = dict["app_icon"] as? String, let status = dict["status_icon"] as? String,
              app.count == 64, status.count == 64 else { throw Problem("找不到 \(name) 的分身清单") }
        return Clone(id: name, version: try Version(path, expected: "com.tencent." + name),
                     inode: inode.uint64Value, manifest: ["app_icon": app, "status_icon": status, "chinese": dict["chinese"] as? String ?? name, "chat": dict["chat"] as? String ?? ""])
    }

    static func all() -> [Clone] {
        let apps = (try? files.contentsOfDirectory(at: applicationFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return apps.compactMap { app -> Clone? in
            guard app.pathExtension == "app", files.fileExists(atPath: app.appendingPathComponent(markerPath).path) else { return nil }
            return try? read(app.deletingPathExtension().lastPathComponent)
        }.sorted {
            if $0.id == "WeChatX" || $1.id == "WeChatX" { return $0.id == "WeChatX" && $1.id != "WeChatX" }
            return $0.id.localizedStandardCompare($1.id) == .orderedAscending
        }
    }

    var process: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            !$0.isTerminated && $0.bundleURL?.path == url.path
        }
    }

    func icons() throws -> IconPair { try IconPair(app: url, manifest: manifest) }

    func confirmIdentity() throws {
        guard try Clone.read(id) == self else { throw Problem("\(id) 已发生变化，请刷新列表后重试。") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict=symlinks", "-R=identifier \"\(bundleID)\"", url.path])
    }
}

struct AppName: Identifiable, Equatable {
    let id = UUID()
    var chinese = ""
    var english = ""
    var bundle: String { "com.tencent." + english }
    var trimmed: AppName {
        AppName(chinese: chinese.trimmingCharacters(in: .whitespacesAndNewlines),
                english: english.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    static func validDisplay(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64 && !value.contains(where: { $0.isNewline || $0 == "/" || $0 == ":" || $0.isASCII && $0.asciiValue! < 32 })
    }
    var issue: String? {
        if !Self.validDisplay(chinese) { return "请填写有效的中文显示名。" }
        if !Clone.valid(english) || english.first?.isLetter != true {
            return "英文名须以字母开头，仅可使用英文字母、数字和连字符。"
        }
        if files.fileExists(atPath: Clone.url(for: english).path) { return "应用程序中已有同名应用。" }
        let group = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/\(team).\(bundle)")
        if Storage.retained(english) == nil && (Storage.exists(Storage.container(english)) || Storage.exists(group)) {
            return "已有其他应用使用此数据目录，请换一个英文名。"
        }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
           files.fileExists(atPath: app.path), !app.path.contains("/.Trash/") { return "包名已被其他应用占用。" }
        return nil
    }

    func storageIssue(_ chat: URL?) -> String? {
        if let saved = Storage.retained(english), saved != (chat?.path ?? "") {
            if saved.isEmpty { return "请先用默认位置恢复 \(english)，再更改聊天记录位置。" }
            let parent = URL(fileURLWithPath: saved).deletingLastPathComponent().deletingLastPathComponent()
            return "请先选择原文件夹 \(parent.path) 恢复 \(english)。"
        }
        return nil
    }
}
