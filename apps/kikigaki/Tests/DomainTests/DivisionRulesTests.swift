import Testing

@testable import Domain

@Suite("複数の講演の分け方")
struct DivisionRulesTests {
  private let order: [Segment.ID] = [10, 20, 30, 40, 50]

  private func part(_ first: Int64, _ last: Int64, _ name: String = "") -> DivisionPart {
    .init(first: first, last: last, name: name)
  }

  @Test("使えない範囲を除き、音声の順に並べ、重なりを無くす")
  func cleans() {
    let found = [
      part(40, 50, " 後  の\n講演 "), part(10, 40), part(99, 50), part(30, 20), part(10, 10),
    ]
    let cleaned = DivisionRules.clean(found, order: order)
    #expect(cleaned == [part(10, 30), part(40, 50, "後 の 講演")])
    #expect(DivisionRules.isValid(cleaned, order: order))
    #expect(DivisionRules.clean([], order: order).isEmpty)
  }

  @Test("重なるか、逆か、無い文の範囲では分けない。間は空いていてよい")
  func validates() {
    #expect(DivisionRules.isValid([part(10, 10), part(40, 50)], order: order))
    #expect(!DivisionRules.isValid([], order: order))
    #expect(!DivisionRules.isValid([part(10, 30), part(30, 50)], order: order))
    #expect(!DivisionRules.isValid([part(40, 50), part(10, 20)], order: order))
    #expect(!DivisionRules.isValid([part(20, 10)], order: order))
    #expect(!DivisionRules.isValid([part(10, 99)], order: order))
    #expect(
      !DivisionRules.isValid([part(10, 20, String(repeating: "あ", count: 201))], order: order))
  }

  @Test("長い録音は、上限の文字数ごとに読ませる。1つの文が長くても進む")
  func windows() {
    let half = DivisionRules.maximumCharacters / 2
    #expect(DivisionRules.window([half, half, 1], from: 0) == 0..<2)
    #expect(DivisionRules.window([half, half, 1], from: 2) == 2..<3)
    #expect(DivisionRules.window([half * 3, 1], from: 0) == 0..<1)
  }

  @Test("講演名に、登壇者を添える")
  func names() {
    #expect(DivisionRules.name(title: "設計の話", speaker: "架空 太郎") == "設計の話（架空 太郎）")
    #expect(DivisionRules.name(title: "架空太郎に聞く", speaker: "架空太郎") == "架空太郎に聞く")
    #expect(DivisionRules.name(title: "設計の話", speaker: " ") == "設計の話")
    #expect(DivisionRules.name(title: "", speaker: "架空太郎") == "架空太郎")
  }
}
