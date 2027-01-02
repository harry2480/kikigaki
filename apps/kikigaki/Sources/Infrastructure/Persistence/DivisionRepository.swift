import Domain
import Foundation
import GRDB

struct GRDBDivisionRepository: DivisionRepository {
  let writer: any DatabaseWriter

  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk? {
    try await writer.write { db in
      try Row.fetchOne(
        db,
        sql: """
          UPDATE talks SET divisionStatus = 'processing' WHERE id = (
            SELECT id FROM talks
            WHERE divisionStatus = 'pending'
              AND id NOT IN (\(databaseQuestionMarks(count: excluding.count)))
              AND NOT EXISTS (
                SELECT 1 FROM segments
                WHERE talkId = talks.id AND status IN ('pending', 'processing'))
              AND COALESCE(speakerStatus, 'done') NOT IN ('pending', 'processing')
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Talk.init(row:))
    }
  }

  func setStatus(_ status: DivisionStatus, talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET divisionStatus = ? WHERE id = ? AND divisionStatus = 'processing'",
        arguments: [status.rawValue, talkID])
    }
  }

  func complete(talkID: Talk.ID, parts: [DivisionPart]) async throws {
    let json = try Self.encode(parts)
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: """
          UPDATE talks SET divisionStatus = 'done', divisionParts = ?
          WHERE id = ? AND divisionStatus = 'processing'
          """,
        arguments: [json, talkID])
    }
  }

  func request(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET divisionStatus = 'pending', divisionParts = '[]'
          WHERE id = ? AND endFrame IS NOT NULL
            AND COALESCE(divisionStatus, 'done') IN ('done', 'failed')
          """,
        arguments: [talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
    }
  }

  func dismiss(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET divisionStatus = NULL, divisionParts = '[]'
          WHERE id = ? AND divisionStatus IS NOT 'applied'
          """,
        arguments: [talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
    }
  }

  func parts(talkID: Talk.ID) async throws -> [DivisionPart] {
    try await writer.read { db in
      guard
        let json = try String.fetchOne(
          db, sql: "SELECT divisionParts FROM talks WHERE id = ?", arguments: [talkID])
      else { return [] }
      guard let parts = try? JSONDecoder().decode([DivisionPart].self, from: Data(json.utf8))
      else { throw RepositoryError.corrupted("講演の分け方") }
      return parts
    }
  }

  func divided(from talkID: Talk.ID) async throws -> [Talk] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM talks WHERE originId = ? ORDER BY startFrame, id",
        arguments: [talkID]
      ).map(Talk.init(row:))
    }
  }

  func apply(talkID: Talk.ID, parts: [DivisionPart]) async throws -> [Talk] {
    let json = try Self.encode(parts)
    return try await writer.write { db in
      let segments = try Row.fetchAll(
        db, sql: "SELECT * FROM segments WHERE talkId = ? ORDER BY startFrame, id",
        arguments: [talkID]
      ).map(Segment.init(row:))
      let order = segments.map(\.id)
      guard DivisionRules.isValid(parts, order: order) else { throw RepositoryError.notAllowed }
      try db.execute(
        sql: """
          UPDATE talks SET divisionStatus = 'applied', divisionParts = ?
          WHERE id = ? AND divisionStatus = 'done'
          """,
        arguments: [json, talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
      return try parts.map { part in
        guard let first = order.firstIndex(of: part.first),
          let last = order.firstIndex(of: part.last)
        else { throw RepositoryError.notFound }
        return try Self.copy(Array(segments[first...last]), of: talkID, name: part.name, db)
      }
    }
  }

  /// 文を写して、新しい講演を作る。訳、怪しい所、話者も写し、途中のものは順番待ちにする。
  private static func copy(
    _ segments: [Segment], of talkID: Talk.ID, name: String, _ db: Database
  ) throws -> Talk {
    guard let first = segments.first, let last = segments.last else {
      throw RepositoryError.notAllowed
    }
    try db.execute(
      sql: """
        INSERT INTO talks (
          sessionId, name, language, startFrame, endFrame, startedAt, noteStatus, speakerStatus,
          doubtStatus, originId)
        SELECT sessionId, :name, language, :start, :end, :startedAt, 'pending',
          \(unfinishedAsPending("speakerStatus")), \(unfinishedAsPending("doubtStatus")), id
        FROM talks WHERE id = :id
        """,
      arguments: [
        "name": name, "start": first.range.start.frames, "end": last.range.end.frames,
        "startedAt": first.startedAt, "id": talkID,
      ])
    let newID = db.lastInsertedRowID
    for segment in segments {
      try db.execute(
        sql: """
          INSERT INTO segments (
            talkId, startFrame, endFrame, startedAt, text, editedText, partText, wholeStart,
            speaker, status, failureCount)
          SELECT ?, startFrame, endFrame, startedAt, text, editedText, partText, wholeStart, speaker,
            \(unfinishedAsPending("status")), failureCount
          FROM segments WHERE id = ?
          """,
        arguments: [newID, segment.id])
      let copied = db.lastInsertedRowID
      try db.execute(
        sql: """
          INSERT INTO translations (segmentId, text, model, status, failureCount)
          SELECT ?, text, model, \(unfinishedAsPending("status")), failureCount
          FROM translations WHERE segmentId = ?
          """,
        arguments: [copied, segment.id])
      try db.execute(
        sql: """
          INSERT INTO doubts
            (segmentId, phrase, candidates, reason, isChecked, isAutomatic, isDeclined)
          SELECT ?, phrase, candidates, reason, isChecked, isAutomatic, isDeclined
          FROM doubts WHERE segmentId = ? ORDER BY id
          """,
        arguments: [copied, segment.id])
    }
    try db.execute(
      sql: """
        INSERT INTO speakers (talkId, number, name)
        SELECT :new, number, name FROM speakers
        WHERE talkId = :old AND number IN (SELECT speaker FROM segments WHERE talkId = :new)
        """,
      arguments: ["new": newID, "old": talkID])
    guard
      let row = try Row.fetchOne(db, sql: "SELECT * FROM talks WHERE id = ?", arguments: [newID])
    else { throw RepositoryError.notFound }
    return try Talk(row: row)
  }

  private static func unfinishedAsPending(_ column: String) -> String {
    "CASE \(column) WHEN 'processing' THEN 'pending' ELSE \(column) END"
  }

  static func encode(_ parts: [DivisionPart]) throws -> String {
    String(decoding: try JSONEncoder().encode(parts), as: UTF8.self)
  }
}
