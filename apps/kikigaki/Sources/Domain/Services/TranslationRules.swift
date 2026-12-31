import Foundation

/// 訳を待っている原文。
public struct TranslationSource: Equatable, Sendable {
  public let segmentID: Segment.ID
  public let talkID: Talk.ID
  public let text: String
  public let seconds: Double
  /// 話し終わった時刻。
  public let spokenAt: Date

  public init(
    segmentID: Segment.ID, talkID: Talk.ID, text: String, seconds: Double, spokenAt: Date
  ) {
    self.segmentID = segmentID
    self.talkID = talkID
    self.text = text
    self.seconds = seconds
    self.spokenAt = spokenAt
  }
}

/// 直前の発言と、その訳。
public struct TranslatedText: Equatable, Sendable {
  public let original: String
  public let translation: String

  public init(original: String, translation: String) {
    self.original = original
    self.translation = translation
  }
}

/// まとめて翻訳を呼ぶ規則。
public enum TranslationRules {
  /// この長さがたまったら呼ぶ。ひと続きの発言は、たいてい1つでこれを超える。
  public static let batchSeconds = 10.0
  /// 短い発言だけのときも、一番古いものからこの時間がたったら呼ぶ。
  public static let maximumWait: TimeInterval = 10
  /// 文の途中で切れた発言は、続きと一緒に訳すために、この時間まで待つ。1つの発言は最長で30秒。
  public static let maximumSentenceWait: TimeInterval = 40
  /// 話のつながりが分かるよう、直前の発言をこの数だけ添える。
  public static let previousCount = 3
  /// 遅れを取り戻すときも、1回でこれより多くは渡さない。
  public static let maximumBatchSeconds = 300.0
  public static let timeout: TimeInterval = 60

  /// 日本語に訳す必要がある文か。
  public static func isNeeded(_ text: String) -> Bool {
    !text.isEmpty && !JapaneseText.isJapanese(text)
  }

  /// 今呼ぶべきもの。まだ待つなら空。`sources` は古い順。1回で1つの講演だけを扱う。
  public static func batch(
    _ sources: [TranslationSource], isTalkEnded: Bool, now: Date
  ) -> [TranslationSource] {
    guard let first = sources.first else { return [] }
    var sameTalk = sources.prefix { $0.talkID == first.talkID }
    let isLatest = !isTalkEnded && sameTalk.count == sources.count
    if isLatest, let last = sameTalk.last, !endsSentence(last.text),
      now.timeIntervalSince(last.spokenAt) < maximumSentenceWait
    {
      sameTalk.removeLast()
    }
    let total = sameTalk.reduce(0) { $0 + $1.seconds }
    guard
      total >= batchSeconds || !isLatest
        || now.timeIntervalSince(first.spokenAt) >= maximumWait
    else { return [] }

    var seconds = 0.0
    return Array(
      sameTalk.prefix { source in
        defer { seconds += source.seconds }
        return seconds == 0 || seconds + source.seconds <= maximumBatchSeconds
      })
  }

  /// 文字起こしは、途中で切れた文にも点を付けることがある。この語で終わっていれば、続きがあるとみなす。
  private static let openWords: Set<Substring> = [
    "that", "the", "a", "an", "and", "or", "but", "because", "to", "of",
  ]

  /// 文の終わりまで話しているか。
  static func endsSentence(_ text: String) -> Bool {
    let end = text.last { !$0.isWhitespace && !"\"'”’)]」』）".contains($0) }
    guard let end else { return true }
    let word = text.lowercased().split(whereSeparator: { !$0.isLetter }).last
    return ".?!。？！".contains(end) && !(end == "." && openWords.contains(word ?? ""))
  }

  /// 返ってきた訳のうち、頼んだ番号のものだけを取り出す。同じ番号は最初のものを使う。
  public static func match(
    requested: [Segment.ID], returned: [(id: Segment.ID, text: String)]
  ) -> (translated: [Segment.ID: String], missing: [Segment.ID]) {
    let wanted = Set(requested)
    var translated: [Segment.ID: String] = [:]
    for (id, text) in returned where wanted.contains(id) && translated[id] == nil {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { translated[id] = trimmed }
    }
    return (translated, requested.filter { translated[$0] == nil })
  }
}
