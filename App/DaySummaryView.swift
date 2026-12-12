import SwiftUI
import InsBirdingCore

struct BirdShareSession: Identifiable, Sendable {
    let id = UUID()
    let date: String?
    var batches: [BirdBatch]
    let folder: URL
    var dayID: String { CaptureDay.key(from: date) ?? "undated" }

    private var choicesURL: URL {
        folder.deletingLastPathComponent().appendingPathComponent("SummarySelections", isDirectory: true)
            .appendingPathComponent(dayID + ".json")
    }
    func loadSelections() throws -> DailySelections {
        guard FileManager.default.fileExists(atPath: choicesURL.path) else { return DailySelections() }
        return try JSONDecoder().decode(DailySelections.self, from: Data(contentsOf: choicesURL))
    }
    func saveSelections(_ selections: DailySelections) throws {
        try FileManager.default.createDirectory(at: choicesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(selections).write(to: choicesURL, options: .atomic)
    }
}

private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)

struct DaySummaryView: View {
    @State var session: BirdShareSession
    let measured: ([BirdTarget: BirdQuality]) -> Void
    let review: (BirdTarget) -> Void
    @EnvironmentObject private var store: BirdStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []
    @State private var result: SummaryScoring.Result?
    @State private var processed = 0
    @State private var total = 0
    @State private var selections = DailySelections()
    @State private var editingCount: SpeciesSummary?
    @State private var showChecklist = false
    private var choices: [String: SummaryChoice] { selections.choices }
    @State private var export = false
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let result {
                    if result.summary.groups.isEmpty && result.summary.pending.isEmpty {
                        ContentUnavailableView("当天没有可汇总的鸟图", systemImage: "bird",
                                               description: Text(result.unavailable > 0 ? "部分照片无法读取，请检查原图。" : "仅显示有鸟框和鸟名的照片。"))
                    } else {
                        gallery(result)
                    }
                } else if let error {
                    ContentUnavailableView("无法读取当日选图", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    VStack(spacing: 14) {
                        if total > 0 {
                            ProgressView(value: Double(processed), total: Double(total))
                            Text("正在评估鸟图 · \(processed) / \(total)").monospacedDigit()
                        } else { ProgressView("正在整理鸟种…") }
                        Text("首次评估需要一些时间，已完成的评分会保留在本机。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding(32)
                }
            }
            .navigationTitle("当日汇总").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { key in
                if let summary = result?.summary, let group = summary.groups.first(where: { $0.id == key }) {
                    SpeciesPhotosView(group: group, folder: session.folder, selections: $selections, save: session.saveSelections,
                                      names: summary.groups.compactMap(\.best.item.species)) { name in
                        guard name.id.lowercased() != group.id else { return }
                        let updated = try store.renameSummaryGroup(group, to: name, session: session,
                                                                   summary: summary, selections: selections)
                        session = updated.session
                        selections = updated.selections
                        path = []
                        regroup()
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { export = true } label: { Label("导出", systemImage: "square.and.arrow.up") }
                        .disabled(result?.summary.groups.isEmpty != false).accessibilityIdentifier("exportSummary")
                }
            }
            .sheet(isPresented: $export) {
                BirdShareView(session: session, groups: result?.summary.groups ?? [], choices: choices)
            }
            .sheet(item: $editingCount) { group in
                ObservationCountEditor(group: group, selections: $selections, save: session.saveSelections)
            }
            .sheet(isPresented: $showChecklist) {
                ChecklistAssistant(date: session.date, groups: result?.summary.groups ?? [],
                                   selections: $selections, save: session.saveSelections)
            }
            .task {
                guard result == nil else { return }
                do {
                    selections = try session.loadSelections()
                    let ranked = try await SummaryScoring.shared.rank(session: session, choices: choices) { done, count in
                        await MainActor.run { processed = done; total = count }
                    }
                    if !Task.isCancelled { result = ranked; measured(ranked.qualities) }
                } catch is CancellationError { }
                catch { self.error = error.localizedDescription }
            }
        }.photoSaveFeedback()
    }

    private func regroup() {
        guard let result else { return }
        let summary = DaySummary(batches: session.batches, date: session.date,
                                 qualities: result.qualities, choices: choices)
        self.result = SummaryScoring.Result(summary: summary, qualities: result.qualities, unavailable: result.unavailable)
    }

    private func gallery(_ result: SummaryScoring.Result) -> some View {
        ScrollView {
            HStack {
                Text(session.date ?? "未记录日期")
                Text("· \(result.summary.groups.count) 种鸟").fontWeight(.semibold)
                Spacer()
                if !result.summary.groups.isEmpty {
                    Button { showChecklist = true } label: {
                        Label("eBird 补录", systemImage: "checklist").fontWeight(.semibold)
                            .foregroundStyle(.teal).frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("ebirdChecklist")
                }
            }.font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
            if !result.summary.pending.isEmpty {
                NavigationLink {
                    PendingSpeciesView(groups: result.summary.pending, folder: session.folder, review: review)
                } label: {
                    HStack {
                        Label("待核对", systemImage: "questionmark.circle")
                        Spacer()
                        Text("\(result.summary.pending.count) 个候选鸟名")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline).padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }.accessibilityIdentifier("pendingSpecies")
            }
            if result.summary.groups.isEmpty {
                ContentUnavailableView("暂时没有可导出的鸟种", systemImage: "bird", description: Text("从待核对中选择照片，确认鸟名后再打开汇总。"))
            }
            if result.unavailable > 0 {
                Text("\(result.unavailable) 张照片无法读取，已跳过。").font(.footnote).foregroundStyle(.orange)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(result.summary.groups) { group in
                    let choice = choices[group.id]
                    let selected = group.selected(choice)
                    let url = session.folder.appendingPathComponent(selected.item.photo.localFile)
                    let better = group.betterPhotos(than: choice)
                    VStack(spacing: 0) {
                        NavigationLink(value: group.id) {
                            VStack(alignment: .leading, spacing: 7) {
                                SummaryCrop(url: url, box: selected.id.box)
                                    .overlay(alignment: .topLeading) {
                                        if !better.isEmpty {
                                            Label("有更优新图", systemImage: "sparkles")
                                                .font(.caption.bold()).padding(6).foregroundStyle(.white)
                                                .background(.teal, in: Capsule()).padding(6)
                                        }
                                    }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(selected.item.name).font(.headline).lineLimit(1).minimumScaleFactor(0.68)
                                    Text("\(group.ranked.count) 张" + (selected.id == choice?.target ? " · 手选" : ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }.padding(.leading, 3).frame(maxWidth: .infinity, alignment: .leading)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("summarySpecies-" + group.id)
                        HStack(spacing: 4) {
                            Button { editingCount = group } label: {
                                HStack(spacing: 4) {
                                    Text((selections.counts[group.id] == nil ? "估 " : "") + "\(selections.count(for: group)) 只")
                                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.6)
                                    Image(systemName: "pencil").font(.caption)
                                }.frame(maxWidth: .infinity, minHeight: 34)
                                    .background(.teal.opacity(0.10), in: Capsule())
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }.accessibilityIdentifier("editCount-" + group.id)
                            SaveBirdPhotoButton(url: url, box: selected.id.box, overlayStyle: false, accessibilityID: "saveSummary-" + group.id)
                        }
                    }
                        .padding(8).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }.contentMargins(.horizontal, 14).contentMargins(.vertical, 12)
            .background(Color(uiColor: .systemGroupedBackground))
            .onAppear {
                // Resetting a pick from an older version must not leave an ineligible
                // crop in the automatic ranking or export until the next launch.
                let removedOverride = result.summary.groups.contains { group in
                    group.ranked.contains { $0.reviewReason != nil && $0.id != choices[group.id]?.target }
                }
                if removedOverride { regroup() }
            }
    }
}

private struct PendingSpeciesView: View {
    let groups: [SpeciesSummary]
    let folder: URL
    let review: (BirdTarget) -> Void

    var body: some View {
        List {
            Section {
                ForEach(groups) { group in
                    DisclosureGroup {
                        ForEach(group.ranked) { entry in
                            Button { review(entry.id) } label: {
                                HStack {
                                    Thumbnail(url: folder.appendingPathComponent(entry.item.photo.localFile), box: entry.id.box)
                                        .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.item.photo.filename).lineLimit(1).truncationMode(.middle)
                                        Text("\(entry.quality.width) × \(entry.quality.height) 像素")
                                            .font(.caption).foregroundStyle(.secondary)
                                        if let score = entry.item.species?.score,
                                           let detection = entry.item.photo.result?.detectedBirds.first(where: { $0.id == entry.item.birdID })?.detectionScore {
                                            Text(String(format: "检测 %.0f%% · 鸟种 %.0f%%", detection * 100, score * 100))
                                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Text(entry.reviewReason?.rawValue ?? "待核对").font(.caption)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                }.contentShape(Rectangle())
                            }.accessibilityIdentifier("reviewBird-" + entry.item.photo.filename)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Thumbnail(url: folder.appendingPathComponent(group.best.item.photo.localFile), box: group.best.id.box)
                                .frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.best.item.name).font(.headline)
                                Text("\(group.ranked.count) 张 · " + (group.best.reviewReason?.rawValue ?? "待核对"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("这些候选不计入汇总和选图。展开后点照片可回到对应鸟框，点鸟名确认或用铅笔更正。")
                    .textCase(nil)
            }
        }.navigationTitle("待核对").navigationBarTitleDisplayMode(.inline)
    }
}

private struct SpeciesPhotosView: View {
    let group: SpeciesSummary
    let folder: URL
    @Binding var selections: DailySelections
    let save: (DailySelections) throws -> Void
    let names: [Candidate]
    let rename: (Candidate) throws -> Void
    @State private var editing = false
    @State private var zoom: BirdZoomTarget?
    @State private var notice: String?

    var body: some View {
        let choice = selections.choices[group.id]
        let current = group.selected(choice)
        let better = group.betterPhotos(than: choice)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("共 \(group.ranked.count) 张，按鸟框像素和估算清晰度从高到低排列。点图可放大查看。")
                    .font(.footnote).foregroundStyle(.secondary)
                if !better.isEmpty {
                    HStack {
                        Label("有更优的新照片", systemImage: "sparkles")
                        Spacer()
                        Button("保留当前图") { choose(current.id) }
                    }.font(.subheadline).padding(12).background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(group.ranked.enumerated()), id: \.element.id) { index, entry in
                        let selected = entry.id == current.id
                        let url = folder.appendingPathComponent(entry.item.photo.localFile)
                        VStack(spacing: 6) {
                            Button { zoom = BirdZoomTarget(url: url, box: entry.id.box) } label: {
                                SummaryCrop(url: url, box: entry.id.box)
                                    .overlay(alignment: .topLeading) {
                                        Text("#\(index + 1)" + (better.contains(entry.id.photoID) && entry.quality.score > current.quality.score ? " · 更优新图" : ""))
                                            .font(.caption.bold()).padding(6).foregroundStyle(.white)
                                            .background(.black.opacity(0.6), in: Capsule()).padding(6)
                                    }
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.teal : .clear, lineWidth: 3))
                            }.buttonStyle(.plain).accessibilityLabel("放大第 \(index + 1) 张鸟图")
                            Text(entry.item.photo.filename).font(.caption).lineLimit(1).truncationMode(.middle)
                            Text("\(entry.quality.width.formatted(.number.grouping(.never))) × \(entry.quality.height.formatted(.number.grouping(.never))) 像素")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Button { choose(entry.id) } label: {
                                Label(selected ? (choice?.target == entry.id ? "已设为默认" : "自动首选") : "设为默认",
                                      systemImage: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.subheadline).frame(maxWidth: .infinity, minHeight: 32)
                            }.buttonStyle(.bordered).accessibilityIdentifier("chooseSummary-\(index)")
                                .accessibilityValue(selected ? "已选中" : "未选中")
                        }
                    }
                }
            }.padding(16)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 0) {
                    Text(current.item.name).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                    Button { editing = true } label: {
                        Image(systemName: "pencil.circle").font(.title3).frame(width: 44, height: 44)
                    }.accessibilityLabel("修改鸟名").accessibilityIdentifier("editSummaryName")
                }
            }
            if choice != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("恢复自动") { choose(nil) }.accessibilityIdentifier("resetSummary")
                }
            }
        }
        .sheet(isPresented: $editing) {
            BirdNameForm(current: current.item.species, known: names, groupSize: group.ranked.count, onSave: rename)
        }
        .fullScreenCover(item: $zoom) { BirdFullScreenView(url: $0.url, box: $0.box) }
        .alert("选图保存失败", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好") { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private func choose(_ target: BirdTarget?) {
        var next = selections
        next.choices[group.id] = target.flatMap(group.choice)
        do {
            try save(next)
            selections = next
        } catch { notice = error.localizedDescription }
    }
}
