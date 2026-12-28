#if os(macOS)
  import Domain
  import Foundation
  import Testing

  @testable import Infrastructure

  /// 実物のモデルを使う確認。モデルと音声の場所を環境変数で渡したときだけ動く。
  private let models = ProcessInfo.processInfo.environment["KIKIGAKI_TEST_MODELS"]

  @Suite("実物のモデル", .enabled(if: models != nil), .serialized)
  struct ModelTests {
    let directory: URL
    let store: WAVFileStore

    init() throws {
      directory = URL(fileURLWithPath: try #require(models))
      store = try WAVFileStore(directory: directory)
    }

    private func sound(_ name: String) throws -> [Int16] {
      let file = try #require(try store.repairAll().first { $0.name == name })
      let range = try #require(AudioRange(start: .zero, end: file.length))
      return try store.read(name, range: range)
    }

    @Test("英語と日本語を文字にできる")
    func transcribes() async throws {
      let transcriber = CohereTranscriber(
        modelPath: directory.appendingPathComponent("transcribe.gguf").path)
      let english = try await transcriber.transcribe(sound("en.wav"), language: .english)
      #expect(english.lowercased().contains("weather"))
      let japanese = try await transcriber.transcribe(sound("ja.wav"), language: .japanese)
      #expect(japanese.contains("天気"))
      let detected = try await transcriber.transcribe(sound("ja.wav"), language: .auto)
      #expect(detected.contains("天気"))
      await transcriber.unload()
      #expect(try await !transcriber.transcribe(sound("en.wav"), language: .english).isEmpty)
    }

    @Test("声のある所だけを声とみなす")
    func detectsSpeech() async throws {
      let detector = try SileroSpeechDetector(
        modelPath: directory.appendingPathComponent("vad.gguf").path)
      func count(_ samples: [Int16]) async throws -> Int {
        var count = 0
        for start in stride(from: 0, to: samples.count - speechFrameLength, by: speechFrameLength) {
          let frame = Array(samples[start..<start + speechFrameLength])
          if try await detector.hasSpeech(frame) { count += 1 }
        }
        return count
      }
      #expect(try await count(sound("en.wav")) > 20)
      _ = try await count(Array(repeating: 0, count: 16_000))
      #expect(try await count(Array(repeating: 0, count: 32_000)) == 0)
    }

    @Test("モデルが無ければ、使えないことが分かる")
    func missing() async {
      let transcriber = CohereTranscriber(modelPath: "/nonexistent.gguf")
      await #expect(throws: TranscriberError.self) {
        try await transcriber.transcribe([0], language: .auto)
      }
    }
  }
#endif
