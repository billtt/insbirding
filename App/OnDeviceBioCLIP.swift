import Foundation
import CoreML
import ImageIO
import Darwin
import CryptoKit
import InsBirdingCore

private struct LocalBirdLabel: Codable {
    let scientificName: String
    let chineseName: String
    let englishName: String
    let ebirdCode: String?
}
private struct LocalBenchmarkSample: Decodable {
    let id: String
    let filename: String
    let tensorFile: String
    let expectedName: String
}
struct LocalBenchmarkResult: Codable {
    let id: String
    let filename: String
    let expectedName: String
    let seconds: Double
    let memoryMB: Double
    let residentMemoryMB: Double
    let candidates: [Candidate]
}
struct LocalBenchmarkReport: Codable {
    var state: String
    var error: String?
    let model: String
    let computeUnits: String
    let startedAt: String
    let physicalMemoryMB: Double
    let baselineMemoryMB: Double
    let baselineResidentMemoryMB: Double
    var peakMemoryMB: Double
    var peakResidentMemoryMB: Double
    var loadSeconds: Double
    var results: [LocalBenchmarkResult]
}

private struct AppMemoryUsage { let footprint: UInt64; let resident: UInt64; let peakResident: UInt64 }
private func appMemoryUsage() -> AppMemoryUsage {
    var info=task_vm_info_data_t()
    var count=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result=withUnsafeMutablePointer(to:&info) { pointer in
        pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
            task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
        }
    }
    guard result == KERN_SUCCESS else { return AppMemoryUsage(footprint:0,resident:0,peakResident:0) }
    return AppMemoryUsage(footprint:info.phys_footprint,resident:info.resident_size,peakResident:info.resident_size_peak)
}
private final class LocalMemoryProbe: @unchecked Sendable {
    private let lock=NSLock()
    private var maximum: UInt64=0
    private var maximumResident: UInt64=0
    private let timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"insbirding.memory"))
    init() {
        timer.schedule(deadline:.now(),repeating:.milliseconds(100))
        timer.setEventHandler { [weak self] in self?.sample() };timer.resume()
    }
    func sample() {
        let usage=appMemoryUsage();lock.lock()
        maximum=max(maximum,usage.footprint);maximumResident=max(maximumResident,max(usage.resident,usage.peakResident));lock.unlock()
    }
    var peak: Double { sample();lock.lock();defer { lock.unlock() };return Double(maximum)/1_000_000 }
    var peakResident: Double { sample();lock.lock();defer { lock.unlock() };return Double(maximumResident)/1_000_000 }
    func stop() { timer.cancel() }
}

actor OnDeviceBioCLIP {
    static let shared=OnDeviceBioCLIP()
    static var assetFolder: URL {
        FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("LocalBirding",isDirectory:true)
    }
    static var available: Bool {
        FileManager.default.fileExists(atPath:ModelLocations.models.appendingPathComponent("BioCLIPBirds.mlmodelc").path)
    }
    private var detector: MLModel?
    private var model: MLModel?
    private var modelCompute: String?
    private var labels: [LocalBirdLabel]=[]
    func knownBirdNames() -> Set<String> {
        Set(labels.flatMap { [$0.chineseName, $0.scientificName, $0.englishName] }
            .map { $0.filter { !$0.isWhitespace }.lowercased() }.filter { !$0.isEmpty })
    }
    func names(matching name: String, exact: Bool = false) -> [Candidate] {
        let matches = labels.lazy.filter { label in
            [label.chineseName, label.englishName, label.scientificName].contains {
                exact ? $0.caseInsensitiveCompare(name) == .orderedSame : $0.localizedCaseInsensitiveContains(name)
            }
        }
        return matches.prefix(12).map { label in
            var result = Candidate(label.scientificName, score: 0)
            result.chineseName = label.chineseName
            result.englishName = label.englishName
            result.ebirdCode = label.ebirdCode
            return result
        }
    }
    private func load(compute: String) throws {
        if model != nil && modelCompute == compute { return }
        model=nil
        let folder=ModelLocations.models
        labels=try JSONDecoder().decode([LocalBirdLabel].self,from:Data(contentsOf:folder.appendingPathComponent("bird_labels.json")))
        let config=MLModelConfiguration()
        switch compute {
        case "gpu":config.computeUnits = .cpuAndGPU
        case "neural":config.computeUnits = .cpuAndNeuralEngine
        case "cpu":config.computeUnits = .cpuOnly
        default:config.computeUnits = .all
        }
        model=try MLModel(contentsOf:folder.appendingPathComponent("BioCLIPBirds.mlmodelc"),configuration:config)
        modelCompute=compute
    }
    static var pipelineAvailable: Bool {
        available && FileManager.default.fileExists(atPath:ModelLocations.models.appendingPathComponent("BirdDetector960.mlmodelc").path)
    }
    func reset() { model=nil;detector=nil;labels=[];modelCompute=nil }
    func prepare() throws {
        try load(compute:"neural")
        if detector == nil {
            let config=MLModelConfiguration();config.computeUnits = .all
            detector=try MLModel(contentsOf:ModelLocations.models.appendingPathComponent("BirdDetector960.mlmodelc"),configuration:config)
        }
    }
    func recognize(url:URL,filename:String) throws -> Recognition {
        try recognize(data: Data(contentsOf:url, options:.mappedIfSafe), filename:filename)
    }
    func recognize(data:Data,filename:String) throws -> Recognition {
        try autoreleasepool {
            let start=ProcessInfo.processInfo.systemUptime
            try prepare()
            let metadata=PhotoMetadata.read(data,filename:filename)
            let hash=SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
            let image=try LocalPhotoProcessing.decode(data)
            let detections=try LocalPhotoProcessing.detect(image:image,model:detector!)
            let original = CGImageSourceCreateWithData(data as CFData, nil).flatMap(SummaryScoring.originalSize)
                ?? CGSize(width: image.width, height: image.height)
            var birds:[RecognizedBird]=[]
            for (index,detection) in detections.enumerated() {
                let quality = SummaryScoring.measure(box: detection.box, original: original, preview: image)
                let candidates: [Candidate]
                if let quality, min(quality.width, quality.height) < BirdEvidence.classificationMinimum {
                    candidates = []
                } else {
                    candidates = try autoreleasepool { try classify(tensor: LocalPhotoProcessing.tensor(image: image, box: detection.box)) }
                }
                var bird = RecognizedBird(id: "bird-\(index+1)", box: detection.box, candidates: candidates, detectionScore: detection.score)
                bird.quality = quality
                birds.append(bird)
            }
            // Keep tiny boxes available for manual naming, without displacing a classified target.
            let ordered = birds.filter { !$0.candidates.isEmpty } + birds.filter { $0.candidates.isEmpty }
            let dedup = BirdDeduplication.suppressNested(ordered)
            return Recognition(sha256:hash,metadata:metadata,birds:dedup.birds,rawDetectionCount:birds.count,aliases:dedup.aliases,
                model:"LOCAL Core ML FP16; imageomics/bioclip-2.5-vith14@6e3d04e3; global Aves 10785; YOLO26s 960 end-to-end",seconds:ProcessInfo.processInfo.systemUptime-start)
        }
    }
    private func classify(tensor: Data) throws -> [Candidate] {
        guard let model,tensor.count == 3*224*224*MemoryLayout<Float>.size else {
            throw NSError(domain:"BioCLIP",code:1,userInfo:[NSLocalizedDescriptionKey:"本机模型或测试输入不完整。"])
        }
        let input=try MLMultiArray(shape:[1,3,224,224],dataType:.float32)
        tensor.withUnsafeBytes { raw in _ = memcpy(input.dataPointer,raw.baseAddress!,tensor.count) }
        let features=try MLDictionaryFeatureProvider(dictionary:["pixels":MLFeatureValue(multiArray:input)])
        let prediction=try model.prediction(from:features)
        guard let logits=prediction.featureValue(for:"logits")?.multiArrayValue,logits.count == labels.count else {
            throw NSError(domain:"BioCLIP",code:2,userInfo:[NSLocalizedDescriptionKey:"本机模型输出与鸟种表不匹配。"])
        }
        var scores=[Double]();scores.reserveCapacity(logits.count)
        for index in 0..<logits.count { scores.append(logits[index].doubleValue) }
        guard scores.allSatisfy(\.isFinite),let peak=scores.max() else {
            throw NSError(domain:"BioCLIP",code:3,userInfo:[NSLocalizedDescriptionKey:"本机模型产生了无效数值。"])
        }
        let denominator=scores.reduce(0) { $0+exp($1-peak) }
        return scores.indices.sorted { scores[$0] > scores[$1] }.prefix(5).map { index in
            let label=labels[index]
            var candidate=Candidate(label.scientificName,score:exp(scores[index]-peak)/denominator)
            candidate.chineseName=label.chineseName;candidate.englishName=label.englishName;candidate.ebirdCode=label.ebirdCode
            return candidate
        }
    }
    func benchmark(compute: String,progress: @escaping @Sendable (String)->Void) async throws -> LocalBenchmarkReport {
        let folder=Self.assetFolder.appendingPathComponent("Benchmark")
        let output=Self.assetFolder.appendingPathComponent("benchmark-\(compute).json")
        let probe=LocalMemoryProbe();defer { probe.stop() }
        let baseline=appMemoryUsage()
        var report=LocalBenchmarkReport(state:"loading",model:"imageomics/bioclip-2.5-vith14@6e3d04e3; Core ML FP16; global Aves 10785",computeUnits:compute,startedAt:ISO8601DateFormatter().string(from:Date()),physicalMemoryMB:Double(ProcessInfo.processInfo.physicalMemory)/1_000_000,baselineMemoryMB:Double(baseline.footprint)/1_000_000,baselineResidentMemoryMB:Double(baseline.resident)/1_000_000,peakMemoryMB:0,peakResidentMemoryMB:0,loadSeconds:0,results:[])
        func save() throws {
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(report).write(to:output,options:.atomic)
        }
        do {
            try save();progress("正在加载 iPad 本机 BioCLIP…")
            let started=ProcessInfo.processInfo.systemUptime
            try load(compute:compute)
            report.loadSeconds=ProcessInfo.processInfo.systemUptime-started
            let samples=try JSONDecoder().decode([LocalBenchmarkSample].self,from:Data(contentsOf:folder.appendingPathComponent("manifest.json")))
            report.state="running"
            for (index,sample) in samples.enumerated() {
                let tensor=try Data(contentsOf:folder.appendingPathComponent(sample.tensorFile))
                let started=ProcessInfo.processInfo.systemUptime
                let candidates=try autoreleasepool { try classify(tensor:tensor) }
                let seconds=ProcessInfo.processInfo.systemUptime-started
                let usage=appMemoryUsage()
                report.results.append(LocalBenchmarkResult(id:sample.id,filename:sample.filename,expectedName:sample.expectedName,seconds:seconds,memoryMB:Double(usage.footprint)/1_000_000,residentMemoryMB:Double(usage.resident)/1_000_000,candidates:candidates))
                report.peakMemoryMB=probe.peak;report.peakResidentMemoryMB=probe.peakResident;try save()
                progress("iPad 本机识别 \(index+1)/\(samples.count) · \(candidates.first?.chineseName ?? "") · \(String(format:"%.2f",seconds)) 秒")
            }
            report.state="complete";report.peakMemoryMB=probe.peak;report.peakResidentMemoryMB=probe.peakResident;try save()
            return report
        } catch {
            report.state="failed";report.error=error.localizedDescription;report.peakMemoryMB=probe.peak;report.peakResidentMemoryMB=probe.peakResident
            try? save();throw error
        }
    }
}

#if DEBUG
extension OnDeviceBioCLIP {
    func benchmarkPhotos(progress:@escaping @Sendable(String)->Void)throws {
        struct Sample:Decodable { let filename:String;let localFile:String }
        struct Row:Codable { let filename:String;let result:Recognition }
        struct Report:Codable { var state:String;var error:String?;var peakResidentMemoryMB:Double;var rows:[Row] }
        let folder=Self.assetFolder.appendingPathComponent("Pipeline")
        let output=Self.assetFolder.appendingPathComponent("pipeline-benchmark.json")
        let samples=try JSONDecoder().decode([Sample].self,from:Data(contentsOf:folder.appendingPathComponent("manifest.json")))
        let probe=LocalMemoryProbe();defer { probe.stop() }
        var report=Report(state:"running",peakResidentMemoryMB:0,rows:[])
        func save()throws { let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(report).write(to:output,options:.atomic) }
        do {
            try save()
            for (index,sample) in samples.enumerated() {
                let result=try recognize(url:folder.appendingPathComponent(sample.localFile),filename:sample.filename)
                report.rows.append(Row(filename:sample.filename,result:result));report.peakResidentMemoryMB=probe.peakResident;try save()
                progress("本地完整流程 \(index+1)/\(samples.count)")
            }
            report.state="complete";try save()
        } catch { report.state="failed";report.error=error.localizedDescription;try? save();throw error }
    }
}
#endif
