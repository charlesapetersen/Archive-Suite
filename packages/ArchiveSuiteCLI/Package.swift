// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArchiveSuiteCLI",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ArchiveSuiteOperations", targets: ["ArchiveSuiteOperations"]),
        .executable(name: "archivesuite", targets: ["archivesuite"]),
    ],
    dependencies: [
        .package(path: "../ArchiveCore"),
        .package(path: "../ArchiveNotesCore"),
    ],
    targets: [
        .target(name: "ArchiveSuiteOperations", dependencies: ["ArchiveCore", "ArchiveNotesCore"],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "archivesuite", dependencies: ["ArchiveSuiteOperations"]),
        .testTarget(name: "ArchiveSuiteOperationsTests", dependencies: [
            "ArchiveSuiteOperations", "ArchiveCore", "ArchiveNotesCore",
        ]),
    ]
)
