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

/// まとめて翻訳を呼ぶ規則。
public enum TranslationRules {
  /// この長さがたまったら呼ぶ。
  public static let batchSeconds = 60.0
  /// 一番古い発言からこの時間がたったら呼ぶ。
  public static let maximumWait: TimeInterval = 60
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
    let sameTalk = sources.prefix { $0.talkID == first.talkID }
    let total = sameTalk.reduce(0) { $0 + $1.seconds }
    guard
      total >= batchSeconds || isTalkEnded || sameTalk.count < sources.count
        || now.timeIntervalSince(first.spokenAt) >= maximumWait
    else { return [] }

    var seconds = 0.0
    return Array(
      sameTalk.prefix { source in
        defer { seconds += source.seconds }
        return seconds == 0 || seconds + source.seconds <= maximumBatchSeconds
      })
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

  /// 前の訳の最後の2文。
  public static func lastSentences(_ text: String, count: Int = 2) -> String {
    var sentences: [String] = []
    var current = ""
    for character in text {
      current.append(character)
      if "。！？!?\n".contains(character) {
        sentences.append(current)
        current = ""
      }
    }
    sentences.append(current)
    return
      sentences
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }.suffix(count).joined()
  }
}
