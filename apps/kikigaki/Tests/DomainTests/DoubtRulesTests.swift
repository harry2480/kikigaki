import Testing

@testable import Domain

@Test("文に本当に出てくる語句だけを、文ごとに分けて残す")
func matchesDoubts() {
  let texts: [Segment.ID: String] = [1: "clawed code", 2: "about clawed", 3: "other"]
  let found: [DoubtRules.Found] = [
    .init(
      phrase: " clawed ", candidates: ["Claude", "clawed", " ", "Claude", "Claud", "cloud", "x"],
      reason: "製品名\nのようです", segmentIDs: [1, 2, 3, 9, 1]),
    .init(phrase: "clawed", candidates: [], reason: "2度目", segmentIDs: [1]),
    .init(phrase: "", candidates: [], reason: "", segmentIDs: [1]),
  ]
  #expect(
    DoubtRules.match(found, texts: texts)
      == [1, 2].map {
        .init(
          segmentID: $0, phrase: "clawed", candidates: ["Claude", "Claud", "cloud"],
          reason: "製品名 のようです")
      })
}
