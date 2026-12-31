import Foundation

public enum Starter {
    public static let required = ["core", "community-1", "en-fa"]
    public static let core: [String:(Int,String)] = [
        "silero_vad.onnx.gz": (1936861, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
        "tinylid.bin.gz": (3877996, "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876"),
        "tinypar.tpar.gz": (714826, "cc84c450dd4e4fd84932e09f1e4154cced22ce2026a2e949d26ceeca072a4d50")
    ]
    private static let sizes = [
        "config.json": 4154, "plda.safetensors": 199624,
        "embedding.mlmodelc/analytics/coremldata.bin": 243, "embedding.mlmodelc/coremldata.bin": 345,
        "embedding.mlmodelc/model.mil": 76426, "embedding.mlmodelc/weights/weight.bin": 27430272,
        "segmentation.mlmodelc/analytics/coremldata.bin": 243, "segmentation.mlmodelc/coremldata.bin": 328,
        "segmentation.mlmodelc/model.mil": 27100, "segmentation.mlmodelc/weights/weight.bin": 5960448
    ]
    public static func bytes(_ id: String) -> Int {
        if id == "core" { return core.values.reduce(0) { $0 + $1.0 } }
        if id == "community-1" { return sizes.values.reduce(0,+) }
        return Catalog.shared.model(id)?.upstreamGzBytes ?? 0
    }

    public static func verified() -> Set<String> {
        var ready = Set<String>()
        let store = ModelStore.shared
        do {
            try store.validateCore()
            ready.insert("core")
            for model in store.installedModels() {
                guard (try? store.verify(model.id).ok) == true else { continue }
                if required.contains(model.id) {
                    do { try store.validateLanguage(AppPaths.modelPath(model.id)) } catch { continue }
                }
                ready.insert(model.id)
            }
        } catch {}
        do {
            try LocalCommunity.validate(AppPaths.modelsDir.appendingPathComponent("community-1"))
            ready.insert("community-1")
        } catch {}
        return ready
    }

    public struct Transfer: Sendable {
        public let id: String
        public let revision: String
        private let parts: [(String, Int, String)]
        public var total: Int { parts.reduce(0) { $0 + $1.1 } }
        public var folder: URL { AppPaths.stagingDir.appendingPathComponent(id + "-" + revision) }

        public init(_ id: String, update: UpdateCache? = nil) throws {
            self.id = id
            if id == "core" {
                revision = Catalog.shared.pinnedRevision
                parts = core.map { ($0.key,$0.value.0,$0.value.1) }
            } else if id == "community-1" {
                revision = LocalCommunity().version
                parts = LocalCommunity.hashes.map { ($0.key, sizes[$0.key]!, $0.value) }
            } else if let model = Catalog.shared.model(id) {
                let pack = update?.packs[id]
                revision = update?.release.revision ?? Catalog.shared.pinnedRevision
                guard revision.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
                      let hash = pack?.gzSha256 ?? model.upstreamGzSha256,
                      hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                      let count = pack?.gzBytes ?? model.upstreamGzBytes, (1...268435456).contains(count),
                      update == nil || pack?.file == model.gzFile else { throw EngineError("Invalid model manifest.") }
                parts = [(model.gzFile, count, hash)]
            } else { throw ModelStoreError.unknownPack(id) }
        }

        public func download(_ progress: @escaping @Sendable (Int) -> Void) async throws {
            let fm = FileManager.default
            var done = 0
            for (name, size, hash) in parts.sorted(by: { $0.0 < $1.0 }) {
                try Task.checkCancellation()
                let file = folder.appendingPathComponent(name)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? Hashing.sha256(fileAt: file)) != hash {
                    let url = id == "community-1"
                        ? URL(string: "https://huggingface.co/aufklarer/Pyannote-Community-1-CoreML/resolve/\(revision)/\(name)")
                        : ModelStore.shared.upstreamDownloadURL(revision: revision, file: name)
                    guard let url else { throw EngineError("No trusted download source.") }
                    let base = done
                    let delegate = TransferProgress(limit: size) { progress(base + $0) }
                    let config = URLSessionConfiguration.ephemeral
                    config.timeoutIntervalForRequest = 45
                    config.httpShouldSetCookies = false
                    let session = URLSession(configuration: config)
                    defer { session.invalidateAndCancel() }
                    let resume = file.appendingPathExtension("resume")
                    let result: (URL, URLResponse)
                    do {
                        if let data = try? Data(contentsOf: resume) {
                            try fm.removeItem(at: resume)
                            result = try await session.download(resumeFrom: data, delegate: delegate)
                        } else {
                            result = try await session.download(from: url, delegate: delegate)
                        }
                    } catch {
                        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                            try? data.write(to: resume, options: .atomic)
                        }
                        throw error
                    }
                    guard let response = result.1 as? HTTPURLResponse, [200,206].contains(response.statusCode),
                          response.url?.scheme == "https",
                          try result.0.resourceValues(forKeys: [.fileSizeKey]).fileSize == size,
                          try Hashing.sha256(fileAt: result.0) == hash else { throw EngineError("Download failed verification. Retry this model.") }
                    if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
                    try fm.moveItem(at: result.0, to: file)
                }
                done += size
                progress(done)
            }
        }

        public func install() async throws {
            try Task.checkCancellation()
            let store = ModelStore.shared
            if id == "community-1" { try LocalCommunity.repair(from: folder) }
            else if id == "core" { try store.installCore(folder) }
            else {
                let (name,size,hash) = parts[0]
                try store.installFromGzip(id: id, gzURL: folder.appendingPathComponent(name),
                                          source: .downloaded, gzSha: hash, gzBytes: size, upstreamRevision: revision)
            }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

private final class TransferProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Int) -> Void
    let limit: Int
    private var last = 0
    init(limit: Int, report: @escaping @Sendable (Int) -> Void) { self.limit = limit; self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit { downloadTask.cancel(); return }
        if totalBytesWritten - Int64(last) >= 131072 || totalBytesWritten == limit {
            last = Int(totalBytesWritten)
            report(last)
        }
    }
}
