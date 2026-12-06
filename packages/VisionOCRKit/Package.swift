// swift-tools-version:6.0
// VisionOCRKit — Vision OCR's reading engine as a package (W42.int-s1, Stage 1 of
// execution-plans/integration/00-plan.md): recognition, the page-kind detector, the flattener and
// its compression, JBIG2, the searchable-PDF writer, the model runtime, the model downloads and the
// memory guard. Vision OCR's SwiftUI screens are in App/ and are not part of any target here.
//
// Swift 6 language mode; macOS 14, Archive Processor's minimum.
import PackageDescription

let package = Package(
    name: "VisionOCRKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VisionOCRKit", targets: ["VisionOCRKit"]),
        // The recognition helper: one more process for Vision to run in (Recogniser.helperName).
        .executable(name: "visionocr-recognise", targets: ["visionocr-recognise"]),
    ],
    targets: [
        .target(
            name: "VisionOCRKit",
            path: "Sources/VisionOCRKit",
            resources: [
                .copy("Resources/read-model.py"),
                .copy("Resources/place-hands.py"),
                .copy("Resources/detect-newspaper.py"),
                .copy("Resources/order-scan-newspaper.py"),
                .copy("Resources/npo_layout.py"),
                .copy("Resources/newspaper-ocr-LICENSE"),
                .copy("Resources/mac-ocr-LICENSE"),
            ]
        ),
        .executableTarget(
            name: "visionocr-recognise",
            dependencies: ["VisionOCRKit"],
            path: "Helper"
        ),
        // Exercise the library and run the standalone suite with the package-built helper.
        .testTarget(
            name: "VisionOCRKitTests",
            dependencies: ["VisionOCRKit", "visionocr-recognise"],
            path: "PackageTests/VisionOCRKitTests"
        ),
    ]
)
