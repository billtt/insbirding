import SwiftUI
import InsBirdingCore

@main
struct InsBirdingRenamer: App {
    var body: some Scene {
        Window("InsBirding 照片命名", id: "renamer") {
            RenameView()
        }
        .defaultSize(width: 920, height: 620)
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

private struct RenameView: View {
    @State private var session = RenameSession()
    @State private var readyOnly = false
    @State private var isUndo = false
    @State private var confirming = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        scheme == .dark ? Color(red: 0.37, green: 0.83, blue: 0.72) : Color(red: 0.03, green: 0.41, blue: 0.35)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                sourceButton(folder: false)
                sourceButton(folder: true)
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            previewHeader
            Divider()
            Group {
                if session.busy {
                    ProgressView("正在处理…")
                } else if let plan = session.plan {
                    preview(plan)
                } else {
                    instructions
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            footer
        }
        .frame(minWidth: 780, minHeight: 500)
        .tint(accent)
        .disabled(session.busy)
        .dropDestination(for: URL.self) { urls, _ in session.receive(urls) }
        .alert(isUndo ? "撤销上次重命名？" : "重命名 \(session.selected.count) 张照片？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button(isUndo ? "确认撤销" : "确认重命名") { session.apply(undo: isUndo) }
        } message: {
            if isUndo, let undo = session.undoPlan {
                Text("将尝试还原 \(undo.rows.count) 张照片的原名。已变动或重名的文件会跳过。\n\n\(undo.folder.path)")
            } else if let folder = session.folder {
                Text("只修改勾选的文件名。不会覆盖已有文件，本次操作可在窗口中撤销。\n\n\(folder.path)")
            }
        }
        .alert("部分操作未完成", isPresented: Binding(
            get: { session.problem != nil }, set: { if !$0 { session.problem = nil } }
        )) {
            Button("好") { session.problem = nil }
        } message: { Text(session.problem ?? "") }
    }

    private func sourceButton(folder: Bool) -> some View {
        let url = folder ? session.folder : session.recordURL
        let label = folder ? "Lightroom 导出文件夹" : "InsBirding 记录"
        let hint = folder ? "选择或拖入照片文件夹" : "选择或拖入 JSON 文件"
        return Button { session.choose(folder: folder) } label: {
            HStack(spacing: 13) {
                Image(systemName: folder ? "folder.fill" : "doc.text.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 5) {
                    Text(label).font(.headline)
                    Text(url?.lastPathComponent ?? hint).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(url == nil ? "选择…" : "更换…").foregroundStyle(accent)
            }
            .padding(15)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(.quaternary) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .help(url?.path ?? hint)
    }

    private var previewHeader: some View {
        HStack(spacing: 12) {
            Text("命名预览").font(.title3.weight(.semibold))
            if let catalog = session.catalog {
                Text([catalog.date, "\(catalog.species.count) 种鸟", "\(catalog.photoCount) 张记录"].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let plan = session.plan, !plan.rows.isEmpty {
                let all = plan.eligible
                Toggle("只看可命名", isOn: $readyOnly)
                Button(all == session.selected ? "取消全选" : "全选可命名") {
                    session.selected = all == session.selected ? [] : all
                }
                .disabled(all.isEmpty)
            }
            Button { session.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("重新读取记录和文件夹").disabled(session.recordURL == nil)
                .keyboardShortcut("r", modifiers: .command)
        }
        .padding(.horizontal, 22).padding(.bottom, 12)
    }

    private var instructions: some View {
        VStack(spacing: 13) {
            Image(systemName: "bird.fill").font(.system(size: 46)).foregroundStyle(accent)
                .padding(.bottom, 4)
            Text("给 Lightroom 导出照片加上鸟名").font(.title2.weight(.semibold))
            Text("在 InsBirding 的「当日汇总」中点「导出」→「JSON 记录」，将文件传到 Mac。")
            Text("选好记录和照片文件夹后，可逐张核对新文件名。")
                .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Text("DSC01234-2.jpg").foregroundStyle(.secondary)
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                Text("白鹭_DSC01234-2.jpg").foregroundStyle(accent).fontWeight(.medium)
            }
            .font(.system(.body, design: .monospaced))
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .padding(.top, 8)
        }
    }

    @ViewBuilder private func preview(_ plan: PhotoRenamePlan) -> some View {
        let rows = readyOnly ? plan.rows.filter(\.canRename) : plan.rows
        if rows.isEmpty {
            if plan.rows.isEmpty {
                ContentUnavailableView("没有找到导出照片", systemImage: "photo.on.rectangle",
                                       description: Text("请选择包含 JPEG、TIFF、PNG 等照片的文件夹。只检查所选文件夹的第一层。"))
            } else {
                ContentUnavailableView("没有待命名的照片", systemImage: "checkmark.circle",
                                       description: Text("关闭「只看可命名」可查看全部匹配状态。"))
            }
        } else {
            Table(rows) {
                TableColumn("选择") { row in
                    Toggle("选择 \(row.original)", isOn: Binding(
                        get: { session.selected.contains(row.id) },
                        set: { enabled in
                            if enabled { session.selected.insert(row.id) }
                            else { session.selected.remove(row.id) }
                        }
                    ))
                    .labelsHidden().disabled(!row.canRename).padding(.vertical, 5)
                }.width(44)
                TableColumn("原文件名") { row in
                    Text(row.original).lineLimit(1).truncationMode(.middle).help(row.original)
                }.width(min: 170, ideal: 255)
                TableColumn("新文件名") { row in
                    if let name = row.proposed {
                        (Text(String(name.dropLast(row.original.count))).foregroundColor(accent).bold() + Text(row.original))
                            .lineLimit(1).truncationMode(.middle).help(name)
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }.width(min: 220, ideal: 345)
                TableColumn("状态") { row in
                    Text(row.status.rawValue)
                        .foregroundStyle(row.canRename ? accent : [.alreadyNamed, .unmatched].contains(row.status) ? Color.secondary : Color.orange)
                }.width(98)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                if let notice = session.notice {
                    Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                }
                if let plan = session.plan {
                    Text("共 \(plan.rows.count) 张，\(plan.eligible.count) 张可命名，已选 \(session.selected.count) 张")
                        .foregroundStyle(.secondary)
                } else if !session.busy {
                    Text("仅处理所选文件夹内的照片，保留原文件名和后缀。").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                isUndo = true
                confirming = true
            } label: { Label("撤销上次", systemImage: "arrow.uturn.backward") }
                .disabled(session.undoPlan == nil)
                .keyboardShortcut("z", modifiers: .command)
                .help("可撤销本次运行中最后一批重命名")
            Button("重命名 \(session.selected.count) 张") {
                isUndo = false
                confirming = true
            }
            .buttonStyle(.borderedProminent).disabled(session.selected.isEmpty)
        }
        .controlSize(.large).padding(.horizontal, 22).frame(height: 70)
    }
}
