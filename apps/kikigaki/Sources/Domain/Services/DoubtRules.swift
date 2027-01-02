import Foundation

/// Claudeが挙げた、聞き取りを誤っていそうな所の確かめ方。
public enum DoubtRules {
  public static let maximumPhraseLength = 100
  static let maximumCandidates = 3
  static let maximumReasonLength = 300

  /// Claudeの返事の1件。同じ語句が出てくる文の番号を持つ。
  public struct Found: Equatable, Sendable {
    public let phrase: String
    public let candidates: [String]
    public let reason: String
    public let segmentIDs: [Segment.ID]
    /// 人が確かめなくても直してよいほど、確実か。
    public let isSure: Bool

    public init(
      phrase: String, candidates: [String], reason: String, segmentIDs: [Segment.ID],
      isSure: Bool = false
    ) {
      self.phrase = phrase
      self.candidates = candidates
      self.reason = reason
      self.segmentIDs = segmentIDs
      self.isSure = isSure
    }
  }

  /// 名前のつづりを直す前に見つけた語句を、今の文に合わせる。つづりを直すだけで済んだものは返さない。
  public static func current(_ doubts: [Doubt], texts: [Segment.ID: String]) -> [Doubt] {
    doubts.compactMap { doubt in
      let content = doubt.content
      let phrase = ProductNames.spell(content.phrase)
      guard let text = texts[content.segmentID], !text.contains(content.phrase),
        phrase != content.phrase, text.contains(phrase)
      else { return doubt }
      let candidates = content.candidates.filter { $0 != phrase }
      if candidates.isEmpty, !content.candidates.isEmpty { return nil }
      return .init(
        id: doubt.id,
        content: .init(
          segmentID: content.segmentID, phrase: phrase, candidates: candidates,
          reason: content.reason),
        isChecked: doubt.isChecked, isAutomatic: doubt.isAutomatic)
    }
  }

  /// 渡した文に本当に出てくる語句だけを、文ごとに分けて返す。同じ文の同じ語句は、初めのものを使う。
  public static func match(_ found: [Found], texts: [Segment.ID: String]) -> [Doubt.Content] {
    var seen: Set<String> = []
    return found.flatMap { item -> [Doubt.Content] in
      let phrase = item.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !phrase.isEmpty, phrase.count <= maximumPhraseLength else { return [] }
      var candidates: [String] = []
      // 候補も、文と同じつづりにそろえる
      for candidate in item.candidates.compactMap(TranscriptEdit.singleLine)
        .map(ProductNames.spell)
      where candidate != phrase && candidate.count <= maximumPhraseLength
        && !candidates.contains(candidate)
      {
        candidates.append(candidate)
      }
      let reason = (TranscriptEdit.singleLine(item.reason) ?? "").prefix(maximumReasonLength)
      return item.segmentIDs.compactMap { id in
        guard texts[id]?.contains(phrase) == true, seen.insert("\(id) \(phrase)").inserted
        else { return nil }
        return .init(
          segmentID: id, phrase: phrase, candidates: Array(candidates.prefix(maximumCandidates)),
          reason: String(reason))
      }
    }
  }
}
