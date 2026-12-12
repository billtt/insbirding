import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import InsBirdingCore
import ImageIO

@main struct InsBirdingApp: App {
    @StateObject private var store=BirdStore()
    @StateObject private var modelSetup=ModelSetupController()
    private var previewSize: CGSize? {
        #if DEBUG
        // Exercise phone-sized content on the paired iPad without changing saved records.
        if ProcessInfo.processInfo.arguments.contains("--phone-layout-preview") { return CGSize(width:393,height:730) }
        #endif
        return nil
    }
    var body: some Scene {
        WindowGroup {
            MainView().frame(width:previewSize?.width,height:previewSize?.height).environmentObject(store).environmentObject(modelSetup).tint(.teal)
        }
    }
}
struct MainView: View {
    @EnvironmentObject var store: BirdStore
    @EnvironmentObject var modelSetup: ModelSetupController
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings=false
    @State private var photoPicker=false
    @State private var camera=false
    @State private var importingPhotos=false
    @State private var importNotice:String?
    @State private var merging=false
    @State private var deleting:BirdBatch?
    @State private var titleQualities: [BirdTarget: BirdQuality] = [:]
    @State private var summary: BirdShareSession?
    @State private var editor: BirdNameTarget?
    @State private var zoom: BirdZoomTarget?
    var body: some View {
        GeometryReader { geometry in
            let portrait = geometry.size.width < geometry.size.height || geometry.size.width < 600
            if portrait {
                NavigationStack {
                    VStack(spacing: 0) {
                        reviewPane(vertical: true)
                        horizontalBatches
                    }
                    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                    .toolbar { mainToolbar(portrait:true) }
                }
            } else {
                NavigationSplitView {
                    VStack(spacing:0) {
                        HStack {
                            BatchNavigationButton(step:-1)
                            Spacer()
                            Text("快门批次").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            BatchNavigationButton(step:1)
                        }.padding(.horizontal,8)
                        List {
                        Section {
                            ForEach(store.visibleBatches) { batch in
                                batchButton(batch)
                                    .listRowBackground(store.selectedBatch == batch.id ? Color.teal.opacity(0.12) : Color.clear)
                            }
                        }
                    }
                    }
                    .safeAreaInset(edge:.bottom) {
                        FTPControl(compact:false).padding(.horizontal,16).padding(.vertical,10)
                            .background(.bar).overlay(alignment:.top) { Divider() }
                    }
                    .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 320)
                    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                    .toolbar { mainToolbar(portrait:false) }
                } detail: {
                    reviewPane(vertical: false)
                        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItemGroup(placement:.topBarTrailing) { photoActions } }
                }
            }
        }
        .photoSaveFeedback()
        .background(InteractionMonitor { touching in store.userInteraction(touching:touching) }.frame(width:0,height:0))
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--start-receiver") { store.startFTP() }
            if ProcessInfo.processInfo.arguments.contains("--test-idle-follow") {
                Task { await store.scheduleIdleFollowTest() }
            }
            if ProcessInfo.processInfo.arguments.contains("--benchmark-photos") {
                do { try await OnDeviceBioCLIP.shared.benchmarkPhotos { status in Task { @MainActor in store.message=status } } }
                catch { store.message=error.localizedDescription }
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--benchmark-bioclip") {
                if let compute=ProcessInfo.processInfo.environment["INSBIRDING_COMPUTE"] { store.localCompute=compute }
                settings=true
                await store.runLocalBenchmark()
                return
            }
            #endif
            await modelSetup.prepare(store:store)
        }
        .task(id:scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                store.refreshFTPAddresses()
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
            }
        }
        .onChange(of:scenePhase) { _, phase in
            if phase == .active { store.userInteraction(touching:false);store.retryPending() }
        }
        .task(id: store.selectedDateKey) {
            let session = BirdShareSession(date: store.selectedDateKey, batches: store.visibleBatches, folder: store.folder)
            if let quality = try? await SummaryScoring.shared.titleQualities(session: session), !Task.isCancelled {
                titleQualities = quality
            }
        }
        .onChange(of:store.currentPhoto?.id) { _,_ in
            if store.selectedPhoto == nil { store.selectedBirdID = nil }
        }
        .onChange(of:modelSetup.busy) { _, busy in UIApplication.shared.isIdleTimerDisabled=busy || store.receiving || store.localBenchmarkRunning }
        .onChange(of:store.receiving) { _, receiving in UIApplication.shared.isIdleTimerDisabled=receiving || modelSetup.busy || store.localBenchmarkRunning }
        .sheet(isPresented:$modelSetup.showSetup) { ModelSetupView().environmentObject(store).environmentObject(modelSetup) }
        .sheet(isPresented:$settings) { SettingsView().environmentObject(store).environmentObject(modelSetup) }
        .sheet(item: $summary) { session in
            DaySummaryView(session: session, measured: { titleQualities = $0 }) { target in
                guard store.review(target) else { return }
                summary = nil
            }
        }
        .sheet(item:$editor) { BirdNameEditor(target:$0) }
        .fullScreenCover(item:$zoom) { BirdFullScreenView(url:$0.url,box:$0.box,filename:$0.filename) }
        .sheet(isPresented:$photoPicker) {
            PhotoLibraryPicker { results in
                photoPicker=false
                guard !results.isEmpty else { return }
                importingPhotos=true
                Task {
                    var failures:[String]=[]
                    for item in results {
                        do { try await store.importPhoto(PhotoLibraryAccess.selectedFile(item)) }
                        catch { failures.append(error.localizedDescription) }
                    }
                    importingPhotos=false
                    if !failures.isEmpty { importNotice="有 \(failures.count) 张照片未能导入："+failures[0] }
                }
            }
        }
        .fullScreenCover(isPresented:$camera) {
            BirdCameraPicker { result in
                camera=false
                switch result {
                case .success(let item):
                    if let item { importingPhotos=true;Task {
                        do { try await store.importPhoto(item) } catch { importNotice=error.localizedDescription }
                        importingPhotos=false
                    } }
                case .failure(let error):importNotice=error.localizedDescription
                }
            }.ignoresSafeArea()
        }
        .alert("提示",isPresented:Binding(get:{importNotice != nil},set:{if !$0 { importNotice=nil }})) { Button("好") { importNotice=nil } } message: { Text(importNotice ?? "") }
        .alert("删除这一批的 \(deleting?.photos.count ?? 0) 张照片？",isPresented:Binding(get:{deleting != nil},set:{if !$0 { deleting=nil }}),presenting:deleting) { target in
            Button("删除本批照片与记录",role:.destructive) {
                do { try store.deleteBatch(id:target.id,expectedPhotoIDs:Set(target.photos.map(\.id))) }
                catch { importNotice=error.localizedDescription }
                deleting=nil
            }
            Button("取消",role:.cancel) { deleting=nil }
        } message: { _ in Text("只删除 InsBirding 内的照片和记录，相机与系统相册中的原图保留。") }
        .confirmationDialog("合并后保留上一批的确认；当前批的独立确认会被移除。",isPresented:$merging,titleVisibility:.visible) { Button("合并到上一批",role:.destructive) { store.mergePrevious() } }
    }
    @ViewBuilder private func reviewPane(vertical: Bool) -> some View {
        if let batch = store.currentBatch, let photo = store.currentPhoto {
            BatchReviewPane(batch: batch, photo: photo, vertical: vertical, merging: $merging, editor: $editor) { url, box in
                zoom = BirdZoomTarget(url:url,box:box,filename:photo.filename)
            }
        } else {
            VStack {
                ContentUnavailableView(store.batches.isEmpty ? "让每次快门都有记录" : "所选日期暂无批次", systemImage:"bird", description:Text(store.batches.isEmpty ? "开始接收相机照片，或从相册选择、直接拍照。" : "可以选择其他日期，或添加照片。"))
                Button("连接与设置") { settings = true }.buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    @ToolbarContentBuilder private func mainToolbar(portrait:Bool) -> some ToolbarContent {
        ToolbarItemGroup(placement:.topBarLeading) {
            Button { settings=true } label: { Image(systemName:"gearshape") }.accessibilityLabel("连接与设置")
            if portrait { FTPControl(compact:true) }
        }
        ToolbarItemGroup(placement:.topBarTrailing) {
            BatchDateMenu()
            if portrait { photoActions }
        }
    }
    @ViewBuilder private var photoActions:some View {
            Button {
                summary = BirdShareSession(date: store.selectedDateKey, batches: store.visibleBatches, folder: store.folder)
            } label: { Image(systemName: "square.grid.2x2") }
                .disabled(store.visibleBatches.isEmpty).accessibilityLabel("当日汇总").accessibilityIdentifier("summaryDay")
            Menu {
                Button { photoPicker=true } label: { Label("从相册选择",systemImage:"photo.on.rectangle") }
                Button { Task {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera) else { importNotice="此设备没有可用相机。";return }
                    let status=AVCaptureDevice.authorizationStatus(for:.video)
                    let allowed=status == .authorized ? true : (status == .notDetermined ? await AVCaptureDevice.requestAccess(for:.video) : false)
                    if allowed { camera=true } else { importNotice="请在系统设置中允许 InsBirding 使用相机。" }
                } } label: { Label("拍照",systemImage:"camera") }
            } label: {
                if importingPhotos { ProgressView() } else { Image(systemName:"plus") }
            }.disabled(importingPhotos).accessibilityLabel("添加照片").accessibilityIdentifier("addPhoto")
    }
    private var horizontalBatches:some View {
        VStack(alignment:.leading,spacing:4) {
            if !store.visibleBatches.isEmpty { HStack(spacing:0) {
                BatchNavigationButton(step:-1)
                ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing:8) {
                        ForEach(store.visibleBatches) { batch in
                            batchButton(batch,compact:true)
                                .padding(.horizontal,9).frame(minWidth:151, minHeight:70,alignment:.leading)
                                .background(store.selectedBatch == batch.id ? Color.primary.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:8))
                                .overlay(alignment:.bottom) {
                                    if store.selectedBatch == batch.id { RoundedRectangle(cornerRadius:1).fill(Color.teal).frame(height:3) }
                                }.id(batch.id)
                        }
                    }.padding(.horizontal,2)
                }.scrollIndicators(.hidden).frame(height:74).accessibilityIdentifier("batchStrip")
                    .onAppear { if let id=store.selectedBatch { proxy.scrollTo(id,anchor:.center) } }
                    .onChange(of:store.selectedBatch) { _,id in
                        if let id { withAnimation(.easeOut(duration:0.2)) { proxy.scrollTo(id,anchor:.center) } }
                    }
                }
                BatchNavigationButton(step:1)
            }
            }
        }.padding(.top,6).padding(.bottom,8)
            .background(Color(uiColor:.secondarySystemGroupedBackground))
            .overlay(alignment:.top) { Rectangle().fill(Color.primary.opacity(0.15)).frame(height:1) }
    }
    private func batchButton(_ batch: BirdBatch,compact:Bool=false) -> some View {
        let title = batch.displayTitle(qualities: titleQualities)
        return Button { store.select(batch) } label: {
            HStack(spacing:8) {
                if let photo = batch.representative {
                    Thumbnail(url: store.folder.appendingPathComponent(photo.localFile), box: batch.preferredBird(for:photo)?.box)
                        .frame(width:compact ? 50 : 64,height:compact ? 50 : 64).clipShape(RoundedRectangle(cornerRadius:7))
                        .overlay(alignment:.bottomTrailing) {
                            Text("\(batch.photos.count)").font(.system(size:10,weight:.semibold)).monospacedDigit()
                                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                                .padding(.horizontal,4).padding(.vertical,2)
                                .background(Color.black.opacity(0.65),in:RoundedRectangle(cornerRadius:4))
                                .padding(2).accessibilityLabel("\(batch.photos.count) 张照片")
                        }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.subheadline.weight(.semibold))
                        .lineLimit(compact ? 1 : nil).fixedSize(horizontal: compact, vertical: true)
                        .frame(minWidth: 75, alignment: .leading)
                    Text(captureClock(batch.representative)).font(compact ? .caption.monospacedDigit() : .subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 2).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .contextMenu { Button("删除批次",role:.destructive) { deleting=batch } }
            .accessibilityIdentifier("batch-" + (batch.representative?.filename ?? batch.id.uuidString))
            .accessibilityValue(store.selectedBatch == batch.id ? "已选中" : "未选中")
    }
}
private func captureClock(_ photo: BirdPhoto?) -> String {
    // Keep the camera's wall-clock time; never substitute transfer time or the device's timezone.
    guard let capture = photo?.result?.capturedAt ?? photo?.captureMetadata?.capturedAt, let clock = capture.split(separator: "T").last, capture.contains("T") else { return "时间待读取" }
    return String(clock.prefix(8))
}
struct BatchReviewPane: View {
    @EnvironmentObject var store: BirdStore
    let batch: BirdBatch
    let photo: BirdPhoto
    let vertical: Bool
    @Binding var merging: Bool
    @Binding var editor: BirdNameTarget?
    let showBird: (URL, BirdBox?) -> Void
    @State private var details=false
    var bird: RecognizedBird? { store.currentBird }
    var candidates: [Candidate] { batch.displayCandidates(for:photo,birdID:bird?.id) }
    var selected: Candidate? { batch.selectedCandidate(for:photo,birdID:bird?.id) }
    var photoConfirmed: Bool { batch.confirmedPhotoID==photo.id }
    var body: some View {
        GeometryReader { geometry in
            let compact=geometry.size.height < 560
            let narrow=geometry.size.width < 430
            VStack(spacing:compact ? 6 : 10) {
                nameStrip
                let ordered = batch.ordered
                BirdImageView(url: store.folder.appendingPathComponent(photo.localFile), filename: photo.filename,
                              birds: photo.result?.detectedBirds ?? [], selectedBirdID: bird?.id, vertical: vertical,
                              selectBird: store.selectBird, showBird: showBird,
                              photoIndex: (ordered.firstIndex(where: { $0.id == photo.id }) ?? 0) + 1, photoCount: ordered.count,
                              previousEnabled: ordered.first?.id != photo.id, nextEnabled: ordered.last?.id != photo.id,
                              previous: { store.movePhoto(-1) }, next: { store.movePhoto(1) },
                              representative: photoConfirmed, confirmRepresentative: store.confirmPhoto)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color.black.opacity(0.93)).clipShape(RoundedRectangle(cornerRadius:16))
                if !vertical { HStack(spacing: 4) {
                    photoArrow(-1, disabled: batch.ordered.first?.id == photo.id)
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 7) {
                                ForEach(batch.ordered) { item in
                                    Button { store.selectedPhoto = item.id; store.selectedBirdID = nil } label: {
                                        Thumbnail(url: store.folder.appendingPathComponent(item.localFile))
                                            .frame(width: compact ? 56 : 68, height: compact ? 40 : 48)
                                            .clipShape(RoundedRectangle(cornerRadius: 7)).padding(3)
                                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(item.id == photo.id ? Color.teal : .clear, lineWidth: 2))
                                    }.buttonStyle(.plain).accessibilityLabel("选择照片 " + item.filename).id(item.id)
                                }
                            }.padding(2)
                        }.scrollIndicators(.hidden).accessibilityIdentifier("photoStrip")
                            .onAppear { proxy.scrollTo(photo.id, anchor: .center) }
                            .onChange(of: photo.id) { _, id in
                                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                            }
                    }
                    photoArrow(1, disabled: batch.ordered.last?.id == photo.id)
                }.frame(height: compact ? 54 : 64) }
            }.padding(.horizontal,narrow ? 10 : 16).padding(.top,6).padding(.bottom,6)
        }
        .popover(isPresented:$details) {
            VStack(alignment:.leading,spacing:14) {
                Text("照片详情").font(.headline)
                Text(photo.filename)
                Text("拍摄："+(photo.result?.capturedAt ?? "未记录"))
                if let bird { Text("当前鸟框："+bird.id) }
                if let lat=photo.result?.latitude,let lon=photo.result?.longitude { Text(String(format:"地点：%.5f, %.5f",lat,lon)) } else { Text("地点：未记录") }
                Text("分数是模型相对分数。鸟名与代表照片分别选择，互不改变。")
                if let error=photo.error { Text("识别失败："+error).foregroundStyle(.orange) }
                Button("完成") { details=false }
            }.font(.subheadline).padding(24).frame(idealWidth:340)
        }
    }
    private var nameStrip: some View {
        HStack(spacing: 0) {
            Button {
                editor = BirdNameTarget(batchID: batch.id, photoID: photo.id, bird: bird, current: selected)
            } label: {
                Image(systemName: "pencil.circle").font(.title3).frame(width: 44, height: 48).contentShape(Rectangle())
            }.accessibilityLabel("手动输入鸟名").accessibilityIdentifier("editBirdName")
            if candidates.isEmpty {
                VStack {
                    Text(bird != nil ? "鸟框太小，可手动命名" : batch.displayTitle)
                        .font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    if let error = photo.error { Text(error).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }.frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                                CandidateCard(candidate: candidate,
                                              currentScore: bird?.candidates.first(where: { $0.id == candidate.id })?.score,
                                              selected: selected?.id == candidate.id, index: index, count: candidates.count) {
                                    store.confirmSpecies(candidate)
                                }.containerRelativeFrame(.horizontal).id(candidate.id)
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden).scrollTargetBehavior(.paging)
                    .accessibilityIdentifier("candidateStrip")
                    .task(id: batch.id.uuidString + photo.id.uuidString + (bird?.id ?? "") + (selected?.id ?? "")) {
                        await Task.yield()
                        if !Task.isCancelled, let id = selected?.id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
            batchActions
        }.frame(height: 56)
    }
    private var batchActions:some View {
        Menu {
            Button("照片详情") { details=true }
            Divider()
            Button("确认这一批的分组") { store.confirmGrouping() }
            Button("从当前照片开始拆成新批") { store.splitBeforeCurrent() }
            Button("与上一批合并") { merging=true }.disabled(store.visibleBatches.first?.id == batch.id)
            Button(batch.additionalSpecies == nil ? "恢复自动鸟名" : "恢复本批全部自动鸟名") { store.resetSpecies() }
            Button("恢复自动代表照片") { store.resetPhoto() }
        } label: {
            Image(systemName:"ellipsis.circle").frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel("调整本批")
    }
    private func photoArrow(_ step: Int, disabled: Bool) -> some View {
        Button { store.movePhoto(step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled)
            .accessibilityLabel(step < 0 ? "上一张" : "下一张")
    }

}
struct CandidateCard: View {
    let candidate: Candidate
    let currentScore: Double?
    let selected: Bool
    let index: Int
    let count: Int
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 2) {
                ZStack {
                    Text(candidate.chineseName)
                        .font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 54).frame(maxWidth: .infinity)
                    HStack {
                        if count > 1 {
                            Text("\(index + 1)/\(count)").foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let score = currentScore {
                            Text(score < 0.001 ? "<0.1%" : String(format: "%.1f%%", score * 100))
                        } else {
                            Text("已确认").foregroundStyle(.teal)
                        }
                    }.font(.caption.monospacedDigit())
                }
                if !candidate.scientificName.isEmpty {
                    Text([candidate.englishName, candidate.scientificName].joined(separator: " · "))
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.secondary)
                }
                Capsule().fill(selected ? Color.teal : .clear).frame(width: 34, height: 3)
            }.frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("candidate-" + candidate.id)
            .accessibilityValue(selected ? "已选中" : "未选中")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: BirdStore
    @EnvironmentObject var modelSetup: ModelSetupController
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("本地识别") {
                    Text(store.localModelStatus)
                    Text("模型安装后，找鸟框、裁剪与鸟种分类都在本机完成，无需 Mac 或互联网。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !store.localModelsReady {
                        Button("下载与安装模型") { dismiss();Task { try? await Task.sleep(for:.milliseconds(350));modelSetup.showSetup=true } }
                    }
                    Button("重试待识别照片") { Task { await store.prepareLocalModels() } }
                    Text("无操作 10 秒后，新批次会自动显示；操作过程中保持当前批次。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("相机 FTP 接收") {
                    LabeledContent("服务器",value:store.ftpAddressText)
                    LabeledContent("端口",value:"2121")
                    LabeledContent("用户名",value:"1")
                    TextField("FTP 密码",text:$store.ftpPassword).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(store.receiving)
                    Text("相机与本机可连接同一 Wi-Fi，或连接 iPhone 个人热点。本机开热点时，让相机先连上热点，再使用这里显示的地址。相机设置：FTP、被动模式、目标目录 /；RAW＋JPEG 时仅传 JPEG。首次允许本地网络访问。接收时保持 App 在前台。").font(.caption)
                    Button(store.receiving ? "停止接收" : "开始接收") { if store.receiving { store.stopFTP() } else { store.startFTP() } }
                    Text(store.ftpStatus).font(.caption)
                    Text("最近活动："+store.ftpLastEvent).font(.caption).textSelection(.enabled)
                }
                Section("识别状态") { Text(store.message).font(.caption) }
                Section("本版边界") {
                    Text("连拍分批使用照片中的索尼序号与文件编号，已验证 α7 V 原始 JPEG 的连拍序号。缺少元数据时每张暂列一批，可手动合并。")
                    Text("地点暂只读取照片 GPS；iPhone 轨迹共享尚未接入。CSV / JSON 导出不包含照片，不直接提交 eBird，也不把批次数当鸟数。")
                }.font(.footnote)
            }.navigationTitle("连接与设置").toolbar { Button("完成") { dismiss() } }
        }
    }
}
struct ShareItems: Identifiable { let id=UUID(); let urls:[URL] }
struct ShareView: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context:Context) -> UIActivityViewController { UIActivityViewController(activityItems:items,applicationActivities:nil) }
    func updateUIViewController(_ uiViewController:UIActivityViewController,context:Context) {}
}

struct FTPControl:View {
    @EnvironmentObject var store:BirdStore
    let compact:Bool
    @State private var showingEndpoint=false
    @State private var endpointPresentation=UUID()
    private var active:Bool { store.receiving || store.ftpStarting }
    private var status:String { store.ftpStarting ? "启动中" : (store.receiving ? "运行" : "停止") }
    var body:some View {
        HStack(spacing:compact ? 5 : 10) {
            Button {
                endpointPresentation=UUID();showingEndpoint=true
            } label: {
                HStack(spacing:compact ? 5 : 10) {
                    Circle().fill(store.receiving ? Color.green : (store.ftpStarting ? .orange : .secondary)).frame(width:6,height:6)
                    Text(compact ? "FTP" : "FTP · "+status).font(.caption.weight(.medium)).fixedSize()
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("FTP · "+status).accessibilityHint("显示地址与端口")
                .accessibilityIdentifier("ftpRunState")
                .popover(isPresented:$showingEndpoint) {
                    VStack(alignment:.leading,spacing:10) {
                        Text("FTP · "+status).font(.headline)
                        LabeledContent("地址") { Text(store.ftpAddressText).monospacedDigit().accessibilityIdentifier("ftpEndpointAddress") }
                        LabeledContent("端口") { Text("2121").monospacedDigit().accessibilityIdentifier("ftpEndpointPort") }
                    }.font(.subheadline).padding(18).frame(width:260)
                        .presentationCompactAdaptation(.popover)
                        .task(id:endpointPresentation) {
                            do { try await Task.sleep(for:.seconds(4));showingEndpoint=false } catch { }
                        }
                }
            if !compact { Spacer() }
            Button { if active { store.stopFTP() } else { store.startFTP() } } label: {
                Image(systemName:active ? "stop.fill" : "play.fill").font(.caption.weight(.semibold))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(active ? "停止 FTP" : "启动 FTP").accessibilityIdentifier("toggleFTP")
        }.accessibilityElement(children:.contain)
    }
}

struct BatchDateMenu:View {
    @EnvironmentObject var store:BirdStore
    private var compactTitle:String {
        guard !store.dateOptions.isEmpty else { return "日期" }
        guard let key=store.selectedDateKey else { return "未知日期" }
        let parts=key.split(separator:"-")
        return parts.count == 3 ? parts.dropFirst().joined(separator:"/") : key
    }
    var body:some View {
        Menu {
            ForEach(store.dateOptions) { option in
                Button {
                    store.selectDate(option.key)
                } label: {
                    if option.key == store.selectedDateKey { Label("\(option.title) · \(option.batchCount) 批",systemImage:"checkmark") }
                    else { Text("\(option.title) · \(option.batchCount) 批") }
                }.accessibilityIdentifier("date-option-"+option.id)
            }
        } label: {
            HStack(spacing:4) {
                Text(compactTitle).monospacedDigit()
                Image(systemName:"chevron.down").font(.caption2.weight(.semibold))
            }.font(.subheadline.weight(.medium)).fixedSize().frame(minHeight:44)
        }.disabled(store.dateOptions.isEmpty)
            .accessibilityLabel("选择拍摄日期").accessibilityValue(store.dateOptions.isEmpty ? "暂无照片" : (store.selectedDateKey ?? "未记录日期"))
            .accessibilityIdentifier("batchDateMenu")
    }
}

struct BatchNavigationButton:View {
    @EnvironmentObject var store:BirdStore
    let step:Int
    private var enabled:Bool {
        guard let index=store.visibleBatches.firstIndex(where:{$0.id==store.selectedBatch}) else { return false }
        return store.visibleBatches.indices.contains(index+step)
    }
    var body:some View {
        Button { store.moveBatch(step) } label: {
            Image(systemName:step<0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold)).frame(width:44,height:52).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(step<0 ? "上一批" : "下一批")
    }
}
