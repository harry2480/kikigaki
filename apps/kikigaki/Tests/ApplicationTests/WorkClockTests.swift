import Domain
import Foundation
import Testing

@testable import Application

@Suite("処理の時間を測る")
struct WorkClockTests {
  private let start = Date(timeIntervalSince1970: 0)
  private let talk = Talk(
    id: 1, sessionID: 1, name: "", language: .english, start: .zero,
    end: AudioPosition(seconds: 1_800), startedAt: Date(timeIntervalSince1970: 0),
    noteStatus: .processing, noteFile: nil)

  @Test("1件あたりの秒数は、初めの1回を除いて数える。間が空くと測り直す")
  func countsItems() {
    let clock = WorkClock()
    clock.count(.translation, 20, at: start)
    clock.count(.translation, 10, at: start + 20)
    #expect(clock.snapshot(at: start).pace.secondsPerItem[.translation] == nil)
    clock.count(.translation, 10, at: start + 40)
    #expect(clock.snapshot(at: start).pace.secondsPerItem[.translation] == 2)
    // 休んでいた時間は入れない。測り直せるまでは、前の速さを使う
    clock.count(.translation, 1, at: start + 9_000)
    #expect(clock.snapshot(at: start).pace.secondsPerItem[.translation] == 2)
  }

  @Test("最後に進んだ時刻を覚え、終わりまで作れたときだけ、速さの目安にする")
  func learnsFromJobs() {
    let clock = WorkClock()
    clock.start(.note, talk, at: start)
    clock.step(.init(talkID: 1, kind: .note, done: 0, total: 3), at: start + 5)
    clock.step(.init(talkID: 1, kind: .note, done: 1, total: 3), at: start + 50)
    #expect(
      clock.snapshot(at: start + 60).running == [
        .init(talkID: 1, kind: .note, done: 1, total: 3, secondsSinceStep: 10)
      ])
    clock.stop(.note, isDone: false, at: start + 70)
    #expect(clock.snapshot(at: start).running.isEmpty)
    #expect(clock.snapshot(at: start).pace.factors.isEmpty)

    clock.start(.note, talk, at: start)
    clock.resume(.note)
    clock.stop(.note, isDone: true, at: start + 30)
    #expect(clock.snapshot(at: start).pace.factors.isEmpty)

    clock.start(.note, talk, at: start)
    let expected = RemainingRules.expected(.note, minutes: 30)
    clock.stop(.note, isDone: true, at: start + expected * 2)
    #expect(abs((clock.snapshot(at: start).pace.factors[.note] ?? 0) - 1.5) < 0.001)
  }
}
