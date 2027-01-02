import Foundation
import Testing

@testable import Domain

@Suite("文を分ける規則")
struct SplitRulesTests {
  private func segment(
    _ text: String, edited: String? = nil, part: String? = nil
  ) throws -> Segment {
    Segment(
      id: 1, talkID: 1,
      range: try #require(AudioRange(start: .zero, end: .init(seconds: 10))),
      startedAt: Date(timeIntervalSince1970: 0), text: text, editedText: edited, partText: part,
      status: .done, failureCount: 0)
  }

  /// 分けて、つないだ結果も返す。
  private func cut(
    _ segment: Segment, _ first: String
  ) throws -> (SplitRules.Part, SplitRules.Part, joined: SplitRules.Part) {
    let parts = try #require(SplitRules.cut(segment, first: first))
    let halves = try [parts.first, parts.second].map {
      try self.segment(segment.text ?? "", edited: $0.edited, part: $0.machine)
    }
    return (parts.first, parts.second, try #require(SplitRules.join(halves[0], halves[1])))
  }

  @Test("直していない文は、機械の文をそのまま分け合い、つなぐと元に戻る")
  func plain() throws {
    let (first, second, joined) = try cut(try segment("お願いします。はい、どうも。"), "お願いします。")
    #expect(first == .init(machine: "お願いします。", edited: nil))
    #expect(second == .init(machine: "はい、どうも。", edited: nil))
    #expect(joined == .init(machine: "お願いします。はい、どうも。", edited: nil))

    // 英語の文の間の空白は、画面に出さずに残しておく
    let english = try cut(try segment("Thank you. Hello all."), "Thank you.")
    #expect(english.1.machine == " Hello all." && english.1.current == "Hello all.")
    #expect(english.joined == .init(machine: "Thank you. Hello all.", edited: nil))
  }

  @Test("つづりを直した名前や、直した語句があっても、機械の文の合う所で分ける")
  func changed() throws {
    let name = try segment("スーパーベースです。はい。")
    #expect(name.currentText == "Supabaseです。はい。")
    let (first, second, _) = try cut(name, "Supabaseです。")
    #expect(first == .init(machine: "スーパーベースです。", edited: nil))
    #expect(second == .init(machine: "はい。", edited: nil))

    let edited = try segment("空めです。はい、どうも。", edited: "アクメです。はい、どうも。")
    let parts = try cut(edited, "アクメです。")
    #expect(parts.0 == .init(machine: "空めです。", edited: "アクメです。"))
    #expect(parts.1 == .init(machine: "はい、どうも。", edited: nil))
    #expect(parts.joined == .init(machine: "空めです。はい、どうも。", edited: "アクメです。はい、どうも。"))

    // 直した語句のすぐ後ろで分けても、元の語句は前に付く
    let word = try cut(try segment("空めはい", edited: "アクメはい"), "アクメ")
    #expect(word.0.machine == "空め" && word.1 == .init(machine: "はい", edited: nil))
  }

  @Test("片方が空になる所や、今の文と合わない所では分けない")
  func rejects() throws {
    let segment = try segment("はい。 どうも。")
    for first in ["", " ", "はい。 どうも。", "いいえ"] {
      #expect(SplitRules.cut(segment, first: first) == nil)
    }
    #expect(SplitRules.cut(try self.segment("はい。", edited: ""), first: "は") == nil)
  }

  @Test("分け目は、両方の文が残る所に収める")
  func boundary() throws {
    let range = try #require(AudioRange(start: .init(seconds: 5), end: .init(seconds: 8)))
    func place(_ seconds: Double) -> Double? {
      SplitRules.boundary(.init(seconds: seconds), in: range)?.seconds
    }
    #expect(place(6) == 6 && place(1) == 5.2 && place(20) == 7.8)
    let short = try #require(AudioRange(start: .zero, end: .init(seconds: 0.3)))
    #expect(SplitRules.boundary(.zero, in: short) == nil)
  }

  @Test("見積もりに近い声の切れ目を選び、遠い切れ目と文の端は選ばない")
  func quietest() {
    let rate = AudioPosition.sampleRate
    // 5秒から6秒と、11秒から12秒が無音
    let samples = (0..<rate * 15).map { index -> Int16 in
      [5, 11].contains(index / rate) ? 0 : Int16(8_000 * sin(Double(index) * 0.1))
    }
    #expect((rate * 5...rate * 6).contains(SplitRules.quietest(samples, near: rate * 7)))
    #expect((rate * 11...rate * 12).contains(SplitRules.quietest(samples, near: rate * 10)))
    #expect(SplitRules.quietest([], near: 400) == 400)
  }
}
