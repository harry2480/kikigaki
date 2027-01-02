import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("怪しい所の保存")
struct DoubtRepositoryTests {
  private let database: AppDatabase
  private let directory: TemporaryDirectory

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 話者の判定とノート作成は終わったことにする。
  private func makeTalk(_ count: Int = 2) async throws -> (talk: Talk, segments: [Segment]) {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    var planned: [(range: AudioRange, startedAt: Date)] = []
    for index in 0..<count {
      let start = Double(index) * 10
      let range = AudioRange(start: .init(seconds: start), end: .init(seconds: start + 10))
      planned.append((range: try #require(range), startedAt: date))
    }
    let talk = try await database.talks.add(
      sessionID: session.id, name: "講演", language: .english, start: .zero,
      end: .init(seconds: Double(count * 10)), startedAt: date,
      segments: planned, hasManyTalks: false)
    try await database.sessions.end(session.id, at: date)
    #expect(try await database.doubts.claimNext(excluding: []) == nil)
    let segments = try await database.segments.all(talkID: talk.id)
    for segment in segments {
      try await database.segments.complete(segment.id, text: "clawed code")
    }
    try await database.speakers.skipNext()
    try await database.doubts.skipNext()
    let note = try #require(try await database.notes.claimNext(excluding: []))
    try await database.notes.complete(talkID: note.id, file: "a.md")
    try await database.doubts.request(talkID: talk.id)
    return (talk, segments)
  }

  private func content(_ segment: Segment, _ phrase: String = "clawed") -> Doubt.Content {
    .init(segmentID: segment.id, phrase: phrase, candidates: ["Claude", "\"x\""], reason: "製品名")
  }

  @Test("文字起こしが終わってから探し、見つけた所を保存する")
  func saves() async throws {
    let (talk, segments) = try await makeTalk()
    #expect(try await database.doubts.claimNext(excluding: [talk.id]) == nil)
    #expect(try await database.doubts.claimNext(excluding: [])?.id == talk.id)
    await #expect(throws: RepositoryError.notAllowed) {
      try await database.doubts.request(talkID: talk.id)
    }
    // ほかの講演の文には付けない
    let stranger = Doubt.Content(segmentID: 999, phrase: "x", candidates: [], reason: "")
    _ = try await database.doubts.complete(
      talkID: talk.id, doubts: segments.map { content($0) } + [stranger])
    let saved = try await database.doubts.all(talkID: talk.id)
    #expect(saved.map(\.content) == segments.map { content($0) })
    #expect(try await database.doubts.find(segmentIDs: [segments[1].id]) == [saved[1]])
    #expect(try await database.talks.find(talk.id)?.doubtStatus == .done)
  }

  @Test("探し直すと、確かめていない所だけを入れ替える")
  func replacesUnchecked() async throws {
    let (talk, segments) = try await makeTalk(3)
    _ = try await database.doubts.claimNext(excluding: [])
    let first = try await database.doubts.complete(
      talkID: talk.id, doubts: [content(segments[0]), content(segments[1])])
    #expect(first == [segments[0].id, segments[1].id])
    let checked = try await database.doubts.all(talkID: talk.id)[0]
    _ = try await database.doubts.apply(
      .init(edits: [], checked: [checked.id]), talkID: talk.id,
      isTranslationNeeded: TranslationRules.isNeeded)

    try await database.doubts.request(talkID: talk.id)
    // 探し終えるまでは、前の候補を使える
    #expect(try await database.doubts.all(talkID: talk.id).count == 2)
    _ = try await database.doubts.claimNext(excluding: [])
    let changed = try await database.doubts.complete(
      talkID: talk.id, doubts: [content(segments[0]), content(segments[2], "code")])
    // 候補が消えた文も、画面を直すために返す
    #expect(changed == [segments[1].id, segments[2].id])
    let doubts = try await database.doubts.all(talkID: talk.id)
    #expect(doubts.map(\.content.segmentID) == [segments[0].id, segments[2].id])
    #expect(doubts.map(\.isChecked) == [true, false])
    #expect(doubts[0].id == checked.id)
  }

  @Test("途中で落ちたら順番待ちに戻し、探している間は分割しないが、削除はできる")
  func guardsWhileProcessing() async throws {
    let (talk, segments) = try await makeTalk()
    _ = try await database.doubts.claimNext(excluding: [])
    await #expect(throws: RepositoryError.notAllowed) {
      _ = try await database.talks.split(talk.id, from: segments[1].id)
    }
    try await database.interruptedWork.requeueInterrupted()
    #expect(try await database.talks.find(talk.id)?.doubtStatus == .pending)

    _ = try await database.doubts.claimNext(excluding: [])
    try await database.talks.delete([talk.id]) { _ in }
    // 後から届いた結果は残らない
    await #expect(throws: RepositoryError.notFound) {
      _ = try await database.doubts.complete(talkID: talk.id, doubts: segments.map { content($0) })
    }
    #expect(try await database.doubts.all(talkID: talk.id).isEmpty)
  }

  @Test("分割すると文と一緒に移り、講演を消すと一緒に消える")
  func followsSegments() async throws {
    let (talk, segments) = try await makeTalk()
    _ = try await database.doubts.claimNext(excluding: [])
    _ = try await database.doubts.complete(talkID: talk.id, doubts: segments.map { content($0) })
    let later = try await database.talks.split(talk.id, from: segments[1].id)
    #expect(later.doubtStatus == .done)
    #expect(try await database.doubts.all(talkID: talk.id).count == 1)
    let moved = try await database.doubts.all(talkID: later.id)
    #expect(moved.map(\.content.segmentID) == [segments[1].id])
    // 分ける前の講演からは、もう変えられない
    await #expect(throws: RepositoryError.notFound) {
      _ = try await database.doubts.apply(
        .init(edits: [], checked: [moved[0].id]), talkID: talk.id,
        isTranslationNeeded: TranslationRules.isNeeded)
    }
    try await database.talks.delete([later.id]) { _ in }
    #expect(try await database.doubts.find(segmentIDs: segments.map(\.id)).count == 1)
  }

  @Test("前の版のデータを開いても文が残り、頼んだときだけ探す")
  func migration() async throws {
    let path = directory.path("old.sqlite")
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let old = try DatabaseQueue(path: path)
    try AppDatabase.migrator.migrate(old, upTo: "v5")
    try await old.write { db in
      try db.execute(
        sql: """
          INSERT INTO sessions (startedAt, endedAt, microphone, audioFile)
          VALUES (?, ?, 'm', 'a.wav');
          INSERT INTO talks (sessionId, name, language, startFrame, endFrame, startedAt, noteStatus)
          VALUES (1, '講演', 'en', 0, 160000, ?, 'done');
          INSERT INTO segments (talkId, startFrame, endFrame, startedAt, text, status)
          VALUES (1, 0, 160000, ?, 'old', 'done');
          """, arguments: [date, date, date, date])
    }
    try old.close()
    let upgraded = try AppDatabase(path: path)
    #expect(try await upgraded.segments.all(talkID: 1).map(\.text) == ["old"])
    #expect(try await upgraded.talks.find(1)?.doubtStatus == nil)
    #expect(try await upgraded.doubts.claimNext(excluding: []) == nil)
    try await upgraded.doubts.request(talkID: 1)
    #expect(try await upgraded.doubts.claimNext(excluding: [])?.id == 1)
  }

  /// 探し終えたことにし、`sure` の語句を自動で直す。
  private func find(
    _ talk: Talk, _ doubts: [Doubt.Content], sure: Set<String>
  ) async throws -> Set<Segment.ID> {
    if try await database.talks.find(talk.id)?.doubtStatus == .done {
      try await database.doubts.request(talkID: talk.id)
    }
    #expect(try await database.doubts.claimNext(excluding: [])?.id == talk.id)
    return try await database.doubts.complete(
      talkID: talk.id, doubts: doubts, sure: sure,
      isTranslationNeeded: TranslationRules.isNeeded)
  }

  private func fix(_ segment: Segment, _ phrase: String, _ value: String) -> Doubt.Content {
    .init(segmentID: segment.id, phrase: phrase, candidates: [value], reason: "誤り")
  }

  private func texts(_ talk: Talk) async throws -> [String?] {
    try await database.segments.all(talkID: talk.id).map(\.editedText)
  }

  @Test("確実な語句だけを直し、1つずつ戻せる。戻した語句は、探し直しても直さない")
  func fixesAndUndoes() async throws {
    let (talk, segments) = try await makeTalk(2)
    let all = [
      fix(segments[0], "code", "cord"), fix(segments[0], "clawed", "Claude"),
      fix(segments[1], "clawed", "Claude"), fix(segments[1], "code", "cord"),
    ]
    let changed = try await find(talk, all, sure: ["clawed", "code"])
    #expect(changed == Set(segments.map(\.id)))
    #expect(try await texts(talk) == ["Claude cord", "Claude cord"])
    #expect(try await database.talks.find(talk.id)?.isEditedSinceNote == true)
    var doubts = try await database.doubts.all(talkID: talk.id)
    #expect(doubts.allSatisfy { $0.isChecked && $0.isAutomatic })

    // 先に直した語句だけを戻しても、後の直しは残る
    let first = try #require(
      doubts.first { $0.content.segmentID == segments[0].id && $0.content.phrase == "clawed" })
    let result = try await database.doubts.undoFixes(
      [first.id, 999], talkID: talk.id, isTranslationNeeded: TranslationRules.isNeeded)
    #expect(result.undone == [first.id] && result.changed == [segments[0].id])
    #expect(try await texts(talk) == ["clawed cord", "Claude cord"])
    doubts = try await database.doubts.all(talkID: talk.id)
    #expect(doubts.filter { !$0.isChecked }.map(\.id) == [first.id])

    // 戻した語句は、確かめる所に残り、ほかの文でも自動では直さない
    _ = try await find(talk, all, sure: ["clawed", "code"])
    #expect(try await texts(talk) == ["clawed cord", "Claude cord"])
    doubts = try await database.doubts.all(talkID: talk.id)
    #expect(doubts.filter { !$0.isChecked }.map(\.id) == [first.id])

    // すべて戻すと、機械の文に戻る
    _ = try await database.doubts.undoFixes(
      Set(doubts.map(\.id)), talkID: talk.id, isTranslationNeeded: TranslationRules.isNeeded)
    #expect(try await texts(talk) == [nil, nil])
  }

  @Test("確実でない語句と、本人が直した文は変えない。直した後に本人が直した文は戻さない")
  func keepsOwnEdits() async throws {
    let (talk, segments) = try await makeTalk(3)
    _ = try await database.segments.edit(
      segments[0].id, text: "my clawed code", base: "clawed code",
      isTranslationNeeded: TranslationRules.isNeeded)
    _ = try await find(
      talk, segments.map { fix($0, "clawed", "Claude") } + [fix(segments[1], "code", "cord")],
      sure: ["clawed"])
    #expect(try await texts(talk) == ["my clawed code", "Claude code", "Claude code"])
    let doubts = try await database.doubts.all(talkID: talk.id)
    #expect(doubts.filter { !$0.isChecked }.count == 2)

    _ = try await database.segments.edit(
      segments[1].id, text: "Claude code!", base: "Claude code",
      isTranslationNeeded: TranslationRules.isNeeded)
    let result = try await database.doubts.undoFixes(
      Set(doubts.map(\.id)), talkID: talk.id, isTranslationNeeded: TranslationRules.isNeeded)
    #expect(result.changed == [segments[2].id])
    #expect(try await texts(talk) == ["my clawed code", "Claude code!", nil])
  }

  @Test("ほかの講演の直しは戻せない")
  func undoesOnlyOwnTalk() async throws {
    let (talk, segments) = try await makeTalk(1)
    _ = try await find(talk, [fix(segments[0], "clawed", "Claude")], sure: ["clawed"])
    let ids = Set(try await database.doubts.all(talkID: talk.id).map(\.id))
    let result = try await database.doubts.undoFixes(
      ids, talkID: 999, isTranslationNeeded: TranslationRules.isNeeded)
    #expect(result.undone.isEmpty && result.changed.isEmpty)
    #expect(try await texts(talk) == ["Claude code"])
  }
}
