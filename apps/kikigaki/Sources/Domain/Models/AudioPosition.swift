/// 音声ファイルの中の場所。一時停止を挟むと実際の時刻とずれるため、時刻とは別の型にする。
public struct AudioPosition: Hashable, Comparable, Sendable, Codable {
  /// 録音はすべて16kHz。
  public static let sampleRate = 16_000

  public let frames: Int64

  public init(frames: Int64) {
    self.frames = max(0, frames)
  }

  public init(seconds: Double) {
    self.init(frames: Int64((seconds * Double(Self.sampleRate)).rounded()))
  }

  public var seconds: Double { Double(frames) / Double(Self.sampleRate) }

  public static let zero = AudioPosition(frames: 0)

  public static func < (left: Self, right: Self) -> Bool { left.frames < right.frames }
}

/// 音声ファイルの中の区間。終わりは始まりより後。
public struct AudioRange: Hashable, Sendable, Codable {
  public let start: AudioPosition
  public let end: AudioPosition

  public init?(start: AudioPosition, end: AudioPosition) {
    guard start < end else { return nil }
    self.start = start
    self.end = end
  }

  public var seconds: Double { end.seconds - start.seconds }
}
