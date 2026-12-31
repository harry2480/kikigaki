/// 話の切れ目で音声を区間に分ける規則。数値は要件定義の「録音と区切りの規則」。
public struct SpeechSegmenter: Sendable {
  public struct Rules: Sendable {
    public var minimumSeconds = 5.0
    public var silenceSeconds = 0.8
    public var maximumSeconds = 30.0
    public var searchSeconds = 5.0
    /// 話し始めを切り落とさないよう、声が見つかる少し前から含める。
    public var leadSeconds = 0.3

    public init() {}
  }

  /// 音声の短い一区切り。
  public struct Frame: Sendable {
    public let range: AudioRange
    public let hasSpeech: Bool
    /// 音の大きさ。比べるためだけに使う。
    public let energy: Double

    public init(range: AudioRange, hasSpeech: Bool, energy: Double) {
      self.range = range
      self.hasSpeech = hasSpeech
      self.energy = energy
    }
  }

  private let rules: Rules
  /// まだ区切っていない音。声が見つかるまでは、直前の少しだけを持つ。
  private var frames: [Frame] = []
  private var hasSpeech = false
  private var silenceStart: AudioPosition?

  public init(rules: Rules = Rules()) {
    self.rules = rules
  }

  /// まだ区切っていない音の始まり。
  public var openStart: AudioPosition? { frames.first?.range.start }

  /// まだ区切っていない、声の入った音の範囲。
  public var openRange: AudioRange? {
    guard hasSpeech, let first = frames.first, let last = frames.last else { return nil }
    return AudioRange(start: first.range.start, end: last.range.end)
  }

  /// 音を1つ足し、区切れたら区間を返す。
  public mutating func add(_ frame: Frame) -> AudioRange? {
    append(frame)
    guard hasSpeech, let start = frames.first?.range.start else { return nil }
    let now = frame.range.end

    // 小数の誤差で境目がずれないよう、標本の数で比べる
    if Self.reaches(rules.minimumSeconds, from: start, to: now), let silenceStart,
      Self.reaches(rules.silenceSeconds, from: silenceStart, to: now)
    {
      return cut(at: now)
    }
    if Self.reaches(rules.maximumSeconds, from: start, to: now) {
      return cut(at: quietestPosition(before: now))
    }
    return nil
  }

  /// 一時停止。短い音声は、再開した後の音声とつなぐ。
  public mutating func pause() -> AudioRange? {
    guard hasSpeech, let first = frames.first, let last = frames.last,
      Self.reaches(rules.minimumSeconds, from: first.range.start, to: last.range.end)
    else { return nil }
    return cut(at: last.range.end)
  }

  /// 講演の終わり。短くても、声があれば処理する。
  public mutating func finish() -> AudioRange? {
    defer { reset() }
    guard hasSpeech, let last = frames.last else { return nil }
    return cut(at: last.range.end)
  }

  private mutating func append(_ frame: Frame) {
    frames.append(frame)
    if frame.hasSpeech {
      hasSpeech = true
      silenceStart = nil
    } else if silenceStart == nil {
      silenceStart = frame.range.start
    }
    guard !hasSpeech else { return }
    let lead = rules.leadSeconds
    frames.removeAll { Self.reaches(lead, from: $0.range.end, to: frame.range.end) }
  }

  private static func reaches(
    _ seconds: Double, from start: AudioPosition, to end: AudioPosition
  ) -> Bool {
    end.frames - start.frames >= AudioPosition(seconds: seconds).frames
  }

  private mutating func cut(at end: AudioPosition) -> AudioRange? {
    guard let start = frames.first?.range.start else { return nil }
    let rest = frames.filter { $0.range.start >= end }
    reset()
    for frame in rest { append(frame) }
    return AudioRange(start: start, end: end)
  }

  private func quietestPosition(before now: AudioPosition) -> AudioPosition {
    let candidates = frames.filter {
      now.frames - $0.range.start.frames <= AudioPosition(seconds: rules.searchSeconds).frames
    }
    // 同じ静かさなら後ろを選び、なるべく長くまとめる
    let quietest = candidates.reversed().min { $0.energy < $1.energy }
    return quietest?.range.end ?? now
  }

  private mutating func reset() {
    frames = []
    hasSpeech = false
    silenceStart = nil
  }
}
