import Domain
import Foundation

public struct TalkInfo: Equatable, Sendable {
  public let name: String
  public let language: SpeechLanguage

  public init(name: String, language: SpeechLanguage) {
    self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    self.language = language
  }
}

/// 録音の流れで起きたこと。後ろの処理は、これを順番に受け取る。
public enum RecordingEvent: Sendable {
  case started(talk: TalkInfo, microphone: String, audioFile: String, at: Date)
  /// `at` は音が鳴り始めた時刻。
  case audio([Int16], position: AudioPosition, at: Date)
  case paused(position: AudioPosition, at: Date)
  case resumed(at: Date)
  case nextTalk(TalkInfo, position: AudioPosition, at: Date)
  case stopped(position: AudioPosition, at: Date)
}

public enum RecorderError: Error, Equatable {
  /// 今の状態ではできない操作。
  case notAllowed(RecordingCommand, RecordingState)
}

public struct RecorderSnapshot: Equatable, Sendable {
  public var state = RecordingState.stopped
  public var talk: TalkInfo?
  public var microphone: Microphone?
  public var startedAt: Date?
  /// 保存した音の長さ。一時停止の間は増えない。
  public var length = AudioPosition.zero
  /// 直前の音の大きさ(dBFS)。
  public var level = SoundLevel.floor
  /// 選んだマイクが外れて切り替わった。
  public var isMicrophoneSwitched = false
  public var isMicrophoneUnavailable = false
  /// 音声ファイルに書き込めず、音を持ち続けている。
  public var isFileFailing = false

  public init() {}
}

/// 録音の状態と音声ファイルを受け持つ。
///
/// 録音を止めないため、ここでは後ろの処理(区切り、DB、文字起こし、画面)を待たない。
/// 起きたことを `events` に流すだけにする。
public actor Recorder {
  public nonisolated let events: AsyncStream<RecordingEvent>

  private let output: AsyncStream<RecordingEvent>.Continuation
  private let capture: any AudioCapture
  private let store: any AudioFileStore
  private let sleepPreventer: any SleepPreventer
  private let now: @Sendable () -> Date

  private var current = RecorderSnapshot()
  private var writer: (any AudioFileWriter)?
  private var consumer: Task<Void, Never>?
  /// 開始か停止の途中。この間はほかの操作を受けない。
  private var isChanging = false

  public init(
    capture: any AudioCapture, store: any AudioFileStore, sleepPreventer: any SleepPreventer,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.capture = capture
    self.store = store
    self.sleepPreventer = sleepPreventer
    self.now = now
    (events, output) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
  }

  public func snapshot() -> RecorderSnapshot { current }

  public func start(talk: TalkInfo, microphone: Microphone) async throws {
    let next = try allow(.start)
    isChanging = true
    defer { isChanging = false }

    let stream = try await capture.start(microphone: microphone)
    let startedAt = now()
    let writer: any AudioFileWriter
    do {
      writer = try store.create(at: startedAt)
    } catch {
      await capture.stop()
      throw error
    }
    sleepPreventer.begin()
    self.writer = writer
    current = RecorderSnapshot()
    current.state = next
    current.talk = talk
    current.microphone = microphone
    current.startedAt = startedAt
    output.yield(
      .started(
        talk: talk, microphone: microphone.name, audioFile: writer.name, at: startedAt))
    consumer = Task { [weak self] in
      for await event in stream {
        await self?.receive(event)
      }
    }
  }

  public func pause() throws {
    current.state = try allow(.pause)
    current.level = SoundLevel.floor
    output.yield(.paused(position: current.length, at: now()))
  }

  public func resume() throws {
    current.state = try allow(.resume)
    output.yield(.resumed(at: now()))
  }

  /// 録音を止めずに、押した時刻で講演を区切る。
  public func next(talk: TalkInfo) throws {
    current.state = try allow(.next)
    current.talk = talk
    output.yield(.nextTalk(talk, position: current.length, at: now()))
  }

  /// 今の講演の名前と言語を直す。区切りはしない。
  public func rename(talk: TalkInfo) {
    guard current.state != .stopped else { return }
    current.talk = talk
  }

  public func stop() async throws {
    let next = try allow(.stop)
    isChanging = true
    defer { isChanging = false }

    // 取り込みを止め、届いている音を書き終えてから閉じる
    await capture.stop()
    await consumer?.value
    consumer = nil
    current.state = next
    current.level = SoundLevel.floor
    sleepPreventer.end()
    output.yield(.stopped(position: current.length, at: now()))
    let finished = writer
    writer = nil
    try await finished?.close()
  }

  private func allow(_ command: RecordingCommand) throws -> RecordingState {
    guard !isChanging, let next = current.state.applying(command) else {
      throw RecorderError.notAllowed(command, current.state)
    }
    return next
  }

  private func receive(_ event: CaptureEvent) async {
    switch event {
    case .samples(let samples):
      current.isMicrophoneUnavailable = false
      // 一時停止中の音は、保存も後ろへの受け渡しもしない
      guard current.state == .recording, let writer, !samples.isEmpty else { return }
      let position = current.length
      let heardAt = now().addingTimeInterval(
        -Double(samples.count) / Double(AudioPosition.sampleRate))
      // 書き込みを待つ間に「次の講演」が押されても位置がずれないよう、先に進める
      current.length = AudioPosition(frames: position.frames + Int64(samples.count))
      current.level = SoundLevel.decibels(samples)
      output.yield(.audio(samples, position: position, at: heardAt))
      _ = await writer.append(samples)
      current.isFileFailing = await writer.isFailing
    case .switched(let microphone):
      current.microphone = microphone
      current.isMicrophoneSwitched = true
      current.isMicrophoneUnavailable = false
    case .unavailable:
      current.isMicrophoneUnavailable = true
      current.level = SoundLevel.floor
    }
  }
}
