import Foundation

/// 本人が直した文の規則。
public enum TranscriptEdit {
  /// 1つの区間は最長30秒なので、これより長い文は話した内容ではないとみなす。
  public static let maximumLength = 5_000

  /// 保存する形。1つの区間は1行として扱うので、改行は空白にする。空か長すぎればnil。
  public static func normalize(_ text: String) -> String? {
    let line = text.components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }.joined(separator: " ")
    return line.isEmpty || line.count > maximumLength ? nil : line
  }
}
