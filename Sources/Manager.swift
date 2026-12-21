import AppKit
import Combine
import SwiftUI
import ServiceManagement

enum Action: String, Identifiable {
    case remove = "移除分身"
    case rebuild = "重新创建"
    case icons = "保存设置"
    case quit = "退出分身"
    var id: String { rawValue }
}

@MainActor
final class Manager: ObservableObject {
    static let shared = Manager()
    @Published var primary: Version?
    @Published var clones = [Clone]()
    @Published var selected: String?
    @Published var active = Set<String>()
    @Published var draft = IconPair(.lime)
    @Published var display = ""
    @Published var chat: URL?
    @Published var saved = IconPair(.lime)
    @Published var pending: Action?
    @Published var adding = false
    @Published var error: String?
    @Published var busy: String?
    @Published var service = Sync.service.status
    @Published var checked = Sync.store.double(forKey: "checked")
    @Published var result = Sync.store.string(forKey: "result") ?? ""
    @Published var failed = Sync.store.bool(forKey: "failed")
    @Published var showResult = false
    @Published var appUpdate: AppUpdate?
    @Published var showCurrentVersion = false
    @Published var showChangelog = false
    @Published private(set) var checkingApp = false
    private var nextAppCheck = Date.distantPast
    var canUpdateApp: Bool {
        busy == nil && !adding && !changed && pending == nil && error == nil && !showResult
            && appUpdate == nil && !showCurrentVersion && !showChangelog
    }
    var current: Clone? { clones.first { $0.id == selected } }
    var isRunning: Bool { selected.map(active.contains) ?? false }
    var changed: Bool { current != nil && (saved != draft || current?.display != display || storageChanged) }
    var storageChanged: Bool { current?.chat?.path != chat?.path }

    func refresh(prefer name: String? = nil, force: Bool = false) {
        let before = current
        primary = try? Version.primary()
        clones = Clone.all()
        let target = name ?? selected
        selected = clones.first { $0.id == target }?.id ?? clones.first?.id
        if let clone = current, before != clone || force {
            loadIcons(clone)
        }
        active = Set(clones.filter { $0.process != nil }.map(\.id))
        service = Sync.service.status
        checked = Sync.store.double(forKey: "checked")
        result = Sync.store.string(forKey: "result") ?? ""
        failed = Sync.store.bool(forKey: "failed")
    }

    private func loadIcons(_ clone: Clone) {
        do {
            saved = try clone.icons()
        } catch {
            saved = IconPair(.lime)
            self.error = error.localizedDescription
        }
        chat = clone.chat
        display = clone.display
        draft = saved
    }

    func select(_ clone: Clone) {
        if selected != clone.id { selected = clone.id; loadIcons(clone) }
    }

    func choose(_ kind: IconKind) {
        do {
            if let data = try IconImport.choose(kind) { draft[kind] = data }
        } catch { self.error = error.localizedDescription }
    }

    func setSync(_ enabled: Bool) {
        do { try Sync.enable(enabled) }
        catch { self.error = error.localizedDescription }
        service = Sync.service.status
    }

    func open(_ app: URL) {
        if let clone = clones.first(where: { $0.url.path == app.path }) {
            do { try Storage.checkAvailable(clone) }
            catch { self.error = error.localizedDescription; return }
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, problem in
            Task { @MainActor in
                if let problem { self.error = problem.localizedDescription }
                self.refresh()
            }
        }
    }

    func perform(_ text: String, _ body: @escaping @Sendable (@escaping @Sendable (String) -> Void) throws -> Void,
                 completion: @escaping () -> Void = {}) {
        guard busy == nil else { return }
        busy = text
        Task {
            let progress: @Sendable (String) -> Void = { label in
                Task { @MainActor in if self.busy != nil { self.busy = label } }
            }
            do {
                try await Task.detached(priority: .userInitiated) { try body(progress) }.value
                busy = nil
                refresh()
                completion()
            } catch {
                busy = nil
                refresh()
                self.error = error.localizedDescription
            }
        }
    }

    func check() {
        perform("正在检查分身版本", { progress in
            Sync.check(progress: progress)
        }, completion: { self.showResult = true })
    }

    func checkAppUpdate(manual: Bool = false) {
        guard !checkingApp, canUpdateApp else { return }
        let now = Date()
        guard manual || (NSApp.isActive && now >= nextAppCheck) else { return }
        checkingApp = true
        if manual { busy = "正在检查微信分身更新" }
        Task {
            defer { checkingApp = false }
            do {
                let update = try await AppUpdate.latest()
                if manual { busy = nil }
                guard canUpdateApp, manual || NSApp.isActive else { return }
                nextAppCheck = now.addingTimeInterval(6 * 3600)
                if let update {
                    if manual || !update.deferred { appUpdate = update }
                } else if manual {
                    showCurrentVersion = true
                }
            } catch {
                nextAppCheck = now.addingTimeInterval(15 * 60)
                if manual {
                    busy = nil
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func installAppUpdate(_ update: AppUpdate) {
        guard busy == nil, !adding, !changed else { return }
        busy = "正在下载微信分身 \(update.version)"
        Task {
            do {
                try await update.install { self.busy = $0 }
                busy = nil
                NSApp.terminate(nil)
            } catch {
                busy = nil
                self.error = error.localizedDescription
            }
        }
    }

    func create(_ names: [AppName], theme: Theme, parent: URL?, launch: Bool) {
        adding = false
        let start = Theme.allCases.firstIndex(of: theme) ?? 0
        perform("正在创建分身", { progress in
            for (index, entry) in names.enumerated() {
                let pair = IconPair(Theme.allCases[(start + index) % Theme.allCases.count])
                try Installer.install(entry.english, mode: .create, icons: pair, chinese: entry.chinese,
                                      chat: parent.map { Storage.destination($0, name: entry.english) }) { stage in
                    progress(names.count > 1 ? "\(index + 1) / \(names.count)  ·  \(stage)" : stage)
                }
            }
        }, completion: {
            self.refresh(prefer: names.first?.english)
            if launch, let name = names.first { self.open(Clone.url(for: name.english)) }
        })
    }

    func confirm(_ action: Action) {
        guard let clone = current else { return }
        let pair = draft
        let destination = chat
        let chinese = display.trimmingCharacters(in: .whitespacesAndNewlines)
        let reopen = clone.process != nil && (action == .icons || action == .rebuild)
        perform(action.rawValue, { progress in
            if let app = clone.process {
                progress("正在退出 \(clone.id)")
                guard app.terminate() else { throw Problem("请先手动退出 \(clone.id)") }
                for _ in 0..<150 {
                    if app.isTerminated { break }
                    Thread.sleep(forTimeInterval: 0.1)
                }
                guard app.isTerminated else { throw Problem("分身仍在运行，请先结束通话或处理退出提示。") }
            }
            switch action {
            case .remove: try Installer.remove(clone)
            case .icons: try Installer.install(clone.id, mode: .icons(clone), icons: pair, chinese: chinese, chat: destination, progress: progress)
            case .rebuild: try Installer.install(clone.id, mode: .rebuild(clone), icons: pair, chinese: chinese, chat: destination, progress: progress)
            case .quit: break
            }
        }, completion: {
            if reopen { self.open(clone.url) }
        })
    }
}
