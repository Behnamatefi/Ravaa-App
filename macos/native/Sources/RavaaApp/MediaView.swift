// Carbon · Audio & Video: import queue, track selection, real decoding and transcription progress.
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RavaaKit

struct MediaView: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    private var _dropActive = SwiftUI.State<Bool>(initialValue: false)
    private var dropActive: Bool {
        get { _dropActive.wrappedValue }
        nonmutating set { _dropActive.wrappedValue = newValue }
    }

    private var finishedCount: Int { app.jobs.filter { $0.status == .done || $0.status == .failed || $0.status == .cancelled }.count }

    var body: some View {
        VStack(spacing: 0) {
            let selectedJob = app.jobs.first(where: { $0.id == app.selectedJobID })
            ScreenTopBar(title: selectedJob?.customTitle ?? selectedJob?.name ?? app.t("media.title")) {
                if !app.jobs.isEmpty {
                    if finishedCount > 0 {
                        Button(app.t("media.clearDone")) { clearFinished() }
                            .buttonStyle(CarbonButtonStyle(variant: .ghost, compact: true))
                    }
                    Button { app.importPanel() } label: {
                        HStack(spacing: 6) { CarbonIcon(name: "plus", size: 11, weight: .semibold); Text(app.t("media.add")) }
                    }
                    .buttonStyle(CarbonButtonStyle(variant: .primary, compact: true))
                }
            }
            if let job = app.jobs.first(where: { $0.id == app.selectedJobID }) ?? app.jobs.last {
                JobCard(job: job).frame(maxWidth: .infinity, maxHeight: .infinity).id(job.id)
                    .onChange(of: job.status) { _, status in
                        if status == .done && app.screen == .media { app.openJobTranscript(job.id) }
                    }
            } else { emptyQueue }
        }
        .background(theme.content)
        .overlay {
            if dropActive {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.content.opacity(0.94))
                    RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    Label(app.t("media.dropActive"), systemImage: "plus.circle.fill")
                        .font(app.font(18, .semibold)).foregroundStyle(theme.accentText)
                }
                .padding(16).allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(app.reduceMotion ? nil : .easeOut(duration: 0.13), value: dropActive)
        .onDrop(of: [.fileURL], isTargeted: _dropActive.projectedValue) { providers in app.handleMediaDrop(providers) }
    }

    private func clearFinished() {
        app.jobs.removeAll { $0.status == .done || $0.status == .failed || $0.status == .cancelled }
        if !app.jobs.contains(where: { $0.id == app.selectedJobID }) { app.selectedJobID = app.jobs.last?.id }
    }

    // MARK: Empty

    private var emptyQueue: some View {
        EmptyWorkspace(art: .mediaImport, title: app.t("media.dropTitle"), detail: app.t("media.noMediaBody")) {
            VStack(spacing: 17) {
                SpeechControls()
                Button { app.importPanel() } label: {
                    HStack(spacing: 7) {
                        CarbonIcon(name: "folder", size: 14)
                        Text(app.t("media.choose")).font(app.font(14, .semibold))
                    }
                    .padding(.horizontal, 8).frame(minHeight: 22)
                }
                .buttonStyle(CarbonButtonStyle(variant: .primary))
                .help(app.t("media.formats"))
                Text(app.t("media.formats")).font(app.font(12)).foregroundStyle(theme.text3)
                    .multilineTextAlignment(.center).frame(maxWidth: 420)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

}

extension AppState {
    func handleMediaDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                else if let u = item as? URL { url = u }
                if let url = url {
                    Task { @MainActor in self.addMediaURLs([url]); if let id = self.jobs.last?.id { self.showJob(id) } }
                }
            }
        }
        return accepted
    }

}

private struct JobCard: View {
    let job: MediaJob
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    private var isVideo: Bool { job.kind == .video }

    var body: some View {
        VStack(spacing: 24) {
            WaveformCanvas(signal: .empty, mode: .standby)
                .frame(width: 350, height: 62)
                .opacity(job.status == .cancelled ? 0.72 : 1)
                .padding(.bottom, job.status == .cancelled ? 10 : 0)
            Text(job.status == .cancelled ? "Transcription cancelled" : job.status == .transcribing && job.progress < 0.5 ? "Transcribing audio" :
                 job.status == .transcribing && job.parseSpeakers ? "Identifying speakers" : app.t(job.status.key))
                .font(app.font(job.status == .cancelled ? 34 : 26, .semibold)).foregroundStyle(theme.text)
            statusArea
            actions.font(app.font(17, .semibold))
            if !job.status.isActive { metaRow.padding(.top, job.status == .cancelled ? 10 : 0) }
        }.frame(maxWidth: 550).padding(24)
        .foregroundStyle(theme.text)
        .contextMenu {
            if job.status == .choosing {
                Menu(app.t("media.track")) {
                    ForEach(job.streams) { s in
                        Button { app.setJobStream(job.id, stream: s) } label: { Text(trackLabel(s) + (job.selectedStreamID == s.id ? " ✓" : "")) }.disabled(!s.decodable)
                    }
                }
            }
            if let id = job.projectID, app.projects.contains(where: { $0.id == id }) { Button(app.t("media.openTranscript")) { app.openJobTranscript(job.id) } }
            if job.status == .cancelled || job.status == .failed { Button(app.t("media.retry")) { app.retryJob(job.id) } }
            Button(app.t("common.copy")) { copyDetails() }
            Divider()
            Button(app.t("media.removeFile"), role: .destructive) { app.removeJob(job.id) }
        }
    }

    private func trackLabel(_ s: AudioStreamInfo) -> String {
        var parts = ["\(app.t("media.trackN")) \(app.num(s.audioIndex))"]
        let language = trackLanguage(s)
        if let t = s.title, !t.isEmpty, t != language { parts.append(t) }
        if let language { parts.append(language) }
        parts.append(s.codec.uppercased()); parts.append(app.t("media.channels", ["n": app.num(s.channels)]))
        return parts.joined(separator: " · ")
    }

    private func trackLanguage(_ stream: AudioStreamInfo) -> String? {
        guard let code = stream.language, !code.isEmpty, code != "und" else { return nil }
        return Locale(identifier: app.settings.uiLanguage.localeIdentifier).localizedString(forLanguageCode: code) ?? code
    }

    private var selectedTrack: String {
        guard let stream = job.streams.first(where: { $0.id == job.selectedStreamID }) else { return app.t("media.track") }
        var label = app.t("media.trackN") + " " + app.num(stream.audioIndex)
        if let language = trackLanguage(stream) { label += " · " + language }
        return label
    }

    private func copyDetails() {
        var lines = ["\(app.t("app.name")) \(AppInfo.version)", "\(app.t("media.title")): \(job.name)", "Status: \(job.status.rawValue)", "Container: \(job.container)"]
        if let d = job.duration { lines.append("Duration: \(formatClock(d, hours: true))") }
        if let e = job.displayError { lines.append("Error: \(e)") }
        app.transcriptPasteboard.clearContents()
        app.transcriptPasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        app.showToast(app.t("common.copied"))
    }

    private var containerBadge: some View {
        Text(job.container).font(app.font(job.status == .cancelled ? 15 : 10.5, .semibold)).foregroundStyle(theme.text2)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(job.status == .cancelled ? Color.clear : theme.control))
    }

    private var languageText: String {
        if let lang = job.language, !lang.isEmpty { return languageName(lang) }
        return job.autoDetect ? app.t("live.auto") : languageName(Catalog.shared.model(job.modelId)?.langs.first?.code ?? "fa")
    }

    private var metaRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                containerBadge
                Text(languageText).lineLimit(1)
                dot
                Text(app.qualityName(job.quality)).lineLimit(1)
                if let d = job.duration {
                    dot
                    Text(app.num(formatClock(d, hours: d >= 3600)))
                }
                if job.size > 0 {
                    dot
                    Text(app.num(job.size < 1_000 ? "\(job.size) B" : job.size < 1_000_000 ? String(format: "%.0f KB", Double(job.size) / 1000) : formatSizeMB(job.size)))
                }
                if job.words > 0 {
                    dot
                    Text(app.t(job.words == 1 ? "live.oneWord" : "live.wordCount", ["n": app.num(job.words)]))
                }
                if job.streams.count > 1 {
                    if let s = job.streams.first(where: { $0.id == job.selectedStreamID }), job.status != .choosing {
                        dot
                        Text(app.t("media.trackN") + " " + app.num(s.audioIndex)).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 6) {
                containerBadge
                Text(languageText).lineLimit(1)
                if let d = job.duration {
                    dot
                    Text(app.num(formatClock(d, hours: d >= 3600)))
                }
                if job.words > 0 {
                    dot
                    Text("\(app.num(job.words)) \(app.t("common.words"))")
                }
            }
            HStack(spacing: 6) {
                containerBadge
                Text(languageText).lineLimit(1)
            }
        }
        .font(app.font(job.status == .cancelled ? 15 : 12))
        .foregroundStyle(theme.text2)
    }

    private var dot: some View { Text("·").foregroundStyle(theme.text3) }

    private func languageName(_ code: String) -> String {
        if let l = Catalog.shared.models.flatMap({ $0.langs }).first(where: { $0.code == code }) {
            if app.isRTL { return Locale(identifier: "fa_IR").localizedString(forLanguageCode: l.code) ?? l.native }
            return l.en
        }
        return code
    }

    @ViewBuilder private var statusArea: some View {
        switch job.status {
        case .queued, .choosing:
            Text(app.t(job.status.key)).font(app.font(12)).foregroundStyle(theme.text2)
        case .decoding, .detecting, .transcribing:
            let transcription = max(0, min(1, (job.progress - 0.08) / 0.42))
            let speakers = max(0, min(1, (job.progress - 0.5) / 0.49))
            VStack(spacing: 14) {
                progressRow("Transcription", value: transcription, status: "\(Int(transcription * 100))%")
                progressRow("Speaker detection", value: speakers, status: !job.parseSpeakers ? "Off" :
                    job.progress < 0.5 ? "Waiting" : "\(Int(speakers * 100))%")
                if job.eta > 0 { Text(app.t("media.eta") + " " + formatClock(job.eta)).foregroundStyle(theme.text2) }
            }
        case .done:
            if isVideo && job.usedFFmpeg {
                Text(app.t("media.audioOnly")).font(app.font(12)).foregroundStyle(theme.text2)
            }
        case .failed:
            HStack(spacing: 5) {
                CarbonIcon(name: "exclamationmark.triangle", size: 11.5).foregroundStyle(theme.red)
                Text(job.displayError ?? app.t("media.failed")).font(app.font(12)).foregroundStyle(theme.red).lineLimit(2)
            }
            .padding(.top, 1)
        case .cancelled:
            Text("Your original file is unchanged.").font(app.font(18, .medium)).foregroundStyle(theme.text2)
                .padding(.bottom, 12)
        }
    }

    private func progressRow(_ label: String, value: Double, status: String) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                Text(label).frame(width: 145, alignment: .leading)
                GeometryReader { geo in
                    Capsule().fill(theme.control)
                        .overlay(alignment: .leading) {
                            Capsule().fill(theme.accent).frame(width: geo.size.width * value)
                        }
                }.frame(height: 7).accessibilityLabel(label).accessibilityValue(status)
                Text(status).monospacedDigit().foregroundStyle(theme.text2).frame(width: 65, alignment: .trailing)
            }.font(app.font(14, .medium))
            Hairline()
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: job.status == .cancelled ? 18 : 6) {
            switch job.status {
            case .queued, .choosing:
                if job.status == .choosing {
                    InputMenu(icon: "waveform", label: app.t("media.track"), value: selectedTrack, limit: 134) {
                        ForEach(job.streams) { stream in
                            Button { app.setJobStream(job.id, stream: stream) } label: {
                                Text(trackLabel(stream) + (job.selectedStreamID == stream.id ? " ✓" : ""))
                            }.disabled(!stream.decodable)
                        }
                    }
                    Button(app.t("media.transcribe")) { app.confirmTrack(job.id) }
                        .buttonStyle(CarbonButtonStyle(variant: .primary, compact: true))
                        .disabled(!job.streams.contains { $0.id == job.selectedStreamID && $0.decodable })
                }
                Button { app.removeJob(job.id) } label: { CarbonIcon(name: "trash", size: 13) }
                    .buttonStyle(CarbonIconButtonStyle()).help(app.t("media.removeFile"))
            case .decoding, .detecting, .transcribing:
                Button("Cancel processing") { app.cancelJob(job.id) }.buttonStyle(.plain).foregroundStyle(theme.text2)
            case .done:
                CarbonIcon(name: "checkmark.circle.fill", size: 14).foregroundStyle(theme.green).accessibilityLabel(app.t("media.done"))
                if let id = job.projectID, app.projects.contains(where: { $0.id == id }) {
                    Button(app.t("media.openTranscript")) { app.openJobTranscript(job.id) }
                        .buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                }
                Button { app.removeJob(job.id) } label: { CarbonIcon(name: "xmark", size: 12) }
                    .buttonStyle(CarbonIconButtonStyle(size: 24)).help(app.t("media.removeFile"))
            case .cancelled:
                Button(app.t("media.retry")) { app.retryJob(job.id) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.action, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                    .carbonHover(radius: 12)
                Button("Remove from queue") { app.removeJob(job.id) }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.text3))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                    .carbonHover(radius: 12)
            case .failed:
                Button(app.t("media.retry")) { app.retryJob(job.id) }
                    .buttonStyle(CarbonButtonStyle(variant: .primary))
                Button("Remove from queue") { app.removeJob(job.id) }
                    .buttonStyle(CarbonButtonStyle(variant: .secondary))
            }
        }
    }
}
