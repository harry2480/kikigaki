import Foundation

/// 点検の結果。
public struct CheckResult: Equatable, Sendable {
  public let isOK: Bool
  /// 画面に出す説明。利用者名や端末名を含めない。
  public let message: String

  public init(isOK: Bool, message: String) {
    self.isOK = isOK
    self.message = message
  }
}

public protocol DeviceStatus: Sendable {
  /// 保存先の空き容量。
  func freeBytes() throws -> Int64
  func power() -> PowerStatus
}

public protocol ExternalServices: Sendable {
  func checkTailscale() async -> CheckResult
  func checkClaude() async -> CheckResult
  /// このMacのTailscaleの利用者名。
  func tailscaleUser() async -> String?
}

/// 本人のTailscaleの利用者名を覚えておく。
public protocol OwnerStore: Sendable {
  func load() -> String?
  func save(_ login: String) throws
}

/// 動きと失敗の記録。講演の文章、講演名、利用者名を渡さない。
public protocol ActivityLog: Sendable {
  func record(_ message: String)
}

/// ノートのファイル。
public protocol NoteStore: Sendable {
  /// 新しいファイルとして保存し、名前を返す。前のノートは上書きしない。
  func save(_ markdown: String, for talk: Talk) throws -> String
  func read(_ name: String) throws -> String
}

/// 消した講演のファイルの片付け。
public protocol FileDiscarder: Sendable {
  /// 利用者が取り出せる所へ移す。すでに無いファイルは無視する。
  func discard(_ files: DiscardedFiles) throws
}

public protocol NetworkStatus: Sendable {
  func isOnline() -> Bool
}

/// スライドの写真のファイル。
public protocol PhotoStore: Sendable {
  /// 保存したファイル名を返す。
  func save(_ data: Data, format: ImageFormat) throws -> String
  func read(_ name: String) throws -> Data
  func delete(_ name: String) throws
}
