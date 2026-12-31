#if os(macOS)
  import Domain

  /// マイクとMacの中の音を、1つの取り込みとして扱う。
  ///
  /// Macの中の音を選んだら、マイクは開かない。手元の話し声が入らないようにするため、
  /// 音が来なくなってもマイクには切り替えない。
  public final class MacCapture: AudioCapture {
    private let microphone = EngineCapture()
    private let tap = TapCapture()

    public init() {}

    public func sources() -> [AudioSource] { microphone.sources() + tap.sources() }

    public func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
      await stop()
      return try await source.isMicrophone
        ? microphone.start(source: source) : tap.start(source: source)
    }

    public func stop() async {
      await microphone.stop()
      await tap.stop()
    }
  }
#endif
