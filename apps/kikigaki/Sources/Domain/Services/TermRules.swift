import Foundation

/// 用語が増えても、Claudeに渡す量が増えないようにする規則。
public enum TermRules {
  /// 文章に出てくる用語。迷うものは渡す。
  public static func relevant(_ terms: [Term], in texts: [String]) -> [Term] {
    guard !terms.isEmpty else { return [] }
    let text = Key(texts.joined(separator: "\n"))
    return terms.filter { term in
      // 聞こえ方を書いていなければ、どう聞き取られるか分からない
      if term.content.heard == term.content.written { return true }
      return forms(of: term.content).contains(where: text.contains)
    }
  }

  /// 正しい書き方の一覧。同じ書き方は1つにまとめる。
  public static func spellings(_ terms: [Term]) -> [String] {
    var seen: Set<String> = []
    return terms.map(\.content.written).filter { seen.insert($0).inserted }
  }

  private static func forms(of content: Term.Content) -> [Key] {
    var forms = [Key(content.heard), Key(content.written)]
    // 英語の講演では、かなで登録した名前がローマ字で出てくる
    if JapaneseText.isJapanese(content.heard),
      let latin = content.heard.applyingTransform(.toLatin, reverse: false)
    {
      forms.append(Key(latin))
    }
    return forms
  }

  /// 空白、記号、大文字と小文字、全角と半角、ひらがなとカタカナ、長音の違いを無くした形。
  private struct Key {
    private var bytes: [UInt8] = []
    /// その位置が英単語の途中ではないか。最後の文字の後ろも含む。
    private var isEdge: [Bool] = []

    init(_ text: String) {
      var isSeparated = true
      for scalar in text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
        let kept: Unicode.Scalar
        switch scalar {
        case "ー", "・", "-", "‐", "_", ".", ",", "、", "。", "'", "’", "?", "!":
          isSeparated = true
          continue
        case "ぁ"..."ゖ": kept = Unicode.Scalar(scalar.value + 0x60) ?? scalar
        default:
          if scalar.properties.isWhitespace {
            isSeparated = true
            continue
          }
          kept = scalar
        }
        for byte in String(kept).utf8 {
          isEdge.append(isSeparated || !Self.isWord(byte) || !Self.isWord(bytes.last))
          bytes.append(byte)
          isSeparated = false
        }
      }
      isEdge.append(true)
    }

    /// 「ID」が「did」の中で見つからないように、英単語の途中からは探さない。複数形のsは許す。
    func contains(_ other: Key) -> Bool {
      guard let first = other.bytes.first else { return true }
      let count = other.bytes.count
      guard count <= bytes.count else { return false }
      for start in 0...(bytes.count - count) where bytes[start] == first && isEdge[start] {
        let end = start + count
        guard bytes[start..<end].elementsEqual(other.bytes) else { continue }
        if isEdge[end] || (bytes[end] == UInt8(ascii: "s") && isEdge[end + 1]) { return true }
      }
      return false
    }

    private static func isWord(_ byte: UInt8?) -> Bool {
      guard let byte else { return false }
      return (0x30...0x39).contains(byte) || (0x61...0x7A).contains(byte)
    }
  }
}
