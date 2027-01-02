import Domain
import Foundation
import GRDB

struct GRDBTermRepository: TermRepository {
  let writer: any DatabaseWriter

  func all() async throws -> [Term] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM terms ORDER BY id").map { row in
        guard
          let content = Term.Content(
            heard: row["heard"], written: row["written"], note: row["note"])
        else { throw RepositoryError.corrupted("用語") }
        return Term(id: row["id"], content: content)
      }
    }
  }

  func create(_ content: Term.Content) async throws -> Term {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO terms (heard, written, note) VALUES (?, ?, ?)",
        arguments: [content.heard, content.written, content.note])
      return Term(id: db.lastInsertedRowID, content: content)
    }
  }

  func update(_ id: Term.ID, _ content: Term.Content) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE terms SET heard = ?, written = ?, note = ? WHERE id = ?",
        arguments: [content.heard, content.written, content.note, id])
    }
  }

  func delete(_ id: Term.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(sql: "DELETE FROM terms WHERE id = ?", arguments: [id])
    }
  }
}

struct GRDBNoteRepository: NoteRepository {
  let writer: any DatabaseWriter

  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk? {
    try await writer.write { db in
      let marks = databaseQuestionMarks(count: excluding.count)
      let claimed = try Row.fetchOne(
        db,
        sql: """
          UPDATE talks SET noteStatus = 'processing' WHERE id = (
            SELECT id FROM talks
            WHERE noteStatus = 'pending' AND divisionStatus IS NULL
              AND id NOT IN (\(marks)) AND NOT EXISTS (
              SELECT 1 FROM segments
              WHERE talkId = talks.id AND status IN ('pending', 'processing'))
              AND COALESCE(speakerStatus, 'done') NOT IN ('pending', 'processing')
              AND COALESCE(doubtStatus, 'done') NOT IN ('pending', 'processing')
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Talk.init(row:))
      guard let claimed, claimed.isEditedSinceNote else { return claimed }
      // 作り終えた部分は、直す前の文から作ったかもしれない
      try db.execute(sql: "DELETE FROM note_parts WHERE talkId = ?", arguments: [claimed.id])
      return try Row.fetchOne(
        db, sql: "UPDATE talks SET isEditedSinceNote = 0 WHERE id = ? RETURNING *",
        arguments: [claimed.id]
      ).map(Talk.init(row:))
    }
  }

  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET noteStatus = ? WHERE id = ?",
        arguments: [status.rawValue, talkID])
    }
  }

  func complete(talkID: Talk.ID, file: String) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET noteStatus = 'done', noteFile = ? WHERE id = ?",
        arguments: [file, talkID])
    }
  }

  func parts(talkID: Talk.ID) async throws -> [NotePart] {
    try await writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM note_parts WHERE talkId = ? ORDER BY partIndex",
        arguments: [talkID]
      ).map { NotePart(index: $0["partIndex"], content: $0["content"]) }
    }
  }

  func savePart(_ part: NotePart, talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT OR REPLACE INTO note_parts (talkId, partIndex, content) VALUES (?, ?, ?)",
        arguments: [talkID, part.index, part.content])
    }
  }

  func restart(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET noteStatus = 'pending'
          WHERE id = ? AND endFrame IS NOT NULL AND noteStatus IS NOT 'processing'
          """,
        arguments: [talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
      try db.execute(sql: "DELETE FROM note_parts WHERE talkId = ?", arguments: [talkID])
    }
  }

  func countUnfinished() async throws -> Int {
    try await writer.read { db in
      try Int.fetchOne(
        db,
        sql: """
          SELECT COUNT(*) FROM talks
          WHERE noteStatus IN ('pending', 'processing') AND divisionStatus IS NULL
          """) ?? 0
    }
  }
}

struct GRDBTranslationRepository: TranslationRepository {
  let writer: any DatabaseWriter

  func enqueueMissing(isNeeded: @escaping @Sendable (String) -> Bool) async throws {
    try await writer.write { db in
      let rows = try Row.fetchAll(
        db,
        sql: """
          SELECT id, COALESCE(editedText, partText, text) AS text FROM segments
          WHERE text IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM translations WHERE segmentId = segments.id)
          ORDER BY id
          """)
      for row in rows {
        let status: ProcessingStatus = isNeeded(row["text"]) ? .pending : .done
        try db.execute(
          sql: "INSERT INTO translations (segmentId, status) VALUES (?, ?)",
          arguments: [row["id"] as Int64, status.rawValue])
      }
    }
  }

  func pending(excluding: Set<Segment.ID>, limit: Int) async throws -> [TranslationSource] {
    try await writer.read { db in
      let marks = databaseQuestionMarks(count: excluding.count)
      return try Row.fetchAll(
        db,
        sql: """
          SELECT segments.* FROM translations JOIN segments ON segments.id = translations.segmentId
          JOIN talks ON talks.id = segments.talkId
          JOIN sessions ON sessions.id = talks.sessionId
          WHERE translations.status = 'pending' AND segments.id NOT IN (\(marks))
            AND talks.divisionStatus IS NOT 'applied'
          ORDER BY sessions.endedAt IS NOT NULL, segments.id LIMIT ?
          """,
        arguments: StatementArguments(excluding) + [limit]
      ).map { row in
        let segment = try Segment(row: row)
        return TranslationSource(
          segmentID: segment.id, talkID: segment.talkID, text: segment.currentText ?? "",
          seconds: segment.range.seconds,
          spokenAt: segment.startedAt.addingTimeInterval(segment.range.seconds))
      }
    }
  }

  func begin(_ sources: [TranslationSource]) async throws -> [TranslationSource] {
    try await writer.write { db in
      try sources.filter { source in
        // 渡す文を選んだ後に直されていたら、古い文は訳さない
        let segment = try Row.fetchOne(
          db, sql: "SELECT * FROM segments WHERE id = ?", arguments: [source.segmentID]
        ).map(Segment.init(row:))
        guard segment?.currentText == source.text else { return false }
        try db.execute(
          sql: """
            UPDATE translations SET status = 'processing'
            WHERE segmentId = ? AND status = 'pending'
            """,
          arguments: [source.segmentID])
        return db.changesCount > 0
      }
    }
  }

  func release(_ segmentIDs: [Segment.ID]) async throws {
    try await writer.write { db in
      for id in segmentIDs {
        try db.execute(
          sql: """
            UPDATE translations SET status = 'pending'
            WHERE segmentId = ? AND status = 'processing'
            """,
          arguments: [id])
      }
    }
  }

  func complete(_ texts: [Segment.ID: String], model: String) async throws {
    try await writer.write { db in
      for (id, text) in texts {
        try db.execute(
          sql: """
            UPDATE translations SET text = ?, model = ?, status = 'done'
            WHERE segmentId = ? AND status = 'processing'
            """,
          arguments: [text, model, id])
      }
    }
  }

  func recordFailure(_ segmentID: Segment.ID, willRetry: Bool) async throws {
    let status: ProcessingStatus = willRetry ? .pending : .failed
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE translations SET status = ?, failureCount = failureCount + 1
          WHERE segmentId = ? AND status = 'processing'
          """,
        arguments: [status.rawValue, segmentID])
    }
  }

  func all(talkID: Talk.ID) async throws -> [Translation] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT translations.* FROM translations
          JOIN segments ON segments.id = translations.segmentId
          WHERE segments.talkId = ? ORDER BY segments.startFrame, segments.id
          """,
        arguments: [talkID]
      ).map(Translation.init(row:))
    }
  }

  func find(segmentIDs: [Segment.ID]) async throws -> [Translation] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM translations
          WHERE segmentId IN (\(databaseQuestionMarks(count: segmentIDs.count)))
          """,
        arguments: StatementArguments(segmentIDs)
      ).map(Translation.init(row:))
    }
  }

  func previous(before segmentID: Segment.ID, limit: Int) async throws -> [TranslatedText] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT segments.*, translations.text AS translation
          FROM translations
          JOIN segments ON segments.id = translations.segmentId
          JOIN segments AS target ON target.id = ?1
          WHERE segments.talkId = target.talkId AND translations.text IS NOT NULL
            AND (segments.startFrame, segments.id) < (target.startFrame, target.id)
          ORDER BY segments.startFrame DESC, segments.id DESC LIMIT ?2
          """,
        arguments: [segmentID, limit]
      ).reversed().map {
        .init(original: try Segment(row: $0).currentText ?? "", translation: $0["translation"])
      }
    }
  }

  func retryFailed(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE translations SET status = 'pending', failureCount = 0
          WHERE status = 'failed' AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
          """,
        arguments: [talkID])
    }
  }

  func progress() async throws -> [WorkProgress] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT segments.talkId, COUNT(*) AS total,
            SUM(translations.status IN ('done', 'failed')) AS done
          FROM segments JOIN translations ON translations.segmentId = segments.id
          WHERE segments.talkId IN (
            SELECT segments.talkId FROM translations
            JOIN segments ON segments.id = translations.segmentId
            JOIN talks ON talks.id = segments.talkId
            WHERE translations.status IN ('pending', 'processing')
              AND talks.divisionStatus IS NOT 'applied')
          GROUP BY segments.talkId ORDER BY segments.talkId
          """
      ).map {
        .init(talkID: $0["talkId"], kind: .translation, done: $0["done"], total: $0["total"])
      }
    }
  }
}

extension Translation {
  fileprivate init(row: Row) throws {
    self.init(
      id: row["id"], segmentID: row["segmentId"], text: row["text"], model: row["model"],
      status: try decode(row["status"], ProcessingStatus.self),
      failureCount: row["failureCount"])
  }
}

struct GRDBDigestRepository: DigestRepository {
  let writer: any DatabaseWriter

  func create(talkIDs: [Talk.ID], at date: Date) async throws -> Digest {
    let ids = String(decoding: try JSONEncoder().encode(talkIDs), as: UTF8.self)
    return try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO digests (talkIds, createdAt, status) VALUES (?, ?, 'pending')",
        arguments: [ids, date])
      return Digest(
        id: db.lastInsertedRowID, talkIDs: talkIDs, body: nil, createdAt: date, status: .pending)
    }
  }

  func claimNext(excluding: Set<Digest.ID>) async throws -> Digest? {
    try await writer.write { db in
      try Row.fetchOne(
        db,
        sql: """
          UPDATE digests SET status = 'processing' WHERE id = (
            SELECT id FROM digests
            WHERE status = 'pending' AND id NOT IN (\(databaseQuestionMarks(count: excluding.count)))
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Digest.init(row:))
    }
  }

  func setStatus(_ status: ProcessingStatus, id: Digest.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE digests SET status = ? WHERE id = ?", arguments: [status.rawValue, id])
    }
  }

  func complete(_ id: Digest.ID, body: String) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE digests SET status = 'done', body = ? WHERE id = ?", arguments: [body, id])
    }
  }

  func all() async throws -> [Digest] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM digests ORDER BY id DESC").map(Digest.init(row:))
    }
  }
}

extension Digest {
  fileprivate init(row: Row) throws {
    let ids: String = row["talkIds"]
    guard let talkIDs = try? JSONDecoder().decode([Int64].self, from: Data(ids.utf8)) else {
      throw RepositoryError.corrupted("まとめの対象")
    }
    self.init(
      id: row["id"], talkIDs: talkIDs, body: row["body"], createdAt: row["createdAt"],
      status: try decode(row["status"], ProcessingStatus.self))
  }
}
