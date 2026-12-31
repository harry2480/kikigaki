#if os(macOS) || os(Windows)
  import CTranscribe
  import Domain
  import Foundation

  /// transcribe.cppとNemotron 3 Diarizationによる話者の判定。Windows版で使う。8人まで見分ける。
  public struct NemotronSpeakerDiarizer: SpeakerDiarizer {
    /// 一度に読んで渡す長さ。
    private static let chunkFrames = Int64(60 * AudioPosition.sampleRate)

    private let queue = DispatchQueue(label: "kikigaki.speakers", qos: .utility)
    private let modelPath: String

    public init(modelPath: String) {
      self.modelPath = modelPath
    }

    public func turns(
      in range: AudioRange, read: @escaping @Sendable (AudioRange) throws -> [Int16]
    ) async throws -> [SpeakerTurn] {
      // モデルは大きいので、判定が終わるたびに手放す
      let session = try await run { try NativeDiarizer(modelPath: modelPath) }
      for start in stride(
        from: range.start.frames, to: range.end.frames, by: Int(Self.chunkFrames))
      {
        try Task.checkCancellation()
        let end = min(range.end.frames, start + Self.chunkFrames)
        guard let part = AudioRange(start: .init(frames: start), end: .init(frames: end)) else {
          continue
        }
        let samples = try read(part)
        try await run { try session.feed(samples) }
      }
      return try await run { try session.finish() }.compactMap { turn in
        let start = range.start.frames + AudioPosition(seconds: turn.start).frames
        let end = range.start.frames + AudioPosition(seconds: turn.end).frames
        return AudioRange(
          start: .init(frames: start), end: .init(frames: min(range.end.frames, end))
        ).map { SpeakerTurn(voice: "\(turn.speaker)", range: $0) }
      }
    }

    /// 時間のかかる計算で、ほかの処理の順番をふさがない。
    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
      try await withCheckedThrowingContinuation { continuation in
        queue.async { continuation.resume(with: Result { try work() }) }
      }
    }
  }

  /// 1つの音声の判定。`NemotronSpeakerDiarizer` の待ち行列の上だけで触れる。
  private final class NativeDiarizer: @unchecked Sendable {
    private let model: NativeModel
    private let pointer: OpaquePointer

    init(modelPath: String) throws {
      do {
        model = try NativeModel(path: modelPath)
      } catch TranscriberError.unavailable(let reason) {
        throw SpeakerDiarizerError.unavailable(reason)
      }
      var info = transcribe_diarize_info()
      transcribe_diarize_info_init(&info)
      var session: OpaquePointer?
      guard transcribe_diarize_get_info(model.pointer, &info) == TRANSCRIBE_OK,
        Int(info.sample_rate) == AudioPosition.sampleRate, info.supports_streaming,
        transcribe_diarize_session_init(model.pointer, nil, &session) == TRANSCRIBE_OK, let session
      else { throw SpeakerDiarizerError.unavailable("話者の判定を始められません") }
      pointer = session
      // 指定しなければ、一番正確な設定になる
      try check(transcribe_diarize_stream_begin(session, nil))
    }

    deinit { transcribe_diarize_session_free(pointer) }

    func feed(_ samples: [Int16]) throws {
      let pcm = floats(samples)
      try check(transcribe_diarize_stream_feed(pointer, pcm, Int32(pcm.count)))
    }

    func finish() throws -> [(speaker: Int, start: Double, end: Double)] {
      try check(transcribe_diarize_stream_flush(pointer))
      return try (0..<transcribe_diarize_n_segments(pointer)).map { index in
        var row = transcribe_speaker_segment()
        transcribe_speaker_segment_init(&row)
        try check(transcribe_diarize_get_segment(pointer, index, &row))
        return (Int(row.speaker_id), Double(row.t0_ms) / 1000, Double(row.t1_ms) / 1000)
      }
    }

    private func check(_ status: transcribe_status) throws {
      guard status == TRANSCRIBE_OK else { throw SpeakerDiarizerError.failed(describe(status)) }
    }
  }
#endif
