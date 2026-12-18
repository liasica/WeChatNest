import AppKit

enum Storage {
    static let key = "com.apple.security.temporary-exception.files.absolute-path.read-write"
    static let folder = "xwechat_files"

    static func container(_ name: String) -> URL {
        files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/com.tencent.\(name)")
    }

    static func retained(_ name: String) -> String? {
        UserDefaults.standard.string(forKey: "removed.\(name)")
    }

    static func entry(_ name: String) -> URL {
        container(name).appendingPathComponent("Data/Documents/\(folder)")
    }

    static func destination(_ parent: URL, name: String) -> URL {
        parent.resolvingSymlinksInPath().appendingPathComponent(name).appendingPathComponent(folder)
    }

    @MainActor
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择聊天记录所在文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        return panel.runModal() == .OK ? panel.url?.resolvingSymlinksInPath() : nil
    }

    static func location(_ path: URL?) -> String {
        guard let path else { return "默认位置（独立沙盒）" }
        return (path.path as NSString).abbreviatingWithTildeInPath
    }

    static func exists(_ url: URL) -> Bool {
        (try? files.attributesOfItem(atPath: url.path)) != nil
    }

    static func directory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return files.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func validate(_ url: URL, name: String) throws {
        let owner = url.deletingLastPathComponent()
        let parent = owner.deletingLastPathComponent()
        let containers = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers")
        guard url.lastPathComponent == folder, owner.lastPathComponent == name, Clone.valid(name),
              url.path.hasPrefix("/"), url.standardizedFileURL.path == url.path,
              !url.path.hasPrefix(containers.path + "/"), !url.path.contains(".app/"),
              !url.path.contains("/\(folder)/"), url.resolvingSymlinksInPath().path == url.path else {
            throw Problem("请选择分身容器和应用包之外的独立文件夹。")
        }
        for part in [parent, owner, url] where exists(part) {
            guard directory(part), part.resolvingSymlinksInPath().path == part.path,
                  (try files.attributesOfItem(atPath: part.path))[.type] as? FileAttributeType == .typeDirectory else {
                throw Problem("聊天记录路径中存在文件或软链接，请选择其他文件夹。")
            }
        }
        guard directory(parent), files.isWritableFile(atPath: parent.path) else {
            throw Problem("聊天记录位置不可用，请连接磁盘并检查文件夹权限。")
        }
    }

    static func checkAvailable(_ clone: Clone) throws {
        guard let path = clone.chat else { return }
        try checkLink(clone.id, to: path)
    }

    static func checkLink(_ name: String, to path: URL) throws {
        try validate(path, name: name)
        guard directory(path), files.isWritableFile(atPath: path.path),
              try files.destinationOfSymbolicLink(atPath: entry(name).path) == path.path else {
            throw Problem("聊天记录目录未连接，请检查磁盘和文件夹。")
        }
    }

    private static func detach(_ link: URL, target: URL) throws {
        guard try files.destinationOfSymbolicLink(atPath: link.path) == target.path,
              unlink(link.path) == 0 else { throw Problem("聊天记录链接已变化或无法移除。") }
    }

    // 仅在用户提交存储位置时操作独立目录，安装失败时按相反顺序撤销移动
    static func changing(_ name: String, from old: URL?, to new: URL?, commit: () throws -> Void) throws {
        guard old?.path != new?.path else { return try commit() }
        let link = entry(name)
        let docs = link.deletingLastPathComponent()
        for component in [container(name), docs.deletingLastPathComponent(), docs] where exists(component) {
            guard component.resolvingSymlinksInPath().path == component.path else {
                throw Problem("分身容器中的文稿目录不能是软链接。")
            }
        }
        if let old {
            try checkLink(name, to: old)
        } else if exists(link) {
            guard link.resolvingSymlinksInPath().path == link.path, directory(link) else {
                throw Problem("检测到已有的自定义存储位置，请先确认原目录。")
            }
        }
        if let new {
            try validate(new, name: name)
            guard !exists(new) else { throw Problem("目标目录已存在，请选择其他位置，避免覆盖已有记录。") }
            try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try files.createDirectory(at: docs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let source = old ?? link, destination = new ?? link
        let hadData = exists(source)
        var detached = false, moved = false, attached = false
        do {
            if let old { try detach(link, target: old); detached = true }
            if hadData { try files.moveItem(at: source, to: destination) }
            else { try files.createDirectory(at: destination, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
            moved = true
            if let new { try files.createSymbolicLink(at: link, withDestinationURL: new); attached = true }
            try commit()
        } catch {
            let cause = error
            do {
                if attached, let new { try detach(link, target: new) }
                if moved {
                    if hadData { try files.moveItem(at: destination, to: source) }
                    else if rmdir(destination.path) != 0 { throw Problem("新目录非空") }
                }
                if detached, let old { try files.createSymbolicLink(at: link, withDestinationURL: old) }
            } catch {
                throw Problem("迁移未完成，请检查 \(source.path) 和 \(destination.path) 后再打开分身。\(error.localizedDescription)")
            }
            throw cause
        }
    }
}
