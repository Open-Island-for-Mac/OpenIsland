// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Island",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Island",
            path: "Sources/Island",
            // Line tables only in release: full debug info describes every nested SwiftUI view type,
            // which took a release build from about 20 seconds to nearly half an hour.
            // Crash logs still get file and line.
            swiftSettings: [.unsafeFlags(["-gline-tables-only"], .when(configuration: .release))]
        ),
    ]
)
