import SwiftUI

extension Color {
    static let leaf = Color(red: 0.04, green: 0.56, blue: 0.43)
}

struct IconPreview: View {
    let bytes: Data
    let kind: IconKind
    var size: CGFloat = 48

    var body: some View {
        if let image = NSImage(data: bytes) {
            Image(nsImage: image)
                .renderingMode(kind == .menu ? .template : .original)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: kind == .menu ? size * 36 / 44 : size)
        } else {
            Image(systemName: "questionmark.square.dashed").frame(width: size, height: size)
        }
    }
}

struct IconStrip: View {
    let kind: IconKind
    @Binding var bytes: Data
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 7 : 10) {
            ForEach(Theme.allCases) { theme in
                let data = theme.data(kind)
                let selected = data == bytes
                Button { bytes = data } label: {
                    VStack(spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            RoundedRectangle(cornerRadius: 13)
                                .fill(selected ? Color.leaf.opacity(0.09) : Color.primary.opacity(0.035))
                                .overlay {
                                    IconPreview(bytes: data, kind: kind, size: kind == .menu ? 29 : compact ? 40 : 52)
                                        .foregroundStyle(.primary)
                                }
                                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Color.leaf : Color.primary.opacity(0.07), lineWidth: selected ? 2 : 1) }
                                .frame(height: kind == .menu ? 51 : compact ? 59 : 74)
                            if selected {
                                Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.leaf).font(.system(size: 15, weight: .bold))
                                    .background(.background, in: Circle()).offset(x: 3, y: -3)
                            }
                        }
                        Text(theme.label).font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.leaf : Color.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(kind.label) · \(theme.label)")
                    .accessibilityValue(selected ? "已选" : "")
            }
        }
    }
}

struct IconSection: View {
    @ObservedObject var manager: Manager
    let kind: IconKind

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text(kind.label).font(.headline)
                if manager.draft.theme(kind) == nil {
                    IconPreview(bytes: manager.draft[kind], kind: kind, size: 20)
                    Text("自定义").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if kind == .menu, let match = manager.draft.theme(.dock), manager.draft.theme(.menu) != match {
                    Button("与 Dock 配套") { manager.draft.menu = match.data(.menu) }.buttonStyle(.link)
                }
                Button { manager.choose(kind) } label: {
                    Label("导入图片", systemImage: "square.and.arrow.down")
                }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help(kind == .dock ? "选择 PNG、JPEG、SVG、ICNS 或 TIFF 图片" : "选择透明背景图片，转换为单色模板")
            }
            IconStrip(kind: kind, bytes: $manager.draft[kind])
        }
    }
}

struct AddClones: View {
    @ObservedObject var manager: Manager
    @State private var names = [AppName()]
    @State private var theme: Theme = .lime
    @State private var launch = false
    @State private var parent: URL?
    private var items: [AppName] { names.map(\.trimmed) }
    private var invalid: String? {
        let entries = items
        if entries.contains(where: { $0.chinese.isEmpty || $0.english.isEmpty }) { return "请为每个分身填写中文名和英文名。" }
        if Set(entries.map { $0.english.lowercased() }).count != entries.count { return "英文名不能重复。" }
        for entry in entries {
            if let error = entry.issue ?? entry.storageIssue(parent.map { Storage.destination($0, name: entry.english) }) { return error }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("新建分身").font(.title2.bold())
                Spacer()
                Text("新增数量").foregroundStyle(.secondary)
                Button { names.removeLast() } label: { Image(systemName: "minus") }
                    .disabled(names.count == 1).accessibilityLabel("减少数量")
                Text("\(names.count)").monospacedDigit().frame(minWidth: 20)
                Button { names.append(AppName()) } label: { Image(systemName: "plus") }.accessibilityLabel("增加数量")
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach($names) { $name in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    TextField("中文名", text: $name.chinese)
                                    TextField("英文名", text: $name.english)
                                }.textFieldStyle(.roundedBorder)
                                Text(name.english.isEmpty ? "包名由英文名生成，创建后英文名固定。" : "包名    \(name.trimmed.bundle)")
                                    .lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(.secondary)
                            }.id(name.id)
                        }
                    }.padding(3)
                }
                .frame(height: min(217, CGFloat(names.count) * 72))
                .onChange(of: names.count) { _, _ in reader.scrollTo(names.last?.id, anchor: .bottom) }
            }
            if let invalid, names.contains(where: { !$0.english.isEmpty && !$0.chinese.isEmpty }) {
                Text(invalid).font(.callout).foregroundStyle(.red)
            } else if invalid == nil, items.contains(where: { Storage.retained($0.english) != nil }) {
                Text("同名分身会沿用此前保留的账号数据和聊天记录。").font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(names.count == 1 ? "初始图标" : "起始图标，按顺序轮换").fontWeight(.medium)
                IconStrip(kind: .dock, bytes: Binding(get: { theme.data(.dock) }, set: { value in
                    if let next = Theme.allCases.first(where: { $0.data(.dock) == value }) { theme = next }
                }), compact: true)
            }
            StorageRow(path: parent, creating: true, choose: {
                if let folder = Storage.choose() { parent = folder }
            }, reset: { parent = nil })
            if names.count == 1 { Toggle("创建后打开", isOn: $launch) }
            Divider()
            HStack {
                Text("创建后共 \(manager.clones.count + names.count) 个分身").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { manager.adding = false }.keyboardShortcut(.cancelAction)
                Button("创建") { manager.create(items, theme: theme, parent: parent, launch: names.count == 1 && launch) }
                    .keyboardShortcut(.defaultAction).disabled(invalid != nil)
            }
        }
        .padding(24).frame(width: 504)
        .onAppear {
            let used = manager.clones.compactMap { $0.manifest["app_icon"] }
            theme = Theme.allCases.first { !used.contains($0.data(.dock).fingerprint) } ?? .lime
        }
    }
}

struct StorageRow: View {
    let path: URL?
    var creating = false
    let choose: () -> Void
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder").font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("聊天记录位置").fontWeight(.medium)
                Text(Storage.location(path)).foregroundStyle(.secondary).font(.callout)
                    .lineLimit(1).truncationMode(.middle).help(Storage.location(path))
                if creating && path != nil { Text("按英文名分别建立文件夹。").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 2)
            if path != nil { Button("恢复默认", action: reset).buttonStyle(.borderless) }
            Button("选择文件夹…", action: choose)
        }
    }
}
