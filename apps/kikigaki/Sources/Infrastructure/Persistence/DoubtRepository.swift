import Domain
import Foundation
import GRDB

struct GRDBDoubtRepository: DoubtRepository {
  let writer: any DatabaseWriter

  func claimNext(excluding: Set<Talk.ID>) async throws -> Talk? {
    try await writer.write { db in
      try Row.fetchOne(
        db,
        sql: """
          UPDATE talks SET doubtStatus = 'processing' WHERE id = (
            SELECT id FROM talks
            WHERE doubtStatus = 'pending' AND divisionStatus IS NULL
              AND id NOT IN (\(databaseQuestionMarks(count: excluding.count)))
              AND NOT EXISTS (
                SELECT 1 FROM segments
                WHERE talkId = talks.id AND status IN ('pending', 'processing'))
            ORDER BY id LIMIT 1)
          RETURNING *
          """,
        arguments: StatementArguments(excluding)
      ).map(Talk.init(row:))
    }
  }

  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET doubtStatus = ? WHERE id = ? AND doubtStatus = 'processing'",
        arguments: [status.rawValue, talkID])
    }
  }

  func complete(talkID: Talk.ID, doubts: [Doubt.Content]) async throws -> Set<Segment.ID> {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET doubtStatus = 'done' WHERE id = ? AND doubtStatus = 'processing'",
        arguments: [talkID])
      var changed = Set(
        try Int64.fetchAll(
          db,
          sql: """
            DELETE FROM doubts
            WHERE isChecked = 0 AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
            RETURNING segmentId
            """,
          arguments: [talkID]))
      for doubt in doubts {
        let candidates = String(decoding: try JSONEncoder().encode(doubt.candidates), as: UTF8.self)
        try db.execute(
          sql: """
            INSERT INTO doubts (segmentId, phrase, candidates, reason)
            SELECT id, :phrase, :candidates, :reason FROM segments
            WHERE id = :segment AND talkId = :talk
            ON CONFLICT (segmentId, phrase) DO NOTHING
            """,
          arguments: [
            "phrase": doubt.phrase, "candidates": candidates, "reason": doubt.reason,
            "segment": doubt.segmentID, "talk": talkID,
          ])
        if db.changesCount > 0 { changed.insert(doubt.segmentID) }
      }
      return changed
    }
  }

  func request(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET doubtStatus = 'pending'
          WHERE id = ? AND endFrame IS NOT NULL
            AND COALESCE(doubtStatus, 'done') IN ('done', 'failed')
          """,
        arguments: [talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
    }
  }

  func all(talkID: Talk.ID) async throws -> [Doubt] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT doubts.* FROM doubts JOIN segments ON segments.id = doubts.segmentId
          WHERE segments.talkId = ? ORDER BY doubts.id
          """,
        arguments: [talkID]
      ).map(Doubt.init(row:))
    }
  }

  func find(segmentIDs: [Segment.ID]) async throws -> [Doubt] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM doubts
          WHERE segmentId IN (\(databaseQuestionMarks(count: segmentIDs.count))) ORDER BY id
          """,
        arguments: StatementArguments(segmentIDs)
      ).map(Doubt.init(row:))
    }
  }

  func apply(
    _ change: TranscriptChange, talkID: Talk.ID,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Set<Segment.ID> {
    try await writer.write { db in
      var changed: Set<Segment.ID> = []
      for edit in change.edits {
        // ここで1つでも失敗すると、ほかの文の変更もすべて取り消される
        let segment = try GRDBSegmentRepository.edit(
          edit.segmentID, text: edit.text, base: edit.base,
          isTranslationNeeded: isTranslationNeeded, db)
        guard segment.talkID == talkID else { throw RepositoryError.notFound }
        changed.insert(segment.id)
      }
      for (ids, isChecked) in [(change.checked, true), (change.reopened, false)] {
        for id in ids {
          guard
            let segmentID = try Int64.fetchOne(
              db,
              sql: """
                UPDATE doubts SET isChecked = ?
                WHERE id = ? AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
                RETURNING segmentId
                """,
              arguments: [isChecked, id, talkID])
          else { throw RepositoryError.notFound }
          changed.insert(segmentID)
        }
      }
      return changed
    }
  }
}

extension Doubt {
  fileprivate init(row: Row) throws {
    let candidates: String = row["candidates"]
    guard let decoded = try? JSONDecoder().decode([String].self, from: Data(candidates.utf8))
    else { throw RepositoryError.corrupted("怪しい所の候補") }
    self.init(
      id: row["id"],
      content: .init(
        segmentID: row["segmentId"], phrase: row["phrase"], candidates: decoded,
        reason: row["reason"]),
      isChecked: row["isChecked"])
  }
}
