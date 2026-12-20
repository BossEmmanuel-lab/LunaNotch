// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LunaNotch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LunaNotch", targets: ["LunaNotch"])
    ],
    targets: [
        .executableTarget(
            name: "LunaNotch",
            path: "Sources/LunaNotch",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Combine"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("Network"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("WebKit"),
                .linkedFramework("EventKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreText"),
                .linkedFramework("OpenDirectory")
            ]
        )
    ]
)
