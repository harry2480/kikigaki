import Foundation

/// 音の大きさ。
public enum SoundLevel {
  /// 音が無いときの値(dBFS)。
  public static let floor = -90.0

  /// 0が最大で、小さいほど負に大きくなる(dBFS)。
  public static func decibels(_ samples: some Collection<Int16>) -> Double {
    guard !samples.isEmpty else { return floor }
    let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
    let rms = (sum / Double(samples.count)).squareRoot() / 32_768
    return rms > 0 ? max(floor, 20 * log10(rms)) : floor
  }
}

/// 声の無い時間を数え、続いたら警告する。
public struct SilenceMonitor: Sendable {
  public static let warningSeconds = 60.0

  private var silentSeconds = 0.0

  public init() {}

  public var isWarning: Bool { silentSeconds >= Self.warningSeconds }

  /// 録音中の音だけを渡す。一時停止の間は渡さないので、無音に数えない。
  public mutating func add(seconds: Double, hasSpeech: Bool) {
    silentSeconds = hasSpeech ? 0 : silentSeconds + seconds
  }
}
