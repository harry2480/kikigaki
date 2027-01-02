import Domain
import Foundation
import GRDB

/// 1つの文を分け、また1つに戻す。
extension GRDBSegmentRepository {
  func cut(
    _ id: Segment.ID, first: String, base: String, at position: AudioPosition,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> (first: Segment, second: Segment) {
    try await writer.write { db in
      let segment = try Self.segment(id, db)
      guard segment.status == .done, segment.currentText != nil else {
        throw RepositoryError.notAllowed
      }
      guard segment.currentText == base else { throw RepositoryError.editedElsewhere }
      try Self.checkIsIdle(segment.talkID, db)
      guard let parts = SplitRules.cut(segment, first: first),
        let boundary = SplitRules.boundary(position, in: segment.range)
      else { throw RepositoryError.notAllowed }
      let whole = segment.wholeStart ?? segment.range.start

      try db.execute(
        sql: """
          INSERT INTO segments (
            talkId, startFrame, endFrame, startedAt, text, editedText, partText, wholeStart,
            speaker, status, failureCount)
          SELECT talkId, :start, endFrame, :startedAt, text, :edited, :part, :whole,
            speaker, status, failureCount
          FROM segments WHERE id = :id
          """,
        arguments: [
          "start": boundary.frames,
          "startedAt": segment.startedAt.addingTimeInterval(
            boundary.seconds - segment.range.start.seconds),
          "edited": parts.second.edited, "part": parts.second.machine, "whole": whole.frames,
          "id": id,
        ])
      let newID = db.lastInsertedRowID
      try db.execute(
        sql: """
          UPDATE segments SET endFrame = ?, editedText = ?, partText = ?, wholeStart = ?
          WHERE id = ?
          """,
        arguments: [
          boundary.frames, parts.first.edited, parts.first.machine, whole.frames, id,
        ])
      try Self.retranslate(id, parts.first, isTranslationNeeded, db)
      try Self.retranslate(newID, parts.second, isTranslationNeeded, db)
      try Self.shareDoubts(of: id, parts.first, with: newID, parts.second, db)
      try Self.changeDivision(segment.talkID, db) {
        $0.last == id ? .init($0, last: newID) : $0
      }
      try Self.markEdited(segment.talkID, db)
      return (try Self.segment(id, db), try Self.segment(newID, db))
    }
  }

  func moveStart(
    of id: Segment.ID, to position: AudioPosition
  ) async throws -> (first: Segment, second: Segment) {
    try await writer.write { db in
      let (first, second) = try Self.pair(id, db)
      guard let range = AudioRange(start: first.range.start, end: second.range.end),
        let boundary = SplitRules.boundary(position, in: range)
      else { throw RepositoryError.notAllowed }
      try db.execute(
        sql: "UPDATE segments SET endFrame = ? WHERE id = ?",
        arguments: [boundary.frames, first.id])
      try db.execute(
        sql: "UPDATE segments SET startFrame = ?, startedAt = ? WHERE id = ?",
        arguments: [
          boundary.frames,
          first.startedAt.addingTimeInterval(boundary.seconds - first.range.start.seconds), id,
        ])
      return (try Self.segment(first.id, db), try Self.segment(id, db))
    }
  }

  func joinToPrevious(
    _ id: Segment.ID, isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Segment {
    try await writer.write { db in
      let (first, second) = try Self.pair(id, db)
      try Self.checkIsIdle(first.talkID, db)
      guard let joined = SplitRules.join(first, second) else { throw RepositoryError.notAllowed }
      try Self.changeDivision(first.talkID, db) {
        // 別の講演の初めの文は、前の講演の文につなげない
        guard $0.first != id else { throw RepositoryError.notAllowed }
        return $0.last == id ? .init($0, last: first.id) : $0
      }
      let isWhole = joined.machine == first.text
      try db.execute(
        sql: """
          UPDATE segments SET endFrame = ?, editedText = ?, partText = ?, wholeStart = ?
          WHERE id = ?
          """,
        arguments: [
          second.range.end.frames, joined.edited, isWhole ? nil : joined.machine,
          isWhole ? nil : first.wholeStart?.frames, first.id,
        ])
      try db.execute(
        sql: "UPDATE OR IGNORE doubts SET segmentId = ? WHERE segmentId = ?",
        arguments: [first.id, id])
      try db.execute(sql: "DELETE FROM doubts WHERE segmentId = ?", arguments: [id])
      try db.execute(sql: "DELETE FROM translations WHERE segmentId = ?", arguments: [id])
      // 機械の原文は、前の文も全文を持っている
      try db.execute(sql: "DELETE FROM segments WHERE id = ?", arguments: [id])
      try Self.retranslate(first.id, joined, isTranslationNeeded, db)
      try Self.markEdited(first.talkID, db)
      return try Self.segment(first.id, db)
    }
  }

  private static func segment(_ id: Segment.ID, _ db: Database) throws -> Segment {
    guard
      let row = try Row.fetchOne(db, sql: "SELECT * FROM segments WHERE id = ?", arguments: [id])
    else { throw RepositoryError.notFound }
    return try Segment(row: row)
  }

  /// `id` の文と、同じ文から分けたすぐ前の文。前の文が別の文か、別の講演なら失敗する。
  private static func pair(
    _ id: Segment.ID, _ db: Database
  ) throws -> (first: Segment, second: Segment) {
    let second = try segment(id, db)
    let previous = try Row.fetchOne(
      db,
      sql: """
        SELECT * FROM segments WHERE talkId = ? AND startFrame < ?
        ORDER BY startFrame DESC, id DESC LIMIT 1
        """,
      arguments: [second.talkID, second.range.start.frames]
    ).map(Segment.init(row:))
    guard let first = previous, second.wholeStart != nil, first.wholeStart == second.wholeStart
    else { throw RepositoryError.notAllowed }
    return (first, second)
  }

  /// 話者の判定と区切り探しは、始めたときの文の番号で結果を書く。その間は文を増やしたり減らしたりしない。
  private static func checkIsIdle(_ talkID: Talk.ID, _ db: Database) throws {
    let isBusy = try Bool.fetchOne(
      db,
      sql: """
        SELECT speakerStatus IS 'processing' OR divisionStatus IN ('processing', 'applied')
        FROM talks WHERE id = ?
        """,
      arguments: [talkID])
    if isBusy == true { throw RepositoryError.notAllowed }
  }

  private static func retranslate(
    _ id: Segment.ID, _ part: SplitRules.Part, _ isNeeded: (String) -> Bool, _ db: Database
  ) throws {
    // 名前を英字にしただけの文を、外国語とみなさない
    let status: ProcessingStatus = isNeeded(part.edited ?? part.machine) ? .pending : .done
    try db.execute(
      sql: """
        INSERT INTO translations (segmentId, status) VALUES (?, ?)
        ON CONFLICT (segmentId) DO UPDATE
          SET text = NULL, model = NULL, status = excluded.status, failureCount = 0
        """,
      arguments: [id, status.rawValue])
  }

  /// 怪しい所を、語句のある側に付ける。両方にあれば、両方に付ける。
  private static func shareDoubts(
    of id: Segment.ID, _ first: SplitRules.Part, with newID: Segment.ID,
    _ second: SplitRules.Part, _ db: Database
  ) throws {
    let doubts = try Row.fetchAll(
      db, sql: "SELECT id, phrase FROM doubts WHERE segmentId = ?", arguments: [id])
    for doubt in doubts {
      let phrase: String = doubt["phrase"]
      // 直した後の文には、元の語句が無いこともある
      func has(_ part: SplitRules.Part) -> Bool {
        [part.machine, SplitRules.shown(part.machine), part.current].contains {
          $0.contains(phrase)
        }
      }
      guard has(second) else { continue }
      if has(first) {
        try db.execute(
          sql: """
            INSERT INTO doubts
              (segmentId, phrase, candidates, reason, isChecked, isAutomatic, isDeclined)
            SELECT ?, phrase, candidates, reason, isChecked, isAutomatic, isDeclined
            FROM doubts WHERE id = ?
            """,
          arguments: [newID, doubt["id"] as Int64])
      } else {
        try db.execute(
          sql: "UPDATE doubts SET segmentId = ? WHERE id = ?",
          arguments: [newID, doubt["id"] as Int64])
      }
    }
  }

  /// 見つけてある講演の区切りを、変わった文の番号に合わせる。
  private static func changeDivision(
    _ talkID: Talk.ID, _ db: Database, _ change: (DivisionPart) throws -> DivisionPart
  ) throws {
    guard
      let json = try String.fetchOne(
        db, sql: "SELECT divisionParts FROM talks WHERE id = ? AND divisionStatus = 'done'",
        arguments: [talkID])
    else { return }
    guard let parts = try? JSONDecoder().decode([DivisionPart].self, from: Data(json.utf8)) else {
      throw RepositoryError.corrupted("講演の分け方")
    }
    try db.execute(
      sql: "UPDATE talks SET divisionParts = ? WHERE id = ?",
      arguments: [try GRDBDivisionRepository.encode(try parts.map(change)), talkID])
  }

  private static func markEdited(_ talkID: Talk.ID, _ db: Database) throws {
    try db.execute(
      sql: "UPDATE talks SET isEditedSinceNote = 1 WHERE id = ? AND noteStatus IS NOT NULL",
      arguments: [talkID])
  }
}

extension DivisionPart {
  fileprivate init(_ part: DivisionPart, last: Segment.ID) {
    self.init(
      first: part.first, last: last, name: part.name, isRepeated: part.isRepeated,
      isSure: part.isSure)
  }
}
