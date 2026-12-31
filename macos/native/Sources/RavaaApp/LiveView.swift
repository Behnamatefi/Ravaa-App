// Carbon · a single recording action at rest, a quiet reading surface during
// capture, and a distinct, persistence-aware set of actions when finished.
import SwiftUI
import UniformTypeIdentifiers
import AppKit
import RavaaKit

struct LiveView: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    private var autoScroll = SwiftUI.State(initialValue: true)
    private var status: LiveStatus { app.liveStatus }
    private var saved: Bool { app.liveSavedProjectID != nil }
    private var transcript: [String] {
        app.liveProject?.segments.map(\.text) ?? app.liveParagraphs
    }
    private var provisional: String {
        wordsJoined(app.livePartial.map { Word(text: $0.text, start: $0.start, end: $0.end, join: $0.join) })
    }

    var body: some View {
        VStack(spacing: 0) {
            if status != .ready { ScreenTopBar(title: app.t("live.title")) { toolbar } }
            GeometryReader { geo in
                Group {
                    switch status {
                    case .ready: ready
                    case .starting:
                        VStack(spacing: 14) {
                            ProgressView().controlSize(.small)
                            Text(app.t("live.starting")).font(app.font(14, .medium)).foregroundStyle(theme.text2)
                        }
                    case .listening, .paused, .processing, .completed:
                        VStack(spacing: 0) {
                            if let error = app.liveError { notice(error) }
                            if let error = app.liveStorageError { notice(error) }
                            readingArea
                            if status == .completed {
                                completion(width: geo.size.width, height: geo.size.height)
                            } else {
                                transport(height: geo.size.height)
                            }
                        }
                    case .denied, .nosignal, .error:
                        recovery
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .transition(.opacity)
                .animation(app.reduceMotion ? nil : .easeOut(duration: 0.16), value: status == .ready)
            }
        }
        .background(theme.content)
        .onAppear { app.refreshInputDevices() }
        .onChange(of: status) { _, value in
            if value == .ready || value == .denied || value == .error || value == .nosignal {
                app.refreshInputDevices()
            }
        }
    }

    @ViewBuilder private var toolbar: some View {
        if status == .completed, let project = app.liveProject {
            TranscriptCopyMenuButton().disabled(project.segments.isEmpty)
            Button { app.exportSheet = true } label: {
                HStack(spacing: 6) {
                    CarbonIcon(name: "square.and.arrow.up", size: 12)
                    Text(app.t("common.export"))
                }
            }
            .buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
            .disabled(project.segments.isEmpty)
            .help(app.t("studio.exportTitle"))
        } else if status == .listening || status == .paused || status == .processing {
            wordCounts
        }
    }

    @State private var dropping = false
    private var ready: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 24) {
                WaveformCanvas(signal: .empty, mode: .standby)
                    .frame(width: 350, height: 56)
                Text("Ready to record").font(app.font(28, .bold)).foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 18) {
                    Button { app.beginNewLiveRecording() } label: {
                        Label(app.t("live.start"), systemImage: "mic.fill").frame(width: 224, height: 50)
                    }.buttonStyle(.plain).foregroundStyle(Color(hex: "#0B0B0C"))
                        .background(theme.action, in: RoundedRectangle(cornerRadius: 10))
                        .disabled(app.modelsInTransition)
                    Button { app.importPanel() } label: {
                        Label(app.t("media.add"), systemImage: "plus").frame(width: 224, height: 50)
                    }.buttonStyle(.plain).foregroundStyle(theme.accentText)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.accent, lineWidth: 1.25))
                }.font(app.font(16, .semibold))
                Text("Drop audio or video files here").font(app.font(14)).foregroundStyle(theme.text3)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            SpeechControls(live: true).padding(10)
                .background(theme.panel, in: RoundedRectangle(cornerRadius: 32))
                .padding(.bottom, 28)
        }.overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 24).fill(theme.content.opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
                    .overlay(Label("Release to transcribe", systemImage: "arrow.down.doc").font(app.font(22, .semibold)).foregroundStyle(theme.accentText))
                    .padding(16).allowsHitTesting(false)
            }
        }.onDrop(of: [.fileURL], isTargeted: $dropping) { app.handleMediaDrop($0) }
    }

    private var wordCounts: some View {
        let n = app.liveWordCounts
        return HStack(spacing: 8) {
            if n.committed > 0 {
                Text(app.t(n.committed == 1 ? "live.oneWord" : "live.wordCount", ["n": app.num(n.committed)]))
                    .foregroundStyle(theme.text2)
            }
            if n.provisional > 0 {
                if n.committed > 0 { Text("·").foregroundStyle(theme.text3) }
                Text(app.t(n.provisional == 1 ? "live.oneProvisional" : "live.provisional", ["n": app.num(n.provisional)]))
                    .foregroundStyle(theme.accentText)
            }
        }
        .font(app.font(12.5, .medium)).monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func notice(_ message: String) -> some View {
        HStack(spacing: 8) {
            CarbonIcon(name: "exclamationmark.triangle", size: 13).foregroundStyle(theme.amber)
            Text(message).font(app.font(13)).foregroundStyle(theme.text).lineLimit(3).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.vertical, 10).background(theme.amberSoft)
    }

    private var readingArea: some View {
        let paragraphs = transcript
        let tail = provisional
        return ScrollViewReader { reader in
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if let project = app.liveProject, !project.segments.isEmpty {
                            ForEach(project.segments) { segment in
                                if let name = segment.speaker { Text(name).font(.headline) }
                                EditableTextView(text: .constant(segment.text), segment: segment, player: app.playback,
                                                 direction: app.writingDirection, readOnly: true)
                            }
                        } else if paragraphs.isEmpty && tail.isEmpty {
                            if status != .processing {
                                Text(app.t(status == .completed ? "live.noSpeech" : status == .paused ? "live.pausedNote" : "live.waiting"))
                                    .font(app.font(16, .medium)).foregroundStyle(theme.text2)
                                    .frame(maxWidth: .infinity, minHeight: max(80, geo.size.height - 100))
                            }
                        } else {
                            ForEach(paragraphs.indices, id: \.self) { i in
                                paragraph(paragraphs[i], provisional: false)
                            }
                            if !tail.isEmpty { paragraph(tail, provisional: true) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: 748)
                    .padding(.horizontal, 32).padding(.vertical, geo.size.height < 380 ? 24 : 38)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: tail) { _, _ in follow(reader) }
                .onChange(of: paragraphs.last) { _, _ in follow(reader) }
                .onChange(of: status) { _, state in
                    if state == .completed { reader.scrollTo(0, anchor: .top) }
                }
            }
        }
    }

    private func follow(_ reader: ScrollViewProxy) {
        guard autoScroll.wrappedValue, status == .listening || status == .processing else { return }
        if app.reduceMotion { reader.scrollTo("end", anchor: .bottom) }
        else { withAnimation(.easeOut(duration: 0.14)) { reader.scrollTo("end", anchor: .bottom) } }
    }

    private func paragraph(_ text: String, provisional: Bool) -> some View {
        let rtl = containsRightToLeftCharacters(text)
        return Text(verbatim: text)
            .font(AppFont.font(for: rtl ? .fa : .en, size: rtl ? 22 : 20))
            .foregroundStyle(provisional ? theme.accentText : theme.text)
            .lineSpacing(rtl ? 9 : 8)
            .multilineTextAlignment(.leading).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .accessibilityHint(provisional ? app.t("live.provisionalHint") : "")
    }

    private var elapsed: some View {
        RecordingTime(app.liveClock)
            .font(.system(size: 16, weight: .semibold).monospacedDigit())
            .foregroundStyle(theme.text).environment(\.layoutDirection, .leftToRight)
    }

    private func transport(height: CGFloat) -> some View {
        let paused = status == .paused
        let processing = status == .processing
        return VStack(spacing: 0) {
            Hairline()
            VStack(spacing: 8) {
                RecordingWaveform(app.liveSignal, mode: status.meterMode, style: app.waveformStyle)
                    .frame(height: min(136, max(90, height * 0.17)))
                    .accessibilityLabel(app.t("live.waveform." + status.rawValue))
                HStack(spacing: 12) {
                    HStack(spacing: 9) {
                        if processing, let id = app.take.input?.journal.projectID, let fraction = app.speakerProgress[id] {
                            ProgressView(value: fraction).frame(width: 80)
                            Button("Cancel speakers") { app.speakerTokens[id]?.cancel() }
                        } else if processing { ProgressView().controlSize(.small) }
                        else { StatusDot(color: paused ? theme.amber : theme.record, size: 8) }
                        Text(app.t(status.key)).font(app.font(13.5, .medium)).foregroundStyle(theme.text2)
                        elapsed
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if !processing {
                        Button { paused ? app.resumeLive() : app.pauseLive() } label: {
                            HStack(spacing: 7) {
                                CarbonIcon(name: paused ? "play.fill" : "pause.fill", size: 12)
                                Text(app.t(paused ? "live.resume" : "live.pause"))
                            }.frame(minHeight: 20)
                        }
                        .buttonStyle(CarbonButtonStyle())
                        Button { app.stopLive() } label: {
                            HStack(spacing: 7) {
                                CarbonIcon(name: "stop.fill", size: 12)
                                Text(app.t("live.stop"))
                            }.frame(minHeight: 20)
                        }
                        .buttonStyle(CarbonButtonStyle(variant: .record))
                        Toggle(app.t("live.autoScroll"), isOn: autoScroll.projectedValue)
                            .toggleStyle(.switch).controlSize(.small).font(app.font(12))
                            .foregroundStyle(theme.text2).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(minHeight: 40)
            }
            .padding(.horizontal, 30).padding(.top, 12).padding(.bottom, 23)
            .frame(maxWidth: 1040)
        }
        .frame(maxWidth: .infinity).background(theme.panel)
    }

    private func completion(width: CGFloat, height: CGFloat) -> some View {
        let compact = width < 880
        return VStack(spacing: 0) {
            Hairline()
            VStack(spacing: 12) {
                StudioTimeline(app.playback)
                HStack(spacing: compact ? 7 : 12) {
                    if saved && width >= 820 && height >= 630 {
                        InkIllustration(.takeSaved, width: width > 980 ? 154 : 122)
                            .frame(width: width > 980 ? 154 : 122)
                    }
                    HStack(spacing: 7) {
                        if app.liveSaving { ProgressView().controlSize(.small) }
                        else if saved { CarbonIcon(name: "checkmark.circle.fill", size: 15).foregroundStyle(theme.green) }
                        Text(app.t(app.liveSaving ? "live.saving" : saved ? "live.savedNote" : "live.unsaved"))
                            .font(app.font(13, .medium)).foregroundStyle(saved ? theme.green : theme.text2)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if !saved {
                        Button { app.pendingTakeAction = .discard } label: { CarbonIcon(name: "trash", size: 14) }
                            .buttonStyle(CarbonIconButtonStyle())
                            .help(app.t("live.discard")).accessibilityLabel(app.t("live.discard"))
                    }
                    Button(app.t("live.new")) { app.newTake() }
                        .buttonStyle(CarbonButtonStyle(variant: .secondary, compact: compact))
                    Button(app.t(compact ? "live.openShort" : "live.openStudio")) {
                        Task { await app.openLiveInStudio() }
                    }
                    .buttonStyle(CarbonButtonStyle(variant: saved ? .primary : .secondary, compact: compact))
                    .help(app.t(saved ? "live.openStudio" : "live.saveAndOpen"))
                    if !saved {
                        Button(app.t("live.save")) { Task { await app.saveLiveTake() } }
                            .buttonStyle(CarbonButtonStyle(variant: .primary, compact: compact))
                    }
                }
                .disabled(app.liveSaving)
            }
            .padding(.horizontal, compact ? 20 : 30).padding(.top, 12).padding(.bottom, 20)
            .frame(maxWidth: 1040)
        }
        .frame(maxWidth: .infinity).background(theme.panel)
    }

    private var recovery: some View {
        let denied = status == .denied
        let short = status == .nosignal
        return VStack(spacing: 12) {
            CarbonIcon(name: denied ? "mic.slash" : short ? "waveform.slash" : "exclamationmark.triangle", size: 27)
                .foregroundStyle(denied ? theme.red : theme.amber)
            Text(app.t(denied ? "live.micDeniedTitle" : short ? "live.noSignalTitle" : "live.errorTitle"))
                .font(app.font(19, .semibold)).foregroundStyle(theme.text)
            Text(app.liveError ?? app.t(denied ? "live.micDeniedBody" : short ? "live.noSignalBody" : "live.errorBody"))
                .font(app.font(14)).foregroundStyle(theme.text2).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack(spacing: 9) {
                if denied {
                    Button(app.t("live.micDeniedAction")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(CarbonButtonStyle(variant: .primary))
                }
                if app.hasPendingTake {
                    Button(app.t("live.discard")) { app.pendingTakeAction = .discard }
                        .buttonStyle(CarbonButtonStyle(variant: .secondary))
                    Button(app.t("live.save")) { Task { await app.saveLiveTake() } }
                        .buttonStyle(CarbonButtonStyle(variant: .primary))
                } else {
                    Button(app.t("live.recover")) { app.resetLiveState() }
                        .buttonStyle(CarbonButtonStyle(variant: denied ? .secondary : .primary))
                }
            }
            .disabled(app.liveSaving)
            .padding(.top, 8)
            if let message = app.liveStorageError { notice(message) }
        }
        .padding(.horizontal, 24)
    }
}
