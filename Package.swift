// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "StudyOverlay",
    defaultLocalization: "ru",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "StudyOverlay", targets: ["StudyOverlay"])],
    targets: [
        .executableTarget(name: "StudyOverlay"),
        .testTarget(name: "StudyOverlayTests", dependencies: ["StudyOverlay"])
    ]
)
