import SwiftUI
import InsBirdingCore

@main
struct InsBirdingRenamer: App {
    var body: some Scene {
        Window("InsBirding 照片命名", id: "renamer") {
            RenameView()
        }
        .defaultSize(width: 1040, height: 690)
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

private struct RenameView: View {
    @State private var session = RenameSession()
    @State private var editing: PhotoRenamePlan.Row?
    @State private var readyOnly = false
    @State private var showBirds = true
    @State private var isUndo = false
    @State private var confirming = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        scheme == .dark ? Color(red: 0.37, green: 0.83, blue: 0.72) : Color(red: 0.03, green: 0.41, blue: 0.35)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Picker("命名方式", selection: Binding(get: { session.mode }, set: { session.switchMode($0) })) {
                        Text("本地识别").tag(RenameSession.Mode.local)
                        Text("导入手机记录").tag(RenameSession.Mode.records)
                    }.pickerStyle(.segmented).labelsHidden()
                    if session.mode == .local {
                        Label(session.modelsReady ? "BioCLIP · 离线识别" : "尚未准备模型", systemImage: "cpu")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }.frame(width: 212)
                if session.mode == .records { sourceButton(folder: false) }
                sourceButton(folder: true)
            }
            .disabled(session.busy)
            .padding(.horizontal, 22).padding(.vertical, 18)
            previewHeader.disabled(session.busy)
            Divider()
            Group {
                if session.busy {
                    VStack(spacing: 16) {
                        ProgressView(value: session.fraction).frame(width: 320)
                        Text(session.message).lineLimit(1).truncationMode(.middle)
                        if session.cancellable { Button("停止") { session.cancel() } }
                    }
                } else if session.mode == .local && !session.modelsReady {
                    modelSetup
                } else if let plan = session.plan {
                    preview(plan)
                } else {
                    instructions
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            footer.disabled(session.busy)
        }
        .frame(minWidth: 920, minHeight: 540)
        .tint(accent)
        .onChange(of: session.mode) { readyOnly = false }
        .onChange(of: session.folder) { readyOnly = false }
        .sheet(item: $editing) { row in
            if let plan = session.plan {
                PhotoReviewEditor(plan: plan, row: row, review: session.reviews[row.id]) { session.edit(row, to: $0) }
            }
        }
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
        let label = folder ? (session.mode == .local ? "待识别照片文件夹" : "Lightroom 导出文件夹") : "InsBirding 记录"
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
            if session.mode == .local, let plan = session.plan {
                Text("已处理 \(session.reviews.count) 张 · 待核对 \(plan.rows.filter { $0.status == .review }.count) 张")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let plan = session.plan, !plan.rows.isEmpty {
                let all = plan.eligible
                if session.mode == .local {
                    Picker("缩略图范围", selection: $showBirds) {
                        Text("鸟图").tag(true)
                        Text("全图").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 114)
                    .help("鸟图会放大照片中的所有鸟，未检测到鸟时显示全图")
                }
                Toggle("只看可命名", isOn: $readyOnly)
                Button(!all.isEmpty && all == session.selected ? "取消全选" : "全选可命名") {
                    session.selected = all == session.selected ? [] : all
                }
                .disabled(all.isEmpty)
            }
            Button { session.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("刷新文件夹，继续识别新增或变动的照片")
                .disabled(session.mode == .local ? session.folder == nil || !session.modelsReady : session.recordURL == nil)
                .keyboardShortcut("r", modifiers: .command)
        }
        .padding(.horizontal, 22).padding(.bottom, 12)
    }

    private var modelSetup: some View {
        let bundled = (try? ModelLocations.manifest()).flatMap(ModelLocations.bundledSources) != nil
        return VStack(spacing: 14) {
            Image(systemName: "cpu").font(.largeTitle).foregroundStyle(accent)
            Text("准备本机识别模型").font(.title2.bold())
            Text(bundled ? "使用随应用提供的模型文件。" : "首次从 GitHub 下载约 1.31 GB 的模型，之后可离线识别。")
            Text("安装需约 4.5 GB 可用空间。导入手机记录无需模型。").foregroundStyle(.secondary)
            Button(bundled ? "安装本地模型" : "下载并安装模型") { session.refresh(install: true) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var instructions: some View {
        VStack(spacing: 13) {
            Image(systemName: "bird.fill").font(.system(size: 46)).foregroundStyle(accent)
                .padding(.bottom, 4)
            if session.mode == .local {
                Text("在 Mac 上识别照片中的鸟").font(.title2.weight(.semibold))
                Text("选择或拖入照片文件夹，自动识别未命名的照片。照片只在本机处理。")
                Text("点缩略图查看鸟框、候选鸟名和分数，确认后再批量改名。").foregroundStyle(.secondary)
            } else {
                Text("给 Lightroom 导出照片加上鸟名").font(.title2.weight(.semibold))
                Text("在 InsBirding 的「当日汇总」中点「导出」→「JSON 记录」，将文件传到 Mac。")
                Text("选好记录和照片文件夹后，可对照缩略图核对新文件名。").foregroundStyle(.secondary)
            }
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
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 16)], spacing: 16) {
                    ForEach(rows) { row in
                        PhotoReviewCard(plan: plan, row: row, review: session.reviews[row.id],
                                        showBirds: showBirds, accent: accent, selected: Binding(
                            get: { session.selected.contains(row.id) },
                            set: { enabled in
                                if enabled { session.selected.insert(row.id) }
                                else { session.selected.remove(row.id) }
                            }
                        )) { editing = row }
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }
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
