import Domain
import GRDB

// 保存された行とDomainのモデルの変換。GRDBの型はこのフォルダの外へ出さない。

func decode<Value: RawRepresentable<String>>(_ raw: String, _ type: Value.Type) throws -> Value {
  guard let value = Value(rawValue: raw) else {
    throw RepositoryError.corrupted("\(type): \(raw)")
  }
  return value
}

extension Session {
  init(row: Row) {
    self.init(
      id: row["id"], startedAt: row["startedAt"], endedAt: row["endedAt"],
      microphone: row["microphone"], audioFile: row["audioFile"])
  }
}

extension Talk {
  init(row: Row) throws {
    let end: Int64? = row["endFrame"]
    let noteStatus: String? = row["noteStatus"]
    let speakerStatus: String? = row["speakerStatus"]
    let doubtStatus: String? = row["doubtStatus"]
    let divisionStatus: String? = row["divisionStatus"]
    self.init(
      id: row["id"], sessionID: row["sessionId"], name: row["name"],
      language: try decode(row["language"], SpeechLanguage.self),
      start: AudioPosition(frames: row["startFrame"]), end: end.map(AudioPosition.init(frames:)),
      startedAt: row["startedAt"],
      noteStatus: try noteStatus.map { try decode($0, ProcessingStatus.self) },
      noteFile: row["noteFile"], isEditedSinceNote: row["isEditedSinceNote"],
      speakerStatus: try speakerStatus.map { try decode($0, ProcessingStatus.self) },
      doubtStatus: try doubtStatus.map { try decode($0, ProcessingStatus.self) },
      divisionStatus: try divisionStatus.map { try decode($0, DivisionStatus.self) },
      originID: row["originId"])
  }
}

extension Segment {
  init(row: Row) throws {
    let start = AudioPosition(frames: row["startFrame"])
    let end = AudioPosition(frames: row["endFrame"])
    guard let range = AudioRange(start: start, end: end) else {
      throw RepositoryError.corrupted("区間: \(start.frames)-\(end.frames)")
    }
    self.init(
      id: row["id"], talkID: row["talkId"], range: range, startedAt: row["startedAt"],
      text: row["text"], editedText: row["editedText"], partText: row["partText"],
      wholeStart: (row["wholeStart"] as Int64?).map(AudioPosition.init(frames:)),
      speaker: row["speaker"],
      status: try decode(row["status"], ProcessingStatus.self),
      failureCount: row["failureCount"])
  }
}

extension Database {
  /// 1行も変わらなければ、対象が無かったとみなす。
  func executeExpectingChange(sql: String, arguments: StatementArguments) throws {
    try execute(sql: sql, arguments: arguments)
    guard changesCount > 0 else { throw RepositoryError.notFound }
  }
}
