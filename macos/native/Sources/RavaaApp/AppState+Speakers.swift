import Foundation
import RavaaKit

extension AppState {
    func identifySpeakers(_ project: Project, source: PCMSource?, token: CancelToken) async throws -> Project {
        let id = project.id
        speakerTokens[id] = token
        speakerProgress[id] = 0
        defer {
            speakerTokens[id] = nil
            speakerProgress[id] = nil
        }
        return try await speakerCoordinator.process(project, source: source, token: token) { [weak self] fraction in
            Task { @MainActor in
                guard self?.speakerTokens[id] === token else { return }
                self?.speakerProgress[id] = fraction
            }
        }
    }

    func retrySpeakers() {
        guard !modelsInTransition, flushSave(), let project = selectedProject, let state = project.speakers,
              state.stage != .complete, speakerTokens[project.id] == nil else { return }
        let token = CancelToken()
        let id = project.id
        speakerTokens[id] = token
        speakerProgress[id] = 0
        Task {
            defer {
                speakerTokens[id] = nil
                speakerProgress[id] = nil
            }
            do {
                var source: PCMSource?
                if state.stage == .transcribed {
                    guard let path = project.mediaPath else { throw AudioError.invalidMedia }
                    let url = URL(fileURLWithPath: path)
                    let info = try await AudioDecoder.inspect(url: url, token: token)
                    let track = project.mediaAudioIndex.flatMap { index in info.streams.first { $0.audioIndex == index } }
                    guard project.mediaAudioIndex == nil || track != nil else { throw AudioError.unavailableTrack }
                    source = try await AudioDecoder.decode(url: url, streamIndex: track?.id, token: token, inspection: info).pcm
                    guard let source, abs(source.duration - project.duration) < 0.001 else {
                        throw EngineError("The source duration changed. Restore the original media.")
                    }
                }
                let updated = try await identifySpeakers(project, source: source, token: token)
                guard projects.first(where: { $0.id == id }) == project else {
                    throw EngineError("The project changed while identifying speakers. Your edits were kept.")
                }
                try projectStore.saveCheckpoint(updated)
                refreshProjects()
            } catch {
                if !token.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }
}
