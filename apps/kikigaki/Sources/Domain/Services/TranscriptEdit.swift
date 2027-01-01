import Foundation

/// 本人が直した文の規則。
public enum TranscriptEdit {
  /// 1つの区間は最長30秒なので、これより長い文は話した内容ではないとみなす。
  public static let maximumLength = 5_000

  /// 保存する形。Markdownで書けるように、改行と行の初めの空白は残す。空か長すぎればnil。
  public static func normalize(_ text: String) -> String? {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacing(/[\r\u{85}\u{2028}\u{2029}]/, with: "\n")
      .replacing(/(?m)[^\S\n]+$/, with: "")
      .replacing(/\n{3,}/, with: "\n\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return lines.isEmpty || lines.count > maximumLength ? nil : lines
  }

  /// 語句や理由の形。改行は空白にして1行にする。空か長すぎればnil。
  static func singleLine(_ text: String) -> String? {
    let line = text.components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }.joined(separator: " ")
    return line.isEmpty || line.count > maximumLength ? nil : line
  }
}
