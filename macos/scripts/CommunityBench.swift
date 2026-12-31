import CoreML
import Foundation

let arguments = CommandLine.arguments
let audio = try WAVFile.read(url: URL(fileURLWithPath: arguments[1]))
precondition(audio.sampleRate == 16000 && audio.channels == 1)
let units = CoreMLComputeUnitsResolver.resolved(default: .cpuAndNeuralEngine)
let start = ProcessInfo.processInfo.systemUptime
let pipeline = try Community1DiarizationPipeline.fromLocal(
    directory: URL(fileURLWithPath: arguments[2]), computeUnits: units)
let loaded = ProcessInfo.processInfo.systemUptime
let bounds = Community1SpeakerBounds(exact: Int(arguments[3]))
for iteration in 0...Int(arguments[4])! {
    let before = ProcessInfo.processInfo.systemUptime
    let result = try pipeline.diarize(audio: audio.samples, sampleRate: 16000, speakerBounds: bounds)
    let elapsed = ProcessInfo.processInfo.systemUptime - before
    if iteration == 0, let path = ProcessInfo.processInfo.environment["RAVAA_TURNS"] {
        let turns = result.segments.map { [$0.startTime, $0.endTime, Float($0.speakerId)] }
        try JSONEncoder().encode(turns).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let row: [String: Any] = [
        "loadMs": (loaded - start) * 1000, "ms": elapsed * 1000,
        "speakers": result.numSpeakers, "segments": result.segments.count,
        "computeUnits": units.rawValue, "thermal": ProcessInfo.processInfo.thermalState.rawValue,
        "peakRSSMB": Double(usage.ru_maxrss) / 1048576
    ]
    print(String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
}
