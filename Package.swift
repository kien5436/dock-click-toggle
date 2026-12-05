// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "DockClickToggle",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "DockClickToggleCore"),
    .executableTarget(name: "DockClickToggle", dependencies: ["DockClickToggleCore"]),
    .testTarget(name: "DockClickToggleCoreTests", dependencies: ["DockClickToggleCore"]),
  ]
)
