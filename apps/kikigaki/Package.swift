// swift-tools-version: 6.1
import PackageDescription

// 文字起こしの部品。配布物はApple用だけなので、macOS以外では使わない。
#if os(macOS)
  let transcription: [Target] = [
    .binaryTarget(
      name: "CTranscribe",
      url:
        "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
      checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd")
  ]
  let transcriptionDependencies: [Target.Dependency] = ["CTranscribe"]
#else
  let transcription: [Target] = []
  let transcriptionDependencies: [Target.Dependency] = []
#endif

// 層ごとにターゲットを分け、依存の向きをコンパイル時に強制する。
// Web → Application → Domain ← Infrastructure、組み立ては App だけで行う。
let package = Package(
  name: "Kikigaki",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "Kikigaki", targets: ["App"])
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.10.0"),
  ],
  targets: [
    .target(name: "Domain"),
    .target(name: "Application", dependencies: ["Domain"]),
    .target(
      name: "Infrastructure",
      dependencies: ["Domain", .product(name: "GRDB", package: "GRDB.swift")]
        + transcriptionDependencies),
    .target(
      name: "Web",
      dependencies: [
        "Application", "Domain", .product(name: "Hummingbird", package: "hummingbird"),
      ],
      resources: [.copy("Public")]),
    .executableTarget(
      name: "App", dependencies: ["Domain", "Application", "Infrastructure", "Web"]),
    .testTarget(name: "DomainTests", dependencies: ["Domain"]),
    // 実機やモデルなしで画面を確かめるための、偽の録音。.appには入らない。
    .executableTarget(
      name: "Demo",
      dependencies: ["Domain", "Application", "Infrastructure", "Web", "TestSupport"],
      path: "Tests/Demo"),
    .testTarget(
      name: "WebTests",
      dependencies: [
        "Domain", "Application", "Web", "TestSupport", "Infrastructure",
        .product(name: "Hummingbird", package: "hummingbird"),
        .product(name: "HummingbirdTesting", package: "hummingbird"),
      ]),
    .target(name: "TestSupport", dependencies: ["Domain"], path: "Tests/TestSupport"),
    .testTarget(
      name: "ApplicationTests",
      dependencies: ["Domain", "Application", "Infrastructure", "TestSupport"]),
    .testTarget(
      name: "InfrastructureTests",
      dependencies: [
        "Domain", "Infrastructure", "TestSupport", .product(name: "GRDB", package: "GRDB.swift"),
      ]),
  ] + transcription,
  swiftLanguageModes: [.v6]
)
