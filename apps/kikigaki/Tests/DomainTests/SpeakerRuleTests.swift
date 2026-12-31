import Foundation
import Testing

@testable import Domain

@Suite("話者の割り当て")
struct SpeakerRuleTests {
  private func range(_ start: Double, _ end: Double) throws -> AudioRange {
    try #require(AudioRange(start: .init(seconds: start), end: .init(seconds: end)))
  }

  /// 10秒ずつの区間。
  private func segments(_ texts: [String?]) throws -> [Segment] {
    try texts.enumerated().map { index, text in
      Segment(
        id: Int64(index + 1), talkID: 1,
        range: try range(Double(index * 10), Double(index * 10 + 10)),
        startedAt: Date(timeIntervalSince1970: 0), text: text, status: .done, failureCount: 0)
    }
  }

  private func turn(_ voice: String, _ start: Double, _ end: Double) throws -> SpeakerTurn {
    SpeakerTurn(voice: voice, range: try range(start, end))
  }

  @Test("区間の中で合わせて一番長く話した人にし、話した順に番号を付ける")
  func longest() throws {
    let turns = [
      try turn("S9", 0, 10), try turn("S9", 10, 13), try turn("S2", 13, 17), try turn("S9", 17, 20),
      try turn("S2", 20, 30),
    ]
    #expect(SpeakerRules.assign(try segments(["a", "b", "c"]), turns) == [1: 1, 2: 1, 3: 2])
  }

  @Test("声の無い区間は、前後が同じ話者のときだけ、その人にする")
  func gaps() throws {
    let turns = [try turn("A", 10, 20), try turn("A", 40, 50), try turn("B", 60, 70)]
    let result = SpeakerRules.assign(
      try segments(["始", "a", "隙", "隙", "a", "境", "b", "終"]), turns)
    #expect(result == [2: 1, 3: 1, 4: 1, 5: 1, 7: 2])
  }

  @Test("声ではなかった区間には付けず、番号も使わない。文字にできなかった区間には付ける")
  func hidden() throws {
    let turns = [try turn("A", 0, 10), try turn("B", 10, 20), try turn("C", 20, 30)]
    #expect(SpeakerRules.assign(try segments(["", nil, "c"]), turns) == [2: 1, 3: 2])
    #expect(SpeakerRules.assign(try segments(["a"]), []).isEmpty)
  }

  @Test("名前は、1人だけで付けていなければ添えない")
  func names() {
    #expect(SpeakerRules.names([.init(number: 1, name: "")]).isEmpty)
    #expect(SpeakerRules.names([.init(number: 1, name: "司会")]) == [1: "司会"])
    #expect(
      SpeakerRules.names([.init(number: 1, name: ""), .init(number: 2, name: "司会")])
        == [1: "話者1", 2: "司会"])
  }

  @Test("名前は1行にまとめ、長すぎれば断る")
  func normalize() {
    #expect(Speaker.normalize(" 山田 \n 太郎 ") == "山田 太郎")
    #expect(Speaker.normalize("  ") == "")
    #expect(Speaker.normalize(String(repeating: "あ", count: 50)) != nil)
    #expect(Speaker.normalize(String(repeating: "あ", count: 51)) == nil)
  }
}
