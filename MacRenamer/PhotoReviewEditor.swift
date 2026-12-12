import SwiftUI
import InsBirdingCore

struct PhotoReviewEditor: View {
    let plan: PhotoRenamePlan
    let row: PhotoRenamePlan.Row
    let review: PhotoRecognitionReview?
    let save: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var image: CGImage?
    @State private var loading = true
    @State private var index = 0
    @State private var matches: [Candidate] = []

    init(plan: PhotoRenamePlan, row: PhotoRenamePlan.Row, review: PhotoRecognitionReview?, save: @escaping (String?) -> Void) {
        self.plan = plan
        self.row = row
        self.review = review
        self.save = save
        _name = State(initialValue: row.prefix ?? "")
    }

    private var prefix: String? { BirdFilename.prefix(name) }
    private var birds: [RecognizedBird] { review?.birds ?? [] }
    private var query: String {
        String(name.split(whereSeparator: { $0 == "+" || $0 == "＋" }).last ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("核对鸟名").font(.title2.bold())
                Spacer()
                Text(row.original).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 16) {
                ZStack {
                    Color.black.opacity(0.88)
                    if let image {
                        GeometryReader { proxy in
                            let scale = min(proxy.size.width / CGFloat(image.width), proxy.size.height / CGFloat(image.height))
                            let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
                            Image(decorative: image, scale: 1)
                                .resizable().frame(width: width, height: height)
                                .overlay { boxes(width: width, height: height) }
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                    } else if loading { ProgressView() }
                    else { Text("无法预览此文件").foregroundStyle(.white) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !birds.isEmpty {
                            Picker("检测目标", selection: $index) {
                                ForEach(birds.indices, id: \.self) { i in Text("鸟框 \(i + 1)").tag(i) }
                            }
                            let bird = birds[index]
                            if let reason = review?.reasons[bird.box] {
                                Label(reason.rawValue, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                            }
                            if let quality = bird.quality {
                                Text("鸟框 \(quality.width) × \(quality.height) 像素").font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(bird.candidates) { candidate in choice(candidate, score: true) }
                        } else {
                            Text(review?.error ?? (review == nil ? "可手动修改手机记录提供的鸟名。" : "未检测到鸟，可直接输入鸟名。"))
                                .foregroundStyle(.secondary)
                        }
                        if !matches.isEmpty {
                            Divider()
                            Text("本地名录").font(.headline)
                            ForEach(matches.prefix(6)) { candidate in choice(candidate, score: false) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 244)
            }
            .frame(height: 360)
            Text("点击候选名替换鸟名，点 + 追加鸟种。也可以直接输入，多种鸟用 + 连接。")
                .foregroundStyle(.secondary)
            TextField("鸟名，如 白鹭+苍鹭", text: $name).textFieldStyle(.roundedBorder).controlSize(.large)
            HStack {
                if let prefix {
                    Text(prefix + "_" + row.original).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                } else if !name.isEmpty {
                    Text("请检查鸟名和分隔符，不能包含路径字符。").foregroundStyle(.orange)
                }
                Spacer()
                Button("恢复建议") { save(nil); dismiss() }
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用鸟名") { save(name); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(prefix == nil)
            }
        }
        .padding(22).frame(width: 850)
        .task {
            image = await PhotoPreviews.shared.load(plan, row: row, detail: true)
            loading = false
        }
        .task(id: query) {
            matches = []
            guard review != nil, !query.isEmpty, !name.hasSuffix("+") else { return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let names = await OnDeviceBioCLIP.shared.names(matching: query)
            if !Task.isCancelled { matches = names.filter { $0.chineseName != query } }
        }
    }

    private func boxes(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(birds.indices, id: \.self) { i in
                let box = birds[i].box
                Button { index = i } label: {
                    Rectangle().strokeBorder(i == index ? Color.yellow : Color.white, lineWidth: 2)
                        .contentShape(Rectangle())
                        .overlay(alignment: .topLeading) {
                            Text("\(i + 1)").font(.caption.bold()).foregroundStyle(.black)
                                .padding(3).background(i == index ? Color.yellow : Color.white)
                        }
                }
                .buttonStyle(.plain)
                .frame(width: width * box.width, height: height * box.height)
                .position(x: width * (box.x + box.width / 2), y: height * (box.y + box.height / 2))
            }
        }
        .frame(width: width, height: height)
    }

    private func choice(_ candidate: Candidate, score: Bool) -> some View {
        let usable = BirdFilename.prefix(candidate.chineseName) ?? candidate.englishName
        return HStack {
            Button {
                name = usable
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.chineseName).fontWeight(.medium)
                    Text(candidate.englishName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("使用 " + usable)
            if score { Text(candidate.score, format: .percent.precision(.fractionLength(1))).monospacedDigit() }
            Button {
                name = [prefix, usable].compactMap { $0 }.joined(separator: "+")
            } label: { Image(systemName: "plus") }
            .help("追加此鸟种")
        }
    }
}
