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
}
