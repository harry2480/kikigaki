import Foundation
import Testing

@testable import Domain

@Test(
  "製品や技術の名前を、正式なつづりに直す",
  arguments: [
    ("タイプスクリプトで書きます。", "TypeScriptで書きます。"),
    ("クロードコードとクロードを使う", "Claude CodeとClaudeを使う"),
    ("フルスタックタイプスクリプトエンジニア", "フルスタックTypeScriptエンジニア"),
    ("スラック、ノーション", "Slack、Notion"),
    ("ドッカーファイル", "Dockerfile"),
    ("タンスタックスタート", "TanStack Start"),
    ("Reactタイプスクリプト", "React TypeScript"),
    ("タイプスクリプトSDK", "TypeScript SDK"),
  ])
func spellNames(heard: String, written: String) {
  #expect(ProductNames.spell(heard) == written)
  #expect(ProductNames.spell(written) == written)
}

@Test(
  "ほかの意味の語や人の名前は、変えない",
  arguments: [
    "サーバーとエージェントとリポジトリ", "リアクションとスラックス", "クロード・モネの絵", "ジャバラ",
    "ホノルルとスラックライン", "アズールとプロメテウス",
    "Hello, world.", "",
  ])
func keepOtherWords(text: String) {
  #expect(ProductNames.spell(text) == text)
}

@Test("機械の文だけを直し、原文と本人が直した文は変えない")
func spellOnlyMachineText() throws {
  let range = try #require(AudioRange(start: .zero, end: .init(seconds: 10)))
  func segment(edited: String?) -> Segment {
    Segment(
      id: 1, talkID: 1, range: range, startedAt: .distantPast, text: "ドッカーです", editedText: edited,
      status: .done, failureCount: 0)
  }
  #expect(segment(edited: nil).currentText == "Dockerです")
  #expect(segment(edited: nil).text == "ドッカーです")
  #expect(segment(edited: "ドッカーだ").currentText == "ドッカーだ")
}

@Test("前に見つけた怪しい語句も、直したつづりに合わせる")
func respellDoubts() {
  func doubt(_ id: Int64, _ phrase: String, _ candidates: [String]) -> Doubt {
    Doubt(
      id: id,
      content: .init(segmentID: 1, phrase: phrase, candidates: candidates, reason: "理由"),
      isChecked: false)
  }
  let current = DoubtRules.current(
    [doubt(1, "ドッカーを最起動", ["Dockerを再起動"]), doubt(2, "ドッカー", ["Docker"]), doubt(3, "最起動", [])],
    texts: [1: "Dockerを最起動します"])
  #expect(current == [doubt(1, "Dockerを最起動", ["Dockerを再起動"]), doubt(3, "最起動", [])])
}

@Test("対応表のどの名前も、ほかの名前に食われずに直り、もう一度直しても変わらない")
func spellEveryName() {
  let names =
    ProductNames.distinctive + ProductNames.whole.map { (heard: $0.key, written: $0.value) }
  for name in names {
    #expect(ProductNames.spell(name.heard) == name.written)
    #expect(ProductNames.spell(name.written) == name.written)
  }
}
