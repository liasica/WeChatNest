import Foundation
import ServiceManagement

enum Sync {
    static let service = SMAppService.agent(plistName: "com.liasica.wxnest.sync.plist")
    static let store = UserDefaults.standard

    static func enable(_ enabled: Bool) throws {
        if enabled && service.status != .enabled { try service.register() }
        if !enabled && service.status != .notRegistered { try service.unregister() }
    }

    @discardableResult
    static func check(progress: (String) -> Void = { _ in }) -> String {
        var changed = 0
        var waiting = [String]()
        var errors = [String]()
        let clones = Clone.all()
        do {
            let primary = try Version.primary()
            for clone in clones where clone.version <= primary {
                do {
                    if clone.version == primary, try Installer.hasUpdatePolicy(clone.url) { continue }
                    if clone.process != nil {
                        waiting.append(clone.id)
                        continue
                    }
                    try Installer.install(clone.id, mode: .rebuild(clone), icons: clone.icons(), progress: progress)
                    changed += 1
                } catch {
                    errors.append("\(clone.id) 更新失败，\(error.localizedDescription)")
                }
            }
        } catch {
            errors.append(error.localizedDescription)
        }
        var messages = [String]()
        if changed > 0 { messages.append("已更新 \(changed) 个分身") }
        if !waiting.isEmpty { messages.append("等待 \(waiting.joined(separator: "、")) 退出后更新") }
        if messages.isEmpty && errors.isEmpty { messages.append(clones.isEmpty ? "暂无分身" : "版本已同步") }
        let result = (messages + errors).joined(separator: "\n")
        store.set(Date().timeIntervalSince1970, forKey: "checked")
        store.set(result, forKey: "result")
        store.set(!errors.isEmpty, forKey: "failed")
        return result
    }
}
