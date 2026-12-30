import Domain
import Foundation
import Testing

@Test("保存した記録から、一時停止を挟んだ時刻と位置を互いに求める")
func rebuildsTimeline() throws {
  let start = Date(timeIntervalSince1970: 1_800_000_000)
  let talk = Talk(
    id: 1, sessionID: 1, name: "", language: .auto, start: .init(seconds: 100),
    end: .init(seconds: 200), startedAt: start, noteStatus: nil, noteFile: nil)
  let segment = Segment(
    id: 1, talkID: 1,
    range: try #require(AudioRange(start: .init(seconds: 160), end: .init(seconds: 170))),
    startedAt: start.addingTimeInterval(360), text: nil, status: .pending, failureCount: 0)
  // 50秒話した所で300秒止めた。前の講演での一時停止は使わない
  let pauses = [
    Pause(
      id: 1, sessionID: 1, position: .init(seconds: 20), pausedAt: start,
      resumedAt: start.addingTimeInterval(9_999)),
    Pause(
      id: 2, sessionID: 1, position: .init(seconds: 150),
      pausedAt: start.addingTimeInterval(50), resumedAt: start.addingTimeInterval(350)),
  ]
  let timeline = RecordingTimeline(talk: talk, segments: [segment], pauses: pauses)
  for (seconds, elapsed) in [(100.0, 0.0), (140, 40), (150, 350), (155, 355), (180, 380)] {
    #expect(timeline.date(at: .init(seconds: seconds)) == start.addingTimeInterval(elapsed))
    #expect(timeline.position(at: start.addingTimeInterval(elapsed)) == .init(seconds: seconds))
  }
  #expect(timeline.position(at: start.addingTimeInterval(200)) == .init(seconds: 150))
  #expect(timeline.position(at: start.addingTimeInterval(-5)) == .init(seconds: 100))
}
