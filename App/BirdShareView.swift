import SwiftUI
import CoreLocation
import MapKit
import InsBirdingCore

private struct ShareImage: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

struct BirdShareView: View {
    let session: BirdShareSession
    @Environment(\.dismiss) private var dismiss
    private let groups: [SpeciesSummary]
    private let choices: [String: SummaryChoice]
    @State private var selected: Set<String>
    @State private var title = ""
    @State private var titleEdited = false
    @FocusState private var titleFocused: Bool
    @State private var busy = false
    @State private var notice: String?
    @State private var image: ShareImage?
    @State private var files: ShareItems?
    @State private var locationNote = "没有拍摄地点时可自行填写，留空则只显示日期。"
    @State private var locations: [ShareCoordinate: String] = [:]
    init(session: BirdShareSession, groups: [SpeciesSummary], choices: [String: SummaryChoice]) {
        self.session = session
        self.groups = groups
        self.choices = choices
        _selected = State(initialValue: Set(groups.map(\.id)))
    }
    private var items: [BirdShareItem] {
        groups.filter { selected.contains($0.id) }.map { $0.selected(choices[$0.id]).item }
    }
    private var batches: [BirdBatch] {
        let sources = Set(groups.filter { selected.contains($0.id) }.flatMap { $0.ranked.map(\.item.batchID) })
        return session.batches.filter { sources.contains($0.id) }
    }
    private var coordinate: ShareCoordinate? {
        BirdSharing.coordinate(items.map { BirdBatch(photos: [$0.photo]) })
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack { Text("拍摄日期"); Spacer(); Text(session.date ?? "未记录日期").foregroundStyle(.secondary) }
                    TextField("标题（可留空）", text: Binding(get: { title }, set: { title = String($0.prefix(100)); titleEdited = true; locationNote = "标题可修改或留空；留空时长图只显示日期。" }))
                        .focused($titleFocused).submitLabel(.done).onSubmit { titleFocused = false }
                        .accessibilityIdentifier("shareTitle")
                } header: { Text("导出标题") } footer: { Text(locationNote) }
                Section {
                    Text("已选 \(items.count) 种鸟，每种导出一张汇总默认图。")
                        .font(.subheadline).accessibilityIdentifier("shareSummary")
                } footer: {
                    Text("JSON 另含所选鸟种所在批次的完整记录，包括原有拍摄地点和同批其他照片的信息。")
                }
                Section {
                    ForEach(groups) { group in
                        let item = group.selected(choices[group.id]).item
                        Button { if !selected.insert(group.id).inserted { selected.remove(group.id) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(group.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(group.id) ? Color.teal : Color.secondary)
                                Thumbnail(url: session.folder.appendingPathComponent(item.photo.localFile), box: item.box)
                                    .frame(width: 64, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.name).foregroundStyle(.primary).lineLimit(1)
                                    Text(item.photo.filename).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("shareSpecies-" + group.id)
                            .accessibilityValue(selected.contains(group.id) ? "已选择" : "未选择")
                    }
                } header: {
                    HStack {
                        Text("选择鸟种 · \(selected.count)/\(groups.count)")
                        Spacer()
                        Button(selected.count == groups.count ? "取消全选" : "全选") {
                            selected = selected.count == groups.count ? [] : Set(groups.map(\.id))
                        }.textCase(nil).accessibilityIdentifier("selectAllShareSpecies")
                    }
                }
            }
            .disabled(busy)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if busy { ProgressView("正在生成长图…").font(.subheadline) }
                    HStack(spacing: 12) {
                        action("JSON 记录", icon: "doc.text", identifier: "shareJSON") { exportJSON() }
                        action("列表长图", icon: "list.bullet.rectangle", identifier: "shareListImage") { render(.list) }
                        action("双列长图", icon: "square.grid.2x2", identifier: "shareGridImage") { render(.grid) }
                    }
                }.padding().background(.bar)
            }
            .navigationTitle("导出当日汇总").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .task(id: coordinate) { await suggestTitle() }
            .sheet(item: $files) { ShareView(items: $0.urls) }
            .sheet(item: $image) { ShareImagePreview(image: $0).photoSaveFeedback() }
            .alert("分享", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("好") { notice = nil } } message: { Text(notice ?? "") }
        }
    }
    private func action(_ label: String, icon: String, identifier: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 7) { Image(systemName: icon).font(.title3); Text(label).font(.caption.weight(.semibold)) }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
        }.buttonStyle(.bordered).disabled(busy || selected.isEmpty).accessibilityIdentifier(identifier)
    }
    private func exportJSON() {
        titleFocused = false
        do {
            let folder = try temporaryFolder()
            let url = folder.appendingPathComponent("InsBirding-\(session.date ?? "undated").json")
            try BirdShareConfiguration(date: session.date, title: title, batches: batches, summaryItems: items).jsonData().write(to: url, options: .atomic)
            files = ShareItems(urls: [url])
        } catch { notice = error.localizedDescription }
    }
    private func render(_ layout: BirdShareRenderer.Layout) {
        titleFocused = false
        let chosen = items, heading = title
        busy = true
        Task {
            defer { busy = false }
            do {
                let output = try temporaryFolder().appendingPathComponent("InsBirding-\(session.date ?? "undated")-\(layout.rawValue).jpg")
                let url = try await BirdShareRenderer.shared.render(items: chosen, folder: session.folder, title: heading, date: session.date, layout: layout, destination: output)
                image = ShareImage(url: url, title: layout.title)
            } catch { notice = error.localizedDescription }
        }
    }
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BirdSharing/" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    @MainActor private func suggestTitle() async {
        guard !titleEdited else { return }
        guard let coordinate else {
            title = ""; locationNote = "所选照片没有拍摄地点。可自行填写标题，留空则只显示日期。"; return
        }
        if let cached = locations[coordinate] { title = cached; return }
        title = ""; locationNote = "正在读取照片的拍摄地点…你也可以直接填写标题。"
        do {
            let name = try await SharePlaceName.resolve(coordinate)
            guard !Task.isCancelled, !titleEdited else { return }
            title = name ?? ""
            if let name { locations[coordinate] = name }
            locationNote = name == nil ? "无法获取地名，可自行填写；留空则只显示日期。" : "默认使用首张带地点照片的拍摄地，可修改或清空。"
        } catch {
            guard !Task.isCancelled, !titleEdited else { return }
            locationNote = "暂时无法获取拍摄地名，可自行填写；留空则只显示日期。"
        }
    }
}

@MainActor private enum SharePlaceName {
    static func resolve(_ coordinate: ShareCoordinate) async throws -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            request.preferredLocale = .current
            let item = try await request.mapItems.first
            return item?.name ?? item?.addressRepresentations?.cityName
        } else {
            let place = try await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: .current).first
            return place?.areasOfInterest?.first ?? place?.name ?? place?.locality
        }
    }
}

private struct ShareImagePreview: View {
    let image: ShareImage
    @EnvironmentObject private var feedback: PhotoSaveFeedback
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var notice: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                if let picture = UIImage(contentsOfFile: image.url.path) {
                    Image(uiImage: picture).resizable().scaledToFit().accessibilityIdentifier("shareImagePreview")
                }
            }.background(Color(white: 0.94))
                .navigationTitle(image.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("返回") { dismiss() }.disabled(saving) } }
                .safeAreaInset(edge: .bottom) {
                    Button { save() } label: {
                        HStack { if saving { ProgressView() }; Label(saving ? "正在保存…" : "保存到相册", systemImage: "square.and.arrow.down") }.frame(maxWidth: .infinity).padding(8)
                    }.buttonStyle(.borderedProminent).disabled(saving).padding().background(.bar).accessibilityIdentifier("saveShareImage")
                }
                .interactiveDismissDisabled(saving)
                .alert("保存失败", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("好") { notice = nil } } message: { Text(notice ?? "") }
        }
    }
    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await BirdCropExport.shared.save(url: image.url, box: nil, filename: image.url.lastPathComponent)
                feedback.saved()
            } catch { notice = error.localizedDescription }
        }
    }
}
