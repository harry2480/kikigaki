#if os(macOS) || os(Windows)
  import CTranscribe
  import Domain
  import Foundation

  /// transcribe.cppに含まれるSilero VAD。録音ごとに1つ作る。
  public actor SileroSpeechDetector: SpeechDetector {
    private static let threshold: Float = 0.5

    private let native: NativeDetector

    public init(modelPath: String) throws {
      native = try NativeDetector(modelPath: modelPath)
    }

    public func hasSpeech(_ samples: [Int16]) throws -> Bool {
      try native.probabilities(floats(samples)).contains { $0 >= Self.threshold }
    }
  }

  private final class NativeDetector {
    private let model: NativeModel
    private let pointer: OpaquePointer

    init(modelPath: String) throws {
      model = try NativeModel(path: modelPath)
      var info = transcribe_vad_info()
      transcribe_vad_info_init(&info)
      var session: OpaquePointer?
      guard transcribe_vad_get_info(model.pointer, &info) == TRANSCRIBE_OK,
        Int(info.sample_rate) == AudioPosition.sampleRate,
        Int(info.frame_samples) == speechFrameLength,
        transcribe_vad_session_init(model.pointer, nil, &session) == TRANSCRIBE_OK, let session
      else { throw TranscriberError.unavailable("無音の検出を始められません") }
      pointer = session
    }

    deinit { transcribe_vad_session_free(pointer) }

    func probabilities(_ pcm: [Float]) throws -> [Float] {
      let status = transcribe_vad_stream_feed(pointer, pcm, Int32(pcm.count))
      guard status == TRANSCRIBE_OK else { throw TranscriberError.failed(describe(status)) }
      var result = transcribe_vad_result()
      transcribe_vad_result_init(&result)
      guard transcribe_vad_get_result(pointer, &result) == TRANSCRIBE_OK,
        let values = transcribe_vad_probs(pointer)
      else { return [] }
      return Array(UnsafeBufferPointer(start: values, count: Int(result.n_probs)))
    }
  }
#endif
