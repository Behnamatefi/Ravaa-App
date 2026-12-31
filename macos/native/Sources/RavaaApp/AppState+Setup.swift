import AppKit
import RavaaKit

struct PackTransfer {
    var phase = "Queued"
    var bytes = 0
    var error: String?
    var automatic = false
}

extension AppState {
    var setupStep: Int { min(3, max(0, settings.setupStep ?? 0)) }
    var starterSelection: Set<String> {
        (settings.starterPacks ?? []).union(Starter.required)
    }
    var requiredReady: Bool { Set(Starter.required).isSubset(of: verifiedPacks) }
    var updatesEnabled: Bool { settings.autoUpdate ?? true }
    var availableUpdates: [String] {
        installedModels.filter { updateStatus(for: $0).state == .updateAvailable }.map(\.id)
    }

    func enterWorkspace() {
        guard !workspaceReady, !modelsProvisioning, requiredReady, setupStep >= 2 else { return }
        applySettings {
            $0.setupStep = 3
            if $0.nextCheck == nil { $0.nextCheck = Date().addingTimeInterval(604800) }
            if !verifiedPacks.contains($0.lastModel) { $0.lastModel = "en-fa"; $0.fileLanguage = "en" }
        }
        workspaceReady = true
        Task {
            await discoverRecordings()
            let files = pendingImports
            pendingImports.removeAll()
            if !files.isEmpty { addMediaURLs(files); go(.media) }
            checkIfDue()
        }
    }

    func downloadStarter() {
        guard setupStep == 1, !modelsProvisioning else { return }
        advancingSetup = true
        for id in Starter.required + starterSelection.subtracting(Starter.required).sorted() where !verifiedPacks.contains(id) {
            enqueuePack(id)
        }
        advanceIfReady()
    }

    private func advanceIfReady() {
        if advancingSetup && requiredReady && setupStep == 1 {
            advancingSetup = false
            applySettings { $0.setupStep = 2 }
        }
    }

    func enqueuePack(_ id: String, automatic: Bool = false) {
        guard Starter.required.contains(id) || catalogModel(id) != nil else {
            errorMessage = "Choose a supported language in Settings."
            return
        }
        guard installationTasks[id] == nil, !automatic || (updatesEnabled && verifiedPacks.contains(id)) else { return }
        transfers[id] = PackTransfer(automatic: automatic)
        pumpTransfers()
    }

    func cancelPack(_ id: String) {
        guard installingModelID != id else { return }
        installationTasks[id]?.cancel()
        transfers[id]?.phase = "Cancelled"
    }

    private func pumpTransfers() {
        let order = Starter.required + transfers.keys.filter { !Starter.required.contains($0) }.sorted()
        for id in order where installationTasks.count < 2 && transfers[id]?.phase == "Queued" && installationTasks[id] == nil {
            guard let job = transfers[id] else { continue }
            if id != "core" && id != "community-1" && !verifiedPacks.contains("core") { continue }
            installationTasks[id] = Task {
                defer {
                    installationTasks[id] = nil
                    pumpTransfers()
                    advanceIfReady()
                }
                do {
                    try Task.checkCancellation()
                    if job.automatic {
                        while liveStatus.isActive || activeJobCount > 0 || recoveryWork != nil || !speakerTokens.isEmpty {
                            try await Task.sleep(for: .seconds(1))
                        }
                    }
                    let update = availableUpdates.contains(id) ? updateCache : nil
                    let transfer = try Starter.Transfer(id, update: update)
                    transfers[id]?.phase = "Downloading"
                    try await transfer.download { bytes in
                        Task { @MainActor in
                            guard self.transfers[id]?.phase == "Downloading" else { return }
                            self.transfers[id]?.bytes = bytes
                        }
                    }
                    transfers[id]?.bytes = transfer.total
                    try Task.checkCancellation()
                    transfers[id]?.phase = "Verifying"
                    while liveStatus.isActive || queueProcessing || activeJobCount > 0 || !speakerTokens.isEmpty ||
                            recoveryWork != nil || installingModelID != nil || reloadingModels || !verifyingIDs.isEmpty {
                        try await Task.sleep(for: .milliseconds(250))
                    }
                    try Task.checkCancellation()
                    installingModelID = id
                    defer { installingModelID = nil }
                    transfers[id]?.phase = "Installing"
                    try await transfer.install()
                    if id == "core" { await engine.unloadAll() }
                    else { await engine.unloadModel(id) }
                    verifications[id] = nil
                    verifiedPacks.insert(id)
                    transfers[id]?.phase = "Installed"
                    refreshModels()
                } catch {
                    transfers[id]?.phase = Task.isCancelled ? "Cancelled" : "Failed"
                    if !Task.isCancelled { transfers[id]?.error = error.localizedDescription }
                }
            }
        }
    }

    func setAutoUpdate(_ enabled: Bool) {
        applySettings { $0.autoUpdate = enabled }
        if enabled { checkIfDue() }
        else {
            if automaticCheck { updateTask?.cancel() }
            for (id, transfer) in transfers where transfer.automatic && transfer.phase != "Installed" { cancelPack(id) }
        }
    }

    func checkIfDue() {
        guard workspaceReady, updatesEnabled, (settings.nextCheck ?? .distantPast) <= Date(),
              !liveStatus.isActive, activeJobCount == 0, installationTasks.isEmpty else { return }
        checkModelUpdates(automatic: true)
    }

    func checkModelUpdates(automatic: Bool = false) {
        guard workspaceReady, !checkingUpdates, !modelsInTransition else { return }
        automaticCheck = automatic
        checkingUpdates = true
        updateTask = Task {
            defer { checkingUpdates = false; updateTask = nil; automaticCheck = false }
            var errors: [String] = []
            do {
                let cache = try await store.checkForUpdates()
                try Task.checkCancellation()
                updateCache = cache
                if automatic && updatesEnabled {
                    for id in availableUpdates { enqueuePack(id, automatic: true) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                errors.append("TinyASR · " + error.localizedDescription)
            }
            do {
                let version = try await store.checkCommunityRevision()
                try Task.checkCancellation()
                applySettings { $0.communityAvailable = version }
            } catch {
                guard !Task.isCancelled else { return }
                errors.append("Community-1 · " + error.localizedDescription)
            }
            applySettings {
                if errors.isEmpty {
                    let now = Date()
                    $0.lastCheck = now
                    $0.nextCheck = now.addingTimeInterval(604800)
                    $0.checkFailures = 0
                    $0.checkError = nil
                } else {
                    let count = min(6, max(0, $0.checkFailures ?? 0) + 1)
                    $0.checkFailures = count
                    $0.nextCheck = Date().addingTimeInterval(min(86400, 3600 * pow(2, Double(count - 1))))
                    $0.checkError = errors.joined(separator: "\n")
                }
            }
            if !automatic && errors.isEmpty { showToast(availableUpdates.isEmpty ? "Compatible models are up to date." : "Updates available.") }
        }
    }
}
