// swift-tools-version:5.9
// Only for testing the rules on a Mac: `swift test`. The app itself is built from project.yml or sim.sh.
import PackageDescription
let package = Package(
    name: "FollowingCore",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "FollowingCore", path: "Core"),
        .testTarget(name: "CoreTests", dependencies: ["FollowingCore"], path: "Tests/CoreTests"),
    ]
)
