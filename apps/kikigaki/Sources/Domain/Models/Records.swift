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
  /// 今のノートを作り始めた後に、文か話者が変わったか。
  public let isEditedSinceNote: Bool
  /// 話者の判定の状態。講演の途中と、判定していない講演はnil。
  public let speakerStatus: ProcessingStatus?
  /// 聞き取りが怪しい所を探す処理の状態。講演の途中と、探していない講演はnil。
  public let doubtStatus: ProcessingStatus?
  /// 複数の講演に分ける作業の状態。分けない講演はnil。nilでない間は、ノートを作らない。
  public let divisionStatus: DivisionStatus?
  /// 分けてできた講演の、元の講演。
  public let originID: Talk.ID?

  public init(
    id: Int64, sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, end: AudioPosition?, startedAt: Date,
    noteStatus: ProcessingStatus?, noteFile: String?, isEditedSinceNote: Bool = false,
    speakerStatus: ProcessingStatus? = nil, doubtStatus: ProcessingStatus? = nil,
    divisionStatus: DivisionStatus? = nil, originID: Talk.ID? = nil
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
    self.isEditedSinceNote = isEditedSinceNote
    self.speakerStatus = speakerStatus
    self.doubtStatus = doubtStatus
    self.divisionStatus = divisionStatus
    self.originID = originID
  }
}

/// 話の切れ目で分けた区間。
public struct Segment: Identifiable, Equatable, Sendable {
  public let id: Int64
  public let talkID: Talk.ID
  public let range: AudioRange
  public let startedAt: Date
  /// 機械が文字にした原文。一度入れたら変えない。
  public let text: String?
  /// 本人が直した文。直していなければnil、消したなら空。
  public let editedText: String?
  /// 文を分けたとき、機械の文のうちこの文が受け持つ所。分けていなければnil。
  public let partText: String?
  /// 分ける前の区間の始まり。同じ区間から分けた文は、同じ値を持つ。
  public let wholeStart: AudioPosition?
  /// 話者の番号。判定していないか、分からなければnil。
  public let speaker: Int?
  public let status: ProcessingStatus
  public let failureCount: Int

  public init(
    id: Int64, talkID: Talk.ID, range: AudioRange, startedAt: Date,
    text: String?, editedText: String? = nil, partText: String? = nil,
    wholeStart: AudioPosition? = nil, speaker: Int? = nil,
    status: ProcessingStatus, failureCount: Int
  ) {
    self.id = id
    self.talkID = talkID
    self.range = range
    self.startedAt = startedAt
    self.text = text
    self.editedText = editedText
    self.partText = partText
    self.wholeStart = wholeStart
    self.speaker = speaker
    self.status = status
    self.failureCount = failureCount
  }

  /// 機械の文の、製品や技術の名前を正式なつづりにしたもの。原文の `text` は変えない。
  /// 分けた文なら、受け持つ所だけ。
  public var spelledText: String? {
    partText.map(SplitRules.shown) ?? text.map(ProductNames.spell)
  }

  /// 画面、訳、ノート、質問に使う文。直した文があれば、それをそのまま使う。
  public var currentText: String? { editedText ?? spelledText }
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
