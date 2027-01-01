import Foundation

/// Claudeの返事を、答えと、続けて聞けそうな質問の候補に分ける。
///
/// 呼ぶ回数を増やさないよう、候補は答えの後に続けて書かせる。
struct AnswerText: Equatable {
  /// この行から後ろが候補。
  static let mark = "@@@続きの質問@@@"
  static let suggestionCount = 3
  /// 1つのボタンに収まらない候補は使わない。
  static let suggestionLimit = 60

  let answer: String
  let suggestions: [String]

  init(_ response: String) {
    guard let mark = response.range(of: Self.mark) else {
      answer = Self.shown(response).trimmingCharacters(in: .whitespacesAndNewlines)
      suggestions = []
      return
    }
    answer = response[..<mark.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    var found: [String] = []
    for line in response[mark.upperBound...].split(whereSeparator: \.isNewline) {
      let text = line.trimmingPrefix(/\s*(?:[-*・]|\d+[.)])\s*/)
        .trimmingCharacters(in: .whitespaces)
      if !text.isEmpty, text.count <= Self.suggestionLimit, !found.contains(text) {
        found.append(text)
      }
    }
    suggestions = Array(found.prefix(Self.suggestionCount))
  }

  /// 書きかけの返事のうち、画面に出す分。区切りの行は、途中まででも出さない。
  static func shown(_ response: String) -> String {
    if let range = response.range(of: mark) { return String(response[..<range.lowerBound]) }
    let start = response.lastIndex(of: "\n").map { response.index(after: $0) }
    let line = response[(start ?? response.startIndex)...]
    guard !line.isEmpty, mark.hasPrefix(line) else { return response }
    return String(response[..<line.startIndex])
  }
}
