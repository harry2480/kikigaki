/// 録音の状態。
public enum RecordingState: String, Sendable, Codable, CaseIterable {
  case stopped
  case recording
  case paused

  public var label: String {
    switch self {
    case .stopped: "停止中"
    case .recording: "録音中"
    case .paused: "一時停止中"
    }
  }
}
