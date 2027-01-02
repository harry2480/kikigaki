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
    return try await writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO imports (files, videoId, name, language, firstEndedAt, hasManyTalks)
          VALUES (?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          json, videoID, request.name, request.language.rawValue, request.firstEndedAt,
          request.hasManyTalks,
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

  func complete(_ id: PendingImport.ID, ranges: [AudioRange]) async throws -> Talk {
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
      return talk
    }
  }

  func remove(_ id: PendingImport.ID) async throws {
    try await writer.write { db in
      try db.execute(sql: "DELETE FROM imports WHERE id = ?", arguments: [id])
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
    self.init(
      id: row["id"],
      request: ImportRequest(
        source: source, name: row["name"],
        language: try decode(row["language"], SpeechLanguage.self),
        firstEndedAt: row["firstEndedAt"], hasManyTalks: row["hasManyTalks"]),
      audio: audioFile.map {
        StoredAudioFile(
          name: $0, length: AudioPosition(frames: row["audioFrames"]),
          modifiedAt: row["audioEndedAt"])
      },
      attempts: row["attempts"])
  }
}
