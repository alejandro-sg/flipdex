// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "Flipdex",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "ClipCore", linkerSettings: [.linkedLibrary("sqlite3")]),
    .executableTarget(name: "Flipdex", dependencies: ["ClipCore"]),
    .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"]),
  ],
  swiftLanguageModes: [.v5]
)
