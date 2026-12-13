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
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.0"),
    ],
    targets: [
        .target(name: "ArchiveSuiteOperations", dependencies: ["ArchiveCore", "ArchiveNotesCore"],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "archivesuite", dependencies: [
            "ArchiveSuiteOperations",
            .product(name: "MCP", package: "swift-sdk"),
            .product(name: "Logging", package: "swift-log"),
        ]),
        .testTarget(name: "ArchiveSuiteOperationsTests", dependencies: [
            "ArchiveSuiteOperations", "ArchiveCore", "ArchiveNotesCore", "archivesuite",
            .product(name: "MCP", package: "swift-sdk"),
        ]),
    ]
)
