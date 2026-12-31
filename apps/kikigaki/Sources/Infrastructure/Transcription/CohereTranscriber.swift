#if os(macOS) || os(Windows)
  import CTranscribe
  import Domain
  import Foundation

  /// transcribe.cppとCohere Transcribe 2による文字起こし。
  public final class CohereTranscriber: Transcriber, @unchecked Sendable {
    /// 1区間は最長30秒。これだけかかれば止まったとみなす。
    private static let timeout: TimeInterval = 120
    /// 書きかけの文のために、正式な文字起こしを待たせ過ぎない。
    private static let draftTimeout: TimeInterval = 5

    // 変わる値には必ずqueueの上で触れる
    private let queue = DispatchQueue(label: "kikigaki.transcribe", qos: .utility)
    private let modelPath: String
    private var loaded: NativeSession?

    public init(modelPath: String) {
      self.modelPath = modelPath
    }

    public func prepare() async throws {
      try await withCheckedThrowingContinuation { continuation in
        queue.async { continuation.resume(with: Result { _ = try self.session() }) }
      }
    }

    /// 読み込んだモデル。まだなら読み込む。queueの上で呼ぶ。
    private func session() throws -> NativeSession {
      if let loaded { return loaded }
      let session = try NativeSession(modelPath: modelPath)
      loaded = session
      return session
    }

    public func transcribe(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
      try await run(samples, language: language, timeout: Self.timeout)
    }

    public func draft(_ samples: [Int16], language: SpeechLanguage) async throws -> String {
      try await run(samples, language: language, timeout: Self.draftTimeout)
    }

    private func run(
      _ samples: [Int16], language: SpeechLanguage, timeout: TimeInterval
    ) async throws -> String {
      try await withCheckedThrowingContinuation { continuation in
        queue.async {
          continuation.resume(
            with: Result {
              return try self.session().run(samples, language: language, timeout: timeout)
            })
        }
      }
    }

    public func unload() async {
      await withCheckedContinuation { continuation in
        queue.async {
          self.loaded = nil
          continuation.resume()
        }
      }
    }
  }

  private final class NativeSession {
    private let model: NativeModel
    private let pointer: OpaquePointer
    /// 部品が処理の合間に見る期限。
    private let deadline = UnsafeMutablePointer<TimeInterval>.allocate(capacity: 1)

    init(modelPath: String) throws {
      model = try NativeModel(path: modelPath)
      var params = transcribe_session_params()
      transcribe_session_params_init(&params)
      var session: OpaquePointer?
      let status = transcribe_session_init(model.pointer, &params, &session)
      guard status == TRANSCRIBE_OK, let session else {
        deadline.deallocate()
        throw TranscriberError.unavailable("文字起こしを始められません: \(describe(status))")
      }
      pointer = session
      deadline.initialize(to: .infinity)
      transcribe_set_abort_callback(
        session,
        { context in
          guard let context else { return false }
          let deadline = context.assumingMemoryBound(to: TimeInterval.self).pointee
          return ProcessInfo.processInfo.systemUptime > deadline
        }, deadline)
    }

    deinit {
      transcribe_session_free(pointer)
      deadline.deallocate()
    }

    func run(_ samples: [Int16], language: SpeechLanguage, timeout: TimeInterval) throws -> String {
      var params = transcribe_run_params()
      transcribe_run_params_init(&params)
      params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE
      params.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_CLEAN
      deadline.pointee = ProcessInfo.processInfo.systemUptime + timeout

      let pcm = floats(samples)
      let run = { transcribe_run(self.pointer, pcm, Int32(pcm.count), &params) }
      // 言語を指定しなければ、部品が自動で判定する
      let status =
        language == .auto
        ? run()
        : language.rawValue.withCString { code in
          params.language = code
          defer { params.language = nil }
          return run()
        }
      // 長すぎて途中で切れた文も、無いよりは残す
      guard status == TRANSCRIBE_OK || status == TRANSCRIBE_ERR_OUTPUT_TRUNCATED else {
        throw TranscriberError.failed(describe(status))
      }
      return String(cString: transcribe_full_text(pointer))
    }
  }
#endif
