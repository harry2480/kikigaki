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

/// 録音の操作。
public enum RecordingCommand: Sendable, CaseIterable {
  case start
  case pause
  case resume
  case next
  case stop

  public var label: String {
    switch self {
    case .start: "録音の開始"
    case .pause: "一時停止"
    case .resume: "再開"
    case .next: "次の講演"
    case .stop: "停止"
    }
  }
}

extension RecordingState {
  /// 操作した後の状態。許されない操作はnil。
  public func applying(_ command: RecordingCommand) -> RecordingState? {
    switch (self, command) {
    case (.stopped, .start), (.paused, .resume), (.recording, .next): .recording
    case (.recording, .pause), (.paused, .next): .paused
    case (.recording, .stop), (.paused, .stop): .stopped
    default: nil
    }
  }
}
