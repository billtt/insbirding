import SwiftUI
import CryptoKit
import InsBirdingCore

@MainActor final class BirdStore: ObservableObject {
    @Published var batches: [BirdBatch] = []
    @Published var selectedBatch: UUID?
    @Published var selectedDateKey:String?
    @Published var selectedPhoto: UUID?
    @Published var selectedBirdID: String?
    @Published var message = "正在准备本地识别。"
    @Published var ftpStatus = "接收已停止"
    @Published private(set) var ftpAddresses=FTPReceiver.localAddresses()
    var ftpAddressText:String { ftpAddresses.isEmpty ? "暂无局域网地址" : ftpAddresses.joined(separator:"\n") }
    @Published var ftpLastEvent = "尚未收到设备连接"
    @Published var receiving = false
    @Published var ftpStarting = false
    private var ftpGeneration=UUID()
    @Published var processing = false
    @Published var localBenchmarkRunning = false
    @Published private(set) var localModelsReady=false
    @Published var localModelStatus = "正在准备本地模型。"
    @Published var localCompute = "all"
    @Published var ftpPassword: String { didSet { UserDefaults.standard.set(ftpPassword,forKey:"ftpPassword") } }
    let folder: URL
    private let index: URL
    private let ftp = FTPReceiver()
    private var knownHashes: Set<String> = []
    private var pending: [UUID] = []
    private var storageHealthy = true
    private var idleFollowing=IdleBatchFollowing(now:ProcessInfo.processInfo.systemUptime)
    func userInteraction(touching:Bool) { idleFollowing.interaction(now:ProcessInfo.processInfo.systemUptime,touching:touching) }
    init(rootURL:URL?=nil) {
        var root=rootURL ?? FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--isolated-receiver-test") { root=root.appendingPathComponent("LocalReceiverTest",isDirectory:true) }
        if ProcessInfo.processInfo.arguments.contains("--test-idle-follow") { root=root.appendingPathComponent("IdleFollowTests/"+UUID().uuidString,isDirectory:true) }
        #endif
        folder=root.appendingPathComponent("Photos",isDirectory:true)
        index=root.appendingPathComponent("records.json")
        // Apply the initial development credentials once, including existing installs.
        if !UserDefaults.standard.bool(forKey:"ftpSimpleCredentialsApplied") {
            UserDefaults.standard.set("1",forKey:"ftpPassword")
            UserDefaults.standard.set(true,forKey:"ftpSimpleCredentialsApplied")
        }
        ftpPassword=UserDefaults.standard.string(forKey:"ftpPassword") ?? "1"
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:index.path) {
                batches=try JSONDecoder().decode([BirdBatch].self,from:Data(contentsOf:index))
            }
        } catch { storageHealthy=false; message="记录加载失败，未覆盖原文件：\(error.localizedDescription)" }
        for b in batches { for p in b.photos { if let hash=p.contentHash ?? p.result?.sha256 { knownHashes.insert(hash) } } }
        let last=batches.last { !$0.photos.isEmpty }
        selectedBatch=last?.id
        selectedDateKey=last?.dateKey
    }
    var visibleBatches:[BirdBatch] { batches.filter { !$0.photos.isEmpty && $0.dateKey == selectedDateKey } }
    var dateOptions:[PhotoDayOption] {
        let groups=Dictionary(grouping:batches.filter { !$0.photos.isEmpty },by:{ $0.dateKey })
        let known=groups.keys.compactMap { $0 }.sorted(by:>)
        var options=known.map { PhotoDayOption(key:$0,batchCount:groups[$0]?.count ?? 0) }
        if let undated=groups[nil] { options.append(PhotoDayOption(key:nil,batchCount:undated.count)) }
        return options
    }
    private func reconcileSelectedDate() {
        guard !dateOptions.contains(where:{$0.key == selectedDateKey}) else { return }
        if let batch=batches.first(where:{$0.id==selectedBatch}),!batch.photos.isEmpty { selectedDateKey=batch.dateKey }
        else { selectedDateKey=dateOptions.first?.key }
        selectedBatch=visibleBatches.last?.id;selectedPhoto=nil;selectedBirdID=nil
    }
    func selectDate(_ key:String?) {
        selectedDateKey=key;selectedBatch=visibleBatches.last?.id;selectedPhoto=nil;selectedBirdID=nil
    }
    var currentBatch: BirdBatch? { visibleBatches.first { $0.id == selectedBatch } }
    var currentPhoto: BirdPhoto? {
        guard let b=currentBatch else { return nil }
        return b.photos.first { $0.id == selectedPhoto } ?? b.representative
    }
    var currentBird: RecognizedBird? {
        guard let photo=currentPhoto,let batch=currentBatch else { return nil }
        return photo.result?.detectedBirds.first { $0.id == selectedBirdID } ?? batch.preferredBird(for:photo)
    }
    func selectBird(_ id: String) {
        guard currentPhoto?.result?.detectedBirds.contains(where:{$0.id==id}) == true else { return }
        selectedBirdID=id
    }
    #if DEBUG
    func scheduleIdleFollowTest() async {
        do {
            let documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            let source=try JSONDecoder().decode([BirdBatch].self,from:Data(contentsOf:documents.appendingPathComponent("records.json")))
            for (i,name) in ["DSC03118.JPG","DSC03131.JPG","DSC03141.JPG"].enumerated() {
                if i>0 { try await Task.sleep(for:.seconds(i == 1 ? 4 : 12)) }
                guard let photo=source.flatMap(\.photos).first(where:{$0.filename == name}) else { continue }
                let dest=folder.appendingPathComponent(UUID().uuidString+".JPG")
                try FileManager.default.copyItem(at:documents.appendingPathComponent("Photos/"+photo.localFile),to:dest)
                accept(dest,name:name)
            }
        } catch { message=error.localizedDescription }
    }
    #endif
    func persist() {
        guard storageHealthy else { return }
        do {
            try JSONEncoder().encode(batches).write(to:index,options:.atomic)
            #if DEBUG
            if let selectedBatch { try JSONEncoder().encode(["selectedBatch":selectedBatch.uuidString]).write(to:folder.deletingLastPathComponent().appendingPathComponent("review-state.json"),options:.atomic) }
            #endif
        }
        catch { message="保存失败：\(error.localizedDescription)" }
    }
    func select(_ b: BirdBatch) { selectedDateKey=b.dateKey;selectedBatch=b.id; selectedPhoto=b.representative?.id; selectedBirdID=nil }
    func review(_ target: BirdTarget) -> Bool {
        guard let batch = batches.first(where: { $0.photos.contains(where: { $0.id == target.photoID }) }),
              let photo = batch.photos.first(where: { $0.id == target.photoID }),
              let bird = photo.result?.detectedBirds.first(where: { $0.box == target.box }) else { return false }
        select(batch)
        selectedPhoto = photo.id
        selectedBirdID = bird.id
        return true
    }
    func moveBatch(_ step: Int) {
        let visible=visibleBatches
        guard let i=visible.firstIndex(where:{$0.id==selectedBatch}),visible.indices.contains(i+step) else { return }
        select(visible[i+step])
    }
    func movePhoto(_ step: Int) {
        guard let b=currentBatch,let p=currentPhoto,let i=b.ordered.firstIndex(where:{$0.id==p.id}),b.ordered.indices.contains(i+step) else { return }
        selectedPhoto=b.ordered[i+step].id; selectedBirdID=nil
    }
    func confirmSpecies(_ candidate: Candidate) {
        guard let batchID = selectedBatch, let photo = currentPhoto, let bird = currentBird,
              let actual = bird.candidates.first(where: { $0.id == candidate.id }) else { return }
        setSpecies(actual, batchID: batchID, photoID: photo.id, bird: bird)
    }
    func setSpecies(_ candidate: Candidate, batchID: UUID, photoID: UUID, bird: RecognizedBird?) {
        guard let i = batches.firstIndex(where: { $0.id == batchID }),
              let photo = batches[i].photos.first(where: { $0.id == photoID }),
              !candidate.chineseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let bird, photo.result?.detectedBirds.contains(where: { $0.id == bird.id && $0.box == bird.box }) != true {
            message = "鸟框已更新，请重新选择目标。"
            return
        }
        batches[i].confirmName(candidate, photo: photo, bird: bird)
        persist()
    }
    func renameSummaryGroup(_ group: SpeciesSummary, to name: Candidate, session: BirdShareSession,
                            summary: DaySummary, selections: DailySelections) throws
        -> (session: BirdShareSession, selections: DailySelections) {
        guard storageHealthy, session.folder == folder,
              !name.chineseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PhotoLibraryAccess.failure("记录不可用或鸟名为空，未修改。")
        }
        // Update the frozen gallery and the live records separately. New arrivals
        // belong in the saved records, but not in this edit or its export.
        guard let snapshot = group.correcting(to: name, on: session.date, in: session.batches),
              let live = group.correcting(to: name, on: session.date, in: batches) else {
            throw PhotoLibraryAccess.failure("照片、鸟框或鸟名已有变化，请重新打开当日汇总。")
        }
        let updatedSelections = selections.renaming(group, to: name, in: summary)
        let data = try JSONEncoder().encode(live)
        if updatedSelections != selections { try session.saveSelections(updatedSelections) }
        do {
            try data.write(to: index, options: .atomic)
        } catch {
            if updatedSelections != selections { try session.saveSelections(selections) }
            throw error
        }
        batches = live
        var updated = session
        updated.batches = snapshot
        return (updated, updatedSelections)
    }
    func confirmPhoto() {
        guard let i=batches.firstIndex(where:{$0.id==selectedBatch}),let photo=currentPhoto else { return }
        let birdID=currentBird?.id
        batches[i].confirmedPhotoID=photo.id; batches[i].confirmedPhotoBirdID=birdID; persist()
    }
    func resetSpecies() {
        guard let i = batches.firstIndex(where: { $0.id == selectedBatch }) else { return }
        batches[i].confirmedSpecies = nil
        batches[i].confirmedSpeciesPhotoID = nil
        batches[i].confirmedSpeciesBirdID = nil
        batches[i].additionalSpecies = nil
        persist()
    }
    func resetPhoto() { if let i=batches.firstIndex(where:{$0.id==selectedBatch}) { batches[i].confirmedPhotoID=nil; batches[i].confirmedPhotoBirdID=nil; persist() } }
    func confirmGrouping() { if let i=batches.firstIndex(where:{$0.id==selectedBatch}) { batches[i].groupingConfirmed=true; persist() } }
    func splitBeforeCurrent() {
        guard let i=batches.firstIndex(where:{$0.id==selectedBatch}),let p=currentPhoto,let cut=batches[i].ordered.firstIndex(where:{$0.id==p.id}),cut>0 else { return }
        let ordered=batches[i].ordered
        var next=BirdBatch(photos:Array(ordered[cut...])); next.groupingConfirmed=true
        batches[i].photos=Array(ordered[..<cut]); batches[i].groupingConfirmed=true; batches[i].burstKey=nil
        if let selected=batches[i].confirmedPhotoID,!batches[i].photos.contains(where:{$0.id==selected}) {
            next.confirmedPhotoID=selected; next.confirmedPhotoBirdID=batches[i].confirmedPhotoBirdID
            batches[i].confirmedPhotoID=nil; batches[i].confirmedPhotoBirdID=nil
        }
        // A species decision belongs to the original batch. The new batch must be confirmed separately.
        batches.insert(next,at:i+1); select(next); persist()
    }
    func mergePrevious() {
        guard let i=batches.firstIndex(where:{$0.id==selectedBatch}),i>0,batches[i-1].dateKey == batches[i].dateKey else { return }
        // Preserve the previous batch's decisions. The UI asks before discarding this batch's decisions.
        batches[i-1].photos += batches[i].photos; batches[i-1].burstKey=nil; batches[i-1].groupingConfirmed=true
        batches.remove(at:i); select(batches[i-1]); persist()
    }
    func refreshFTPAddresses() {
        let addresses=FTPReceiver.localAddresses()
        guard addresses != ftpAddresses else { return }
        ftpAddresses=addresses
        if receiving { ftpStatus=FTPReceiver.listeningStatus() }
        writeConnectionDiagnostic()
    }
    func startFTP() {
        refreshFTPAddresses()
        guard !receiving,!ftpStarting else { return }
        let generation=UUID();ftpGeneration=generation;ftpStarting=true;ftpStatus="正在启动 FTP"
        do {
            try ftp.start(password:ftpPassword,folder:folder,onStatus:{ [weak self] status in
                Task { @MainActor in guard let self,self.ftpGeneration==generation else { return };self.ftpStatus=status;self.writeConnectionDiagnostic() }
            },onFile:{ [weak self] url,name in Task { @MainActor in self?.accept(url,name:name) } },onEvent:{ [weak self] event in
                Task { @MainActor in self?.recordFTPEvent(event) }
            },onRunning:{ [weak self] running in
                Task { @MainActor in
                    guard let self,self.ftpGeneration==generation else { return }
                    self.receiving=running;self.ftpStarting=false
                    UIApplication.shared.isIdleTimerDisabled=running || self.localBenchmarkRunning
                    self.writeConnectionDiagnostic()
                }
            })
            UIApplication.shared.isIdleTimerDisabled=true
        } catch { ftpStarting=false;receiving=false;ftpStatus="FTP 启动失败";message="FTP 启动失败：\(error.localizedDescription)" }

    }
    private func recordFTPEvent(_ event: String) {
        ftpLastEvent=event
        let url=folder.deletingLastPathComponent().appendingPathComponent("ftp-events.log")
        let line=ISO8601DateFormatter().string(from:Date())+" "+event+"\n"
        do {
            let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            if !FileManager.default.fileExists(atPath:url.path) || size>128*1024 { try Data().write(to:url) }
            let f=try FileHandle(forWritingTo:url); defer { try? f.close() }
            try f.seekToEnd(); try f.write(contentsOf:Data(line.utf8))
        } catch { message="接收日志写入失败：\(error.localizedDescription)" }
    }
    private func writeConnectionDiagnostic() {
        #if DEBUG
        let interfaces=FTPReceiver.localInterfaces()
        let info:[String:Any]=["address":interfaces.first?.address ?? "","addresses":interfaces.map(\.address),
            "interfaces":interfaces.map { ["interface":$0.interface,"address":$0.address] },
            "port":"2121","user":"1","password":ftpPassword,"status":ftpStatus]
        if let data=try? JSONSerialization.data(withJSONObject:info) { try? data.write(to:folder.deletingLastPathComponent().appendingPathComponent("connection.json"),options:.atomic) }
        #endif
    }
    func stopFTP() { ftpGeneration=UUID();ftp.stop();receiving=false;ftpStarting=false;ftpStatus="接收已停止";UIApplication.shared.isIdleTimerDisabled=localBenchmarkRunning;writeConnectionDiagnostic() }
    func importPhoto(_ item:ImportedPhoto) async throws {
        defer { try? FileManager.default.removeItem(at:item.url) }
        let normalized=try await PhotoImportPreparation.shared.normalize(item)
        defer {
            if normalized.url != item.url { try? FileManager.default.removeItem(at:normalized.url) }
        }
        let destination=folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(normalized.url.pathExtension)
        try FileManager.default.copyItem(at:normalized.url,to:destination)
        accept(destination,name:normalized.filename)
        if let batch=batches.first(where:{$0.photos.contains(where:{$0.localFile==destination.lastPathComponent})}) { select(batch) }
    }
    func importFiles(_ urls: [URL]) {
        for url in urls {
            let access=url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let dest=folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                try FileManager.default.copyItem(at:url,to:dest); accept(dest,name:url.lastPathComponent)
            } catch { message="导入失败：\(error.localizedDescription)" }
        }
    }
    func accept(_ url: URL,name: String) {
        guard storageHealthy else { message="记录文件损坏，请先恢复 records.json；接收照片仍保留在 Photos 文件夹。"; return }
        do {
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count<=128*1024*1024,UIImage(data:data) != nil else { throw CocoaError(.fileReadCorruptFile) }
            let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
            guard !knownHashes.contains(hash) else { try? FileManager.default.removeItem(at:url); message="重复文件已跳过：\(name)"; return }
            knownHashes.insert(hash)
            let firstBatch=batches.isEmpty
            var p=BirdPhoto(filename:name,localFile:url.lastPathComponent)
            p.contentHash=hash;p.captureMetadata=PhotoMetadata.read(data,filename:name)
            if let key=p.captureMetadata?.burstKey,let i=batches.firstIndex(where:{$0.burstKey == key}) {
                batches[i].photos.append(p)
            } else {
                let b=BirdBatch(photos:[p],burstKey:p.captureMetadata?.burstKey);batches.append(b)
                if firstBatch { select(b);selectedPhoto=nil }
                else if b.dateKey == selectedDateKey && (selectedBatch == nil || idleFollowing.allowsNewBatch(at:ProcessInfo.processInfo.systemUptime)) {
                    if let newest=visibleBatches.max(by:{($0.ordered.first?.sortKey ?? "") < ($1.ordered.first?.sortKey ?? "")}) { select(newest);selectedPhoto=nil }
                }
            }
            batches.sort { ($0.ordered.first?.sortKey ?? "") < ($1.ordered.first?.sortKey ?? "") }
            persist(); pending.append(p.id); runQueue()
        } catch { message="不是有效的照片：\(name)"; try? FileManager.default.removeItem(at:url) }
    }
    func retryPending() {
        guard !processing else { return }
        let photos: [BirdPhoto] = batches.flatMap(\.photos)
        // Keep existing results and user confirmations; only unfinished/failed photos need work.
        let retryable = photos.filter { $0.result == nil || $0.error != nil }
        pending = retryable.map(\.id)
        runQueue()
    }
    @discardableResult func prepareLocalModels() async -> Bool {
        localModelsReady=false
        guard OnDeviceBioCLIP.pipelineAvailable else { localModelStatus="首次使用请下载识别模型。";message=localModelStatus;return false }
        let started=ProcessInfo.processInfo.systemUptime
        do {
            try await OnDeviceBioCLIP.shared.prepare()
            localModelsReady=true
            localModelStatus="本地模型已就绪 · BioCLIP 2.5"
            #if DEBUG
            let readiness:[String:Any]=["state":"ready","seconds":ProcessInfo.processInfo.systemUptime-started,"timestamp":ISO8601DateFormatter().string(from:Date()),"classification":"cpuAndNeuralEngine","detection":"all"]
            if let data=try? JSONSerialization.data(withJSONObject:readiness,options:.sortedKeys) { try? data.write(to:OnDeviceBioCLIP.assetFolder.appendingPathComponent("ready.json"),options:.atomic) }
            #endif
            message="照片在本机识别，无需 Mac 或互联网。";retryPending();return true
        } catch { localModelStatus="本地模型加载失败：\(error.localizedDescription)";message=localModelStatus;return false }
    }
    func runLocalBenchmark() async {
        guard !localBenchmarkRunning else { return }
        localBenchmarkRunning=true;UIApplication.shared.isIdleTimerDisabled=true
        defer { localBenchmarkRunning=false;UIApplication.shared.isIdleTimerDisabled=receiving }
        do {
            let report=try await OnDeviceBioCLIP.shared.benchmark(compute:localCompute) { [weak self] status in
                Task { @MainActor in self?.localModelStatus=status }
            }
            let top1=report.results.filter { $0.candidates.first?.scientificName == $0.expectedName }.count
            let top3=report.results.filter { item in item.candidates.prefix(3).contains { $0.scientificName == item.expectedName } }.count
            let timings=report.results.dropFirst().map(\.seconds).sorted()
            let median=timings.isEmpty ? 0 : timings[timings.count/2]
            localModelStatus="本机完成 \(report.results.count) 张：Top-1 \(top1)，Top-3 \(top3)；中位 \(String(format:"%.2f",median)) 秒；进程驻留峰值 \(String(format:"%.0f",report.peakResidentMemoryMB)) MB。"
        } catch { localModelStatus="本机测试失败："+error.localizedDescription }
    }
    private func runQueue() {
        guard localModelsReady,!processing,!localBenchmarkRunning,!pending.isEmpty else { return }
        processing=true
        Task {
            while localModelsReady,!pending.isEmpty {
                let id=pending.removeFirst()
                guard let photo=batches.flatMap(\.photos).first(where:{$0.id==id}) else { continue }
                message="正在识别 \(photo.filename) · 队列 \(pending.count)"
                do {
                    let result=try await OnDeviceBioCLIP.shared.recognize(url:folder.appendingPathComponent(photo.localFile),filename:photo.filename)
                    update(id,result:result,error:nil)
                } catch { update(id,result:photo.result,error:error.localizedDescription) }
            }
            processing=false; message="队列处理完成；失败的照片可在设置中重试。"
        }
    }
    private func update(_ id: UUID,result: Recognition?,error: String?) {
        guard let b=batches.firstIndex(where:{$0.photos.contains(where:{$0.id==id})}),let p=batches[b].photos.firstIndex(where:{$0.id==id}) else { return }
        batches[b].photos[p].result=result; batches[b].photos[p].error=error
        if error == nil,let aliases=result?.birdAliases,!aliases.isEmpty {
            for index in batches.indices { batches[index].remapBirdReferences(photoID:id,aliases:aliases) }
            if currentPhoto?.id == id,let selected=selectedBirdID,let replacement=aliases[selected] { selectedBirdID=replacement }
        }
        if let key=result?.burstKey,!batches[b].groupingConfirmed,batches[b].confirmedSpecies==nil,batches[b].additionalSpecies==nil,batches[b].confirmedPhotoID==nil {
            if let other=batches.firstIndex(where:{$0.id != batches[b].id && $0.burstKey==key}) {
                let moved=batches[b].photos.remove(at:p); batches[other].photos.append(moved)
                if batches[b].photos.isEmpty {
                    if selectedBatch==batches[b].id { selectedBatch=batches[other].id }
                    batches.remove(at:b)
                }
            } else { batches[b].burstKey=key }
        }
        batches.sort { ($0.ordered.first?.sortKey ?? "") < ($1.ordered.first?.sortKey ?? "") };reconcileSelectedDate();persist()
    }
    func deleteBatch(id:UUID,expectedPhotoIDs:Set<UUID>) throws {
        guard storageHealthy,let indexToDelete=batches.firstIndex(where:{$0.id==id}) else { throw PhotoLibraryAccess.failure("这批记录已不存在或无法保存。") }
        let target=batches[indexToDelete]
        guard Set(target.photos.map(\.id)) == expectedPhotoIDs else { throw PhotoLibraryAccess.failure("这一批有新照片到达，请重新确认删除。") }
        guard target.photos.allSatisfy({ !$0.localFile.isEmpty && $0.localFile == ($0.localFile as NSString).lastPathComponent && $0.localFile != "." && $0.localFile != ".." }) else { throw PhotoLibraryAccess.failure("照片路径无效，未删除任何内容。") }
        let remaining=batches.filter { $0.id != id }
        try JSONEncoder().encode(remaining).write(to:index,options:.atomic)
        batches=remaining;pending.removeAll { expectedPhotoIDs.contains($0) }
        knownHashes=Set(batches.flatMap(\.photos).compactMap { $0.contentHash ?? $0.result?.sha256 })
        if selectedBatch == id { selectedBatch=visibleBatches.last?.id;selectedPhoto=nil;selectedBirdID=nil }
        reconcileSelectedDate()
        let retained=Set(remaining.flatMap(\.photos).map(\.localFile))
        var failed=0
        for photo in target.photos where !retained.contains(photo.localFile) {
            let file=folder.appendingPathComponent(photo.localFile)
            if FileManager.default.fileExists(atPath:file.path) {
                do { try FileManager.default.removeItem(at:file) } catch { failed += 1 }
            }
        }
        message=failed == 0 ? "已删除这一批的 \(target.photos.count) 张照片。" : "记录已删除，但有 \(failed) 个本地照片文件清理失败。"
        if failed>0 { throw PhotoLibraryAccess.failure(message) }
    }

}

struct PhotoDayOption:Identifiable,Equatable {
    let key:String?
    let batchCount:Int
    var id:String { key ?? "undated" }
    var title:String { key ?? "未记录日期" }
}
