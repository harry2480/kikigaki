import Foundation
import Testing

@testable import Domain

@Suite("録音の状態")
struct RecordingTransitionTests {
  @Test("許された操作だけを受ける")
  func transitions() {
    let allowed: [RecordingState: [RecordingCommand: RecordingState]] = [
      .stopped: [.start: .recording],
      .recording: [.pause: .paused, .next: .recording, .stop: .stopped],
      .paused: [.resume: .recording, .next: .paused, .stop: .stopped],
    ]
    for state in RecordingState.allCases {
      for command in RecordingCommand.allCases {
        #expect(state.applying(command) == allowed[state]?[command], "\(state) \(command)")
      }
    }
  }
}

@Suite("位置と時刻の対応")
struct RecordingTimelineTests {
  let start = Date(timeIntervalSince1970: 1_800_000_000)

  @Test("何度一時停止しても、位置から正しい時刻が分かる")
  func pauses() {
    var timeline = RecordingTimeline()
    #expect(timeline.date(at: .zero) == nil)
    timeline.observe(.zero, at: start)
    timeline.observe(.init(seconds: 10), at: start.addingTimeInterval(100))
    timeline.observe(.init(seconds: 20), at: start.addingTimeInterval(500))
    #expect(timeline.date(at: .init(seconds: 9)) == start.addingTimeInterval(9))
    #expect(timeline.date(at: .init(seconds: 10)) == start.addingTimeInterval(100))
    #expect(timeline.date(at: .init(seconds: 15)) == start.addingTimeInterval(105))
    #expect(timeline.date(at: .init(seconds: 21)) == start.addingTimeInterval(501))
  }

  @Test("届き方のゆらぎでは時刻をずらさない")
  func jitter() {
    var timeline = RecordingTimeline()
    timeline.observe(.zero, at: start)
    timeline.observe(.init(seconds: 1), at: start.addingTimeInterval(1.2))
    #expect(timeline.date(at: .init(seconds: 1)) == start.addingTimeInterval(1))
  }
}

@Suite("無音の警告")
struct SilenceMonitorTests {
  @Test("声の無い時間がちょうど1分で警告し、声が戻ると消える")
  func warning() {
    var monitor = SilenceMonitor()
    monitor.add(seconds: 59.9, hasSpeech: false)
    #expect(!monitor.isWarning)
    monitor.add(seconds: 0.1, hasSpeech: false)
    #expect(monitor.isWarning)
    monitor.add(seconds: 0.1, hasSpeech: true)
    #expect(!monitor.isWarning)
  }
}

@Test("音の大きさは、最大で0、無音で下限になる")
func soundLevel() {
  #expect(abs(SoundLevel.decibels([Int16.min, Int16.min])) < 0.001)
  #expect(SoundLevel.decibels([0, 0]) == SoundLevel.floor)
  #expect(SoundLevel.decibels([]) == SoundLevel.floor)
}

@Suite("区切り")
struct SpeechSegmenterTests {
  /// 0.1秒ずつの音を流し、区切られた区間を秒で返す。
  private func run(
    _ parts: [(speech: Bool, seconds: Double)],
    energy: (Int) -> Double = { _ in -20 }
  ) -> (cuts: [ClosedRange<Double>], segmenter: SpeechSegmenter) {
    var segmenter = SpeechSegmenter()
    var cuts: [ClosedRange<Double>] = []
    var index = 0
    for part in parts {
      for _ in 0..<Int((part.seconds * 10).rounded()) {
        let range = AudioRange(
          start: .init(frames: Int64(index) * 1_600), end: .init(frames: Int64(index + 1) * 1_600))!
        let frame = SpeechSegmenter.Frame(
          range: range, hasSpeech: part.speech, energy: energy(index))
        if let cut = segmenter.add(frame) { cuts.append(cut.start.seconds...cut.end.seconds) }
        index += 1
      }
    }
    return (cuts, segmenter)
  }

  @Test("5秒以上たって0.8秒の無音で区切る")
  func silence() {
    #expect(run([(true, 6), (false, 0.7)]).cuts == [])
    #expect(run([(true, 6), (false, 0.8)]).cuts == [0...6.8])
  }

  @Test("無音が0.8秒あっても、5秒になるまでは区切らない")
  func minimum() {
    #expect(run([(true, 4), (false, 0.9)]).cuts == [])
    #expect(run([(true, 4), (false, 1)]).cuts == [0...5])
  }

  @Test("5秒未満の話は次とつなぐ")
  func join() {
    #expect(run([(true, 2), (false, 1), (true, 4), (false, 0.8)]).cuts == [0...7.8])
  }

  @Test("30秒に達したら、直前5秒で一番静かな所で区切る")
  func maximum() {
    let quiet = { (index: Int) in index == 270 ? -50.0 : (index == 100 ? -80 : -20) }
    #expect(run([(true, 29.9)], energy: quiet).cuts == [])
    var (cuts, segmenter) = run([(true, 31)], energy: quiet)
    #expect(cuts == [0...27.1])
    // 残りは次の区間に入り、抜けない
    let rest = segmenter.finish()
    #expect(rest?.start.seconds == 27.1)
    #expect(rest?.end.seconds == 31)
  }

  @Test("音量が一定なら、30秒ちょうどで区切る")
  func constantLevel() {
    #expect(run([(true, 30)]).cuts == [0...30])
  }

  @Test("声の無い区間は渡さず、話し始めの少し前から含める")
  func leadingSilence() {
    var (cuts, segmenter) = run([(false, 100), (true, 1)])
    #expect(cuts == [])
    let last = segmenter.finish()
    #expect(last?.end.seconds == 101)
    #expect(abs((last?.start.seconds ?? 0) - 99.7) < 0.15)
    var silent = run([(false, 40)]).segmenter
    #expect(silent.finish() == nil)
  }

  @Test("講演の終わりは短くても渡す")
  func finish() {
    var segmenter = run([(true, 1)]).segmenter
    #expect(segmenter.finish()?.seconds == 1)
    #expect(segmenter.finish() == nil)
  }

  @Test("一時停止では、5秒以上なら区切り、短ければ次とつなぐ")
  func pause() {
    var long = run([(true, 5)]).segmenter
    #expect(long.pause()?.seconds == 5)
    var short = run([(true, 4.9)]).segmenter
    #expect(short.pause() == nil)
    #expect(short.finish()?.seconds == 4.9)
  }
}

@Suite("WAVの先頭部分")
struct WAVHeaderTests {
  @Test("16kHz、16ビット、モノラルの形になる")
  func format() {
    let header = WAVHeader.make(dataBytes: 32_000)
    #expect(header.count == WAVHeader.size)
    #expect(header[4..<8] == WAVHeader.littleEndian(32_036))
    #expect(header[24..<28] == WAVHeader.littleEndian(16_000))
    #expect(header[40..<44] == WAVHeader.littleEndian(32_000))
  }

  @Test("途中で切れた標本は数えない")
  func truncated() {
    #expect(WAVHeader.dataBytes(fileSize: 43) == nil)
    #expect(WAVHeader.dataBytes(fileSize: 44) == 0)
    #expect(WAVHeader.dataBytes(fileSize: 47) == 2)
  }
}
