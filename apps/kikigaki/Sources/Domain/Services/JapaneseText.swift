/// 日本語の文かどうか。
public enum JapaneseText {
  /// かなを含む文は日本語とみなす。漢字だけの文は中国語かもしれないので、日本語とみなさない。
  public static func isJapanese(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
      switch scalar.value {
      // 長音と中点は、かなの無い文にも使われるので数えない
      case 0x3041...0x3096, 0x30A1...0x30FA, 0xFF66...0xFF6F, 0xFF71...0xFF9D: true
      default: false
      }
    }
  }
}
