#if os(Windows)
  import CWindows
  import Domain
  import Foundation
  import WinSDK

  /// 録音中、PCが自動で眠るのを防ぐ。ふたを閉じたときの眠りは防げない。
  public final class WindowsSleepPreventer: SleepPreventer, @unchecked Sendable {
    // requestには必ずlockを通して触れる
    private let lock = NSLock()
    private var request: UnsafeMutableRawPointer?

    public init() {}

    public func begin() {
      lock.withLock { if request == nil { request = kk_stay_awake() } }
    }

    public func end() {
      lock.withLock {
        kk_allow_sleep(request)
        request = nil
      }
    }
  }

  /// PCの空き容量と電源。
  public struct WindowsStatus: DeviceStatus {
    private let folder: URL

    public init(folder: URL) {
      self.folder = folder
    }

    public func freeBytes() throws -> Int64 {
      var free = ULARGE_INTEGER()
      let isOK = folder.path.withCString(encodedAs: UTF16.self) {
        GetDiskFreeSpaceExW($0, &free, nil, nil)
      }
      guard isOK else { throw CocoaError(.fileReadUnknown) }
      return Int64(clamping: free.QuadPart)
    }

    public func power() -> PowerStatus {
      var status = SYSTEM_POWER_STATUS()
      guard GetSystemPowerStatus(&status) else {
        return PowerStatus(isPluggedIn: true, percent: nil)
      }
      // 0は電池、255は分からない。電池が無ければ、残りは255になる
      return PowerStatus(
        isPluggedIn: status.ACLineStatus != 0,
        percent: status.BatteryLifePercent <= 100 ? Int(status.BatteryLifePercent) : nil)
    }
  }

  public struct WindowsNetworkStatus: NetworkStatus {
    public init() {}

    public func isOnline() -> Bool { kk_is_online() }
  }
#endif
