// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "ArchiveCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ArchiveCore", targets: ["ArchiveCore"]),
        // The suite's shared AppKit/SwiftUI controls (the tag-entry field). Kept out of ArchiveCore,
        // which stays UI-free so the Processor and every non-UI caller link no app framework (W9.c3).
        .library(name: "ArchiveCoreUI", targets: ["ArchiveCoreUI"]),
        .executable(name: "archive-migration", targets: ["ArchiveMigrationCLI"]),
    ],
    dependencies: [.package(path: "../VisionOCRKit")],
    targets: [
        .target(name: "ArchiveCore"),
        .target(name: "ArchiveCoreUI", dependencies: ["ArchiveCore"]),
        .executableTarget(name: "ArchiveMigrationCLI", dependencies: [
            "ArchiveCore", .product(name: "VisionOCRKit", package: "VisionOCRKit"),
        ]),
        .testTarget(name: "ArchiveCoreTests", dependencies: ["ArchiveCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "ArchiveCoreUITests", dependencies: ["ArchiveCore", "ArchiveCoreUI"]),
    ]
)
