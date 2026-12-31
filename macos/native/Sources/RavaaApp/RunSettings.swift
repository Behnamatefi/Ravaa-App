import SwiftUI
import RavaaKit

struct SpeakerRename: View {
    @EnvironmentObject var app: AppState
    let name: String
    @Environment(\.theme) private var theme
    @State private var draft = ""

    private func save() {
        let label = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { draft = name; return }
        app.renameSpeaker(name, to: label)
    }

    var body: some View {
        HStack {
            TextField("Speaker name", text: $draft)
                .accessibilityLabel("Rename \(name) throughout the transcript")
                .onChange(of: name, initial: true) { _, value in draft = value }
                .onSubmit(save)
            .textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 32)
                .background(theme.raised, in: RoundedRectangle(cornerRadius: 8))
            Button("Apply", action: save).buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true)).disabled(draft == name || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

struct RunSettings: View {
    @EnvironmentObject var app: AppState
    let project: Project
    @State private var language: String
    @State private var quality: QualityMode
    @State private var count: Int
    @State private var separate: Bool
    @State private var compare: Project?

    init(project: Project) {
        self.project = project
        _language = State(initialValue: project.speakers?.requestedLanguage ?? project.language.asr ?? "auto")
        _quality = State(initialValue: project.quality)
        _count = State(initialValue: project.speakers?.speakerCount ?? (project.speakers?.twoSpeakers == true ? 2 : 0))
        _separate = State(initialValue: project.speakers?.separationEnabled ?? true)
    }

    var body: some View {
        let root = project.speakers?.revisionRoot ?? project.id
        let revisions = app.projects.filter { ($0.speakers?.revisionRoot ?? $0.id) == root }.sorted { $0.createdAt < $1.createdAt }
        let changed = [
            language != (project.speakers?.requestedLanguage ?? project.language.asr ?? "auto") ? "Language \(language)" : nil,
            quality != project.quality ? "Quality \(app.qualityName(quality))" : nil,
            count != (project.speakers?.speakerCount ?? (project.speakers?.twoSpeakers == true ? 2 : 0)) ? "Speakers \(count == 0 ? "Auto" : String(count))" : nil,
            separate != (project.speakers?.separationEnabled ?? true) ? "Separation \(separate ? "on" : "off")" : nil
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 14) {
            Text("Transcription settings").font(app.font(14, .semibold))
            Picker("Language", selection: $language) {
                ForEach(app.languageChoices(), id: \.id) { Text($0.label).tag($0.id) }
            }
            Picker("Quality", selection: $quality) {
                ForEach(QualityMode.allCases, id: \.self) { Text(app.qualityName($0)).tag($0) }
            }
            Toggle("Speaker separation", isOn: $separate)
            SpeakerCountPicker(count: $count).disabled(!separate)
            if let state = project.speakers, state.asrVersion != app.store.readMeta(project.modelId)?.sha256 {
                Text("The original model version is unavailable. Re-run creates a revision with the current model.").font(.caption)
            }
            if !changed.isEmpty { Text(changed.joined(separator: " · ")).font(.caption) }
            HStack {
                Button("Reset to Defaults") {
                    quality = app.settings.defaultQuality
                    language = app.settings.autoDetectLanguage ? "auto" : app.settings.fileLanguage ?? Catalog.shared.model(app.settings.lastModel)?.langs.first?.code ?? "en"
                    count = app.settings.speakerCount ?? 0
                    separate = app.settings.separateSpeakers ?? true
                }
                .buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                Button("Re-run") {
                    guard app.flushSave(), let path = project.mediaPath else { return }
                    app.addMediaURLs([URL(fileURLWithPath: path)], rerun: project, languageOverride: language, quality: quality, count: count, separate: separate)
                    app.go(.media)
                }.buttonStyle(CarbonButtonStyle(variant: .primary, compact: true))
                    .disabled(!FileManager.default.fileExists(atPath: project.mediaPath ?? ""))
            }
            if let state = project.speakers {
                Text("ASR \(state.asrVersion.prefix(10)) · Community-1 \(state.modelVersion?.prefix(10) ?? (state.separationEnabled == false ? "off" : "pending"))").font(.caption)
            }
            if revisions.count > 1 {
                ForEach(Array(revisions.enumerated()), id: \.element.id) { i, revision in
                    HStack {
                        Text("Revision \(i + 1)")
                        if revision.id == project.id { Text("Current") }
                        else {
                            Button("Compare") { compare = revision }
                            Button("Restore") { app.openProject(revision.id) }
                        }
                    }
                }
            }
        }.controlSize(.small)
        .sheet(item: $compare) { other in
            VStack {
                HStack {
                    comparison(project, "Current")
                    Divider()
                    comparison(other, "Comparison")
                }
                Button("Done") { compare = nil }.keyboardShortcut(.cancelAction)
            }.padding().frame(width: 740, height: 480)
        }
    }

    private func comparison(_ version: Project, _ label: String) -> some View {
        VStack {
            Text("\(label) · \(version.language.asr ?? "Auto") · \(app.qualityName(version.quality))").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(version.segments) { row in
                        Text(row.speaker ?? "").font(.caption.bold())
                        Text(row.text).textSelection(.enabled)
                    }
                }
            }
        }.frame(maxWidth: .infinity)
    }
}

extension AppState {
    func relink(_ project: Project) {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let info = try await AudioDecoder.inspect(url: url)
                let track = project.mediaAudioIndex.flatMap { id in info.streams.first { $0.audioIndex == id } }
                guard project.mediaAudioIndex == nil || track != nil else { throw AudioError.unavailableTrack }
                let decoded = try await AudioDecoder.decode(url: url, streamIndex: track?.id, inspection: info)
                guard abs(decoded.duration - project.duration) < 0.001 else { throw EngineError("The media duration does not match.") }
                guard selectedProjectID == project.id else { return }
                updateSelectedProject(debounce: false, undoKey: "relink", actionName: "Relink") { $0.mediaPath = url.path }
                playback.prepare(selectedProject)
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
