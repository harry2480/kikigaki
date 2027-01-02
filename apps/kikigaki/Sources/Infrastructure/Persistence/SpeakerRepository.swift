import Domain
import GRDB

struct GRDBSpeakerRepository: SpeakerRepository {
  let writer: any DatabaseWriter

  func claimNext() async throws -> Talk? {
    try await writer.write { db in
      try Row.fetchOne(
        db,
        sql: """
          UPDATE talks SET speakerStatus = 'processing' WHERE id = (
            SELECT id FROM talks
            WHERE speakerStatus = 'pending' AND divisionStatus IS NOT 'applied' AND NOT EXISTS (
              SELECT 1 FROM segments
              WHERE talkId = talks.id AND status IN ('pending', 'processing'))
            ORDER BY id LIMIT 1)
          RETURNING *
          """
      ).map(Talk.init(row:))
    }
  }

  func setStatus(_ status: ProcessingStatus, talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE talks SET speakerStatus = ? WHERE id = ? AND speakerStatus = 'processing'",
        arguments: [status.rawValue, talkID])
    }
  }

  func complete(talkID: Talk.ID, numbers: [Segment.ID: Int]) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: """
          UPDATE talks SET speakerStatus = 'done', isEditedSinceNote = 1
          WHERE id = ? AND speakerStatus = 'processing'
          """,
        arguments: [talkID])
      try db.execute(
        sql: "UPDATE segments SET speaker = NULL WHERE talkId = ?", arguments: [talkID])
      try db.execute(sql: "DELETE FROM speakers WHERE talkId = ?", arguments: [talkID])
      for (segmentID, number) in numbers {
        try db.execute(
          sql: "UPDATE segments SET speaker = ? WHERE id = ? AND talkId = ?",
          arguments: [number, segmentID, talkID])
      }
      try db.execute(
        sql: """
          INSERT INTO speakers (talkId, number, name)
          SELECT DISTINCT talkId, speaker, '' FROM segments
          WHERE talkId = ? AND speaker IS NOT NULL
          """,
        arguments: [talkID])
    }
  }

  func request(talkID: Talk.ID) async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET speakerStatus = 'pending'
          WHERE id = ? AND endFrame IS NOT NULL
            AND (speakerStatus IS NULL OR speakerStatus = 'failed')
          """,
        arguments: [talkID])
      guard db.changesCount > 0 else { throw RepositoryError.notAllowed }
    }
  }

  @discardableResult
  func rename(_ number: Int, talkID: Talk.ID, name: String) async throws -> [Segment.ID] {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: "UPDATE speakers SET name = ? WHERE talkId = ? AND number = ?",
        arguments: [name, talkID, number])
      try db.execute(
        sql: "UPDATE talks SET isEditedSinceNote = 1 WHERE id = ? AND noteStatus IS NOT NULL",
        arguments: [talkID])
      let shown = Speaker(number: number, name: name).displayName
      guard
        let same = try Self.all(talkID, db).first(where: {
          $0.number != number && $0.displayName == shown
        })
      else { return [] }
      let moved = try Int64.fetchAll(
        db, sql: "SELECT id FROM segments WHERE talkId = ? AND speaker = ?",
        arguments: [talkID, number])
      try db.execute(
        sql: "UPDATE segments SET speaker = ? WHERE talkId = ? AND speaker = ?",
        arguments: [same.number, talkID, number])
      try db.execute(
        sql: "DELETE FROM speakers WHERE talkId = ? AND number = ?", arguments: [talkID, number])
      return moved
    }
  }

  func assign(_ speaker: SpeakerChoice, to ids: [Segment.ID], talkID: Talk.ID) async throws {
    try await writer.write { db in
      let status = try String.fetchOne(
        db, sql: "SELECT speakerStatus FROM talks WHERE id = ?", arguments: [talkID])
      guard status == ProcessingStatus.done.rawValue else { throw RepositoryError.notAllowed }
      let number: Int
      switch speaker {
      case .known(let known):
        guard
          try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM speakers WHERE talkId = ? AND number = ?)",
            arguments: [talkID, known]) == true
        else { throw RepositoryError.notFound }
        number = known
      case .named(let name):
        let speakers = try Self.all(talkID, db)
        if let same = speakers.first(where: { $0.displayName == name }) {
          number = same.number
        } else {
          number = (speakers.last?.number ?? 0) + 1
          try db.execute(
            sql: "INSERT INTO speakers (talkId, number, name) VALUES (?, ?, ?)",
            arguments: [talkID, number, name])
        }
      }
      for id in ids {
        try db.executeExpectingChange(
          sql: "UPDATE segments SET speaker = ? WHERE id = ? AND talkId = ?",
          arguments: [number, id, talkID])
      }
      try db.execute(
        sql: "UPDATE talks SET isEditedSinceNote = 1 WHERE id = ? AND noteStatus IS NOT NULL",
        arguments: [talkID])
    }
  }

  func all(talkID: Talk.ID) async throws -> [Speaker] {
    try await writer.read { db in try Self.all(talkID, db) }
  }

  private static func all(_ talkID: Talk.ID, _ db: Database) throws -> [Speaker] {
    try Row.fetchAll(
      db, sql: "SELECT * FROM speakers WHERE talkId = ? ORDER BY number", arguments: [talkID]
    ).map { Speaker(number: $0["number"], name: $0["name"]) }
  }
}
