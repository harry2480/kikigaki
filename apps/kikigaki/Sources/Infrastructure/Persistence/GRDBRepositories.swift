import Domain
import Foundation
import GRDB

struct GRDBSessionRepository: SessionRepository {
  let writer: any DatabaseWriter

  func create(startedAt: Date, microphone: String, audioFile: String) async throws -> Session {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO sessions (startedAt, microphone, audioFile) VALUES (?, ?, ?)",
        arguments: [startedAt, microphone, audioFile])
      return Session(
        id: db.lastInsertedRowID, startedAt: startedAt, endedAt: nil,
        microphone: microphone, audioFile: audioFile)
    }
  }

  func end(_ id: Session.ID, at date: Date) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE sessions SET endedAt = ? WHERE id = ?", arguments: [date, id])
    }
  }

  func find(_ id: Session.ID) async throws -> Session? {
    try await writer.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM sessions WHERE id = ?", arguments: [id])
        .map(Session.init(row:))
    }
  }

  func all() async throws -> [Session] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM sessions ORDER BY id").map(Session.init(row:))
    }
  }
}

struct GRDBTalkRepository: TalkRepository {
  let writer: any DatabaseWriter

  func create(
    sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, startedAt: Date
  ) async throws -> Talk {
    try await writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO talks (sessionId, name, language, startFrame, startedAt)
          VALUES (?, ?, ?, ?, ?)
          """,
        arguments: [sessionID, name, language.rawValue, start.frames, startedAt])
      return Talk(
        id: db.lastInsertedRowID, sessionID: sessionID, name: name, language: language,
        start: start, end: nil, startedAt: startedAt, noteStatus: nil, noteFile: nil)
    }
  }

  func end(_ id: Talk.ID, at position: AudioPosition) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET endFrame = ?, noteStatus = 'pending' WHERE id = ?",
        arguments: [position.frames, id])
    }
  }

  func rename(_ id: Talk.ID, name: String, language: SpeechLanguage) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET name = ?, language = ? WHERE id = ?",
        arguments: [name, language.rawValue, id])
    }
  }

  func find(_ id: Talk.ID) async throws -> Talk? {
    try await writer.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM talks WHERE id = ?", arguments: [id])
        .map(Talk.init(row:))
    }
  }

  func all() async throws -> [Talk] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM talks ORDER BY id DESC").map(Talk.init(row:))
    }
  }
}

struct GRDBSegmentRepository: SegmentRepository {
  let writer: any DatabaseWriter

  func append(talkID: Talk.ID, range: AudioRange, startedAt: Date) async throws -> Segment {
    try await writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO segments (talkId, startFrame, endFrame, startedAt, status)
          VALUES (?, ?, ?, ?, 'pending')
          """,
        arguments: [talkID, range.start.frames, range.end.frames, startedAt])
      return Segment(
        id: db.lastInsertedRowID, talkID: talkID, range: range, startedAt: startedAt,
        text: nil, status: .pending, failureCount: 0)
    }
  }

  func claimNext(excluding: Set<Segment.ID>) async throws -> Segment? {
    try await writer.write { db in
      let ids = databaseQuestionMarks(count: excluding.count)
      return try Row.fetchOne(
        db,
        sql: """
          UPDATE segments SET status = 'processing' WHERE id = (
            SELECT id FROM segments WHERE status = 'pending' AND id NOT IN (\(ids))
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Segment.init(row:))
    }
  }

  func release(_ id: Segment.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE segments SET status = 'pending' WHERE id = ? AND status = 'processing'",
        arguments: [id])
    }
  }

  func retryFailed(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE segments SET status = 'pending', failureCount = 0
          WHERE talkId = ? AND status = 'failed'
          """,
        arguments: [talkID])
    }
  }

  func countUnfinished() async throws -> Int {
    try await writer.read { db in
      try Int.fetchOne(
        db, sql: "SELECT COUNT(*) FROM segments WHERE status IN ('pending', 'processing')") ?? 0
    }
  }

  func complete(_ id: Segment.ID, text: String) async throws {
    try await writer.write { db in
      try db.execute(
        sql: "UPDATE segments SET text = ?, status = 'done' WHERE id = ? AND text IS NULL",
        arguments: [text, id])
      guard db.changesCount == 0 else { return }
      let exists = try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM segments WHERE id = ?)", arguments: [id])
      throw exists == true ? RepositoryError.originalAlreadySaved : RepositoryError.notFound
    }
  }

  func recordFailure(_ id: Segment.ID, willRetry: Bool) async throws {
    let status: ProcessingStatus = willRetry ? .pending : .failed
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: """
          UPDATE segments SET status = ?, failureCount = failureCount + 1
          WHERE id = ? AND status = 'processing'
          """,
        arguments: [status.rawValue, id])
    }
  }

  func all(talkID: Talk.ID) async throws -> [Segment] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM segments WHERE talkId = ? ORDER BY startFrame, id",
        arguments: [talkID]
      ).map(Segment.init(row:))
    }
  }
}

struct GRDBInterruptedWorkRepository: InterruptedWorkRepository {
  let writer: any DatabaseWriter

  func requeueInterrupted() async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE segments SET status = 'pending' WHERE status = 'processing';
          UPDATE talks SET noteStatus = 'pending' WHERE noteStatus = 'processing';
          """)
    }
  }
}

struct GRDBPauseRepository: PauseRepository {
  let writer: any DatabaseWriter

  func begin(sessionID: Session.ID, at position: AudioPosition, date: Date) async throws {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO pauses (sessionId, positionFrame, pausedAt) VALUES (?, ?, ?)",
        arguments: [sessionID, position.frames, date])
    }
  }

  func end(sessionID: Session.ID, at date: Date) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE pauses SET resumedAt = ? WHERE sessionId = ? AND resumedAt IS NULL",
        arguments: [date, sessionID])
    }
  }

  func all(sessionID: Session.ID) async throws -> [Pause] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM pauses WHERE sessionId = ? ORDER BY id", arguments: [sessionID]
      ).map { row in
        Pause(
          id: row["id"], sessionID: row["sessionId"],
          position: AudioPosition(frames: row["positionFrame"]),
          pausedAt: row["pausedAt"], resumedAt: row["resumedAt"])
      }
    }
  }
}
