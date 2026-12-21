import SwiftUI
import Combine
import ServiceManagement

@main
enum Entry {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        guard let command = arguments.first, command.hasPrefix("--") else {
            NestApp.main()
            return
        }
        do {
            switch command {
            case "--check":
                print(Sync.check())
                if Sync.store.bool(forKey: "failed") { exit(1) }
            case "--enable": try Sync.enable(true)
            case "--disable": try Sync.enable(false)
            case "--status":
                print("自动同步", Sync.service.status == .enabled ? "已开启" : "未开启")
                print("主微信", try Version.primary().label)
                for clone in Clone.all() {
                    print(clone.display, clone.bundleID, clone.version.label, clone.process == nil ? "已退出" : "运行中")
                }
                print(Sync.store.string(forKey: "result") ?? "尚未检查")
            case "--validate":
                for theme in Theme.allCases { try IconPair(theme).verify() }
                for clone in Clone.all() {
                    try Installer.install(clone.id, mode: .rebuild(clone), icons: clone.icons(), validateOnly: true)
                    print(clone.id, "校验通过")
                }
                print("内置图标校验通过")
            default: throw Problem("无法识别参数 \(command)")
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Manager.shared.busy == nil ? .terminateNow : .terminateCancel
    }
}

struct NestApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var manager = Manager.shared
    var body: some Scene {
        Window("微信分身", id: "manager") {
            Dashboard(manager: manager)
                .frame(minWidth: 840, minHeight: 590)
                .tint(.leaf)
                .interactiveDismissDisabled(manager.busy != nil)
                .onAppear {
                    manager.refresh()
                    manager.checkAppUpdate()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    if manager.busy == nil { manager.refresh() }
                    manager.checkAppUpdate()
                }
                .onReceive(Timer.publish(every: 15 * 60, on: .main, in: .common).autoconnect()) { _ in
                    manager.checkAppUpdate()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                    .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))) { note in
                    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                       app.bundleIdentifier?.hasPrefix("com.tencent.") == true, manager.busy == nil { manager.refresh() }
                }
        }
        .defaultSize(width: 884, height: 625)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(manager.checkingApp ? "正在检查更新…" : "检查微信分身更新…") {
                    manager.checkAppUpdate(manual: true)
                }.disabled(manager.checkingApp || !manager.canUpdateApp)
                Button("更新日志") { manager.showChangelog = true }
                    .disabled(manager.busy != nil || manager.adding || manager.appUpdate != nil || manager.showChangelog)
            }
            CommandGroup(replacing: .newItem) {
                Button("新建分身…") { manager.adding = true }.keyboardShortcut("n")
                    .disabled(manager.busy != nil || manager.adding || manager.showChangelog || manager.changed || manager.primary == nil)
                Button("刷新列表") { manager.refresh() }.keyboardShortcut("r")
                    .disabled(manager.busy != nil || manager.adding)
            }
        }
    }
}
