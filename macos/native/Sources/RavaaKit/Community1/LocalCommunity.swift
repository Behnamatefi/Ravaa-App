import Foundation

public struct LocalCommunity: Diarizer {
    public let version = "a14e6c420d56e8472850649b016a486fd0acbe81"
    private let folder: URL
    public init(folder: URL = AppPaths.modelsDir.appendingPathComponent("community-1")) {
        self.folder = folder
    }

    public static let hashes = [
        "config.json": "6bf96d3f361ad1b5bcfbcf2bdf70a2072d211fefd875700231e1f3b2fb69e713",
        "embedding.mlmodelc/analytics/coremldata.bin": "f4b5ad2e2ea815e334acaf162fa42e999ecd9881ecac4166ff43d6bc1d9322d6",
        "embedding.mlmodelc/coremldata.bin": "3ad7a2f309143107fc5394f34592ce80482bf6dbe6831e0588cff44cbaa609e5",
        "embedding.mlmodelc/model.mil": "66d248aad00b3e103151097a9bbba558402933c0cf31c010f66b086ac94d7aaf",
        "embedding.mlmodelc/weights/weight.bin": "1019c1bb4472abfe705da19db3b5d0764adcb2d59dabf766fef74f0963f810f2",
        "plda.safetensors": "aff6294b68b66adcbc1c2a402b1379ecfdd98d8d759dc2cca62b5380babea359",
        "segmentation.mlmodelc/analytics/coremldata.bin": "44d83274cec5ccfe4a959eca359a89e4fd757b1872962449f2206784fb2031e5",
        "segmentation.mlmodelc/coremldata.bin": "5385e1af87712e3027ac96915d3b85de9450681e73ef355dfadd4b274cc9ba58",
        "segmentation.mlmodelc/model.mil": "8c0956cbbce7bac956cb85176fde28353a0d4a1e623f5621b6277b3d256ad0e8",
        "segmentation.mlmodelc/weights/weight.bin": "d2c1c75adec19e64ea732808839b6b8da2968a8a26b8aa3e170ef283df44a6ca",
    ]

    public static func validate(_ folder: URL) throws {
        guard #available(macOS 15, *) else { throw EngineError("Community-1 requires macOS 15 or later.") }
        for (name, hash) in hashes {
            guard try Hashing.sha256(fileAt: folder.appendingPathComponent(name)) == hash else {
                throw EngineError("Community-1 integrity check failed.")
            }
        }
        _ = try Community1DiarizationPipeline.fromLocal(directory: folder)
    }

    public static func repair(from source: URL) throws {
        let fm = FileManager.default
        let target = AppPaths.modelsDir.appendingPathComponent("community-1")
        let staged = AppPaths.modelsDir.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        for (name, digest) in hashes {
            let file = source.appendingPathComponent(name)
            let copy = staged.appendingPathComponent(name)
            guard file.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path + "/"),
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw EngineError("Invalid local model file.")
            }
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: copy)
            guard try Hashing.sha256(fileAt: copy) == digest else { throw EngineError("Community-1 integrity check failed.") }
        }
        try validate(staged)
        try Task.checkCancellation()
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staged, backupItemName: "community-1-" + UUID().uuidString,
                                     options: .withoutDeletingBackupItem)
        } else { try fm.moveItem(at: staged, to: target) }
    }

    public func intervals(_ source: PCMSource, speakerCount: Int? = nil, token: CancelToken,
                          progress: @escaping @Sendable (Double) -> Void) throws -> [SpeakerSpan] {
        guard #available(macOS 15, *) else { throw EngineError("Speaker identification requires macOS 15.") }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw EngineError("Community-1 is missing. Install the local model and retry.")
        }
        for (name, digest) in Self.hashes {
            if token.isCancelled { throw CancellationError() }
            guard try Hashing.sha256(fileAt: folder.appendingPathComponent(name)) == digest else {
                throw EngineError("Community-1 integrity check failed.")
            }
        }
        let pipeline = try Community1DiarizationPipeline.fromLocal(directory: folder)
        let result = try pipeline.diarize(audio: source, sampleRate: 16000, speakerBounds: .init(exact: speakerCount)) { fraction, _ in
            progress(Double(fraction))
            return !token.isCancelled
        }
        if token.isCancelled { throw CancellationError() }
        var ids: [Int: Int] = [:]
        var spans: [SpeakerSpan] = []
        for turn in result.segments.sorted(by: { ($0.startTime, $0.speakerId) < ($1.startTime, $1.speakerId) }) {
            let start = max(0, Int((turn.startTime * 16000).rounded()))
            let end = min(source.count, Int((turn.endTime * 16000).rounded()))
            guard end > start else { continue }
            let id = ids[turn.speakerId] ?? ids.count + 1
            ids[turn.speakerId] = id
            spans.append(SpeakerSpan(start: start, end: end, speaker: id))
        }
        return spans
    }
}
