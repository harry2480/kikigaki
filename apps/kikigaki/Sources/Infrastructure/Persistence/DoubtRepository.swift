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

  func complete(
    talkID: Talk.ID, doubts: [Doubt.Content], sure: Set<String>,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Set<Segment.ID> {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET doubtStatus = 'done' WHERE id = ? AND doubtStatus = 'processing'",
        arguments: [talkID])
      var changed = Set(
        try Int64.fetchAll(
          db,
          sql: """
            DELETE FROM doubts
            WHERE isChecked = 0 AND isDeclined = 0 AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
            RETURNING segmentId
            """,
          arguments: [talkID]))
      let declined = Set(
        try String.fetchAll(
          db,
          sql: """
            SELECT phrase FROM doubts
            WHERE isDeclined = 1 AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
            """,
          arguments: [talkID]))
      // 長い語句から直す。短い語句が、長い語句の一部を先に変えないようにする
      for doubt in doubts.sorted(by: { $0.phrase.count > $1.phrase.count }) {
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
        guard db.changesCount > 0 else { continue }
        let id = db.lastInsertedRowID
        changed.insert(doubt.segmentID)
        if sure.contains(doubt.phrase), !declined.contains(doubt.phrase) {
          try Self.fix(id, doubt, isTranslationNeeded: isTranslationNeeded, db)
        }
      }
      return changed
    }
  }

  /// 本人が直していない文なら、候補のとおりに直して印を付ける。直せなければ、確かめる所として残す。
  private static func fix(
    _ id: Doubt.ID, _ content: Doubt.Content, isTranslationNeeded: (String) -> Bool, _ db: Database
  ) throws {
    let fixes = try automatic(segmentID: content.segmentID, db).map(\.content)
    guard let segment = try segment(content.segmentID, db), let current = segment.currentText,
      AutoFix.isUntouched(segment, fixes: fixes),
      // 前に自動で直した結果を、行ったり来たりさせない
      !fixes.contains(where: { $0.candidates.contains(content.phrase) }),
      let text = AutoFix.apply(content, to: current)
    else { return }
    _ = try GRDBSegmentRepository.edit(
      segment.id, text: text, base: current, isTranslationNeeded: isTranslationNeeded, db)
    try db.execute(
      sql: "UPDATE doubts SET isChecked = 1, isAutomatic = 1 WHERE id = ?", arguments: [id])
  }

  private static func segment(_ id: Segment.ID, _ db: Database) throws -> Segment? {
    try Row.fetchOne(db, sql: "SELECT * FROM segments WHERE id = ?", arguments: [id])
      .map(Segment.init(row:))
  }

  /// この文の自動の直し。当てた順。
  private static func automatic(segmentID: Segment.ID, _ db: Database) throws -> [Doubt] {
    try Row.fetchAll(
      db, sql: "SELECT * FROM doubts WHERE segmentId = ? AND isAutomatic = 1 ORDER BY id",
      arguments: [segmentID]
    ).map(Doubt.init(row:))
  }

  func undoFixes(
    _ ids: Set<Doubt.ID>, talkID: Talk.ID,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> (undone: Set<Doubt.ID>, changed: Set<Segment.ID>) {
    try await writer.write { db in
      let segmentIDs = try Int64.fetchSet(
        db,
        sql: """
          SELECT segmentId FROM doubts
          WHERE isAutomatic = 1 AND id IN (\(databaseQuestionMarks(count: ids.count)))
            AND segmentId IN (SELECT id FROM segments WHERE talkId = ?)
          """,
        arguments: StatementArguments(Array(ids) + [talkID]))
      var undone: Set<Doubt.ID> = []
      var changed: Set<Segment.ID> = []
      for segmentID in segmentIDs {
        let fixes = try Self.automatic(segmentID: segmentID, db)
        let left = fixes.filter { !ids.contains($0.id) }.map(\.content)
        guard let segment = try Self.segment(segmentID, db), let current = segment.currentText,
          AutoFix.isUntouched(segment, fixes: fixes.map(\.content)),
          let original = segment.spelledText, let text = AutoFix.text(original, fixes: left)
        else { continue }
        _ = try GRDBSegmentRepository.edit(
          segmentID, text: text, base: current, isTranslationNeeded: isTranslationNeeded, db)
        for fix in fixes where ids.contains(fix.id) {
          try db.execute(
            sql: """
              UPDATE doubts SET isChecked = 0, isAutomatic = 0, isDeclined = 1 WHERE id = ?
              """,
            arguments: [fix.id])
          undone.insert(fix.id)
        }
        changed.insert(segmentID)
      }
      return (undone, changed)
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
      isChecked: row["isChecked"], isAutomatic: row["isAutomatic"])
  }
}
