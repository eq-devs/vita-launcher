// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "VitaLauncher",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: layout geometry, page snapping, motion curves. No AppKit, unit-tested.
        .target(name: "VitaCore"),
        .executableTarget(
            name: "VitaLauncher",
            dependencies: ["VitaCore"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "VitaCoreTests", dependencies: ["VitaCore"]),
    ]
)
