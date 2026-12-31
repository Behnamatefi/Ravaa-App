// Carbon · Settings: general, recording, transcription, languages, editor, subtitles,
// performance, storage, privacy, diagnostics and about. Every control persists real state.
import SwiftUI
import AppKit
import RavaaKit

struct SettingsView: View {
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    var body: some View {
        VStack(spacing: 0) {
            ScreenTopBar(title: app.t("settings.title")) {
                Button("Close", systemImage: "xmark") { app.showSettings = false }
                    .labelStyle(.iconOnly).buttonStyle(CarbonIconButtonStyle()).keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 0) {
                sectionList
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(app.t("settings.\(app.settingsSection.rawValue)"))
                            .font(app.font(25, .bold)).foregroundStyle(theme.text).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                        Text(app.t("settings.desc.\(app.settingsSection.rawValue)"))
                            .font(app.font(13.5)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 22)
                        sectionContent
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 48)
                }
                .id(app.settingsSection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert(decisionTitle, isPresented: Binding(get: { app.modelDecision != nil },
                                                  set: { if !$0 { app.modelDecision = nil } }),
               presenting: app.modelDecision) { decision in
            Button(decision.removing ? "Remove" : "Roll Back", role: decision.removing ? .destructive : nil) {
                app.confirmModelDecision(decision)
            }
            Button("Cancel", role: .cancel) {}
        } message: { decision in Text(app.t(decision.removing ? "models.removeBody" : "models.confirmRestore")) }
        .background(theme.content)
        .onAppear { app.refreshInputDevices(); app.refreshStorageStats() }
        .sheet(isPresented: _app.projectedValue.showLicences) { LicencesSheet().environmentObject(app).environment(\.theme, theme) }
    }

    private var decisionTitle: String {
        guard let d = app.modelDecision else { return "" }
        return app.t(d.removing ? "models.removeTitle" : "models.restoreTitle", ["name": app.modelDisplayName(d.pack)])
    }

    private var hovered = SwiftUI.State<SettingsSection?>(initialValue: nil)

    private var sectionList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SettingsSection.allCases.filter { $0 != .recording && $0 != .subtitles }) { s in
                let selected = app.settingsSection == s
                if let heading = groupTitle(s) {
                    Text(heading).font(app.font(11, .semibold)).foregroundStyle(theme.text3)
                        .padding(.horizontal, 12).padding(.top, s == .general ? 0 : 14).padding(.bottom, 4)
                }
                Button { app.settingsSection = s } label: {
                    HStack(spacing: 9) {
                        CarbonIcon(name: s.icon, size: 15, weight: selected ? .semibold : .regular).foregroundStyle(selected ? theme.accentText : theme.text2)
                        Text(app.t(s == .editor ? "settings.editorShort" : "settings.\(s.rawValue)")).font(app.font(14, selected ? .semibold : .regular)).foregroundStyle(selected ? theme.accentText : theme.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? theme.accentSoft : hovered.wrappedValue == s ? theme.hover : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered.wrappedValue = $0 ? s : nil }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(theme.hairline).frame(width: 1) }
    }

    private func groupTitle(_ section: SettingsSection) -> String? {
        switch section {
        case .general: return "APP"
        case .transcription: return "WORKSPACE"
        case .performance: return "SYSTEM"
        case .diagnostics: return "SUPPORT"
        default: return nil
        }
    }

    @ViewBuilder private var sectionContent: some View {
        switch app.settingsSection {
        case .general: generalSection
        case .recording: recordingSection
        case .transcription:
            transcriptionSection
            sectionHeading("Recording")
            recordingSection
        case .languages: languagesSection
        case .editor:
            if app.screen == .studio, let project = app.selectedProject {
                Button {
                    app.studioTab = .subtitles
                    app.showSettings = false
                } label: {
                    HStack {
                        Image(systemName: "captions.bubble")
                        Text("Edit subtitles")
                        Spacer()
                        Text(project.name).lineLimit(1).foregroundStyle(theme.text2)
                        Image(systemName: "chevron.right")
                    }
                }
                .buttonStyle(CarbonButtonStyle(variant: .secondary, fullWidth: true))
                .padding(.bottom, 20)
            }
            editorSection
            sectionHeading("Subtitle defaults")
            subtitlesSection
        case .subtitles: subtitlesSection
        case .performance: performanceSection
        case .storage: storageSection
        case .privacy: privacySection
        case .diagnostics: diagnosticsSection
        case .about: AboutContent(embedded: true)
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).font(app.font(17, .semibold)).foregroundStyle(theme.text)
            .padding(.top, 26).padding(.bottom, 12)
    }

    private func binding<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> { app.binding(kp) }

    // MARK: General

    private var generalSection: some View {
        let start = app.settings.startScreen ?? AppState.legacyStartScreen ?? "last"
        return VStack(alignment: .leading, spacing: 12) {
            AppearanceChoices().padding(.bottom, 12)
            SettingsCard {
                HStack {
                    Text(app.t("settings.startScreen")).font(app.font(13, .medium)).foregroundStyle(theme.text)
                    Spacer()
                    Picker(app.t("settings.startScreen"), selection: Binding(get: {
                        start == "media" ? "live" : start
                    }, set: { value in app.applySettings { $0.startScreen = value.isEmpty ? "last" : value } })) {
                        Text(app.t("settings.lastWorkspace")).tag("last")
                        Text(app.t("nav.live")).tag("live")
                        Text(app.t("nav.library")).tag("library")
                        Text(app.t("settings.languages")).tag("models")
                    }
                    .labelsHidden().frame(width: 190)
                }
                .padding(.horizontal, 14).frame(height: 42)


            }
        }
    }

    // MARK: Recording

    private var recordingSection: some View {
        let options = app.languageChoices()
        let current = app.liveLanguageOption
        return VStack(alignment: .leading, spacing: 16) {
            MicrophoneAccess()
            SettingsCard {
                HStack {
                    Text(app.t("settings.inputDevice")).font(app.font(13, .medium)).foregroundStyle(theme.text)
                    Spacer(minLength: 8)
                    MicrophoneChooser()
                }
                .padding(.horizontal, 14).frame(minHeight: 52)
                RowDivider()
                HStack {
                    Text(app.t("settings.spokenLanguage")).font(app.font(13, .medium)).foregroundStyle(theme.text)
                    Spacer(minLength: 8)
                    Picker(app.t("settings.spokenLanguage"), selection: Binding(get: { current }, set: { code in
                        app.applySettings { $0.recordingLanguage = code }
                    })) {
                        ForEach(options, id: \.id) { l in Text(l.label).tag(l.id) }
                        if !options.contains(where: { $0.id == current }) {
                            Text(current.uppercased()).tag(current)
                        }
                    }.labelsHidden().frame(width: 184)
                }.padding(.horizontal, 14).frame(minHeight: 46)
                RowDivider()
                qualityRow(app.t("live.quality"), selection: Binding(
                    get: { app.settings.recordingQuality ?? app.settings.defaultQuality },
                    set: { value in app.applySettings { $0.recordingQuality = value } }
                ))
                RowDivider()
                SettingsToggleRow(title: app.t("settings.lowCpuLive"), subtitle: app.t("settings.lowCpuLiveNote"), isOn: binding(\.liveLowCpu))
            }.disabled(app.liveStatus.isActive)
            Button(app.t("settings.openSound")) {
                if let u = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(u) }
            }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
        }
    }

    private func qualityRow(_ title: String, selection: Binding<QualityMode>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(app.font(13, .medium)).foregroundStyle(theme.text)
            Spacer(minLength: 4)
            Picker(title, selection: selection) {
                ForEach(QualityMode.allCases, id: \.self) { mode in Text(app.qualityName(mode)).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 236)
        }
        .padding(.horizontal, 14).frame(minHeight: 48)
    }

    // MARK: Transcription

    private var transcriptionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                qualityRow(app.t("settings.defaultQuality"), selection: binding(\.defaultQuality))
                RowDivider()
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Language", selection: Binding(get: {
                        app.settings.autoDetectLanguage ? "auto" : app.settings.fileLanguage ?? app.mediaLanguage
                    }, set: { value in
                        app.applySettings {
                            $0.autoDetectLanguage = value == "auto"
                            $0.fileLanguage = value == "auto" ? nil : value
                            if value != "auto" { $0.lastModel = app.pickModel(forLanguage: value) }
                        }
                    })) {
                        ForEach(app.languageChoices(), id: \.id) { Text($0.label).tag($0.id) }
                    }
                    Toggle("Speaker separation", isOn: Binding(get: { app.settings.separateSpeakers ?? true },
                        set: { value in app.applySettings { $0.separateSpeakers = value } }))
                    SpeakerCountPicker(count: Binding(get: { app.settings.speakerCount ?? 0 },
                        set: { value in app.applySettings { $0.speakerCount = value } })).disabled(app.settings.separateSpeakers == false)
                    Hairline().padding(.vertical, 4)
                    Text("File queue").font(app.font(14, .semibold))
                    Stepper("Parallel file jobs · \(app.settings.parallelJobs ?? 1)", value: Binding(
                        get: { app.settings.parallelJobs ?? 1 }, set: { value in app.applySettings { $0.parallelJobs = value } }), in: 1...3)
                    Stepper("Retries per file · \(app.settings.fileRetries ?? 0)", value: Binding(
                        get: { app.settings.fileRetries ?? 0 }, set: { value in app.applySettings { $0.fileRetries = value } }), in: 0...3)
                }.padding(14)
                RowDivider()
                SettingsToggleRow(title: app.t("settings.keepSource"), subtitle: app.t("settings.keepSourceNote"), isOn: binding(\.keepSourceMedia))
            }
            Text(app.t("settings.fileHint")).font(app.font(12)).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Languages

    private var languagesSection: some View {
        let langs = app.languageChoices(includeDisabled: true).filter { $0.id != "auto" }
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                ForEach(Array(langs.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { RowDivider() }
                    HStack(spacing: 10) {
                        CarbonIcon(name: "globe", size: 13).foregroundStyle(theme.text2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.label).font(app.font(13, .medium)).foregroundStyle(theme.text)
                            Text(l.id.uppercased()).font(app.font(12)).foregroundStyle(theme.text2)
                        }
                        Spacer()
                        Toggle(l.label, isOn: Binding(get: { !app.disabledLanguages.contains(l.id) }, set: { on in
                            app.applySettings { s in
                                var disabled = s.disabledLanguages ?? []
                                if on { disabled.remove(l.id) } else { disabled.insert(l.id) }
                                s.disabledLanguages = disabled
                            }
                        })).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(theme.accent)
                            .disabled(app.enabledLanguages.count == 1 && !app.disabledLanguages.contains(l.id))
                    }
                    .padding(.horizontal, 14).frame(height: 44)
                }
            }
            PackList(setup: false)
        }
    }

    // MARK: Editor

    private var editorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorPreview().padding(.bottom, 6)
            SettingsCard {
                HStack(spacing: 12) {
                    Text(app.t("settings.textSize")).font(app.font(13, .medium)).foregroundStyle(theme.text).frame(width: 150, alignment: .leading)
                    Slider(value: binding(\.editorFontSize), in: 13...26, step: 1).accessibilityLabel(app.t("settings.textSize"))
                    Text(app.num("\(Int(app.settings.editorFontSize)) pt")).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(theme.text2).frame(width: 46, alignment: .trailing)
                }
                .padding(.horizontal, 14).frame(height: 46)
                RowDivider()
                HStack {
                    Text(app.tOr("studio.direction", "Text direction", "جهت متن"))
                        .font(app.font(13, .medium)).foregroundStyle(theme.text)
                    Spacer()
                    CarbonSegmented(options: [("Auto", app.tOr("studio.auto", "Auto", "خودکار")), ("RTL", "RTL"), ("LTR", "LTR")],
                                    selection: _app.projectedValue.writingDirection)
                }
                .padding(.horizontal, 14).frame(height: 46)
                RowDivider()
                SettingsToggleRow(title: app.t("settings.timestamps"), isOn: binding(\.showTimestamps))
                RowDivider()
                SettingsToggleRow(title: app.t("settings.markEdits"), subtitle: app.tOr("settings.markEditsNote", "Shows the untouched engine text under edited paragraphs.", "متن دست‌نخورده موتور را زیر پاراگراف‌های ویرایش‌شده نشان می‌دهد."), isOn: binding(\.markEdits))
                RowDivider()
                SettingsToggleRow(title: app.t("settings.autosave"), subtitle: app.t("settings.autosaveNote"), isOn: binding(\.autosave))

            }
        }
    }

    // MARK: Subtitles

    private var subtitlesSection: some View {
        let s = app.settings.cueSettings
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                CueControls(settings: s, offset: app.settings.subtitleOffset ?? 0) { _, cues, offset in
                    app.applySettings {
                        $0.cueSettings = cues
                        $0.subtitleOffset = offset
                    }
                }
                RowDivider()
                HStack {
                    Text(app.t("settings.defaultFormat")).font(app.font(12.5)).foregroundStyle(theme.text2)
                    Spacer()
                    Picker("", selection: binding(\.defaultExportFormat)) {
                        ForEach(ExportFormat.allCases, id: \.self) { f in Text(app.t(f.titleKey)).tag(f) }
                    }
                    .labelsHidden().frame(width: 170)
                }
                .padding(.horizontal, 14).frame(height: 42)
            }
            Text(app.tOr("settings.subtitlesNote", "New transcripts use these cue defaults. Existing projects keep their own cue settings until you reset to automatic.", "رونوشت‌های جدید از این پیش‌فرض‌ها استفاده می‌کنند. پروژه‌های موجود تنظیمات خود را تا بازنشانی خودکار نگه می‌دارند."))
                .font(app.font(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Performance

    private var performanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                HStack {
                    Text(app.t("settings.threads")).font(app.font(13, .medium)).foregroundStyle(theme.text)
                    Spacer()
                    CarbonSegmented(options: [(true, "\(app.t("settings.threadsAuto")) · \(app.num(Int(SystemInfo.performanceCores)))"), (false, app.num(1))], selection: binding(\.useThreads))
                }
                .padding(.horizontal, 14).frame(height: 46)
                RowDivider()
                SettingsToggleRow(title: app.t("settings.keepModel"), isOn: binding(\.keepModelLoaded))
                RowDivider()
                StepperRow(label: app.tOr("settings.maxLoaded", "Models kept in memory", "مدل‌های نگه‌داشته‌شده در حافظه"), value: Double(app.settings.maxLoadedModels), range: 1...3, step: 1) { v in app.applySettings { $0.maxLoadedModels = Int(v) } }
                .disabled(!app.settings.keepModelLoaded)
            }
            Text(app.t("settings.threadsNote")).font(app.font(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
            Button(app.tOr("settings.reloadEngine", "Apply thread changes now", "اعمال تغییرات رشته‌ها همین حالا")) {
                Task { await app.reloadEngineSettings() }
            }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true)).disabled(!app.canChangeModels)
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                InfoRow(label: app.t("settings.modelsSize"), value: app.num(formatSizeMB(app.storageModelsBytes)))
                RowDivider()
                InfoRow(label: app.t("settings.projectsSize"), value: app.num(formatSizeMB(app.storageProjectsBytes)))
                RowDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.t("settings.libraryLocation")).font(app.font(12.5)).foregroundStyle(theme.text2)
                    Text(AppPaths.supportDir.path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(theme.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
            }
            FlowLayout(spacing: 8) {
                Button("Show Media") { NSWorkspace.shared.open(AppPaths.mediaDir) }
                Button("Show Models") { NSWorkspace.shared.open(AppPaths.modelsDir) }
                Button(app.t("settings.showFolder")) { NSWorkspace.shared.open(AppPaths.supportDir) }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                Button(app.t("settings.exportAll")) { app.exportAllProjects() }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true)).disabled(app.projects.isEmpty)
                Button(app.t("settings.clearCache")) { app.clearCaches() }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true)).disabled(!app.canChangeModels)
            }
            Text(app.t("settings.clearCacheNote")).font(app.font(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { app.refreshStorageStats() }
    }

    // MARK: Privacy

    private var privacySection: some View {
        VStack(spacing: 12) {
            privacyCard("lock.shield", color: theme.green, fill: theme.greenSoft,
                        title: "settings.privacyTitle", body: "settings.privacyBody", note: "settings.recoveryNote")
            privacyCard("network", color: theme.accentText, fill: theme.accentSoft,
                        title: "settings.networkTitle", body: "settings.networkBody", note: "settings.networkHosts")
        }
    }

    private func privacyCard(_ icon: String, color: Color, fill: Color,
                             title: String, body: String, note: String) -> some View {
        CarbonCard(padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                CarbonIcon(name: icon, size: 17)
                    .foregroundStyle(color)
                    .frame(width: 38, height: 38)
                    .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.t(title)).font(app.font(14, .semibold)).foregroundStyle(theme.text)
                    Text(app.t(body)).font(app.font(12.5)).foregroundStyle(theme.text2)
                    Text(app.t(note)).font(app.font(12)).foregroundStyle(theme.text2).padding(.top, 4)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                InfoRow(label: app.t("settings.engine"), value: app.t("settings.engineVal"))
                RowDivider()
                InfoRow(label: app.t("settings.runtime"), value: "SwiftUI + AppKit · arm64")
                RowDivider()
                InfoRow(label: app.t("settings.systemVersion"), value: "macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.patchVersion) · \(SystemInfo.machine)")
                RowDivider()
                InfoRow(label: app.t("models.installed"), value: app.num(app.installedModels.count))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(app.diagnosticReport.isEmpty ? "…" : app.diagnosticReport)
                    .font(.system(size: 11.5, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .foregroundStyle(theme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.hairline, lineWidth: 1))
            FlowLayout(spacing: 8) {
                Button(app.t("settings.copyReport")) { app.copyDiagnostics() }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                Button(app.t("settings.exportDiag")) { app.exportDiagnostics() }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                Button(app.t("models.checkUpdates")) { app.checkModelUpdates() }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true)).disabled(app.checkingUpdates || app.modelsInTransition)
            }
            Text(app.t("settings.diagNote")).font(app.font(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { Task { await app.refreshDiagnostics() } }
    }
}

// MARK: - About content (shared by Settings and About sheet)

struct AboutContent: View {
    var embedded: Bool = false
    private var _app = SwiftUI.EnvironmentObject<AppState>()
    private var app: AppState { _app.wrappedValue }
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 8) {
                AppLogo(size: embedded ? 64 : 84)
                Text("\(app.t("app.name")) \(app.t("app.edition"))").font(app.font(18, .semibold)).foregroundStyle(theme.text)
                Text("\(app.t("settings.versionVal")) · \(app.settings.uiLanguage == .fa ? "ساخت ۱" : "Build \(AppInfo.build)")").font(app.font(12)).foregroundStyle(theme.text2)
                Text(app.t("settings.appTagline")).font(app.font(12)).foregroundStyle(theme.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)

            CarbonCard(padding: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.t("settings.developer")).font(app.font(11, .semibold)).foregroundStyle(theme.text3)
                    Text(AppInfo.developer).font(app.font(14, .semibold)).foregroundStyle(theme.text)
                    Text(app.t("settings.role")).font(app.font(12)).foregroundStyle(theme.text2).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            CarbonCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.t("settings.credits")).font(app.font(11, .semibold)).foregroundStyle(theme.text3)
                    Text(app.t("settings.creditsBody")).font(app.font(12)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
                    CreditRow(name: app.t("settings.engineLicence"), licence: "GPL-3.0-or-later")
                    CreditRow(name: "FFmpeg 9.1", licence: "LGPL-2.1-or-later")
                    CreditRow(name: app.t("settings.mitLicence"), licence: "MIT")
                    CreditRow(name: app.t("settings.fontLicence"), licence: "OFL-1.1")
                    FlowLayout(spacing: 10) {
                        Link("github.com/dkaraush/tinyasr", destination: URL(string: AppInfo.upstreamRepo)!)
                        Link("huggingface.co/\(AppInfo.hfRepo)", destination: URL(string: "https://huggingface.co/\(AppInfo.hfRepo)")!)
                    }
                    .font(app.font(11.5)).foregroundStyle(theme.accentText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            CarbonCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.t("settings.licence")).font(app.font(11, .semibold)).foregroundStyle(theme.text3)
                    Text(app.t("settings.licenceBody")).font(app.font(12)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
                    CreditRow(name: app.t("settings.licence"), licence: "GPL-3.0-or-later")
                    Button {
                        // Both sheets use the same parent window. Release it first.
                        if !embedded { app.showAbout = false }
                        app.showLicences = true
                    } label: {
                        HStack(spacing: 6) { CarbonIcon(name: "doc.text", size: 12); Text(app.t("settings.viewLicences")) }
                    }.buttonStyle(CarbonButtonStyle(variant: .secondary, compact: true))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            CarbonCard(padding: 0) {
                VStack(spacing: 0) {
                    Text(app.t("settings.techDetails")).font(app.font(11, .semibold)).foregroundStyle(theme.text3).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
                    InfoRow(label: app.t("settings.version"), value: AppInfo.version)
                    RowDivider()
                    InfoRow(label: app.t("settings.buildRow"), value: AppInfo.build)
                    RowDivider()
                    InfoRow(label: app.t("settings.engine"), value: "TinyASR · API \(Int(tinyASRLibraryVersion())) · native arm64")
                    RowDivider()
                    InfoRow(label: app.t("settings.minimumSystem"), value: "\(AppInfo.minimumSystem)+ · arm64")
                    RowDivider()
                    InfoRow(label: app.t("settings.sourceCode"), value: AppInfo.upstreamRepo.replacingOccurrences(of: "https://", with: ""))
                }
            }
        }
    }
}

private struct CreditRow: View {
    let name: String
    let licence: String
    private var _theme = SwiftUI.Environment(\.theme)
    private var theme: Theme { _theme.wrappedValue }
    var body: some View {
        HStack {
            Text(name).font(.system(size: 12)).foregroundStyle(theme.text2)
            Spacer()
            Text(licence).font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.text3)
        }
    }
}

extension AppState {
    func reloadEngineSettings() async {
        // Applies thread/memory changes by reloading the packs that are already resident.
        guard canChangeModels else { return }
        reloadingModels = true
        defer { reloadingModels = false }
        let ids = engine.loadedModelIDs()
        await engine.unloadAll()
        do {
            if settings.keepModelLoaded { for id in ids { _ = try await engine.loadModel(id) } }
            showToast(t("studio.saved"))
        } catch { errorMessage = error.localizedDescription }
        engineLoaded = engine.loadedModelIDs()
        await refreshDiagnostics()
    }
    func exportAllProjects() {
        let panel = NSOpenPanel()
        panel.title = t("settings.exportAll")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = t("common.export")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        do {
            try AppPaths.ensure()
            for p in projects {
                var o = exportOptions(format: .json); o.includeWords = true; o.original = false
                let json = Exporters.render(p, o)
                try json.write(to: dir.appendingPathComponent(Exporters.defaultBaseName(p) + ".json"), atomically: true, encoding: .utf8)
                var s = ExportOptions(); s.format = .srt; s.original = false
                try Exporters.render(p, s).write(to: dir.appendingPathComponent(Exporters.defaultBaseName(p) + ".srt"), atomically: true, encoding: .utf8)
            }
            showToast(tOr("settings.exportAllDone", "Exported \(projects.count) projects", "\(projects.count) پروژه صادر شد"))
        } catch { errorMessage = error.localizedDescription }
    }
}
