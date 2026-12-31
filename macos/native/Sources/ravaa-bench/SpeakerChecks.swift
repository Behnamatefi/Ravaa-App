import Foundation
import RavaaKit

extension SelfTest {
    static func checkSpeakers(source: PCMSource, raw: [AsrWord], pack: URL) async throws {
        let store = ProjectStore.shared
        var project = Project(name: "Offline", kind: .audio, sourceName: "fixture",
                              duration: source.duration, segments: segmentsFromWords(raw))
        project.speakers = SpeakerCheckpoint(raw: raw, modelID: "fa")
        try store.save(project)
        let missing = SpeakerCoordinator(diarizer: LocalCommunity(folder: AppPaths.stagingDir))
        let failed = try await missing.process(project, source: source, token: CancelToken(), repository: store) { _ in }
        try check(failed.speakers?.failure != nil && failed.segments == project.segments, "missing pack retains transcript")
        let token = CancelToken()
        token.cancel()
        let stopped = try await missing.process(failed, source: source, token: token) { _ in }
        try check(stopped.speakers?.stage == .transcribed, "cancel keeps ASR checkpoint")
        let coordinator = SpeakerCoordinator(diarizer: LocalCommunity(folder: pack))
        let retry = try await coordinator.process(failed, source: source, token: CancelToken(), repository: store) { _ in }
        let loaded = try ProjectStore().load(project.id)
        try check(loaded?.speakers?.stage == .complete, "offline retry", retry.speakers?.failure ?? "")
        try check(loaded?.speakers == retry.speakers && loaded?.speakers?.raw == raw, "raw ASR round trip")
        try check(loaded?.segments.contains { $0.speaker == "Person 1" } == true, "stable speaker labels")
        try store.delete(project.id)
        try check((try? store.saveCheckpoint(retry)) == nil, "late checkpoint cannot resurrect deletion")

        let words = [AsrWord(text: "a", start: 0, end: 1), AsrWord(text: "b", start: 1, end: 2),
                     AsrWord(text: "c", start: 2, end: 3), AsrWord(text: "d", start: 3, end: 4),
                     AsrWord(text: "e", start: 7, end: 8)]
        project.segments = segmentsFromWords(words)
        var state = SpeakerCheckpoint(raw: words, modelID: "fa")
        state.stage = .diarized
        state.aliases = [1: "Person 1", 2: "Person 2"]
        state.intervals = [SpeakerSpan(start: 0, end: 24000, speaker: 1),
                           SpeakerSpan(start: 16000, end: 24000, speaker: 2),
                           SpeakerSpan(start: 32000, end: 40000, speaker: 1),
                           SpeakerSpan(start: 40000, end: 48000, speaker: 2),
                           SpeakerSpan(start: 112000, end: 128000, speaker: 2)]
        project.speakers = state
        let aligned = try await missing.process(project, source: nil, token: CancelToken()) { _ in }
        let marks = aligned.speakers?.words ?? []
        try check(marks.map(\.automatic) == [1, nil, 2, nil, 2] && marks[1].overlap && marks[3].review,
                  "tie, overlap, midpoint, gap and stable IDs")
        try check(aligned.segments.count == 5 && aligned.segments.flatMap(\.words).map(\.text) == words.map(\.text),
                  "speaker turns preserve short replies")
        project.segments[0].speaker = "Manual"
        let conflict = try await missing.process(project, source: nil, token: CancelToken()) { _ in }
        try check(conflict.segments == project.segments && conflict.speakers?.failure != nil,
                  "manual labels block destructive reprocessing")
    }
}
