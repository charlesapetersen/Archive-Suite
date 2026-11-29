// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArchiveNotesCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ArchiveNotesCore", targets: ["ArchiveNotesCore"]),
    ],
    dependencies: [
        .package(path: "../ArchiveCore"),
    ],
    targets: [
        .target(
            name: "ArchiveNotesCore",
            dependencies: [.product(name: "ArchiveCore", package: "ArchiveCore")]
        ),
        .testTarget(name: "ArchiveNotesCoreTests", dependencies: ["ArchiveNotesCore"]),
    ]
)
