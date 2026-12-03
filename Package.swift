// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Macsomnia",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Macsomnia", targets: ["Macsomnia"]),
        .executable(name: "MacsomniaHelper", targets: ["MacsomniaHelper"])
    ],
    targets: [
        .target(name: "MacsomniaCore"),
        .executableTarget(name: "Macsomnia", dependencies: ["MacsomniaCore"]),
        .executableTarget(name: "MacsomniaHelper", dependencies: ["MacsomniaCore"]),
        .testTarget(name: "MacsomniaCoreTests", dependencies: ["MacsomniaCore"])
    ]
)
