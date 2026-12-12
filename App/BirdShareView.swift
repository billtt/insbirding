import SwiftUI
import Photos
import CoreLocation
import MapKit
import InsBirdingCore

struct BirdShareSession: Identifiable {
    let id = UUID()
    let date: String?
    let batches: [BirdBatch]
    let folder: URL
}
private struct ShareImage: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

struct BirdShareView: View {
    let session: BirdShareSession
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>
    @State private var title = ""
    @State private var titleEdited = false
    @FocusState private var titleFocused: Bool
    @State private var mergeSpecies = true
    @State private var busy = false
    @State private var notice: String?
    @State private var image: ShareImage?
    @State private var files: ShareItems?
    @State private var locationNote = "没有拍摄地点时可自行填写，留空则只显示日期。"
    @State private var locations: [ShareCoordinate: String] = [:]
    init(session: BirdShareSession) {
        self.session = session
        _selected = State(initialValue: Set(session.batches.map(\.id)))
    }
    private var batches: [BirdBatch] { BirdSharing.selectedBatches(session.batches, ids: selected, dateKey: session.date) }
    private var items: [BirdShareItem] { BirdSharing.items(batches, mergeSpecies: mergeSpecies) }
    private var coordinate: ShareCoordinate? { BirdSharing.coordinate(batches) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack { Text("拍摄日期"); Spacer(); Text(session.date ?? "未记录日期").foregroundStyle(.secondary) }
                    TextField("标题（可留空）", text: Binding(get: { title }, set: { title = String($0.prefix(100)); titleEdited = true; locationNote = "标题可修改或留空；留空时长图只显示日期。" }))
                        .focused($titleFocused).submitLabel(.done).onSubmit { titleFocused = false }
                        .accessibilityIdentifier("shareTitle")
                } header: { Text("分享标题") } footer: { Text(locationNote) }
                Section {
                    Toggle("长图合并同鸟种", isOn: $mergeSpecies).accessibilityIdentifier("mergeShareSpecies")
                    Text("长图共 \(items.count) 项；JSON 保留所选的全部 \(batches.count) 批。")
                        .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("shareSummary")
                } footer: { Text("使用每批已选的鸟名与代表照片。合并时优先使用手动选定的代表照片，其次选择分数较高的批次。") }
                Section {
                    ForEach(session.batches) { batch in
                        Button { if !selected.insert(batch.id).inserted { selected.remove(batch.id) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(batch.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(batch.id) ? Color.teal : Color.secondary)
                                if let photo = batch.representative {
                                    Thumbnail(url: session.folder.appendingPathComponent(photo.localFile), box: batch.preferredBird(for: photo)?.box)
                                        .frame(width: 64, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(batch.displayTitle).foregroundStyle(.primary).lineLimit(1)
                                    Text("\(time(batch)) · \(batch.photos.count) 张").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("shareBatch-" + batch.id.uuidString)
                            .accessibilityValue(selected.contains(batch.id) ? "已选择" : "未选择")
                    }
                } header: {
                    HStack {
                        Text("选择批次 · \(batches.count)/\(session.batches.count)")
                        Spacer()
                        Button(selected.count == session.batches.count ? "取消全选" : "全选") {
                            selected = selected.count == session.batches.count ? [] : Set(session.batches.map(\.id))
                        }.textCase(nil).accessibilityIdentifier("selectAllShareBatches")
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
            .navigationTitle("分享当日观鸟").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .task(id: coordinate) { await suggestTitle() }
            .sheet(item: $files) { ShareView(items: $0.urls) }
            .sheet(item: $image) { ShareImagePreview(image: $0) }
            .alert("分享", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("好") { notice = nil } } message: { Text(notice ?? "") }
        }
    }
    private func action(_ label: String, icon: String, identifier: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 7) { Image(systemName: icon).font(.title3); Text(label).font(.caption.weight(.semibold)) }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
        }.buttonStyle(.bordered).disabled(busy || batches.isEmpty).accessibilityIdentifier(identifier)
    }
    private func time(_ batch: BirdBatch) -> String {
        guard let photo = batch.representative, let value = photo.result?.capturedAt ?? photo.captureMetadata?.capturedAt, value.count >= 19 else { return "时间未记录" }
        return String(value.dropFirst(11).prefix(8))
    }
    private func exportJSON() {
        titleFocused = false
        do {
            let folder = try temporaryFolder()
            let url = folder.appendingPathComponent("InsBirding-\(session.date ?? "undated").json")
            try BirdShareConfiguration(date: session.date, title: title, batches: batches).jsonData().write(to: url, options: .atomic)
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
                .alert("分享长图", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("好") { notice = nil } } message: { Text(notice ?? "") }
        }
    }
    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard status == .authorized || status == .limited else { throw PhotoLibraryAccess.failure("未获准保存到相册，请在系统设置中允许 InsBirding 添加照片。") }
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions(); options.originalFilename = image.url.lastPathComponent
                    request.addResource(with: .photo, fileURL: image.url, options: options)
                }
                notice = "长图已保存到系统相册，可以分享至社交媒体。"
            } catch { notice = error.localizedDescription }
        }
    }
}
