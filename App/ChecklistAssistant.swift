import SwiftUI
import InsBirdingCore

struct ObservationCountEditor: View {
    let group: SpeciesSummary
    @Binding var selections: DailySelections
    let save: (DailySelections) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    private var number: Int? {
        guard !text.isEmpty, text.allSatisfy(\.isNumber), let n = Int(text), (1...99_999_999).contains(n) else { return nil }
        return n
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        adjust(-1, icon: "minus.circle.fill", label: "减少一只")
                        TextField("数量", text: $text).keyboardType(.numberPad)
                            .font(.title.bold().monospacedDigit()).multilineTextAlignment(.center)
                            .accessibilityIdentifier("observationCount")
                        adjust(1, icon: "plus.circle.fill", label: "增加一只")
                    }
                } header: { Text("\(group.best.item.name) · 观察总数（只）") }
                  footer: { Text("填写实际看到或听到的总数。手调后，新照片不会覆盖这个数字。") }
                let estimate = group.estimate
                Section {
                    LabeledContent("自动估算", value: "\(estimate.total) 只")
                    Button("恢复自动估算") { commit(nil) }.accessibilityIdentifier("resetCount")
                } footer: {
                    Text(estimate.periods.isEmpty
                         ? "没有有效拍摄时间，按单张照片中同种鸟的最大数量估算。"
                         : "相邻批次间隔超过 \(ObservationEstimate.gapMinutes) 分钟时另起一段。每段取同种鸟的最大同框数量，再将各段相加。")
                }
                if !estimate.periods.isEmpty {
                    Section {
                        ForEach(estimate.periods) { period in
                            LabeledContent(period.timeRange, value: "最多 \(period.peak) 只").monospacedDigit()
                        }
                    } header: { Text("拍摄时段 · \(estimate.periods.count) 段合计 \(estimate.total) 只") }
                    if estimate.missingTimes > 0 {
                        Text("\(estimate.missingTimes) 张照片缺少有效拍摄时间，未计入分段合计。").font(.footnote)
                    }
                }
            }
            .navigationTitle("观察数量").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit(number) }.disabled(number == nil).accessibilityIdentifier("saveCount")
                }
            }
            .onAppear { text = String(selections.count(for: group)) }
            .alert("数量保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func adjust(_ step: Int, icon: String, label: String) -> some View {
        Button { text = String(max(1, min(99_999_999, (number ?? 0) + step))) } label: {
            Image(systemName: icon).font(.title).frame(width: 44, height: 44)
        }.buttonStyle(.borderless).accessibilityLabel(label)
            .disabled(step < 0 ? (number ?? 0) <= 1 : number == 99_999_999)
    }

    private func commit(_ count: Int?) {
        var next = selections
        next.counts[group.id] = count
        do {
            try save(next)
            selections = next
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct ChecklistAssistant: View {
    let date: String?
    let groups: [SpeciesSummary]
    @Binding var selections: DailySelections
    let save: (DailySelections) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SpeciesSummary?
    @State private var withCount = false
    @State private var excluded = Set<String>()
    @State private var copied: String?
    @State private var failure: String?
    @State private var files: ShareItems?
    private var included: [SpeciesSummary] { groups.filter { !excluded.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button { transfer(asFile: false) } label: {
                            Label(copied == "draft" ? "已复制，粘贴到扩展" : "复制给电脑扩展 · \(included.count) 种",
                                  systemImage: copied == "draft" ? "checkmark" : "doc.on.doc")
                                .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("copyChecklist")
                        Button { transfer(asFile: true) } label: {
                            Image(systemName: "square.and.arrow.up").frame(minHeight: 32)
                        }.buttonStyle(.bordered).accessibilityLabel("分享补录文件").accessibilityIdentifier("shareChecklist")
                    }.disabled(date == nil || included.isEmpty)
                } header: {
                    Text(date ?? "未记录日期").textCase(nil)
                } footer: {
                    Text(date == nil ? "缺少日期时可逐种复制。" : "只勾选同一次观鸟的鸟种。打开电脑上的 Edit Species，在扩展里粘贴或打开补录文件。仅传递日期、鸟名、物种代码、数量和估算标记。")
                }
                Section {
                    Picker("逐种复制", selection: $withCount) {
                        Text("网页 · 鸟名").tag(false)
                        Text("手机 · 数量 + 鸟名").tag(true)
                    }.pickerStyle(.segmented)
                } header: { Text("逐种复制") }
                  footer: {
                    Text(withCount ? "手机快捷录入会累加数量。已有记录请直接改总数，避免重复。" : "点复制图标，在网页上搜索鸟名。点数量可修改。")
                }
                Section {
                    ForEach(groups) { group in row(group) }
                } header: {
                    HStack {
                        Text("整批复制已选 \(included.count) / \(groups.count)")
                        Spacer()
                        Button(excluded.isEmpty ? "取消全选" : "全选") {
                            excluded = excluded.isEmpty ? Set(groups.map(\.id)) : []
                        }
                    }
                }
            }
            .navigationTitle("eBird 补录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .sheet(item: $editing) { group in
                ObservationCountEditor(group: group, selections: $selections, save: save)
            }
            .sheet(item: $files) { ShareView(items: $0.urls) }
            .onChange(of: withCount) { copied = nil }
            .onChange(of: excluded) { copied = nil }
            .onChange(of: selections.counts) { copied = nil }
            .alert("补录数据导出失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private func row(_ group: SpeciesSummary) -> some View {
        let entry = ChecklistDraft.Entry(group: group, selections: selections)
        let skip = excluded.contains(group.id)
        return HStack(spacing: 8) {
            Button {
                if !excluded.insert(group.id).inserted { excluded.remove(group.id) }
            } label: {
                Image(systemName: skip ? "circle" : "checkmark.circle.fill").font(.title3)
                    .frame(minWidth: 30, minHeight: 44)
            }.accessibilityLabel((skip ? "选入" : "排除") + entry.name)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.headline)
                if !entry.scientific.isEmpty {
                    Text(entry.scientific).font(.caption.italic()).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button((entry.estimated ? "估 " : "") + "\(entry.count) 只") { editing = group }
                .font(.subheadline.weight(.medium)).accessibilityIdentifier("adjustCount-" + group.id)
            Button {
                UIPasteboard.general.string = entry.quickEntry(withCount: withCount)
                copied = group.id
            } label: {
                Image(systemName: copied == group.id ? "checkmark.circle.fill" : "doc.on.doc")
                    .frame(width: 40, height: 44)
            }.accessibilityLabel((copied == group.id ? "已复制 " : "复制 ") + entry.quickEntry(withCount: withCount))
                .accessibilityIdentifier("copyEntry-" + group.id)
        }.buttonStyle(.borderless)
    }

    private func transfer(asFile: Bool) {
        guard let date, !included.isEmpty else { return }
        do {
            let content = try ChecklistDraft(date: date, groups: included, selections: selections).text()
            if asFile {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent("InsBirding-eBird-\(date).json")
                try content.write(to: url, atomically: true, encoding: .utf8)
                files = ShareItems(urls: [url])
            } else {
                UIPasteboard.general.string = content
                copied = "draft"
            }
        } catch { failure = error.localizedDescription }
    }
}
