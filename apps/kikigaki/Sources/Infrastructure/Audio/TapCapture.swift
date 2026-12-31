#if os(macOS)
  import AVFoundation
  import CoreAudio
  import Domain

  /// Macの中で鳴っている音を、Core Audioのtapで取り込む。マイクは使わない。
  ///
  /// 許可されていないとき、macOSはエラーを返さず無音を渡し続ける。許可を調べる公開APIは無いので、
  /// 点検の画面で音量を見て確かめてもらう。
  final class TapCapture: AudioCapture, @unchecked Sendable {
    /// 自分で作る仮の装置の印。マイクの一覧から除くために使う。
    static let devicePrefix = "kikigaki.tap."
    private static let system = AudioSource(id: "system", name: "Macの音すべて", kind: .system)
    /// 音が届かないとき、組み立て直すまでの秒数。
    private static let stallSeconds = 3.0
    /// 音を出しているのに無音だけが届くとき、組み立て直すまでの秒数。
    /// macOSが途中から無音を渡し続けることがあるという報告があるため。
    private static let mutedSeconds = 30.0

    private struct Tap {
      let id: AudioObjectID
      let device: AudioObjectID
      let procedure: AudioDeviceIOProcID
      let processes: Set<AudioObjectID>
      let output: AudioObjectID?
      let converter: MonoConverter
    }

    // 変わる値には必ずqueueの上で触れる
    private let queue = DispatchQueue(label: "kikigaki.tap", qos: .userInitiated)
    private let reader = DispatchQueue(label: "kikigaki.tap.read", qos: .userInteractive)
    private var tap: Tap?
    private var source: AudioSource?
    private var output: AsyncStream<CaptureEvent>.Continuation?
    private var timer: (any DispatchSourceTimer)?
    /// 組み立て直す前のtapから遅れて届いた音を捨てるための番号。
    private var generation = 0
    private var receivedAt = DispatchTime.now()
    private var heardAt = DispatchTime.now()

    func sources() -> [AudioSource] { AudioApps.sources() + [Self.system] }

    /// 初めて使うときは、許可の画面に答えるまで戻らない。
    func start(source: AudioSource) async throws -> AsyncStream<CaptureEvent> {
      try await withCheckedThrowingContinuation { result in
        queue.async { [self] in
          finish()
          let (stream, continuation) = AsyncStream<CaptureEvent>.makeStream(
            bufferingPolicy: .unbounded)
          self.source = source
          output = continuation
          do {
            try setUp()
            watch()
            result.resume(returning: stream)
          } catch {
            finish()
            result.resume(throwing: error)
          }
        }
      }
    }

    func stop() async {
      await withCheckedContinuation { done in
        queue.async { [self] in
          finish()
          done.resume()
        }
      }
    }

    private func finish() {
      timer?.cancel()
      timer = nil
      tearDown()
      output?.finish()
      output = nil
      source = nil
    }

    private func tearDown() {
      generation += 1
      guard let tap else { return }
      self.tap = nil
      AudioDeviceStop(tap.device, tap.procedure)
      AudioDeviceDestroyIOProcID(tap.device, tap.procedure)
      AudioHardwareDestroyAggregateDevice(tap.device)
      AudioHardwareDestroyProcessTap(tap.id)
    }

    private var defaultOutput: AudioObjectID? {
      AudioObjectID.system.value(kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
    }

    /// 選んだアプリが音を扱っていなければ、何も作らずに待つ。
    private func setUp() throws {
      guard let source else { return }
      let processes = source.kind == .app ? AudioApps.processes(of: source) : []
      if source.kind == .app, processes.isEmpty {
        output?.yield(.unavailable)
        return
      }
      let description =
        source.kind == .app
        ? CATapDescription(monoMixdownOfProcesses: Array(processes))
        : CATapDescription(monoGlobalTapButExcludeProcesses: [])
      description.isPrivate = true
      description.muteBehavior = .unmuted

      var id = AudioObjectID(kAudioObjectUnknown)
      try check(AudioHardwareCreateProcessTap(description, &id), "Macの音を開けません")
      var device = AudioObjectID(kAudioObjectUnknown)
      var procedure: AudioDeviceIOProcID?
      do {
        guard
          let format = id.value(kAudioTapPropertyFormat, AudioStreamBasicDescription()),
          format.mSampleRate > 0, let converter = MonoConverter(sampleRate: format.mSampleRate)
        else { throw CaptureError.failed("Macの音の形式を読めません") }
        let settings: [String: Any] = [
          kAudioAggregateDeviceNameKey: "Kikigaki",
          kAudioAggregateDeviceUIDKey: Self.devicePrefix + UUID().uuidString,
          kAudioAggregateDeviceIsPrivateKey: true,
          kAudioAggregateDeviceTapAutoStartKey: true,
          kAudioAggregateDeviceTapListKey: [
            [kAudioSubTapUIDKey: description.uuid.uuidString]
          ],
        ]
        try check(
          AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device),
          "Macの音の装置を作れません")
        let current = generation
        try check(
          AudioDeviceCreateIOProcIDWithBlock(&procedure, device, reader) {
            [weak self] _, input, _, _, _ in
            let samples = Self.mixDown(input)
            self?.queue.async { [weak self] in self?.deliver(samples, generation: current) }
          }, "Macの音を読めません")
        guard let procedure else { throw CaptureError.failed("Macの音を読めません") }
        try check(AudioDeviceStart(device, procedure), "Macの音の取り込みを始められません")
        tap = Tap(
          id: id, device: device, procedure: procedure, processes: processes,
          output: defaultOutput, converter: converter)
        receivedAt = .now()
        heardAt = .now()
      } catch {
        if let procedure { AudioDeviceDestroyIOProcID(device, procedure) }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        AudioHardwareDestroyProcessTap(id)
        throw error
      }
    }

    private func check(_ status: OSStatus, _ message: String) throws {
      guard status == noErr else { throw CaptureError.failed("\(message)(\(status))") }
    }

    private func deliver(_ samples: [Float], generation: Int) {
      guard generation == self.generation, let tap else { return }
      receivedAt = .now()
      if samples.contains(where: { $0 != 0 }) { heardAt = .now() }
      let converted = tap.converter.convert(samples)
      if !converted.isEmpty { output?.yield(.samples(converted)) }
    }

    /// アプリの再起動やイヤホンの付け外しに合わせて組み立て直す。
    private func watch() {
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now() + 1, repeating: 1)
      timer.setEventHandler { [weak self] in self?.rebuildIfNeeded() }
      timer.resume()
      self.timer = timer
    }

    private func rebuildIfNeeded() {
      guard let source, needsRebuild(source) else { return }
      tearDown()
      do {
        try setUp()
      } catch {
        // 次の回にもう一度試す
        output?.yield(.unavailable)
      }
    }

    private func needsRebuild(_ source: AudioSource) -> Bool {
      guard let tap else { return true }
      if source.kind == .app, AudioApps.processes(of: source) != tap.processes { return true }
      if defaultOutput != tap.output { return true }
      if receivedAt + Self.stallSeconds < .now() { return true }
      guard heardAt + Self.mutedSeconds < .now() else { return false }
      let processes =
        source.kind == .app
        ? Array(tap.processes)
        : AudioObjectID.system.list(kAudioHardwarePropertyProcessObjectList)
      return processes.contains {
        $0.value(kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
      }
    }

    /// すべてのチャンネルを1つに混ぜる。
    private static func mixDown(_ input: UnsafePointer<AudioBufferList>) -> [Float] {
      let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
      guard let buffer = buffers.first, let data = buffer.mData else { return [] }
      let channels = max(1, Int(buffer.mNumberChannels))
      let samples = data.assumingMemoryBound(to: Float.self)
      let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride / channels
      return (0..<frames).map { frame in
        (0..<channels).reduce(Float(0)) { $0 + samples[frame * channels + $1] } / Float(channels)
      }
    }
  }
#endif
