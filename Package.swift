// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Trace",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TraceCore",
            targets: ["TraceCore"]
        ),
        .executable(
            name: "Trace",
            targets: ["TraceApp"]
        ),
        .executable(
            name: "trace-cli",
            targets: ["TraceCLI"]
        ),
        .executable(
            name: "TraceTestRunner",
            targets: ["TraceTestRunner"]
        )
    ],
    targets: [
        .target(
            name: "TraceCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "TraceApp",
            dependencies: ["TraceCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "TraceCLI",
            dependencies: ["TraceCore"],
            path: "Sources/TraceCLI"
        ),
        .executableTarget(
            name: "TraceTestRunner",
            dependencies: ["TraceCore"],
            path: "Tests/TraceTestRunner"
        )
    ]
)
