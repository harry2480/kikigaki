public enum TranscriberError: Error, Equatable {
  /// モデルが無い、読み込めないなど、どの音声でも動かない状態。
  case unavailable(String)
  /// この音声の処理に失敗した。
  case failed(String)
}

/// 文字起こしの部品。部品に固有の型は外へ出さない。
public protocol Transcriber: Sendable {
  /// モデルを先に読み込む。読み込み済みなら何もしない。
  func prepare() async throws
  /// 1区間ずつ処理する。必要ならモデルを読み込む。
  func transcribe(_ samples: [Int16], language: SpeechLanguage) async throws -> String
  /// 話している途中の音声を、急いで文字にする。時間がかかり過ぎたら諦める。
  func draft(_ samples: [Int16], language: SpeechLanguage) async throws -> String
  /// モデルを手放す。次に使うときに読み込み直す。
  func unload() async
}
