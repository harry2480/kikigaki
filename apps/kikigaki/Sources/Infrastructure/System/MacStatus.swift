#if os(macOS)
  import Domain
  import Foundation
  import IOKit.ps

  /// Macの空き容量と電源。
  public struct MacStatus: DeviceStatus {
    private let folder: URL

    public init(folder: URL) {
      self.folder = folder
    }

    public func freeBytes() throws -> Int64 {
      let values = try URL(fileURLWithPath: folder.path)
        .resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
      // 外付けなど、前者が0になる場所がある
      return max(
        values.volumeAvailableCapacityForImportantUsage ?? 0,
        Int64(values.volumeAvailableCapacity ?? 0))
    }

    public func power() -> PowerStatus {
      guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
      else { return PowerStatus(isPluggedIn: true, percent: nil) }
      let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
      let percent = sources.compactMap { source -> Int? in
        guard
          let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
            as? [String: Any],
          details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
          let current = details[kIOPSCurrentCapacityKey] as? Int,
          let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0
        else { return nil }
        return current * 100 / maximum
      }.first
      return PowerStatus(isPluggedIn: providing != kIOPSBatteryPowerValue, percent: percent)
    }
  }
#endif
