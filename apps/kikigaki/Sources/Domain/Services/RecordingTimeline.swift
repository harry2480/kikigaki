import Foundation

/// 音声の位置から実際の時刻を求める。一時停止やマイクの切り替えでずれた所を覚えておく。
public struct RecordingTimeline: Sendable {
  private var anchors: [(position: AudioPosition, date: Date)] = []
  /// これより小さいずれは、音の届き方のゆらぎとみなす。
  private let tolerance: TimeInterval = 1

  public init() {}

  /// 届いた音の位置と、その音が鳴った時刻を渡す。
  public mutating func observe(_ position: AudioPosition, at date: Date) {
    if let expected = self.date(at: position), abs(date.timeIntervalSince(expected)) < tolerance {
      return
    }
    anchors.append((position, date))
  }

  public func date(at position: AudioPosition) -> Date? {
    guard let anchor = anchors.last(where: { $0.position <= position }) ?? anchors.first else {
      return nil
    }
    return anchor.date.addingTimeInterval(position.seconds - anchor.position.seconds)
  }

  /// 実際の時刻から音声の位置を求める。音の無い時間(一時停止の間)は、止めた位置にする。
  public func position(at date: Date) -> AudioPosition? {
    guard let index = anchors.lastIndex(where: { $0.date <= date }) else {
      return anchors.first?.position
    }
    let anchor = anchors[index]
    let seconds = anchor.position.seconds + date.timeIntervalSince(anchor.date)
    let position = AudioPosition(seconds: seconds)
    return index + 1 < anchors.count ? min(position, anchors[index + 1].position) : position
  }

  /// 保存した記録から組み立て直す。
  public init(talk: Talk, segments: [Segment], pauses: [Pause]) {
    let resumes = pauses.compactMap { pause in
      pause.resumedAt.map { (position: pause.position, date: $0) }
    }
    let known =
      [(position: talk.start, date: talk.startedAt)]
      + segments.map { (position: $0.range.start, date: $0.startedAt) }
      + resumes.filter { talk.contains($0.position) }
    for (position, date) in known.sorted(by: { ($0.position, $0.date) < ($1.position, $1.date) }) {
      observe(position, at: date)
    }
  }
}
