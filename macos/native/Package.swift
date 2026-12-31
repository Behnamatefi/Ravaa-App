// swift-tools-version: 5.10
import PackageDescription
import Foundation

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let vendorLib = "\(here)/vendor"

let package = Package(
    name: "RavaaApp",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RavaaApp", targets: ["RavaaApp"]),
        .executable(name: "ravaa-bench", targets: ["ravaa-bench"]),
        .library(name: "RavaaKit", targets: ["RavaaKit"])
    ],
    targets: [
        .target(
            name: "CTinyASR",
            path: "Sources/CTinyASR",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("z"),
                .unsafeFlags(["-L\(vendorLib)", "-ltinyasr"])
            ]
        ),
        .target(
            name: "RavaaKit",
            dependencies: ["CTinyASR"],
            path: "Sources/RavaaKit",
            resources: [.process("Resources")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "RavaaApp",
            dependencies: ["RavaaKit", "CTinyASR"],
            path: "Sources/RavaaApp"
        ),
        .executableTarget(
            name: "ravaa-bench",
            dependencies: ["RavaaKit", "CTinyASR"],
            path: "Sources/ravaa-bench"
        )
    ]
)
