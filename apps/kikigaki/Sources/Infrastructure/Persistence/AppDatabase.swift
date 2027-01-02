import Domain
import Foundation
import GRDB

/// SQLiteを開き、マイグレーションを行う。
public struct AppDatabase: Sendable {
  let writer: any DatabaseWriter

  public init(path: String) throws {
    writer = try DatabasePool(path: path)
    try Self.migrator.migrate(writer)
  }

  public var sessions: some SessionRepository { GRDBSessionRepository(writer: writer) }
  public var talks: some TalkRepository { GRDBTalkRepository(writer: writer) }
  public var segments: some SegmentRepository { GRDBSegmentRepository(writer: writer) }
  public var pauses: some PauseRepository { GRDBPauseRepository(writer: writer) }
  public var speakers: some SpeakerRepository { GRDBSpeakerRepository(writer: writer) }
  public var doubts: some DoubtRepository { GRDBDoubtRepository(writer: writer) }
  public var divisions: some DivisionRepository { GRDBDivisionRepository(writer: writer) }
  public var terms: some TermRepository { GRDBTermRepository(writer: writer) }
  public var imports: some ImportRepository { GRDBImportRepository(writer: writer) }
  public var notes: some NoteRepository { GRDBNoteRepository(writer: writer) }
  public var digests: some DigestRepository { GRDBDigestRepository(writer: writer) }
  public var questions: some QuestionRepository { GRDBQuestionRepository(writer: writer) }
  public var photos: some PhotoRepository { GRDBPhotoRepository(writer: writer) }
  public var translations: some TranslationRepository {
    GRDBTranslationRepository(writer: writer)
  }
  public var interruptedWork: some InterruptedWorkRepository {
    GRDBInterruptedWorkRepository(writer: writer)
  }

  /// 適用済みのマイグレーションは書き換えず、新しく足す。
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.create(table: "sessions") { t in
        t.autoIncrementedPrimaryKey("id")
        t.column("startedAt", .datetime).notNull()
        t.column("endedAt", .datetime)
        t.column("microphone", .text).notNull()
        t.column("audioFile", .text).notNull().unique()
      }
      try db.create(table: "talks") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("session", inTable: "sessions").notNull()
        t.column("name", .text).notNull()
        t.column("language", .text).notNull()
        t.column("startFrame", .integer).notNull()
        t.column("endFrame", .integer)
        t.column("startedAt", .datetime).notNull()
        t.column("noteStatus", .text)
          .check(sql: "noteStatus IN ('pending', 'processing', 'done', 'failed')")
        t.column("noteFile", .text)
      }
      try db.create(table: "segments") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("talk", inTable: "talks").notNull()
        t.column("startFrame", .integer).notNull()
        t.column("endFrame", .integer).notNull().check(sql: "endFrame > startFrame")
        t.column("startedAt", .datetime).notNull()
        t.column("text", .text)
        t.column("status", .text).notNull()
          .check(sql: "status IN ('pending', 'processing', 'done', 'failed')")
        t.column("failureCount", .integer).notNull().defaults(to: 0)
      }
      try db.create(table: "pauses") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("session", inTable: "sessions").notNull()
        t.column("positionFrame", .integer).notNull()
        t.column("pausedAt", .datetime).notNull()
        t.column("resumedAt", .datetime)
      }
      try db.create(index: "segments_status", on: "segments", columns: ["status", "id"])
      // コードの誤りがあっても原文を守る
      try db.execute(
        sql: """
          CREATE TRIGGER segments_keep_original BEFORE UPDATE OF text ON segments
          WHEN OLD.text IS NOT NULL AND NEW.text IS NOT OLD.text
          BEGIN SELECT RAISE(ABORT, '原文は上書きできません'); END
          """)
    }
    migrator.registerMigration("v2") { db in
      try db.create(table: "terms") { t in
        t.autoIncrementedPrimaryKey("id")
        t.column("heard", .text).notNull()
        t.column("written", .text).notNull()
        t.column("note", .text).notNull()
      }
      try db.create(table: "note_parts") { t in
        t.belongsTo("talk", inTable: "talks").notNull()
        t.column("partIndex", .integer).notNull()
        t.column("content", .text).notNull()
        t.primaryKey(["talkId", "partIndex"])
      }
      try db.create(table: "translations") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("segment", inTable: "segments").notNull().unique()
        t.column("text", .text)
        t.column("model", .text)
        t.column("status", .text).notNull()
          .check(sql: "status IN ('pending', 'processing', 'done', 'failed')")
        t.column("failureCount", .integer).notNull().defaults(to: 0)
      }
      try db.create(table: "digests") { t in
        t.autoIncrementedPrimaryKey("id")
        // 対象の講演の番号をJSONの配列で持つ
        t.column("talkIds", .text).notNull()
        t.column("body", .text)
        t.column("createdAt", .datetime).notNull()
        t.column("status", .text).notNull()
          .check(sql: "status IN ('pending', 'processing', 'done', 'failed')")
      }
      try db.create(index: "translations_status", on: "translations", columns: ["status"])
    }
    migrator.registerMigration("v3") { db in
      try db.create(table: "questions") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("talk", inTable: "talks").notNull()
        t.column("text", .text).notNull()
        t.column("answer", .text)
        t.column("createdAt", .datetime).notNull()
        t.column("status", .text).notNull()
          .check(sql: "status IN ('pending', 'processing', 'done', 'failed')")
      }
      try db.create(table: "photos") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("session", inTable: "sessions").notNull()
        t.column("positionFrame", .integer).notNull()
        t.column("takenAt", .datetime).notNull()
        t.column("file", .text).notNull().unique()
      }
    }
    migrator.registerMigration("v4") { db in
      // 原文の列には触れず、直した文を別の列に持つ
      try db.alter(table: "segments") { t in t.add(column: "editedText", .text) }
      try db.alter(table: "talks") { t in
        t.add(column: "isEditedSinceNote", .boolean).notNull().defaults(to: false)
      }
    }
    migrator.registerMigration("v5") { db in
      // 前からある講演はNULLのままにし、頼まれるまで判定しない
      try db.alter(table: "talks") { t in
        t.add(column: "speakerStatus", .text)
          .check(sql: "speakerStatus IN ('pending', 'processing', 'done', 'failed')")
      }
      try db.alter(table: "segments") { t in t.add(column: "speaker", .integer) }
      try db.create(table: "speakers") { t in
        t.belongsTo("talk", inTable: "talks").notNull()
        t.column("number", .integer).notNull().check(sql: "number > 0")
        t.column("name", .text).notNull()
        t.primaryKey(["talkId", "number"])
      }
    }
    migrator.registerMigration("v6") { db in
      // 前からある講演はNULLのままにし、頼まれるまで探さない
      try db.alter(table: "talks") { t in
        t.add(column: "doubtStatus", .text)
          .check(sql: "doubtStatus IN ('pending', 'processing', 'done', 'failed')")
      }
      try db.create(table: "doubts") { t in
        t.autoIncrementedPrimaryKey("id")
        t.belongsTo("segment", inTable: "segments").notNull()
        t.column("phrase", .text).notNull()
        // 候補をJSONの配列で持つ
        t.column("candidates", .text).notNull()
        t.column("reason", .text).notNull()
        t.column("isChecked", .boolean).notNull().defaults(to: false)
        t.uniqueKey(["segmentId", "phrase"])
      }
    }
    migrator.registerMigration("v7") { db in
      try db.alter(table: "questions") { t in
        t.add(column: "isStopped", .boolean).notNull().defaults(to: false)
      }
    }
    migrator.registerMigration("v8") { db in
      try db.alter(table: "questions") { t in
        // 候補をJSONの配列で持つ
        t.add(column: "suggestions", .text).notNull().defaults(to: "[]")
      }
    }
    migrator.registerMigration("v9") { db in
      // 前からある講演はNULLのままにし、頼まれるまで区切りを探さない
      try db.alter(table: "talks") { t in
        t.add(column: "divisionStatus", .text)
          .check(
            sql: "divisionStatus IN ('pending', 'processing', 'done', 'failed', 'applied')")
        // 区切りの候補をJSONの配列で持つ
        t.add(column: "divisionParts", .text).notNull().defaults(to: "[]")
        t.add(column: "originId", .integer)
      }
      try db.create(index: "talks_originId", on: "talks", columns: ["originId"])
    }
    migrator.registerMigration("v10") { db in
      // 終わっていない取り込みだけがある。終わると行を消す
      try db.create(table: "imports") { t in
        t.autoIncrementedPrimaryKey("id")
        // 受け取り終えたファイルの名前を、JSONの配列で持つ。YouTubeなら空
        t.column("files", .text).notNull()
        t.column("videoId", .text)
        t.column("name", .text).notNull()
        t.column("language", .text).notNull()
        t.column("firstEndedAt", .datetime).notNull()
        t.column("hasManyTalks", .boolean).notNull()
        // 録音と同じ形に変え終えた音
        t.column("audioFile", .text)
        t.column("audioFrames", .integer)
        t.column("audioEndedAt", .datetime)
        t.column("attempts", .integer).notNull().defaults(to: 0)
      }
    }
    migrator.registerMigration("v11") { db in
      try db.alter(table: "doubts") { t in
        t.add(column: "isAutomatic", .boolean).notNull().defaults(to: false)
        // 自動の直しを本人が戻した。同じ講演では、その語句をもう自動で直さない
        t.add(column: "isDeclined", .boolean).notNull().defaults(to: false)
      }
    }
    migrator.registerMigration("v12") { db in
      // 取り込んだことを覚えておく。講演を消しても残すので、録音の行とは結び付けない
      try db.create(table: "sources") { t in
        t.autoIncrementedPrimaryKey("id")
        t.column("key", .text).notNull()
        t.column("name", .text).notNull()
        // 前からある録音は、取り込んだ日時が分からない
        t.column("addedAt", .datetime)
        t.column("sessionId", .integer).notNull()
        t.uniqueKey(["key", "sessionId"])
      }
      try db.alter(table: "imports") { t in
        // ファイルの見分けをJSONの配列で持つ
        t.add(column: "fileKeys", .text).notNull().defaults(to: "[]")
        t.add(column: "isAgain", .boolean).notNull().defaults(to: false)
      }
    }
    migrator.registerMigration("v13") { db in
      try db.alter(table: "segments") { t in
        // 1つの文を分けたとき、機械の文のうち受け持つ所。原文の列は全文のまま残す
        t.add(column: "partText", .text)
        // 分ける前の区間の始まり。同じ区間から分けた文を見分ける
        t.add(column: "wholeStart", .integer)
      }
    }
    migrator.registerMigration("v14") { db in
      // 同じ名前の話者が2人いれば、番号の小さい方にまとめる
      try db.execute(
        sql: """
          UPDATE segments SET speaker = (
            SELECT MIN(same.number) FROM speakers AS mine
            JOIN speakers AS same ON same.talkId = mine.talkId AND same.name = mine.name
            WHERE mine.talkId = segments.talkId AND mine.number = segments.speaker)
          WHERE EXISTS (
            SELECT 1 FROM speakers
            WHERE talkId = segments.talkId AND number = segments.speaker AND name <> '');
          DELETE FROM speakers WHERE name <> '' AND EXISTS (
            SELECT 1 FROM speakers AS same
            WHERE same.talkId = speakers.talkId AND same.name = speakers.name
              AND same.number < speakers.number);
          """)
    }
    return migrator
  }
}
