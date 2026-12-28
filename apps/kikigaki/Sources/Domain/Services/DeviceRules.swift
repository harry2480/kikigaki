/// Macの電源の状態。
public struct PowerStatus: Equatable, Sendable {
  public let isPluggedIn: Bool
  /// 電池が無ければnil。
  public let percent: Int?

  public init(isPluggedIn: Bool, percent: Int?) {
    self.isPluggedIn = isPluggedIn
    self.percent = percent
  }
}

public enum DeviceRules {
  /// これより少ないと録音を始めない。
  public static let minimumBytesToStart: Int64 = 5_000_000_000
  /// 録音中、これより少なくなると警告する。
  public static let warningBytes: Int64 = 2_000_000_000
  public static let warningPercent = 20

  public static func canStart(freeBytes: Int64) -> Bool { freeBytes >= minimumBytesToStart }

  public static func isDiskWarning(freeBytes: Int64) -> Bool { freeBytes < warningBytes }

  public static func isPowerWarning(_ power: PowerStatus) -> Bool {
    guard !power.isPluggedIn, let percent = power.percent else { return false }
    return percent <= warningPercent
  }
}
