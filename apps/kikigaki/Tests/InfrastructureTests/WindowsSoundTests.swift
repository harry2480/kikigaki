#if os(Windows)
  import Domain
  import Foundation
  import TestSupport
  import Testing

  @testable import Infrastructure

  /// 音を実際に鳴らして録る確認。音の装置があり、鳴らしてよいときだけ、環境変数を渡して動かす。
  private let canPlay = ProcessInfo.processInfo.environment["KIKIGAKI_TEST_SOUND"] != nil

  @Suite("実際の音", .enabled(if: canPlay), .serialized, .timeLimit(.minutes(1)))
  struct WindowsSoundTests {
    /// 高さで、どちらのプログラムの音かを聞き分ける。鳴らす大きさは約0.24。
    private static let chosenPitch = 440.0
    private static let otherPitch = 1_000.0

    private let directory: TemporaryDirectory
    private let chosen: Player
    private let other: Player

    init() throws {
      directory = try TemporaryDirectory()
      let python = try #require(ExecutableFinder.find(["C:/none/python.exe"]))
      let shell = URL(
        fileURLWithPath: "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe")
      let low = try Self.tone(Self.chosenPitch, in: directory.url)
      let high = try Self.tone(Self.otherPitch, in: directory.url)
      chosen = Player(
        program: python,
        arguments: [
          "-c",
          "import sys, time, winsound; winsound.PlaySound(sys.argv[1], 0x20009); time.sleep(120)",
          low,
        ])
      other = Player(
        program: shell,
        arguments: [
          "-NoProfile", "-Command",
          "(New-Object System.Media.SoundPlayer '\(high)').PlayLooping(); Start-Sleep 120",
        ])
    }

    @Test("PCの音すべてと、出力につながったマイクは、両方の音を録る")
    func everything() async throws {
      try chosen.start()
      try other.start()
      defer {
        chosen.stop()
        other.stop()
      }
      _ = try await source { $0.id == "python.exe" }
      _ = try await source { $0.id == "powershell.exe" }
      let capture = WindowsCapture()
      let sources = capture.sources()
      for source in (0..<4).flatMap({ _ in [sources.first(where: \.isMicrophone), sources.last] })
      {
        let events = try await capture.start(source: #require(source))
        let samples = await Self.collect(events, seconds: 3)
        await capture.stop()
        print("DIAG", source?.name ?? "", Self.report(samples))
        #expect(Self.level(samples, Self.chosenPitch) > 0.15)
        #expect(Self.level(samples, Self.otherPitch) > 0.15)
      }
    }

    @Test("選んだアプリの音だけを録り、終わったら待って、また動くと続きを録る")
    func oneApp() async throws {
      try chosen.start()
      try other.start()
      defer {
        chosen.stop()
        other.stop()
      }
      _ = try await source { $0.id == "powershell.exe" }
      let app = try await source { $0.id == "python.exe" }
      #expect(app.kind == .app)
      #expect(app.name == "Python")
      let capture = WindowsCapture()
      let events = try await capture.start(source: app)
      let before = await Self.collect(events, seconds: 3)
      // 途切れると、同じ高さの音でも波がずれて小さく出る
      #expect(Self.level(Array(before.suffix(32_000)), Self.chosenPitch) > 0.15)
      #expect(Self.level(before, Self.otherPitch) < 0.005)

      chosen.stop()
      var didWait = false
      for await event in events {
        if case .switched = event { Issue.record("ほかの音に切り替えた") }
        if case .unavailable = event {
          didWait = true
          break
        }
      }
      #expect(didWait)

      try chosen.start()
      let after = await Self.collect(events, seconds: 5)
      #expect(Self.level(Array(after.suffix(32_000)), Self.chosenPitch) > 0.15)
      #expect(Self.level(after, Self.otherPitch) < 0.005)
      await capture.stop()
    }

    /// 一覧に出るまで待つ。
    private func source(_ matches: (AudioSource) -> Bool) async throws -> AudioSource {
      for _ in 0..<100 {
        if let source = WindowsCapture().sources().first(where: matches) { return source }
        try await Task.sleep(for: .milliseconds(200))
      }
      let names = WindowsCapture().sources().map(\.id)
      return try #require(nil as AudioSource?, "一覧に出ない: \(names)")
    }

    private static func collect(
      _ events: AsyncStream<CaptureEvent>, seconds: Int
    ) async -> [Int16] {
      // 届かなければ、足りないまま返して失敗させる
      let deadline = Date().addingTimeInterval(Double(seconds) + 10)
      var samples: [Int16] = []
      for await event in events {
        if case .samples(let more) = event { samples += more }
        if samples.count >= seconds * AudioPosition.sampleRate || Date() > deadline { break }
      }
      return samples
    }

    /// 0.1秒ごとの、2つの高さの音の大きさ(千分率)と波のずれ(度)。
    private static func report(_ samples: [Int16]) -> String {
      stride(from: 0, to: samples.count - 1_599, by: 1_600).map { start in
        [chosenPitch, otherPitch].map { pitch in
          var (real, imaginary) = (0.0, 0.0)
          for index in start..<(start + 1_600) {
            let angle = 2 * Double.pi * pitch * Double(index) / 16_000
            real += Double(samples[index]) * cos(angle)
            imaginary += Double(samples[index]) * sin(angle)
          }
          let level = (real * real + imaginary * imaginary).squareRoot() / 800 / 32_768
          return "\(Int(level * 1_000))@\(Int(atan2(imaginary, real) * 180 / Double.pi))"
        }.joined(separator: "/")
      }.joined(separator: " ")
    }

    /// その高さの音の大きさ。最大で1。
    private static func level(_ samples: [Int16], _ pitch: Double) -> Double {
      var (real, imaginary) = (0.0, 0.0)
      for (index, sample) in samples.enumerated() {
        let angle = 2 * Double.pi * pitch * Double(index) / Double(AudioPosition.sampleRate)
        real += Double(sample) * cos(angle)
        imaginary += Double(sample) * sin(angle)
      }
      return 2 * (real * real + imaginary * imaginary).squareRoot()
        / Double(max(1, samples.count)) / 32_768
    }

    /// 1秒の音のファイル。つなぎ目で音が乱れないよう、整数の高さにする。
    private static func tone(_ pitch: Double, in directory: URL) throws -> String {
      let rate = 48_000
      var data = Data("RIFF".utf8)
      func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
      }
      append(UInt32(36 + rate * 2))
      data.append(contentsOf: "WAVEfmt ".utf8)
      append(UInt32(16))
      append(UInt16(1))
      append(UInt16(1))
      append(UInt32(rate))
      append(UInt32(rate * 2))
      append(UInt16(2))
      append(UInt16(16))
      data.append(contentsOf: "data".utf8)
      append(UInt32(rate * 2))
      for index in 0..<rate {
        append(Int16(8_000 * sin(2 * Double.pi * pitch * Double(index) / Double(rate))))
      }
      let url = directory.appendingPathComponent("\(Int(pitch)).wav")
      try data.write(to: url)
      return url.withUnsafeFileSystemRepresentation { String(cString: $0!) }
    }
  }

  /// 音を鳴らし続けるプログラム。
  private final class Player {
    private let program: URL
    private let arguments: [String]
    private var process: Process?

    init(program: URL, arguments: [String]) {
      self.program = program
      self.arguments = arguments
    }

    func start() throws {
      let process = Process()
      process.executableURL = program
      process.arguments = arguments
      try process.run()
      self.process = process
    }

    func stop() {
      process?.terminate()
      process = nil
    }
  }
#endif
