import Foundation

/// 取り込むものと、できる講演の情報。
public struct ImportRequest: Equatable, Sendable {
  public enum Source: Equatable, Sendable {
    /// 受け取り終えたファイルの名前。つなぐ順。
    case files([String])
    case video(VideoLink)
  }

  public let source: Source
  public let name: String
  public let language: SpeechLanguage
  /// 初めのファイルの音の、最後の時刻。
  public let firstEndedAt: Date
  /// 文字にした後で、講演の区切りを探す。
  public let hasManyTalks: Bool
  /// 取り込む前のファイルの見分け。
  public let fileKeys: [SourceKey]
  /// 取り込み済みの音でも、もう一度取り込む。
  public let isAgain: Bool

  /// 受け取る前に分かる、音の見分け。
  public var keys: [SourceKey] {
    if case .video(let link) = source { [SourceKey(link)] } else { fileKeys }
  }

  public init(
    source: Source, name: String, language: SpeechLanguage, firstEndedAt: Date, hasManyTalks: Bool,
    fileKeys: [SourceKey] = [], isAgain: Bool = false
  ) {
    self.source = source
    self.name = name
    self.language = language
    self.firstEndedAt = firstEndedAt
    self.hasManyTalks = hasManyTalks
    self.fileKeys = fileKeys
    self.isAgain = isAgain
  }
}

/// 終わっていない取り込み。アプリを終えても、次の起動で続きから進める。
public struct PendingImport: Identifiable, Equatable, Sendable {
  /// きちんと終わらずに、続けて始めてよい回数。取り込みが原因で落ちるなら、起動のたびに落ち続けるため。
  public static let attemptLimit = 3

  public let id: Int64
  public let request: ImportRequest
  /// 録音と同じ形に変え終えた音。まだならnil。
  public let audio: StoredAudioFile?
  /// きちんと終わらずに、続けて始めた回数。
  public let attempts: Int

  public init(id: Int64, request: ImportRequest, audio: StoredAudioFile?, attempts: Int) {
    self.id = id
    self.request = request
    self.audio = audio
    self.attempts = attempts
  }
}
