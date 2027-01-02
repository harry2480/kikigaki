import Domain
import Foundation
import GRDB

struct GRDBImportRepository: ImportRepository {
  let writer: any DatabaseWriter

  func add(_ request: ImportRequest) async throws -> PendingImport {
    let (files, videoID): ([String], String?) =
      switch request.source {
      case .files(let names): (names, nil)
      case .video(let link): ([], link.id)
      }
    let json = String(decoding: try JSONEncoder().encode(files), as: UTF8.self)
    let keys = String(decoding: try JSONEncoder().encode(request.fileKeys), as: UTF8.self)
    return try await writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO imports
            (files, videoId, name, language, firstEndedAt, hasManyTalks, fileKeys, isAgain)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          json, videoID, request.name, request.language.rawValue, request.firstEndedAt,
          request.hasManyTalks, keys, request.isAgain,
        ])
      return PendingImport(id: db.lastInsertedRowID, request: request, audio: nil, attempts: 0)
    }
  }

  func all() async throws -> [PendingImport] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM imports ORDER BY id").map(PendingImport.init(row:))
    }
  }

  func begin(_ id: PendingImport.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE imports SET attempts = attempts + 1 WHERE id = ?", arguments: [id])
    }
  }

  func setAudio(_ audio: StoredAudioFile, id: PendingImport.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE imports SET audioFile = ?, audioFrames = ?, audioEndedAt = ? WHERE id = ?",
        arguments: [audio.name, audio.length.frames, audio.modifiedAt, id])
    }
  }

  func complete(
    _ id: PendingImport.ID, ranges: [AudioRange], keys: [SourceKey], at date: Date
  ) async throws -> Talk {
    try await writer.write { db in
      guard
        let pending = try Row.fetchOne(
          db, sql: "SELECT * FROM imports WHERE id = ?", arguments: [id]
        ).map(PendingImport.init(row:)), let audio = pending.audio
      else { throw RepositoryError.notFound }
      let startedAt = audio.modifiedAt.addingTimeInterval(-audio.length.seconds)
      try db.execute(
        sql: "INSERT INTO sessions (startedAt, endedAt, microphone, audioFile) VALUES (?, ?, ?, ?)",
        arguments: [startedAt, audio.modifiedAt, "取り込み", audio.name])
      let talk = try GRDBTalkRepository.insert(
        db, sessionID: db.lastInsertedRowID, name: pending.request.name,
        language: pending.request.language, start: .zero, end: audio.length, startedAt: startedAt,
        segments: ranges.map { ($0, startedAt.addingTimeInterval($0.start.seconds)) },
        hasManyTalks: pending.request.hasManyTalks)
      try db.execute(sql: "DELETE FROM imports WHERE id = ?", arguments: [id])
      try Self.insert(
        keys, name: talk.displayName, addedAt: date, sessionID: talk.sessionID, db)
      return talk
    }
  }

  func remove(_ id: PendingImport.ID) async throws {
    try await writer.write { db in
      try db.execute(sql: "DELETE FROM imports WHERE id = ?", arguments: [id])
    }
  }

  func known(_ keys: [SourceKey]) async throws -> [KnownSource] {
    try await writer.read { db in
      try keys.compactMap { key in
        // 何度も取り込んであれば、講演の残っている新しいものを選ぶ
        let found = try Row.fetchAll(
          db, sql: "SELECT * FROM sources WHERE key = ? ORDER BY id DESC",
          arguments: [key.rawValue]
        ).map { row in
          let sessionID: Session.ID = row["sessionId"]
          // 分けた講演より、分ける前の録音が先にできる
          let talk = try Row.fetchOne(
            db, sql: "SELECT * FROM talks WHERE sessionId = ? ORDER BY id LIMIT 1",
            arguments: [sessionID]
          ).map(Talk.init(row:))
          return KnownSource(
            key: key, name: talk?.displayName ?? row["name"], addedAt: row["addedAt"],
            sessionID: sessionID, talkID: talk?.id)
        }
        return found.first { $0.talkID != nil } ?? found.first
      }
    }
  }

  func videoKey(sessionID: Session.ID) async throws -> SourceKey? {
    try await writer.read { db in
      try String.fetchOne(
        db,
        sql: """
          SELECT key FROM sources
          WHERE sessionId = ? AND (key LIKE 'youtube:%' OR key LIKE 'broadcast:%')
          ORDER BY id LIMIT 1
          """,
        arguments: [sessionID]
      ).map(SourceKey.init(rawValue:))
    }
  }

  func remember(_ keys: [SourceKey], as source: KnownSource) async throws {
    try await writer.write { db in
      try Self.insert(
        keys, name: source.name, addedAt: source.addedAt, sessionID: source.sessionID, db)
    }
  }

  func unknownSessions() async throws -> [Session] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM sessions
          WHERE endedAt IS NOT NULL
            AND NOT EXISTS (
              SELECT 1 FROM sources WHERE sessionId = sessions.id AND key LIKE 'audio:%')
          ORDER BY id
          """
      ).map(Session.init(row:))
    }
  }

  static func insert(
    _ keys: [SourceKey], name: String, addedAt: Date?, sessionID: Session.ID, _ db: Database
  ) throws {
    for key in keys {
      try db.execute(
        sql: "INSERT OR IGNORE INTO sources (key, name, addedAt, sessionId) VALUES (?, ?, ?, ?)",
        arguments: [key.rawValue, name, addedAt, sessionID])
    }
  }
}

extension PendingImport {
  init(row: Row) throws {
    let videoID: String? = row["videoId"]
    let source: ImportRequest.Source
    if let videoID {
      guard let link = VideoLink(id: videoID) else {
        throw RepositoryError.corrupted("imports.videoId")
      }
      source = .video(link)
    } else {
      let files: String = row["files"]
      source = .files(try JSONDecoder().decode([String].self, from: Data(files.utf8)))
    }
    let audioFile: String? = row["audioFile"]
    let keys: String = row["fileKeys"]
    self.init(
      id: row["id"],
      request: ImportRequest(
        source: source, name: row["name"],
        language: try decode(row["language"], SpeechLanguage.self),
        firstEndedAt: row["firstEndedAt"], hasManyTalks: row["hasManyTalks"],
        fileKeys: try JSONDecoder().decode([SourceKey].self, from: Data(keys.utf8)),
        isAgain: row["isAgain"]),
      audio: audioFile.map {
        StoredAudioFile(
          name: $0, length: AudioPosition(frames: row["audioFrames"]),
          modifiedAt: row["audioEndedAt"])
      },
      attempts: row["attempts"])
  }
}
