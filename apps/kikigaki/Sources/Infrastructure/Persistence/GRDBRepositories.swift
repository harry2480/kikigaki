import Domain
import Foundation
import GRDB

struct GRDBSessionRepository: SessionRepository {
  let writer: any DatabaseWriter

  func create(
    startedAt: Date, microphone: String, audioFile: String, broadcast: VideoLink?
  ) async throws -> Session {
    try await writer.write { db in
      try db.execute(
        sql: "INSERT INTO sessions (startedAt, microphone, audioFile) VALUES (?, ?, ?)",
        arguments: [startedAt, microphone, audioFile])
      let session = Session(
        id: db.lastInsertedRowID, startedAt: startedAt, endedAt: nil,
        microphone: microphone, audioFile: audioFile)
      if let broadcast {
        try GRDBImportRepository.insert(
          [SourceKey(broadcast: broadcast)], name: microphone, addedAt: startedAt,
          sessionID: session.id, db)
      }
      return session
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

  func add(
    sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, end: AudioPosition, startedAt: Date,
    segments: [(range: AudioRange, startedAt: Date)], hasManyTalks: Bool
  ) async throws -> Talk {
    try await writer.write { db in
      try Self.insert(
        db, sessionID: sessionID, name: name, language: language, start: start, end: end,
        startedAt: startedAt, segments: segments, hasManyTalks: hasManyTalks)
    }
  }

  /// 取り込みからも、ほかの書き込みと一度に行うために使う。
  static func insert(
    _ db: Database, sessionID: Session.ID, name: String, language: SpeechLanguage,
    start: AudioPosition, end: AudioPosition, startedAt: Date,
    segments: [(range: AudioRange, startedAt: Date)], hasManyTalks: Bool
  ) throws -> Talk {
    let divisionStatus: DivisionStatus? = hasManyTalks ? .pending : nil
    try db.execute(
      sql: """
        INSERT INTO talks (
          sessionId, name, language, startFrame, endFrame, startedAt, noteStatus, speakerStatus,
          doubtStatus, divisionStatus)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', 'pending', 'pending', ?)
        """,
      arguments: [
        sessionID, name, language.rawValue, start.frames, end.frames, startedAt,
        divisionStatus?.rawValue,
      ])
    let id = db.lastInsertedRowID
    for segment in segments {
      try db.execute(
        sql: """
          INSERT INTO segments (talkId, startFrame, endFrame, startedAt, status)
          VALUES (?, ?, ?, ?, 'pending')
          """,
        arguments: [
          id, segment.range.start.frames, segment.range.end.frames, segment.startedAt,
        ])
    }
    return Talk(
      id: id, sessionID: sessionID, name: name, language: language, start: start, end: end,
      startedAt: startedAt, noteStatus: .pending, noteFile: nil,
      speakerStatus: .pending, doubtStatus: .pending, divisionStatus: divisionStatus)
  }

  func end(_ id: Talk.ID, at position: AudioPosition) async throws {
    try await writer.write { db in
      try db.executeExpectingChange(
        sql: """
          UPDATE talks SET endFrame = ?, noteStatus = 'pending', speakerStatus = 'pending',
            doubtStatus = 'pending'
          WHERE id = ?
          """,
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

  func split(_ id: Talk.ID, from segmentID: Segment.ID) async throws -> Talk {
    try await writer.write { db in
      guard
        let talk = try Row.fetchOne(db, sql: "SELECT * FROM talks WHERE id = ?", arguments: [id])
          .map(Talk.init(row:)),
        let segment = try Row.fetchOne(
          db, sql: "SELECT * FROM segments WHERE id = ? AND talkId = ?",
          arguments: [segmentID, id]
        ).map(Segment.init(row:))
      else { throw RepositoryError.notFound }
      let hasEarlier = try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM segments WHERE talkId = ? AND startFrame < ?)",
        arguments: [id, segment.range.start.frames])
      // 作っている途中のノートや話者が、分ける前の中身で「完了」にならないようにする
      guard let end = talk.end, talk.noteStatus != .processing,
        talk.speakerStatus != .processing, talk.doubtStatus != .processing,
        talk.divisionStatus != .applied, hasEarlier == true
      else {
        throw RepositoryError.notAllowed
      }
      try db.execute(
        sql: """
          INSERT INTO talks (
            sessionId, name, language, startFrame, endFrame, startedAt, noteStatus, speakerStatus,
            doubtStatus, originId)
          VALUES (?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?)
          """,
        arguments: [
          talk.sessionID, talk.name.isEmpty ? "" : "\(talk.name) (後半)", talk.language.rawValue,
          segment.range.start.frames, end.frames, segment.startedAt,
          talk.speakerStatus?.rawValue, talk.doubtStatus?.rawValue, talk.originID,
        ])
      let newID = db.lastInsertedRowID
      try db.execute(
        sql: "UPDATE segments SET talkId = ? WHERE talkId = ? AND startFrame >= ?",
        arguments: [newID, id, segment.range.start.frames])
      try db.execute(
        sql: "INSERT INTO speakers SELECT ?, number, name FROM speakers WHERE talkId = ?",
        arguments: [newID, id])
      for talkID in [id, newID] {
        try db.execute(
          sql: """
            DELETE FROM speakers WHERE talkId = :id AND number NOT IN (
              SELECT speaker FROM segments WHERE talkId = :id AND speaker IS NOT NULL)
            """,
          arguments: ["id": talkID])
      }
      try db.execute(
        sql: """
          UPDATE talks SET endFrame = ?, noteStatus = 'pending', divisionStatus = NULL,
            divisionParts = '[]'
          WHERE id = ?
          """,
        arguments: [segment.range.start.frames, id])
      try db.execute(sql: "DELETE FROM note_parts WHERE talkId = ?", arguments: [id])
      guard
        let row = try Row.fetchOne(db, sql: "SELECT * FROM talks WHERE id = ?", arguments: [newID])
      else { throw RepositoryError.notFound }
      return try Talk(row: row)
    }
  }

  func delete(
    _ ids: Set<Talk.ID>, discard: @escaping @Sendable (DiscardedFiles) throws -> Void
  ) async throws {
    try await writer.write { db in
      let talks = try ids.sorted().compactMap { id in
        try Row.fetchOne(db, sql: "SELECT * FROM talks WHERE id = ?", arguments: [id])
          .map(Talk.init(row:))
      }
      for talk in talks where try Self.isInUse(talk, db) { throw RepositoryError.notAllowed }

      var files = DiscardedFiles()
      for talk in talks {
        files.notes += [talk.noteFile].compactMap { $0 } + NoteRules.fileNames(for: talk)
        for sql in [
          """
          DELETE FROM translations WHERE segmentId IN (SELECT id FROM segments WHERE talkId = ?)
          """,
          "DELETE FROM doubts WHERE segmentId IN (SELECT id FROM segments WHERE talkId = ?)",
          "DELETE FROM segments WHERE talkId = ?",
          "DELETE FROM speakers WHERE talkId = ?",
          "DELETE FROM note_parts WHERE talkId = ?",
          "DELETE FROM questions WHERE talkId = ?",
          "UPDATE talks SET originId = NULL WHERE originId = ?",
          "DELETE FROM talks WHERE id = ?",
        ] {
          try db.execute(sql: sql, arguments: [talk.id])
        }
      }
      // 分けた講演がすべて消えたら、元の講演を分ける前に戻す
      try db.execute(
        sql: """
          UPDATE talks SET divisionStatus = 'done'
          WHERE divisionStatus = 'applied'
            AND NOT EXISTS (SELECT 1 FROM talks AS made WHERE made.originId = talks.id)
          """)
      for (sessionID, deleted) in Dictionary(grouping: talks, by: \.sessionID) {
        try Self.discardSession(sessionID, deleted: deleted, db, into: &files)
      }
      let kept = Set(
        try String.fetchAll(db, sql: "SELECT noteFile FROM talks WHERE noteFile IS NOT NULL"))
      var seen = kept
      files.notes = files.notes.filter { seen.insert($0).inserted }
      // ここで失敗すると、上の記録の削除もすべて取り消される
      try discard(files)
    }
  }

  /// 録音中か、まだできていないまとめに使っている。
  private static func isInUse(_ talk: Talk, _ db: Database) throws -> Bool {
    guard talk.end != nil else { return true }
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM sessions WHERE id = :session AND endedAt IS NULL)
          OR EXISTS (
            SELECT 1 FROM digests, json_each(digests.talkIds)
            WHERE json_each.value = :id AND digests.status IN ('pending', 'processing'))
        """,
      arguments: ["session": talk.sessionID, "id": talk.id]) ?? false
  }

  /// 残る講演が使わない写真を消す。残る講演が無ければ、録音の記録と音声も消す。
  private static func discardSession(
    _ id: Session.ID, deleted: [Talk], _ db: Database, into files: inout DiscardedFiles
  ) throws {
    let remaining = try Row.fetchAll(
      db, sql: "SELECT * FROM talks WHERE sessionId = ?", arguments: [id]
    ).map(Talk.init(row:))
    let photos = try Row.fetchAll(
      db, sql: "SELECT id, positionFrame, file FROM photos WHERE sessionId = ?", arguments: [id])
    for photo in photos {
      let position = AudioPosition(frames: photo["positionFrame"])
      guard
        remaining.isEmpty
          || deleted.contains(where: { $0.contains(position) })
            && !remaining.contains(where: { $0.contains(position) })
      else { continue }
      files.photos.append(photo["file"])
      try db.execute(sql: "DELETE FROM photos WHERE id = ?", arguments: [photo["id"] as Int64])
    }
    guard remaining.isEmpty else { return }
    files.audio += try String.fetchAll(
      db, sql: "SELECT audioFile FROM sessions WHERE id = ?", arguments: [id])
    try db.execute(sql: "DELETE FROM pauses WHERE sessionId = ?", arguments: [id])
    try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [id])
  }

  func all() async throws -> [Talk] {
    try await writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM talks ORDER BY startedAt DESC, id DESC").map(
        Talk.init(row:))
    }
  }

  func unfinished() async throws -> [Talk] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM talks
          WHERE endFrame IS NOT NULL AND divisionStatus IS NOT 'applied' AND (
            speakerStatus IN ('pending', 'processing')
            OR divisionStatus IN ('pending', 'processing')
            OR doubtStatus IN ('pending', 'processing')
            OR noteStatus IN ('pending', 'processing'))
          ORDER BY id
          """
      ).map(Talk.init(row:))
    }
  }
}

struct GRDBSegmentRepository: SegmentRepository {
  let writer: any DatabaseWriter

  func find(_ ids: [Segment.ID]) async throws -> [Segment] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM segments WHERE id IN (\(databaseQuestionMarks(count: ids.count)))
          ORDER BY startFrame, id
          """,
        arguments: StatementArguments(ids)
      ).map(Segment.init(row:))
    }
  }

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
            SELECT segments.id FROM segments
            JOIN talks ON talks.id = segments.talkId
            JOIN sessions ON sessions.id = talks.sessionId
            WHERE segments.status = 'pending' AND segments.id NOT IN (\(ids))
              AND talks.divisionStatus IS NOT 'applied'
            ORDER BY sessions.endedAt IS NOT NULL, segments.id LIMIT 1)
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

  func progress() async throws -> [WorkProgress] {
    try await writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT talkId, COUNT(*) AS total, SUM(status IN ('done', 'failed')) AS done
          FROM segments WHERE talkId IN (
            SELECT talkId FROM segments JOIN talks ON talks.id = segments.talkId
            WHERE status IN ('pending', 'processing') AND divisionStatus IS NOT 'applied')
          GROUP BY talkId ORDER BY talkId
          """
      ).map {
        .init(talkID: $0["talkId"], kind: .transcription, done: $0["done"], total: $0["total"])
      }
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

  func edit(
    _ id: Segment.ID, text: String?, base: String,
    isTranslationNeeded: @escaping @Sendable (String) -> Bool
  ) async throws -> Segment {
    try await writer.write { db in
      try Self.edit(id, text: text, base: base, isTranslationNeeded: isTranslationNeeded, db)
    }
  }

  /// ほかの変更と一緒に、1つの書き込みの中で直すときにも使う。
  static func edit(
    _ id: Segment.ID, text: String?, base: String, isTranslationNeeded: (String) -> Bool,
    _ db: Database
  ) throws -> Segment {
    func fetch() throws -> Segment? {
      try Row.fetchOne(db, sql: "SELECT * FROM segments WHERE id = ?", arguments: [id])
        .map(Segment.init(row:))
    }
    guard let segment = try fetch() else { throw RepositoryError.notFound }
    guard let original = segment.spelledText, let current = segment.currentText else {
      throw RepositoryError.notAllowed
    }
    let latest = text ?? original
    // 同じ内容をもう一度送られたときは、すでに保存できている
    guard latest != current else { return segment }
    guard base == current else { throw RepositoryError.editedElsewhere }
    try db.execute(
      sql: "UPDATE segments SET editedText = ? WHERE id = ?",
      arguments: [latest == original ? nil : latest, id])
    // 名前を英字にしただけの文を、外国語とみなさない
    let spoken = latest == original ? segment.partText ?? segment.text ?? latest : latest
    let status: ProcessingStatus = isTranslationNeeded(spoken) ? .pending : .done
    try db.execute(
      sql: """
        UPDATE translations SET text = NULL, model = NULL, status = ?, failureCount = 0
        WHERE segmentId = ?
        """,
      arguments: [status.rawValue, id])
    try db.execute(
      sql: "UPDATE talks SET isEditedSinceNote = 1 WHERE id = ? AND noteStatus IS NOT NULL",
      arguments: [segment.talkID])
    guard let edited = try fetch() else { throw RepositoryError.notFound }
    return edited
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
          UPDATE talks SET doubtStatus = 'pending' WHERE doubtStatus = 'processing';
          UPDATE talks SET divisionStatus = 'pending' WHERE divisionStatus = 'processing';
          UPDATE talks SET speakerStatus = 'failed' WHERE speakerStatus = 'processing';
          UPDATE translations SET status = 'pending' WHERE status = 'processing';
          UPDATE digests SET status = 'pending' WHERE status = 'processing';
          UPDATE questions SET status = 'pending' WHERE status = 'processing';
          """)
    }
  }

  func prepareToQuit() async throws {
    try await writer.write { db in
      try db.execute(
        sql: """
          UPDATE talks SET speakerStatus = 'pending' WHERE speakerStatus = 'processing';
          UPDATE imports SET attempts = 0;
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
