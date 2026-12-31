import Domain

/// 話者を見分ける部品が無いOSで使う。部品はApple用だけのため。
public struct UnavailableSpeakerDiarizer: SpeakerDiarizer {
  public init() {}

  public func turns(
    in range: AudioRange, read: @escaping @Sendable (AudioRange) throws -> [Int16]
  ) async throws -> [SpeakerTurn] {
    throw SpeakerDiarizerError.unavailable("このOSでは話者を見分けられません")
  }
}
