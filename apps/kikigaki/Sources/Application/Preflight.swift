import Domain
import Foundation

/// 点検の1項目。
public struct PreflightItem: Equatable, Sendable {
  public enum Kind: String, Sendable {
    case disk
    case power
    case tailscale
    case claude

    public var label: String {
      switch self {
      case .disk: "空き容量"
      case .power: "電源"
      case .tailscale: "Tailscale"
      case .claude: "Claudeのログイン"
      }
    }
  }

  public let kind: Kind
  /// 確認中はnil。
  public let result: CheckResult?
}

/// 開始前の点検。外のプログラムの返事が遅くても、画面と録音を待たせない。
actor Preflight {
  private static let lifetime: TimeInterval = 30

  private let device: any DeviceStatus
  private let external: any ExternalServices
  private let now: @Sendable () -> Date
  private var tailscale: CheckResult?
  private var claude: CheckResult?
  private var checkedAt = Date.distantPast
  private var isChecking = false

  init(
    device: any DeviceStatus, external: any ExternalServices, now: @escaping @Sendable () -> Date
  ) {
    self.device = device
    self.external = external
    self.now = now
  }

  func items() -> [PreflightItem] {
    refreshIfNeeded()
    return [
      .init(kind: .disk, result: disk()), .init(kind: .power, result: power()),
      .init(kind: .tailscale, result: tailscale), .init(kind: .claude, result: claude),
    ]
  }

  private func refreshIfNeeded() {
    guard !isChecking, now().timeIntervalSince(checkedAt) >= Self.lifetime else { return }
    isChecking = true
    Task {
      async let tailscale = external.checkTailscale()
      async let claude = external.checkClaude()
      self.tailscale = await tailscale
      self.claude = await claude
      checkedAt = now()
      isChecking = false
    }
  }

  private func disk() -> CheckResult {
    guard let bytes = try? device.freeBytes() else {
      return .init(isOK: false, message: "空き容量を確かめられません")
    }
    let size = "\(bytes / 1_000_000_000)GB"
    return DeviceRules.canStart(freeBytes: bytes)
      ? .init(isOK: true, message: size)
      : .init(isOK: false, message: "\(size)。5GB以上空けるまで録音を始められません")
  }

  private func power() -> CheckResult {
    let power = device.power()
    let percent = power.percent.map { " (\($0)%)" } ?? ""
    return power.isPluggedIn
      ? .init(isOK: true, message: "電源につながっています\(percent)")
      : .init(isOK: false, message: "電池で動いています\(percent)。電源につないでください")
  }
}
