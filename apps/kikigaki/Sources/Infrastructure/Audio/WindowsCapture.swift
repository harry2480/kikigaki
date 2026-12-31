#if os(Windows)
  import CWindows
  import Domain
  import Foundation

  /// マイク、1つのアプリの音、PCの中の音すべてのどれかを、WASAPIで取り込む。
  ///
  /// 使っているマイクが外れたら、いつものマイクに切り替えて続ける。それ以外を選んだら、
  /// 手元の話し声が入らないように、音が来なくなってもマイクには切り替えない。
  public final class WindowsCapture: AudioCapture, @unchecked Sendable {
    private static let system = AudioSource(id: "system", name: "PCの音すべて", kind: .system)

    // sessionには必ずlockを通して触れる
    private let lock = NSLock()
    private var session: Session?

    public init() {}

    public func sources() -> [AudioSource] {
      let apps = Self.found(kk_apps, kind: .app).sorted {
        $0.name.localizedStandardCompare($1.name) == .orderedAscending
      }
      return Self.microphones() + apps + [Self.system]
    }

    public func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
      await stop()
      let (stream, continuation) = AsyncStream<CaptureEvent>.makeStream(
        bufferingPolicy: .unbounded)
      let session = Session(source: source, output: continuation)
      try await session.start()
      lock.withLock { self.session = session }
      return stream
    }

    public func stop() async {
      let session = lock.withLock {
        defer { self.session = nil }
        return self.session
      }
      await session?.stop()
    }

    fileprivate static func microphones() -> [AudioSource] {
      found(kk_microphones, kind: .microphone)
    }

    private typealias Found =
      @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) ->
      Void

    private static func found(
      _ list: (Found?, UnsafeMutableRawPointer?) -> Void, kind: AudioSource.Kind
    ) -> [AudioSource] {
      var found: [(id: String, name: String)] = []
      withUnsafeMutablePointer(to: &found) { pointer in
        list(
          { context, id, name in
            guard let context, let id, let name else { return }
            context.assumingMemoryBound(to: [(id: String, name: String)].self).pointee.append(
              (String(cString: id), String(cString: name)))
          }, pointer)
      }
      return found.map { AudioSource(id: $0.id, name: $0.name, kind: kind) }
    }
  }

  /// 1回の取り込み。装置には、自分で作った1つのスレッドからだけ触れる。
  private final class Session: @unchecked Sendable {
    /// 音をまとめて受け取る間隔。
    private static let interval = 0.05

    // threadだけが触れる
    private var source: AudioSource
    private let output: AsyncStream<CaptureEvent>.Continuation
    // 次の2つには必ずlockを通して触れる
    private let lock = NSLock()
    private var isStopped = false
    private var onFinish: CheckedContinuation<Void, Never>?
    private var isFinished = false

    init(source: AudioSource, output: AsyncStream<CaptureEvent>.Continuation) {
      self.source = source
      self.output = output
    }

    func start() async throws {
      try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, any Error>) in
        let thread = Thread { [self] in
          do {
            let device = try openFirst()
            result.resume()
            run(device)
          } catch {
            result.resume(throwing: error)
          }
          output.finish()
          finish()
        }
        thread.qualityOfService = .userInitiated
        thread.start()
      }
    }

    func stop() async {
      await withCheckedContinuation { done in
        let isFinished = lock.withLock {
          isStopped = true
          if !self.isFinished { onFinish = done }
          return self.isFinished
        }
        if isFinished { done.resume() }
      }
    }

    private func finish() {
      let waiting = lock.withLock {
        isFinished = true
        defer { onFinish = nil }
        return onFinish
      }
      waiting?.resume()
    }

    /// 選んだアプリがまだ動いていなければ、nilを返して動くのを待つ。
    private func openFirst() throws -> OpaquePointer? {
      do {
        return try Self.open(source)
      } catch CaptureError.sourceNotFound where source.kind == .app {
        return nil
      }
    }

    private var shouldRun: Bool { lock.withLock { !isStopped } }

    private func run(_ first: OpaquePointer?) {
      var device = first
      defer { device.map(kk_capture_close) }
      var samples = [Float](repeating: 0, count: AudioPosition.sampleRate)
      while shouldRun {
        guard let opened = device else {
          device = reopen()
          if device == nil {
            output.yield(.unavailable)
            Thread.sleep(forTimeInterval: 1)
          }
          continue
        }
        let count = kk_capture_read(opened, &samples, Int32(samples.count))
        if count > 0 {
          output.yield(
            .samples(samples[..<Int(count)].map { Int16(max(-1, min(1, $0)) * 32_767) }))
        } else if count < 0 {
          kk_capture_close(opened)
          device = nil
          continue
        }
        Thread.sleep(forTimeInterval: Self.interval)
      }
    }

    /// 同じ所を開き直す。マイクが無くなっていれば、ほかのマイクに切り替える。
    private func reopen() -> OpaquePointer? {
      if let device = try? Self.open(source) { return device }
      guard source.isMicrophone else { return nil }
      for microphone in WindowsCapture.microphones() where microphone.id != source.id {
        guard let device = try? Self.open(microphone) else { continue }
        source = microphone
        output.yield(.switched(to: microphone))
        return device
      }
      return nil
    }

    private static func open(_ source: AudioSource) throws -> OpaquePointer {
      var device: OpaquePointer?
      let status =
        source.kind == .app
        ? kk_capture_open_app(source.id, &device)
        : kk_capture_open(source.isMicrophone ? source.id : nil, &device)
      switch status {
      case Int32(KK_OK): break
      case Int32(KK_DENIED): throw CaptureError.permissionDenied
      case Int32(KK_NOT_FOUND): throw CaptureError.sourceNotFound
      default: throw CaptureError.failed("音の装置を開けません(\(status))")
      }
      guard let device else { throw CaptureError.failed("音の装置を開けません") }
      return device
    }
  }
#endif
