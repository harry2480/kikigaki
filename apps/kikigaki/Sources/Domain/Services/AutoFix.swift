import Foundation

/// 聞き間違いのうち、確実なものの自動の直し。原文は変えず、いつでも機械の文から組み立て直せる形で直す。
public enum AutoFix {
  /// 自動で直してよい語句。同じ語句は、どこで見つけたときも確実で、候補が同じ1つのときだけ含める。
  public static func phrases(in found: [DoubtRules.Found]) -> Set<String> {
    let groups = Dictionary(grouping: found) {
      $0.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return Set(
      groups.filter { phrase, items in
        // 1文字の語句は、ほかの語の一部にも出る
        phrase.count > 1 && items.allSatisfy { $0.isSure && $0.candidates.count == 1 }
          && Set(items.map(\.candidates)).count == 1
      }.keys)
  }

  /// 文の中の語句を置き換える。どこを直すかが1つに決まらなければnil。
  public static func apply(_ content: Doubt.Content, to text: String) -> String? {
    guard content.candidates.count == 1, let value = content.candidates.first else { return nil }
    let phrase = content.phrase
    let places = occurrences(of: phrase, in: text)
    // 2文字の語句が何度も出る文では、違う意味の所が混ざりうる
    guard !places.isEmpty, phrase.count > 2 || places.count == 1 else { return nil }
    // 「アクメ」を「アクメ社」に直すような候補で、すでに正しい所を壊さない
    guard !(value.contains(phrase) && text.contains(value)) else { return nil }
    var result = text
    for place in places.reversed() { result.replaceSubrange(place, with: value) }
    return TranscriptEdit.normalize(result)
  }

  /// 機械の文に、自動の直しを順に当てた文。当てられない直しがあればnil。
  public static func text(_ original: String, fixes: [Doubt.Content]) -> String? {
    var text = original
    for fix in fixes {
      guard let next = apply(fix, to: text) else { return nil }
      text = next
    }
    return text
  }

  /// 今の文が、機械の文か、自動の直しだけを当てた文か。違えば、本人が直している。
  public static func isUntouched(_ segment: Segment, fixes: [Doubt.Content]) -> Bool {
    guard let original = segment.spelledText, let current = segment.currentText else {
      return false
    }
    // 直した後に、つづりを直す名前がアプリに増えていても、本人の直しと取り違えない
    return text(original, fixes: fixes).map(ProductNames.spell) == ProductNames.spell(current)
  }

  /// 語句が出てくる所。英数字の語の一部は数えない。画面の `lib/doubts.js` の `occurrences` と同じ。
  static func occurrences(of phrase: String, in text: String) -> [Range<String.Index>] {
    func isWord(_ letter: Character?) -> Bool {
      letter.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
    }
    var found: [Range<String.Index>] = []
    var start = text.startIndex
    while !phrase.isEmpty, let range = text.range(of: phrase, range: start..<text.endIndex) {
      let before =
        range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
      let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
      let isPart =
        isWord(phrase.first) && isWord(before) || isWord(phrase.last) && isWord(after)
      if !isPart { found.append(range) }
      start = isPart ? text.index(after: range.lowerBound) : range.upperBound
    }
    return found
  }
}
