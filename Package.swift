// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ShazamSyncCalibrator",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        // Pure maths: offset estimation and listen-mode state. Builds and tests anywhere (Linux too).
        .library(name: "SyncMath", targets: ["SyncMath"]),
        // ShazamKit + microphone: AutoCalibrator and RoomListener. The ShazamKit parts compile on iOS only.
        .library(name: "ShazamSync", targets: ["ShazamSync"]),
    ],
    targets: [
        .target(name: "SyncMath"),
        .target(name: "ShazamSync", dependencies: ["SyncMath"]),
        .testTarget(name: "SyncMathTests", dependencies: ["SyncMath"]),
    ]
)
