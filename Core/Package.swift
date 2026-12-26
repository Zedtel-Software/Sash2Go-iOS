// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Sash2GoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Sash2GoCore", targets: ["Sash2GoCore"])],
    targets: [
        .target(name: "Sash2GoCore"),
        .testTarget(name: "Sash2GoCoreTests", dependencies: ["Sash2GoCore"]),
    ]
)
