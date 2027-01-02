import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("複数の講演の分け方の保存")
struct DivisionRepositoryTests {
  private let database: AppDatabase
  private let directory: TemporaryDirectory

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 10秒の文が並ぶ講演。文字起こしは済み、話者は2人いる。
  private func makeTalk(_ count: Int = 5) async throws -> (talk: Talk, segments: [Segment]) {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    var planned: [(range: AudioRange, startedAt: Date)] = []
    for index in 0..<count {
      let start = Double(index) * 10
      let range = AudioRange(start: .init(seconds: start), end: .init(seconds: start + 10))
      planned.append((range: try #require(range), startedAt: date.addingTimeInterval(start)))
    }
    let talk = try await database.talks.add(
      sessionID: session.id, name: "催し", language: .english, start: .zero,
      end: .init(seconds: Double(count * 10)), startedAt: date, segments: planned,
      hasManyTalks: true)
    try await database.sessions.end(session.id, at: date)
    // 加えた時から印が付いていて、先にノートを作り始めない
    #expect(talk.divisionStatus == .pending)
    #expect(try await database.talks.find(talk.id) == talk)
    #expect(try await database.divisions.claimNext(excluding: []) == nil)
    for segment in try await database.segments.all(talkID: talk.id) {
      try await database.segments.complete(segment.id, text: "text \(segment.id)")
    }
    try await database.speakers.skipNext()
    return (talk, try await database.segments.all(talkID: talk.id))
  }

  /// 候補ができた所まで進める。
  private func propose(
    _ talk: Talk, _ segments: [Segment], _ ranges: [ClosedRange<Int>]
  ) async throws -> [DivisionPart] {
    #expect(try await database.divisions.claimNext(excluding: [talk.id]) == nil)
    #expect(try await database.divisions.claimNext(excluding: [])?.id == talk.id)
    let parts = ranges.enumerated().map { number, range in
      DivisionPart(
        first: segments[range.lowerBound].id, last: segments[range.upperBound].id,
        name: "講演\(number + 1)", isRepeated: number == 1, isSure: number == 0)
    }
    try await database.divisions.complete(talkID: talk.id, parts: parts)
    return parts
  }

  @Test("分け方を決めるまで、ノートと怪しい所の確認を始めない")
  func holdsNotes() async throws {
    let (talk, segments) = try await makeTalk()
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    let parts = try await propose(talk, segments, [0...1, 3...4])
    #expect(try await database.divisions.parts(talkID: talk.id) == parts)
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    #expect(try await database.doubts.claimNext(excluding: []) == nil)
    #expect(try await database.notes.countUnfinished() == 0)

    try await database.divisions.dismiss(talkID: talk.id)
    #expect(try await database.divisions.parts(talkID: talk.id).isEmpty)
    // 聞き間違いを直してから、ノートを作る
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    #expect(try await database.doubts.claimNext(excluding: [])?.id == talk.id)
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    _ = try await database.doubts.complete(talkID: talk.id, doubts: [])
    #expect(try await database.notes.claimNext(excluding: [])?.id == talk.id)
  }

  @Test("文、直した文、訳、怪しい所を写して分け、元の講演は変えない")
  func copies() async throws {
    let (talk, segments) = try await makeTalk()
    _ = try await database.segments.edit(
      segments[3].id, text: "fixed", base: "text \(segments[3].id)",
      isTranslationNeeded: TranslationRules.isNeeded)
    let parts = try await propose(talk, segments, [0...1, 3...4])
    let before = try await database.segments.all(talkID: talk.id)

    let made = try await database.divisions.apply(talkID: talk.id, parts: parts)
    #expect(made.map(\.name) == ["講演1", "講演2"])
    #expect(made.allSatisfy { $0.originID == talk.id && $0.noteStatus == .pending })
    #expect(made[1].start == segments[3].range.start && made[1].end == segments[4].range.end)
    #expect(made[1].startedAt == segments[3].startedAt)
    let copied = try await database.segments.all(talkID: made[1].id)
    #expect(copied.map(\.range) == segments[3...4].map(\.range))
    #expect(copied.map(\.currentText) == ["fixed", "text \(segments[4].id)"])
    #expect(
      try await database.translations.all(talkID: made[1].id).count
        == database.translations.find(segmentIDs: segments[3...4].map(\.id)).count)

    #expect(try await database.segments.all(talkID: talk.id) == before)
    #expect(try await database.talks.find(talk.id)?.divisionStatus == .applied)
    #expect(try await database.divisions.divided(from: talk.id).map(\.id) == made.map(\.id))
    // 元の録音のノートは作らず、分けた講演のノートだけを作る
    for _ in made { try await database.doubts.skipNext() }
    #expect(try await database.notes.claimNext(excluding: [])?.id == made[0].id)
    #expect(try await database.notes.claimNext(excluding: [])?.id == made[1].id)
    #expect(try await database.notes.claimNext(excluding: []) == nil)
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await database.divisions.apply(talkID: talk.id, parts: parts)
    }
    await #expect(throws: RepositoryError.notAllowed) {
      try await database.divisions.request(talkID: talk.id)
    }
  }

  @Test("正しくない範囲では、何も作らない")
  func rejectsInvalid() async throws {
    let (talk, segments) = try await makeTalk()
    _ = try await propose(talk, segments, [0...1, 3...4])
    for ranges in [[], [(0, 2), (2, 4)], [(3, 1)]] {
      await #expect(throws: RepositoryError.notAllowed) {
        _ = try await database.divisions.apply(
          talkID: talk.id,
          parts: ranges.map { .init(first: segments[$0.0].id, last: segments[$0.1].id, name: "") })
      }
    }
    #expect(try await database.talks.all().count == 1)
    #expect(try await database.talks.find(talk.id)?.divisionStatus == .done)
  }

  @Test("分けた講演がすべて消えると、分ける前の確認に戻る")
  func restores() async throws {
    let (talk, segments) = try await makeTalk()
    let parts = try await propose(talk, segments, [0...1, 3...4])
    let made = try await database.divisions.apply(talkID: talk.id, parts: parts)
    let files = Locked<[DiscardedFiles]>([])
    try await database.talks.delete([made[0].id]) { file in files.withLock { $0.append(file) } }
    #expect(try await database.talks.find(talk.id)?.divisionStatus == .applied)
    try await database.talks.delete([made[1].id]) { file in files.withLock { $0.append(file) } }
    #expect(files.current.allSatisfy { $0.audio.isEmpty })
    #expect(try await database.talks.find(talk.id)?.divisionStatus == .done)
    #expect(try await database.divisions.parts(talkID: talk.id) == parts)
    #expect(try await database.segments.all(talkID: talk.id) == segments)
  }

  @Test("元の録音を消しても、分けた講演は残る")
  func deletesOrigin() async throws {
    let (talk, segments) = try await makeTalk()
    let parts = try await propose(talk, segments, [0...1, 3...4])
    let made = try await database.divisions.apply(talkID: talk.id, parts: parts)
    try await database.talks.delete([talk.id]) { #expect($0.audio.isEmpty) }
    #expect(try await database.talks.all().allSatisfy { $0.originID == nil })
    #expect(try await database.segments.all(talkID: made[0].id).count == 2)
  }

  @Test("途中で終わった区切り探しは、次の起動でやり直す")
  func requeues() async throws {
    let (talk, _) = try await makeTalk()
    #expect(try await database.divisions.claimNext(excluding: [])?.id == talk.id)
    #expect(try await database.divisions.claimNext(excluding: []) == nil)
    try await database.interruptedWork.requeueInterrupted()
    #expect(try await database.divisions.claimNext(excluding: [])?.id == talk.id)
  }

  @Test("前の版のデータを開いても、頼むまで区切りを探さない")
  func migration() async throws {
    let path = directory.path("old.sqlite")
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let old = try DatabaseQueue(path: path)
    try AppDatabase.migrator.migrate(old, upTo: "v8")
    try await old.write { db in
      try db.execute(
        sql: """
          INSERT INTO sessions (startedAt, endedAt, microphone, audioFile)
          VALUES (?, ?, 'm', 'a.wav');
          INSERT INTO talks (sessionId, name, language, startFrame, endFrame, startedAt, noteStatus)
          VALUES (1, '講演', 'en', 0, 160000, ?, 'pending');
          """, arguments: [date, date, date])
    }
    try old.close()
    let upgraded = try AppDatabase(path: path)
    #expect(try await upgraded.talks.find(1)?.divisionStatus == nil)
    #expect(try await upgraded.divisions.claimNext(excluding: []) == nil)
    #expect(try await upgraded.notes.claimNext(excluding: [])?.id == 1)
  }
}
