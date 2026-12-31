public enum SpeakerDiarizerError: Error, Equatable {
  /// モデルが無い、読み込めないなど、どの音声でも動かない状態。
  case unavailable(String)
  /// この音声の判定に失敗した。
  case failed(String)
}

/// 1人が続けて話している範囲。
public struct SpeakerTurn: Equatable, Sendable {
  /// 部品が付けた、声ごとの印。講演をまたいで比べられない。
  public let voice: String
  public let range: AudioRange

  public init(voice: String, range: AudioRange) {
    self.voice = voice
    self.range = range
  }
}

/// 誰がいつ話したかを判定する部品。部品に固有の型は外へ出さない。
public protocol SpeakerDiarizer: Sendable {
  /// `range` を通して判定する。長い音声を一度に載せないよう、要る所だけを `read` で読む。
  /// 声が無ければ空を返す。返す範囲は `range` と同じく、音声ファイルの中の場所。
  func turns(
    in range: AudioRange, read: @escaping @Sendable (AudioRange) throws -> [Int16]
  ) async throws -> [SpeakerTurn]
}
