import AppKit
import Foundation

enum Installer {
    enum Mode {
        case create
        case rebuild(Clone)
        case icons(Clone)
    }

    private static let sign = "/usr/bin/codesign"
    private static let preserve = "--preserve-metadata=identifier,entitlements,flags,runtime"
    private static let requirement = "anchor apple generic and identifier \"\(officialID)\" and certificate leaf[subject.OU] = \"\(team)\""

    // 分身禁用安装服务，`Sparkle` 仅可通过独立的 `Downloader.xpc` 下载，微信未附带该服务
    private static let updatePolicy = [
        "SUEnableAutomaticChecks": false,
        "SUAutomaticallyUpdate": false,
        "SUAllowsAutomaticUpdates": false,
        "SUEnableInstallerLauncherService": false,
        "SUEnableDownloaderService": true
    ]

    static func hasUpdatePolicy(_ app: URL) throws -> Bool {
        let info = try plist(app.appendingPathComponent("Contents/Info.plist"))
        return updatePolicy.allSatisfy { info[$0.key] as? Bool == $0.value }
    }

    static func exclusive<T>(_ work: () throws -> T) throws -> T {
        let root = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("wxnest")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let fd = open(root.appendingPathComponent("install.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Problem("无法创建分身操作锁") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Problem("正在处理其他分身，请稍后再试。") }
        return try work()
    }

    static func remove(_ clone: Clone) throws {
        try exclusive {
            try clone.confirmIdentity()
            guard clone.process == nil else { throw Problem("请先退出 \(clone.id)") }
            try files.trashItem(at: clone.url, resultingItemURL: nil)
            UserDefaults.standard.set(clone.chat?.path ?? "", forKey: "removed.\(clone.id)")
        }
    }

    static func install(_ name: String, mode: Mode, icons: IconPair, chinese: String? = nil, chat: URL? = nil, validateOnly: Bool = false,
                        progress: (String) -> Void = { _ in }) throws {
        try exclusive {
            guard Clone.valid(name) else { throw Problem("名称仅可包含英文字母、数字和连字符，且不能与主微信相同。") }
            try icons.verify()
            let target = Clone.url(for: name)
            let source: URL
            let previous: Clone?
            let existingIconsOnly: Bool
            var retained: URL?
            switch mode {
            case .create:
                let entry = AppName(chinese: chinese ?? "", english: name)
                if let issue = entry.issue ?? entry.storageIssue(chat) { throw Problem(issue) }
                if let chat, Storage.retained(name) != nil {
                    try Storage.checkLink(name, to: chat)
                    retained = chat
                }
                source = primaryURL
                previous = nil
                existingIconsOnly = false
            case .rebuild(let clone):
                source = primaryURL
                previous = clone
                existingIconsOnly = false
            case .icons(let clone):
                source = clone.url
                previous = clone
                existingIconsOnly = true
            }
            let display = chinese ?? previous?.display ?? ""
            let storage: URL?
            if case .rebuild(let current) = mode { storage = current.chat } else { storage = chat }
            if let storage { try Storage.validate(storage, name: name) }
            if let previous { try Storage.checkAvailable(previous) }
            guard AppName.validDisplay(display) else { throw Problem("请填写有效的中文显示名。") }
            let bundle = "com.tencent." + name
            if let previous {
                guard previous.id == name, previous.process == nil || validateOnly else { throw Problem("请先退出 \(name)") }
                try previous.confirmIdentity()
            }
            let version = try existingIconsOnly ? Version(source, expected: bundle) : Version.primary()
            let temp = applicationFolder.appendingPathComponent(".wxnest-\(UUID().uuidString)")
            try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: temp) }
            let staged = temp.appendingPathComponent(name + ".app")
            progress("正在准备 \(name)")
            try run("/usr/bin/ditto", [source.path, staged.path])
            let rights = temp.appendingPathComponent("rights.plist")
            if existingIconsOnly {
                try run(sign, ["--verify", "--strict=symlinks", "--deep", "-R=identifier \"\(bundle)\"", staged.path])
            } else {
                try run(sign, ["--verify", "--strict", "--deep", "-R=" + requirement, staged.path])
                guard try Version(staged, expected: officialID) == version else { throw Problem("主微信版本发生变化，请重试。") }
                try prepareRights(staged, bundle: bundle, rights: rights)
            }
            try configure(staged, name: name, bundle: bundle)
            try localize(staged, chinese: display, english: name)
            if existingIconsOnly {
                let current = try run(sign, ["-d", "--entitlements", "-", "--xml", staged.path], stdoutOnly: true)
                try Data(current.utf8).write(to: rights)
            }
            var permissions = try plist(rights)
            if let storage { permissions[Storage.key] = [storage.path + "/"] }
            else { permissions.removeValue(forKey: Storage.key) }
            try save(permissions, to: rights)
            progress("正在设置图标")
            try installIcons(icons, in: staged, display: display, storage: storage)
            progress("正在签名并校验 \(name)")
            if !existingIconsOnly {
                try run(sign, ["--force", "--deep", "--sign", "-", preserve, staged.path])
            }
            try run(sign, ["--force", "--sign", "-", "-i", bundle, "--options", "runtime", "--entitlements", rights.path, staged.path])
            try run(sign, ["--verify", "--strict", "--deep", "-R=identifier \"\(bundle)\"", staged.path])
            try verifyRights(staged, bundle: bundle, storage: storage)
            guard try hasUpdatePolicy(staged) else { throw Problem("分身自动更新设置校验失败") }
            guard try Version(staged, expected: bundle) == version,
                  try StatusResource(staged).image() == icons.menu,
                  let image = NSImage(data: icons.dock),
                  NSWorkspace.shared.setIcon(image, forFile: staged.path, options: []) else {
                throw Problem("分身版本或图标校验失败")
            }
            // 访达用目录属性和资源分支保存透明图标
            try run(sign, ["--verify", "--deep", "--strict=symlinks", staged.path])
            if validateOnly { return }
            if !existingIconsOnly, try Version.primary() != version { throw Problem("主微信已经更新，请重试。") }
            if let previous {
                guard try Clone.read(name) == previous, previous.process == nil else { throw Problem("\(name) 已启动或发生变化，保留现有分身。") }
            }
            let flags = UInt32(previous == nil ? RENAME_EXCL : RENAME_SWAP)
            let original = previous?.chat ?? retained
            if previous == nil && retained == nil && storage != nil && Storage.exists(Storage.entry(name)) {
                throw Problem("已有聊天记录，请先使用默认位置恢复分身。")
            }
            if previous != nil && original?.path != storage?.path { progress("正在迁移聊天记录") }
            try Storage.changing(name, from: original, to: storage) {
                guard previous?.process == nil else { throw Problem("分身正在使用，已取消安装。") }
                guard renamex_np(staged.path, target.path, flags) == 0 else {
                    throw Problem("无法安装 \(name)，\(String(cString: strerror(errno)))")
                }
            }
            UserDefaults.standard.removeObject(forKey: "removed.\(name)")
            // 交换后旧应用随临时目录一起清理，沙盒独立于应用包
            let registration = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            if (try? run(registration, ["-f", target.path])) != nil {
                refreshNotificationIcon(for: bundle)
            }
        }
    }

    // 通知中心按应用标识缓存各尺寸图标，`IconServices` 不可用时沿用常规注册
    private static func refreshNotificationIcon(for bundle: String) {
        guard let services = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY) else { return }
        defer { dlclose(services) }
        let initialize = NSSelectorFromString("initWithBundleIdentifier:")
        let prepare = NSSelectorFromString("prepareImagesForDescriptors:")
        let descriptors = NSSelectorFromString("icnsImageDescriptors")
        guard let iconType = NSClassFromString("ISBundleIdentifierIcon") as? NSObject.Type,
              iconType.instancesRespond(to: initialize), iconType.instancesRespond(to: prepare),
              let descriptorType = NSClassFromString("ISImageDescriptor") as? NSObject.Type,
              descriptorType.responds(to: descriptors),
              descriptorType.instancesRespond(to: NSSelectorFromString("setIgnoreCache:")),
              let sizes = descriptorType.perform(descriptors)?.takeUnretainedValue() as? [NSObject],
              let allocated = iconType.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              let icon = allocated.perform(initialize, with: bundle)?.takeRetainedValue() as? NSObject else { return }
        for size in sizes { size.setValue(true, forKey: "ignoreCache") }
        icon.perform(prepare, with: sizes)
    }

    private static func prepareRights(_ app: URL, bundle: String, rights: URL) throws {
        let xml = try run(sign, ["-d", "--entitlements", "-", "--xml", app.path], stdoutOnly: true)
            .replacingOccurrences(of: "\(team).\(officialID)", with: "\(team).\(bundle)")
            .replacingOccurrences(of: "\(officialID)-spk", with: "\(bundle)-spk")
        try Data(xml.utf8).write(to: rights)
    }

    private static func configure(_ app: URL, name: String, bundle: String) throws {
        let infoURL = app.appendingPathComponent("Contents/Info.plist")
        var info = try plist(infoURL)
        info["CFBundleIdentifier"] = bundle
        info["CFBundleName"] = name
        info["CFBundleDisplayName"] = name
        info["CFBundleIconFile"] = "WeChatXIcon.icns"
        info.removeValue(forKey: "CFBundleIconName")
        for (key, value) in updatePolicy { info[key] = value }
        try save(info, to: infoURL)
    }

    private static func localize(_ app: URL, chinese: String, english: String) throws {
        let resources = app.appendingPathComponent("Contents/Resources")
        for folder in try files.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil) where folder.pathExtension == "lproj" {
            let file = folder.appendingPathComponent("InfoPlist.strings")
            if !files.fileExists(atPath: file.path) { continue }
            guard file.resolvingSymlinksInPath().path == file.path else { throw Problem("无效的本地化资源路径") }
            var names = try plist(file)
            let display = folder.lastPathComponent.hasPrefix("zh") ? chinese : english
            names["CFBundleDisplayName"] = display
            names["CFBundleName"] = display
            try save(names, to: file)
        }
    }

    private static func verifyRights(_ app: URL, bundle: String, storage: URL?) throws {
        let xml = try run(sign, ["-d", "--entitlements", "-", "--xml", app.path], stdoutOnly: true)
        let info = try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? Plist
        guard info?[Storage.key] as? [String] == storage.map({ [$0.path + "/"] }),
              info?["com.apple.security.app-sandbox"] as? Bool == true,
              info?["com.apple.application-identifier"] as? String == "\(team).\(bundle)",
              (info?["com.apple.security.application-groups"] as? [String])?.contains("\(team).\(bundle)") == true,
              !xml.contains("\(team).\(officialID)<") else { throw Problem("分身的独立沙盒或应用组校验失败") }
    }

    private static func installIcons(_ icons: IconPair, in app: URL, display: String, storage: URL?) throws {
        let oldIcon = app.appendingPathComponent("Icon\r")
        if files.fileExists(atPath: oldIcon.path) {
            try files.removeItem(at: oldIcon)
            try run("/usr/bin/xattr", ["-d", "com.apple.FinderInfo", app.path])
        }
        let resources = app.appendingPathComponent("Contents/Resources")
        let resource = try StatusResource(app)
        try resource.install(icons.menu, in: app)
        if resource.relativePath.hasSuffix(".dylib") {
            try run(sign, ["--force", "--sign", "-", preserve, app.appendingPathComponent(resource.relativePath).path])
        }
        for file in ["WeChatXIcon.icns", "AppIcon.icns"] {
            try icons.dock.write(to: resources.appendingPathComponent(file), options: .atomic)
        }
        try icons.menu.write(to: resources.appendingPathComponent("WXNestMenu.png"), options: .atomic)
        let manifest = ["app_icon": icons.dock.fingerprint, "status_icon": icons.menu.fingerprint, "resource": resource.relativePath, "chinese": display, "chat": storage?.path ?? ""]
        try JSONEncoder().encode(manifest).write(to: app.appendingPathComponent(markerPath), options: .atomic)
    }
}
