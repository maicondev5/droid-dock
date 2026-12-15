// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DroidDock",
    platforms: [.macOS(.v14)],
    targets: [
        // Único módulo com API privada (CGVirtualDisplay). Ver Sources/VirtualDisplay/include.
        .target(name: "VirtualDisplay", path: "Sources/VirtualDisplay"),
        .executableTarget(
            name: "droiddock",
            dependencies: ["VirtualDisplay"],
            path: "Sources",
            exclude: ["VirtualDisplay"]
        ),
    ]
)
