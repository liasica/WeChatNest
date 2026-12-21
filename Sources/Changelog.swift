import SwiftUI

struct Changelog: View {
    @Environment(\.dismiss) private var dismiss
    @State private var releases = [AppUpdate.Release]()
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Text("更新日志").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            Group {
                if let error {
                    VStack(spacing: 12) {
                        Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("重新加载") { attempt += 1 }
                    }.padding()
                } else if releases.isEmpty {
                    ProgressView("正在加载更新日志")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            if !releases.contains(where: { $0.version == AppUpdate.current }) {
                                Text("当前版本 \(AppUpdate.current) 暂无更新日志。").foregroundStyle(.secondary)
                            }
                            ForEach(releases) { release in
                                if release.id != releases.first?.id { Divider() }
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack(spacing: 9) {
                                        Text(release.version).font(.title3.bold()).monospacedDigit()
                                        if release.version == AppUpdate.current {
                                            Text("当前版本").font(.caption.weight(.medium)).foregroundStyle(Color.leaf)
                                                .padding(.horizontal, 8).padding(.vertical, 3)
                                                .background(Color.leaf.opacity(0.1), in: Capsule())
                                        }
                                        Spacer()
                                        if let date = release.publishedAt {
                                            Text(date, style: .date).font(.callout).foregroundStyle(.secondary)
                                        }
                                        Link(destination: release.url) {
                                            Image(systemName: "arrow.up.right.square")
                                        }.accessibilityLabel("查看 \(release.version) 发布页").help("查看发布页")
                                    }
                                    ReleaseNotes(lines: release.notes)
                                }
                            }
                        }.padding(.horizontal, 24).padding(.vertical, 20)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 480).tint(.leaf)
        .task(id: attempt) {
            error = nil
            do {
                releases = try await AppUpdate.history()
                if releases.isEmpty { error = "未找到已发布的版本。" }
            } catch {
                self.error = "无法加载更新日志，\(error.localizedDescription)"
            }
        }
    }
}

struct ReleaseNotes: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if lines.isEmpty {
                Text("此版本未提供更新说明。").foregroundStyle(.secondary)
            }
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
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
