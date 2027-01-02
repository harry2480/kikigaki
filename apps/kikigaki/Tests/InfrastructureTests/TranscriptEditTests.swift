import Foundation
import GRDB
import TestSupport
import Testing

@testable import Domain
@testable import Infrastructure

@Suite("直した文の保存")
struct TranscriptEditTests {
  private let directory: TemporaryDirectory
  private let database: AppDatabase
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    directory = try TemporaryDirectory()
    database = try AppDatabase(path: directory.path("data.sqlite"))
  }

  /// 10秒の区間を `texts` の数だけ持つ講演。訳はすべて順番待ち。
  private func makeTalk(_ texts: [String], isEnded: Bool = true) async throws -> [Segment] {
    let session = try await database.sessions.create(
      startedAt: date, microphone: "m", audioFile: UUID().uuidString)
    let talk = try await database.talks.create(
      sessionID: session.id, name: "講演", language: .english, start: .zero, startedAt: date)
    for (index, text) in texts.enumerated() {
      let range = try #require(
        AudioRange(
          start: .init(seconds: Double(index * 10)), end: .init(seconds: Double(index * 10 + 10))))
      let segment = try await database.segments.append(
        talkID: talk.id, range: range, startedAt: date)
      try await database.segments.complete(segment.id, text: text)
    }
    if isEnded {
      try await database.talks.end(talk.id, at: .init(seconds: Double(texts.count * 10)))
      try await database.speakers.skipNext()
      try await database.doubts.skipNext()
    }
    try await database.translations.enqueueMissing(isNeeded: TranslationRules.isNeeded)
    return try await database.segments.all(talkID: talk.id)
  }

  @discardableResult
  private func edit(_ segment: Segment, _ text: String?, base: String) async throws -> Segment {
    try await database.segments.edit(
      segment.id, text: text, base: base, isTranslationNeeded: TranslationRules.isNeeded)
  }

  private func beginTranslation() async throws {
    _ = try await database.translations.begin(
      try await database.translations.pending(excluding: [], limit: 10))
  }

  private func translation(_ segment: Segment) async throws -> Translation {
    try #require(try await database.translations.find(segmentIDs: [segment.id]).first)
  }

  @Test("原文を残して直した文を持ち、開き直しても残り、元に戻せる")
  func keepsOriginal() async throws {
    let segment = try await makeTalk(["clawed code"])[0]
    try await edit(segment, "Claude Code", base: "clawed code")
    let reopened = try AppDatabase(path: directory.path("data.sqlite"))
    let saved = try #require(try await reopened.segments.find([segment.id]).first)
    #expect(saved.text == "clawed code")
    #expect(saved.editedText == "Claude Code")
    #expect(saved.currentText == "Claude Code")

    #expect(try await edit(segment, nil, base: "Claude Code") == segment)
    // 原文と同じ文に直しても、編集済みにはしない
    try await edit(segment, "x", base: "clawed code")
    #expect(try await edit(segment, "clawed code", base: "x") == segment)
  }

  @Test("ほかの画面で直された文は上書きせず、同じ文の送り直しは通す")
  func conflict() async throws {
    let segment = try await makeTalk(["a"])[0]
    try await edit(segment, "Mac", base: "a")
    await #expect(throws: RepositoryError.editedElsewhere) {
      try await edit(segment, "phone", base: "a")
    }
    await #expect(throws: RepositoryError.editedElsewhere) {
      try await edit(segment, nil, base: "a")
    }
    #expect(try await edit(segment, "Mac", base: "a").currentText == "Mac")
  }

  @Test("まだ文字になっていない区間と、無い番号は直せない")
  func refuses() async throws {
    let segment = try await makeTalk(["a"])[0]
    let next = try await database.segments.append(
      talkID: segment.talkID,
      range: try #require(AudioRange(start: .init(seconds: 10), end: .init(seconds: 20))),
      startedAt: date)
    await #expect(throws: RepositoryError.notAllowed) { try await edit(next, "x", base: "") }
    // 文字起こしが後から終わっても、原文は入る
    try await database.segments.complete(next.id, text: "machine")
    #expect(try await database.segments.find([next.id]).first?.currentText == "machine")
    await #expect(throws: RepositoryError.notFound) {
      _ = try await database.segments.edit(
        99, text: "x", base: "", isTranslationNeeded: { _ in true })
    }
  }

  @Test("訳している間に直すと、前の文の訳も失敗も残らず、直した文が順番待ちになる")
  func editWhileTranslating() async throws {
    let segments = try await makeTalk(["a", "b", "c", "d"])
    try await beginTranslation()
    for segment in segments {
      try await edit(segment, "\(segment.text ?? "")2", base: segment.text ?? "")
    }
    try await database.translations.complete([segments[0].id: "aの訳"], model: "haiku")
    try await database.translations.recordFailure(segments[1].id, willRetry: false)
    try await database.translations.release([segments[2].id])
    let pending = try await database.translations.pending(excluding: [], limit: 10)
    #expect(pending.map(\.text) == ["a2", "b2", "c2", "d2"])
    #expect(try await translation(segments[0]).text == nil)
    #expect(try await translation(segments[1]).failureCount == 0)
  }

  @Test("訳す前に選んだ文が直されていれば、その文は訳し始めない")
  func beginChecksText() async throws {
    let segments = try await makeTalk(["a", "b"])
    let sources = try await database.translations.pending(excluding: [], limit: 10)
    try await edit(segments[0], "a2", base: "a")
    #expect(try await database.translations.begin(sources).map(\.text) == ["b"])
    #expect(try await database.translations.pending(excluding: [], limit: 10).map(\.text) == ["a2"])
  }

  @Test("できている訳は捨てて訳し直し、日本語に直した文は訳さない")
  func resetsTranslation() async throws {
    let segments = try await makeTalk(["a", "b"])
    try await beginTranslation()
    try await database.translations.complete(
      [segments[0].id: "訳", segments[1].id: "訳"], model: "haiku")
    try await edit(segments[0], "a2", base: "a")
    try await edit(segments[1], "日本語です", base: "b")
    #expect(try await translation(segments[0]).status == .pending)
    #expect(try await translation(segments[0]).text == nil)
    #expect(try await translation(segments[1]).status == .done)
    #expect(try await translation(segments[1]).text == nil)
  }

  @Test("ノートを作り始めた後の編集だけを、ノートに入っていないと記録する")
  func marksNote() async throws {
    let segment = try await makeTalk(["a"], isEnded: false)[0]
    let id = segment.talkID
    func isEdited() async throws -> Bool? { try await database.talks.find(id)?.isEditedSinceNote }
    try await edit(segment, "録音中", base: "a")
    #expect(try await isEdited() == false)
    try await database.talks.end(id, at: .init(seconds: 10))
    try await database.speakers.skipNext()
    try await database.doubts.skipNext()

    #expect(try await database.notes.claimNext(excluding: [])?.id == id)
    try await edit(segment, "作成中", base: "録音中")
    try await database.notes.savePart(.init(index: 0, content: "前の文"), talkID: id)
    try await database.notes.complete(talkID: id, file: "a.md")
    #expect(try await isEdited() == true)

    try await database.notes.restart(talkID: id)
    #expect(try await database.notes.claimNext(excluding: [])?.isEditedSinceNote == false)
    #expect(try await isEdited() == false)
  }

  @Test("ノートの途中で失敗し、その間に直していれば、作り終えた部分も作り直す")
  func discardsOldParts() async throws {
    let segment = try await makeTalk(["a"])[0]
    let id = segment.talkID
    _ = try await database.notes.claimNext(excluding: [])
    try await database.notes.savePart(.init(index: 0, content: "前の文"), talkID: id)
    try await database.notes.setStatus(.pending, talkID: id)
    // 直していなければ使い回す
    _ = try await database.notes.claimNext(excluding: [])
    #expect(try await database.notes.parts(talkID: id).count == 1)
    try await database.notes.setStatus(.pending, talkID: id)
    try await edit(segment, "b", base: "a")
    _ = try await database.notes.claimNext(excluding: [])
    #expect(try await database.notes.parts(talkID: id).isEmpty)
  }

  @Test("講演を分けても、直した文は区間と一緒に移る")
  func split() async throws {
    let segments = try await makeTalk(["a", "b"])
    try await edit(segments[1], "b2", base: "b")
    let created = try await database.talks.split(segments[0].talkID, from: segments[1].id)
    #expect(try await database.segments.all(talkID: created.id).map(\.currentText) == ["b2"])
  }

  @Test("前の版のデータを開いても、原文と訳が残り、直せる")
  func migration() async throws {
    let path = directory.path("old.sqlite")
    let old = try DatabaseQueue(path: path)
    try AppDatabase.migrator.migrate(old, upTo: "v3")
    try await old.write { [date] db in
      try db.execute(
        sql: """
          INSERT INTO sessions (startedAt, microphone, audioFile) VALUES (?, 'm', 'a.wav');
          INSERT INTO talks (sessionId, name, language, startFrame, endFrame, startedAt, noteStatus)
          VALUES (1, '講演', 'en', 0, 160000, ?, 'done');
          INSERT INTO segments (talkId, startFrame, endFrame, startedAt, text, status)
          VALUES (1, 0, 160000, ?, 'old', 'done');
          INSERT INTO translations (segmentId, text, status) VALUES (1, '訳', 'done');
          """, arguments: [date, date, date])
    }
    try old.close()
    let upgraded = try AppDatabase(path: path)
    let segment = try #require(try await upgraded.segments.all(talkID: 1).first)
    #expect(segment.text == "old")
    #expect(segment.editedText == nil)
    #expect(try await upgraded.talks.find(1)?.isEditedSinceNote == false)
    #expect(try await upgraded.translations.all(talkID: 1).first?.text == "訳")
    let edited = try await upgraded.segments.edit(
      1, text: "new", base: "old", isTranslationNeeded: { _ in true })
    #expect(edited.currentText == "new")
  }

  @Test("英字にした名前の文も、訳し、直し、機械の文に戻せる。原文は変わらない")
  func spelledNames() async throws {
    let segments = try await makeTalk(["Use ドッカー here", "ドッカー"])
    let id = segments[0].id
    #expect(segments[0].currentText == "Use Docker here")
    let sources = try await database.translations.pending(excluding: [], limit: 9)
    #expect(try await database.translations.begin(sources).count == sources.count)

    func edit(_ id: Segment.ID, _ text: String?, base: String) async throws -> Segment {
      try await database.segments.edit(
        id, text: text, base: base, isTranslationNeeded: TranslationRules.isNeeded)
    }
    // 本人がカタカナに戻したときは、それを使う
    let katakana = try await edit(id, "Use ドッカー here", base: "Use Docker here")
    #expect(katakana.currentText == "Use ドッカー here")
    let machine = try await edit(id, nil, base: "Use ドッカー here")
    #expect(machine.editedText == nil && machine.currentText == "Use Docker here")
    #expect(machine.text == "Use ドッカー here")

    _ = try await edit(segments[1].id, "容器", base: "Docker")
    _ = try await edit(segments[1].id, nil, base: "容器")
    let statuses = try await database.translations.find(segmentIDs: [segments[1].id])
    #expect(statuses.map(\.status) == [.done])
  }
}
