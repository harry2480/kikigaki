import Foundation

/// 1回の録音。1つの音声ファイルに対応する。
public struct Session: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let startedAt: Date
  public let endedAt: Date?
  public let microphone: String
  /// audioフォルダの中のファイル名。
  public let audioFile: String

  public init(id: Int64, startedAt: Date, endedAt: Date?, microphone: String, audioFile: String) {
    self.id = id
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.microphone = microphone
    self.audioFile = audioFile
  }
}

/// 1つの講演。録音を止めずに「次の講演」で区切られる。
public struct Talk: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let sessionID: Session.ID
  public let name: String
  public let language: SpeechLanguage
  public let start: AudioPosition
  /// 講演の途中はnil。
  public let end: AudioPosition?
  public let startedAt: Date
  /// 講演が終わるまではnil。
  public let noteStatus: ProcessingStatus?
  public let noteFile: String?

  public init(
    id: Int64, sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, end: AudioPosition?, startedAt: Date,
    noteStatus: ProcessingStatus?, noteFile: String?
  ) {
    self.id = id
    self.sessionID = sessionID
    self.name = name
    self.language = language
    self.start = start
    self.end = end
    self.startedAt = startedAt
    self.noteStatus = noteStatus
    self.noteFile = noteFile
  }
}

/// 話の切れ目で分けた区間。
public struct Segment: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let talkID: Talk.ID
  public let range: AudioRange
  public let startedAt: Date
  /// 文字起こしの原文。一度入れたら変えない。
  public let text: String?
  public let status: ProcessingStatus
  public let failureCount: Int

  public init(
    id: Int64, talkID: Talk.ID, range: AudioRange, startedAt: Date,
    text: String?, status: ProcessingStatus, failureCount: Int
  ) {
    self.id = id
    self.talkID = talkID
    self.range = range
    self.startedAt = startedAt
    self.text = text
    self.status = status
    self.failureCount = failureCount
  }
}

/// 一時停止の印。その間の音は保存されていない。
public struct Pause: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let sessionID: Session.ID
  public let position: AudioPosition
  public let pausedAt: Date
  /// 一時停止のまま録音を終えたときはnil。
  public let resumedAt: Date?

  public init(
    id: Int64, sessionID: Session.ID, position: AudioPosition, pausedAt: Date, resumedAt: Date?
  ) {
    self.id = id
    self.sessionID = sessionID
    self.position = position
    self.pausedAt = pausedAt
    self.resumedAt = resumedAt
  }
}
