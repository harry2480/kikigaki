// swift-tools-version: 6.1
import PackageDescription

// 層ごとにターゲットを分け、依存の向きをコンパイル時に強制する。
// Web → Application → Domain ← Infrastructure、組み立ては App だけで行う。
let package = Package(
  name: "Kikigaki",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "Kikigaki", targets: ["App"])
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1")
  ],
  targets: [
    .target(name: "Domain"),
    .target(name: "Application", dependencies: ["Domain"]),
    .target(
      name: "Infrastructure",
      dependencies: ["Domain", .product(name: "GRDB", package: "GRDB.swift")]),
    .target(name: "Web", dependencies: ["Application", "Domain"]),
    .executableTarget(
      name: "App", dependencies: ["Domain", "Application", "Infrastructure", "Web"]),
    .testTarget(name: "DomainTests", dependencies: ["Domain"]),
    .target(name: "TestSupport", dependencies: ["Domain"], path: "Tests/TestSupport"),
    .testTarget(
      name: "ApplicationTests",
      dependencies: ["Domain", "Application", "Infrastructure", "TestSupport"]),
    .testTarget(
      name: "InfrastructureTests",
      dependencies: [
        "Domain", "Infrastructure", "TestSupport", .product(name: "GRDB", package: "GRDB.swift"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
