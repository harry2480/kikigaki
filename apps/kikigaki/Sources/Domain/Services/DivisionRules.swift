import Foundation

/// 複数の講演が入った録音の分け方。
public enum DivisionRules {
  /// 1回に読ませる文字数。7時間の講演がおよそ40万文字。これより長い録音は、いくつかに分けて読ませる。
  public static let maximumCharacters = 400_000
  public static let maximumNameLength = 200

  /// 見つかった範囲のうち、使えるものだけを音声の順に並べる。重なっていれば、後の始まりで前を終える。
  public static func clean(_ found: [DivisionPart], order: [Segment.ID]) -> [DivisionPart] {
    let index = indexes(order)
    let sorted = found.compactMap { part -> (first: Int, last: Int, part: DivisionPart)? in
      guard let first = index[part.first], let last = index[part.last], first <= last else {
        return nil
      }
      return (first, last, part)
    }.sorted { $0.first < $1.first }
    var result: [(first: Int, last: Int, part: DivisionPart)] = []
    for item in sorted {
      if let previous = result.last {
        guard previous.first < item.first else { continue }
        result[result.count - 1].last = min(previous.last, item.first - 1)
      }
      result.append(item)
    }
    return result.map {
      .init(
        first: order[$0.first], last: order[$0.last], name: normalize($0.part.name),
        isRepeated: $0.part.isRepeated, isSure: $0.part.isSure)
    }
  }

  /// この範囲で分けられるか。1つ以上あり、音声の順に並び、重ならない。間は空いていてよい。
  public static func isValid(_ parts: [DivisionPart], order: [Segment.ID]) -> Bool {
    let index = indexes(order)
    var next = 0
    for part in parts {
      guard let first = index[part.first], let last = index[part.last], next <= first,
        first <= last, part.name.count <= maximumNameLength
      else { return false }
      next = last + 1
    }
    return !parts.isEmpty
  }

  /// `start` から1回に読ませる範囲。
  public static func window(_ lengths: [Int], from start: Int) -> Range<Int> {
    var end = start
    var total = 0
    while end < lengths.count, end == start || total + lengths[end] <= maximumCharacters {
      total += lengths[end]
      end += 1
    }
    return start..<end
  }

  /// 講演名に登壇者を添える。
  public static func name(title: String, speaker: String) -> String {
    let title = normalize(title)
    let speaker = normalize(speaker)
    guard !speaker.isEmpty, !title.contains(speaker) else { return title }
    return title.isEmpty ? speaker : normalize("\(title)（\(speaker)）")
  }

  public static func normalize(_ name: String) -> String {
    String(
      name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maximumNameLength))
  }

  private static func indexes(_ order: [Segment.ID]) -> [Segment.ID: Int] {
    Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
  }
}
