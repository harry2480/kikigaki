import Domain
import Foundation

/// 録音の流れを受け取り、話の切れ目で区切って記録に回す。
public actor SegmentPipeline {
  private let ledger: RecordLedger
  private let makeDetector: @Sendable () async throws -> any SpeechDetector

  private var cutter: SpeechCutter?
  private var timeline = RecordingTimeline()
  private var silence = SilenceMonitor()
  /// 「次の講演」が押された位置。
  private var mark: AudioPosition?
  /// 印より後ろの区間。どちらの講演かが決まるまで、記録に回さない。落ちても音声から区切り直せる。
  private var held: [(range: AudioRange, date: Date)] = []

  public init(
    ledger: RecordLedger, makeDetector: @escaping @Sendable () async throws -> any SpeechDetector
  ) {
    self.ledger = ledger
    self.makeDetector = makeDetector
  }

  /// 声の無い時間が続いているか。
  public var isSilenceWarning: Bool { silence.isWarning }

  /// 話している途中の、まだ区切れていない音声。
  struct OpenSpeech: Sendable {
    let range: AudioRange
    let samples: [Int16]
    let startedAt: Date
  }

  /// 声が1秒以上たまっていれば返す。「次の講演」の名前を入れている間は、どちらの講演か決まらないのでnil。
  func openSpeech() -> OpenSpeech? {
    guard mark == nil, let open = cutter?.open, open.range.seconds >= 1,
      let date = timeline.date(at: open.range.start)
    else { return nil }
    return .init(range: open.range, samples: open.samples, startedAt: date)
  }

  /// 流れが終わるまで処理を続ける。
  public func run(_ events: AsyncStream<RecordingEvent>) async {
    for await event in events {
      await handle(event)
    }
  }

  func handle(_ event: RecordingEvent) async {
    switch event {
    case .started(let talk, let microphone, let audioFile, let date, let broadcast):
      cutter = SpeechCutter(detector: try? await makeDetector())
      timeline = RecordingTimeline()
      silence = SilenceMonitor()
      mark = nil
      held = []
      ledger.record(
        .session(
          startedAt: date, microphone: microphone, audioFile: audioFile, broadcast: broadcast))
      ledger.record(.talk(talk, start: .zero, startedAt: date))
    case .audio(let samples, let position, let date):
      guard var cutter else { return }
      timeline.observe(position, at: date)
      let result = await cutter.add(samples, at: position)
      self.cutter = cutter
      result.ranges.forEach(record)
      for frame in result.frames {
        silence.add(seconds: frame.range.seconds, hasSpeech: frame.hasSpeech)
      }
    case .paused(let position, let date):
      cutter?.pause().map(record)
      ledger.record(.pause(position: position, at: date))
    case .resumed(let date):
      ledger.record(.resume(at: date))
    case .marked(let position):
      releaseHeld()
      cutter?.finish(at: position).map(record)
      mark = position
    case .unmarked:
      releaseHeld()
    case .nextTalk(let talk, let position, let date):
      if mark != position {
        releaseHeld()
        cutter?.finish(at: position).map(record)
      }
      ledger.record(.talkEnd(position))
      ledger.record(.talk(talk, start: position, startedAt: date))
      releaseHeld()
    case .stopped(let position, let date):
      releaseHeld()
      cutter?.finish(at: position).map(record)
      cutter = nil
      silence = SilenceMonitor()
      ledger.record(.talkEnd(position))
      ledger.record(.sessionEnd(at: date))
    }
  }

  private func record(_ range: AudioRange) {
    guard let date = timeline.date(at: range.start) else { return }
    if mark == nil {
      ledger.record(.segment(range, startedAt: date))
    } else {
      held.append((range, date))
    }
  }

  /// 待たせていた区間を、今の講演のものとして記録に回す。
  private func releaseHeld() {
    mark = nil
    for (range, date) in held { ledger.record(.segment(range, startedAt: date)) }
    held = []
  }
}

/// 音を短い単位に分けて声を調べ、区切りの規則に渡す。
struct SpeechCutter {
  /// 声を調べる部品が使えないときに、声とみなす音の大きさ(dBFS)。
  static let fallbackThreshold = -45.0

  private var detector: (any SpeechDetector)?
  private var segmenter = SpeechSegmenter()
  private var buffer: [Int16] = []
  private var bufferStart = AudioPosition.zero
  /// まだ区切っていない音。`segmenter` が持つ範囲と同じ所を持つ。
  private var recent: [Int16] = []
  private var recentStart = AudioPosition.zero

  /// 部品が無ければ、音の大きさで代わりに判定する。声を落とさないことを優先する。
  init(detector: (any SpeechDetector)?) {
    self.detector = detector
  }

  /// まだ区切っていない、声の入った音。
  var open: (range: AudioRange, samples: [Int16])? {
    segmenter.openRange.map { ($0, recent) }
  }

  mutating func add(
    _ samples: [Int16], at position: AudioPosition
  ) async -> (ranges: [AudioRange], frames: [SpeechSegmenter.Frame]) {
    if buffer.isEmpty { bufferStart = position }
    buffer += samples
    var ranges: [AudioRange] = []
    var frames: [SpeechSegmenter.Frame] = []
    var offset = 0
    while buffer.count - offset >= speechFrameLength {
      let piece = Array(buffer[offset..<offset + speechFrameLength])
      offset += speechFrameLength
      let end = AudioPosition(frames: bufferStart.frames + Int64(speechFrameLength))
      let hasSpeech = await hasSpeech(piece)
      if let range = AudioRange(start: bufferStart, end: end) {
        let frame = SpeechSegmenter.Frame(
          range: range, hasSpeech: hasSpeech, energy: SoundLevel.decibels(piece))
        frames.append(frame)
        if let cut = segmenter.add(frame) { ranges.append(cut) }
        if recent.isEmpty { recentStart = range.start }
        recent += piece
      }
      bufferStart = end
    }
    buffer.removeFirst(offset)
    trimRecent()
    return (ranges, frames)
  }

  /// 保存済みの音声を区切る。区切るたびに渡す。
  static func cutFile(
    _ name: String, from start: AudioPosition, to end: AudioPosition, in store: any AudioFileStore,
    detector: (any SpeechDetector)?, onProgress: (Double) -> Void = { _ in },
    _ receive: (AudioRange) async throws -> Void
  ) async throws {
    var cutter = SpeechCutter(detector: detector)
    var position = start
    while position < end {
      try Task.checkCancellation()
      let next = min(end, AudioPosition(seconds: position.seconds + 10))
      guard let range = AudioRange(start: position, end: next) else { break }
      let samples = try store.read(name, range: range)
      for cut in await cutter.add(samples, at: position).ranges { try await receive(cut) }
      position = next
      onProgress((position.seconds - start.seconds) / (end.seconds - start.seconds))
    }
    if let cut = cutter.finish(at: end) { try await receive(cut) }
  }

  mutating func pause() -> AudioRange? {
    defer { trimRecent() }
    return segmenter.pause()
  }

  /// 区切り終えた音を手放す。
  private mutating func trimRecent() {
    guard let start = segmenter.openStart else {
      recent = []
      return
    }
    recent.removeFirst(min(recent.count, max(0, Int(start.frames - recentStart.frames))))
    recentStart = start
  }

  /// 講演を `position` で終える。1単位に満たない残りの音も含める。
  mutating func finish(at position: AudioPosition) -> AudioRange? {
    buffer = []
    recent = []
    guard let range = segmenter.finish() else { return nil }
    // 残りは32ミリ秒より短い。声が続いたまま終わったときだけ、終わりを延ばす
    let gap = position.frames - range.end.frames
    let end = (0..<Int64(speechFrameLength)).contains(gap) ? position : range.end
    return AudioRange(start: range.start, end: end)
  }

  private mutating func hasSpeech(_ piece: [Int16]) async -> Bool {
    if let detector {
      if let result = try? await detector.hasSpeech(piece) { return result }
      self.detector = nil
    }
    return SoundLevel.decibels(piece) > Self.fallbackThreshold
  }
}
