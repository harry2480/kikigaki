import Foundation

/// 15分ぶんのノートの中身。
public struct NoteBody: Equatable, Sendable {
  /// 整えた原文。
  public let original: String
  /// 日本語訳。日本語の講演では空。
  public let translation: String
  /// 聞き取りが怪しい所。
  public let doubts: String

  public init(original: String, translation: String, doubts: String) {
    self.original = original
    self.translation = translation
    self.doubts = doubts
  }
}

public struct NoteSummary: Equatable, Sendable {
  /// 話の流れに沿った要約。
  public let overview: String
  public let points: String
  /// 話題ごとの見出しを付けた、詳しいまとめ。Markdown。
  public let digest: String
  public let keywords: String
  public let names: String
  /// 質問の画面に例として出す、答えが講演の中にある質問。
  public let questions: String

  public init(
    overview: String = "", points: String = "", digest: String = "", keywords: String = "",
    names: String = "", questions: String = ""
  ) {
    self.overview = overview
    self.points = points
    self.digest = digest
    self.keywords = keywords
    self.names = names
    self.questions = questions
  }
}

/// Claudeの返事を、見出しの印で分ける。
public enum MarkedSections {
  public static func marker(_ name: String) -> String { "@@@\(name)@@@" }

  /// 印がすべて1行ずつそろっていなければnil。
  public static func parse(_ text: String, names: [String]) -> [String]? {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var starts: [Int] = []
    for name in names {
      let from = starts.last.map { $0 + 1 } ?? 0
      guard
        let index = lines[from...].firstIndex(where: {
          $0.trimmingCharacters(in: .whitespaces) == marker(name)
        })
      else { return nil }
      starts.append(index)
    }
    return starts.enumerated().map { offset, start in
      let end = offset + 1 < starts.count ? starts[offset + 1] : lines.count
      return lines[(start + 1)..<end].joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }
}

public enum NoteRules {
  /// 整えた原文と訳は、この長さぶんずつ作る。
  public static let partSeconds = 900.0
  /// 1回の呼び出しの時間切れ。
  public static let timeout: TimeInterval = 600

  /// 区間を15分ぶんずつに分ける。区間の途中では分けない。声の無い15分は組を作らない。
  public static func split(_ segments: [Segment], from start: AudioPosition) -> [[Segment]] {
    let partFrames = AudioPosition(seconds: partSeconds).frames
    let groups = Dictionary(grouping: segments) {
      max(0, $0.range.start.frames - start.frames) / partFrames
    }
    return groups.keys.sorted().compactMap { groups[$0] }
  }

  /// 要件定義の形のMarkdownにする。
  public static func markdown(
    talk: Talk, length: Double, isJapanese: Bool, summary: NoteSummary, bodies: [NoteBody],
    timeZone: TimeZone = .current
  ) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy年M月d日 HH:mm"
    func join(_ texts: [String]) -> String {
      let text = texts.filter { !$0.isEmpty }.joined(separator: "\n\n")
      return text.isEmpty ? "なし" : text
    }
    let originals = join(bodies.map { withLowerHeadings($0.original) })
    let sections = [
      ("要約", join([summary.overview])),
      ("要点", join([summary.points])),
      ("まとめ", join([withLowerHeadings(summary.digest)])),
      ("キーワード", join([summary.keywords])),
      ("製品と技術の名前", join([summary.names])),
      ("よくある質問", join([summary.questions])),
      ("日本語訳", isJapanese ? originals : join(bodies.map { withLowerHeadings($0.translation) })),
      ("原文", isJapanese ? "日本語の講演のため、上の本文と同じです。" : originals),
      ("聞き取りが怪しい所", join(bodies.map(\.doubts))),
    ]
    let title = singleLine(talk.displayName)
    let facts = [
      formatter.string(from: talk.startedAt), duration(length), talk.language.label,
    ].joined(separator: " / ")
    return "# \(title)\n\n\(facts)\n\n"
      + sections.map { "## \($0.0)\n\n\($0.1)\n" }.joined(separator: "\n")
  }

  /// ノートの項目の見出しと混ざらないよう、中の見出しを3段目より下にそろえる。
  private static func withLowerHeadings(_ markdown: String) -> String {
    markdown.replacing(/(?m)^#{1,2}[ \t]+/, with: "### ")
  }

  /// まとめに使うため、整えた原文を除く。日本語の本文は「日本語訳」に残る。
  public static func withoutOriginal(_ markdown: String) -> String {
    var isOriginal = false
    return markdown.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
      if line.hasPrefix("## ") { isOriginal = line == "## 原文" }
      return !isOriginal
    }.joined(separator: "\n")
  }

  public static func duration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    return minutes >= 60 ? "\(minutes / 60)時間\(minutes % 60)分" : "\(minutes)分"
  }

  /// 日付と講演名の、安全なファイル名。`attempt` は同じ名前があるときの番号(1から)。
  public static func fileName(for talk: Talk, attempt: Int, timeZone: TimeZone = .current) -> String
  {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HHmm"
    let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
    var name = singleLine(talk.displayName).unicodeScalars
      .map { forbidden.contains($0) ? "-" : String($0) }.joined()
    // ファイル名の上限は255バイト。日付と番号のぶんを残す
    while name.utf8.count > 180 { name.removeLast() }
    let suffix = attempt > 1 ? " (\(attempt))" : ""
    return "\(formatter.string(from: talk.startedAt)) \(name)\(suffix).md"
  }

  /// 今の名前で作られたことがあり得るノートのファイル名。
  public static func fileNames(for talk: Talk, timeZone: TimeZone = .current) -> [String] {
    (1...50).map { fileName(for: talk, attempt: $0, timeZone: timeZone) }
  }

  private static func singleLine(_ text: String) -> String {
    text.components(separatedBy: .newlines).joined(separator: " ")
      .trimmingCharacters(in: .whitespaces)
  }
}

extension Talk {
  /// 名前が空欄の講演の呼び方。
  public var displayName: String { name.isEmpty ? "名前のない講演" : name }
}
