import Foundation
import Testing

@testable import Domain

@Suite("翻訳とノートの規則")
struct NoteRulesTests {
  private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

  private func source(
    _ id: Int64, talk: Int64 = 1, seconds: Double, at offset: Double = 0,
    text: String = "Text."
  ) -> TranslationSource {
    .init(
      segmentID: id, talkID: talk, text: text, seconds: seconds,
      spokenAt: epoch.addingTimeInterval(offset))
  }

  private func segment(_ id: Int64, start: Double, seconds: Double = 10) throws -> Segment {
    let range = try #require(
      AudioRange(start: .init(seconds: start), end: .init(seconds: start + seconds)))
    return Segment(
      id: id, talkID: 1, range: range, startedAt: epoch, text: "text", status: .done,
      failureCount: 0)
  }

  private func talk(name: String) -> Talk {
    .init(
      id: 1, sessionID: 1, name: name, language: .english, start: .zero, end: nil,
      startedAt: epoch, noteStatus: nil, noteFile: nil)
  }

  @Test(
    "かなを含む文だけを日本語とみなす",
    arguments: [
      ("これはテスト", true), ("カタカナ", true), ("AIの話", true), ("Hello", false),
      ("人工智能", false), ("", false), ("ー・", false),
    ])
  func japanese(text: String, expected: Bool) {
    #expect(JapaneseText.isJapanese(text) == expected)
  }

  @Test("10秒ぶんたまるか、10秒たつか、講演が終わるまで翻訳を待つ")
  func batchTiming() {
    let short = [source(1, seconds: 4), source(2, seconds: 4)]
    let soon = epoch.addingTimeInterval(9)
    #expect(TranslationRules.batch(short, isTalkEnded: false, now: soon).isEmpty)
    #expect(TranslationRules.batch(short, isTalkEnded: true, now: soon).count == 2)
    #expect(
      TranslationRules.batch(short, isTalkEnded: false, now: epoch.addingTimeInterval(10)).count
        == 2)
    #expect(
      TranslationRules.batch([source(1, seconds: 26)], isTalkEnded: false, now: epoch).count == 1)
  }

  @Test("文の途中で切れた発言は続きを待ち、前の発言は先に訳す")
  func unfinishedSentence() {
    let whole = source(1, seconds: 26)
    let cut = source(2, seconds: 30, text: "My definition is that")
    let later = epoch.addingTimeInterval(TranslationRules.maximumSentenceWait)
    func ids(_ sources: [TranslationSource], isTalkEnded: Bool = false, now: Date) -> [Segment.ID] {
      TranslationRules.batch(sources, isTalkEnded: isTalkEnded, now: now).map(\.segmentID)
    }
    #expect(ids([whole, cut], now: epoch) == [1])
    #expect(ids([cut], now: epoch) == [])
    #expect(ids([cut], now: later) == [2])
    #expect(ids([cut], isTalkEnded: true, now: epoch) == [2])
    #expect(ids([cut, source(3, seconds: 2)], now: epoch) == [2, 3])
    #expect(!TranslationRules.endsSentence("My definition is that."))
    #expect(TranslationRules.endsSentence("Who said that?"))
    #expect(TranslationRules.endsSentence("He said \"go.\" "))
  }

  @Test("1回の翻訳に、別の講演や5分を超える分を混ぜない")
  func batchLimits() {
    let mixed = [source(1, seconds: 5), source(2, talk: 2, seconds: 5)]
    #expect(TranslationRules.batch(mixed, isTalkEnded: false, now: epoch).map(\.segmentID) == [1])
    let many = (1...20).map { source($0, seconds: 30) }
    #expect(TranslationRules.batch(many, isTalkEnded: false, now: epoch).count == 10)
  }

  @Test("訳は頼んだ番号だけを受け取り、欠けた番号を返す")
  func match() {
    let result = TranslationRules.match(
      requested: [1, 2, 3], returned: [(1, "一"), (9, "余計"), (2, " "), (1, "二回目")])
    #expect(result.translated == [1: "一"])
    #expect(result.missing == [2, 3])
  }

  @Test("区間を講演の始まりから15分ぶんずつに分ける")
  func split() throws {
    let segments = [
      try segment(1, start: 100), try segment(2, start: 999), try segment(3, start: 1_000),
      try segment(4, start: 2_800),
    ]
    let groups = NoteRules.split(segments, from: .init(seconds: 100))
    #expect(groups.map { $0.map(\.id) } == [[1, 2], [3], [4]])
  }

  @Test("印がすべて順にそろったときだけ中身を分ける")
  func sections() {
    let text = "@@@甲@@@\n一\n\n@@@乙@@@\n二\n"
    #expect(MarkedSections.parse(text, names: ["甲", "乙"]) == ["一", "二"])
    #expect(MarkedSections.parse(text, names: ["乙", "甲"]) == nil)
    #expect(MarkedSections.parse("本文だけ", names: ["甲"]) == nil)
  }

  @Test("要件定義の見出しの順でMarkdownにする")
  func markdown() {
    let text = NoteRules.markdown(
      talk: talk(name: "基調\n講演"), length: 3_900, isJapanese: false,
      summary: .init(
        overview: "流れ", points: "- 点", digest: "## 話題\n説明\n### 結論\n- 一", keywords: "- 語",
        questions: "- 何を勧めましたか"),
      bodies: [
        .init(original: "A", translation: "あ", doubts: ""),
        .init(original: "B", translation: "い", doubts: "- 怪しい"),
      ], timeZone: .gmt)
    #expect(
      text.split(separator: "\n").filter { $0.hasPrefix("# ") || $0.hasPrefix("## ") } == [
        "# 基調 講演", "## 要約", "## 要点", "## まとめ", "## キーワード", "## 製品と技術の名前",
        "## よくある質問", "## 日本語訳", "## 原文", "## 聞き取りが怪しい所",
      ])
    #expect(text.contains("2027年1月15日 08:00 / 1時間5分 / 英語"))
    #expect(text.contains("## 要約\n\n流れ\n\n## 要点\n\n- 点\n\n## まとめ\n\n### 話題\n説明\n### 結論\n- 一\n"))
    #expect(text.contains("## 日本語訳\n\nあ\n\nい\n"))
    #expect(text.contains("## 製品と技術の名前\n\nなし\n"))
    #expect(text.contains("## よくある質問\n\n- 何を勧めましたか\n"))
    let digestSource = NoteRules.withoutOriginal(text)
    #expect(!digestSource.contains("A\n\nB"))
    #expect(digestSource.contains("- 怪しい"))
  }

  @Test("講演名に使えない文字や長さがあっても、安全なファイル名にする")
  func fileName() {
    #expect(
      NoteRules.fileName(for: talk(name: "../a/b:c"), attempt: 1, timeZone: .gmt)
        == "2027-01-15 0800 ..-a-b-c.md")
    #expect(
      NoteRules.fileName(for: talk(name: ""), attempt: 2, timeZone: .gmt)
        == "2027-01-15 0800 名前のない講演 (2).md")
    let long = NoteRules.fileName(
      for: talk(name: String(repeating: "講", count: 200)), attempt: 1, timeZone: .gmt)
    #expect(long.utf8.count <= 255)
  }

  @Test("容量と電源の境目")
  func device() {
    #expect(!DeviceRules.canStart(freeBytes: 4_999_999_999))
    #expect(DeviceRules.canStart(freeBytes: 5_000_000_000))
    #expect(DeviceRules.isDiskWarning(freeBytes: 1_999_999_999))
    #expect(!DeviceRules.isDiskWarning(freeBytes: 2_000_000_000))
    #expect(DeviceRules.isPowerWarning(.init(isPluggedIn: false, percent: 20)))
    #expect(!DeviceRules.isPowerWarning(.init(isPluggedIn: false, percent: 21)))
    #expect(!DeviceRules.isPowerWarning(.init(isPluggedIn: true, percent: 5)))
    #expect(!DeviceRules.isPowerWarning(.init(isPluggedIn: false, percent: nil)))
  }
}
