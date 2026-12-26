// swift-tools-version: 5.9
// The app itself is built from Penumbra.xcodeproj. This manifest exists so the framework-free
// editing core (Penumbra/Core) can be built and tested on its own, on macOS or Linux.
import PackageDescription

let package = Package(
    name: "PenumbraCore",
    products: [.library(name: "PenumbraCore", targets: ["PenumbraCore"])],
    targets: [
        .target(name: "PenumbraCore", path: "Penumbra/Core"),
        .testTarget(name: "CoreTests", dependencies: ["PenumbraCore"], path: "Tests/CoreTests"),
    ]
)
