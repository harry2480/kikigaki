import Testing

@testable import Domain

@Suite("渡す用語の選び方")
struct TermRulesTests {
  private func term(_ id: Int64, _ heard: String, _ written: String) throws -> Term {
    Term(id: id, content: try #require(.init(heard: heard, written: written, note: "")))
  }

  @Test(
    "書き方の細かい違いがあっても、出てくる用語を選ぶ",
    arguments: [
      ("クロードコード", "Claude Code", "今日はクロード・コードの話です"),
      ("くろーどこーど", "Claude Code", "クロドコドを使う"),
      ("acme queue", "AcmeQueue", "We moved to Acme-Queue."),
      ("アクメ", "AcmeQueue", "ＡＣＭＥ　ｑｕｅｕｅを使う"),
      ("タカハシ", "高橋", "Thank you, Takahashi-san."),
      ("・", "中点", "関係の無い文"),
      ("LLM", "大規模言語モデル", "Small LLMs are fast"),
      ("ID", "識別子", "新しいIDを作る"),
    ])
  func relevant(heard: String, written: String, text: String) throws {
    #expect(TermRules.relevant([try term(1, heard, written)], in: ["前の文", text]).count == 1)
  }

  @Test(
    "英単語の一部に出てきただけの用語は選ばない",
    arguments: [
      ("ID", "We did it"), ("CT", "recurrent connections"), ("she got us", "she got used to"),
    ])
  func partOfWord(heard: String, text: String) throws {
    #expect(TermRules.relevant([try term(1, heard, "正しい書き方")], in: [text]).isEmpty)
  }

  @Test("出てこない用語は選ばず、聞こえ方の無い用語はいつも選ぶ")
  func others() throws {
    let terms = [try term(1, "クロード", "Claude"), try term(2, "", "高橋")]
    #expect(TermRules.relevant(terms, in: ["Hello everyone."]).map(\.id) == [2])
    #expect(TermRules.relevant(terms, in: []).map(\.id) == [2])
    #expect(TermRules.relevant([], in: ["クロード"]).isEmpty)
  }

  @Test("同じ書き方は1つにまとめる")
  func spellings() throws {
    let terms = [try term(1, "a", "X"), try term(2, "b", "Y"), try term(3, "c", "X")]
    #expect(TermRules.spellings(terms) == ["X", "Y"])
  }
}
