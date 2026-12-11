import SwiftUI
import InsBirdingCore

@MainActor final class ModelSetupController: ObservableObject {
    enum Phase: Equatable { case checking, needed, downloading, verifying, installing, paused, ready, failed }
    @Published var showSetup = false
    @Published private(set) var phase: Phase = .checking
    @Published private(set) var detail = "正在检查本地模型"
    @Published private(set) var completed: Int64 = 0
    @Published private(set) var cancellationRequested = false
    let manifest: ModelAssetManifest?
    private let installer = ModelInstaller()
    private var work: Task<Void, Never>?
    private var generation = UUID()
    var busy: Bool { [.downloading, .verifying, .installing].contains(phase) }
    var total: Int64 { manifest?.totalBytes ?? 0 }
    var bundled: Bool { manifest.flatMap(ModelLocations.bundledSources) != nil }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: total, countStyle: .file) }
    var progressText: String { ByteCountFormatter.string(fromByteCount: completed, countStyle: .file) + " / " + sizeText }
    init() { manifest = try? ModelLocations.manifest() }
    func prepare(store: BirdStore) async {
        guard !busy else { return }
        if await store.prepareLocalModels() { phase = .ready; detail = "本地模型已就绪" }
        else {
            phase = .needed; detail = "下载一次，即可离线识鸟。"
            if manifest == nil { phase = .failed; detail = "下载清单缺失，请更新 App。" }
            showSetup = true
        }
    }
    func start(store: BirdStore) {
        guard work == nil, let manifest else { return }
        cancellationRequested = false; phase = .downloading; detail = bundled ? "正在准备本地模型" : "正在连接 GitHub"
        let id = UUID(); generation = id
        let source = ModelLocations.bundledSources(manifest)
        work = Task {
            defer { work = nil }
            do {
                try await installer.install(manifest: manifest, bundledSources: source) { update in
                    Task { @MainActor in
                        guard self.generation == id, self.work != nil, !self.cancellationRequested else { return }
                        self.completed = update.completed; self.detail = update.detail
                        switch update.phase {
                        case .downloading: self.phase = .downloading
                        case .verifying: self.phase = .verifying
                        case .compiling: self.phase = .installing
                        }
                    }
                }
                generation = UUID() // Ignore callbacks queued before activation.
                phase = .installing; detail = "正在加载本地识别"
                await OnDeviceBioCLIP.shared.reset()
                if await store.prepareLocalModels() { phase = .ready; detail = "模型已安装，可以开始观鸟。" }
                else { phase = .failed; detail = store.localModelStatus }
            } catch is CancellationError {
                phase = .paused; detail = "已暂停，已完成的下载会保留。"
            } catch {
                phase = .failed; detail = error.localizedDescription
            }
            generation = UUID(); cancellationRequested = false
        }
    }
    func pause() {
        guard busy, !cancellationRequested else { return }
        cancellationRequested = true; detail = "正在暂停，请稍候…"; work?.cancel()
    }
}

struct ModelSetupView: View {
    @EnvironmentObject var setup: ModelSetupController
    @EnvironmentObject var store: BirdStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "bird.fill").font(.system(size: 48)).foregroundStyle(.teal)
                        .frame(maxWidth: .infinity).padding(.top, 20)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(setup.phase == .ready ? "准备好了" : "让识鸟留在你的设备上")
                            .font(.title2.bold()).accessibilityIdentifier("modelSetupTitle")
                        Text("首次使用需要安装识别模型。安装后，找鸟、裁剪与识别都在本机完成，照片不会上传。")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Label(setup.bundled ? "已随 App 提供模型文件" : "从 GitHub Releases 下载", systemImage: setup.bundled ? "shippingbox" : "arrow.down.circle")
                        Label("模型约 \(setup.sizeText) · 安装需约 4.5 GB 空间", systemImage: "internaldrive")
                        Label("自动校验文件并完成安装", systemImage: "checkmark.shield")
                    }.font(.subheadline)
                    VStack(alignment: .leading, spacing: 10) {
                        if setup.phase == .downloading || setup.phase == .verifying {
                            ProgressView(value: Double(setup.completed), total: Double(max(1, setup.total)))
                            Text(setup.progressText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else if setup.phase == .installing || setup.phase == .checking { ProgressView() }
                        Text(setup.detail).font(.subheadline)
                            .foregroundStyle(setup.phase == .failed ? Color.orange : Color.secondary)
                            .accessibilityIdentifier("modelSetupStatus")
                        if setup.busy { Text("请保持 App 在前台；模型准备可能需要一点时间。").font(.caption).foregroundStyle(.secondary) }
                    }
                    if setup.phase == .ready {
                        Button("开始观鸟") { setup.showSetup = false }.buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("finishModelSetup")
                    } else if setup.busy {
                        Button(setup.cancellationRequested ? "正在暂停" : "暂停") { setup.pause() }
                            .buttonStyle(.bordered).disabled(setup.cancellationRequested).accessibilityIdentifier("pauseModelDownload")
                    } else {
                        Button(setup.phase == .paused ? "继续安装" : (setup.phase == .failed ? "重试安装" : (setup.bundled ? "安装本地模型" : "下载并安装模型"))) { setup.start(store: store) }
                            .buttonStyle(.borderedProminent).disabled(setup.manifest == nil).accessibilityIdentifier("startModelDownload")
                    }
                    if !setup.bundled { Text("建议连接 Wi-Fi 下载。下载来源：github.com/billtt/insbirding。中断后可重试，已校验的文件会复用。").font(.footnote).foregroundStyle(.secondary) }
                }.frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity).padding(24)
            }
            .navigationTitle("离线识别模型").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { setup.showSetup = false } } }
        }
    }
}
