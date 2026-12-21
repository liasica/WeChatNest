import SwiftUI
import ServiceManagement

struct Dashboard: View {
    @ObservedObject var manager: Manager

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(manager: manager).frame(width: 222)
            Divider()
            if let clone = manager.current {
                Detail(manager: manager, clone: clone)
            } else {
                VStack(spacing: 18) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable().frame(width: 92, height: 92)
                    if manager.primary != nil {
                        Text("还没有分身").font(.title2.bold())
                        Button("新建分身…") { manager.adding = true }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Text("未找到主微信").font(.title2.bold())
                        Text("请将 WeChat.app 安装到「应用程序」文件夹。").foregroundStyle(.secondary)
                        Button("重新检查") { manager.refresh() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .disabled(manager.busy != nil)
        .overlay {
            if let busy = manager.busy {
                ZStack {
                    Color.black.opacity(0.12).ignoresSafeArea()
                    HStack(spacing: 15) {
                        ProgressView().controlSize(.small)
                        Text(busy).fontWeight(.medium)
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).shadow(radius: 12, y: 3)
                }
            }
        }
        .sheet(isPresented: $manager.adding) { AddClones(manager: manager) }
        .alert(item: $manager.pending) { action in
            Alert(title: Text("\(action.rawValue)？"), message: Text(explanation(action)),
                  primaryButton: action == .remove ? .destructive(Text("移除")) { manager.confirm(action) }
                    : .default(Text(action.rawValue)) { manager.confirm(action) },
                  secondaryButton: .cancel(Text("取消")))
        }
        .alert("操作失败", isPresented: Binding(get: { manager.error != nil }, set: { if !$0 { manager.error = nil } })) {
            Button("好") { manager.error = nil }
        } message: { Text(manager.error ?? "") }
        .alert(manager.failed ? "同步未完成" : "检查结果", isPresented: $manager.showResult) {
            Button("好") {}
        } message: { Text(manager.result) }
        .sheet(item: $manager.appUpdate) { update in
            UpdatePrompt(update: update) { manager.installAppUpdate(update) }
        }
        .alert("微信分身已是最新版本", isPresented: $manager.showCurrentVersion) {
            Button("好") {}
        } message: { Text("当前版本为 \(AppUpdate.current)。") }
    }

    private func explanation(_ action: Action) -> String {
        guard let clone = manager.current else { return "" }
        let restart = manager.isRunning ? "\n操作前将退出「\(clone.display)」，完成后重新打开。" : ""
        switch action {
        case .remove:
            return "将\(manager.isRunning ? "退出「\(clone.display)」并" : "")把 \(clone.id).app 移到废纸篓。保留账号数据和聊天记录。"
        case .quit: return "将退出「\(clone.display)」。"
        case .rebuild: return "使用主微信重新创建 \(clone.id).app，保留当前名称、图标和存储位置。" + restart
        case .icons:
            if manager.storageChanged {
                let old = clone.chat ?? Storage.entry(clone.id)
                let new = manager.chat ?? Storage.entry(clone.id)
                return "将移动「\(clone.display)」的聊天记录。\n\n从 \(old.path)\n到 \(new.path)\n\n迁移期间请保持磁盘连接。" + restart
            }
            return "将保存「\(clone.display)」的设置。" + restart
        }
    }
}

private struct UpdatePrompt: View {
    let update: AppUpdate
    let install: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 5) {
                    Text("微信分身 \(update.version) 已发布").font(.title2.bold())
                    Text("当前版本为 \(AppUpdate.current)，安装后将自动重新打开应用。")
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            ViewThatFits(in: .vertical) {
                notes.fixedSize(horizontal: false, vertical: true)
                ScrollView { notes.padding(.trailing, 12) }
            }.frame(maxHeight: 240)
            Divider()
            HStack {
                Link("查看发布页", destination: update.releaseURL)
                Spacer()
                Button("稍后") {
                    update.remindLater()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Button("立即更新") {
                    dismiss()
                    install()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 460).tint(.leaf)
        .interactiveDismissDisabled()
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if update.notes.isEmpty {
                Text("此版本未提供更新说明。").foregroundStyle(.secondary)
            }
            ForEach(update.notes.indices, id: \.self) { index in
                let line = update.notes[index]
                if line.hasPrefix("### ") {
                    Text(line.dropFirst(4)).font(.headline).padding(.top, index == 0 ? 0 : 6)
                } else if line.hasPrefix("- ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(Color.leaf)
                        Text(line.dropFirst(2))
                    }
                } else {
                    Text(verbatim: line)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
}

private struct Sidebar: View {
    @ObservedObject var manager: Manager
    @State private var switching: Clone?
    private var enabled: Bool { manager.service == .enabled || manager.service == .requiresApproval }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Button { manager.open(primaryURL) } label: {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: primaryURL.path)).resizable().frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("主微信").font(.headline)
                        Text(manager.primary?.label ?? "未安装").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(.tertiary).font(.caption)
                }.contentShape(Rectangle()).padding(.horizontal, 6)
            }.buttonStyle(.plain).disabled(manager.primary == nil).help("打开主微信")
            Divider()
            HStack {
                Text("我的分身").fontWeight(.medium)
                Text("\(manager.clones.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button { manager.adding = true } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 20)).foregroundStyle(Color.leaf)
                }.buttonStyle(.plain).accessibilityLabel("新建分身").help(manager.changed ? "先保存或还原设置" : "新建分身（⌘N）")
                    .disabled(manager.primary == nil || manager.changed)
            }.padding(.horizontal, 6)
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(manager.clones) { clone in
                        Button {
                            if manager.changed && manager.selected != clone.id { switching = clone }
                            else { manager.select(clone) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: clone.url.path))
                                    .resizable().interpolation(.high).frame(width: 36, height: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(clone.display).fontWeight(.semibold)
                                    Text(clone.id == clone.display ? clone.version.release : clone.id)
                                        .font(.callout).foregroundStyle(.secondary)
                                }.lineLimit(1)
                                Spacer(minLength: 0)
                                if manager.active.contains(clone.id) {
                                    Circle().fill(.green).frame(width: 7, height: 7).help("运行中")
                                }
                            }
                            .padding(10).contentShape(Rectangle())
                            .background(manager.selected == clone.id ? Color.leaf.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 11))
                        }.buttonStyle(.plain)
                            .onDrag { NSItemProvider(object: clone.url as NSURL) }
                            .help("拖到 Dock 的应用区域固定分身")
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Toggle("自动同步版本", isOn: Binding(get: { enabled }, set: { manager.setSync($0) }))
                    .toggleStyle(.switch).controlSize(.small).fontWeight(.medium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if manager.service == .requiresApproval {
                    Button("在系统设置中允许后台运行…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
                } else {
                    Text(enabled ? "每 5 分钟检查，分身退出后更新。" : "关闭后可手动检查并更新分身。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if manager.checked > 0 {
                        Button { manager.showResult = true } label: {
                            HStack(spacing: 4) {
                                Image(systemName: manager.failed ? "exclamationmark.triangle" : "clock")
                                Text(Date(timeIntervalSince1970: manager.checked), style: .time)
                            }.font(.caption).foregroundStyle(manager.failed ? Color.orange : Color.secondary)
                        }.buttonStyle(.plain).help(manager.result)
                    }
                    Spacer()
                    Button("检查分身更新") { manager.check() }.controlSize(.small)
                        .disabled(manager.primary == nil || manager.changed)
                }
            }.padding(.horizontal, 6)
        }
        .padding(.horizontal, 14).padding(.vertical, 20)
        .background(.regularMaterial)
        .alert("放弃未保存的设置？", isPresented: Binding(get: { switching != nil }, set: { if !$0 { switching = nil } }), presenting: switching) { next in
            Button("放弃", role: .destructive) { manager.select(next) }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct Detail: View {
    @ObservedObject var manager: Manager
    let clone: Clone
    @FocusState private var editingName: Bool
    private var valid: Bool { AppName.validDisplay(manager.display.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var outdated: Bool { manager.primary.map { $0 > clone.version } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                IconPreview(bytes: manager.draft.dock, kind: .dock, size: 65)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("中文名", text: $manager.display).textFieldStyle(.plain)
                            .font(.title2.bold()).accessibilityLabel("中文名").focused($editingName)
                            .frame(width: editingName ? 195 : min(195, max(48, (manager.display as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: 17)]).width + 8))).onSubmit { editingName = false }
                        Button { editingName = true } label: { Image(systemName: "pencil") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("编辑中文名").help("编辑中文名")
                        Spacer(minLength: 0)
                        Text(manager.isRunning ? "运行中" : "未运行")
                            .font(.caption.weight(.medium)).foregroundStyle(manager.isRunning ? Color.leaf : Color.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background((manager.isRunning ? Color.leaf : Color.secondary).opacity(0.1), in: Capsule())
                    }
                    Text(clone.bundleID).font(.callout.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help("英文名和包名在创建后固定")
                    HStack(spacing: 6) {
                        Text(clone.version.label)
                        if outdated { Text("等待更新").foregroundStyle(.orange) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Button(manager.isRunning ? "显示窗口" : "打开分身") { manager.open(clone.url) }
                    .controlSize(.large).disabled(manager.storageChanged)
                Menu {
                    if manager.isRunning { Button("退出分身…") { manager.pending = .quit } }
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([clone.url]) }
                    Button("复制包名") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(clone.bundleID, forType: .string)
                    }
                    Divider()
                    Button("使用主微信重新创建…") { manager.pending = .rebuild }
                        .disabled(manager.changed || manager.primary == nil)
                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多操作")
            }.padding(.vertical, 21)
            Divider()
            Spacer(minLength: 14)
            IconSection(manager: manager, kind: .dock)
            Spacer(minLength: 20)
            IconSection(manager: manager, kind: .menu)
            Spacer(minLength: 18)
            Divider()
            StorageRow(path: manager.chat, choose: {
                if let parent = Storage.choose() { manager.chat = Storage.destination(parent, name: clone.id) }
            }, reset: { manager.chat = nil }).padding(.vertical, 17)
            Divider()
            HStack(spacing: 12) {
                Button(role: .destructive) { manager.pending = .remove } label: {
                    Label("移除分身", systemImage: "trash")
                }.buttonStyle(.borderless).foregroundStyle(.red)
                Spacer()
                if !valid { Text("请填写有效的中文名").foregroundStyle(.red).font(.callout) }
                else if manager.storageChanged { Text("保存后将移动聊天记录").font(.callout).foregroundStyle(.secondary) }
                else if manager.changed && manager.isRunning { Text("保存后将重启分身").font(.callout).foregroundStyle(.secondary) }
                Button("还原") { manager.refresh(force: true) }.disabled(!manager.changed)
                Button("保存设置") {
                    if manager.isRunning || manager.storageChanged { manager.pending = .icons }
                    else { manager.confirm(.icons) }
                }.buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(!manager.changed || !valid)
            }.controlSize(.large).padding(.vertical, 17)
        }.padding(.horizontal, 28)
    }
}
