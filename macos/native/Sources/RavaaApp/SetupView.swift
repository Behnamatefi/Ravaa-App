import SwiftUI
import AVFoundation
import RavaaKit

struct SetupView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.colorScheme) private var scheme
    private var step: Int { min(2, app.setupStep) }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3) { index in
                    Capsule().fill(index <= step ? Theme(scheme: scheme).accent : Color.secondary.opacity(0.18)).frame(height: 4)
                }
            }.padding(.horizontal, 32).padding(.vertical, 14)
                .accessibilityElement().accessibilityLabel("Step \(step+1) of 3")
            if app.modelsProvisioning {
                Spacer()
                ProgressView("Checking installed models…")
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        switch step {
                        case 0:
                            Image(systemName: "waveform").font(.system(size: 60, weight: .medium))
                                .foregroundStyle(Theme(scheme: scheme).accent).padding(.top, 12).accessibilityHidden(true)
                            Text("Welcome to Ravaa").font(.largeTitle.bold())
                            Text("Transcribe meetings and identify speakers on your Mac. Your audio and transcripts stay here.")
                                .font(.title3).frame(maxWidth: 410)
                            Text("Connect to the internet once to download the starter models. Then work offline.")
                                .foregroundStyle(.secondary).frame(maxWidth: 390)
                        case 1:
                            PackList(setup: true)
                        default:
                            Image(systemName: "mic.circle.fill").font(.system(size: 56)).foregroundStyle(Theme(scheme: scheme).accent).padding(.top, 10)
                            Text("macOS Permissions").font(.title.bold())
                            Text("Microphone access is only needed for live recording. You can import files without it.")
                                .foregroundStyle(.secondary).frame(maxWidth: 390)
                            MicrophoneAccess().padding(.top)
                        }
                    }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.bottom, 18)
                }
                Divider()
                HStack {
                    if step > 0 {
                        Button("Back") {
                            app.advancingSetup = false
                            app.applySettings { $0.setupStep = step - 1 }
                        }
                    }
                    Spacer()
                    Button(["Continue", "Download & Continue", "Finish Setup"][step]) {
                        switch step {
                        case 0: app.applySettings { $0.setupStep = 1 }
                        case 1: app.downloadStarter()
                        default: app.enterWorkspace()
                        }
                    }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(step == 2 && !app.requiredReady)
                }.controlSize(.large).padding(.horizontal, 28).padding(.vertical, 12)
            }
        }.background(Theme(scheme: scheme).content).tint(Theme(scheme: scheme).accent)
    }
}

struct MicrophoneAccess: View {
    @State private var status = AVCaptureDevice.authorizationStatus(for: .audio)
    private func refresh() { status = AVCaptureDevice.authorizationStatus(for: .audio) }
    private var label: String {
        switch status {
        case .authorized: return "Granted"
        case .notDetermined: return "Not requested"
        case .restricted: return "Restricted"
        default: return "Denied"
        }
    }
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Microphone Access", systemImage: "mic").font(.headline)
                    Spacer()
                    Text(label).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Grant Access") {
                        Task { _ = await AVCaptureDevice.requestAccess(for: .audio); refresh() }
                    }.disabled(status != .notDetermined)
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                    Button("Refresh Status", action: refresh)
                }.controlSize(.small)
            }.padding(10)
        }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }
}

private func fileSize(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

struct PackList: View {
    @EnvironmentObject var app: AppState
    let setup: Bool
    @State private var search = ""
    private var ids: [String] {
        Starter.required + Catalog.shared.models.map(\.id).filter { !Starter.required.contains($0) }
    }
    private func name(_ id: String) -> String {
        switch id {
        case "core": return "Core · Voice activity, language detection and paragraphs"
        case "community-1": return "Community-1 · Speaker separation"
        case "en-fa": return "English · Includes Persian"
        case "fa": return "Persian v2"
        default: return app.catalogModel(id)?.nameEn ?? id
        }
    }
    var body: some View {
        let selected = app.starterSelection.intersection(ids)
        let total = selected.reduce(0) { $0 + Starter.bytes($1) }
        VStack(alignment: .leading, spacing: setup ? 5 : 16) {
            if setup {
                HStack {
                    Text("Download Starter Models").font(.title2.bold())
                    Spacer()
                    Text(fileSize(total) + " selected").foregroundStyle(.secondary)
                }
            } else {
                Toggle("Auto Update", isOn: Binding(get: { app.updatesEnabled }, set: app.setAutoUpdate))
                    .toggleStyle(.switch).controlSize(.small)
                HStack {
                    Button("Check Now") { app.checkModelUpdates() }.disabled(app.checkingUpdates)
                    Button("Update All") { for id in app.availableUpdates { app.enqueuePack(id) } }
                        .disabled(app.availableUpdates.isEmpty)
                    if app.checkingUpdates { ProgressView().controlSize(.small) }
                }
                Text("Last successful check · \(app.settings.lastCheck?.formatted() ?? "Never")")
                Text("Next check · \(app.updatesEnabled ? app.settings.nextCheck?.formatted() ?? "Due" : "Off")")
                if let error = app.settings.checkError { Text(error).foregroundStyle(.red) }
            }
            ForEach([true, false], id: \.self) { required in
                let group = ids.filter { id in
                    Starter.required.contains(id) == required && (required ||
                    search.isEmpty || (name(id) + " " + id).localizedCaseInsensitiveContains(search) || app.catalogModel(id)?.langs.contains(where: { $0.native.localizedCaseInsensitiveContains(search) }) == true)
                }
                if !required || !group.isEmpty {
                    Text(required ? "Required" : "Optional").font(app.font(setup ? 14 : 16, .semibold)).padding(.top, setup ? 4 : 12)
                    if !required {
                        TextField("Search models and languages", text: $search).textFieldStyle(.roundedBorder)
                    }
                    ForEach(group, id: \.self) { id in
                        PackItem(id: id, title: name(id), required: required, setup: setup)
                        Divider()
                    }
                }
            }
        }.multilineTextAlignment(.leading)
    }
}

private struct PackItem: View {
    @EnvironmentObject var app: AppState
    let id: String
    let title: String
    let required: Bool
    let setup: Bool

    var body: some View {
        let installed = app.verifiedPacks.contains(id)
        let record = app.installedModel(id)
        let transfer = app.transfers[id]
        let busy = app.installationTasks[id] != nil || transfer?.phase == "Queued"
        let update = app.availableUpdates.contains(id)
        let version = id == "community-1" ? LocalCommunity().version : Catalog.shared.pinnedRevision
        let latest = id == "community-1" ? app.settings.communityAvailable ?? version :
            (app.updateCache?.packs[id] == nil ? version : app.updateCache?.release.revision ?? version)
        let bytes = update ? app.updateCache?.packs[id]?.gzBytes ?? Starter.bytes(id) : Starter.bytes(id)
        let phase = busy || transfer?.error != nil || transfer?.phase == "Cancelled" ? transfer?.phase ?? "Queued" :
            update ? "Update Available" : installed ? "Installed" : "Not installed"
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                if setup && !required {
                    Toggle(title, isOn: Binding(get: { app.starterSelection.contains(id) }, set: { selected in
                        var ids = app.starterSelection
                        if selected { ids.insert(id) } else { ids.remove(id) }
                        app.applySettings { $0.starterPacks = ids }
                    })).labelsHidden().disabled(required || busy || installed)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    if !setup || busy || transfer?.error != nil || installed {
                        Text(phase).font(.caption).foregroundStyle(.secondary)
                    }
                    if !setup {
                        let active = record?.meta.upstreamRevision ?? record?.meta.sha256 ?? version
                        Text("Installed \(installed ? String(active.prefix(10)) : "—") · Available \(latest.prefix(10))").font(.caption.monospaced())
                    }
                    if id == "community-1" && latest != version {
                        Text("A newer model needs a compatible Ravaa catalog. The verified version stays active.").font(.caption)
                    }
                    if !setup && !busy, let transfer, transfer.bytes > 0 {
                        Text("\(transfer.bytes.formatted()) bytes transferred").font(.caption)
                    }
                    if busy {
                        ProgressView(value: Double(min(bytes,transfer?.bytes ?? 0)), total: Double(max(1,bytes)))
                        Text("\((transfer?.bytes ?? 0).formatted()) / \(bytes.formatted()) bytes").font(.caption)
                    }
                    if id != "core" && id != "community-1" && !app.verifiedPacks.contains("core") && busy {
                        Text("Waiting for Core installation.").font(.caption)
                    }
                    if let error = transfer?.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
                }
                Spacer()
                Text(fileSize(bytes)).foregroundStyle(.secondary)
                if busy {
                    Button("Cancel") { app.cancelPack(id) }.disabled(app.installingModelID == id)
                } else {
                    if phase == "Failed" || phase == "Cancelled" {
                        Button("Retry") { app.enqueuePack(id) }
                    } else if !setup && (!installed || update) {
                        Button(update ? "Update" : "Download") { app.enqueuePack(id) }
                    }
                    if let record, !setup {
                        Menu {
                            Button("Verify") { app.verifyModel(id) }.disabled(!app.canChangeModels)
                            if record.hasBackup { Button("Roll Back") { app.modelDecision = .rollback(id) }.disabled(!app.canChangeModels) }
                            Button("Remove", role: .destructive) { app.modelDecision = .remove(id) }
                                .disabled(required || !app.canChangeModels || app.jobs.contains { $0.status == .choosing && $0.modelId == id })
                        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Manage \(title)")
                    }
                }
            }
        }.controlSize(.small)
    }
}
