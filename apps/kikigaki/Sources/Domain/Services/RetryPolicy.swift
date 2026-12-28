import Foundation

/// 失敗した処理を、いつやり直すか。
public enum RetryPolicy {
  /// 30秒後、2分後、10分後。
  public static let delays: [TimeInterval] = [30, 120, 600]
  /// Claudeの利用上限に達したときは、15分ごとに試す。
  public static let usageLimitDelay: TimeInterval = 900

  /// `failures` 回失敗した後の待ち時間。nilなら手動の再実行に回す。
  public static func delay(afterFailures failures: Int) -> TimeInterval? {
    guard failures >= 1, failures <= delays.count else { return nil }
    return delays[failures - 1]
  }
}
