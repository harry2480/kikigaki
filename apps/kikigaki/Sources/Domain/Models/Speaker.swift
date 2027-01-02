import Foundation

/// 1つの講演の中で聞き分けた話者。
public struct Speaker: Equatable, Sendable {
  public static let maximumNameLength = 50

  /// 話した順の番号。1から始まる。
  public let number: Int
  /// 本人が付けた名前。付けていなければ空。
  public let name: String

  public init(number: Int, name: String) {
    self.number = number
    self.name = name
  }

  public var displayName: String { name.isEmpty ? "話者\(number)" : name }

  /// 前後と途中の空白や改行をまとめる。長すぎればnil。空なら、名前を付けていない状態に戻す。
  public static func normalize(_ name: String) -> String? {
    let normalized = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return normalized.count <= maximumNameLength ? normalized : nil
  }
}

/// 文に付け直す話者。
public enum SpeakerChoice: Equatable, Sendable {
  case known(Int)
  /// 同じ名前の話者がいなければ、新しく加える。
  case named(String)
}
