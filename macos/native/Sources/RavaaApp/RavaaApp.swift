// Application entry point, native menus and lifecycle hooks.
import SwiftUI
import Combine
import AppKit
import RavaaKit
import UniformTypeIdentifiers

@main
struct RavaaApp: App {
    private var _delegate = SwiftUI.NSApplicationDelegateAdaptor<AppDelegate>(AppDelegate.self)
    private var _app: SwiftUI.StateObject<AppState>
    private var app: AppState { _app.wrappedValue }

    init() {
        let state = AppState()
        _app = SwiftUI.StateObject(wrappedValue: state)
        AppDelegate.sharedState = state
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if app.workspaceReady {
                    RootView().frame(minWidth: 1000, minHeight: 660)
                } else {
                    SetupView().frame(minWidth: 540, maxWidth: 700, minHeight: 390, maxHeight: 450)
                }
            }
                .environmentObject(app)
                .environment(\.layoutDirection, .leftToRight)
                .environment(\.locale, Locale(identifier: "en"))
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in app.checkIfDue() }
                .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in app.checkIfDue() }
                .onChange(of: app.workspaceReady) { _, ready in
                    guard ready, let window = app.documentWindow else { return }
                    window.maxSize = NSSize(width: 10000, height: 10000)
                    window.minSize = NSSize(width: 1000, height: 660)
                    let area = window.screen?.visibleFrame.size ?? NSSize(width: 1100, height: 720)
                    window.setContentSize(NSSize(width: min(1100, area.width), height: min(720, area.height)))
                    window.center()
                }
                .background(WindowConfigurator())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 720)
        .commands {
            if app.workspaceReady { AppCommands(app: app) }
            else { CommandGroup(replacing: .newItem) {} }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var sharedState: AppState?
    private var pendingURLs: [URL] = []
    private var studioKeys: Any?
    private var lastQuitKey: TimeInterval?
    private var iconObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if #unavailable(macOS 26) {
            iconObserver = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { _, _ in
                DispatchQueue.main.async {
                    let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    NSApp.applicationIconImage = BrandImage.appIcon(dark: dark)
                }
            }
        }
        // The text view can consume shortcuts before SwiftUI receives the menu command.
        studioKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated {
                let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
                let letter = event.charactersIgnoringModifiers?.lowercased()
                if modifiers == .command && (letter == "q" || event.keyCode == 12) {
                    guard !event.isARepeat else { return true }
                    if let last = self.lastQuitKey, event.timestamp - last < 1.2 {
                        self.lastQuitKey = nil
                        NSApp.terminate(nil)
                    } else {
                        self.lastQuitKey = event.timestamp
                        Self.sharedState?.showToast("Press ⌘Q again to quit")
                    }
                    return true
                }
                self.lastQuitKey = nil
                guard let app = Self.sharedState, !app.showSettings, !app.showSearch,
                      let window = event.window, window === app.documentWindow,
                      window.attachedSheet == nil else { return false }
                let keys = modifiers
                let key = letter
                if keys == .command && (key == "k" || event.keyCode == 40) {
                    app.showSearch = true
                    return true
                }
                guard app.screen == .studio, (window.firstResponder as? NSTextView)?.isFieldEditor != true,
                      key == "z" else { return false }
                switch keys {
                case .command: app.undoTranscript()
                case [.command, .shift]: app.redoTranscript()
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
        NSApp.activate(ignoringOtherApps: true)
        #if RAVAA_REVIEW
        // Only explicitly isolated runs may seed sample data or exercise destructive tests.
        guard AppPaths.hasExplicitSupportPath else { return }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let dir = args[i + 1]
            let mode = args.firstIndex(of: "--snapshot-mode").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "core"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                Task { @MainActor in await SnapshotRunner.run(dir: dir, mode: mode) }
            }
        } else if args.contains("--selftest-ui") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                Task { @MainActor in await SnapshotRunner.selfTest() }
            }
        }
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let media = urls.filter { !$0.hasDirectoryPath }
        guard !media.isEmpty else { return }
        DispatchQueue.main.async {
            AppDelegate.sharedState?.addMediaURLs(media)
            if let app = AppDelegate.sharedState, let id = app.jobs.last?.id { app.showJob(id) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app = AppDelegate.sharedState else { return .terminateNow }
        guard app.recoveryWork == nil, app.flushSave() else { return .terminateCancel }
        guard app.liveStatus.isActive || app.liveSaving || app.hasPendingTake else { return .terminateNow }
        app.go(.live)
        let alert = NSAlert()
        alert.alertStyle = .warning
        if app.hasPendingTake && !app.liveSaving {
            alert.messageText = app.t("live.confirmQuit")
            alert.informativeText = app.t("live.confirmDiscardBody")
            alert.addButton(withTitle: app.t("live.save"))
            alert.addButton(withTitle: app.t("common.cancel")).keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: app.t("live.discard")).hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                Task { @MainActor in
                    let saved = await app.saveLiveTake()
                    sender.reply(toApplicationShouldTerminate: saved != nil)
                }
                return .terminateLater
            case .alertThirdButtonReturn:
                return app.discardLiveTake() ? .terminateNow : .terminateCancel
            default: return .terminateCancel
            }
        }
        let canStop = app.liveStatus == .listening || app.liveStatus == .paused
        alert.messageText = app.t(canStop ? "live.stopFirst" : "live.finishFirst")
        alert.addButton(withTitle: app.t("live.keepOpen"))
        if canStop { alert.addButton(withTitle: app.t("live.stopReview")) }
        if alert.runModal() == .alertSecondButtonReturn { app.stopLive() }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let studioKeys { NSEvent.removeMonitor(studioKeys) }
        AppDelegate.sharedState?.flushSave()
        AppDelegate.sharedState?.captureStopOnQuit()
    }
}

/// Configures the hosting NSWindow: full-size content, draggable background, dark titlebar blending.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            // Disable AppKit frame autosave in addition to the separate SwiftUI
            // preferences domain used by the review bundle.
            if AppPaths.isIsolated { w.setFrameAutosaveName("") }
            AppDelegate.sharedState?.documentWindow = w
            w.title = "Ravaa"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            w.styleMask.insert(.fullSizeContentView)
            w.isMovableByWindowBackground = true
            w.tabbingMode = .disallowed
            w.backgroundColor = .windowBackgroundColor
            let ready = AppDelegate.sharedState?.workspaceReady == true
            w.minSize = ready ? NSSize(width: 1000, height: 660) : NSSize(width: 540, height: 390)
            if !ready {
                w.maxSize = NSSize(width: 700, height: 450)
                w.setContentSize(NSSize(width: 700, height: 450))
            }
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct AppCommands: Commands {
    private var _app: SwiftUI.ObservedObject<AppState>
    private var app: AppState { _app.wrappedValue }

    init(app: AppState) {
        _app = SwiftUI.ObservedObject(wrappedValue: app)
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Ravaa") { app.showAbout = true }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { app.go(.settings) }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(after: .undoRedo) {
            Button("Search Ravaa") { app.showSearch = true }.keyboardShortcut("k", modifiers: .command)
                .disabled(app.showSettings || app.showSearch || app.showRecovery || app.exportSheet)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(app.tOr("studio.undo", "Undo", "واگرد")) { app.undoTranscript() }
                .keyboardShortcut("z", modifiers: .command)
            Button(app.tOr("studio.redo", "Redo", "ازنو")) { app.redoTranscript() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button(app.t("live.new")) { app.go(.live); if app.screen == .live { app.beginNewLiveRecording() } }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(app.liveStatus.isActive || app.liveSaving || app.modelsInTransition || app.showRecovery)
            if app.postponedRecovery {
                Button(app.t("recovery.menu")) { Task { await app.discoverRecordings() } }
                    .disabled(app.liveStatus.isActive || app.liveSaving || app.hasPendingTake || app.modelsInTransition)
            }
            Button(app.t("media.importAction")) { app.importPanel() }
                .keyboardShortcut("o", modifiers: .command)
            Button(app.tOr("library.importBackup", "Import Transcript Backup…", "ورود پشتیبان متن…")) { app.importBackupPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button(app.t("studio.newTranscript")) { app.newEmptyTranscript() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .saveItem) {
            Button(app.t("common.save")) { app.flushSave() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(app.screen != .studio || app.saveState == .saved)
            Divider()
            Button(app.t("studio.exportTitle") + "…") { app.exportSelected() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(app.outputProject == nil)
            Button(app.tOr("library.backupExport", "Export Transcript Backup…", "خروجی پشتیبان متن…")) { app.exportBackupPanel() }
                .disabled(app.selectedProject == nil || app.screen == .live)
            Divider()
            Menu(app.tOr("copy.transcriptAs", "Copy Transcript As", "رونوشت متن به‌صورت")) {
                transcriptCopyCommands
            }
            .disabled(app.outputProject == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(app.t("studio.findTranscript")) { app.openFind() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(app.selectedProject == nil)
            Button(app.t("studio.findReplace")) { app.openFind(replace: true) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(app.selectedProject == nil)
            Button(app.t("studio.replaceAll")) { app.replaceAllInTranscript() }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(app.screen != .studio || app.selectedProject == nil || app.findText.isEmpty)
        }
        CommandGroup(after: .toolbar) {
            Button(app.sidebarCollapsed ? app.t("nav.expand") : app.t("nav.collapse")) { app.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Divider()
            ForEach(Array(Screen.allCases.enumerated()), id: \.offset) { idx, s in
                Button(app.t(s.navKey)) { app.go(s) }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
            }
            Divider()
            Picker(app.t("settings.theme"), selection: app.binding(\.theme)) {
                Text(app.t("settings.system")).tag(ThemeMode.system)
                Text(app.t("settings.light")).tag(ThemeMode.light)
                Text(app.t("settings.dark")).tag(ThemeMode.dark)
            }
        }
        CommandMenu(app.t("models.title")) {
            Button(app.t("models.checkUpdates")) { app.go(.models); app.checkModelUpdates() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(app.checkingUpdates || app.modelsInTransition)
            Divider()
            Button(app.t("models.verify")) { app.verifyAllInstalled() }.disabled(!app.canChangeModels)
        }
        CommandGroup(replacing: .help) {
            Button("TinyASR on GitHub") { NSWorkspace.shared.open(URL(string: AppInfo.upstreamRepo)!) }
            Button("TinyASR model source on Hugging Face") { NSWorkspace.shared.open(URL(string: "https://huggingface.co/\(AppInfo.hfRepo)")!) }
            Divider()
            Button("View Licences and Source Offer") { app.showLicences = true }
        }
    }

    /// Menu-bar copy profiles. ⌘C remains the standard selection copy; these shortcuts only target whole
    /// transcripts and use non-conflicting modifier combinations (⇧⌘C, ⌥⌘C, ⌥⇧⌘C, ⇧⌘T, ⇧⌘S, ⇧⌘M, ⌥⌘S/V/B).
    @ViewBuilder private var transcriptCopyCommands: some View {
        Button(app.t(TranscriptCopyKind.cleanText.titleKey)) { _ = app.copyTranscript(kind: .cleanText) }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        Button(app.t(TranscriptCopyKind.paragraphs.titleKey)) { _ = app.copyTranscript(kind: .paragraphs) }
            .keyboardShortcut("c", modifiers: [.command, .option])
        Button(app.t(TranscriptCopyKind.continuous.titleKey)) { _ = app.copyTranscript(kind: .continuous) }
            .keyboardShortcut("c", modifiers: [.command, .option, .shift])
        Divider()
        Button(app.t(TranscriptCopyKind.timestamps.titleKey)) { _ = app.copyTranscript(kind: .timestamps) }
            .keyboardShortcut("t", modifiers: [.command, .shift])
        Button(app.t(TranscriptCopyKind.speakers.titleKey)) { _ = app.copyTranscript(kind: .speakers) }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!(app.outputProject.map { TranscriptClipboard.hasSpeakers($0) } ?? false))
        Divider()
        Button(app.t(TranscriptCopyKind.markdown.titleKey)) { _ = app.copyTranscript(kind: .markdown) }
            .keyboardShortcut("m", modifiers: [.command, .shift])
        Divider()
        Button(app.t(TranscriptCopyKind.srt.titleKey)) { _ = app.copyTranscript(kind: .srt) }
            .keyboardShortcut("s", modifiers: [.command, .option])
        Button(app.t(TranscriptCopyKind.vtt.titleKey)) { _ = app.copyTranscript(kind: .vtt) }
            .keyboardShortcut("v", modifiers: [.command, .option])
        Button(app.t(TranscriptCopyKind.sbv.titleKey)) { _ = app.copyTranscript(kind: .sbv) }
            .keyboardShortcut("b", modifiers: [.command, .option])
        if app.selectedSegmentIDs.count > 1 {
            Divider()
            Button(app.t("copy.selected", ["n": app.num(app.selectedSegmentIDs.count)])) { _ = app.copySelectedSegments(kind: .cleanText) }
        }
    }
}
