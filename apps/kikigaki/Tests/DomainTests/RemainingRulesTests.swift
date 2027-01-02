import Domain
import Foundation
import Testing

@Suite("残り時間の見積もり")
struct RemainingRulesTests {
  private func talk(
    _ id: Int64, minutes: Double = 30, note: ProcessingStatus = .pending,
    speaker: ProcessingStatus = .done, doubt: ProcessingStatus = .done,
    division: DivisionStatus? = nil
  ) -> Talk {
    Talk(
      id: id, sessionID: 1, name: "", language: .english, start: .zero,
      end: AudioPosition(seconds: minutes * 60), startedAt: Date(timeIntervalSince1970: 0),
      noteStatus: note, noteFile: nil, speakerStatus: speaker, doubtStatus: doubt,
      divisionStatus: division)
  }

  private func seconds(
    _ remaining: [RemainingWork], _ id: Int64, _ kind: WorkProgress.Kind = .note
  ) -> Double? {
    remaining.first { $0.talkID == id && $0.kind == kind }?.seconds
  }

  private let note = RemainingRules.expected(.note, minutes: 30)

  @Test("順番待ちの講演は、前の講演が終わるのを待つ時間も含む")
  func waitsInLine() throws {
    let running = RunningJob(talkID: 1, kind: .note, done: 1, total: 4, secondsSinceStep: 10)
    let result = RemainingRules.estimate(
      talks: [talk(3), talk(1, note: .processing), talk(2)], works: [], running: [running],
      pace: WorkPace())
    let first = try #require(seconds(result, 1))
    #expect(abs(first - (note * 3 / 4 - 10)) < 0.001)
    #expect(abs(try #require(seconds(result, 2)) - (first + note)) < 0.001)
    #expect(abs(try #require(seconds(result, 3)) - (first + note * 2)) < 0.001)
  }

  @Test("見込みを過ぎても、残りを0にしない")
  func staysPositive() throws {
    let running = RunningJob(talkID: 1, kind: .note, done: 3, total: 4, secondsSinceStep: 9_999)
    let result = RemainingRules.estimate(
      talks: [talk(1, note: .processing)], works: [], running: [running], pace: WorkPace())
    #expect(abs(try #require(seconds(result, 1)) - note / 8) < 0.001)
  }

  @Test("速さが分からない文字起こしと、それを待つ処理は見積もらない。ほかの講演は先に進む")
  func unknownPace() throws {
    let talks = [talk(1, speaker: .pending), talk(2)]
    let works = [WorkProgress(talkID: 1, kind: .transcription, done: 0, total: 10)]
    let unknown = RemainingRules.estimate(
      talks: talks, works: works, running: [], pace: WorkPace())
    #expect(unknown.map(\.talkID) == [2])
    #expect(seconds(unknown, 2) == note)

    var pace = WorkPace()
    pace.secondsPerItem[.transcription] = 60
    let known = RemainingRules.estimate(talks: talks, works: works, running: [], pace: pace)
    #expect(seconds(known, 1, .transcription) == 600)
    let speakers = 600 + RemainingRules.expected(.speakers, minutes: 30)
    #expect(seconds(known, 1, .speakers) == speakers)
    #expect(seconds(known, 1) == speakers + note)
    #expect(seconds(known, 2) == note)
  }

  @Test("ノートは、怪しい所の確認が終わるのを待つ")
  func waitsForDoubts() {
    let result = RemainingRules.estimate(
      talks: [talk(1, doubt: .pending)], works: [], running: [], pace: WorkPace())
    let doubts = RemainingRules.expected(.doubts, minutes: 30)
    #expect(seconds(result, 1, .doubts) == doubts)
    #expect(seconds(result, 1) == doubts + note)
  }

  @Test("分け方を決めるのを待っている講演は、ノートの時間を言わず、列にも入れない")
  func heldTalks() {
    let result = RemainingRules.estimate(
      talks: [talk(1, division: .done), talk(2)], works: [], running: [], pace: WorkPace())
    #expect(seconds(result, 1) == nil)
    #expect(seconds(result, 2) == note)
  }

  @Test("実際にかかった時間に、見込みを近づける")
  func learns() {
    var pace = WorkPace()
    pace.learn(.note, expected: 100, actual: 200)
    #expect(pace.factors[.note] == 1.5)
    pace.learn(.note, expected: 100, actual: 100_000)
    #expect(pace.factors[.note] == 3.25)
    let result = RemainingRules.estimate(talks: [talk(1)], works: [], running: [], pace: pace)
    #expect(seconds(result, 1) == note * 3.25)
  }

  @Test("実測した時間から、大きく外れない")
  func matchesMeasured() {
    let measured: [(WorkProgress.Kind, minutes: Double, seconds: Double)] = [
      (.note, 31.7, 154), (.note, 63.7, 239), (.note, 148, 401), (.note, 442, 679),
      (.doubts, 31.7, 50), (.doubts, 63.7, 63), (.doubts, 148, 140), (.doubts, 442, 198),
      (.speakers, 148, 31), (.speakers, 487, 124),
    ]
    for (kind, minutes, seconds) in measured {
      let ratio = RemainingRules.expected(kind, minutes: minutes) / seconds
      #expect((0.6...1.6).contains(ratio), "\(kind) \(minutes)")
    }
  }
}
