import Foundation
import Testing

@testable import Domain

@Suite("自動の直し")
struct AutoFixTests {
  private func content(_ phrase: String, _ candidates: String...) -> Doubt.Content {
    .init(segmentID: 1, phrase: phrase, candidates: candidates, reason: "")
  }

  private func found(_ phrase: String, _ candidates: [String], isSure: Bool = true)
    -> DoubtRules.Found
  {
    .init(phrase: phrase, candidates: candidates, reason: "", segmentIDs: [1], isSure: isSure)
  }

  @Test("いつも確実で、候補がいつも同じ1つの語句だけを選ぶ")
  func choosesPhrases() {
    let phrases = AutoFix.phrases(in: [
      found("再起", ["再帰"]), found("再起", ["再帰"]),
      found("制的", ["静的"]), found("制的", ["静的"], isSure: false),
      found("流土", ["粒度"]), found("流土", ["流動"]),
      found("定期", ["定義", "提起"]), found("今居り", []), found("方", ["型"]),
    ])
    #expect(phrases == ["再起"])
  }

  @Test(
    "どこを直すかが決まるときだけ置き換える",
    arguments: [
      ("再起の処理", "再起", "再帰", "再帰の処理"),
      // 2文字の語句が何度も出る
      ("再起を再起する", "再起", "再帰", nil),
      ("ゾッドとゾッド", "ゾッド", "Zod", "ZodとZod"),
      // 英数字の語の一部
      ("IDEのID", "ID", "識別子", "IDEの識別子"),
      ("ACMEX", "ACM", "ACMEX", nil),
      // すでに正しい所がある
      ("アクメ社とアクメ", "アクメ", "アクメ社", nil),
      ("無い", "再起", "再帰", nil),
    ])
  func applies(text: String, phrase: String, value: String, expected: String?) {
    #expect(AutoFix.apply(content(phrase, value), to: text) == expected)
  }

  @Test("候補が1つでなければ置き換えない")
  func needsOneCandidate() {
    #expect(AutoFix.apply(content("再起"), to: "再起") == nil)
    #expect(AutoFix.apply(content("再起", "再帰", "再記"), to: "再起") == nil)
  }

  @Test("直しを順に当て、当てられなければ分からないとする")
  func rebuilds() {
    let fixes = [content("ストレーゾ", "ストレージ"), content("片付け", "型付け")]
    #expect(AutoFix.text("ストレーゾの片付け", fixes: fixes) == "ストレージの型付け")
    #expect(AutoFix.text("ストレーゾだけ", fixes: fixes) == nil)
  }

  @Test("つづりを直す名前が増える前に直した文も、本人が直したとは見なさない")
  func ignoresSpelling() {
    func segment(_ edited: String) -> Segment {
      .init(
        id: 1, talkID: 1, range: AudioRange(start: .zero, end: .init(seconds: 1))!,
        startedAt: .init(timeIntervalSince1970: 0), text: "再起とクーバネティス",
        editedText: edited, status: .done, failureCount: 0)
    }
    let fixes = [content("再起", "再帰")]
    #expect(AutoFix.isUntouched(segment("再帰とクーバネティス"), fixes: fixes))
    #expect(AutoFix.isUntouched(segment("再帰とKubernetes"), fixes: fixes))
    #expect(!AutoFix.isUntouched(segment("再帰とKubernetes!"), fixes: fixes))
  }

  @Test("直す候補も、正式なつづりにする")
  func spellsCandidates() {
    let found = DoubtRules.Found(
      phrase: "クーバネキス", candidates: ["クーバネティス"], reason: "", segmentIDs: [1])
    #expect(
      DoubtRules.match([found], texts: [1: "クーバネキスの話"]).map(\.candidates) == [["Kubernetes"]])
  }
}
