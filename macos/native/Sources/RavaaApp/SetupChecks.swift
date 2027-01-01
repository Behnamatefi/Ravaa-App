#if RAVAA_REVIEW
import AppKit
import AVFoundation
import RavaaKit

extension SnapshotRunner {
    static func setupChecks(_ app: AppState, out: URL, mode: String) async {
        guard AppPaths.hasExplicitSupportPath, AppPaths.supportDir.lastPathComponent.hasPrefix("gui-setup-"),
              let fixture = ProcessInfo.processInfo.environment["RAVAA_TEST_MEDIA"] else { exit(2) }
        let initial = AVCaptureDevice.authorizationStatus(for: .audio)
        var passed: [String] = []
        func check(_ value: Bool, _ name: String) throws {
            guard value else { throw EngineError(name) }
            passed.append(name)
        }
        func wait(_ name: String, _ predicate: () -> Bool) async throws {
            for _ in 0..<1800 {
                if predicate() { passed.append(name); return }
                await sleep(100)
            }
            throw EngineError(name)
        }
        do {
            try await wait("Verified local state") { !app.modelsProvisioning }
            let file = URL(fileURLWithPath: fixture)
            switch mode {
            case "setup-playback":
                try check(app.workspaceReady && app.projects.isEmpty, "Fresh playback test")
                let words = [Word(text: "First", start: 0, end: 0.1), Word(text: "second", start: 0.8, end: 1.0)]
                let row = Segment(start: 0, end: 1, text: "First second", words: words, paraBreakBefore: true)
                let project = Project(name: "Playback", kind: .audio, sourceName: file.lastPathComponent,
                                      mediaPath: file.path, duration: 4, segments: [row])
                try app.projectStore.save(project)
                app.refreshProjects()
                app.openProject(project.id)
                try await wait("Playback ready") { app.playback.hasAudio }
                let tv = TimedTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
                tv.string = row.text
                tv.sync(row, player: app.playback)
                app.playback.play()
                try await wait("Playback running") { app.playback.seconds >= 0.25 }
                try check(tv.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil, "Highlight persists through silence")
                try await wait("Second word") { app.playback.seconds >= 0.85 }
                try check(tv.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 6, effectiveRange: nil) != nil, "Highlight advances")
                app.playback.pause()
                try await wait("Paused") { !app.playback.playing }
                app.playback.seek(to: 0)
                try await wait("Rewind") { app.playback.seconds == 0 }
                try check(app.playback.highlightedSegment(at: 0.6) == row.id, "No missing segment in gap")
                app.go(.live)
                app.addMediaURLs([file])
                guard let job = app.jobs.last else { throw EngineError("Missing import") }
                app.showJob(job.id)
                app.cancelJob(job.id)
                try await wait("Cancellation settled") { !app.queueProcessing }
                try check(app.jobs.last?.status == .cancelled && app.errorMessage == nil, "No error after cancellation")
                app.retryJob(job.id)
                try await wait("Retry completed") { app.jobs.last?.status == .done }
            case "setup-design":
                try check(app.workspaceReady && app.projects.isEmpty, "Isolated workspace")
                let qa = PhaseFourChecks(app, out, fixtures: file.deletingLastPathComponent(), media: file)
                await qa.size(1100, 720, sidebar: 224)
                app.go(.live)
                for theme in [ThemeMode.dark, .light] {
                    app.applySettings { $0.theme = theme }
                    let name = theme == .dark ? "dark" : "light"
                    try await qa.snap("ready-" + name, after: 500)
                    var job = MediaJob(name: "Interview.m4a", url: file, kind: .audio, container: "M4A")
                    job.status = .transcribing
                    job.progress = 0.35
                    app.jobs = [job]
                    app.showJob(job.id)
                    try await qa.snap("processing-" + name, after: 450)
                    app.cancelJob(job.id)
                    try check(app.jobs.first?.status == .cancelled && app.errorMessage == nil, "Cancelled without error")
                    try await qa.snap("cancelled-" + name, after: 350)
                    app.navigate(back: true)
                    try check(app.screen == .live, "Back to capture")
                    app.navigate(back: false)
                    try check(app.screen == .media && app.selectedJobID == job.id, "Forward to selected job")
                    app.removeJob(job.id)
                    try check(app.screen == .live && app.jobs.isEmpty, "Removing the last job returns to Transcribe")
                }
                try await qa.speakerEditing()
                passed += qa.checks
                guard let projectID = app.selectedProjectID else { throw EngineError("Missing test project") }
                app.unreadProjects.insert(projectID)
                app.go(.library)
                app.openProject(projectID)
                try check(!app.unreadProjects.contains(projectID) && UIStateStore.load().unreadProjects?.contains(projectID) == false, "Opening clears unread")
                try await qa.snap("studio-light", after: 450)
                app.applySettings { $0.theme = .dark }
                try await qa.snap("studio-dark", after: 450)
                app.go(.settings)
                try check(app.showSettings && app.screen == .studio, "Settings modal preserves editor")
                await capture(to: out, name: "settings-dark")
                app.applySettings { $0.theme = .light }
                await capture(to: out, name: "settings-light")
                app.showSettings = false
                await sleep(350)
                app.showSearch = true
                await capture(to: out, name: "search-light")
                app.showSearch = false
                await sleep(350)
                app.go(.library)
                try await qa.snap("library-light", after: 450)
                app.newGroupName = "Interviews"
                app.createChatGroup()
                guard let group = app.chatGroups.last else { throw EngineError("Missing project") }
                try check(app.moveChat(projectID, to: group.id), "Move to project")
                app.refreshProjects()
                try check(app.chatMembership[projectID] == group.id, "Project membership survives reload")
                try await qa.snap("groups", after: 350)
                app.libraryGroupID = group.id
                try await qa.snap("inside", after: 350)
                app.collapsedGroups.insert(group.id)
                try await qa.snap("group-collapsed", after: 350)
                app.toggleSidebar()
                try await qa.snap("sidebar-hidden", after: 350)
                app.toggleSidebar()
                try check(app.moveChat(projectID, to: nil), "Remove from project")
                app.refreshProjects()
                try check(app.chatMembership[projectID] == nil && app.selectedProjectID == projectID, "Chat retained")
            case "setup-speakers":
                try check(app.workspaceReady && app.projects.isEmpty, "Isolated workspace")
                let qa = PhaseFourChecks(app, out, fixtures: file.deletingLastPathComponent(), media: file)
                await qa.size()
                try await qa.speakerEditing()
                passed += qa.checks
                app.go(.library)
                try await qa.snap("library-grid", after: 500)
                app.libraryKinds = [.audio, .recording]
                try check(app.filteredProjects.count == 1, "Multiple types include audio")
                app.libraryKinds.remove(.audio)
                try check(app.filteredProjects.isEmpty, "Excluded type hidden")
                app.libraryKinds = []
                try check(app.filteredProjects.isEmpty, "All off hides every project")
                app.libraryKinds = Set(ProjectKind.allCases)
                try check(app.filteredProjects.count == 1, "All restores every project")
            case "setup-first":
                try check(!app.workspaceReady && app.setupStep == 0 && app.updatesEnabled, "Welcome with automatic updates")
                try check(app.starterSelection == Set(Starter.required) && app.verifiedPacks.isEmpty, "Only required models selected")
                await capture(to: out, name: "welcome")
                app.go(.studio)
                app.addMediaURLs([file])
                app.enterWorkspace()
                try check(!app.workspaceReady && app.jobs.isEmpty && app.pendingImports.count == 1, "Navigation and imports gated")
                app.applySettings { $0.setupStep = 1 }
                await capture(to: out, name: "starter-defaults")
                app.applySettings { $0.starterPacks = ["ar"] }
                app.setAutoUpdate(false)
                await capture(to: out, name: "models")
                app.downloadStarter()
                try await wait("Offline failures settle") { app.installationTasks.isEmpty }
                try check(app.setupStep == 1 && !app.requiredReady && app.transfers["core"]?.error != nil, "Failed install does not advance")
                await capture(to: out, name: "retry")
            case "setup-retry":
                try check(app.setupStep == 1 && !app.updatesEnabled && app.starterSelection.contains("ar"), "Step, choice and opt-out restored")
                app.applySettings { $0.starterPacks = [] }
                app.downloadStarter()
                await capture(to: out, name: "transfers", after: 800)
                try check(app.installationTasks.count <= 2, "Bounded concurrent queue")
                try await wait("Starter downloads completed") { app.installationTasks.isEmpty }
                try check(app.setupStep == 2 && app.requiredReady && !app.verifiedPacks.contains("fa"), "Required hashes and runtime loads")
                app.applySettings { $0.setupStep = 1 }
                app.downloadStarter()
                try check(app.setupStep == 2 && app.installationTasks.isEmpty, "Back preserves completed assets")
                await capture(to: out, name: "permissions")
            case "setup-finish":
                try check(!app.workspaceReady && app.setupStep == 2 && app.requiredReady, "Resume at permissions offline")
                app.addMediaURLs([file])
                app.enterWorkspace()
                try await wait("Deferred import completed offline") { app.jobs.first?.status == .done }
                try check(app.projects.first?.speakers?.stage == .complete && (app.projects.first?.wordCount ?? 0) > 0, "Offline recognition and speakers")
                try check((try? app.store.remove("en-fa")) == nil, "Required removal refused")
                app.go(.models)
                try check(app.pickModel(forLanguage: "fa") == "en-fa", "Persian available in English pack")
                app.applySettings { $0.disabledLanguages = ["fa"] }
                try check(!app.languageChoices().contains { $0.id == "fa" }, "Disabled language hidden")
                app.applySettings { $0.disabledLanguages = [] }
                await capture(to: out, name: "settings-models")
                app.go(.settings)
                for section in [SettingsSection.transcription, .recording, .subtitles, .storage] {
                    app.settingsSection = section
                    await capture(to: out, name: "settings-" + section.rawValue)
                }
            case "setup-reopen":
                try check(app.workspaceReady && !app.updatesEnabled && app.projects.count == 1, "Offline reopen and explicit off")
                app.applySettings { $0.nextCheck = .distantPast }
                app.checkIfDue()
                try check(!app.checkingUpdates, "Opt-out prevents automatic checks")
                app.setAutoUpdate(true)
                app.checkIfDue()
                try await wait("Overdue offline attempt finished") { !app.checkingUpdates }
                try check(app.settings.checkFailures == 1 && (app.settings.nextCheck ?? .distantPast) > Date(), "Missed checks coalesce and back off")
                app.setAutoUpdate(false)
                app.setAutoUpdate(true)
                app.enqueuePack("en-fa", automatic: true)
                app.setAutoUpdate(false)
                try await wait("Automatic transfer cancelled") { app.installationTasks.isEmpty }
                try check(app.transfers["en-fa"]?.phase == "Cancelled" && app.installedModel("en-fa")?.hasBackup == false, "Cancellation prevents activation")
                app.applySettings { $0.speakerCount = 4; $0.fileRetries = 1 }
                try check(app.speakerCount == 4, "Fixed speaker count propagated")
                app.applySettings { $0.parallelJobs = 2; $0.separateSpeakers = false; $0.subtitleOffset = 1.25 }
                app.addMediaURLs([file, file])
                try check(app.jobs.allSatisfy { $0.speakerCount == 4 && $0.retries == 1 }, "Queue options snapshotted")
                app.applySettings { $0.subtitleOffset = 0 }
                try await wait("Two file jobs finished") { app.jobs.filter { $0.status == .done }.count == 2 }
                try check(app.projects.filter { $0.offset == 1.25 && $0.speakers?.separationEnabled == false }.count == 2, "Per-job defaults retained")
                let discard = app.projects.first!
                let linked = discard.mediaPath
                app.deleteProject(discard.id)
                try check(linked != nil && !FileManager.default.fileExists(atPath: linked!) &&
                          FileManager.default.fileExists(atPath: file.path), "Only the owned media copy is deleted")
                app.openProject(app.projects.last!.id)
                await capture(to: out, name: "offline-workspace", after: 900)
                app.go(.media)
                await capture(to: out, name: "media", after: 600)
                app.go(.live)
                await capture(to: out, name: "live", after: 600)
                app.toggleSidebar()
                await capture(to: out, name: "collapsed", after: 600)
                app.toggleSidebar()
            case "setup-update":
                app.checkModelUpdates()
                try await wait("Manual model check while automatic updates disabled") { !app.checkingUpdates }
                try check(!app.updatesEnabled && app.settings.lastCheck != nil && app.settings.checkError == nil, "Manual check recorded")
                try check(app.settings.nextCheck!.timeIntervalSince(app.settings.lastCheck!) == 604800, "Next due in seven days")
                try check(app.updateCache?.packs.keys.sorted() == ["en-fa"], "No unselected packs in update cache")
                try check(app.settings.communityAvailable != nil, "Community-1 source checked")
                try check(Set(app.availableUpdates).isSubset(of: app.verifiedPacks), "Updates restricted to installed packs")
            default: throw EngineError("Unknown setup scenario")
            }
            try check(initial == AVCaptureDevice.authorizationStatus(for: .audio), "No permission request")
            try JSONEncoder().encode(passed).write(to: out.appendingPathComponent(mode + ".json"))
            print(mode, passed.count, "PASS")
            exit(0)
        } catch {
            print("FAIL", mode, error, app.transfers.mapValues { $0.error ?? $0.phase }, app.settings.checkError ?? "")
            exit(1)
        }
    }
}
#endif
