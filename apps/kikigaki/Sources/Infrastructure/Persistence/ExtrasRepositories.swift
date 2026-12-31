import Domain
import Foundation
import GRDB

struct GRDBQuestionRepository: QuestionRepository {
  let writer: any DatabaseWriter

  func create(talkID: Talk.ID, text: String, at date: Date) async throws -> Question {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO questions (talkId, text, createdAt, status) VALUES (?, ?, ?, 'pending')",
        arguments: [talkID, text, date])
      return Question(
        id: db.lastInsertedRowID, talkID: talkID, text: text, answer: nil, createdAt: date,
        status: .pending)
    }
  }

  func claimNext(excluding: Set<Question.ID>) async throws -> Question? {
    try await writer.write { db in
      try Row.fetchOne(
        db,
        sql: """
          UPDATE questions SET status = 'processing' WHERE id = (
            SELECT id FROM questions
            WHERE status = 'pending' AND id NOT IN (\(databaseQuestionMarks(count: excluding.count)))
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Question.init(row:))
    }
  }

  func setStatus(_ status: ProcessingStatus, id: Question.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: "UPDATE questions SET status = ? WHERE id = ? AND status = 'processing'",
        arguments: [status.rawValue, id])
    }
  }

  func complete(_ id: Question.ID, answer: String, suggestions: [String]) async throws {
    let json = String(decoding: try JSONEncoder().encode(suggestions), as: UTF8.self)
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE questions SET status = 'done', answer = ?, suggestions = ?, isStopped = 0
          WHERE id = ? AND status = 'processing'
          """,
        arguments: [answer, json, id])
    }
  }

  func stop(_ id: Question.ID, partial: String?) async throws -> Question? {
    try await change(
      """
      UPDATE questions SET status = 'done', answer = COALESCE(answer, ?),
        isStopped = CASE WHEN answer IS NULL THEN 1 ELSE isStopped END
      WHERE id = ? AND status IN ('pending', 'processing')
      RETURNING *
      """, [partial, id])
  }

  func redo(_ id: Question.ID) async throws -> Question? {
    try await change(
      """
      UPDATE questions SET status = 'pending'
      WHERE id = ? AND status IN ('done', 'failed')
      RETURNING *
      """, [id])
  }

  func rewrite(_ id: Question.ID, text: String) async throws -> Question? {
    try await change(
      """
      UPDATE questions SET status = 'pending', text = ?, answer = NULL, suggestions = '[]',
        isStopped = 0
      WHERE id = ? AND status IN ('done', 'failed') AND NOT EXISTS (
        SELECT 1 FROM questions AS later
        WHERE later.talkId = questions.talkId AND later.id > questions.id)
      RETURNING *
      """, [text, id])
  }

  private func change(_ sql: String, _ arguments: StatementArguments) async throws -> Question? {
    try await writer.write { db in
      try Row.fetchOne(db, sql: sql, arguments: arguments).map(Question.init(row:))
    }
  }

  func deleteAll(talkID: Talk.ID) async throws -> [Question.ID] {
    try await writer.write { db in
      try Int64.fetchAll(
        db, sql: "DELETE FROM questions WHERE talkId = ? RETURNING id", arguments: [talkID])
    }
  }

  func find(_ id: Question.ID) async throws -> Question? {
    try await writer.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM questions WHERE id = ?", arguments: [id])
        .map(Question.init(row:))
    }
  }

  func retryFailed(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: "UPDATE questions SET status = 'pending' WHERE talkId = ? AND status = 'failed'",
        arguments: [talkID])
    }
  }

  func all(talkID: Talk.ID) async throws -> [Question] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM questions WHERE talkId = ? ORDER BY id", arguments: [talkID]
      ).map(Question.init(row:))
    }
  }
}

extension Question {
  fileprivate init(row: Row) throws {
    self.init(
      id: row["id"], talkID: row["talkId"], text: row["text"], answer: row["answer"],
      isStopped: row["isStopped"],
      suggestions: try JSONDecoder().decode(
        [String].self, from: Data((row["suggestions"] as String).utf8)),
      createdAt: row["createdAt"],
      status: try decode(row["status"], ProcessingStatus.self))
  }
}

struct GRDBPhotoRepository: PhotoRepository {
  let writer: any DatabaseWriter

  func create(
    sessionID: Session.ID, position: AudioPosition, takenAt: Date, file: String
  ) async throws -> Photo {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO photos (sessionId, positionFrame, takenAt, file) VALUES (?, ?, ?, ?)",
        arguments: [sessionID, position.frames, takenAt, file])
      return Photo(
        id: db.lastInsertedRowID, sessionID: sessionID, position: position, takenAt: takenAt,
        file: file)
    }
  }

  func find(_ id: Photo.ID) async throws -> Photo? {
    try await writer.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM photos WHERE id = ?", arguments: [id])
        .map(Photo.init(row:))
    }
  }

  func delete(_ id: Photo.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(sql: "DELETE FROM photos WHERE id = ?", arguments: [id])
    }
  }

  func all(sessionID: Session.ID) async throws -> [Photo] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM photos WHERE sessionId = ? ORDER BY positionFrame, id",
        arguments: [sessionID]
      ).map(Photo.init(row:))
    }
  }
}

extension Photo {
  fileprivate init(row: Row) {
    self.init(
      id: row["id"], sessionID: row["sessionId"],
      position: AudioPosition(frames: row["positionFrame"]), takenAt: row["takenAt"],
      file: row["file"])
  }
}
