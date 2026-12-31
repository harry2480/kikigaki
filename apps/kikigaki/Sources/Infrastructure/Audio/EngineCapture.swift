#if os(macOS)
  import AVFoundation
  import Domain

  /// AVAudioEngineでマイクの音を取り込む。
  ///
  /// 音のコールバックでは写しを取って渡すだけにし、変換は `queue` で行う。
  /// 使っているマイクが外れたら、内蔵マイクに切り替えて続ける。
  public final class EngineCapture: AudioCapture, @unchecked Sendable {
    // 変わる値には必ずqueueの上で触れる
    private let queue = DispatchQueue(label: "kikigaki.capture", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?
    private var output: AsyncStream<CaptureEvent>.Continuation?
    private var wanted: AudioSource?
    private var converter: MonoConverter?
    /// 組み立て直す前のエンジンから遅れて届いた音を捨てるための番号。
    private var generation = 0

    public init() {}

    public func sources() -> [AudioSource] {
      CoreAudioDevices.microphones().map(\.microphone)
    }

    public func start(source microphone: AudioSource) async throws -> AsyncStream<CaptureEvent> {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw CaptureError.permissionDenied
      }
      return try queue.sync {
        tearDown()
        let (stream, continuation) = AsyncStream<CaptureEvent>.makeStream(
          bufferingPolicy: .unbounded)
        wanted = microphone
        output = continuation
        do {
          try setUp(microphone)
        } catch {
          finish()
          throw error
        }
        return stream
      }
    }

    public func stop() async {
      queue.sync { finish() }
    }

    private func finish() {
      tearDown()
      output?.finish()
      output = nil
      wanted = nil
    }

    private func tearDown() {
      generation += 1
      observer.map(NotificationCenter.default.removeObserver)
      observer = nil
      engine?.inputNode.removeTap(onBus: 0)
      engine?.stop()
      engine = nil
      converter = nil
    }

    private func setUp(_ microphone: AudioSource) throws {
      guard
        var deviceID = CoreAudioDevices.microphones()
          .first(where: { $0.microphone.id == microphone.id })?.id
      else { throw CaptureError.sourceNotFound }

      let engine = AVAudioEngine()
      let input = engine.inputNode
      guard let unit = input.audioUnit else { throw CaptureError.failed("入力を開けません") }
      let status = AudioUnitSetProperty(
        unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
        &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
      guard status == noErr else { throw CaptureError.failed("マイクを選べません(\(status))") }

      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0,
        let converter = MonoConverter(sampleRate: format.sampleRate)
      else { throw CaptureError.failed("マイクの形式を読めません") }
      self.converter = converter

      let current = generation
      input.installTap(onBus: 0, bufferSize: 4_096, format: format) { [weak self] buffer, _ in
        let samples = Self.mixDown(buffer)
        self?.queue.async { [weak self] in self?.deliver(samples, generation: current) }
      }
      // マイクが外れたり設定が変わったりすると、この通知が来る
      observer = NotificationCenter.default.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
      ) { [weak self] _ in
        self?.queue.async { [weak self] in
          self?.configurationChanged(after: current, deviceID: deviceID, format: format)
        }
      }
      engine.prepare()
      do {
        try engine.start()
      } catch {
        throw CaptureError.failed(error.localizedDescription)
      }
      self.engine = engine
    }

    private func deliver(_ samples: [Float], generation: Int) {
      guard generation == self.generation, let converted = converter?.convert(samples),
        !converted.isEmpty
      else { return }
      output?.yield(.samples(converted))
    }

    /// マイクを選んだだけでもこの通知が来る。そのたびに組み立て直すと、また通知が来て、
    /// 音が1つも届かないまま繰り返すため、同じマイクが動き続けていれば何もしない。
    private func configurationChanged(
      after generation: Int, deviceID: AudioDeviceID, format: AVAudioFormat
    ) {
      guard generation == self.generation else { return }
      if let engine, engine.isRunning, Self.currentDevice(engine.inputNode) == deviceID,
        CoreAudioDevices.microphones().contains(where: { $0.id == deviceID }),
        engine.inputNode.outputFormat(forBus: 0) == format
      {
        return
      }
      rebuild(after: generation)
    }

    private static func currentDevice(_ input: AVAudioInputNode) -> AudioDeviceID? {
      guard let unit = input.audioUnit else { return nil }
      var id = AudioDeviceID()
      var size = UInt32(MemoryLayout<AudioDeviceID>.size)
      let status = AudioUnitGetProperty(
        unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
      return status == noErr ? id : nil
    }

    /// 同じマイクを使えなければ内蔵マイクに切り替える。どれも使えなければ1秒ごとに試す。
    private func rebuild(after generation: Int) {
      guard generation == self.generation, let wanted, output != nil else { return }
      let available = sources()
      let candidates =
        available.filter { $0.id == wanted.id } + available.filter { $0.kind == .builtInMicrophone }
        + available
      for microphone in candidates {
        tearDown()
        guard (try? setUp(microphone)) != nil else { continue }
        if microphone.id != wanted.id {
          self.wanted = microphone
          output?.yield(.switched(to: microphone))
        }
        return
      }
      tearDown()
      output?.yield(.unavailable)
      let current = self.generation
      queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.rebuild(after: current) }
    }

    /// すべてのチャンネルを1つに混ぜる。
    static func mixDown(_ buffer: AVAudioPCMBuffer) -> [Float] {
      guard let channels = buffer.floatChannelData else { return [] }
      let count = Int(buffer.format.channelCount)
      let stride = buffer.stride
      return (0..<Int(buffer.frameLength)).map { frame in
        var sum: Float = 0
        for channel in 0..<count { sum += channels[channel][frame * stride] }
        return sum / Float(count)
      }
    }
  }

  /// 取り込んだ音の標本化周波数から、16kHz、16ビットに変える。
  final class MonoConverter {
    private let source: AVAudioFormat
    private let target: AVAudioFormat
    private let converter: AVAudioConverter

    init?(sampleRate: Double) {
      guard
        let source = AVAudioFormat(
          commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
        let target = AVAudioFormat(
          commonFormat: .pcmFormatInt16, sampleRate: Double(AudioPosition.sampleRate),
          channels: 1, interleaved: false),
        let converter = AVAudioConverter(from: source, to: target)
      else { return nil }
      self.source = source
      self.target = target
      self.converter = converter
    }

    func convert(_ samples: [Float]) -> [Int16] {
      let capacity = Double(samples.count) * target.sampleRate / source.sampleRate
      guard !samples.isEmpty,
        let input = AVAudioPCMBuffer(
          pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
        let output = AVAudioPCMBuffer(
          pcmFormat: target, frameCapacity: AVAudioFrameCount(capacity.rounded(.up)) + 64),
        let channel = input.floatChannelData?[0]
      else { return [] }
      samples.withUnsafeBufferPointer { source in
        if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
      }
      input.frameLength = AVAudioFrameCount(samples.count)

      // この変換は呼び出しの中で同期して終わる。続きの音のため、終わりではなく「今は無い」を返す
      nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
      var error: NSError?
      converter.convert(to: output, error: &error) { _, status in
        defer { pending = nil }
        status.pointee = pending == nil ? .noDataNow : .haveData
        return pending
      }
      guard error == nil, let result = output.int16ChannelData?[0] else { return [] }
      return Array(UnsafeBufferPointer(start: result, count: Int(output.frameLength)))
    }
  }
#endif
