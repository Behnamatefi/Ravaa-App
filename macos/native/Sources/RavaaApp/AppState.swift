// Application state: navigation, settings, projects, media queue, live recording and model management.
import SwiftUI
import AppKit
import AVFoundation
import RavaaKit
import UniformTypeIdentifiers

enum Screen: String, CaseIterable, Identifiable {
    case live, media, studio, library, models, settings
    var id: String { rawValue }
    var navKey: String { "nav.\(rawValue)" }
    var icon: String {
        switch self {
        case .live: return "mic"
        case .media: return "play.rectangle.on.rectangle"
        case .studio: return "text.alignleft"
        case .library: return "books.vertical"
        case .models: return "square.stack.3d.up"
        case .settings: return "gearshape"
        }
    }
    var sectionKey: String {
        switch self {
        case .live, .media: return "nav.create"
        case .studio, .library: return "nav.organize"
        case .models, .settings: return "nav.manage"
        }
    }
}

enum LiveStatus: String {
    case ready, starting, listening, paused, processing, completed, denied, nosignal, error
    var isActive: Bool { self == .starting || self == .listening || self == .paused || self == .processing }
    var key: String {
        switch self {
        case .ready: return "live.ready"; case .starting: return "live.starting"; case .listening: return "live.listening"
        case .paused: return "live.paused"; case .processing: return "live.processing"; case .completed: return "live.completed"
        case .denied: return "live.denied"; case .nosignal: return "live.nosignal"; case .error: return "live.error"
        }
    }
}

enum JobStatus: String {
    case queued, choosing, decoding, detecting, transcribing, done, failed, cancelled
    var key: String { "media.\(rawValue)" }
    var isActive: Bool { self == .decoding || self == .detecting || self == .transcribing }
}

struct MediaJob: Identifiable {
    var id = UUID()
    var name: String
    var url: URL
    var kind: ProjectKind
    var container: String
    var size: Int64 = 0
    var duration: Double? = nil
    var status: JobStatus = .queued
    var progress: Double = 0
    var rtf: Double = 0
    var eta: Double = 0
    var detail: String = ""
    var error: String? = nil
    var audioError: AudioError?
    var displayError: String? { audioError?.errorDescription ?? error }
    var projectID: String? = nil
    var words: Int = 0
    var streams: [AudioStreamInfo] = []
    var selectedStreamID: Int? = nil
    var modelId: String = ""
    var language: String? = nil
    var usedFFmpeg: Bool = false
    var keepSource = true
    var cues = CueSettings()
    var preferred: [String] = []
    var speakerCount = 0
    var parseSpeakers = true
    var offset = 0.0
    var retries = 0
    var pinned: [String: String] = [:]
    var previous: Project?
    var customTitle: String?
    var quality: QualityMode = .accurate
    var autoDetect = true
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

@MainActor
final class AppState: ObservableObject {
    // MARK: Published state
    @Published var settings: AppSettings
    @Published var screen: Screen = .live
    @Published var selectedJobID: UUID?
    @Published var unreadProjects = Set<String>() {
        didSet {
            uiState.unreadProjects = unreadProjects
            UIStateStore.save(uiState)
        }
    }
    struct Destination: Equatable {
        let screen: Screen
        let project: String?
        let job: UUID?
    }
    @Published private(set) var backHistory: [Destination] = []
    @Published private(set) var forwardHistory: [Destination] = []
    private var currentDestination: Destination {
        Destination(screen: screen, project: screen == .studio ? selectedProjectID : nil,
                    job: screen == .media ? selectedJobID : nil)
    }
    private var navigating = false

    func navigate(back: Bool) {
        guard flushSave() else { return }
        let current = currentDestination
        guard let next = back ? backHistory.popLast() : forwardHistory.popLast() else { return }
        if back { forwardHistory.append(current) } else { backHistory.append(current) }
        navigating = true
        defer { navigating = false }
        if let id = next.project, projects.contains(where: { $0.id == id }) { openProject(id) }
        else if let id = next.job, jobs.contains(where: { $0.id == id }) { showJob(id) }
        else { go(next.screen == .studio ? .library : next.screen) }
    }

    func showJob(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if job.status == .done, job.projectID != nil { openJobTranscript(id); return }
        go(.media, job: id)
    }
    @Published var sidebarCollapsed: Bool = false
    @Published var toast: ToastMessage?
    @Published var errorMessage: String?

    @Published var projects: [Project] = []
    @Published var selectedProjectID: String? {
        didSet {
            if oldValue != selectedProjectID {
                windowUndoManager?.removeAllActions(withTarget: self)
                lastUndoKey = nil
            }
        }
    }
    enum EditorSaveState { case saved, saving, dirty, error }
    @Published private(set) var saveState: EditorSaveState = .saved
    @Published var exportFormat: ExportFormat = .srt
    @Published var exportTimestamps = false
    @Published var exportSpeakers = false
    @Published var exportOriginal = false
    @Published var exportWords = false
    @Published var exportNormalizePersian = false
    @Published var studioTab: StudioTab = .transcript
    @Published var findOpen = false
    @Published var findText = ""
    @Published var replaceText = ""

    @Published var jobs: [MediaJob] = []
    @Published var queueProcessing = false
    @Published var mediaLanguageOverride: String?
    @Published var mediaQualityOverride: QualityMode?

    var mediaLanguage: String {
        if let code = mediaLanguageOverride { return disabledLanguages.contains(code) ? "auto" : code }
        if settings.autoDetectLanguage { return "auto" }
        if let code = settings.fileLanguage { return disabledLanguages.contains(code) ? "auto" : code }
        let code = Catalog.shared.model(settings.lastModel)?.langs.first?.code ?? "fa"
        return disabledLanguages.contains(code) ? "auto" : code
    }
    var mediaQuality: QualityMode { mediaQualityOverride ?? settings.defaultQuality }

    @Published var liveStatus: LiveStatus = .ready {
        didSet { playback.blocked = liveStatus.isActive }
    }
    @Published var speakerCount = 0
    @Published var writingDirection = "Auto"
    private(set) var liveParagraphs: [String] = []
    @Published var liveCommitted: [AsrWord] = [] {
        didSet {
            if oldValue != liveCommitted {
                liveParagraphs = segmentsFromWords(liveCommitted).map(\.text)
            }
        }
    }
    @Published var livePartial: [AsrWord] = []
    let liveClock = RecordingClock()
    let liveSignal = RecordingSignal()
    var liveElapsed: Double {
        get { liveClock.elapsed }
        set { liveClock.elapsed = newValue }
    }
    @Published var liveError: String? = nil
    @Published var liveLanguageOption: String = "fa"
    @Published var liveQuality: QualityMode = .accurate
    @Published var liveSavedProjectID: String? = nil
    @Published var liveDetectedLanguage: String? = nil
    var liveWaveform: WaveformSnapshot {
        get { liveSignal.snapshot }
        set { liveSignal.snapshot = newValue }
    }
    #if RAVAA_COMPARISON
    @Published var waveformStyle: WaveformStyle = .ravaa
    #else
    let waveformStyle = WaveformStyle.ravaa
    #endif
    @Published var inputDevices: [AudioInputDevice] = []

    @Published var installedModels: [InstalledModel] = []
    @Published var updateCache: UpdateCache? = nil
    @Published var selectedModelID: String?
    @Published var offlineModelID: String?
    @Published var modelDecision: ModelDecision?
    @Published var modelSearch = ""
    @Published var checkingUpdates = false
    @Published var installingModelID: String?
    @Published var installStage = ""
    @Published var installFraction: Double = 0
    @Published var verifyingIDs: Set<String> = []
    @Published var verifications: [String: ModelStore.Verification] = [:]
    @Published var storageModelsBytes: Int64 = 0
    @Published var storageProjectsBytes: Int64 = 0
    @Published var modelsProvisioning = true
    @Published var workspaceReady = false
    @Published var verifiedPacks = Set<String>()
    @Published var transfers: [String: PackTransfer] = [:]
    @Published var installationTasks: [String: Task<Void, Never>] = [:]
    var pendingImports: [URL] = []
    var updateTask: Task<Void, Never>?
    var automaticCheck = false
    var advancingSetup = false
    @Published var reloadingModels = false
    @Published var diagnosticReport = ""
    @Published var engineLoaded: [String] = []

    @Published var settingsSection: SettingsSection = .general
    @Published var showSettings = false
    @Published var showSearch = false
    @Published var unreadFirst = false

    var sidebarProjects: [Project] {
        let visible = projects.filter { p in !jobs.contains { $0.projectID == p.id && $0.status.isActive } }
        guard unreadFirst else { return visible }
        return visible.filter { unreadProjects.contains($0.id) } + visible.filter { !unreadProjects.contains($0.id) }
    }
    @Published var showAbout = false
    @Published var showLicences = false
    @Published var focusMode = false
    @Published var libraryQuery = ""
    @Published private(set) var chatGroups: [ChatGroup] = []
    @Published private(set) var chatMembership: [String: String] = [:]
    @Published var libraryGroupID: String?
    @Published var showNewGroup = false
    @Published var newGroupName = ""
    @Published var editingGroup: ChatGroup?
    @Published var deletingGroup: ChatGroup?
    @Published var collapsedGroups: Set<String> = [] {
        didSet {
            uiState.collapsedGroups = collapsedGroups
            UIStateStore.save(uiState)
        }
    }
    @Published var libraryKinds = Set(ProjectKind.allCases)
    @Published var librarySort: LibrarySort = .recent
    @Published var libraryDeleteTarget: String? = nil
    @Published var exportSheet = false
    @Published var importPanelRequested = false
    @Published var modelImportRequested = false
    @Published var selectedSegmentID: String? = nil {
        didSet {
            if let id = selectedProjectID { UserDefaults.standard.set(selectedSegmentID, forKey: "turn." + id) }
        }
    }
    @Published var selectedSegmentIDs: Set<String> = []
    @Published var transcriptView: TranscriptViewMode = .edited
    @Published var sidebarWidth: CGFloat = 260
    @Published var lastCopiedKind: String? = nil
    @Published var inspectorVisible: Bool = true
    @Published var inspectorPopoverVisible: Bool = false
    /// Bumped whenever an undoable transcript edit is registered or replayed so menu/button enablement refreshes.
    @Published var undoRevision: Int = 0

    let engine = AsrEngine.shared
    let speakerCoordinator = SpeakerCoordinator()
    @Published var speakerProgress: [String: Double] = [:]
    var speakerTokens: [String: CancelToken] = [:]
    let store = ModelStore.shared
    let projectStore = ProjectStore.shared
    let capture = MicrophoneCapture()
    let playback = StudioPlayback()
    private var uiState: PersistedUIState
    private var lastScreenForUI: Screen

    var take = LiveTakeSession()
    @Published var liveSaving = false
    @Published var liveStorageError: String?
    @Published var pendingTakeAction: TakeAction?

    @Published var recoveries: [InterruptedRecording] = []
    @Published var showRecovery = false
    @Published var postponedRecovery = false
    @Published var recoveryWork: RecoveryWork?
    @Published var recoveryNotice: String?
    @Published var recoveryError: String?
    @Published var recoveryToken: CancelToken?
    var scanningRecovery = false

    // Undo internals: snapshots are registered on the window's native UndoManager so Edit › Undo works.
    private var lastUndoKey: String?
    private var lastUndoTime: Date = .distantPast
    private var isReplayingUndo = false

    // Queue internals
    private var fileTasks: [UUID: Task<Void, Never>] = [:]
    private var decodeTokens: [UUID: CancelToken] = [:]
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    // MARK: Init

    static var legacyStartScreen: String? {
        AppPaths.isIsolated ? nil : UserDefaults.standard.string(forKey: "ravaa.startScreen")
    }

    init() {
        FontRegistrar.register()
        var loaded = SettingsStore.shared.current
        loaded.uiLanguage = .en
        settings = loaded
        speakerCount = min(10, max(0, loaded.speakerCount ?? 0))
        L10n.shared.setLanguage(loaded.uiLanguage)
        uiState = UIStateStore.load()
        unreadProjects = uiState.unreadProjects ?? []
        collapsedGroups = uiState.collapsedGroups ?? []
        sidebarCollapsed = uiState.sidebarCollapsed
        sidebarWidth = CGFloat(min(320, max(180, uiState.sidebarWidth ?? 260)))
        inputDevices = AudioInputDevices.list()
        exportFormat = loaded.defaultExportFormat
        exportTimestamps = loaded.exportTimestamps
        exportSpeakers = loaded.exportSpeakers
        exportOriginal = loaded.exportOriginal
        exportWords = loaded.exportWords
        exportNormalizePersian = loaded.normalizePersianDisplay
        let startPref = loaded.startScreen ?? Self.legacyStartScreen
        lastScreenForUI = startPref.flatMap(Screen.init(rawValue:)) ?? Screen(rawValue: uiState.lastScreen) ?? .live
        if lastScreenForUI == .studio { lastScreenForUI = .library }
        if lastScreenForUI == .media { lastScreenForUI = .live }
        if lastScreenForUI == .settings { lastScreenForUI = .live }
        screen = lastScreenForUI
        selectedProjectID = uiState.selectedProjectId
        liveQuality = loaded.recordingQuality ?? loaded.defaultQuality
        liveLanguageOption = loaded.recordingLanguage ?? mediaLanguage
        applyAppearance()
        refreshProjects()
        refreshModels()
        if selectedProjectID == nil { selectedProjectID = projects.first?.id }
        if screen == .studio && selectedProjectID == nil { screen = .live }
        if let id = selectedProjectID, let turn = UserDefaults.standard.string(forKey: "turn." + id),
           selectedProject?.segments.contains(where: { $0.id == turn }) == true {
            selectedSegmentID = turn
            selectedSegmentIDs = [turn]
        }
        Task { [weak self] in
            guard let self = self else { return }
            self.verifiedPacks = await Task.detached { Starter.verified() }.value
            self.refreshModels()
            self.modelsProvisioning = false
            if self.setupStep >= 2 && !self.requiredReady {
                self.applySettings { $0.setupStep = 1 }
            }
            if self.setupStep == 3 { self.enterWorkspace() }
            await self.refreshDiagnostics()
        }
    }

    // MARK: Localisation & appearance helpers

    func t(_ key: String, _ args: [String: String] = [:]) -> String {
        L10n.shared.format(key, args, settings.uiLanguage)
    }
    func t(_ key: String) -> String { L10n.shared.string(key, settings.uiLanguage) }
    var isRTL: Bool { settings.uiLanguage.isRTL }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { AppFont.font(for: settings.uiLanguage, size: size, weight: weight) }
    func num(_ value: Int) -> String { num(String(value)) }
    func num(_ text: String) -> String { text }
    func qualityName(_ q: QualityMode) -> String { t("quality.\(q.rawValue)") }
    func kindName(_ k: ProjectKind) -> String { t("common.\(k.rawValue)") }

    func applyAppearance() {
        switch settings.theme {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func binding<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: kp] }, set: { v in self.applySettings { $0[keyPath: kp] = v } })
    }

    func applySettings(_ mutate: (inout AppSettings) -> Void) {
        var s = settings
        mutate(&s)
        if let disabled = s.disabledLanguages {
            if disabled.contains(s.fileLanguage ?? "") { s.autoDetectLanguage = true; s.fileLanguage = nil }
            if disabled.contains(s.recordingLanguage ?? "") { s.recordingLanguage = "auto" }
            if disabled.contains(mediaLanguageOverride ?? "") { mediaLanguageOverride = "auto" }
            if disabled.contains(liveLanguageOption) && !liveStatus.isActive { liveLanguageOption = "auto" }
        }
        s.uiLanguage = .en
        s.maxChars = min(80, max(16, s.maxChars))
        s.maxDuration = min(12, max(2, s.maxDuration))
        s.cueHold = min(1.5, max(0, s.cueHold))
        s.subtitleOffset = min(60, max(-60, s.subtitleOffset ?? 0))
        let trim = s.keepModelLoaded != settings.keepModelLoaded || s.maxLoadedModels != settings.maxLoadedModels
        if !liveStatus.isActive {
            if s.recordingQuality != settings.recordingQuality || (s.recordingQuality == nil && s.defaultQuality != settings.defaultQuality) {
                liveQuality = s.recordingQuality ?? s.defaultQuality
            }
            if s.recordingLanguage != settings.recordingLanguage { liveLanguageOption = s.recordingLanguage ?? "auto" }
        }
        if s.defaultExportFormat != settings.defaultExportFormat { exportFormat = s.defaultExportFormat }
        if s.defaultQuality != settings.defaultQuality { mediaQualityOverride = nil }
        if s.speakerCount != settings.speakerCount { speakerCount = min(10, max(0, s.speakerCount ?? 0)) }
        if s.fileLanguage != settings.fileLanguage || s.lastModel != settings.lastModel || s.autoDetectLanguage != settings.autoDetectLanguage { mediaLanguageOverride = nil }
        let changedAutosave = settings.autosave != s.autosave
        settings = s
        if changedAutosave, saveState == .dirty || saveState == .saving { scheduleSave() }
        SettingsStore.shared.replace(s)
        if trim { Task { engineLoaded = await engine.trimIdleModels() } }
        L10n.shared.setLanguage(s.uiLanguage)
        applyAppearance()
    }

    func showToast(_ text: String) {
        toast = ToastMessage(text: text)
        toastTask?.cancel()
        let id = toast?.id
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled, self?.toast?.id == id { self?.toast = nil }
        }
    }

    func go(_ target: Screen, job: UUID? = nil, previous: Destination? = nil) {
        guard workspaceReady else { return }
        if target == .media && jobs.isEmpty {
            go(.live, previous: previous)
            return
        }
        if target == .settings || target == .models {
            if target == .models { settingsSection = .languages }
            else if screen == .studio { settingsSection = .editor }
            showSearch = false
            showSettings = true
            return
        }
        showSettings = false
        if screen == .studio && target != .studio {
            guard flushSave() else { return }
            focusMode = false
        }
        if target == .studio, playback.projectID != selectedProjectID { playback.prepare(selectedProject) }
        if target == .live, let project = liveProject, playback.projectID != project.id {
            if let journal = take.input?.journal {
                playback.prepareTake(project, source: journal.source(through: take.count), graph: liveWaveform)
            } else { playback.prepare(project) }
        }
        let before = previous ?? currentDestination
        if target == .media { selectedJobID = job ?? jobs.last?.id }
        screen = target
        if !navigating && before != currentDestination {
            backHistory.append(before)
            forwardHistory.removeAll()
        }
        lastScreenForUI = target
        uiState.lastScreen = target.rawValue
        uiState.sidebarCollapsed = sidebarCollapsed
        uiState.selectedProjectId = selectedProjectID
        UIStateStore.save(uiState)
        if target == .library { refreshProjects() }

    }

    /// Respect the system-wide Reduce Motion accessibility preference.
    var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func toggleSidebar() {
        if reduceMotion { sidebarCollapsed.toggle() }
        else { withAnimation(.easeInOut(duration: 0.18)) { sidebarCollapsed.toggle() } }
        uiState.sidebarCollapsed = sidebarCollapsed
        uiState.sidebarWidth = Double(sidebarWidth)
        UIStateStore.save(uiState)
    }

    func setSidebarWidth(_ width: CGFloat, persist: Bool = false) {
        sidebarWidth = min(320, max(180, width.rounded()))
        if persist {
            uiState.sidebarWidth = Double(sidebarWidth)
            UIStateStore.save(uiState)
        }
    }

    // MARK: Input devices

    var selectedInputUID: String? {
        get { settings.inputDeviceUID }
    }

    var selectedInputDevice: AudioInputDevice? {
        if let uid = settings.inputDeviceUID, !uid.isEmpty { return inputDevices.first { $0.uid == uid } }
        return inputDevices.first { $0.isDefault }
    }

    var inputDeviceLabel: String {
        if let d = selectedInputDevice { return d.name }
        if let uid = settings.inputDeviceUID, !uid.isEmpty { return tOr("live.inputUnavailable", "Selected input unavailable", "ورودی انتخاب‌شده در دسترس نیست") }
        return t("live.inputDefault")
    }

    func refreshInputDevices() {
        inputDevices = AudioInputDevices.list()
    }

    func selectInputDevice(_ uid: String) {
        applySettings { $0.inputDeviceUID = uid.isEmpty ? nil : uid }
        refreshInputDevices()
    }

    // MARK: Projects

    var selectedProject: Project? {
        guard let id = selectedProjectID else { return nil }
        return projects.first { $0.id == id }
    }

    func refreshProjects() {
        // A background import or recording may finish during an unsaved edit.
        // Merge that edit back into the list without forcing a manual save.
        do {
            var refreshed = try projectStore.all()
            let grouping = try projectStore.chatGroups()
            chatGroups = grouping.groups
            chatMembership = grouping.membership
            if saveState != .saved, let pending = selectedProject {
                if let index = refreshed.firstIndex(where: { $0.id == pending.id }) {
                    refreshed[index] = pending
                } else {
                    refreshed.insert(pending, at: 0)
                }
            }
            projects = refreshed
        } catch { errorMessage = error.localizedDescription }
        if let id = selectedProjectID, !projects.contains(where: { $0.id == id }) { selectedProjectID = nil }
    }

    func editGroup(_ group: ChatGroup) {
        newGroupName = group.name
        editingGroup = group
        showNewGroup = true
    }

    func createChatGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            if let editingGroup {
                try projectStore.renameChatGroup(editingGroup.id, name: name)
                chatGroups = try projectStore.chatGroups().groups
                self.editingGroup = nil
                newGroupName = ""
                return
            }
            let group = try projectStore.createChatGroup(name: name)
            chatGroups.append(group)
            if screen == .library { libraryGroupID = nil; libraryQuery = "" }
            newGroupName = ""
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteGroup(_ group: ChatGroup, includingChats: Bool) {
        let chats = projects.filter { chatMembership[$0.id] == group.id }
        if includingChats && !canDelete(chats) { return }
        do {
            try projectStore.deleteChatGroup(group.id, includingChats: includingChats)
            if libraryGroupID == group.id { libraryGroupID = nil }
            collapsedGroups.remove(group.id)
            if includingChats { cleanDeletedChats(chats) }
            refreshProjects()
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func moveChat(_ id: String, to groupID: String?) -> Bool {
        guard projects.contains(where: { $0.id == id }),
              groupID == nil || chatGroups.contains(where: { $0.id == groupID }) else { return false }
        do {
            try projectStore.moveChat(id, to: groupID)
            chatMembership[id] = groupID
            if let groupID { collapsedGroups.remove(groupID) }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func openProject(_ id: String) {
        guard flushSave(), projects.contains(where: { $0.id == id }) else { return }
        let previous = currentDestination
        unreadProjects.remove(id)
        if let group = chatMembership[id] { collapsedGroups.remove(group) }
        selectedProjectID = id
        let last = UserDefaults.standard.string(forKey: "turn." + id)
        selectedSegmentID = selectedProject?.segments.first { $0.id == last }?.id
        selectedSegmentIDs = Set([selectedSegmentID].compactMap { $0 })
        transcriptView = .edited
        studioTab = .transcript
        findOpen = false
        uiState.selectedProjectId = id
        go(.studio, previous: previous)
    }

    /// Applies an edit to the selected project. Passing `undoKey` registers a coalesced snapshot on the
    /// window's native UndoManager; continuous text typing leaves undo to the focused NSTextView.
    func updateSelectedProject(debounce: Bool = true, undoKey: String? = nil, actionName: String? = nil, _ mutate: (inout Project) -> Void) {
        guard let id = selectedProjectID, let idx = projects.firstIndex(where: { $0.id == id }) else { return }
        let before = projects[idx]
        var p = projects[idx]
        mutate(&p)
        if p.cueSettings != before.cueSettings, let cues = before.cues, cues.contains(where: { $0.automatic == true }) {
            // Legacy custom lists have no provenance. Only regenerate runs known to be automatic.
            var updated: [Cue] = []
            var index = 0
            while index < cues.count {
                guard cues[index].automatic == true else {
                    updated.append(cues[index])
                    index += 1
                    continue
                }
                let first = index
                let start = cues[index].start
                repeat { index += 1 } while index < cues.count && cues[index].automatic == true
                let end = cues[index - 1].end
                let rows = p.segments.compactMap { row -> Segment? in
                    var copy = row
                    copy.words = row.words.filter { $0.start >= start && $0.start < end }
                    return copy.words.isEmpty ? nil : copy
                }
                let fresh = Subtitles.buildCues(rows, settings: p.cueSettings)
                for var cue in fresh {
                    cue.automatic = true
                    cue.end = min(end, cue.end)
                    updated.append(cue)
                }
                if fresh.isEmpty { updated.append(contentsOf: cues[first..<index]) }
            }
            p.cues = updated
        }
        guard p != before else { return }
        p.updatedAt = Date()
        if p.snippet.isEmpty { p.snippet = makeSnippet(p.segments) }
        projects[idx] = p
        if let key = undoKey { registerUndo(previous: before, key: key, actionName: actionName ?? t("studio.undoEdit")) }
        scheduleSave(debounce: debounce)
    }

    // Keep edits on the hosting document window even when a popover, the
    // comparison window or another application is temporarily key.
    weak var documentWindow: NSWindow?
    private var windowUndoManager: UndoManager? {
        if screen == .studio, let documentWindow { return documentWindow.undoManager }
        return NSApp?.keyWindow?.undoManager ?? NSApp?.mainWindow?.undoManager ?? documentWindow?.undoManager
    }

    private func registerUndo(previous: Project, key: String, actionName: String) {
        guard !isReplayingUndo, let um = windowUndoManager else { return }
        let now = Date()
        if lastUndoKey == key, now.timeIntervalSince(lastUndoTime) < 1.2, !um.isUndoing, !um.isRedoing {
            lastUndoTime = now
            return
        }
        lastUndoKey = key
        lastUndoTime = now
        um.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restoreProjectSnapshot(previous, actionName: actionName) }
        }
        um.setActionName(actionName)
        undoRevision &+= 1
    }

    /// Restores a project snapshot during undo or redo, registering the inverse action.
    func restoreProjectSnapshot(_ snapshot: Project, actionName: String) {
        guard selectedProjectID == snapshot.id, let idx = projects.firstIndex(where: { $0.id == snapshot.id }) else { return }
        let current = projects[idx]
        if let um = windowUndoManager {
            isReplayingUndo = true
            um.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated { target.restoreProjectSnapshot(current, actionName: actionName) }
            }
            um.setActionName(actionName)
            isReplayingUndo = false
        }
        var restored = snapshot
        restored.updatedAt = Date()
        projects[idx] = restored
        selectedSegmentIDs = selectedSegmentIDs.intersection(Set(snapshot.segments.map { $0.id }))
        if let sel = selectedSegmentID, !restored.segments.contains(where: { $0.id == sel }) {
            selectedSegmentID = selectedSegmentIDs.first
        }
        lastUndoKey = nil
        undoRevision &+= 1
        scheduleSave(debounce: false)
    }

    var canUndoTranscript: Bool { windowUndoManager?.canUndo ?? false }
    var canRedoTranscript: Bool { windowUndoManager?.canRedo ?? false }

    func undoTranscript() {
        guard let um = windowUndoManager, um.canUndo else { return }
        lastUndoKey = nil
        um.undo()
        undoRevision &+= 1
    }
    func redoTranscript() {
        guard let um = windowUndoManager, um.canRedo else { return }
        lastUndoKey = nil
        um.redo()
        undoRevision &+= 1
    }

    private func scheduleSave(debounce: Bool = true) {
        saveTask?.cancel()
        saveState = .dirty
        guard settings.autosave else { return }
        guard debounce else { saveSelectedProject(); return }
        saveState = .saving
        let id = selectedProjectID
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            if self?.selectedProjectID == id { self?.saveSelectedProject() }
        }
    }

    private func saveSelectedProject() {
        guard let p = selectedProject else { return }
        do {
            try projectStore.save(p)
            saveState = .saved
        } catch {
            errorMessage = error.localizedDescription
            saveState = .error
        }
    }

    @discardableResult
    func flushSave() -> Bool {
        saveTask?.cancel()
        if saveState != .saved { saveSelectedProject() }
        return saveState == .saved
    }

    func renameHistoryItem(_ id: String, title: String) {
        if let jobID = UUID(uuidString: id), let job = jobs.first(where: { $0.id == jobID }) {
            updateJob(jobID) { $0.customTitle = title }
            if !job.status.isActive, let projectID = job.projectID {
                renameProject(projectID, title: title)
            }
            return
        }
        renameProject(id, title: title)
    }

    private func renameProject(_ id: String, title: String) {
        guard let index = projects.firstIndex(where: { $0.id == id }), projects[index].name != title else { return }
        if selectedProjectID == id {
            updateSelectedProject(debounce: false, undoKey: "title-\(id)", actionName: "Rename") { $0.name = title }
        } else {
            var project = projects[index]
            project.name = title
            project.updatedAt = Date()
            do {
                try projectStore.save(project)
                projects[index] = project
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func duplicateProject(_ id: String) {
        guard let p = try? projectStore.load(id) else { return }
        var copy = p
        copy.id = "prj-" + UUID().uuidString.lowercased()
        copy.speakers?.revisionRoot = nil
        copy.name = p.name + t("library.duplicateSuffix")
        copy.createdAt = Date(); copy.updatedAt = Date()
        copy.segments = p.segments.map { var s = $0; s.id = "seg-" + UUID().uuidString.lowercased(); return s }
        if let cues = p.cues { copy.cues = cues.map { var c = $0; c.id = "cue-" + UUID().uuidString.lowercased(); return c } }
        do { try projectStore.save(copy); refreshProjects(); showToast(t("studio.saved")) } catch { errorMessage = error.localizedDescription }
    }

    private func canDelete(_ chats: [Project]) -> Bool {
        let ids = Set(chats.map(\.id))
        guard !chats.isEmpty else { return true }
        guard !ids.contains(where: { speakerTokens[$0] != nil }),
              !jobs.contains(where: { job in
                  (job.status.isActive || job.status == .queued || job.status == .choosing) &&
                  (job.projectID.map(ids.contains) == true || job.previous.map { ids.contains($0.id) } == true)
              }) else {
            errorMessage = "Finish or cancel processing before deleting these chats."
            return false
        }
        if let selectedProjectID, ids.contains(selectedProjectID) { return flushSave() }
        return true
    }

    private func cleanDeletedChats(_ chats: [Project]) {
        let ids = Set(chats.map(\.id))
        let paths = Set(chats.compactMap(\.mediaPath))
        for path in paths {
            let file = URL(fileURLWithPath: path).standardizedFileURL
            guard file.deletingLastPathComponent().path == AppPaths.mediaDir.standardizedFileURL.path,
                  (try? projectStore.referencesMedia(path)) == false,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            do { try FileManager.default.removeItem(at: file) }
            catch { errorMessage = error.localizedDescription }
        }
        for id in ids {
            if playback.projectID == id { playback.close() }
            unreadProjects.remove(id)
            speakerProgress[id] = nil
            UserDefaults.standard.removeObject(forKey: "playhead." + id)
            UserDefaults.standard.removeObject(forKey: "turn." + id)
            if selectedProjectID == id { selectedProjectID = nil }
            if liveSavedProjectID == id { resetLiveState() }
        }
        for job in jobs where job.projectID.map(ids.contains) == true || job.previous.map({ ids.contains($0.id) }) == true {
            removeJob(job.id)
        }
        backHistory.removeAll { $0.project.map(ids.contains) == true }
        forwardHistory.removeAll { $0.project.map(ids.contains) == true }
        if screen == .studio && selectedProjectID == nil { go(.library) }
    }

    func deleteProject(_ id: String) {
        guard let chat = projects.first(where: { $0.id == id }), canDelete([chat]) else { return }
        do {
            try projectStore.delete(id)
            cleanDeletedChats([chat])
            refreshProjects()
            showToast(t("library.deleteDone"))
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Studio editing helpers

    func addBlankParagraph() {
        transcriptView = .edited
        updateSelectedProject(undoKey: "emptyParagraph", actionName: t("studio.beginText")) { p in
            guard p.segments.isEmpty else { return }
            p.segments = [Segment(start: 0, end: 0, text: "", words: [], paraBreakBefore: true)]
        }
    }

    func updateSegment(_ segmentID: String, text: String) {
        updateSelectedProject { p in
            guard let i = p.segments.firstIndex(where: { $0.id == segmentID }) else { return }
            var seg = p.segments[i]
            if seg.text == text { return }
            // Keep the text view's exact selection model, including trailing spaces
            // and newlines still being typed. Normalize only for timed word tokens.
            seg.text = text
            seg.edited = text != seg.originalText
            seg.words = redistributeWords(text, start: seg.start, end: max(seg.end, seg.start))
            seg.timing = seg.edited ? "approx" : "exact"
            p.segments[i] = seg
            p.snippet = makeSnippet(p.segments)
        }
    }

    func revertSegment(_ segmentID: String) {
        updateSelectedProject(debounce: false, undoKey: "revert-\(segmentID)", actionName: t("studio.restore")) { p in
            guard let i = p.segments.firstIndex(where: { $0.id == segmentID }) else { return }
            let seg = RavaaKit.revertSegment(p.segments[i])
            p.segments[i] = seg
            p.snippet = makeSnippet(p.segments)
        }
    }

    func toggleSegmentEdited(_ segmentID: String) { /* reserved */ }

    func mergeWithNext(_ segmentID: String) {
        updateSelectedProject(debounce: false, undoKey: "merge-\(segmentID)", actionName: t("studio.merge")) { p in
            guard let i = p.segments.firstIndex(where: { $0.id == segmentID }), i + 1 < p.segments.count else { return }
            let a = p.segments[i], b = p.segments[i + 1]
            let mergedText = (a.text.trimmingCharacters(in: .whitespacesAndNewlines) + " " + b.text.trimmingCharacters(in: .whitespacesAndNewlines)).trimmingCharacters(in: .whitespacesAndNewlines)
            var seg = updateSegmentText(a, newText: mergedText)
            seg.end = max(a.end, b.end)
            seg.words = cleanWords(a.words + b.words)
            if seg.words.isEmpty {
                seg.words = redistributeWords(seg.text, start: seg.start, end: max(seg.end, seg.start + 0.2))
            }
            seg.timing = seg.edited ? "approx" : "exact"
            // Original text stays the original ASR text of the first segment; edited flag reflects divergence.
            if seg.text != a.originalText { seg.edited = true; seg.timing = "approx" }
            if var state = p.speakers {
                for mark in state.marks(for: b) where state.words.indices.contains(mark.id) {
                    state.words[mark.id].turnID = a.id
                }
                p.speakers = state
            }
            p.segments[i] = seg
            p.segments.remove(at: i + 1)
            p.snippet = makeSnippet(p.segments)
        }
    }

    func splitSegment(_ segmentID: String) {
        updateSelectedProject(debounce: false, undoKey: "split-\(segmentID)", actionName: t("studio.split")) { p in
            guard let i = p.segments.firstIndex(where: { $0.id == segmentID }) else { return }
            let seg = p.segments[i]
            let words = cleanWords(seg.words)
            guard words.count >= 2 else { return }
            let cursor = playback.seconds
            let mid: Int
            if playback.projectID == p.id, cursor > seg.start, cursor < seg.end {
                mid = (1..<words.count).min { abs(words[$0].start - cursor) < abs(words[$1].start - cursor) } ?? words.count / 2
            } else {
                mid = words.count / 2
            }
            let leftWords = Array(words[0..<mid]), rightWords = Array(words[mid...])
            let leftText = wordsJoined(leftWords), rightText = wordsJoined(rightWords)
            let leftEnd = leftWords.last?.end ?? seg.start
            let rightStart = max(leftEnd, rightWords.first?.start ?? leftEnd)
            var a = seg
            a.words = leftWords; a.text = leftText; a.end = leftEnd; a.edited = leftText != a.originalText; a.timing = a.edited ? "approx" : "exact"
            var b = Segment(start: rightStart, end: max(rightStart, seg.end), text: rightText, words: rightWords, paraBreakBefore: false)
            b.speaker = seg.speaker
            b.originalText = rightText; b.originalStart = rightStart; b.originalEnd = b.end
            if var state = p.speakers {
                for mark in state.marks(for: seg) where state.words.indices.contains(mark.id) && Double(mark.start) / 16000 >= rightStart {
                    state.words[mark.id].turnID = b.id
                }
                p.speakers = state
            }
            p.segments.insert(b, at: i + 1)
            p.segments[i] = a
            p.snippet = makeSnippet(p.segments)
        }
    }

    func replaceAllInTranscript() {
        let needle = findText
        guard !needle.isEmpty else { return }
        let replacement = replaceText
        updateSelectedProject(debounce: false, undoKey: "replaceAll-\(UUID().uuidString)", actionName: t("studio.replaceAll")) { p in
            for i in p.segments.indices where p.segments[i].text.range(of: needle, options: .caseInsensitive) != nil {
                let newText = p.segments[i].text.replacingOccurrences(of: needle, with: replacement, options: .caseInsensitive)
                p.segments[i] = updateSegmentText(p.segments[i], newText: newText)
            }
            p.snippet = makeSnippet(p.segments)
        }
        showToast(t("studio.replaceDone"))
    }

    // MARK: Subtitle cues

    private func autoCues(for p: Project) -> [Cue] {
        // Until the first edit, the view and the command each generate cues.
        // Match their identities without mutating or storing the automatic list.
        var generated = Subtitles.buildCues(p.segments, settings: p.cueSettings)
        for i in generated.indices { generated[i].automatic = true; generated[i].id = "automatic-\(p.id)-\(i)" }
        return generated
    }

    var currentCues: [Cue] {
        guard let p = selectedProject else { return [] }
        return p.cues ?? autoCues(for: p)
    }

    private func materializeCues(_ p: inout Project) {
        if p.cues == nil { p.cues = autoCues(for: p) }
    }

    func updateCueText(_ cueID: String, text: String) {
        updateSelectedProject { p in
            materializeCues(&p)
            guard let i = p.cues?.firstIndex(where: { $0.id == cueID }) else { return }
            p.cues?[i].automatic = false
            p.cues?[i].text = text
        }
    }
    func updateCueStart(_ cueID: String, value: Double) {
        updateSelectedProject(undoKey: "cueStart-\(cueID)", actionName: t("studio.cues")) { p in
            materializeCues(&p)
            guard let i = p.cues?.firstIndex(where: { $0.id == cueID }) else { return }
            p.cues?[i].automatic = false
            let start = max(0, value); p.cues?[i].start = start; if p.cues![i].end < start + 0.05 { p.cues?[i].end = start + 0.05 }
        }
    }
    func updateCueEnd(_ cueID: String, value: Double) {
        updateSelectedProject(undoKey: "cueEnd-\(cueID)", actionName: t("studio.cues")) { p in
            materializeCues(&p)
            guard let i = p.cues?.firstIndex(where: { $0.id == cueID }), let c = p.cues?[i] else { return }
            p.cues?[i].automatic = false
            p.cues?[i].end = max(c.start + 0.05, value)
        }
    }
    func addCue() {
        updateSelectedProject(debounce: false, undoKey: "addCue-\(UUID().uuidString)", actionName: t("studio.addCue")) { p in
            materializeCues(&p)
            let cues = p.cues ?? []
            let start = cues.last?.end ?? 0
            p.cues?.append(Cue(start: start, end: start + 2, text: ""))
        }
    }
    func deleteCue(_ cueID: String) {
        updateSelectedProject(debounce: false, undoKey: "deleteCue-\(cueID)", actionName: t("studio.cues")) { p in
            materializeCues(&p)
            p.cues?.removeAll { $0.id == cueID }
        }
    }
    func resetAutoCues() {
        updateSelectedProject(debounce: false, undoKey: "resetCues-\(UUID().uuidString)", actionName: t("studio.resetAuto")) { p in p.cues = nil }
    }
    func renameSpeaker(_ original: String, to name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, original != label else { return }
        updateSelectedProject(debounce: false, undoKey: "rename-\(UUID())", actionName: "Rename Speaker") { p in
            if var state = p.speakers {
                for id in state.aliases.keys where state.aliases[id] == original {
                    state.aliases[id] = label
                }
                for i in state.words.indices where state.words[i].manual == original {
                    state.words[i].manual = label
                }
                p.speakers = state
            }
            for i in p.segments.indices where p.segments[i].speaker == original {
                p.segments[i].speaker = label
            }
        }
    }

    func setSpeaker(_ segmentID: String, speaker: String) {
        updateSelectedProject(undoKey: "speaker-\(segmentID)", actionName: t("studio.speaker")) { p in
            let ids = selectedSegmentIDs.contains(segmentID) ? selectedSegmentIDs : [segmentID]
            for i in p.segments.indices where ids.contains(p.segments[i].id) {
                p.segments[i].speaker = speaker.isEmpty ? nil : speaker
                p.speakers?.setManual(speaker, segment: p.segments[i])
            }
        }
    }

    // MARK: Paragraph selection

    func isSegmentSelected(_ id: String) -> Bool { selectedSegmentIDs.contains(id) }

    func selectSegment(_ id: String, toggle: Bool) {
        if NSEvent.modifierFlags.contains(.shift), let rows = selectedProject?.segments,
           let start = rows.firstIndex(where: { $0.id == selectedSegmentID }),
           let end = rows.firstIndex(where: { $0.id == id }) {
            selectedSegmentIDs = Set(rows[min(start,end)...max(start,end)].map(\.id))
        } else if toggle {
            if selectedSegmentIDs.contains(id) {
                selectedSegmentIDs.remove(id)
                if selectedSegmentID == id { selectedSegmentID = selectedSegmentIDs.isEmpty ? nil : selectedSegmentIDs.first }
            } else {
                selectedSegmentIDs.insert(id)
                if selectedSegmentID == nil { selectedSegmentID = id }
            }
        } else {
            selectedSegmentIDs = [id]
            selectedSegmentID = id
        }
    }

    func clearSegmentSelection() {
        selectedSegmentID = nil
        selectedSegmentIDs = []
    }

    func selectAllSegments() {
        guard let p = selectedProject else { return }
        selectedSegmentIDs = Set(p.segments.map { $0.id })
        if selectedSegmentID == nil { selectedSegmentID = p.segments.first?.id }
    }

    /// Segments currently selected, in transcript order.
    var orderedSelectedSegments: [Segment] {
        guard let p = selectedProject else { return [] }
        let picked = p.segments.filter { selectedSegmentIDs.contains($0.id) }
        if !picked.isEmpty { return picked }
        if let id = selectedSegmentID, let seg = p.segments.first(where: { $0.id == id }) { return [seg] }
        return []
    }

    func exportOptions(format: ExportFormat? = nil) -> ExportOptions {
        var o = ExportOptions()
        o.format = format ?? exportFormat
        o.original = exportOriginal
        o.timestamps = exportTimestamps
        o.speakers = exportSpeakers
        o.includeWords = exportWords
        o.applyOffset = true
        o.normalizePersian = exportNormalizePersian
        return o
    }

    func renderSelectedExport(format: ExportFormat? = nil) -> (text: String, name: String)? {
        guard let p = outputProject else { return nil }
        let opts = exportOptions(format: format)
        let text = Exporters.render(p, opts)
        let ext = (format ?? exportFormat).rawValue
        let name = Exporters.defaultBaseName(p) + "." + ext
        return (text, name)
    }

    // MARK: Clipboard

    #if RAVAA_REVIEW
    lazy var transcriptPasteboard: NSPasteboard = CommandLine.arguments.contains("--snapshot") ? .withUniqueName() : .general
    #else
    let transcriptPasteboard = NSPasteboard.general
    #endif

    func copyToast(kind: TranscriptCopyKind, original: Bool = false) -> String {
        switch kind {
        case .cleanText, .paragraphs, .continuous:
            return tOr("copy.done.text", "Copied as text", "به‌صورت متن رونوشت شد")
        case .timestamps:
            return tOr("copy.done.timestamps", "Copied with timestamps", "با زمان‌ها رونوشت شد")
        case .speakers:
            return tOr("copy.done.speakers", "Copied with speaker labels", "با نام گویندگان رونوشت شد")
        case .markdown:
            return tOr("copy.done.markdown", "Copied as Markdown", "به‌صورت مارک‌داون رونوشت شد")
        case .srt, .vtt, .sbv:
            return tOr("copy.done.subtitles", "Subtitles copied", "زیرنویس رونوشت شد")
        }
    }

    /// Copies a full transcript, a subset of paragraphs or the persisted full selection using the shared
    /// export serializers. Never mutates the stored project.
    @discardableResult
    func copyTranscript(kind: TranscriptCopyKind, project: Project? = nil, original: Bool = false, segments: [Segment]? = nil, confirm: Bool = true) -> Bool {
        guard let target = project ?? outputProject else { return false }
        let latest = projects.first(where: { $0.id == target.id }) ?? target
        let text = TranscriptClipboard.render(project: latest, kind: kind, original: original, segments: segments)
        return writeClipboard(text, kind: kind, original: original, confirm: confirm)
    }

    @discardableResult
    func copyProjectTranscript(id: String, kind: TranscriptCopyKind) -> Bool {
        guard let p = projects.first(where: { $0.id == id }) else { return false }
        let latest = projects.first(where: { $0.id == id }) ?? p
        return writeClipboard(TranscriptClipboard.render(project: latest, kind: kind), kind: kind, original: false)
    }

    @discardableResult
    func copySegment(_ segmentID: String, kind: TranscriptCopyKind, original: Bool = false) -> Bool {
        guard let seg = selectedProject?.segments.first(where: { $0.id == segmentID }) else { return false }
        return writeClipboard(TranscriptClipboard.renderSegment(seg, kind: kind, original: original), kind: kind, original: original)
    }

    /// Copies the current multi-paragraph selection (or the single focused paragraph) in the given profile.
    @discardableResult
    func copySelectedSegments(kind: TranscriptCopyKind, original: Bool = false) -> Bool {
        let segs = orderedSelectedSegments
        guard let first = segs.first else { return false }
        if segs.count == 1 {
            return copySegment(first.id, kind: kind, original: original)
        }
        return copyTranscript(kind: kind, original: original, segments: segs)
    }

    /// Default full-transcript copy: clean text without timestamps, paragraph structure preserved.
    @discardableResult
    func copySelectedExport() -> Bool {
        copyTranscript(kind: .cleanText, project: outputProject, original: false)
    }

    /// Copies the Export sheet preview using the sheet's chosen format and options.
    @discardableResult
    func copyExportText(rendered: String? = nil) -> Bool {
        guard let text = rendered ?? renderSelectedExport()?.text, !text.isEmpty else { return false }
        transcriptPasteboard.clearContents()
        guard transcriptPasteboard.setString(text, forType: .string) else { return false }
        showToast(tOr("copy.done.export", "Copied using export settings", "با تنظیمات خروجی رونوشت شد"))
        return true
    }

    @discardableResult
    private func writeClipboard(_ text: String, kind: TranscriptCopyKind, original: Bool, confirm: Bool = true) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if confirm { showToast(tOr("copy.none", "Nothing to copy", "چیزی برای رونوشت نیست")) }
            return false
        }
        transcriptPasteboard.clearContents()
        guard transcriptPasteboard.setString(text, forType: .string) else { return false }
        lastCopiedKind = kind.rawValue
        if confirm { showToast(copyToast(kind: kind, original: original)) }
        return true
    }

    // MARK: Transcript backup archives

    func encodeSelectedBackup() -> (text: String, name: String)? {
        guard let p = selectedProject else { return nil }
        guard let text = try? ProjectArchiveCodec.encode(p) else { return nil }
        return (text, Exporters.defaultBaseName(p) + ".ravaa.json")
    }

    func exportBackupPanel() {
        guard let r = encodeSelectedBackup() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = r.name
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: "json") { panel.allowedContentTypes = [type] }
        if panel.runModal() == .OK, let url = panel.url {
            do { try r.text.write(to: url, atomically: true, encoding: .utf8); showToast(tOr("library.backupDone", "Backup saved", "پشتیبان ذخیره شد")) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    /// Imports a portable `.ravaa.json` transcript backup as a new project with fresh identifiers.
    @discardableResult
    func importBackup(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else { throw ProjectArchiveError.invalidFormat }
        let archive = try ProjectArchiveCodec.decode(text)
        guard flushSave() else { throw CocoaError(.fileWriteUnknown) }
        let suffix = tOr("library.backupSuffix", " (imported)", " (واردشده)")
        let restored = ProjectArchiveCodec.restoredCopy(from: archive, nameSuffix: suffix)
        try AppPaths.ensure()
        try projectStore.save(restored)
        refreshProjects()
        selectedProjectID = restored.id
        clearSegmentSelection()
        uiState.selectedProjectId = restored.id
        UIStateStore.save(uiState)
        showToast(tOr("library.importBackupDone", "Backup imported", "پشتیبان وارد شد"))
        return restored.id
    }

    func importBackupPanel() {
        let panel = NSOpenPanel()
        panel.title = tOr("library.importBackup", "Import transcript backup", "ورود پشتیبان متن")
        panel.prompt = tOr("library.importBackupAction", "Import", "ورود")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let type = UTType(filenameExtension: "json") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try importBackup(from: url)
            go(.library)
        } catch { errorMessage = error.localizedDescription }
    }

    func exportSelected(format: ExportFormat? = nil) {
        guard let r = renderSelectedExport(format: format) else { return }
        saveExport(text: r.text, name: r.name, format: format ?? exportFormat)
    }

    func saveExport(text: String, name: String, format: ExportFormat) {
        guard !text.isEmpty else { showToast(t("studio.previewEmpty")); return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let type = UTType(filenameExtension: format.rawValue) { panel.allowedContentTypes = [type] }
        // AppKit can append a dynamic extension such as .srt twice if the name comes first.
        panel.nameFieldStringValue = name
        if panel.runModal() == .OK, let url = panel.url {
            do { try text.write(to: url, atomically: true, encoding: .utf8); showToast(t("studio.exportDone", ["name": url.lastPathComponent])) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Media queue

    func addMediaURLs(_ urls: [URL], rerun: Project? = nil, languageOverride: String? = nil, quality: QualityMode? = nil, count: Int? = nil, separate: Bool? = nil) {
        guard workspaceReady else { pendingImports += urls.filter(\.isFileURL); return }
        var added = 0
        for source in urls {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            guard source.isFileURL, let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            var job = MediaJob(name: source.lastPathComponent, url: source, kind: .audio,
                               container: source.pathExtension.uppercased(), size: Int64(values.fileSize ?? 0))
            job.previous = rerun
            job.offset = settings.subtitleOffset ?? 0
            job.parseSpeakers = separate ?? rerun?.speakers?.separationEnabled ?? settings.separateSpeakers ?? true
            job.retries = 0
            job.pinned = Dictionary(uniqueKeysWithValues: installedModels.map { ($0.id, $0.meta.sha256) })
            job.cues = rerun?.cueSettings ?? settings.cueSettings
            job.preferred = Array(enabledLanguages).sorted()
            job.speakerCount = count ?? speakerCount
            let language = languageOverride ?? mediaLanguage
            job.autoDetect = language == "auto"
            job.language = job.autoDetect ? nil : language
            job.modelId = job.autoDetect ? settings.lastModel : pickModel(forLanguage: language)
            job.quality = quality ?? mediaQuality
            job.keepSource = rerun == nil
            jobs.append(job); added += 1
        }
        if added > 0 {
            showToast(t("media.added", ["name": num(added)]))
            startQueueIfNeeded()
        }
    }

    private func updateJob(_ id: UUID, _ mutate: (inout MediaJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[i])
    }

    private func startQueueIfNeeded() {
        let limit = 1
        while fileTasks.count < limit, let next = jobs.first(where: { $0.status == .queued && fileTasks[$0.id] == nil }) {
            let id = next.id
            queueProcessing = true
            fileTasks[id] = Task {
                let worker = limit == 1 ? engine : AsrEngine()
                await processJob(id, engine: worker)
                if worker !== engine { await worker.unloadAll() }
                if let job = jobs.first(where: { $0.id == id }), job.status == .failed && job.retries > 0 && job.projectID == nil {
                    updateJob(id) { $0.retries -= 1; $0.status = .queued }
                }
                fileTasks[id] = nil
                queueProcessing = !fileTasks.isEmpty
                if !Task.isCancelled { startQueueIfNeeded() }
                if !queueProcessing { engineLoaded = await engine.trimIdleModels() }
            }
        }
    }

    private func processJob(_ id: UUID, engine: AsrEngine) async {
        guard let job = jobs.first(where: { $0.id == id }), job.status == .queued else { return }
        let url = job.url
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        updateJob(id) { $0.status = .decoding; $0.progress = 0.03; $0.error = nil; $0.audioError = nil; $0.detail = self.t("media.decoding") }
        let token = CancelToken()
        decodeTokens[id] = token
        defer { decodeTokens[id] = nil }
        do {
            let inspection = try await AudioDecoder.inspect(url: url, token: token)
            guard !token.isCancelled else { return }
            guard inspection.streams.contains(where: \.decodable) else { throw AudioError.unsupportedCodec }
            var trackID = job.selectedStreamID
            if let index = job.previous?.mediaAudioIndex {
                guard let track = inspection.streams.first(where: { $0.audioIndex == index }) else { throw AudioError.unavailableTrack }
                trackID = track.id
            }
            let needsChoice = inspection.streams.count > 1 && trackID == nil
            updateJob(id) { j in
                j.container = inspection.container
                j.kind = inspection.video ? .video : .audio
                if inspection.duration > 0 { j.duration = inspection.duration }
                j.streams = inspection.streams
                if needsChoice {
                    j.status = .choosing
                    j.progress = 0
                    j.selectedStreamID = inspection.preferred?.id
                }
            }
            // Let other queued jobs advance while the user chooses the track.
            if needsChoice { return }
            let decoded = try await AudioDecoder.decode(url: url, streamIndex: trackID, token: token, inspection: inspection)
            if token.isCancelled { return }
            updateJob(id) { j in
                j.duration = decoded.duration; j.container = decoded.container; j.usedFFmpeg = decoded.usedFFmpeg
                j.streams = decoded.streams
                j.selectedStreamID = decoded.streamIndex
                j.status = .detecting; j.progress = 0.07; j.detail = self.t("media.detecting")
            }
            while modelsInTransition && !token.isCancelled {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !token.isCancelled else { return }
            if installedModels.isEmpty { refreshModels() }
            var modelId = job.modelId.isEmpty ? settings.lastModel : job.modelId
            guard installedModels.contains(where: { $0.id == modelId }), Catalog.shared.model(modelId) != nil else {
                throw EngineError("The selected model is missing. Restore it in Settings.")
            }
            var language: String? = job.autoDetect ? nil : job.language
            if let code = language, Catalog.shared.model(modelId)?.langs.contains(where: { $0.code == code }) != true {
                throw EngineError(t("media.missingModel"))
            }
            var detected: String? = nil
            var confidence: Double? = nil
            if job.autoDetect {
                let candidates = languageCandidates(for: modelId, preferred: job.preferred)
                let sample = try decoded.pcm.read(0..<min(480_000, decoded.pcm.count))
                if let det = try? await engine.detectLanguage(pcm: sample, candidates: candidates), det.probability >= 0.3 {
                    let lang = det.language
                    detected = lang; confidence = Double(det.probability)
                    if job.preferred.contains(lang), let m = installedModels.first(where: { Catalog.shared.model($0.id)?.langs.contains(where: { $0.code == lang }) == true }) {
                        modelId = m.id; language = Catalog.shared.model(m.id)?.langs.first(where: { $0.code == lang })?.code ?? lang
                    }
                }
            }
            guard !token.isCancelled else { return }
            if language == nil {
                language = Catalog.shared.model(modelId)?.langs.first(where: { job.preferred.contains($0.code) })?.code ?? job.preferred.first
                if let language { modelId = pickModel(forLanguage: language) }
            }
            guard let lang = language else { throw EngineError("The selected language pack has no languages.") }
            updateJob(id) { j in
                j.modelId = modelId; j.language = lang; j.status = .transcribing; j.progress = 0.08; j.detail = self.t("media.transcribing")
            }
            guard verifiedPacks.contains(modelId), let expected = job.pinned[modelId], store.readMeta(modelId)?.sha256 == expected else {
                throw EngineError("The selected model version changed. Start a new run to use it.")
            }
            _ = try await engine.loadModel(modelId)
            guard !token.isCancelled else { return }
            engineLoaded = engine.loadedModelIDs()
            let t0 = Date()
            let transcriber: any Transcriber = engine
            let result = try await transcriber.transcribeFile(modelId: modelId, language: lang, beam: job.quality.beam, hints: nil, source: decoded.pcm, token: token, progress: { [weak self] frac, pos in
                let elapsed = Date().timeIntervalSince(t0)
                Task { @MainActor [weak self] in
                    self?.updateJob(id) { j in
                        guard !token.isCancelled, j.status == .transcribing, j.projectID == nil else { return }
                        j.progress = min(0.50, 0.08 + 0.42 * frac)
                        j.rtf = pos > 0.05 ? elapsed / pos : 0
                        j.eta = j.rtf > 0 ? max(0, (decoded.duration - pos) * j.rtf) : 0
                    }
                }
            })
            guard !token.isCancelled else { return }
            let managed = job.keepSource ? try await ManagedMedia.copy(url, token: token) : nil
            var committed = false
            defer { if !committed, let managed { try? FileManager.default.removeItem(at: managed) } }
            guard !token.isCancelled else { return }
            let segments = result.segments
            let stamp = Date()
            let baseName = (job.name as NSString).deletingPathExtension
            var project = Project(
                name: baseName.isEmpty ? job.name : baseName,
                createdAt: stamp, updatedAt: stamp, kind: decoded.inspection.video ? .video : .audio, sourceName: job.name, sourcePath: url.path, mediaPath: (managed ?? url).path,
                duration: decoded.duration, language: LanguageInfo(asr: result.language.isEmpty ? lang : result.language, detected: detected, confidence: confidence),
                modelId: modelId, quality: job.quality, refined: true, offset: job.offset, segments: segments, cues: nil,
                cueSettings: job.cues, status: .ready, snippet: makeSnippet(segments)
            )
            if decoded.streams.count > 1 {
                project.mediaAudioIndex = decoded.streams.first { $0.id == decoded.streamIndex }?.audioIndex
            }
            project.speakers = SpeakerCheckpoint(raw: result.words, modelID: modelId)
            project.speakers?.separationEnabled = job.parseSpeakers
            if !job.parseSpeakers { project.speakers?.stage = .complete }
            project.speakers?.twoSpeakers = job.speakerCount == 2
            project.speakers?.speakerCount = job.speakerCount == 0 ? nil : job.speakerCount
            project.speakers?.requestedLanguage = job.autoDetect ? "auto" : lang
            if let previous = job.previous {
                project.speakers?.revisionRoot = previous.speakers?.revisionRoot ?? previous.id
                project.name = previous.name
                project.kind = previous.kind
                project.sourceName = previous.sourceName
                project.sourcePath = previous.sourcePath
                project.offset = previous.offset
            } else {
                try await Task.detached(priority: .userInitiated) { [project, projectStore] in
                    try projectStore.save(project, insertOnly: true)
                }.value
                committed = true
            }
            updateJob(id) { j in
                if job.previous == nil { j.projectID = project.id }
                j.detail = job.parseSpeakers ? "Identifying speakers" : "Saving transcript"
                j.progress = 0.5
                j.eta = 0
            }
            do {
                project = try await speakerCoordinator.process(project, source: decoded.pcm, token: token,
                                                                repository: job.previous == nil ? projectStore : nil) { [weak self] fraction in
                    Task { @MainActor in
                        self?.updateJob(id) { job in
                            guard job.status == .transcribing else { return }
                            job.progress = 0.5 + 0.49 * fraction
                        }
                    }
                }
            } catch {
                if token.isCancelled { refreshProjects(); return }
                if job.previous != nil { throw error }
                errorMessage = error.localizedDescription
            }
            if let previous = job.previous {
                guard !token.isCancelled else { return }
                guard projects.contains(where: { $0.id == previous.id && $0.mediaPath == previous.mediaPath }) else {
                    throw EngineError("The source was removed or relinked during the run.")
                }
                guard project.speakers?.stage == .complete else {
                    throw EngineError(project.speakers?.failure ?? "Incomplete revision")
                }
                try projectStore.save(project, insertOnly: true)
            }
            refreshProjects()
            if let title = jobs.first(where: { $0.id == id })?.customTitle {
                renameProject(project.id, title: title)
            }
            if token.isCancelled {
                updateJob(id) { $0.status = .cancelled; $0.detail = self.t("media.cancelled") }
                return
            }
            if screen != .studio || selectedProjectID != project.id { unreadProjects.insert(project.id) }
            updateJob(id) { j in
                j.status = .done; j.progress = 1; j.projectID = project.id; j.words = result.words.filter { !$0.isBreakToken }.count; j.eta = 0
                let elapsed = Date().timeIntervalSince(t0)
                j.detail = project.speakers?.failure ?? String(format: "%.2f× · %.2f s", decoded.duration / max(elapsed, 0.001), elapsed)
            }
        } catch is CancellationError {
            guard !token.isCancelled else { return }
            updateJob(id) { if $0.status != .cancelled { $0.status = .cancelled; $0.detail = self.t("media.cancelled") } }
        } catch AudioError.cancelled {
            guard !token.isCancelled else { return }
            updateJob(id) { $0.status = .cancelled; $0.detail = self.t("media.cancelled") }
        } catch {
            guard !token.isCancelled else { return }
            updateJob(id) { j in
                if j.status != .cancelled {
                    j.status = .failed
                    j.error = error.localizedDescription
                    j.audioError = error as? AudioError
                }
            }
        }
    }

    func cancelJob(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if job.status == .queued || job.status == .choosing {
            updateJob(id) { $0.status = .cancelled; $0.detail = self.t("media.cancelled") }
            return
        }
        guard job.status.isActive else { return }
        decodeTokens[id]?.cancel()
        updateJob(id) { $0.status = .cancelled; $0.detail = self.t("media.cancelled") }
    }

    func retryJob(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), job.status == .failed || job.status == .cancelled else { return }
        if let pid = job.projectID {
            openProject(pid)
            if selectedProjectID == pid {
                updateJob(id) { $0.status = .done; $0.progress = 1; $0.detail = "Transcript saved" }
                retrySpeakers()
            }
            return
        }
        updateJob(id) { j in
            guard j.status == .failed || j.status == .cancelled else { return }
            // The input may have been replaced or repaired since a failed attempt.
            let attributes = try? FileManager.default.attributesOfItem(atPath: j.url.path)
            j.size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            j.streams = []
            j.duration = nil
            j.usedFFmpeg = false
            j.status = .queued
            j.selectedStreamID = nil
            j.progress = 0
            j.error = nil
            j.audioError = nil
            j.projectID = nil
            j.words = 0
            j.eta = 0
            j.rtf = 0
            j.detail = ""
        }
        startQueueIfNeeded()
    }

    func removeJob(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if job.status.isActive { cancelJob(id) }
        jobs.removeAll { $0.id == id }
        if selectedJobID == id { selectedJobID = jobs.last?.id }
        if jobs.isEmpty && screen == .media { go(.live) }
    }

    func openJobTranscript(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }), let pid = job.projectID else { return }
        refreshProjects()
        openProject(pid)
    }

    func setJobStream(_ id: UUID, stream: AudioStreamInfo) {
        updateJob(id) { job in
            if job.status == .choosing && stream.decodable { job.selectedStreamID = stream.id }
        }
    }

    func confirmTrack(_ id: UUID) {
        updateJob(id) { j in
            guard j.status == .choosing, j.streams.contains(where: { $0.id == j.selectedStreamID && $0.decodable }) else { return }
            j.status = .queued
        }
        startQueueIfNeeded()
    }

    func stopMediaOnQuit() {
        for token in decodeTokens.values { token.cancel() }
        for task in fileTasks.values { task.cancel() }
    }

    var activeJobCount: Int { jobs.filter { $0.status.isActive || $0.status == .queued }.count }

    // MARK: Diagnostics

    func refreshDiagnostics() async {
        let ps = ProcessInfo.processInfo
        var report = ""
        report += "\(t("app.name")) \(AppInfo.version) (\(AppInfo.build))\n"
        report += "macOS \(ps.operatingSystemVersionString)\n"
        report += "Machine: \(SystemInfo.machine), \(SystemInfo.physicalCores) physical cores, \(SystemInfo.performanceCores) performance cores\n"
        report += "TinyASR API: \(tinyASRLibraryVersion()) (expected \(tinyASRExpectedAPIVersion))\n"
        report += "Threads: \(settings.useThreads ? SystemInfo.performanceCores : 1) (GCD parallel_for), QoS user-initiated\n"
        report += "Installed packs: \(installedModels.map { "\($0.id) [\($0.meta.source.rawValue), TZF\($0.meta.tzfVersion), SHA-256 \($0.meta.sha256.prefix(16))…]" }.joined(separator: "; "))\n"
        report += "Loaded models: \(engineLoaded.sorted().joined(separator: ", "))\n"
        report += "Persistence: SQLite, \(projects.count) projects, \(projectStore.editedSegmentCount()) edited segments\n"
        report += "Language packs checked at: \(updateCache.map { Format.dateTime($0.checkedAt, settings.uiLanguage) } ?? t("models.never"))\n"
        report += "Local media reader: \(AudioDecoder.bundledReaderAvailable ? "FFmpeg 9.1" : "unavailable")\n"
        diagnosticReport = report
    }

    func copyDiagnostics() {
        transcriptPasteboard.clearContents()
        transcriptPasteboard.setString(diagnosticReport, forType: .string)
        showToast(t("settings.reportCopied"))
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ravaa-app-diagnostics.txt"
        if panel.runModal() == .OK, let url = panel.url {
            do { try diagnosticReport.write(to: url, atomically: true, encoding: .utf8); showToast(t("settings.diagExported")) } catch { errorMessage = error.localizedDescription }
        }
    }
}

enum StudioTab: String, CaseIterable { case transcript, subtitles }

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, recording, transcription, languages, editor, subtitles, performance, storage, privacy, diagnostics, about
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .recording: return "mic"
        case .transcription: return "waveform"
        case .languages: return "globe"
        case .editor: return "pencil"
        case .subtitles: return "captions.bubble"
        case .performance: return "bolt"
        case .storage: return "externaldrive"
        case .privacy: return "lock.shield"
        case .diagnostics: return "stethoscope"
        case .about: return "info.circle"
        }
    }
}

enum FontRegistrar {
    static func register() {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let r = Bundle.main.resourceURL { dirs.append(r.appendingPathComponent("Fonts")); dirs.append(r.appendingPathComponent("Resources/Fonts")) }
        dirs.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("native/Resources/Fonts"))
        dirs.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources/Fonts"))
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension.lowercased() == "ttf" {
                var err: Unmanaged<CFError>?
                CTFontManagerRegisterFontsForURL(f as CFURL, .process, &err)
            }
            if !files.isEmpty { return }
        }
    }
}

extension Word {
    var isBreakToken: Bool { text == "\n" || text == "\n\n" }
}

extension AsrWord {
    var isBreakToken: Bool { text == "\n" || text == "\n\n" }
}
