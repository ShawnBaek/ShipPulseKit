// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShipPulseKit",
    platforms: [
        // Acquisition supports iOS 17+. MetricKit and StateReporting APIs require OS 27.
        .iOS(.v17),
        .macOS(.v14),
        .watchOS(.v10),
        .visionOS("27.0"),
    ],
    products: [
        // Add this to your app.
        .library(name: "ShipPulseKit", targets: ["ShipPulseKit"]),
        .library(name: "ShipPulseAcquisition", targets: ["ShipPulseAcquisition"]),
        // Record schema, summaries, histogram math and sampling, shared with the ShipPulse app.
        .library(name: "ShipPulseKitCore", targets: ["ShipPulseKitCore"]),
    ],
    targets: [
        .target(name: "ShipPulseKitCore"),
        // Catches exceptions CloudKit raises when it opens a container.
        .target(name: "ShipPulseKitObjC"),
        .target(name: "ShipPulseAcquisition", dependencies: ["ShipPulseKitCore"], resources: [.process("PrivacyInfo.xcprivacy")]),
        .target(name: "ShipPulseKit", dependencies: [
            "ShipPulseKitCore", "ShipPulseKitObjC",
            .target(name: "ShipPulseAcquisition", condition: .when(platforms: [.iOS, .macCatalyst, .macOS])),
        ]),
        .testTarget(name: "ShipPulseAcquisitionTests", dependencies: ["ShipPulseAcquisition"]),
        .testTarget(name: "ShipPulseKitTests", dependencies: ["ShipPulseKit", "ShipPulseKitCore"]),
    ]
)
