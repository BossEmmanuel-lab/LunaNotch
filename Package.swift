// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AuraNotch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AuraNotch", targets: ["AuraNotch"])
    ],
    targets: [
        .executableTarget(
            name: "AuraNotch",
            path: "Sources/AuraNotch",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Combine"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("Network"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
