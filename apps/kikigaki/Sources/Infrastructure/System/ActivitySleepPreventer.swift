#if os(macOS)
  import Domain
  import Foundation

  /// 録音中、Macが自動で眠るのを防ぐ。ふたを閉じたときの眠りは防げない。
  public final class ActivitySleepPreventer: SleepPreventer, @unchecked Sendable {
    // activityには必ずlockを通して触れる
    private let lock = NSLock()
    private var activity: (any NSObjectProtocol)?

    public init() {}

    public func begin() {
      lock.withLock {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
          options: [.userInitiated, .idleSystemSleepDisabled], reason: "講演を録音しています")
      }
    }

    public func end() {
      lock.withLock {
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
      }
    }
  }
#endif
