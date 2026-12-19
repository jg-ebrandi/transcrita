// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Transcrita",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Transcrita", targets: ["Transcrita"])
    ],
    targets: [
        .executableTarget(
            name: "Transcrita",
            path: "Sources/Transcrita",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("SoundAnalysis"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Charts")
            ]
        )
    ]
)
