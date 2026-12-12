import SwiftUI
import InsBirdingCore

struct BirdNameTarget: Identifiable {
    let id = UUID()
    let batchID: UUID
    let photoID: UUID
    let bird: RecognizedBird?
    let current: Candidate?
}

struct BirdNameEditor: View {
    let target: BirdNameTarget
    @EnvironmentObject private var store: BirdStore

    var body: some View {
        BirdNameForm(current: target.current, known: target.bird?.candidates ?? []) { candidate in
            store.setSpecies(candidate, batchID: target.batchID, photoID: target.photoID, bird: target.bird)
        }
    }
}

struct BirdNameForm: View {
    let current: Candidate?
    let known: [Candidate]
    var groupSize: Int?
    let onSave: (Candidate) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var suggestions: [Candidate] = []
    @State private var saving = false
    @State private var error: String?
    private var name: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchesToday: [Candidate] {
        guard groupSize != nil else { return [] }
        return known.filter { candidate in
            candidate.id != current?.id && (name.isEmpty ||
                [candidate.chineseName, candidate.scientificName, candidate.englishName]
                .contains { $0.localizedCaseInsensitiveContains(name) })
        }
    }
    private var mergeTarget: Candidate? {
        matchesToday.first { candidate in
            !name.isEmpty && [candidate.chineseName, candidate.scientificName, candidate.englishName]
                .contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("输入鸟名", text: $text)
                        .focused($focused).autocorrectionDisabled().submitLabel(.done)
                        .onSubmit { save() }.accessibilityIdentifier("birdNameField")
                } footer: {
                    if let groupSize, let current {
                        if let mergeTarget {
                            Text("将「\(current.chineseName)」的 \(groupSize) 张鸟图合并到「\(mergeTarget.chineseName)」。自动数量会重新估算，手调数量保留较大值，请核对。")
                        } else {
                            Text("将修改「\(current.chineseName)」下的 \(groupSize) 张鸟图。改为当天已有鸟名会自动合并。")
                        }
                    } else {
                        Text("当前鸟名：" + (current?.chineseName ?? "未识别") + "。可以从本机名录中选择，也可以直接保存输入的名字。")
                    }
                }
                if !matchesToday.isEmpty {
                    Section("当天已有鸟种") {
                        ForEach(matchesToday) { candidate in
                            Button {
                                text = candidate.chineseName
                                focused = false
                            } label: {
                                HStack {
                                    Text(candidate.chineseName).foregroundStyle(.primary)
                                    Spacer()
                                    if mergeTarget?.id == candidate.id { Image(systemName: "checkmark") }
                                }.contentShape(Rectangle())
                            }.accessibilityIdentifier("mergeSpecies-" + candidate.id.lowercased())
                        }
                    }
                }
                if !suggestions.isEmpty {
                    Section("匹配的鸟名") {
                        ForEach(suggestions) { candidate in
                            Button {
                                if groupSize == nil { confirm(candidate) }
                                else { text = candidate.chineseName; focused = false }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.chineseName).foregroundStyle(.primary)
                                    Text(candidate.englishName + " · " + candidate.scientificName)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .disabled(saving)
            .navigationTitle(groupSize == nil ? "手动输入鸟名" : "修改鸟名").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mergeTarget == nil ? "保存" : "合并") { save() }
                        .disabled(name.isEmpty || saving).accessibilityIdentifier("saveBirdName")
                }
            }
            .task { focused = true }
            .task(id: name) {
                suggestions = []
                guard !name.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let matches = await OnDeviceBioCLIP.shared.names(matching: name)
                if !Task.isCancelled {
                    let today = Set(matchesToday.map(\.chineseName))
                    suggestions = matches.filter { !today.contains($0.chineseName) }
                }
            }
            .alert("修改失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(saving)
        .presentationDetents(groupSize == nil ? [.medium, .large] : [.large])
    }
    private func save() {
        guard !name.isEmpty, !saving else { return }
        if let mergeTarget { confirm(mergeTarget); return }
        let input = name
        saving = true
        Task {
            let exact = await OnDeviceBioCLIP.shared.names(matching: input, exact: true)
            if let candidate = Candidate.entered(input, matching: known + exact) { confirm(candidate) }
            saving = false
        }
    }
    private func confirm(_ candidate: Candidate) {
        do {
            try onSave(candidate)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
