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
  /// `broadcast` は、録音しているYouTubeの配信。
  case started(
    talk: TalkInfo, microphone: String, audioFile: String, at: Date, broadcast: VideoLink? = nil)
  /// `at` は音が鳴り始めた時刻。
  case audio([Int16], position: AudioPosition, at: Date)
  case paused(position: AudioPosition, at: Date)
  case resumed(at: Date)
  /// 「次の講演」が押された。名前が決まるまで、ここから後ろの区間はどの講演か決まらない。
  case marked(position: AudioPosition)
  /// 区切らないことになった。
  case unmarked
  case nextTalk(TalkInfo, position: AudioPosition, at: Date)
  case stopped(position: AudioPosition, at: Date)
}

public enum RecorderError: Error, Equatable {
  /// 今の状態ではできない操作。
  case notAllowed(RecordingCommand, RecordingState)
  /// 「次の講演」を押した位置を覚えていない。時間がたったか、ほかの端末で区切った。
  case markNotFound
}

public struct RecorderSnapshot: Equatable, Sendable {
  public var state = RecordingState.stopped
  public var talk: TalkInfo?
  public var source: AudioSource?
  public var startedAt: Date?
  /// 保存した音の長さ。一時停止の間は増えない。
  public var length = AudioPosition.zero
  /// 直前の音の大きさ(dBFS)。
  public var level = SoundLevel.floor
  /// 選んだマイクが外れて切り替わった。
  public var isSourceSwitched = false
  public var isSourceUnavailable = false
  /// 最後に音が届いた時刻。一時停止中も進む。まだ届いていなければ、録音を始めた時刻。
  public var heardAt: Date?
  /// 配信を最初から受け取っているときの、届いた所までの配信の時刻。
  public var broadcastTime: Date?
  /// 配信に追いつくまで、実際より速く受け取っている。
  public var isCatchingUp = false
  /// 音声ファイルに書き込めず、音を持ち続けている。
  public var isFileFailing = false

  public init() {}
}

/// 録音の状態と音声ファイルを受け持つ。
///
/// 録音を止めないため、ここでは後ろの処理(区切り、DB、文字起こし、画面)を待たない。
/// 起きたことを `events` に流すだけにする。
public actor Recorder {
  /// 印を覚えておく長さ(秒)。
  static let markLifetime = 180.0
  /// 配信に追いついたかを、これだけの間(秒)に届いた音の量で見分ける。
  static let paceInterval = 10.0

  public nonisolated let events: AsyncStream<RecordingEvent>

  private let output: AsyncStream<RecordingEvent>.Continuation
  private let capture: any AudioCapture
  private let store: any AudioFileStore
  private let sleepPreventer: any SleepPreventer
  private let now: @Sendable () -> Date

  private var current = RecorderSnapshot()
  private var writer: (any AudioFileWriter)?
  private var consumer: Task<Void, Never>?
  /// 「次の講演」を押した位置。名前が決まるか、取り消すまで持つ。
  private var marked: (position: AudioPosition, date: Date)?
  /// 届く速さを測り始めた時刻と、それからの音の長さ(秒)。
  private var pace: (since: Date, seconds: Double)?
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

  /// - Parameter broadcastStart: 配信を最初から受け取るときの、配信が始まった時刻。
  ///   渡すと、記録する時刻を、音が届いた時刻ではなく配信の時刻にする。
  public func start(
    talk: TalkInfo, source: AudioSource, broadcastStart: Date? = nil
  ) async throws {
    let next = try allow(.start)
    isChanging = true
    defer { isChanging = false }

    let stream = try await capture.start(source: source)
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
    marked = nil
    current = RecorderSnapshot()
    current.state = next
    current.talk = talk
    current.source = source
    current.startedAt = startedAt
    current.heardAt = startedAt
    current.broadcastTime = broadcastStart
    current.isCatchingUp = broadcastStart != nil
    pace = nil
    output.yield(
      .started(
        talk: talk, microphone: source.name, audioFile: writer.name,
        at: broadcastStart ?? startedAt,
        broadcast: source.kind.isBroadcast ? VideoLink(id: source.id) : nil))
    consumer = Task { [weak self] in
      for await event in stream {
        await self?.receive(event)
      }
    }
  }

  public func pause() throws {
    current.state = try allow(.pause)
    current.level = SoundLevel.floor
    output.yield(.paused(position: current.length, at: date))
  }

  public func resume() throws {
    current.state = try allow(.resume)
    output.yield(.resumed(at: date))
  }

  /// 「次の講演」を押した位置を覚える。名前を入れている間も録音は続く。
  public func mark() throws -> AudioPosition {
    _ = try allow(.next)
    let position = current.length
    marked = (position, date)
    output.yield(.marked(position: position))
    return position
  }

  /// 覚えた位置で区切るのをやめる。ほかの端末が付け直した印は消さない。
  public func unmark(_ position: AudioPosition) {
    guard marked?.position == position else { return }
    clearMark()
  }

  /// 録音を止めずに講演を区切る。`position` は `mark` で覚えた位置で、nilなら今の時刻で区切る。
  public func next(talk: TalkInfo, at position: AudioPosition? = nil) throws {
    let next = try allow(.next)
    var point = (position: current.length, date: date)
    if let position {
      guard let marked, marked.position == position else { throw RecorderError.markNotFound }
      point = marked
    } else {
      clearMark()
    }
    marked = nil
    current.state = next
    current.talk = talk
    output.yield(.nextTalk(talk, position: point.position, at: point.date))
  }

  private func clearMark() {
    guard marked != nil else { return }
    marked = nil
    output.yield(.unmarked)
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
    output.yield(.stopped(position: current.length, at: date))
    let finished = writer
    writer = nil
    try await finished?.close()
  }

  /// 記録に使う今の時刻。
  private var date: Date { current.broadcastTime ?? now() }

  private func measurePace(_ seconds: Double) {
    guard current.broadcastTime != nil else { return }
    current.broadcastTime?.addTimeInterval(seconds)
    let elapsed = pace.map { now().timeIntervalSince($0.since) } ?? 0
    let received = (pace?.seconds ?? 0) + seconds
    if pace == nil || elapsed >= Self.paceInterval {
      if elapsed > 0 { current.isCatchingUp = received > elapsed * 2 }
      pace = (now(), 0)
    } else {
      pace?.seconds = received
    }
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
      current.isSourceUnavailable = false
      current.heardAt = now()
      let seconds = Double(samples.count) / Double(AudioPosition.sampleRate)
      measurePace(seconds)
      // 一時停止中の音は、保存も後ろへの受け渡しもしない
      guard current.state == .recording, let writer, !samples.isEmpty else { return }
      let position = current.length
      let heardAt = date.addingTimeInterval(-seconds)
      // 書き込みを待つ間に「次の講演」が押されても位置がずれないよう、先に進める
      current.length = AudioPosition(frames: position.frames + Int64(samples.count))
      current.level = SoundLevel.decibels(samples)
      output.yield(.audio(samples, position: position, at: heardAt))
      // 名前を入れる画面を閉じ忘れても、文字起こしが止まったままにならないようにする
      if let marked, current.length.seconds - marked.position.seconds > Self.markLifetime {
        clearMark()
      }
      _ = await writer.append(samples)
      current.isFileFailing = await writer.isFailing
    case .switched(let source):
      current.source = source
      current.isSourceSwitched = true
      current.isSourceUnavailable = false
    case .unavailable:
      // 切れていた間を、届く速さに含めない
      pace = nil
      current.isSourceUnavailable = true
      current.level = SoundLevel.floor
    case .ended:
      let startedAt = current.startedAt
      // 停止は、この流れが終わるのを待つ。ここで待つと、互いに待ち合って止まる
      Task { await self.finish(startedAt) }
    }
  }

  /// 配信の終わりで止める。待つ間に始まった別の録音は止めない。
  private func finish(_ startedAt: Date?) async {
    guard current.startedAt == startedAt, current.state != .stopped else { return }
    try? await stop()
  }
}
