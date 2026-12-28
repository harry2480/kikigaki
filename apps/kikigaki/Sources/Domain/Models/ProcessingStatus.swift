/// 裏で行う処理の状態。
public enum ProcessingStatus: String, Sendable, Codable, CaseIterable {
  case pending
  case processing
  case done
  case failed

  public var label: String {
    switch self {
    case .pending: "順番待ち"
    case .processing: "処理中"
    case .done: "完了"
    case .failed: "失敗"
    }
  }
}
