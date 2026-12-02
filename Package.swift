// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "WriteIt",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "WriteIt", targets: ["WriteIt"])],
  targets: [
    .executableTarget(
      name: "WriteIt",
      path: ".",
      exclude: [
        "Tests", "script", ".github", "dist", "release", "Packaging", ".gitignore", "docs",
        "Package.swift", "README.md", "BUILD.md", "LICENSE", "PrivacyInfo.xcprivacy", "project.yml", "sdk", "TODO.md",
      ],
      sources: ["App", "Models", "Services", "Views", "Support"]
    ),
    .testTarget(
      name: "WriteItTests",
      dependencies: ["WriteIt"],
      path: "Tests/WriteItTests",
      resources: [.process("Fixtures")]
    ),
  ],
  swiftLanguageModes: [.v6]
)
