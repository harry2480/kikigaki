import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("話者の記録")
struct SpeakerRepositoryTests {
  private let directory: TemporaryDirectory
  private let database: AppDatabase
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 10秒の区間を持つ、終わった講演。nilは文字になっていない区間。
  private func makeTalk(_ texts: [String?]) async throws -> [Segment] {
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    let ranges = try texts.indices.map { index in
      let range = try #require(
        AudioRange(
          start: .init(seconds: Double(index * 10)), end: .init(seconds: Double(index * 10 + 10))))
      return (range: range, startedAt: date)
    }
    let talk = try await database.talks.add(
      sessionID: session.id, name: "講演", language: .english, start: .zero,
      end: .init(seconds: Double(texts.count * 10)), startedAt: date, segments: ranges,
      hasManyTalks: false)
    let segments = try await database.segments.all(talkID: talk.id)
    for (segment, text) in zip(segments, texts) {
      if let text { try await database.segments.complete(segment.id, text: text) }
    }
    return try await database.segments.all(talkID: talk.id)
  }

  private func talk(_ id: Talk.ID) async throws -> Talk {
    try #require(try await database.talks.find(id))
  }

  @Test("文字起こし、話者の判定、ノートの順に取り出す")
  func order() async throws {
    let segments = try await makeTalk(["a", nil])
    let id = segments[0].talkID
    #expect(try await database.speakers.claimNext() == nil)
    try await database.segments.complete(segments[1].id, text: "b")
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    #expect(try await database.speakers.claimNext()?.speakerStatus == .processing)
    #expect(try await database.speakers.claimNext() == nil)
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    try await database.speakers.complete(talkID: id, numbers: [segments[0].id: 1])
    #expect(try await database.speakers.all(talkID: id) == [.init(number: 1, name: "")])
    #expect(try await database.segments.all(talkID: id).map(\.speaker) == [1, nil])
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    try await database.doubts.skipNext()
    // 初めてのノートには、話者が入っている
    #expect(try await database.notes.claimNext(excluding: [])?.isEditedSinceNote == false)
  }

  @Test("名前を変えると、開き直しても残り、できたノートに入っていないことを記録する")
  func rename() async throws {
    let segments = try await makeTalk(["a", "b"])
    let id = segments[0].talkID
    _ = try await database.speakers.claimNext()
    try await database.speakers.complete(
      talkID: id, numbers: [segments[0].id: 1, segments[1].id: 2])
    try await database.doubts.skipNext()
    _ = try await database.notes.claimNext(excluding: [])
    try await database.notes.complete(talkID: id, file: "a.md")
    #expect(try await talk(id).isEditedSinceNote == false)
    try await database.speakers.rename(2, talkID: id, name: "司会")
    #expect(try await talk(id).isEditedSinceNote)
    #expect(try await talk(id).noteStatus == .done)
    let reopened = try AppDatabase(path: directory.path("data.sqlite"))
    #expect(try await reopened.speakers.all(talkID: id).map(\.displayName) == ["話者1", "司会"])
    await #expect(throws: RepositoryError.notFound) {
      try await database.speakers.rename(3, talkID: id, name: "x")
    }
  }

  @Test("同じ名前にした話者は、先にいた人にまとめる")
  func joinsSameName() async throws {
    let segments = try await makeTalk(["a", "b", "c", "d"])
    let (id, ids) = (segments[0].talkID, segments.map(\.id))
    _ = try await database.speakers.claimNext()
    try await database.speakers.complete(
      talkID: id, numbers: [ids[0]: 1, ids[1]: 2, ids[2]: 3, ids[3]: 2])
    #expect(try await database.speakers.rename(1, talkID: id, name: "司会") == [])
    #expect(try await database.speakers.rename(1, talkID: id, name: "司会") == [])
    #expect(Set(try await database.speakers.rename(2, talkID: id, name: "司会")) == [ids[1], ids[3]])
    #expect(try await database.segments.all(talkID: id).map(\.speaker) == [1, 1, 3, 1])
    #expect(
      try await database.speakers.all(talkID: id)
        == [.init(number: 1, name: "司会"), .init(number: 3, name: "")])

    // 名前を付けていない人の、画面での呼び名とも重ねない
    try await database.speakers.assign(.named("話者3"), to: [ids[0]], talkID: id)
    #expect(try await database.speakers.all(talkID: id).count == 2)
    // 名前を付けていない人どうしは、別の人のまま
    try await database.speakers.rename(1, talkID: id, name: "")
    #expect(try await database.speakers.all(talkID: id).map(\.number) == [1, 3])
  }

  @Test("前の版で重なった同じ名前の話者を、講演ごとに1人にまとめる")
  func joinsOldData() async throws {
    let path = directory.path("old.sqlite")
    let old = try DatabaseQueue(path: path)
    try AppDatabase.migrator.migrate(old, upTo: "v13")
    try await old.write { [date] db in
      try db.execute(
        sql: "INSERT INTO sessions (startedAt, microphone, audioFile) VALUES (?, 'm', 'a.wav')",
        arguments: [date])
      for talk in 1...2 {
        try db.execute(
          sql: """
            INSERT INTO talks (sessionId, name, language, startFrame, endFrame, startedAt)
            VALUES (1, '講演', 'en', 0, 160000, ?)
            """, arguments: [date])
        let speakers = talk == 1 ? [(2, ""), (3, ""), (9, "山田"), (10, "山田")] : [(10, "山田")]
        for (number, name) in speakers {
          try db.execute(
            sql: "INSERT INTO speakers (talkId, number, name) VALUES (?, ?, ?)",
            arguments: [talk, number, name])
          try db.execute(
            sql: """
              INSERT INTO segments (talkId, startFrame, endFrame, startedAt, text, status, speaker)
              VALUES (?, ?, ?, ?, 'a', 'done', ?)
              """, arguments: [talk, number * 1000, number * 1000 + 1000, date, number])
        }
      }
    }
    try old.close()
    let upgraded = try AppDatabase(path: path)
    #expect(try await upgraded.segments.all(talkID: 1).map(\.speaker) == [2, 3, 9, 9])
    #expect(try await upgraded.speakers.all(talkID: 1).map(\.number) == [2, 3, 9])
    #expect(try await upgraded.segments.all(talkID: 2).map(\.speaker) == [10])
    #expect(try await upgraded.speakers.all(talkID: 2).map(\.number) == [10])
  }

  @Test("分けた講演は話者と名前を引き継ぎ、出てこない話者は持たない")
  func split() async throws {
    let segments = try await makeTalk(["a", "b", "c"])
    let id = segments[0].talkID
    _ = try await database.speakers.claimNext()
    // 判定の途中では分けられない
    await #expect(throws: RepositoryError.notAllowed) {
      try await database.talks.split(id, from: segments[1].id)
    }
    try await database.speakers.complete(
      talkID: id, numbers: [segments[0].id: 1, segments[1].id: 2, segments[2].id: 2])
    try await database.speakers.rename(2, talkID: id, name: "司会")
    let created = try await database.talks.split(id, from: segments[1].id)
    #expect(created.speakerStatus == .done)
    #expect(try await database.speakers.all(talkID: id).map(\.number) == [1])
    #expect(
      try await database.speakers.all(talkID: created.id) == [.init(number: 2, name: "司会")])
    #expect(try await database.segments.all(talkID: created.id).map(\.speaker) == [2, 2])
  }

  @Test("判定の途中で落ちたら失敗にし、頼まれたときだけやり直す")
  func interrupted() async throws {
    let id = try await makeTalk(["a"])[0].talkID
    await #expect(throws: RepositoryError.notAllowed) {
      try await database.speakers.request(talkID: id)
    }
    _ = try await database.speakers.claimNext()
    try await database.interruptedWork.requeueInterrupted()
    #expect(try await talk(id).speakerStatus == .failed)
    #expect(try await database.speakers.claimNext() == nil)
    try await database.speakers.request(talkID: id)
    #expect(try await database.speakers.claimNext()?.id == id)
  }

  @Test("前の版のデータを開いても、講演と文が残り、頼むまで判定せず、ノートも止めない")
  func migration() async throws {
    let path = directory.path("old.sqlite")
    let old = try DatabaseQueue(path: path)
    try AppDatabase.migrator.migrate(old, upTo: "v4")
    try await old.write { [date] db in
      try db.execute(
        sql: """
          INSERT INTO sessions (startedAt, microphone, audioFile) VALUES (?, 'm', 'a.wav');
          INSERT INTO talks (sessionId, name, language, startFrame, endFrame, startedAt, noteStatus)
          VALUES (1, '講演', 'en', 0, 160000, ?, 'pending');
          INSERT INTO segments (talkId, startFrame, endFrame, startedAt, text, editedText, status)
          VALUES (1, 0, 160000, ?, 'old', 'new', 'done');
          """, arguments: [date, date, date])
    }
    try old.close()
    let upgraded = try AppDatabase(path: path)
    let segment = try #require(try await upgraded.segments.all(talkID: 1).first)
    #expect(segment.text == "old" && segment.editedText == "new" && segment.speaker == nil)
    #expect(try await upgraded.talks.find(1)?.speakerStatus == nil)
    #expect(try await upgraded.speakers.claimNext() == nil)
    #expect(try await upgraded.notes.claimNext(excluding: [])?.id == 1)
    try await upgraded.speakers.request(talkID: 1)
    #expect(try await upgraded.speakers.claimNext()?.id == 1)
  }
}
