/// 本人のスマホに渡してよい、短い音の範囲。
///
/// 音声をMacの外に出す唯一の所なので、求められた文の終わりまでに限る。
public enum ClipRules {
  static let marginSeconds = 1.0
  static let maximumSeconds = 40.0

  /// `position` を話している文の、その少し前から文の終わりまで。文の中でなければnil。
  public static func range(
    at position: AudioPosition, segments: [AudioRange], talk: AudioRange
  ) -> AudioRange? {
    guard let segment = segments.last(where: { $0.start <= position && position <= $0.end })
    else { return nil }
    let start = max(talk.start, .init(seconds: position.seconds - marginSeconds))
    let end = min(
      talk.end, .init(seconds: segment.end.seconds + marginSeconds),
      .init(seconds: start.seconds + maximumSeconds))
    return AudioRange(start: start, end: end)
  }
}
