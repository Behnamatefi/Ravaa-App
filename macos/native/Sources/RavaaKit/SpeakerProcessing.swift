import Foundation

public protocol Transcriber: Sendable {
    func transcribeFile(modelId: String, language: String, beam: UInt32, hints: String?,
                        source: PCMSource, token: CancelToken,
                        progress: (@Sendable (Double, Double) -> Void)?) async throws -> FileTranscriptionResult
}

extension AsrEngine: Transcriber {}

public protocol ProjectRepository: Sendable {
    func saveCheckpoint(_ project: Project) throws
}

extension ProjectStore: ProjectRepository {}

public struct SpeakerSpan: Codable, Equatable, Sendable {
    public let start: Int
    public let end: Int
    public let speaker: Int

    public init(start: Int, end: Int, speaker: Int) {
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}

public struct Attribution: Codable, Equatable, Sendable {
    public let id: Int
    public let original: String
    public let start: Int
    public let end: Int
    public var automatic: Int?
    public var manual: String?
    public var turnID: String?
    public var overlap = false
    public var review = false
}

public struct SpeakerCheckpoint: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable { case transcribed, diarized, complete }
    public var stage: Stage = .transcribed
    public let raw: [AsrWord]
    public let asrVersion: String
    public var modelVersion: String?
    public var intervals: [SpeakerSpan] = []
    public var words: [Attribution] = []
    public var aliases: [Int: String] = [:]
    public var failure: String?
    public var revisionRoot: String?
    public var requestedLanguage: String?
    public var twoSpeakers: Bool?
    public var speakerCount: Int?
    public var separationEnabled: Bool?
    public var coreRevision: String?

    public init(raw: [AsrWord], modelID: String) {
        self.raw = raw
        coreRevision = Catalog.shared.pinnedRevision
        asrVersion = ModelStore.shared.readMeta(modelID)?.sha256 ?? modelID
    }

    public func marks(for segment: Segment) -> [Attribution] {
        let linked = segment.words.compactMap { word -> Attribution? in
            guard let id = word.attributionID, words.indices.contains(id) else { return nil }
            return words[id]
        }
        return linked.isEmpty ? words.filter { $0.turnID == segment.id } : linked
    }

    public mutating func setManual(_ label: String, segment: Segment) {
        for mark in marks(for: segment) where words.indices.contains(mark.id) {
            words[mark.id].manual = label
        }
    }
}

public protocol Diarizer: Sendable {
    var version: String { get }
    func intervals(_ source: PCMSource, speakerCount: Int?, token: CancelToken,
                   progress: @escaping @Sendable (Double) -> Void) throws -> [SpeakerSpan]
}

public protocol AlignmentEngine: Sendable {
    func align(_ project: Project, token: CancelToken) throws -> Project
}

public struct WordAlignment: AlignmentEngine {
    public init() {}

    public func align(_ project: Project, token: CancelToken) throws -> Project {
        guard var state = project.speakers, state.stage == .diarized else { return project }
        guard !project.segments.contains(where: { $0.edited || $0.speaker != nil || $0.text != $0.originalText ||
                  $0.start != $0.originalStart || $0.end != $0.originalEnd }),
              project.cues == nil,
              project.segments.flatMap(\.words) == segmentsFromWords(state.raw).flatMap(\.words) else {
            throw EngineError("Transcript or labels changed. Keep your edits or duplicate the project before reprocessing.")
        }
        guard state.words.isEmpty, state.raw.allSatisfy({ $0.start.isFinite && $0.end.isFinite &&
                $0.start >= 0 && $0.end >= $0.start && $0.end <= Double(UInt32.max) }),
              state.intervals.allSatisfy({ $0.start >= 0 && $0.start < $0.end }) else {
            throw EngineError("Invalid speaker checkpoint.")
        }
        let spans = state.intervals
        var first = 0
        var turns: [Segment] = []
        var group: [Word] = []
        var label: String?
        var previous = 0
        func flush() {
            guard let start = group.first?.start, let end = group.last?.end else { return }
            var segment = Segment(start: start, end: end, text: wordsJoined(group), words: group,
                                  paraBreakBefore: true, refined: project.refined)
            segment.speaker = label
            for index in (state.words.count - group.count)..<state.words.count {
                state.words[index].turnID = segment.id
            }
            turns.append(segment)
            group.removeAll(keepingCapacity: true)
        }

        for item in state.raw where item.text != "\n" && item.text != "\n\n" && !item.text.isEmpty {
            if token.isCancelled { throw CancellationError() }
            let start = Int((item.start * 16000).rounded())
            let end = Int((item.end * 16000).rounded())
            let middle = start + (end - start) / 2
            if start < previous { first = 0 }
            previous = start
            while first < spans.count && spans[first].end <= start { first += 1 }
            var scores: [Int: Int] = [:]
            var midpoint = Set<Int>()
            var latest: [Int: Int] = [:]
            var word = Attribution(id: state.words.count, original: item.text, start: start, end: end)
            for span in spans[first...] {
                if span.start >= end { break }
                let left = max(start, span.start)
                let right = min(end, span.end)
                guard left < right else { continue }
                if latest.contains(where: { $0.key != span.speaker && $0.value > left }) {
                    word.overlap = true
                }
                let covered = latest[span.speaker] ?? left
                scores[span.speaker, default: 0] += max(0, right - max(left, covered))
                latest[span.speaker] = max(right, covered)
                if left <= middle && middle < right { midpoint.insert(span.speaker) }
            }
            let best = scores.values.max() ?? 0
            let winners = scores.keys.filter { scores[$0] == best }
            if winners.count == 1 { word.automatic = winners.first }
            else if midpoint.count == 1, let id = midpoint.first, winners.contains(id) { word.automatic = id }
            word.review = word.automatic == nil || scores.count > 1 || best < end - start
            let name = word.automatic.flatMap { state.aliases[$0] }
            if name != label || item.start - (group.last?.end ?? item.start) > 2.5 { flush() }
            label = name
            var display = Word(text: item.text, start: item.start, end: item.end, join: item.join)
            display.attributionID = word.id
            group.append(display)
            state.words.append(word)
        }
        flush()
        var result = project
        state.stage = .complete
        result.speakers = state
        if !turns.isEmpty {
            result.segments = turns
            result.snippet = makeSnippet(turns)
        }
        return result
    }
}

public actor SpeakerCoordinator {
    private let diarizer: any Diarizer
    private let alignment: any AlignmentEngine

    public init(diarizer: any Diarizer = LocalCommunity(), alignment: any AlignmentEngine = WordAlignment()) {
        self.diarizer = diarizer
        self.alignment = alignment
    }

    public func process(_ project: Project, source: PCMSource?, token: CancelToken,
                        repository: (any ProjectRepository)? = nil,
                        progress: @escaping @Sendable (Double) -> Void) throws -> Project {
        guard var state = project.speakers, state.stage != .complete else { return project }
        var current = project
        state.failure = nil
        do {
            if token.isCancelled { throw CancellationError() }
            if state.stage == .transcribed {
                guard let source else { throw AudioError.invalidMedia }
                let count = state.speakerCount ?? (state.twoSpeakers == true ? 2 : nil)
                if let count, !(1...10).contains(count) { throw EngineError("Invalid fixed speaker count.") }
                state.intervals = try diarizer.intervals(source, speakerCount: count, token: token, progress: progress)
                if state.intervals.isEmpty && !project.segments.isEmpty {
                    throw EngineError("No speaker activity detected.")
                }
                if token.isCancelled { throw CancellationError() }
                for span in state.intervals { state.aliases[span.speaker] = "Person \(span.speaker)" }
                state.modelVersion = diarizer.version
                state.stage = .diarized
                current.speakers = state
                try repository?.saveCheckpoint(current)
            }
            current = try alignment.align(current, token: token)
        } catch {
            state.failure = token.isCancelled ? "Speaker identification cancelled." : error.localizedDescription
            current.speakers = state
        }
        try repository?.saveCheckpoint(current)
        return current
    }
}
