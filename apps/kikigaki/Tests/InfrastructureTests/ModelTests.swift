#if os(macOS) || os(Windows)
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
      // WindowsのCIには、日本語を読み上げる声が無い
      #if os(macOS)
        let japanese = try await transcriber.transcribe(sound("ja.wav"), language: .japanese)
        #expect(japanese.contains("天気"))
        let detected = try await transcriber.transcribe(sound("ja.wav"), language: .auto)
        #expect(detected.contains("天気"))
      #endif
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

    #if os(macOS)
      @Test("2人の声を分け、録音ファイルの途中からでも、その中の位置で返す")
      func tellsSpeakersApart() async throws {
        // 英語と日本語で別の人の声。4秒の無音の後に、代わる代わる話す
        let english = try sound("en.wav")
        let japanese = try sound("ja.wav")
        let voices = [english, japanese, english, japanese, english, japanese]
        let lead = Array(repeating: Int16(0), count: 64_000)
        let samples = lead + voices.flatMap { $0 }
        let range = try #require(
          AudioRange(start: .init(frames: 64_000), end: .init(frames: Int64(samples.count))))
        let diarizer = FluidSpeakerDiarizer(
          model: directory.appendingPathComponent("speaker-diarization"))
        let turns = try await diarizer.turns(in: range) {
          Array(samples[Int($0.start.frames)..<Int($0.end.frames)])
        }
        var start = Int64(lead.count)
        let segments = try voices.enumerated().map { index, voice in
          defer { start += Int64(voice.count) }
          return Segment(
            id: Int64(index), talkID: 1,
            range: try #require(
              AudioRange(
                start: .init(frames: start), end: .init(frames: start + Int64(voice.count)))),
            startedAt: Date(), text: "a", status: .done, failureCount: 0)
        }
        #expect(
          SpeakerRules.assign(segments, turns) == [0: 1, 1: 2, 2: 1, 3: 2, 4: 1, 5: 2])
      }

      @Test("声が無ければ、話者はいない")
      func silence() async throws {
        let range = try #require(AudioRange(start: .zero, end: .init(seconds: 20)))
        let diarizer = FluidSpeakerDiarizer(
          model: directory.appendingPathComponent("speaker-diarization"))
        let turns = try await diarizer.turns(in: range) {
          Array(repeating: 0, count: Int($0.end.frames - $0.start.frames))
        }
        #expect(turns.isEmpty)
      }
    #endif

    @Test("モデルが無ければ、使えないことが分かる")
    func missing() async {
      let transcriber = CohereTranscriber(modelPath: "/nonexistent.gguf")
      await #expect(throws: TranscriberError.self) {
        try await transcriber.transcribe([0], language: .auto)
      }
      #if os(macOS)
        let empty = directory.appendingPathComponent("none/speaker-diarization")
        let range = AudioRange(start: .zero, end: .init(seconds: 20))
        await #expect(throws: SpeakerDiarizerError.self) {
          _ = try await FluidSpeakerDiarizer(model: empty).turns(in: #require(range)) { _ in [] }
        }
      #endif
    }
  }
#endif
